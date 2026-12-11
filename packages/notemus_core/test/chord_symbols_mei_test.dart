// Chord symbols through MEI: `<harm>` text is read as ChordSymbol (an
// analysis `<harm type="analysis">` stays a HarmonicLabel) and written back
// as `<harm>`, anchored with `@startid`, or with `@tstamp` when the symbol
// changes in the middle of a note. The fixture is also exported and
// validated against the MEI 5.1 schema by mei_schema_test.dart.

import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

Score _mei(String source) => MEIParser.scoreFromMei(source);

Score _reimport(Score score) => _mei(MeiExporter.scoreToMei(score));

/// Everything a chord symbol says, as one comparable string.
String _describe(ChordSymbol c) =>
    '${c.root}|${c.kind.name}|${c.degrees.join(',')}|${c.bass}|'
    '${c.isNoChord ? 'NC' : ''}|${c.offset}|${c.literal}|${c.placement.name}';

List<MusicalElement> _all(Measure m) => m is MultiVoiceMeasure
    ? [...m.elements, for (final v in m.sortedVoices) ...v.elements]
    : m.elements;

List<List<String>> _symbols(Score score) => [
  for (final m in score.allStaves.first.measures)
    [for (final c in _all(m).whereType<ChordSymbol>()) _describe(c)],
];

final _source = File(
  'test/fixtures/mei/chord_symbols_1.mei',
).readAsStringSync();

void main() {
  group('MEI chord symbols', () {
    test('<harm> reads as structured chord symbols', () {
      final bars = _mei(_source).allStaves.single.measures;
      final first = _all(bars[0]);
      final symbols = first.whereType<ChordSymbol>().toList();
      expect(symbols.map((c) => c.text), ['C', 'Gm7', 'F#m7b5/E']);
      expect(symbols[0].offset, isNull);
      // Gm7 on beat 2 of a half note: before the next note, with its moment.
      expect(symbols[1].offset, 0.25);
      expect(symbols[1].kind, ChordKind.minorSeventh);
      expect(first.indexOf(symbols[1]), lessThan(first.indexOf(first.last)));
      expect(symbols[2].offset, isNull);
      expect(symbols[2].kind, ChordKind.halfDiminished);
      expect(symbols[2].bass, const ChordStep('E'));

      final second = _all(bars[1]).whereType<ChordSymbol>().toList();
      expect(second[0].kind, ChordKind.dominant);
      expect(second[0].degrees, const [ChordDegree(9, -1), ChordDegree(11, 1)]);
      expect(second[1].isNoChord, isTrue);
      expect(second[1].offset, 0.5);
      expect(second[2].root, const ChordStep('B', -1));
      expect(second[2].kind, ChordKind.dominant13th);
      expect(second[2].offset, 0.75);
      expect(second[2].placement, TextPlacement.below);

      final third = _all(bars[2]);
      final last = third.whereType<ChordSymbol>().toList();
      // A timestamp on the note's own onset is that note's symbol.
      expect(last.map((c) => c.text), ['C/E', 'C#m7']);
      expect(last.map((c) => c.offset), [null, null]);
      expect(third.whereType<HarmonicLabel>().single.symbol, 'V7');
    });

    test('round trip keeps root, kind, degrees, bass, N.C. and offset', () {
      final score = _mei(_source);
      final mei = MeiExporter.scoreToMei(score);
      expect(mei, contains('tstamp="2"'));
      expect(mei, contains('type="analysis"'));
      final back = _reimport(score);
      expect(_symbols(back), _symbols(score));
      expect(
        _all(
          back.allStaves.single.measures[2],
        ).whereType<HarmonicLabel>().single.symbol,
        'V7',
      );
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
        'Intro',
      ];
      final elements = <MusicalElement>[
        TimeSignature(numerator: 12, denominator: 4),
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
      elements.addAll([
        Note(
          pitch: const Pitch(step: 'D', octave: 5),
          duration: const MusicDuration(DurationType.half),
        ),
        ChordSymbol.parse('Eb', offset: 2.75),
      ]);
      final staff = Staff(measures: [Measure()..elements.addAll(elements)]);
      final back = _reimport(Score.singleStaff(staff));
      expect(_symbols(back).single, [
        for (final e in elements)
          if (e is ChordSymbol) _describe(e),
      ]);
    });
  });
}
