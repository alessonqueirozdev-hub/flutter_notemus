import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

import 'editing_test_support.dart';

/// Bar 0: C D E F, bar 1: G A B C, selection mode, nothing selected.
EditSession _scale() {
  final s = restSession(measures: 2);
  s.enterInsertMode(at: const ScorePoint(0, 0));
  for (final l in 'C D E F G A B C'.split(' ')) {
    s.enterNote(l);
  }
  s.exitInsertMode();
  s.clearSelection();
  return s;
}

List<ChordSymbol> _symbols(EditSession s, int measure) => [
  for (final e in s.staves.first.measures[measure].elements)
    if (e is ChordSymbol) e,
];

void main() {
  test('enterChordSymbol writes over the note and moves on', () {
    final s = _scale();
    s.select(s.eventsIn(0, 0).first);
    s.enterChordSymbol('Cmaj7');
    s.enterChordSymbol('');
    s.enterChordSymbol('Em7/B');
    expect(_symbols(s, 0).map((c) => c.text), ['Cmaj7', 'Em7/B']);
    // The symbol stands before the note it is over.
    final els = s.staves.first.measures[0].elements;
    final i = els.indexWhere((e) => e is ChordSymbol && e.text == 'Em7/B');
    expect((els[i + 1] as Note).pitch.step, 'E');
    expect(s.chordSymbolAt(s.eventsIn(0, 0)[2])?.text, 'Em7/B');
    // Replacing, undo.
    s.select(s.eventsIn(0, 0).first);
    s.setChordSymbol(ChordSymbol.parse('C6/9'));
    expect(_symbols(s, 0).map((c) => c.text), ['C6/9', 'Em7/B']);
    s.undo();
    expect(_symbols(s, 0).map((c) => c.text), ['Cmaj7', 'Em7/B']);
    s.select(s.eventsIn(0, 0).first);
    s.setChordSymbol(null);
    expect(_symbols(s, 0).map((c) => c.text), ['Em7/B']);
  });

  test('transposing a passage respells its chord symbols', () {
    final s = _scale();
    s.select(s.eventsIn(0, 0).first);
    s.enterChordSymbol('Bbmaj7/D');
    s.select(s.eventsIn(0, 1).first);
    s.enterChordSymbol('F#m7b5');
    s.selectAll();
    s.transposeChromatic(2);
    expect(_symbols(s, 0).single.text, 'Cmaj7/E');
    expect(_symbols(s, 1).single.text, 'G#m7b5');
    s.transposeChromatic(-2);
    expect(_symbols(s, 0).single.text, 'Bbmaj7/D');
    // Spelled like the notes: flats going down.
    expect(_symbols(s, 1).single.text, 'Gbm7b5');
    s.transposeDiatonic(1);
    expect(_symbols(s, 0).single.text, 'Cmaj7/E');
  });

  test('moving one selected note leaves the symbol over it alone', () {
    final s = _scale();
    s.select(s.eventsIn(0, 0).first);
    s.enterChordSymbol('C');
    s.select(s.eventsIn(0, 0).first);
    s.transposeChromatic(1);
    expect(_symbols(s, 0).single.text, 'C');
  });
}
