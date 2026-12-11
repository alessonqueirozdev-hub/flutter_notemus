// ABC chord symbols: a quoted chord name ("Am7") is read as a ChordSymbol,
// annotations ("^text") stay text, and the export writes the canonical
// spelling back so a round trip keeps root, kind, degrees and bass.

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

const _tune = '''
X:1
T:Chord symbols
M:4/4
L:1/4
K:C
"Cmaj7"c "Am7"A "F#m7b5"F "G7(b9,#11)"G | "C/E"e2 "N.C."z2 | "Intro"c "^above"d "Bbsus4"B2 |
''';

List<ChordSymbol> _symbols(Score score) {
  final out = <ChordSymbol>[];
  void walk(Iterable<MusicalElement> elements) {
    for (final e in elements) {
      if (e is ChordSymbol) out.add(e);
      if (e is Tuplet) walk(e.elements);
    }
  }

  for (final staff in score.allStaves) {
    for (final m in staff.measures) {
      walk(m.allElements);
    }
  }
  return out;
}

/// What ABC can carry of a chord symbol.
String _sig(ChordSymbol c) => [
  c.root,
  c.kind.name,
  c.degrees.join(','),
  c.bass,
  c.isNoChord,
  c.literal,
  c.offset,
].join(';');

void main() {
  test('quoted chord names are chord symbols', () {
    final warnings = <String>[];
    final score = AbcParser.scoreFromAbc(_tune, warnings: warnings);
    expect(warnings, isEmpty);
    final s = _symbols(score);
    expect(s.map((c) => c.text), [
      'Cmaj7',
      'Am7',
      'F#m7b5',
      'G7(b9,#11)',
      'C/E',
      'N.C.',
      'Intro',
      'Bbsus4',
    ]);
    expect(s[0].root, const ChordStep('C'));
    expect(s[0].kind, ChordKind.majorSeventh);
    expect(s[1].kind, ChordKind.minorSeventh);
    expect(s[2].root, const ChordStep('F', 1));
    expect(s[2].kind, ChordKind.halfDiminished);
    expect(s[3].kind, ChordKind.dominant);
    expect(s[3].degrees, const [ChordDegree(9, -1), ChordDegree(11, 1)]);
    expect(s[4].bass, const ChordStep('E'));
    expect(s[5].isNoChord, isTrue);
    expect(s[6].isLiteral, isTrue);
    expect(s[7].root, const ChordStep('B', -1));
    expect(s[7].kind, ChordKind.suspendedFourth);
    // The annotation is still plain text above the staff.
    final texts = [
      for (final m in score.allStaves.single.measures)
        for (final e in m.elements)
          if (e is MusicText && e is! ChordSymbol) e,
    ];
    expect(texts.single.text, 'above');
    expect(texts.single.type, TextType.expression);
  });

  test('a chord symbol stands before its note', () {
    final m = AbcParser.scoreFromAbc(_tune).allStaves.single.measures[1];
    final kinds = [
      for (final e in m.elements)
        if (e is ChordSymbol || e is Note || e is Rest) e.runtimeType,
    ];
    expect(kinds, [ChordSymbol, Note, ChordSymbol, Rest]);
  });

  test('export writes the canonical spelling and reads back the same', () {
    final first = AbcParser.scoreFromAbc(_tune);
    final warnings = <String>[];
    final abc = AbcExporter.scoreToAbc(first, warnings: warnings);
    expect(warnings, isEmpty, reason: warnings.join('\n'));
    for (final name in ['"Cmaj7"', '"F#m7b5"', '"G7(b9,#11)"', '"C/E"']) {
      expect(abc, contains(name));
    }
    expect(abc, contains('"N.C."'));
    expect(abc, contains('"^above"'));
    final second = AbcParser.scoreFromAbc(abc);
    expect(
      _symbols(second).map(_sig).toList(),
      _symbols(first).map(_sig).toList(),
    );
  });

  test('other spellings are written in the canonical one', () {
    final score = AbcParser.scoreFromAbc('X:1\nL:1/4\nK:C\n"C-7"c "Cø"c|\n');
    final abc = AbcExporter.scoreToAbc(score);
    expect(abc, contains('"Cm7"'));
    expect(abc, contains('"Cm7b5"'));
  });

  test('an offset inside the note is written at the note, with a warning', () {
    final staff = Staff(
      measures: [
        Measure()
          ..elements.addAll([
            Clef(),
            TimeSignature(numerator: 4, denominator: 4),
            ChordSymbol.parse('C'),
            ChordSymbol.parse('G7', offset: 0.5),
            Note(
              pitch: const Pitch(step: 'C', octave: 5),
              duration: const Duration(DurationType.whole),
            ),
          ]),
      ],
    );
    final warnings = <String>[];
    final abc = AbcExporter.scoreToAbc(
      Score.singleStaff(staff),
      warnings: warnings,
    );
    expect(abc, contains('"C""G7"'));
    expect(warnings, contains(contains('start of the note')));
    final back = _symbols(AbcParser.scoreFromAbc(abc));
    expect(back.map((c) => c.text), ['C', 'G7']);
    expect(back.map((c) => c.offset), [null, null]);
  });

  test('plain chord text is written as a chord symbol', () {
    final staff = Staff(
      measures: [
        Measure()
          ..elements.addAll([
            MusicText(text: 'Dm7', type: TextType.chord),
            Note(
              pitch: const Pitch(step: 'D', octave: 5),
              duration: const Duration(DurationType.whole),
            ),
          ]),
      ],
    );
    final abc = AbcExporter.scoreToAbc(Score.singleStaff(staff));
    expect(abc, contains('"Dm7"'));
    final back = _symbols(AbcParser.scoreFromAbc(abc)).single;
    expect(back.kind, ChordKind.minorSeventh);
  });

  test('HarmonicLabel output is unchanged', () {
    final staff = Staff(
      measures: [
        Measure()
          ..elements.addAll([
            HarmonicLabel(symbol: 'V7'),
            Note(
              pitch: const Pitch(step: 'G', octave: 4),
              duration: const Duration(DurationType.whole),
            ),
          ]),
      ],
    );
    expect(AbcExporter.scoreToAbc(Score.singleStaff(staff)), contains('"V7"'));
  });
}
