// MEI export, read back: MEI -> model -> MEI -> model must give the same model
// for every MEI document of the test suites (test/fixtures/mei), and
// MusicXML -> model -> MEI -> model must keep the MusicXML model.

import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

import 'support/model_signature.dart';

String _fixture(String name) =>
    File('test/fixtures/mei/$name').readAsStringSync();

Score _reimport(Score score, {List<String>? warnings}) =>
    MEIParser.scoreFromMei(MeiExporter.scoreToMei(score, warnings: warnings));

void main() {
  final fixtures =
      Directory('test/fixtures/mei')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.mei'))
          .map((f) => f.uri.pathSegments.last)
          .toList()
        ..sort();

  group('MEI -> model -> MEI -> model', () {
    test('finds the fixtures', () => expect(fixtures.length, greaterThan(20)));

    for (final name in fixtures) {
      test(name, () {
        final first = MEIParser.scoreFromMei(_fixture(name));
        final second = _reimport(first);
        final diff = SigDiff(first, second);
        expect(diff.isEqual, isTrue, reason: diff.toString());
      });
    }

    test('export is a fixed point after one round', () {
      for (final name in fixtures) {
        final once = MeiExporter.scoreToMei(
          MEIParser.scoreFromMei(_fixture(name)),
        );
        final twice = MeiExporter.scoreToMei(MEIParser.scoreFromMei(once));
        expect(twice, once, reason: name);
      }
    });
  });

  group('kitchen sink fixture', () {
    late Score score;
    setUpAll(
      () => score = MEIParser.scoreFromMei(_fixture('kitchen_sink.mei')),
    );

    List<MusicalElement> voice(int staff, int measure, [int number = 1]) {
      final m = score.allStaves[staff].measures[measure];
      if (m is MultiVoiceMeasure) {
        return [
          if (number == m.voiceNumbers.first) ...m.elements,
          ...m.getVoice(number)!.elements,
        ];
      }
      return m.elements;
    }

    List<Note> notes(List<MusicalElement> elements) => [
      for (final e in elements)
        if (e is Note) e else if (e is Tuplet) ...notes(e.elements),
    ];

    test('header and groups', () {
      expect(score.title, 'Kitchen Sink');
      expect(score.subtitle, 'Every construct, once');
      expect(score.composer, 'A. Composer');
      expect(score.arranger, 'B. Arranger');
      expect(score.copyright, 'CC0');
      expect(score.staffGroups.map((g) => g.staves.length), [2, 2, 1]);
      expect(score.staffGroups[0].bracket, BracketType.bracket);
      expect(score.staffGroups[0].connectBarlines, isFalse);
      expect(score.staffGroups[1].bracket, BracketType.brace);
      expect(score.staffGroups[1].abbreviation, 'Pno.');
      expect(score.allStaves[1].transposition!.semitones, -2);
      expect(score.allStaves[4].lineCount, 6);
    });

    test('controls stand in front of the event they start on', () {
      final m1 = voice(0, 1);
      final first = m1.indexWhere((e) => e is Note);
      final before = m1.sublist(0, first);
      expect(before.whereType<MusicText>().map((t) => t.text), [
        'dolce',
        'a tempo',
        'A',
      ]);
      expect(before.whereType<RepeatMark>().single.type, RepeatType.segno);
      // The breath at tstamp 5 of a 4/4 bar comes after the last note.
      expect(m1.last, isA<Breath>());
      final hairpin = m1.whereType<Dynamic>().firstWhere((d) => d.isHairpin);
      expect(hairpin.type, DynamicType.crescendo);
      // ... and in front of the tuplet, not inside it.
      final tuplet = m1.whereType<Tuplet>().single;
      expect(m1.indexOf(hairpin), m1.indexOf(tuplet) - 1);
      expect(
        voice(0, 3).whereType<RepeatMark>().single.type,
        RepeatType.dalSegnoAlCoda,
      );
    });

    test('notes: accidentals, articulations, ornaments, lyrics, slurs', () {
      final n = notes(voice(0, 1));
      expect(n[0].articulations, [
        ArticulationType.staccato,
        ArticulationType.accent,
      ]);
      expect(n[0].tie, TieType.start);
      expect(n[0].syllables!.map((s) => s.type), [
        SyllableType.initial,
        SyllableType.single,
      ]);
      expect(n[0].syllables![1].italic, isTrue);
      expect(n[0].beam, BeamType.start);
      expect(n[1].beam, BeamType.end);
      // F with only a gestural sharp: sounds F#, shows nothing.
      expect(n[3].pitch.alter, 1.0);
      expect(n[3].pitch.accidentalType, isNull);
      expect(n[3].ornaments.single.type, OrnamentType.shortTrill);
      // The grace note is not part of the beam of the triplet.
      expect(n[4].isGraceNote, isTrue);
      expect(n[4].beam, isNull);
      expect(n[5].beam, BeamType.end);
      expect(n[5].articulations, [ArticulationType.portato]);
      expect(n[6].accidentalParenthesis, AccidentalParenthesis.parentheses);
      expect(n[6].ornaments.single.type, OrnamentType.trillSharp);
      expect(n[7].pitch.alter, -1.0);
      expect(n[7].ornaments.single.type, OrnamentType.fermata);
      expect(n[2].slur, SlurType.start);
      expect(n[7].slur, SlurType.end);
    });

    test('chords, tremolo, cross-staff, tablature, analysis', () {
      final piano = voice(2, 1);
      final chord = piano.whereType<Chord>().single;
      expect(chord.articulations, [ArticulationType.accent]);
      expect(chord.tie, TieType.start);
      expect(chord.notes[2].articulations, [ArticulationType.tenuto]);
      expect(chord.ornaments.single.type, OrnamentType.arpeggio);
      expect(piano.whereType<OctaveMark>().single.type, OctaveType.va8);
      expect(piano.whereType<MusicText>().single.type, TextType.chord);
      expect(notes(piano).single.tremoloStrokes, 3);
      expect(notes(voice(2, 1, 2)).single.crossStaffMove, 1);
      final bass = voice(3, 1);
      expect(
        bass.whereType<FiguredBass>().single.figures.map((f) => f.numeral),
        ['6', '4', '2'],
      );
      expect(bass.whereType<HarmonicLabel>().single.symbol, 'I');
      final guitar = notes(voice(4, 1));
      expect(guitar.single.tabFret, 2);
      expect(guitar.single.tabString, 4);
    });

    test('changes between and inside bars, endings', () {
      final clarinet = voice(1, 1);
      expect(clarinet.whereType<KeySignature>().single.count, -3);
      expect(clarinet.whereType<Clef>().single.actualClefType, ClefType.alto);
      final next = voice(3, 2);
      expect(next.whereType<Clef>().single.actualClefType, ClefType.treble);
      expect(next.whereType<TimeSignature>().single.denominator, 8);
      expect(voice(0, 2).whereType<VoltaBracket>().single.number, 1);
      expect(voice(0, 3).whereType<VoltaBracket>().single.label, '2.');
      expect(score.allStaves[0].measures.first.isImplicit, isTrue);
    });
  });

  group('model -> MEI -> model', () {
    test('a score built in Dart comes back the same', () {
      final soprano = Staff(
        name: 'S',
        measures: [
          Measure(number: 1)
            ..elements.addAll([
              Clef(clefType: ClefType.treble),
              KeySignature(-1, mode: KeyMode.minor),
              TimeSignature.additive(groups: [3, 2], denominator: 8),
              Dynamic(type: DynamicType.p),
              Note(
                pitch: const Pitch(step: 'B', octave: 4, alter: -1),
                duration: const Duration(DurationType.eighth),
                beam: BeamType.start,
                slurs: const [SlurEvent(number: 1, type: SlurType.start)],
                slur: SlurType.start,
                ornaments: [Ornament(type: OrnamentType.mordent, above: false)],
              ),
              Note(
                pitch: const Pitch(step: 'C', octave: 5),
                duration: const Duration(DurationType.eighth),
                beam: BeamType.inner,
                articulations: [ArticulationType.upBow],
                ornaments: [Ornament(type: OrnamentType.fall)],
              ),
              Note(
                pitch: const Pitch(
                  step: 'D',
                  octave: 5,
                  alter: 0.5,
                  accidentalType: AccidentalType.quarterToneSharp,
                ),
                duration: const Duration(DurationType.eighth),
                beam: BeamType.end,
                accidentalParenthesis: AccidentalParenthesis.brackets,
              ),
              Note(
                pitch: const Pitch(step: 'E', octave: 5),
                duration: const Duration(DurationType.quarter),
                slurs: const [SlurEvent(number: 1, type: SlurType.end)],
                slur: SlurType.end,
              ),
              MusicText(
                text: 'rit.',
                type: TextType.expression,
                placement: TextPlacement.below,
              ),
              Caesura(),
            ]),
          Measure(number: 2)
            ..elements.addAll([
              TimeSignature(numerator: 2, denominator: 4),
              TempoMark(beatUnit: DurationType.half, bpm: 60),
              Tuplet(
                actualNotes: 3,
                normalNotes: 2,
                elements: [
                  for (final step in ['F', 'G', 'A'])
                    Note(
                      pitch: Pitch(step: step, octave: 4),
                      duration: const Duration(DurationType.quarter),
                    ),
                ],
              ),
              Barline(type: BarlineType.final_),
            ]),
        ],
      );
      final two = MultiVoiceMeasure()
        ..number = 1
        ..elements.add(Clef(clefType: ClefType.bass))
        ..addVoice(
          Voice(
            number: 1,
            elements: [
              Rest(
                duration: const Duration(DurationType.quarter, dots: 1),
                ornaments: [Ornament(type: OrnamentType.fermata)],
              ),
              Note(
                pitch: const Pitch(step: 'G', octave: 3),
                duration: const Duration(DurationType.quarter),
                voice: 1,
              ),
            ],
          ),
        )
        ..addVoice(
          Voice(
            number: 2,
            elements: [
              Note(
                pitch: const Pitch(step: 'C', octave: 3),
                duration: const Duration(DurationType.quarter, dots: 2),
                voice: 2,
                dynamicElement: null,
              ),
              FiguredBass(
                figures: const [
                  FigureElement(numeral: '7'),
                  FigureElement(
                    numeral: '5',
                    accidental: FigureAccidental.flat,
                    suffix: FigureSuffix.slash,
                  ),
                ],
              ),
              Space(duration: const Duration(DurationType.sixteenth)),
            ],
          ),
        );
      final bass = Staff(
        measures: [
          two,
          Measure(number: 2)
            ..elements.addAll([
              Rest(duration: const Duration(DurationType.half)),
              Barline(type: BarlineType.final_),
            ]),
        ],
      );
      final score = Score(
        title: 'Built',
        composer: 'Me',
        staffGroups: [
          StaffGroup(
            staves: [soprano, bass],
            bracket: BracketType.brace,
            name: 'Duo',
          ),
        ],
      );
      final warnings = <String>[];
      final back = _reimport(score, warnings: warnings);
      final diff = SigDiff(score, back);
      expect(diff.isEqual, isTrue, reason: diff.toString());
      expect(warnings, isEmpty);
    });

    test('staffToMei writes a one-staff score', () {
      final staff = Staff(
        measures: [
          Measure()
            ..elements.add(
              Note(
                pitch: const Pitch(step: 'C', octave: 4),
                duration: const Duration(DurationType.whole),
              ),
            ),
        ],
      );
      final mei = MEIParser.staffToMei(staff);
      expect(NotationParser.detectFormat(mei), NotationFormat.mei);
      expect(
        MEIParser.parseMEI(mei).measures.single.elements.single,
        isA<Note>(),
      );
    });

    test('reports what it cannot write', () {
      final warnings = <String>[];
      MeiExporter.staffToMei(
        Staff(
          measures: [
            Measure()
              ..elements.addAll([
                Barline(type: BarlineType.tick),
                Rest(duration: const Duration(DurationType.whole)),
              ]),
          ],
        ),
        warnings: warnings,
      );
      expect(warnings.single, contains('tick'));
    });
  });

  group('MusicXML -> MEI -> model', () {
    for (final path in [
      '../../test/parsers/fixtures/musescore_4_7_4/notemus_reference.musicxml',
    ]) {
      test(path.split('/').last, () {
        final source = MusicXMLParser.scoreFromMusicXML(
          File(path).readAsStringSync(),
        );
        final diff = SigDiff(source, _reimport(source));
        expect(diff.agreement, greaterThan(0.99), reason: diff.toString());
      });
    }
  });
}
