// Guitar Pro chord symbols: a beat's chord is read as a ChordSymbol parsed
// from its name, with the diagram as its chordShape; the `.gp` export writes
// the canonical name and the diagram, and a round trip keeps both.

import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

const _fixtures = 'test/fixtures/guitarpro/alphatab';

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

/// What Guitar Pro carries of a chord symbol.
String _sig(ChordSymbol c) => [
  c.root,
  c.kind.name,
  c.degrees.join(','),
  c.bass,
  c.isNoChord,
  c.literal,
  c.chordShape?.frets,
].join(';');

Note _n(String step, int octave, {double alter = 0}) => Note(
  pitch: Pitch(step: step, octave: octave, alter: alter),
  duration: const Duration(DurationType.quarter),
);

Staff _staff() => Staff(
  measures: [
    Measure()
      ..elements.addAll([
        Clef(),
        TimeSignature(numerator: 4, denominator: 4),
        ChordSymbol.parse(
          'Cmaj7',
          chordShape: ChordShape.parse('x32000', name: 'Cmaj7'),
        ),
        _n('E', 4),
        ChordSymbol.parse('Am7', chordShape: ChordShape.parse('x02010')),
        _n('A', 4),
        ChordSymbol.parse('F#m7b5', chordShape: ChordShape.parse('2x221x')),
        _n('F', 4, alter: 1),
        ChordSymbol.parse('G7(b9,#11)'),
        _n('G', 4),
      ]),
    Measure()
      ..elements.addAll([
        ChordSymbol.parse('C/E', chordShape: ChordShape.parse('032010')),
        _n('E', 4),
        ChordSymbol.noChord(),
        _n('C', 5),
        ChordSymbol.parse('Bbsus4'),
        _n('B', 4, alter: -1),
        ChordSymbol.parse('E7', offset: 0.875),
        _n('E', 4),
      ]),
  ],
);

void main() {
  test('a Guitar Pro 7 chord is a ChordSymbol with its diagram', () {
    final score = GuitarProParser.scoreFromBytes(
      File('$_fixtures/gp7/chords.gp').readAsBytesSync(),
    );
    final c = _symbols(score).firstWhere((s) => s.text == 'C');
    expect(c.root, const ChordStep('C'));
    expect(c.kind, ChordKind.major);
    expect(c.type, TextType.chord);
    expect(c.chordShape!.frets, [null, 3, 2, 0, 1, 0]);
  });

  test('a Guitar Pro 5 chord is a ChordSymbol with its diagram', () {
    final score = GuitarProParser.scoreFromBytes(
      File('$_fixtures/gp5/chords.gp5').readAsBytesSync(),
    );
    final s = _symbols(score);
    expect(s.take(2).map((c) => c.kind), [ChordKind.major, ChordKind.minor]);
    expect(s.first.chordShape!.frets, hasLength(6));
  });

  test('export and import keep the symbols and diagrams', () {
    final warnings = <String>[];
    final bytes = GuitarProExporter.scoreToGp(
      Score.singleStaff(_staff()),
      warnings: warnings,
    );
    final back = _symbols(GuitarProParser.scoreFromBytes(bytes));
    final first = _symbols(Score.singleStaff(_staff()));
    expect(back.map((c) => c.text), [
      'Cmaj7',
      'Am7',
      'F#m7b5',
      'G7(b9,#11)',
      'C/E',
      'N.C.',
      'Bbsus4',
      'E7',
    ]);
    expect(back.map(_sig).toList(), first.map(_sig).toList());
    expect(back[2].kind, ChordKind.halfDiminished);
    expect(back[3].degrees, const [ChordDegree(9, -1), ChordDegree(11, 1)]);
    expect(back[4].bass, const ChordStep('E'));
    expect(back[5].isNoChord, isTrue);
    expect(back[0].chordShape!.frets, [null, 3, 2, 0, 0, 0]);
    // Guitar Pro places a chord on a beat: the offset is not kept.
    expect(back.last.offset, isNull);
  });
}
