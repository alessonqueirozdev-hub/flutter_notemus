// One focused test per bug the fuzzers found (and per limit added to stop a
// class of them). The inputs are the minimized fixtures under
// test/fuzz/regressions/; regressions_test.dart replays all of them through
// every entry point, these pin down what each one must now produce.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:notemus_core/notemus_core.dart' hide Duration;
import 'package:notemus_core/src/parsers/import_guard.dart' show guardImport;
import 'package:notemus_core/src/parsers/simple_json_parser.dart';
import 'package:test/test.dart';

String fixture(String path) =>
    File('test/fuzz/regressions/$path').readAsStringSync();

Uint8List fixtureBytes(String path) =>
    File('test/fuzz/regressions/$path').readAsBytesSync();

Iterable<MusicalElement> elementsOf(Staff staff) sync* {
  for (final measure in staff.measures) {
    for (final element in measure.allElements) {
      yield element;
      if (element is Tuplet) yield* element.elements;
      if (element is Chord) yield* element.notes;
    }
  }
}

/// The imported staff survives the MIDI pipeline end to end.
Uint8List toMidi(Staff staff) =>
    MidiFileWriter.write(MidiMapper.fromStaff(staff));

Matcher throwsLimit(String limit) =>
    throwsA(isA<ImportLimitException>().having((e) => e.limit, 'limit', limit));

/// A FormatException, but not the last-resort guard's: the importer itself
/// must have recognised the problem.
final Matcher throwsDomainFormatException = throwsA(
  allOf(isA<FormatException>(), isNot(isA<NotationImportError>())),
);

void main() {
  // Any error the last-resort guard catches is a bug; fail on it.
  setUp(() {
    ImportGuard.unexpectedErrors = 0;
    ImportGuard.onUnexpectedError = (format, error, stack) =>
        fail('$format importer threw $error\n$stack');
  });
  tearDown(() {
    ImportGuard.onUnexpectedError = null;
    expect(ImportGuard.unexpectedErrors, 0);
  });

  group('MusicXML', () {
    test('<sound tempo="NaN"> no longer throws UnsupportedError', () {
      final staff = MusicXMLParser.parseMusicXML(
        fixture('musicxml/sound_tempo_nan.musicxml'),
      );
      expect(elementsOf(staff).whereType<TempoMark>(), isEmpty);
      expect(toMidi(staff), isNotEmpty);
    });

    test('<alter>NaN</alter> reads as no alteration', () {
      final staff = MusicXMLParser.parseMusicXML(
        fixture('musicxml/alter_nan.musicxml'),
      );
      final note = elementsOf(staff).whereType<Note>().single;
      expect(note.pitch.alter, 0);
      expect(note.pitch.midiNumber, 60);
      expect(toMidi(staff), isNotEmpty);
    });

    test('a <forward> of 999999999 ticks is padded with at most 64 whole '
        'notes, not 250 million', () {
      final warnings = <String>[];
      final watch = Stopwatch()..start();
      final staff = MusicXMLParser.parseMusicXML(
        fixture('musicxml/forward_huge.musicxml'),
        warnings: warnings,
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      final padding = elementsOf(staff).whereType<Space>().fold<double>(
        0,
        (sum, s) => sum + s.duration.realValue,
      );
      expect(padding, lessThanOrEqualTo(64));
      expect(warnings.join('\n'), contains('was cut to 64'));
      expect(toMidi(staff), isNotEmpty);
    });

    test('<staves>9999999</staves> is an ImportLimitException, not a hang', () {
      final source = fixture('musicxml/staves_huge.musicxml');
      expect(
        () => MusicXMLParser.scoreFromMusicXML(source),
        throwsLimit('maxStaves'),
      );
    });

    test('a 0 beat-type is ignored with a warning instead of an infinite '
        'bar', () {
      final warnings = <String>[];
      final staff = MusicXMLParser.parseMusicXML(
        fixture('musicxml/meter_zero_beat_type.musicxml'),
        warnings: warnings,
      );
      expect(elementsOf(staff).whereType<TimeSignature>(), isEmpty);
      expect(warnings.join('\n'), contains('meter 4/0'));
      expect(toMidi(staff), isNotEmpty);
    });

    test('a 0:2 tuplet is read as 1:1 with a warning', () {
      final warnings = <String>[];
      final staff = MusicXMLParser.parseMusicXML(
        fixture('musicxml/tuplet_zero_actual.musicxml'),
        warnings: warnings,
      );
      for (final tuplet in elementsOf(staff).whereType<Tuplet>()) {
        expect(tuplet.actualNotes, greaterThan(0));
        expect(tuplet.normalNotes, greaterThan(0));
      }
      expect(toMidi(staff), isNotEmpty);
      expect(
        MusicXMLParser.convertPartwiseToTimewise(
          fixture('musicxml/tuplet_zero_actual.musicxml'),
        ),
        contains('score-partwise'),
      );
    });

    test('3000 <dot/>s are clamped to 8', () {
      final staff = MusicXMLParser.parseMusicXML(
        fixture('musicxml/dots_thousands.musicxml'),
      );
      expect(elementsOf(staff).whereType<Note>().single.duration.dots, 8);
    });

    test('two DOCTYPEs are a FormatException, not an XmlNodeTypeException', () {
      final source = fixture('musicxml/double_doctype.musicxml');
      expect(
        () => MusicXMLParser.scoreFromMusicXML(source),
        throwsDomainFormatException,
      );
      expect(() => MEIParser.parseMEI(source), throwsDomainFormatException);
    });

    test('a document with no root element is a FormatException', () {
      final source = fixture('musicxml/no_root_element.musicxml');
      expect(
        () => MusicXMLParser.parseMusicXML(source),
        throwsDomainFormatException,
      );
      expect(() => MEIParser.scoreFromMei(source), throwsDomainFormatException);
    });
  });

  group('MEI', () {
    test('dots="9223372036854775807" no longer loops 2^63 times', () {
      final staff = MEIParser.parseMEI(fixture('mei/dots_huge.mei'));
      // Beyond 2^31 the value is not a number the importer accepts at all.
      expect(
        elementsOf(staff).whereType<Note>().single.duration.dots,
        lessThanOrEqualTo(8),
      );
      expect(toMidi(staff), isNotEmpty);

      final warnings = <String>[];
      final fifty = MEIParser.parseMEI(
        fixture('mei/dots_huge.mei').replaceFirst('9223372036854775807', '50'),
        warnings: warnings,
      );
      expect(elementsOf(fifty).whereType<Note>().single.duration.dots, 8);
      expect(warnings.join('\n'), contains('augmentation dots'));
    });

    test('meter.unit="0" no longer makes the MIDI mapper throw', () {
      final staff = MEIParser.parseMEI(fixture('mei/meter_zero_unit.mei'));
      expect(
        elementsOf(
          staff,
        ).whereType<TimeSignature>().where((t) => t.denominator == 0),
        isEmpty,
      );
      expect(toMidi(staff), isNotEmpty);
    });

    test('<tuplet num="0"> is read as 1:1 with a warning', () {
      final warnings = <String>[];
      final staff = MEIParser.parseMEI(
        fixture('mei/tuplet_zero_num.mei'),
        warnings: warnings,
      );
      expect(warnings.join('\n'), contains('tuplet ratio 0:2'));
      expect(toMidi(staff), isNotEmpty);
    });

    test('more staves than ImportLimits.maxStaves is an ImportLimitException '
        '(each staff is a pass over the whole document)', () {
      final source = fixture('mei/staves_300.mei');
      expect(() => MEIParser.scoreFromMei(source), throwsLimit('maxStaves'));
      // One staff is one pass: still fine.
      expect(MEIParser.parseMEI(source).measures, hasLength(1));
    });
  });

  group('JSON', () {
    test('"dots": 1e308 is clamped instead of looping 2^63 times', () {
      final watch = Stopwatch()..start();
      final staff = JsonMusicParser.parseStaff(fixture('json/dots_huge.json'));
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(
        elementsOf(staff).whereType<Rest>().single.duration.dots,
        lessThanOrEqualTo(8),
      );
      final fifty = JsonMusicParser.parseStaff(
        fixture('json/dots_huge.json').replaceFirst('1e308', '50'),
      );
      expect(elementsOf(fifty).whereType<Rest>().single.duration.dots, 8);
      expect(toMidi(staff), isNotEmpty);
    });

    test('a pitch string without an octave is a FormatException, not an '
        'ArgumentError', () {
      for (final name in <String>[
        'json/pitch_string_without_octave.json',
        'json/pitch_string_bad_step.json',
      ]) {
        expect(
          () => JsonMusicParser.parseStaff(fixture(name)),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('Invalid JSON pitch string'),
            ),
          ),
          reason: name,
        );
      }
    });

    test('"denominator": 0 is ignored with a warning', () {
      final warnings = <String>[];
      final staff = JsonMusicParser.parseStaff(
        fixture('json/meter_zero_denominator.json'),
        warnings: warnings,
      );
      expect(elementsOf(staff).whereType<TimeSignature>(), isEmpty);
      expect(warnings.join('\n'), contains('meter 4/0'));
      expect(toMidi(staff), isNotEmpty);
    });

    test('a 0:0 tuplet is read as 1:1 with a warning', () {
      final warnings = <String>[];
      final staff = JsonMusicParser.parseStaff(
        fixture('json/tuplet_zero_ratio.json'),
        warnings: warnings,
      );
      final tuplet = elementsOf(staff).whereType<Tuplet>().single;
      expect((tuplet.actualNotes, tuplet.normalNotes), (1, 1));
      expect(warnings.join('\n'), contains('tuplet ratio 0:0'));
      expect(toMidi(staff), isNotEmpty);
    });

    test('"alter": "NaN" reads as no alteration', () {
      final staff = JsonMusicParser.parseStaff(
        fixture('json/alter_nan_string.json'),
      );
      expect(elementsOf(staff).whereType<Note>().single.pitch.midiNumber, 60);
      expect(toMidi(staff), isNotEmpty);
    });

    test('600 nested tuplets exceed ImportLimits.maxNestingDepth', () {
      expect(
        () =>
            JsonMusicParser.parseStaff(fixture('json/tuplets_nested_600.json')),
        throwsLimit('maxNestingDepth'),
      );
    });
  });

  group('simple JSON', () {
    test('every unchecked cast is now a FormatException', () {
      for (final name in <String>[
        'root_object',
        'entry_not_object',
        'note_not_string',
        'duration_not_string',
        'octave_out_of_range',
      ]) {
        expect(
          () => SimpleJsonParser.parseSimpleNotes(
            fixture('simplejson/$name.simple.json'),
          ),
          throwsDomainFormatException,
          reason: name,
        );
      }
      for (final name in <String>[
        'element_root_array',
        'element_wrong_field_types',
        'element_barline_number',
      ]) {
        expect(
          () => SimpleJsonParser.parseSingleElement(
            fixture('simplejson/$name.simple.json'),
          ),
          throwsDomainFormatException,
          reason: name,
        );
      }
    });

    test('valid input still imports as before', () {
      final staff = SimpleJsonParser.parseSimpleNotes(
        '[{"note":"C4","lyric":"Dó","duration":"quarter"},'
        '{"note":"D#4","duration":"half"}]',
      );
      expect(elementsOf(staff).whereType<Note>(), hasLength(2));
      expect(
        SimpleJsonParser.parseSingleElement(
          '{"type":"clef","clefType":"bass"}',
        ),
        isA<Clef>(),
      );
    });
  });

  group('GABC', () {
    // Each of these took minutes at 100 KB: the token, tag and fusion regular
    // expressions backtracked quadratically. 4 KB is enough to show it.
    for (final name in <String>[
      'unclosed_paren',
      'long_text_no_paren',
      'long_space_run',
      'unclosed_tags',
    ]) {
      test('$name parses in linear time', () {
        final source = fixture('gabc/$name.gabc');
        final big = source.replaceAllMapped(
          RegExp(r'(gh|a{100}|/{100}|<{100})'),
          (m) => m.group(0)! * 25,
        );
        final watch = Stopwatch()..start();
        GabcParser.parse(source);
        GabcParser.parse(big);
        expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      });
    }
  });

  group('.mxl container', () {
    test('a zip bomb whose header lies about its size is stopped while '
        'inflating', () {
      final bytes = fixtureBytes('mxl/bomb_lying_header.mxl');
      final watch = Stopwatch()..start();
      expect(
        () => MusicXMLParser.decodeBytes(bytes),
        throwsLimit('maxCompressionRatio'),
      );
      expect(
        () => MusicXMLParser.decodeBytes(
          bytes,
          limits: const ImportLimits(
            maxEntryBytes: 1024 * 1024,
            maxCompressionRatio: 1 << 30,
          ),
        ),
        throwsLimit('maxEntryBytes'),
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('an entry declaring 4 GiB is refused before inflating', () {
      expect(
        () => MusicXMLParser.scoreFromBytes(
          fixtureBytes('mxl/declared_size_huge.mxl'),
        ),
        throwsLimit('maxEntryBytes'),
      );
    });

    test('a 70 MiB entry is refused at the default 64 MiB limit', () {
      final archive = Archive()
        ..add(
          ArchiveFile.string(
            'META-INF/container.xml',
            '<container><rootfiles><rootfile full-path="s.xml"/>'
                '</rootfiles></container>',
          ),
        )
        ..add(ArchiveFile.bytes('s.xml', Uint8List(70 * 1024 * 1024)));
      final bytes = ZipEncoder().encodeBytes(archive);
      expect(
        () => MusicXMLParser.decodeBytes(bytes),
        throwsA(isA<ImportLimitException>()),
      );
    });

    test('more than ImportLimits.maxArchiveEntries entries is refused', () {
      final archive = Archive();
      for (var i = 0; i < 1100; i++) {
        archive.add(ArchiveFile.string('f$i.xml', '<x/>'));
      }
      expect(
        () => MusicXMLParser.decodeBytes(ZipEncoder().encodeBytes(archive)),
        throwsLimit('maxArchiveEntries'),
      );
    });

    test('a rootfile outside the archive, an encrypted entry and a corrupt '
        'deflate stream are FormatExceptions', () {
      for (final name in <String>[
        'rootfile_escapes',
        'encrypted_entry',
        'corrupt_deflate',
      ]) {
        expect(
          () => MusicXMLParser.scoreFromBytes(fixtureBytes('mxl/$name.mxl')),
          throwsDomainFormatException,
          reason: name,
        );
      }
    });

    test('real .mxl files still open', () {
      final reference = File(
        '../../test/parsers/fixtures/musescore_4_7_4/notemus_reference.mxl',
      );
      if (!reference.existsSync()) {
        markTestSkipped('repository fixtures not available');
        return;
      }
      final score = MusicXMLParser.scoreFromBytes(reference.readAsBytesSync());
      expect(score.allStaves, isNotEmpty);
    });

    test('invalid UTF-8 in plain bytes is a FormatException', () {
      expect(
        () => MusicXMLParser.decodeBytes(
          Uint8List.fromList(<int>[0x3C, 0x61, 0xC0, 0x80, 0x3E]),
        ),
        throwsDomainFormatException,
      );
    });
  });

  group('XML entities', () {
    const part =
        '<part-list><score-part id="P1"><part-name>NAME</part-name>'
        '</score-part></part-list><part id="P1"><measure number="1"/></part>';

    test('an external entity is never fetched or inlined', () {
      for (final system in <String>[
        'file:///etc/passwd',
        'http://127.0.0.1:9/xxe',
      ]) {
        final source =
            '<?xml version="1.0"?><!DOCTYPE score-partwise '
            '[<!ENTITY xxe SYSTEM "$system">]><score-partwise version="4.0">'
            '${part.replaceFirst('NAME', '&xxe;')}</score-partwise>';
        final score = MusicXMLParser.scoreFromMusicXML(source);
        expect('${score.allStaves.first.name}', isNot(contains('root:')));
      }
    });

    test('billion laughs is not expanded', () {
      final dtd = StringBuffer('<!ENTITY lol0 "lol">');
      for (var i = 1; i <= 9; i++) {
        dtd.write('<!ENTITY lol$i "${'&lol${i - 1};' * 10}">');
      }
      final source =
          '<?xml version="1.0"?><!DOCTYPE score-partwise [$dtd]>'
          '<score-partwise version="4.0">'
          '${part.replaceFirst('NAME', '&lol9;')}</score-partwise>';
      final watch = Stopwatch()..start();
      final score = MusicXMLParser.scoreFromMusicXML(source);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(
        (score.allStaves.first.name ?? '').length,
        lessThan(100),
        reason: 'an expanded &lol9; is 3 billion characters',
      );
    });

    test('nesting deeper than ImportLimits.maxNestingDepth is refused', () {
      final source =
          '<score-partwise version="4.0">${'<x>' * 1000}${'</x>' * 1000}'
          '</score-partwise>';
      expect(
        () => MusicXMLParser.parseMusicXML(source),
        throwsLimit('maxNestingDepth'),
      );
    });
  });

  group('MIDI file writer on extreme models', () {
    MidiSequence sequence(List<MidiTrack> tracks) =>
        MidiSequence(ticksPerQuarter: 480, tracks: tracks);

    /// Reads back the absolute ticks of every non-meta event of [track].
    List<int> readTicks(Uint8List bytes, int track) {
      var pos = 14;
      for (var t = 0; t < track; t++) {
        final length = ByteData.sublistView(
          bytes,
          pos + 4,
          pos + 8,
        ).getUint32(0);
        pos += 8 + length;
      }
      final end =
          pos + 8 + ByteData.sublistView(bytes, pos + 4, pos + 8).getUint32(0);
      pos += 8;
      var tick = 0;
      final ticks = <int>[];
      while (pos < end) {
        var delta = 0;
        int byte;
        do {
          byte = bytes[pos++];
          delta = (delta << 7) | (byte & 0x7F);
        } while (byte & 0x80 != 0);
        tick += delta;
        final status = bytes[pos];
        if (status == 0xFF) {
          final length = bytes[pos + 2];
          pos += 3 + length;
        } else {
          ticks.add(tick);
          pos += (status & 0xF0) == 0xC0 ? 2 : 3;
        }
      }
      return ticks;
    }

    test('huge tick values are bridged, not an endless VLQ loop', () {
      const far = 1 << 36; // 256 bridging events
      final bytes = MidiFileWriter.write(
        sequence(<MidiTrack>[
          MidiTrack(
            name: 't',
            channel: 0,
            events: const <MidiEvent>[
              MidiEvent.noteOn(tick: 0, channel: 0, note: 60, velocity: 90),
              MidiEvent.noteOff(tick: far, channel: 0, note: 60, velocity: 0),
            ],
          ),
        ]),
      );
      expect(readTicks(bytes, 0), <int>[0, far]);

      // 2^62 would need 2^34 bridging events: refused, not allocated.
      expect(
        () => MidiFileWriter.write(
          sequence(<MidiTrack>[
            MidiTrack(
              name: 't',
              channel: 0,
              events: const <MidiEvent>[
                MidiEvent.noteOn(
                  tick: 1 << 62,
                  channel: 0,
                  note: 60,
                  velocity: 1,
                ),
              ],
            ),
          ]),
        ),
        throwsArgumentError,
      );
    });

    test('negative ticks are written at tick 0', () {
      final bytes = MidiFileWriter.write(
        sequence(<MidiTrack>[
          MidiTrack(
            name: 't',
            channel: 0,
            events: const <MidiEvent>[
              MidiEvent.noteOn(tick: -50, channel: 0, note: 60, velocity: 90),
              MidiEvent.noteOff(tick: 10, channel: 0, note: 60, velocity: 0),
            ],
          ),
        ]),
      );
      expect(readTicks(bytes, 0), <int>[0, 10]);
    });

    test('empty tracks and an empty sequence are valid files', () {
      final empty = MidiFileWriter.write(sequence(const <MidiTrack>[]));
      expect(ascii.decode(empty.sublist(0, 4)), 'MThd');
      final bytes = MidiFileWriter.write(
        sequence(<MidiTrack>[
          for (var i = 0; i < 3; i++)
            MidiTrack(name: 't$i', channel: i, events: const <MidiEvent>[]),
        ]),
      );
      expect(ByteData.sublistView(bytes, 10, 12).getUint16(0), 3);
      expect(readTicks(bytes, 2), isEmpty);
    });

    test('more tracks than a file can hold is an ArgumentError', () {
      expect(
        () => MidiFileWriter.write(
          sequence(<MidiTrack>[
            for (var i = 0; i < 0x10000; i++)
              MidiTrack(name: '', channel: 0, events: const <MidiEvent>[]),
          ]),
        ),
        throwsArgumentError,
      );
    });

    test('a measure with thousands of voices maps and writes', () {
      final measure = MultiVoiceMeasure();
      for (var v = 1; v <= 3000; v++) {
        measure.addVoice(
          Voice(
            number: v,
            elements: <MusicalElement>[
              Note(
                pitch: Pitch(step: 'C', octave: 3 + v % 4),
                duration: const MusicDuration(DurationType.quarter),
                voice: v,
              ),
            ],
          ),
        );
      }
      final staff = Staff()..add(measure);
      final watch = Stopwatch()..start();
      final bytes = toMidi(staff);
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      expect(bytes.length, greaterThan(3000 * 6));
    });
  });

  group('model', () {
    test('MusicDuration.absoluteValue: closed form, same values', () {
      for (final type in DurationType.values) {
        for (var dots = 0; dots <= 10; dots++) {
          var expected = type.value;
          var dot = type.value / 2;
          for (var i = 0; i < dots; i++) {
            expected += dot;
            dot /= 2;
          }
          expect(MusicDuration(type, dots: dots).absoluteValue, expected);
        }
      }
      expect(
        const MusicDuration(DurationType.quarter, dots: 1 << 62).absoluteValue,
        0.5,
      );
      expect(
        const MusicDuration(DurationType.quarter, dots: -3).absoluteValue,
        0.25,
      );
    });

    test('Pitch.midiNumber with a NaN alteration does not throw', () {
      expect(
        const Pitch(step: 'C', octave: 4, alter: double.nan).midiNumber,
        60,
      );
    });
  });

  group('last-resort guard', () {
    test('converts an unexpected error, counts it and reports it', () {
      ImportGuard.onUnexpectedError = null;
      final seen = <Object>[];
      ImportGuard.onUnexpectedError = (format, error, stack) => seen.add(error);
      expect(
        () => guardImport<void>('Test', () => throw StateError('boom')),
        throwsA(
          isA<NotationImportError>()
              .having((e) => e.cause, 'cause', isA<StateError>())
              .having((e) => e.format, 'format', 'Test'),
        ),
      );
      expect(ImportGuard.unexpectedErrors, 1);
      expect(seen.single, isA<StateError>());
      ImportGuard.unexpectedErrors = 0;
    });

    test('lets FormatExceptions through unchanged', () {
      const original = FormatException('bad');
      expect(
        () => guardImport<void>('Test', () => throw original),
        throwsA(same(original)),
      );
    });

    test('rethrowUnexpected surfaces the original error', () {
      ImportGuard.onUnexpectedError = null;
      ImportGuard.rethrowUnexpected = true;
      try {
        expect(
          () => guardImport<void>('Test', () => throw RangeError('x')),
          throwsRangeError,
        );
      } finally {
        ImportGuard.rethrowUnexpected = false;
        ImportGuard.unexpectedErrors = 0;
      }
    });
  });
}
