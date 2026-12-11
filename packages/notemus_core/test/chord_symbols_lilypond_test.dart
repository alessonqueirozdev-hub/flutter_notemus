// Chord symbols through LilyPond: `\chordmode` in a ChordNames context is
// read as ChordSymbol (root, kind, degrees, bass) and written back from those
// fields, with N.C. as a rest and a change in the middle of a note at its own
// moment in the lane.

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

Score _ly(String source, {List<String>? warnings}) =>
    LilyPondParser.scoreFromLilyPond(source, warnings: warnings);

Score _reimport(Score score, {List<String>? warnings}) =>
    _ly(LilyPondExporter.scoreToLilyPond(score, warnings: warnings));

/// Everything a chord symbol says, as one comparable string.
String _describe(ChordSymbol c) =>
    '${c.root}|${c.kind.name}|${c.degrees.join(',')}|${c.bass}|'
    '${c.isNoChord ? 'NC' : ''}|${c.offset}|${c.literal}';

/// The chord symbols of each bar of the first staff.
List<List<String>> _symbols(Score score) => [
  for (final m in score.allStaves.first.measures)
    [for (final c in _all(m).whereType<ChordSymbol>()) _describe(c)],
];

List<MusicalElement> _all(Measure m) => m is MultiVoiceMeasure
    ? [...m.elements, for (final v in m.sortedVoices) ...v.elements]
    : m.elements;

const _source = r'''
\version "2.24.0"
\score {
  <<
    \new ChordNames \chordmode {
      c2 a:m7 | fis1:m7.5-/e | g2.:7.9-.11+ bes4:13 |
      r4 c/e d2:sus4 | a1:m7+ | ees2:dim7 b:aug7 |
    }
    \new Staff {
      \time 4/4
      c'2 a' | fis'1 | g'1 | e'2 d' | a'1 | ees'2 b' \bar "|."
    }
  >>
}
''';

void main() {
  group('LilyPond chord symbols', () {
    test('\\chordmode reads as structured chord symbols', () {
      final score = _ly(_source);
      final bars = score.allStaves.first.measures;
      final first = _all(bars[0]).whereType<ChordSymbol>().toList();
      expect(first.map((c) => c.text), ['C', 'Am7']);
      expect(first[1].kind, ChordKind.minorSeventh);

      final half = _all(bars[1]).whereType<ChordSymbol>().single;
      expect(half.root, const ChordStep('F', 1));
      expect(half.kind, ChordKind.halfDiminished);
      expect(half.degrees, isEmpty);
      expect(half.bass, const ChordStep('E'));
      expect(half.text, 'F#m7b5/E');

      final altered = _all(bars[2]).whereType<ChordSymbol>().toList();
      expect(altered[0].kind, ChordKind.dominant);
      expect(altered[0].degrees, const [
        ChordDegree(9, -1),
        ChordDegree(11, 1),
      ]);
      expect(altered[0].text, 'G7(b9,#11)');
      expect(altered[0].offset, isNull);
      // B♭13 comes in on beat 4 of a whole note: after it, with its moment.
      expect(altered[1].root, const ChordStep('B', -1));
      expect(altered[1].kind, ChordKind.dominant13th);
      expect(altered[1].offset, 0.75);

      // N.C., then C/E in the middle of the first half note: it stands
      // before the second note and says where it belongs.
      final bar4 = _all(bars[3]);
      final symbols = bar4.whereType<ChordSymbol>().toList();
      expect(symbols[0].isNoChord, isTrue);
      expect(symbols[0].text, 'N.C.');
      expect(symbols[1].text, 'C/E');
      expect(symbols[1].offset, 0.25);
      expect(symbols[2].kind, ChordKind.suspendedFourth);
      expect(symbols[2].offset, isNull);
      final secondNote = bar4.indexOf(bar4.whereType<Note>().last);
      expect(bar4.indexOf(symbols[1]), lessThan(secondNote));
      expect(bar4.indexOf(symbols[1]), greaterThan(bar4.indexOf(symbols[0])));

      expect(
        _all(bars[4]).whereType<ChordSymbol>().single.kind,
        ChordKind.majorMinor,
      );
      expect(_all(bars[5]).whereType<ChordSymbol>().map((c) => c.kind), [
        ChordKind.diminishedSeventh,
        ChordKind.augmentedSeventh,
      ]);
    });

    test('round trip keeps root, kind, degrees, bass, N.C. and offset', () {
      final score = _ly(_source);
      final ly = LilyPondExporter.scoreToLilyPond(score);
      expect(ly, contains(r'\chordmode'));
      expect(ly, contains('fis1:m7.5-/e'));
      expect(ly, contains('r4'));
      expect(_symbols(_reimport(score)), _symbols(score));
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
        'Dm9',
        'Emaj7#11',
        'C5',
        'Gm6',
        'Dbmaj9',
        'C+',
        'Bbm11',
      ];
      final elements = <MusicalElement>[];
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
      // A change on beat 2 of a half note, and a literal.
      elements.addAll([
        ChordSymbol.parse('Intro'),
        Note(
          pitch: const Pitch(step: 'D', octave: 5),
          duration: const MusicDuration(DurationType.half),
        ),
        ChordSymbol.parse('Eb', offset: 4.75),
        Note(
          pitch: const Pitch(step: 'E', octave: 5),
          duration: const MusicDuration(DurationType.half),
        ),
      ]);
      // One long bar of 22/4 holds them all.
      final staff = Staff(
        measures: [
          Measure()
            ..elements.addAll([
              TimeSignature(numerator: 22, denominator: 4),
              ...elements,
            ]),
        ],
      );
      final warnings = <String>[];
      final back = _reimport(Score.singleStaff(staff), warnings: warnings);
      final got = _symbols(back).single;
      final want = [
        for (final e in elements)
          if (e is ChordSymbol) _describe(e),
      ];
      expect(got, want);
      expect(warnings, isEmpty);
    });

    test('analysis labels keep their own type', () {
      final staff = Staff(
        measures: [
          Measure()
            ..elements.addAll([
              TimeSignature(numerator: 2, denominator: 4),
              HarmonicLabel(symbol: 'V7'),
              Note(
                pitch: const Pitch(step: 'G', octave: 4),
                duration: const MusicDuration(DurationType.quarter),
              ),
              ChordSymbol.parse('C'),
              Note(
                pitch: const Pitch(step: 'C', octave: 5),
                duration: const MusicDuration(DurationType.quarter),
              ),
            ]),
        ],
      );
      final back = _reimport(Score.singleStaff(staff));
      final list = back.allStaves.single.measures.single.elements;
      expect(list.whereType<HarmonicLabel>().single.symbol, 'V7');
      expect(list.whereType<ChordSymbol>().single.text, 'C');
    });
  });
}
