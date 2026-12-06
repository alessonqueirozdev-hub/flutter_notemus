// MuseScore import: the hand-written fixtures (every construct, in the
// MuseScore 4, 3 and 2 layouts), the .mscz container, version handling, and
// three OpenScore Lieder files (CC0, see THIRD_PARTY_LICENSES.md).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

import 'support/model_signature.dart';

String _text(String name) =>
    File('test/fixtures/musescore/$name').readAsStringSync();

Uint8List _bytes(String name) =>
    File('test/fixtures/musescore/$name').readAsBytesSync();

/// The elements of voice [number] of a bar, with the bar's own leading
/// elements in front of its first voice.
List<MusicalElement> _voice(Measure m, [int number = 1]) {
  if (m is MultiVoiceMeasure) {
    return [
      if (number == m.voiceNumbers.first) ...m.elements,
      ...?m.getVoice(number)?.elements,
    ];
  }
  return number == 1 ? m.elements : const [];
}

List<MusicalElement> _events(List<MusicalElement> elements) => [
  for (final e in elements)
    if (e is Tuplet)
      ..._events(e.elements)
    else if (e is Note || e is Chord || e is Rest || e is Space)
      e,
];

Uint8List _zip(Map<String, String> files) {
  final archive = Archive();
  files.forEach((name, content) {
    archive.addFile(ArchiveFile.bytes(name, utf8.encode(content)));
  });
  return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
}

void main() {
  group('MuseScore 4 kitchen sink', () {
    late Score score;
    final warnings = <String>[];
    setUpAll(
      () => score = MuseScoreParser.scoreFromMscx(
        _text('kitchen_sink_v4.mscx'),
        warnings: warnings,
      ),
    );

    Measure bar(int staff, int measure) =>
        score.allStaves[staff].measures[measure];

    test('metadata', () {
      expect(score.title, 'Kitchen Sink');
      expect(score.subtitle, 'Every construct, once');
      expect(score.composer, 'A. Composer');
      expect(score.lyricist, 'L. Lyricist');
      expect(score.arranger, 'B. Arranger');
      expect(score.copyright, 'CC0');
    });

    test('parts, groups, names, transposition, tablature', () {
      expect(score.staffGroups.map((g) => g.staves.length), [2, 2, 1]);
      final voices = score.staffGroups[0];
      expect(voices.bracket, BracketType.bracket);
      expect(voices.connectBarlines, isFalse);
      final piano = score.staffGroups[1];
      expect(piano.bracket, BracketType.brace);
      expect(piano.name, 'Piano');
      expect(piano.abbreviation, 'Pno.');
      expect(piano.connectBarlines, isTrue);
      final staves = score.allStaves;
      expect(staves[0].name, 'Soprano');
      expect(staves[0].abbreviation, 'S.');
      expect(staves[1].name, 'Clarinet in B♭');
      expect(staves[1].transposition!.chromatic, -2);
      expect(staves[1].transposition!.diatonic, -1);
      expect(staves[2].name, isNull);
      final guitar = staves[4];
      expect(guitar.isTablature, isTrue);
      expect(guitar.lineCount, 6);
      expect(
        guitar.tabTuning!.strings.first.pitch,
        const Pitch(step: 'E', octave: 4),
      );
      expect(
        guitar.tabTuning!.strings.last.pitch,
        const Pitch(step: 'E', octave: 2),
      );
    });

    test('pickup, numbering, repeats, voltas, jumps, breaks', () {
      final soprano = score.allStaves[0].measures;
      expect(soprano[0].isImplicit, isTrue);
      expect(soprano[0].number, 0);
      expect(soprano.skip(1).map((m) => m.number), [1, 2, 3, 4]);
      // Bar properties live on the first staff and apply to every staff.
      expect(score.allStaves[3].measures[0].isImplicit, isTrue);
      expect(
        _voice(bar(0, 1)).whereType<Barline>().single.type,
        BarlineType.repeatForward,
      );
      expect(
        _voice(bar(2, 2)).whereType<Barline>().single.type,
        BarlineType.repeatBackward,
      );
      // Volta 1 opens and closes on bar 2; volta 2 is open on bar 3.
      final v1 = _voice(bar(0, 2)).whereType<VoltaBracket>().toList();
      expect(v1.map((v) => (v.number, v.label, v.hasOpenEnd)), [
        (1, null, true),
        (1, null, false),
      ]);
      final v2 = _voice(bar(4, 3)).whereType<VoltaBracket>().toList();
      expect(v2.map((v) => (v.number, v.hasOpenEnd)), [(2, true), (2, true)]);
      final jump = _voice(bar(0, 3)).whereType<RepeatMark>().single;
      expect(jump.type, RepeatType.daCapoAlFine);
      expect(jump.label, 'D.C. al Fine');
      // At the end of the bar, after its music.
      expect(
        _voice(bar(0, 3)).indexOf(jump),
        greaterThan(_voice(bar(0, 3)).indexWhere((e) => e is Note)),
      );
      expect(
        _voice(bar(0, 4)).whereType<RepeatMark>().single.type,
        RepeatType.fine,
      );
      expect(soprano[4].breakBefore, MeasureBreak.system);
      expect(score.allStaves[4].measures[4].breakBefore, MeasureBreak.system);
      expect(
        _voice(bar(1, 4)).whereType<Barline>().single.type,
        BarlineType.final_,
      );
    });

    test('opening signs, clefs and their changes', () {
      final first = _voice(bar(0, 0));
      expect(first.whereType<KeySignature>().single.count, 1);
      final time = first.whereType<TimeSignature>().single;
      expect((time.numerator, time.denominator), (4, 4));
      expect(time.displayCommonTimeSignatureGlyphs, isTrue);
      // The clarinet is written a major second above concert pitch.
      expect(_voice(bar(1, 0)).whereType<KeySignature>().single.count, 3);
      // A treble staff keeps its clef implicit; the bass staff names it.
      expect(first.whereType<Clef>(), isEmpty);
      expect(
        _voice(bar(3, 0)).whereType<Clef>().single.clefType,
        ClefType.bass,
      );
      final change = _voice(bar(3, 2));
      expect(change.whereType<Clef>().single.clefType, ClefType.treble);
      // After the first half note.
      expect(
        change.indexWhere((e) => e is Clef),
        change.indexWhere((e) => e is Note) + 1,
      );
      expect(
        _voice(bar(3, 3)).whereType<Clef>().single.clefType,
        ClefType.bass,
      );
      expect(
        _voice(bar(4, 0)).whereType<Clef>().single.clefType,
        ClefType.tab6,
      );
    });

    test('tempo, dynamics, hairpins, texts', () {
      final tempo = _voice(bar(0, 0)).whereType<TempoMark>().single;
      expect(tempo.text, 'Allegro');
      expect(tempo.bpm, 120);
      expect(tempo.beatUnit, DurationType.quarter);
      final m1 = _voice(bar(0, 1));
      expect(m1.whereType<Dynamic>().map((d) => (d.type, d.isHairpin)), [
        (DynamicType.p, false),
        (DynamicType.crescendo, true),
      ]);
      final m2 = _voice(bar(0, 2));
      final dolce = m2.whereType<MusicText>().firstWhere(
        (t) => t.text == 'dolce',
      );
      expect(dolce.placement, TextPlacement.below);
      expect(
        m2.whereType<MusicText>().firstWhere((t) => t.text == 'A').type,
        TextType.rehearsal,
      );
      // The breath follows the last note.
      expect(m2[m2.lastIndexWhere((e) => e is Note) + 1], isA<Breath>());
      expect(
        _voice(bar(2, 2)).whereType<OctaveMark>().single.type,
        OctaveType.va8,
      );
    });

    test('notes: pitch, lyrics, slurs, ties, tuplets, beams, accidentals', () {
      final pickup = _events(_voice(bar(0, 0))).single as Note;
      expect(pickup.pitch, const Pitch(step: 'D', octave: 5));
      expect(pickup.syllables!.single.text, 'Oh');

      final m1 = _voice(bar(0, 1));
      final notes = _events(m1).whereType<Note>().toList();
      expect(notes.first.duration, const Duration(DurationType.half));
      expect(notes.first.syllables!.map((s) => (s.text, s.type, s.italic)), [
        ('Hap', SyllableType.initial, false),
        ('Glad', SyllableType.single, true),
      ]);
      expect(notes.first.slurs.single.type, SlurType.start);
      final tuplet = m1.whereType<Tuplet>().single;
      expect((tuplet.actualNotes, tuplet.normalNotes), (3, 2));
      final inner = tuplet.elements.whereType<Note>().toList();
      expect(inner.map((n) => n.beam), [
        BeamType.start,
        BeamType.inner,
        BeamType.end,
      ]);
      expect(inner.last.slurs.single.type, SlurType.end);
      expect(inner.last.pitch.accidentalType, AccidentalType.natural);
      expect(
        inner.last.accidentalParenthesis,
        AccidentalParenthesis.parentheses,
      );
      expect(bar(0, 1).currentMusicalValue, closeTo(1.0, 1e-9));

      final m2 = _events(_voice(bar(0, 2))).cast<Note>();
      expect(m2.map((n) => n.tie), [TieType.start, TieType.end, null, null]);
      expect(m2.first.ornaments.single.type, OrnamentType.fermata);
      expect(m2.elementAt(2).isGraceNote, isTrue);
      final fSharp = m2.last;
      expect(fSharp.pitch, const Pitch(step: 'F', octave: 5, alter: 1));
      expect(fSharp.pitch.accidentalType, AccidentalType.sharp);
      expect(fSharp.articulations, [
        ArticulationType.staccato,
        ArticulationType.accent,
      ]);
      expect(
        (_events(_voice(bar(0, 3))).single as Note).ornaments.single.type,
        OrnamentType.trillSharp,
      );
    });

    test('transposing staff: written pitch', () {
      final note = _events(_voice(bar(1, 1))).single as Note;
      expect(note.pitch, const Pitch(step: 'D', octave: 5));
    });

    test('piano: chords, voices, gaps, cross-staff, arpeggio, tremolo', () {
      final m1 = bar(2, 1) as MultiVoiceMeasure;
      expect(m1.voiceNumbers, [1, 2]);
      final upper = _events(_voice(m1));
      expect(upper.first, isA<Chord>());
      expect((upper.first as Chord).notes.map((n) => n.pitch.step), ['C', 'E']);
      final lower = _events(_voice(m1, 2));
      expect(lower.first, isA<Space>());
      expect(
        (lower.first as Space).duration,
        const Duration(DurationType.half),
      );
      expect((lower.last as Note).voice, 2);
      final chord = _events(_voice(bar(2, 2))).single as Chord;
      expect(chord.ornaments.single.type, OrnamentType.arpeggio);
      expect((_events(_voice(bar(2, 3))).single as Note).tremoloStrokes, 2);
      expect((_events(_voice(bar(3, 1))).single as Note).crossStaffMove, -1);
    });

    test('nested tuplets', () {
      final outer = _voice(bar(3, 3)).whereType<Tuplet>().single;
      expect((outer.actualNotes, outer.normalNotes), (3, 2));
      expect(outer.elements.whereType<Tuplet>().single.elements.length, 3);
      expect(bar(3, 3).currentMusicalValue, closeTo(1.0, 1e-9));
    });

    test('tablature: fret and string', () {
      final chord = _events(_voice(bar(4, 1))).single as Chord;
      expect(chord.notes.map((n) => (n.tabFret, n.tabString)), [
        (0, 6),
        (2, 5),
      ]);
    });

    test('no warnings', () => expect(warnings, isEmpty));
  });

  group('MuseScore 3', () {
    late Score score;
    setUpAll(
      () => score = MuseScoreParser.scoreFromMscx(_text('small_v3.mscx')),
    );

    test('titles from metadata', () {
      expect(score.title, 'Suite');
      expect(score.subtitle, 'Second Movement');
      expect(score.composer, 'C. Composer');
    });

    test('SMuFL characters in tempo and dynamic text', () {
      final m1 = _voice(score.allStaves.single.measures[0]);
      final tempo = m1.whereType<TempoMark>().single;
      expect(
        (tempo.beatUnit, tempo.bpm, tempo.text),
        (DurationType.quarter, 60, null),
      );
      expect(m1.whereType<Dynamic>().single.type, DynamicType.p);
      expect(m1.whereType<MusicText>().single.text, 'cresc.');
    });

    test('key with mode, ornaments as articulations, ties, fermata', () {
      final m1 = _voice(score.allStaves.single.measures[0]);
      final key = m1.whereType<KeySignature>().single;
      expect((key.count, key.mode), (-2, KeyMode.minor));
      final note = _events(m1).single as Note;
      expect(note.pitch, const Pitch(step: 'B', octave: 4, alter: -1));
      expect(note.duration, const Duration(DurationType.half, dots: 1));
      expect(note.ornaments.single.type, OrnamentType.mordent);
      expect(note.articulations, [ArticulationType.tenuto]);
      expect(note.tie, TieType.start);
      final m2 = _events(_voice(score.allStaves.single.measures[1]));
      expect((m2.first as Note).tie, TieType.end);
      expect(
        (m2.last as Rest).ornaments.single.type,
        OrnamentType.fermataBelow,
      );
    });
  });

  group('MuseScore 2', () {
    late Score score;
    setUpAll(
      () => score = MuseScoreParser.scoreFromMscx(_text('small_v2.mscx')),
    );

    test('ids, ticks and tracks', () {
      final staff = score.allStaves.single;
      expect(score.title, 'Old Song');
      final m1 = staff.measures[0] as MultiVoiceMeasure;
      expect(m1.voiceNumbers, [1, 2]);
      final upper = _voice(m1);
      expect(upper.whereType<Dynamic>().single.type, DynamicType.diminuendo);
      final tuplet = upper.whereType<Tuplet>().single;
      final inner = tuplet.elements.cast<Note>();
      expect(inner.map((n) => n.slurs.map((s) => s.type.name).join()), [
        'start',
        '',
        'end',
      ]);
      final quarter = _events(upper).last as Note;
      expect(quarter.tie, TieType.start);
      expect(quarter.articulations, [ArticulationType.staccato]);
      expect(
        (_events(_voice(m1, 2)).single as Rest).duration,
        const Duration(DurationType.half),
      );
      final m2 = _voice(staff.measures[1]);
      expect((_events(m2).first as Note).tie, TieType.end);
      expect(
        (_events(m2).last as Rest).ornaments.single.type,
        OrnamentType.fermata,
      );
      expect(m2.whereType<Barline>().single.type, BarlineType.final_);
    });
  });

  group('versions and malformed documents', () {
    test('MuseScore 1 is refused', () {
      expect(
        () => MuseScoreParser.scoreFromMscx(_text('legacy_v1.mscx')),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('MuseScore 1.x'),
          ),
        ),
      );
    });

    test('wrong root, no score, no staff', () {
      for (final source in [
        '<score-partwise/>',
        '<museScore version="4.60"/>',
        '<museScore version="4.60"><Score><Division>480</Division></Score>'
            '</museScore>',
        '<museScore version="4.60"><Score><Division>0</Division></Score>'
            '</museScore>',
      ]) {
        expect(
          () => MuseScoreParser.scoreFromMscx(source),
          throwsFormatException,
          reason: source,
        );
      }
    });

    test('a version newer than 4 is read as 4, with a warning', () {
      final warnings = <String>[];
      final source = _text(
        'kitchen_sink_v4.mscx',
      ).replaceFirst('version="4.60"', 'version="5.00"');
      final score = MuseScoreParser.scoreFromMscx(source, warnings: warnings);
      expect(score.allStaves, hasLength(5));
      expect(warnings.single, contains('newer than 4.x'));
    });
  });

  group('.mscz', () {
    test('reads the .mscx its container names', () {
      final bytes = _zip({
        'score_style.mss': '<museScore/>',
        'META-INF/container.xml':
            '<container><rootfiles>'
            '<rootfile full-path="score_style.mss"/>'
            '<rootfile full-path="Song.mscx"/>'
            '</rootfiles></container>',
        'Song.mscx': _text('small_v3.mscx'),
      });
      expect(MuseScoreParser.isMscz(bytes), isTrue);
      expect(MuseScoreParser.scoreFromMscz(bytes).title, 'Suite');
      expect(MuseScoreParser.scoreFromBytes(bytes).title, 'Suite');
    });

    test('without a container (MuseScore always writes one)', () {
      final bytes = _zip({'a/Song.mscx': _text('small_v2.mscx')});
      expect(
        () => MuseScoreParser.scoreFromBytes(bytes),
        throwsFormatException,
      );
    });

    test('a container naming a missing file, or no .mscx', () {
      expect(
        () => MuseScoreParser.scoreFromBytes(
          _zip({
            'META-INF/container.xml':
                '<container><rootfiles><rootfile full-path="x.mscx"/>'
                '</rootfiles></container>',
          }),
        ),
        throwsFormatException,
      );
      expect(
        () => MuseScoreParser.scoreFromBytes(_zip({'readme.txt': 'hi'})),
        throwsFormatException,
      );
      expect(
        () => MuseScoreParser.scoreFromBytes([0x50, 0x4b, 0x03, 0x04, 1, 2]),
        throwsFormatException,
      );
    });

    test('zip bombs stop at the limit', () {
      final archive = Archive()
        ..addFile(
          ArchiveFile.string(
            'META-INF/container.xml',
            '<container><rootfiles><rootfile full-path="score.mscx"/>'
                '</rootfiles></container>',
          ),
        )
        ..addFile(ArchiveFile.bytes('score.mscx', Uint8List(8 * 1024 * 1024)));
      final bomb = ZipEncoder().encodeBytes(archive);
      expect(
        () => MuseScoreParser.scoreFromBytes(
          bomb,
          limits: const ImportLimits(maxEntryBytes: 1024 * 1024),
        ),
        throwsA(isA<ImportLimitException>()),
      );
    });
  });

  group('format detection and the converter', () {
    test('NotationParser', () {
      final source = _text('small_v3.mscx');
      expect(NotationParser.detectFormat(source), NotationFormat.museScore);
      final staff = NotationParser.parseStaff(source);
      expect(staff.measures, hasLength(2));
      expect(
        MuseScoreParser.parseStaff(source, staffIndex: 3).measures,
        isEmpty,
      );
    });

    test('NotationConverter reads and writes .mscx and .mscz', () {
      expect(
        NotationFileFormat.fromExtension('song.mscz'),
        NotationFileFormat.mscz,
      );
      expect(NotationFileFormat.fromExtension('MSCX'), NotationFileFormat.mscx);
      final mscx = utf8.encode(_text('small_v3.mscx'));
      final mei = NotationConverter.convert(
        mscx,
        NotationFileFormat.mscx,
        NotationFileFormat.mei,
      );
      final back = NotationConverter.convert(
        mei,
        NotationFileFormat.mei,
        NotationFileFormat.mscz,
      );
      expect(MuseScoreParser.isMscz(back), isTrue);
      expect(
        NotationConverter.read(back, NotationFileFormat.mscz).title,
        'Suite',
      );
    });
  });

  group('OpenScore Lieder (CC0)', () {
    test('Die Tanne: MuseScore 3 and 4 read the same music', () {
      final warnings = <String>[];
      final v3 = MuseScoreParser.scoreFromBytes(
        _bytes('lieder_die_tanne_v3.mscx'),
        warnings: warnings,
      );
      final v4 = MuseScoreParser.scoreFromBytes(
        _bytes('lieder_die_tanne_v4.mscz'),
        warnings: warnings,
      );
      expect(v3.allStaves, hasLength(3));
      expect(v4.title, v3.title);
      final diff = SigDiff(v3, v4);
      expect(diff.agreement, greaterThan(0.98), reason: diff.toString());
    });

    test('Das Wandern (MuseScore 2) reads every bar', () {
      final score = MuseScoreParser.scoreFromBytes(
        _bytes('lieder_das_wandern_v2.mscx'),
      );
      expect(score.allStaves, hasLength(3));
      for (final staff in score.allStaves) {
        var meter = 1.0;
        for (final measure in staff.measures) {
          final time = measure.allElements.whereType<TimeSignature>();
          if (time.isNotEmpty) meter = time.first.measureValue;
          if (measure.isImplicit || measure.isIrregular) continue;
          expect(
            measure.currentMusicalValue,
            closeTo(meter, 1e-9),
            reason: 'bar ${measure.number}',
          );
        }
      }
    });
  });
}
