// Chord symbols through Humdrum: a `**mxhm` spine is read as ChordSymbol
// (with the Humdrum `-` for a flat root) and written back from the model,
// with a change in the middle of a held note on the record of another
// staff's onset. `**harm` stays Roman-numeral analysis (HarmonicLabel).

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

Score _kern(String source, {List<String>? warnings}) =>
    KernParser.scoreFromKern(source, warnings: warnings);

Score _reimport(Score score, {List<String>? warnings}) =>
    _kern(KernExporter.scoreToKern(score, warnings: warnings));

/// Everything a chord symbol says, as one comparable string.
String _describe(ChordSymbol c) =>
    '${c.root}|${c.kind.name}|${c.degrees.join(',')}|${c.bass}|'
    '${c.isNoChord ? 'NC' : ''}|${c.offset}|${c.literal}';

List<MusicalElement> _all(Measure m) => m is MultiVoiceMeasure
    ? [...m.elements, for (final v in m.sortedVoices) ...v.elements]
    : m.elements;

/// The staff that holds chord symbols.
Staff _chordStaff(Score score) => score.allStaves.firstWhere(
  (s) => s.measures.any((m) => _all(m).any((e) => e is ChordSymbol)),
);

/// The chord symbols of each bar of that staff.
List<List<String>> _symbols(Score score) => [
  for (final m in _chordStaff(score).measures)
    [for (final c in _all(m).whereType<ChordSymbol>()) _describe(c)],
];

// The lower staff moves in quarters, so every beat has a record; the upper
// staff holds half and whole notes, and the **mxhm spine beside it changes
// chord inside them.
const _source =
    '**kern\t**kern\t**mxhm\n'
    '*M4/4\t*M4/4\t*\n'
    '4C\t2c\tC\n'
    '4D\t.\tGm7\n'
    '4E\t2e\tF#m7b5/E\n'
    '4F\t.\t.\n'
    '=1\t=1\t=1\n'
    '4G\t1g\tG7(b9,#11)\n'
    '4A\t.\t.\n'
    '4B\t.\tN.C.\n'
    '4c\t.\tB-13\n'
    '=2\t=2\t=2\n'
    '4C\t2c\tC/E\n'
    '4D\t.\t.\n'
    '2E\t2e\tC#m7\n'
    '==\t==\t==\n'
    '*-\t*-\t*-\n';

void main() {
  group('Humdrum chord symbols', () {
    test('**mxhm reads as structured chord symbols', () {
      final bars = _chordStaff(_kern(_source)).measures;
      final first = _all(bars[0]).whereType<ChordSymbol>().toList();
      expect(first.map((c) => c.text), ['C', 'Gm7', 'F#m7b5/E']);
      // Gm7 comes in on beat 2 of a half note: before the next note, with
      // its moment.
      expect(first[1].offset, 0.25);
      expect(first[1].kind, ChordKind.minorSeventh);
      expect(first[0].offset, isNull);
      expect(first[2].offset, isNull);
      expect(first[2].kind, ChordKind.halfDiminished);
      expect(first[2].bass, const ChordStep('E'));
      final list = _all(bars[0]);
      final secondNote = list.indexOf(list.whereType<Note>().last);
      expect(list.indexOf(first[1]), lessThan(secondNote));

      final second = _all(bars[1]).whereType<ChordSymbol>().toList();
      expect(second[0].kind, ChordKind.dominant);
      expect(second[0].degrees, const [ChordDegree(9, -1), ChordDegree(11, 1)]);
      expect(second[1].isNoChord, isTrue);
      expect(second[1].offset, 0.5);
      // `B-` is B flat, as in **kern.
      expect(second[2].root, const ChordStep('B', -1));
      expect(second[2].kind, ChordKind.dominant13th);
      expect(second[2].offset, 0.75);

      final third = _all(bars[2]).whereType<ChordSymbol>().toList();
      expect(third.map((c) => c.text), ['C/E', 'C#m7']);
      expect(third.map((c) => c.offset), [null, null]);
    });

    test('round trip keeps root, kind, degrees, bass, N.C. and offset', () {
      final score = _kern(_source);
      final kern = KernExporter.scoreToKern(score);
      expect(kern, contains('**mxhm'));
      expect(kern, contains('B-13'));
      expect(kern, isNot(contains('**harm')));
      expect(_symbols(_reimport(score)), _symbols(score));
    });

    test('MusicXML kind names and b flats are read too', () {
      final score = _kern(
        '**kern\t**mxhm\n*M3/4\t*\n'
        '4c\tC major-seventh\n4d\tBb7\n4e\tE-_minor/G\n'
        '==\t==\n*-\t*-\n',
      );
      final symbols = _all(
        score.allStaves.single.measures.single,
      ).whereType<ChordSymbol>().toList();
      expect(symbols[0].kind, ChordKind.majorSeventh);
      expect(symbols[1].root, const ChordStep('B', -1));
      expect(symbols[1].kind, ChordKind.dominant);
      expect(symbols[2].root, const ChordStep('E', -1));
      expect(symbols[2].kind, ChordKind.minor);
      expect(symbols[2].bass, const ChordStep('G'));
    });

    test('symbols made in the model come back the same', () {
      const texts = [
        'Cmaj7',
        'F#m7b5/E',
        'G7(b9,#11)',
        'N.C.',
        'Bb13',
        'C7sus4',
        'Am(maj7)',
        'C6/9',
        'Cdim7',
        'Cadd9',
        'Ab7#9',
        'Ebm7/Db',
        'Intro',
      ];
      final elements = <MusicalElement>[
        TimeSignature(numerator: 13, denominator: 4),
      ];
      for (final t in texts) {
        elements
          ..add(ChordSymbol.parse(t))
          ..add(
            Note(
              pitch: const Pitch(step: 'C', octave: 5),
              duration: const MusicDuration(DurationType.quarter),
            ),
          );
      }
      final staff = Staff(measures: [Measure()..elements.addAll(elements)]);
      final warnings = <String>[];
      final back = _reimport(Score.singleStaff(staff), warnings: warnings);
      expect(_symbols(back).single, [
        for (final e in elements)
          if (e is ChordSymbol) _describe(e),
      ]);
      expect(warnings, isEmpty);
    });

    test('analysis labels stay on a **harm spine', () {
      final staff = Staff(
        measures: [
          Measure()
            ..elements.addAll([
              TimeSignature(numerator: 2, denominator: 4),
              HarmonicLabel(symbol: 'V7'),
              ChordSymbol.parse('G7'),
              Note(
                pitch: const Pitch(step: 'G', octave: 4),
                duration: const MusicDuration(DurationType.half),
              ),
            ]),
        ],
      );
      final kern = KernExporter.staffToKern(staff);
      expect(kern, contains('**harm'));
      expect(kern, contains('**mxhm'));
      final list = _kern(kern).allStaves.single.measures.single.elements;
      expect(list.whereType<HarmonicLabel>().single.symbol, 'V7');
      expect(list.whereType<ChordSymbol>().single.text, 'G7');
    });

    test('a change inside the note of a lone staff stays with that note', () {
      // No record has that moment: Humdrum times a record by its onsets.
      final staff = Staff(
        measures: [
          Measure()
            ..elements.addAll([
              TimeSignature(numerator: 2, denominator: 4),
              ChordSymbol.parse('C'),
              Note(
                pitch: const Pitch(step: 'C', octave: 5),
                duration: const MusicDuration(DurationType.half),
              ),
              ChordSymbol.parse('F', offset: 0.25),
            ]),
        ],
      );
      final back = _kern(KernExporter.staffToKern(staff));
      final symbols = back.allStaves.single.measures.single.elements
          .whereType<ChordSymbol>();
      expect(symbols.map((c) => c.text), ['C', 'F']);
    });
  });
}
