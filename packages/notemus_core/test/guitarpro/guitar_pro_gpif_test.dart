// GPIF import (Guitar Pro 6 `.gpx`, Guitar Pro 7/8 `.gp`) and `.gp` export:
// real files (alphaTab's MPL-2.0 feature files), round trips through the
// writer, a hand-built score holding every feature GPIF can express, and
// damaged containers and documents.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

import '../support/model_signature.dart';
import 'support/gp_binary_builder.dart';
import 'support/gp_signature.dart';
import 'support/gpx_builder.dart';

const _fixtures = 'test/fixtures/guitarpro/alphatab';

Uint8List _file(String path) => File('$_fixtures/$path').readAsBytesSync();

Score _read(String path, {bool withNotation = false}) =>
    GuitarProParser.scoreFromBytes(_file(path), withNotation: withNotation);

List<Note> _notes(Staff staff) {
  final out = <Note>[];
  void walk(Iterable<MusicalElement> elements) {
    for (final e in elements) {
      if (e is Note) out.add(e);
      if (e is Chord) out.addAll(e.notes);
      if (e is Tuplet) walk(e.elements);
    }
  }

  for (final m in staff.measures) {
    walk(m.allElements);
  }
  return out;
}

List<T> _all<T>(Staff staff) {
  final out = <T>[];
  void walk(Iterable<MusicalElement> elements) {
    for (final e in elements) {
      if (e is T) out.add(e as T);
      if (e is Tuplet) walk(e.elements);
    }
  }

  for (final m in staff.measures) {
    walk(m.allElements);
  }
  return out;
}

/// Lines of the Guitar Pro signature, with an empty beat (`Space`, which GPIF
/// cannot hold) read as the rest Guitar Pro writes for it.
List<String> _normalized(List<String> lines) => [
  for (final l in lines)
    l.replaceAllMapped(
      RegExp(r'space\(([^)]*)\)'),
      (m) => 'rest(${m[1]},orn:)',
    ),
];

void _expectRoundTrip(Score score, {bool withNotation = false, String? name}) {
  final warnings = <String>[];
  final bytes = GuitarProExporter.scoreToGp(score, warnings: warnings);
  expect(GuitarProParser.detectFormat(bytes), GuitarProFormat.gp);
  final back = GuitarProParser.scoreFromBytes(
    bytes,
    withNotation: withNotation,
  );
  final diff = gpSignatureDiff(score, back);
  final missing = _normalized(diff.missing)..sort();
  final extra = _normalized(diff.extra)..sort();
  expect(
    missing,
    extra,
    reason:
        '${name ?? ''} round trip\n- ${missing.join('\n- ')}\n+ '
        '${extra.join('\n+ ')}\nwarnings: $warnings',
  );
}

void main() {
  late int unexpectedBefore;
  setUp(() => unexpectedBefore = ImportGuard.unexpectedErrors);
  tearDown(
    () => expect(
      ImportGuard.unexpectedErrors,
      unexpectedBefore,
      reason: 'the last-resort guard caught an internal error',
    ),
  );

  final gpifFiles = <File>[
    for (final v in ['gpx', 'gp7', 'gp8'])
      ...Directory('$_fixtures/$v').listSync().whereType<File>(),
  ]..sort((a, b) => a.path.compareTo(b.path));
  final allFiles = <File>[
    for (final v in ['gp3', 'gp4', 'gp5', 'gpx', 'gp7', 'gp8'])
      ...Directory('$_fixtures/$v').listSync().whereType<File>(),
  ]..sort((a, b) => a.path.compareTo(b.path));

  group('real files', () {
    for (final file in gpifFiles) {
      final name = file.path.substring(_fixtures.length + 1);
      test('$name imports and plays', () {
        final warnings = <String>[];
        final bytes = file.readAsBytesSync();
        expect(
          GuitarProParser.detectFormat(bytes),
          name.endsWith('.gpx') ? GuitarProFormat.gpx : GuitarProFormat.gp,
        );
        final score = GuitarProParser.scoreFromBytes(bytes, warnings: warnings);
        expect(warnings, isEmpty);
        for (final staff in score.allStaves.where((s) => s.isTablature)) {
          for (final n in _notes(staff)) {
            final open = staff.effectiveTabTuning.stringNumbered(n.tabString!);
            expect(
              n.pitch.midiNumber,
              open!.midiNumber + staff.capo + n.tabFret!,
            );
          }
        }
        expect(MidiMapper.fromScore(score).tracks, isNotEmpty);
      });
    }

    test('Guitar Pro 6 and 7 saves of the same song read the same', () {
      var compared = 0;
      for (final file in Directory('$_fixtures/gpx').listSync()) {
        // The URI's segments, not the path: Windows separates with '\'.
        final name = file.uri.pathSegments.last.replaceAll('.gpx', '');
        final gp7 = File('$_fixtures/gp7/$name.gp');
        if (!gp7.existsSync()) continue;
        final a = _read('gpx/$name.gpx');
        final b = _read('gp7/$name.gp');
        final diff = gpSignatureDiff(a, b);
        expect(diff.missing, isEmpty, reason: name);
        expect(diff.extra, isEmpty, reason: name);
        compared++;
      }
      expect(compared, greaterThanOrEqualTo(20));
    });

    test('GP5 and Guitar Pro 7 saves of the same song read the same notes', () {
      // Guitar Pro 7 fills incomplete bars with rests, names the track
      // ("S-Gt") and turns GP5's per-note velocities into beat dynamics, so
      // the notes and their techniques are compared.
      for (final name in [
        'dead',
        'hammer',
        'notes',
        'slides',
        'trills',
        'tuplets',
        'vibrato',
        'harmonics',
        // Not 'grace': the two files disagree on one grace note's value.
      ]) {
        final gp5 = _read('gp5/$name.gp5').allStaves.single;
        final gp7 = _read('gp7/$name.gp').allStaves.single;
        String sig(Note n) =>
            '${n.pitch.midiNumber} ${n.duration.type.name} ${n.tabString}/'
            '${n.tabFret} ${n.isGraceNote} ${n.tie} ${n.tabTechniques}';
        expect(
          _notes(gp7).map(sig).toList(),
          _notes(gp5).map(sig).toList(),
          reason: name,
        );
      }
    });

    test('header, tracks, short names', () {
      final score = _read('gp7/score-info.gp');
      expect(score.title, 'Title');
      expect(score.subtitle, 'Subtitle');
      expect(score.composer, 'Music');
      expect(score.lyricist, 'Words');
      expect(score.metadata['artist'], 'Artist');
      expect(score.allStaves.first.abbreviation, 'S-Gt');
    });

    test('tempo changes inside bars', () {
      final staff = _read('gp8/beat-tempo-change.gp').allStaves.first;
      expect(_all<TempoMark>(staff).map((t) => t.bpm), [
        120,
        60,
        100,
        120,
        121,
        120,
        121,
        120,
        121,
      ]);
    });

    test('beat lyrics win over the track lyrics they came from', () {
      final staff = _read('gp7/beat-lyrics.gp').allStaves.single;
      final words = [
        for (final n in _notes(staff))
          if (n.syllables != null) n.syllables!.first.text,
      ];
      expect(words.take(3), ['This', 'is', 'a']);
      expect(words, contains('test file'));
    });

    test('chord diagrams: frets from the lowest string', () {
      final staff = _read('gp7/chords.gp').allStaves.single;
      final c = _all<MusicText>(
        staff,
      ).firstWhere((t) => t.type == TextType.chord && t.text == 'C');
      expect(c.chordShape!.frets, [null, 3, 2, 0, 1, 0]);
    });

    test('spelling: Guitar Pro 7 names the pitch, Guitar Pro 6 hints it', () {
      for (final path in ['gp7/chords.gp', 'gpx/chords.gpx']) {
        final notes = _notes(_read(path).allStaves.single);
        expect(
          notes.where((n) => n.pitch.step == 'E' && n.pitch.alter == -1),
          isNotEmpty,
          reason: path,
        );
      }
    });

    test('anacrusis, directions, accents, repeats', () {
      final pickup = _read('gp7/anacrusis.gp').allStaves.single;
      expect(pickup.measures.first.isImplicit, isTrue);
      expect(pickup.measures.first.number, 0);
      final directions = _read('gp8/directions.gp').allStaves.first;
      expect(_all<RepeatMark>(directions), hasLength(19));
      final accents = _notes(_read('gp7/accentuations.gp').allStaves.single);
      expect(accents.first.tabTechniques!.ghostNote, isTrue);
      expect(accents[1].articulations, [ArticulationType.accent]);
      expect(accents[2].articulations, [ArticulationType.strongAccent]);
      final repeats = _read(
        'gp7/repeat-close-alternate-endings.gp',
      ).allStaves.single;
      expect(
        _all<Barline>(repeats).map((b) => (b.type, b.repeatTimes)),
        contains((BarlineType.repeatBackward, 4)),
      );
      expect(_all<VoltaBracket>(repeats).map((v) => v.label), ['1, 3.', '2.']);
    });
  });

  group('export round trip', () {
    for (final file in allFiles) {
      final name = file.path.substring(_fixtures.length + 1);
      test('$name -> .gp -> model', () {
        final bytes = file.readAsBytesSync();
        _expectRoundTrip(GuitarProParser.scoreFromBytes(bytes), name: name);
        _expectRoundTrip(
          GuitarProParser.scoreFromBytes(bytes, withNotation: true),
          withNotation: true,
          name: '$name (with notation)',
        );
      });
    }

    test('a GP5 song and its .gp export read to the same model', () {
      for (final name in ['effects', 'chords', 'key-signatures', 'tuplets']) {
        final gp5 = _read('gp5/$name.gp5');
        final gp = GuitarProParser.scoreFromBytes(
          GuitarProExporter.scoreToGp(gp5),
        );
        final diff = SigDiff(gp5, gp);
        final missing = diff.missing.where((i) => i.kind != 'space');
        final extra = diff.extra.where(
          (i) => !(i.kind == 'rest' && diff.missing.any((m) => m.key == i.key)),
        );
        expect(missing, isEmpty, reason: '$name\n$diff');
        expect(extra, isEmpty, reason: '$name\n$diff');
      }
    });

    test('a score with every feature GPIF can express', () {
      final score = _everything();
      _expectRoundTrip(score, name: 'everything');
      // A second trip writes the same document.
      final once = GuitarProExporter.scoreToGpif(score);
      final twice = GuitarProExporter.scoreToGpif(
        GuitarProParser.scoreFromBytes(GuitarProExporter.scoreToGp(score)),
      );
      expect(twice, once);
    });

    test('built GP3-GP5 files survive the trip too', () {
      for (final major in [3, 4, 5]) {
        _expectRoundTrip(
          GuitarProParser.scoreFromBytes(
            gpbSimple(
              major,
              lyrics: major >= 4 ? [(1, 'one two-o three four')] : const [],
              headers: [
                GpbHeader(numerator: 4, denominator: 4, repeatStart: true),
                GpbHeader(repeatClose: 3, key: -2, marker: 'B'),
              ],
              bars: [
                [
                  for (var i = 0; i < 4; i++)
                    GpbBeat(
                      notes: [
                        GpbNote(
                          1 + i,
                          i + 1,
                          hammer: i.isEven,
                          dynamic: 3 + i,
                          grace: i == 1
                              ? GpbGrace(fret: 5, transition: 3)
                              : null,
                        ),
                      ],
                    ),
                ],
                [
                  GpbBeat(duration: -1, text: 'x', notes: [GpbNote(6, 0)]),
                  GpbBeat(duration: -1, tempo: 90, rest: true),
                ],
              ],
            ),
          ),
          name: 'GP$major',
        );
      }
    });

    test('a notation-only score becomes tablature on a fitting tuning', () {
      final staff = Staff(
        measures: [
          Measure()
            ..elements.addAll([
              Clef(clefType: ClefType.bass),
              TimeSignature(numerator: 4, denominator: 4),
              Note(
                pitch: const Pitch(step: 'E', octave: 1),
                duration: const Duration(DurationType.half),
              ),
              Chord(
                notes: [
                  Note(
                    pitch: const Pitch(step: 'A', octave: 1),
                    duration: const Duration(DurationType.half),
                  ),
                  Note(
                    pitch: const Pitch(step: 'E', octave: 2),
                    duration: const Duration(DurationType.half),
                  ),
                ],
                duration: const Duration(DurationType.half),
              ),
            ]),
        ],
      );
      final warnings = <String>[];
      final bytes = GuitarProExporter.scoreToGp(
        Score.singleStaff(staff),
        warnings: warnings,
      );
      final back = GuitarProParser.scoreFromBytes(bytes, withNotation: true);
      final notation = back.staffGroups.single.staves.first;
      final tab = back.staffGroups.single.staves.last;
      expect(_notes(notation).map((n) => n.pitch.midiNumber), [28, 33, 40]);
      expect(tab.tabTuning, TabTuning.bassStandard);
      expect(
        notation.measures.first.elements.whereType<Clef>().single.clefType,
        ClefType.bass8vb,
      );
      expect(warnings, contains(contains('no starting tempo')));
    });

    test('what GPIF cannot hold is reported', () {
      final staff = Staff(
        measures: [
          Measure()
            ..elements.addAll([
              Clef(),
              TimeSignature(numerator: 4, denominator: 4),
              TempoMark(beatUnit: DurationType.quarter, bpm: 100),
              Dynamic(type: DynamicType.crescendo, isHairpin: true),
              Note(
                pitch: const Pitch(step: 'C', octave: 4),
                duration: const Duration(DurationType.breve),
              ),
              RepeatMark(type: RepeatType.simile),
            ]),
        ],
      );
      final warnings = <String>[];
      GuitarProExporter.scoreToGp(Score.singleStaff(staff), warnings: warnings);
      expect(warnings, contains(contains('breve')));
      expect(warnings, contains(contains('crescendo')));
      expect(warnings, contains(contains('simile')));
    });

    test('the document and the archive', () {
      final bytes = GuitarProExporter.scoreToGp(_everything());
      final archive = ZipDecoder().decodeBytes(bytes);
      expect(
        archive.files.map((f) => f.name),
        containsAll([
          'VERSION',
          'Content/score.gpif',
          'Content/PartConfiguration',
          'Content/LayoutConfiguration',
        ]),
      );
      final gpif = XmlDocument.parse(
        utf8.decode(archive.findFile('Content/score.gpif')!.content),
      );
      final root = gpif.rootElement;
      expect(root.name.local, 'GPIF');
      for (final section in [
        'Score',
        'MasterTrack',
        'Tracks',
        'MasterBars',
        'Bars',
        'Voices',
        'Beats',
        'Notes',
        'Rhythms',
      ]) {
        expect(root.getElement(section), isNotNull, reason: section);
      }
      // Every id a list names exists.
      Set<String> ids(String list, String item) => {
        for (final e in root.getElement(list)!.findElements(item))
          e.getAttribute('id')!,
      };
      final beats = ids('Beats', 'Beat');
      final notes = ids('Notes', 'Note');
      final rhythms = ids('Rhythms', 'Rhythm');
      for (final v in root.getElement('Voices')!.findElements('Voice')) {
        for (final id in v.getElement('Beats')!.innerText.split(' ')) {
          expect(beats, contains(id));
        }
      }
      for (final b in root.getElement('Beats')!.findElements('Beat')) {
        expect(rhythms, contains(b.getElement('Rhythm')!.getAttribute('ref')));
        final list = b.getElement('Notes')?.innerText.trim();
        if (list == null) continue;
        for (final id in list.split(' ')) {
          expect(notes, contains(id));
        }
      }
    });

    test('NotationConverter writes and reads .gp', () {
      expect(NotationFileFormat.guitarPro.canWrite, isTrue);
      expect(
        NotationFileFormat.fromExtension('song.gp'),
        NotationFileFormat.guitarPro,
      );
      expect(
        NotationFileFormat.fromExtension('song.gpx'),
        NotationFileFormat.guitarPro,
      );
      final bytes = NotationConverter.convert(
        _file('gp5/hammer.gp5'),
        NotationFileFormat.guitarPro,
        NotationFileFormat.guitarPro,
      );
      expect(GuitarProParser.detectFormat(bytes), GuitarProFormat.gp);
      expect(
        NotationParser.parseStaffBytes(bytes).isTablature,
        isTrue,
        reason: 'the bytes entry point detects .gp',
      );
    });
  });

  group('containers', () {
    test('BCFZ with back references and uncompressed BCFS', () {
      final gpif = GuitarProExporter.scoreToGpif(_read('gp5/notes.gp5'));
      final expected = gpSignature(_read('gp5/notes.gp5'));
      for (final bytes in [
        buildGpx(gpif),
        buildGpx(gpif, compress: false),
        bcfzCompressed(gpif, references: false),
      ]) {
        expect(GuitarProParser.detectFormat(bytes), GuitarProFormat.gpx);
        final score = GuitarProParser.scoreFromBytes(bytes);
        expect(
          _normalized(gpSignature(score)).where((l) => !l.startsWith('title')),
          _normalized(expected).where((l) => !l.startsWith('title')),
        );
      }
    });

    test('an .mxl archive is not mistaken for .gp', () {
      final mxl = NotationConverter.convert(
        _file('gp5/notes.gp5'),
        NotationFileFormat.guitarPro,
        NotationFileFormat.mxl,
      );
      expect(GuitarProParser.detectFormat(mxl), isNull);
      expect(
        NotationFileFormat.mxl.canRead &&
            NotationConverter.read(
              mxl,
              NotationFileFormat.mxl,
            ).allStaves.isNotEmpty,
        isTrue,
      );
    });
  });

  group('damaged files', () {
    final gpif = GuitarProExporter.scoreToGpif(_read('gp5/effects.gp5'));

    void rejects(List<int> bytes, [Matcher? matcher]) => expect(
      () => GuitarProParser.scoreFromBytes(bytes),
      matcher ?? throwsFormatException,
    );

    test('BCFZ: bad back reference, empty stream, huge length', () {
      // A back reference before any output.
      rejects([...ascii.encode('BCFZ'), 16, 0, 0, 0, 0xC0, 0xFF, 0xFF, 0xFF]);
      rejects([...ascii.encode('BCFZ'), 16, 0, 0, 0]);
      rejects([
        ...ascii.encode('BCFZ'),
        0xFF,
        0xFF,
        0xFF,
        0x7F,
        0,
      ], throwsA(isA<ImportLimitException>()));
      rejects([...ascii.encode('BCFZ'), 0, 0, 0, 0x80]);
    });

    test('BCFS: missing sectors, no score', () {
      final fs = buildBcfs({'score.gpif': utf8.encode(gpif)});
      // Point the first data block past the end.
      final bad = Uint8List.fromList(fs);
      ByteData.sublistView(
        bad,
      ).setInt32(4 + 0x1000 + 0x94, 99999, Endian.little);
      rejects(bad);
      rejects(buildBcfs({'other.xml': utf8.encode('<x/>')}));
    });

    test('every truncation of a .gpx is a result or a FormatException', () {
      final gpx = _file('gpx/notes.gpx');
      for (var end = 0; end < gpx.length; end += 97) {
        try {
          GuitarProParser.scoreFromBytes(Uint8List.sublistView(gpx, 0, end));
        } on FormatException {
          // fine
        }
      }
    });

    test('.gp: no score, not a ZIP, not GPIF', () {
      rejects(
        ZipEncoder().encodeBytes(
          Archive()..addFile(ArchiveFile.string('Content/x.gpif', '<GPIF/>')),
        ),
      );
      rejects(buildGp('<NotGPIF/>'));
      rejects(buildGp('<GPIF><Tracks/></GPIF>'));
      rejects(buildGp('not xml <<<'));
    });

    test('dangling ids are skipped with a warning', () {
      final doc = gpif.replaceFirst(
        RegExp(r'<Beats>(\d+)'),
        '<Beats>99999 \$1',
      );
      final warnings = <String>[];
      GuitarProParser.scoreFromBytes(buildGp(doc), warnings: warnings);
      expect(warnings, contains(contains('beat 99999')));
    });

    test('a voice reused by every bar cannot amplify the import', () {
      // One voice of 400 beats, named by 2000 bars: 800 000 beats from a few
      // hundred kilobytes.
      final beats = List.filled(400, '0').join(' ');
      final bars = [
        for (var i = 0; i < 2000; i++)
          '<MasterBar><Time>4/4</Time><Bars>0</Bars></MasterBar>',
      ].join();
      final doc =
          '<GPIF><Tracks><Track id="0"><Name>t</Name></Track></Tracks>'
          '<MasterBars>$bars</MasterBars>'
          '<Bars><Bar id="0"><Voices>0 -1 -1 -1</Voices></Bar></Bars>'
          '<Voices><Voice id="0"><Beats>$beats</Beats></Voice></Voices>'
          '<Beats><Beat id="0"><Rhythm ref="0"/></Beat></Beats>'
          '<Rhythms><Rhythm id="0"><NoteValue>Quarter</NoteValue></Rhythm>'
          '</Rhythms></GPIF>';
      rejects(buildGp(doc), throwsA(isA<ImportLimitException>()));
    });

    test('out-of-range values are dropped, not trusted', () {
      final doc = gpif
          .replaceAll('<String>', '<String>9')
          .replaceFirst('<Time>4/4</Time>', '<Time>0/3</Time>');
      final warnings = <String>[];
      final score = GuitarProParser.scoreFromBytes(
        buildGp(doc),
        warnings: warnings,
      );
      expect(score.allStaves, isNotEmpty);
      expect(warnings, contains(contains('string and fret')));
    });
  });
}

/// A GPX file whose BCFZ stream has no back references.
Uint8List bcfzCompressed(String gpif, {required bool references}) =>
    bcfzCompress(
      buildBcfs({'score.gpif': utf8.encode(gpif)}),
      references: references,
    );

/// A two-track score holding everything a `.gp` file can express.
Score _everything() {
  const guitarOpen = [64, 59, 55, 50, 45, 38]; // Drop D
  const bassOpen = [43, 38, 33, 28];
  const steps = ['C', 'C', 'D', 'D', 'E', 'F', 'F', 'G', 'G', 'A', 'A', 'B'];
  const sharp = [0, 1, 0, 1, 0, 0, 1, 0, 1, 0, 1, 0];
  Pitch pitchOf(int midi) => Pitch(
    step: steps[midi % 12],
    octave: midi ~/ 12 - 1,
    alter: sharp[midi % 12].toDouble(),
  );

  Note n(
    int string,
    int fret, {
    DurationType type = DurationType.quarter,
    int dots = 0,
    TabTechniques? t,
    List<ArticulationType> art = const [],
    TieType? tie,
    List<Syllable>? lyric,
    bool grace = false,
    int tremolo = 0,
    List<Ornament> orn = const [],
    int? voice,
    bool bass = false,
  }) => Note(
    pitch: pitchOf(
      bass ? bassOpen[string - 1] + fret : guitarOpen[string - 1] + 2 + fret,
    ),
    duration: Duration(type, dots: dots),
    tabString: string,
    tabFret: fret,
    tabTechniques: t,
    articulations: art,
    tie: tie,
    syllables: lyric,
    isGraceNote: grace,
    tremoloStrokes: tremolo,
    ornaments: orn,
    voice: voice,
  );

  final guitar = Staff(
    lineCount: 6,
    name: 'Lead',
    abbreviation: 'Ld.',
    tabTuning: TabTuning.guitarDropD,
    capo: 2,
  );
  // Bar 1: pickup, tempo, key, dynamics, lyrics, techniques.
  guitar.add(
    Measure(number: 0, isImplicit: true)
      ..elements.addAll([
        Clef(clefType: ClefType.tab6),
        KeySignature(-2, mode: KeyMode.minor),
        TimeSignature(
          numerator: 3,
          denominator: 4,
          displayCommonTimeSignatureGlyphs: false,
        ),
        TempoMark(beatUnit: DurationType.quarter, bpm: 96, text: 'Lento'),
        Barline(type: BarlineType.repeatForward),
        MusicText(text: 'Intro', type: TextType.rehearsal),
        RepeatMark(type: RepeatType.segno),
        Dynamic(type: DynamicType.mp),
        n(
          1,
          5,
          t: const TabTechniques(legato: TabLegato.hammerOn, palmMute: true),
          lyric: const [
            Syllable(text: 'Hel', type: SyllableType.initial),
            Syllable(text: 'Oh'),
          ],
          art: const [ArticulationType.accent],
        ),
        n(
          1,
          6,
          t: const TabTechniques(letRing: true, vibrato: true),
          lyric: const [Syllable(text: 'lo', type: SyllableType.terminal)],
          art: const [ArticulationType.staccato, ArticulationType.downBow],
          tie: TieType.start,
        ),
        n(
          1,
          6,
          tie: TieType.end,
          t: const TabTechniques(
            bend: TabBend(semitones: 1, release: true),
            ghostNote: true,
          ),
        ),
      ]),
  );
  // Bar 2: tuplet, grace notes, chord with diagram, text, tempo change, voice 2.
  final bar2 = MultiVoiceMeasure()..number = 1;
  bar2.addVoice(
    Voice(
      number: 1,
      elements: [
        MusicText(
          text: 'Am',
          type: TextType.chord,
          chordShape: ChordShape.parse('x02210', name: 'Am'),
        ),
        MusicText(text: ' let it ring ', type: TextType.expression),
        Chord(
          notes: [
            n(5, 0, voice: 1),
            n(4, 2, voice: 1),
            n(
              3,
              2,
              voice: 1,
              t: const TabTechniques(harmonic: TabHarmonic.natural),
            ),
          ],
          duration: const Duration(DurationType.quarter),
          voice: 1,
          articulations: const [ArticulationType.upBow],
        ),
        n(
          1,
          10,
          grace: true,
          type: DurationType.sixteenth,
          voice: 1,
          t: const TabTechniques(slide: TabSlide.legato),
        ),
        Tuplet(
          actualNotes: 3,
          normalNotes: 2,
          elements: [
            n(
              1,
              12,
              type: DurationType.eighth,
              voice: 1,
              t: const TabTechniques(tap: true, slap: true),
            ),
            n(
              1,
              14,
              type: DurationType.eighth,
              voice: 1,
              t: const TabTechniques(slide: TabSlide.shift, pop: true),
            ),
            Rest(duration: const Duration(DurationType.eighth)),
          ],
        ),
        TempoMark(beatUnit: DurationType.quarter, bpm: 132),
        Dynamic(type: DynamicType.ff),
        n(
          2,
          3,
          voice: 1,
          tremolo: 2,
          orn: [
            Ornament(
              type: OrnamentType.trill,
              alternatePitch: const Pitch(step: 'F', octave: 4, alter: 1),
            ),
          ],
          t: const TabTechniques(
            deadNote: true,
            harmonic: TabHarmonic.pinch,
            slide: TabSlide.outDownwards,
          ),
          art: const [ArticulationType.strongAccent, ArticulationType.tenuto],
        ),
      ],
    ),
  );
  bar2.addVoice(
    Voice(
      number: 2,
      elements: [
        n(
          6,
          0,
          type: DurationType.half,
          dots: 1,
          voice: 2,
          t: const TabTechniques(
            bend: TabBend(semitones: 2, preBend: true, release: true),
          ),
        ),
      ],
    ),
  );
  bar2.voice1!.elements.add(
    Barline(type: BarlineType.repeatBackward, repeatTimes: 3),
  );
  guitar.add(bar2);
  // Bar 3: ending, time and key change, slides in, artificial harmonic.
  guitar.add(
    Measure(number: 2)
      ..elements.addAll([
        KeySignature(3, mode: KeyMode.major),
        TimeSignature(
          numerator: 6,
          denominator: 8,
          displayCommonTimeSignatureGlyphs: false,
        ),
        VoltaBracket(number: 1, length: 0, label: '1, 2.'),
        n(
          2,
          4,
          type: DurationType.quarter,
          dots: 1,
          t: const TabTechniques(
            slide: TabSlide.inFromBelow,
            harmonic: TabHarmonic.artificial,
          ),
        ),
        n(
          2,
          5,
          type: DurationType.quarter,
          dots: 1,
          t: const TabTechniques(
            slide: TabSlide.inFromAbove,
            legato: TabLegato.pullOff,
          ),
        ),
        RepeatMark(type: RepeatType.dalSegnoAlFine),
        Barline(type: BarlineType.double),
      ]),
  );
  // Bar 4: slide out upwards, pre-bend, the end of a pull-off.
  guitar.add(
    Measure(number: 3)
      ..elements.addAll([
        n(
          2,
          4,
          type: DurationType.half,
          dots: 1,
          t: const TabTechniques(
            slide: TabSlide.outUpwards,
            bend: TabBend(semitones: 3, preBend: true),
          ),
        ),
      ]),
  );

  final bass = Staff(
    lineCount: 4,
    name: 'Bass',
    tabTuning: TabTuning.bassStandard,
  );
  bass
    ..add(
      Measure(number: 0, isImplicit: true)
        ..elements.addAll([
          Clef(clefType: ClefType.tab4),
          KeySignature(-2, mode: KeyMode.minor),
          TimeSignature(
            numerator: 3,
            denominator: 4,
            displayCommonTimeSignatureGlyphs: false,
          ),
          Barline(type: BarlineType.repeatForward),
          MusicText(text: 'Intro', type: TextType.rehearsal),
          RepeatMark(type: RepeatType.segno),
          n(4, 3, type: DurationType.half, dots: 1, bass: true),
        ]),
    )
    ..add(
      Measure(number: 1)
        ..elements.addAll([
          Rest(duration: const Duration(DurationType.half, dots: 1)),
          Barline(type: BarlineType.repeatBackward, repeatTimes: 3),
        ]),
    )
    ..add(
      Measure(number: 2)
        ..elements.addAll([
          KeySignature(3, mode: KeyMode.major),
          TimeSignature(
            numerator: 6,
            denominator: 8,
            displayCommonTimeSignatureGlyphs: false,
          ),
          VoltaBracket(number: 1, length: 0, label: '1, 2.'),
          n(3, 0, type: DurationType.half, dots: 1, bass: true),
          RepeatMark(type: RepeatType.dalSegnoAlFine),
          Barline(type: BarlineType.double),
        ]),
    )
    ..add(
      Measure(number: 3)
        ..elements.addAll([
          Rest(duration: const Duration(DurationType.half, dots: 1)),
        ]),
    );

  return Score(
    title: 'Everything',
    subtitle: 'GPIF round trip',
    composer: 'Composer',
    lyricist: 'Lyricist',
    copyright: '(c) nobody',
    metadata: const {
      'artist': 'Artist',
      'album': 'Album',
      'tabber': 'Tabber',
      'instructions': 'Play it',
    },
    staffGroups: [
      StaffGroup(staves: [guitar]),
      StaffGroup(staves: [bass]),
    ],
  );
}
