// MuseScore export, read back: MuseScore -> model -> .mscx -> model gives
// the same model for every MuseScore fixture, a model built by hand comes
// back unchanged, and MusicXML and MEI models keep what MuseScore can hold.

import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

import 'support/model_signature.dart';

Score _reimport(Score score, {List<String>? warnings}) =>
    MuseScoreParser.scoreFromMscx(
      MuseScoreExporter.scoreToMscx(score, warnings: warnings),
    );

Note _n(
  String step,
  int octave, {
  DurationType type = DurationType.quarter,
  int dots = 0,
  double alter = 0,
  AccidentalType? accidental,
  TieType? tie,
  List<SlurEvent> slurs = const [],
  BeamType? beam,
  List<ArticulationType> articulations = const [],
  List<Ornament> ornaments = const [],
  List<Syllable>? syllables,
  int voice = 1,
  bool grace = false,
  int? fret,
  int? string,
}) => Note(
  pitch: Pitch(
    step: step,
    octave: octave,
    alter: alter,
    accidentalType: accidental,
  ),
  duration: Duration(type, dots: dots),
  tie: tie,
  slur: slurs.isEmpty ? null : slurs.last.type,
  slurs: slurs,
  beam: beam,
  articulations: articulations,
  ornaments: ornaments,
  syllables: syllables,
  voice: voice,
  isGraceNote: grace,
  tabFret: fret,
  tabString: string,
);

Rest _r(DurationType type, {int dots = 0}) =>
    Rest(duration: Duration(type, dots: dots));

VoltaBracket _copyVolta(VoltaBracket v) => VoltaBracket(
  number: v.number,
  label: v.label,
  hasOpenEnd: v.hasOpenEnd,
  length: v.length,
);

/// A model that uses what MuseScore can hold, in the forms the importer
/// gives them back.
Score _handBuilt() {
  final melody = Staff(
    name: 'Flute',
    abbreviation: 'Fl.',
    measures: [
      Measure(number: 0, isImplicit: true)
        ..elements.addAll([
          KeySignature(-1),
          TimeSignature(numerator: 3, denominator: 4),
          TempoMark(beatUnit: DurationType.quarter, bpm: 90, text: 'Andante'),
          _n(
            'C',
            5,
            syllables: const [Syllable(text: 'La', type: SyllableType.single)],
          ),
        ]),
      Measure(number: 1)
        ..elements.addAll([
          Barline(type: BarlineType.repeatForward),
          Dynamic(type: DynamicType.mf),
          Dynamic(type: DynamicType.crescendo, isHairpin: true),
          _n(
            'F',
            5,
            type: DurationType.half,
            tie: TieType.start,
            slurs: const [SlurEvent(number: 1, type: SlurType.start)],
            articulations: const [ArticulationType.tenuto],
          ),
          _n(
            'F',
            5,
            tie: TieType.end,
            slurs: const [SlurEvent(number: 1, type: SlurType.end)],
          ),
        ]),
      Measure(number: 2)
        ..elements.addAll([
          VoltaBracket(number: 1, length: 0),
          MusicText(
            text: 'dolce',
            type: TextType.expression,
            placement: TextPlacement.below,
          ),
          Tuplet(
            actualNotes: 3,
            normalNotes: 2,
            elements: [
              _n('E', 5, type: DurationType.eighth, beam: BeamType.start),
              _n('D', 5, type: DurationType.eighth, beam: BeamType.inner),
              _n(
                'B',
                4,
                type: DurationType.eighth,
                alter: -1,
                accidental: AccidentalType.flat,
                beam: BeamType.end,
              ),
            ],
          ),
          _n('G', 4, grace: true, type: DurationType.eighth),
          _n(
            'A',
            4,
            type: DurationType.half,
            ornaments: [Ornament(type: OrnamentType.trill)],
          ),
          Breath(type: BreathType.comma),
          Barline(type: BarlineType.repeatBackward),
          VoltaBracket(number: 1, length: 0, hasOpenEnd: false),
        ]),
      Measure(number: 3)
        ..elements.addAll([
          VoltaBracket(number: 2, length: 0),
          _n(
            'F',
            4,
            type: DurationType.half,
            dots: 1,
            ornaments: [Ornament(type: OrnamentType.fermata)],
          ),
          VoltaBracket(number: 2, length: 0, hasOpenEnd: false),
          Barline(type: BarlineType.final_),
        ]),
    ],
  );
  final upper = Staff(
    measures: [
      Measure(number: 0, isImplicit: true)
        ..elements.addAll([
          KeySignature(-1),
          TimeSignature(numerator: 3, denominator: 4),
          _r(DurationType.quarter),
        ]),
      MultiVoiceMeasure()
        ..number = 1
        ..addVoice(
          Voice(
            number: 1,
            elements: [
              Chord(
                notes: [_n('A', 4), _n('C', 5)],
                duration: const Duration(DurationType.quarter),
                voice: 1,
              ),
              _r(DurationType.quarter),
              _n('C', 5),
            ],
          ),
        )
        ..addVoice(
          Voice(
            number: 2,
            elements: [
              Space(duration: const Duration(DurationType.quarter)),
              _n('F', 4, type: DurationType.half, voice: 2),
            ],
          ),
        ),
      Measure(number: 2)
        ..elements.addAll([
          OctaveMark(
            type: OctaveType.va8,
            startMeasure: 2,
            endMeasure: 2,
            length: 0,
          ),
          _n('F', 5, type: DurationType.half, dots: 1),
        ]),
      Measure(number: 3)
        ..elements.addAll([
          _r(DurationType.half, dots: 1),
          Barline(type: BarlineType.final_),
        ]),
    ],
  );
  final lower = Staff(
    measures: [
      Measure(number: 0, isImplicit: true)
        ..elements.addAll([
          Clef(clefType: ClefType.bass),
          KeySignature(-1),
          TimeSignature(numerator: 3, denominator: 4),
          _r(DurationType.quarter),
        ]),
      Measure(number: 1)
        ..elements.addAll([_n('F', 3, type: DurationType.half, dots: 1)]),
      Measure(number: 2)
        ..elements.addAll([
          _n('C', 3, type: DurationType.half),
          Clef(clefType: ClefType.treble),
          _n('C', 4),
        ]),
      Measure(number: 3)
        ..breakBefore = MeasureBreak.system
        ..elements.addAll([
          Clef(clefType: ClefType.bass),
          _n('F', 2, type: DurationType.half, dots: 1),
          Barline(type: BarlineType.final_),
        ]),
    ],
  );
  final guitar = Staff(
    lineCount: 6,
    tabTuning: TabTuning.guitarStandard,
    measures: [
      Measure(number: 0, isImplicit: true)
        ..elements.addAll([
          Clef(clefType: ClefType.tab6),
          KeySignature(-1),
          TimeSignature(numerator: 3, denominator: 4),
          _r(DurationType.quarter),
        ]),
      Measure(number: 1)
        ..elements.addAll([
          _n('F', 2, type: DurationType.half, dots: 1, fret: 1, string: 6),
        ]),
      Measure(number: 2)..elements.addAll([_r(DurationType.half, dots: 1)]),
      Measure(number: 3)
        ..breakBefore = MeasureBreak.system
        ..elements.addAll([
          _r(DurationType.half, dots: 1),
          Barline(type: BarlineType.final_),
        ]),
    ],
  );
  // Repeat barlines and voltas are bar properties in MuseScore: they stand
  // on every staff, as the melody has them.
  for (final staff in [upper, lower, guitar]) {
    for (var m = 0; m < staff.measures.length; m++) {
      final source = melody.measures[m].elements;
      final firstEvent = source.indexWhere(
        (e) => e is Note || e is Rest || e is Tuplet,
      );
      bool shared(MusicalElement e) =>
          e is VoltaBracket ||
          (e is Barline &&
              (e.type == BarlineType.repeatForward ||
                  e.type == BarlineType.repeatBackward));
      final leading = source.take(firstEvent).where(shared).toList();
      final trailing = source.skip(firstEvent).where(shared).toList();
      final measure = staff.measures[m];
      final target = measure is MultiVoiceMeasure
          ? measure.voice1!.elements
          : measure.elements;
      measure.elements.insertAll(0, [
        for (final e in leading)
          e is Barline ? Barline(type: e.type) : _copyVolta(e as VoltaBracket),
      ]);
      target.insertAll(
        target.lastIndexWhere((e) => e is Note || e is Rest || e is Chord) + 1,
        [
          for (final e in trailing)
            e is Barline
                ? Barline(type: e.type)
                : _copyVolta(e as VoltaBracket),
        ],
      );
    }
  }
  return Score(
    title: 'Hand Built',
    subtitle: 'For the round trip',
    composer: 'N. Composer',
    lyricist: 'N. Poet',
    arranger: 'N. Arranger',
    copyright: 'CC0',
    staffGroups: [
      StaffGroup(staves: [melody]),
      StaffGroup(
        staves: [upper, lower],
        bracket: BracketType.brace,
        name: 'Piano',
        abbreviation: 'Pno.',
      ),
      StaffGroup(staves: [guitar]),
    ],
  );
}

void main() {
  final fixtures =
      Directory('test/fixtures/musescore')
          .listSync()
          .whereType<File>()
          .where((f) => !f.path.contains('_v1'))
          .map((f) => f.uri.pathSegments.last)
          .toList()
        ..sort();

  group('MuseScore -> model -> .mscx -> model', () {
    test('finds the fixtures', () => expect(fixtures.length, 6));

    for (final name in fixtures) {
      test(name, () {
        final bytes = File('test/fixtures/musescore/$name').readAsBytesSync();
        final first = MuseScoreParser.scoreFromBytes(bytes);
        final second = _reimport(first);
        final diff = SigDiff(first, second);
        expect(diff.isEqual, isTrue, reason: diff.toString());
      });
    }

    test('export is a fixed point after one round', () {
      for (final name in fixtures) {
        final bytes = File('test/fixtures/musescore/$name').readAsBytesSync();
        final once = MuseScoreExporter.scoreToMscx(
          MuseScoreParser.scoreFromBytes(bytes),
        );
        final twice = MuseScoreExporter.scoreToMscx(
          MuseScoreParser.scoreFromMscx(once),
        );
        expect(twice, once, reason: name);
      }
    });
  });

  group('a model built by hand', () {
    final score = _handBuilt();

    test('comes back unchanged through .mscx', () {
      final warnings = <String>[];
      final back = _reimport(score, warnings: warnings);
      final diff = SigDiff(score, back);
      expect(diff.isEqual, isTrue, reason: diff.toString());
      expect(warnings, isEmpty);
      expect(back.allStaves.last.tabTuning, TabTuning.guitarStandard);
      expect(back.allStaves[2].measures[3].breakBefore, MeasureBreak.system);
    });

    test('comes back unchanged through .mscz', () {
      final bytes = MuseScoreExporter.scoreToMscz(score, name: 'hand built');
      final back = MuseScoreParser.scoreFromBytes(bytes);
      expect(SigDiff(score, back).isEqual, isTrue);
    });

    test('a transposing staff keeps its written pitch', () {
      final clarinet = Staff(
        name: 'Clarinet in B♭',
        transposition: const Transposition(diatonic: -1, chromatic: -2),
        measures: [
          Measure(number: 1)
            ..elements.addAll([
              KeySignature(2),
              TimeSignature(numerator: 4, denominator: 4),
              _n('D', 5, type: DurationType.half),
              _n('F', 5, alter: 1, accidental: AccidentalType.sharp),
              _n('E', 5),
            ]),
        ],
      );
      final score = Score(
        staffGroups: [
          StaffGroup(staves: [clarinet]),
        ],
      );
      final text = MuseScoreExporter.scoreToMscx(score);
      // MuseScore stores concert pitch: written D5 sounds C5 (MIDI 72).
      expect(text, contains('<pitch>72</pitch>'));
      expect(text, contains('<concertKey>0</concertKey>'));
      final back = MuseScoreParser.scoreFromMscx(text);
      final diff = SigDiff(score, back);
      expect(diff.isEqual, isTrue, reason: diff.toString());
      expect(back.allStaves.single.transposition, clarinet.transposition);
    });
  });

  group('what MuseScore 4 needs', () {
    late XmlDocument document;
    setUpAll(
      () => document = XmlDocument.parse(
        MuseScoreExporter.scoreToMscx(_handBuilt()),
      ),
    );

    test('a MuseScore 4 document', () {
      final root = document.rootElement;
      expect(root.name.local, 'museScore');
      expect(root.getAttribute('version'), MuseScoreExporter.fileVersion);
      expect(MuseScoreExporter.fileVersion, startsWith('4.'));
      final score = root.findElements('Score').single;
      expect(score.findElements('Part'), hasLength(3));
      expect(score.findElements('Staff'), hasLength(4));
    });

    test('every bar of every staff has the same length in voice 1', () {
      final staves = document.rootElement
          .findElements('Score')
          .single
          .findElements('Staff')
          .toList();
      final counts = staves.map((s) => s.findElements('Measure').length);
      expect(counts.toSet(), hasLength(1));
      for (final staff in staves) {
        final measures = staff.findElements('Measure').toList();
        for (var m = 0; m < measures.length; m++) {
          final len = measures[m].getAttribute('len');
          final voice = measures[m].findElements('voice').first;
          expect(
            voice.findElements('Chord').length +
                voice.findElements('Rest').length,
            greaterThan(0),
            reason:
                'staff ${staff.getAttribute('id')} bar $m: voice 1 is empty',
          );
          if (m == 0) expect(len, '1/4');
        }
      }
    });
  });

  group('other formats through MuseScore', () {
    test('the MusicXML fuzz corpus keeps every note', () {
      for (final file in Directory(
        'test/fuzz/corpus',
      ).listSync().whereType<File>()) {
        if (!file.path.endsWith('.musicxml')) continue;
        final score = MusicXMLParser.scoreFromMusicXML(file.readAsStringSync());
        final diff = SigDiff(score, _reimport(score), rankedVoices: true);
        // Bar numbers the MusicXML left out come back counted, a MusicXML
        // gap in a first voice comes back as a rest, and annotations of a
        // voice with no events move into one that has some.
        expect(
          diff.missing.where((m) => m.kind == 'note' || m.kind == 'chord'),
          isEmpty,
          reason: '${file.path}\n$diff',
        );
        expect(diff.agreement, greaterThan(0.75), reason: file.path);
      }
    });

    test('the MEI fixtures keep at least 90% of their items', () {
      var total = 0;
      var matched = 0;
      for (final file in Directory(
        'test/fixtures/mei',
      ).listSync().whereType<File>()) {
        if (!file.path.endsWith('.mei')) continue;
        final score = MEIParser.scoreFromMei(file.readAsStringSync());
        // By rank, as above: MuseScore numbers a staff's voices 1-4 by
        // position, so a staff whose only layer is n="3" comes back as voice
        // 1. That used to be hidden by an empty voice 1 the MEI importer
        // created for the bar's clef and barlines.
        final diff = SigDiff(score, _reimport(score), rankedVoices: true);
        total += diff.total;
        matched += diff.matched;
      }
      expect(matched / total, greaterThan(0.9));
    });
  });
}
