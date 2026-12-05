import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

import 'editing_test_support.dart';

EditSession _inserting({
  int measures = 4,
  int key = 0,
  ClefType clef = ClefType.treble,
  int numerator = 4,
  int denominator = 4,
}) {
  final s = restSession(
    measures: measures,
    key: key,
    clef: clef,
    numerator: numerator,
    denominator: denominator,
  );
  s.enterInsertMode(at: const ScorePoint(0, 0));
  return s;
}

void _type(EditSession s, String letters) {
  for (final l in letters.split(' ')) {
    s.enterNote(l);
  }
}

void main() {
  group('the two states', () {
    test('letters are pitches only in insertion mode', () {
      final s = restSession();
      expect(() => s.enterNote('C'), throwsA(isA<EditException>()));
      expect(() => s.enterRest(), throwsA(isA<EditException>()));
      s.enterInsertMode();
      expect(s.input.mode, EditorMode.insertion);
      s.enterNote('C');
      s.exitInsertMode();
      expect(s.input.mode, EditorMode.selection);
      // The last entered note becomes the selection.
      final sel = s.selection as ElementSelection;
      expect((sel.primary.element as Note).pitch.step, 'C');
    });

    test('entering a note does not create an undo step for state alone', () {
      final s = restSession();
      s.enterInsertMode();
      expect(s.canUndo, isFalse);
      s.enterNote('E');
      expect(s.canUndo, isTrue);
      expect(s.undoLabel, 'Enter E5');
    });
  });

  group('the cursor', () {
    test('advances by the current duration and crosses the barline', () {
      final s = _inserting();
      _type(s, 'C D E F');
      expect(describeVoice(s, 0), 'C5/4 D5/4 E5/4 F5/4');
      expect(s.input.cursor, const ScorePoint(0, 1));
      s.enterNote('G');
      expect(s.input.cursor, ScorePoint(0, 1, ScoreTime.quarter));
      expect(barProblems(s), isEmpty);
    });

    test('changing the duration does not move the cursor', () {
      final s = _inserting();
      s.enterNote('C');
      final before = s.input.cursor;
      s.durationKey(4);
      expect(s.input.cursor, before);
      expect(s.input.duration, const MusicDuration(DurationType.eighth));
      s.enterNote('D');
      expect(s.input.cursor, ScorePoint(0, 0, ScoreTime(3, 8)));
      // The previous note was not rewritten.
      expect(describeVoice(s, 0), 'C5/4 D5/8 r/8 r/2');
    });

    test('a rest advances the cursor too', () {
      final s = _inserting();
      s.enterRest();
      s.enterNote('C');
      expect(describeVoice(s, 0), 'r/4 C5/4 r/2');
    });

    test('a dotted duration', () {
      final s = _inserting();
      s.toggleDot();
      expect(
        s.input.duration,
        const MusicDuration(DurationType.quarter, dots: 1),
      );
      s.enterNote('C');
      s.toggleDot();
      s.durationKey(4);
      s.enterNote('D');
      expect(describeVoice(s, 0), 'C5/4. D5/8 r/2');
    });

    test('entering at the end of the score adds measures', () {
      final s = _inserting(measures: 1);
      s.durationKey(7);
      s.enterNote('C');
      expect(s.staves.first.measures.length, 1);
      s.enterNote('D');
      expect(s.staves.first.measures.length, 2);
      expect(describeVoice(s, 1), 'D5/1');
      expect(barProblems(s), isEmpty);
    });
  });

  group('octave choice', () {
    test('each note lands within a fourth of the previous one', () {
      final s = _inserting();
      _type(s, 'C G E A');
      expect(describeVoice(s, 0), 'C5/4 G4/4 E4/4 A4/4');
    });

    test('the first note stays near the middle of the staff for the clef', () {
      final treble8vb = _inserting(clef: ClefType.treble8vb);
      treble8vb.enterNote('G');
      expect(describeVoice(treble8vb, 0), startsWith('G3/4'));
      final bass = _inserting(clef: ClefType.bass);
      bass.enterNote('C');
      expect(describeVoice(bass, 0), startsWith('C3/4'));
    });

    test('the key signature applies: F in G major is F sharp', () {
      final s = _inserting(key: 1);
      _type(s, 'F G');
      expect(describeVoice(s, 0), 'F#4/4 G4/4 r/2');
    });
  });

  group('overwrite mode', () {
    test('a longer note replaces what it covers', () {
      final s = _inserting();
      _type(s, 'C D E F');
      s.moveCursor(const ScorePoint(0, 0));
      s.durationKey(6);
      s.enterNote('G');
      expect(describeVoice(s, 0), 'G4/2 E5/4 F5/4');
    });

    test('a shorter note leaves the rest of the old one as rests', () {
      final s = _inserting();
      s.durationKey(7);
      s.enterNote('C');
      s.moveCursor(const ScorePoint(0, 0));
      s.durationKey(5);
      s.enterNote('D');
      expect(describeVoice(s, 0), 'D5/4 r/4 r/2');
    });

    test('writing inside a long note keeps its head as a shorter note', () {
      final s = _inserting();
      s.durationKey(7);
      s.enterNote('C');
      s.moveCursor(ScorePoint(0, 0, ScoreTime.quarter));
      s.durationKey(5);
      s.enterNote('E');
      expect(describeVoice(s, 0), 'C5/4 E5/4 r/2');
    });
  });

  group('a note that does not fit the bar', () {
    test('is tied across the barline', () {
      final s = _inserting();
      _type(s, 'C D E');
      s.durationKey(6);
      s.enterNote('F');
      expect(describeVoice(s, 0), 'C5/4 D5/4 E5/4 F5/4~');
      expect(describeVoice(s, 1), 'F5/4^ r/4 r/2');
      expect(s.input.cursor, ScorePoint(0, 1, ScoreTime.quarter));
      expect(barProblems(s), isEmpty);
      expect(tieProblems(s), isEmpty);
    });

    test('is split into tied values a single value cannot write', () {
      final s = _inserting();
      s.enterNote('C');
      s.durationKey(7);
      s.enterNote('D');
      expect(describeVoice(s, 0), 'C5/4 D5/4~ D5/2~~');
      expect(describeVoice(s, 1), 'D5/4^ r/4 r/2');
    });

    test('a rest continues without a tie', () {
      final s = _inserting();
      _type(s, 'C D E');
      s.durationKey(6);
      s.enterRest();
      expect(describeVoice(s, 0), 'C5/4 D5/4 E5/4 r/4');
      expect(describeVoice(s, 1), 'r/4 r/4 r/2');
    });

    test('the meter is respected in 3/4 and 6/8', () {
      final s34 = _inserting(numerator: 3);
      s34.durationKey(7);
      s34.enterNote('C');
      expect(describeVoice(s34, 0), 'C5/2.~');
      expect(describeVoice(s34, 1), 'C5/4^ r/4 r/4');
      final s68 = _inserting(numerator: 6, denominator: 8);
      s68.durationKey(6);
      _type(s68, 'C D');
      expect(barProblems(s68), isEmpty);
    });
  });

  group('chords and intervals', () {
    test('adding a pitch makes a chord', () {
      final s = _inserting();
      s.enterNote('C');
      s.addNoteToChord('E');
      s.addNoteToChord('G');
      expect(describeVoice(s, 0), '<C5 E5 G5>/4 r/4 r/2');
      // The cursor stays after the chord.
      expect(s.input.cursor, ScorePoint(0, 0, ScoreTime.quarter));
    });

    test('intervals above and below in the key', () {
      final s = _inserting(key: 1);
      s.enterNote('D');
      s.addInterval(3);
      s.addInterval(-4);
      expect(describeVoice(s, 0), '<A4 D5 F#5>/4 r/4 r/2');
    });

    test('a duplicate pitch is not added twice', () {
      final s = _inserting();
      s.enterNote('C');
      s.addPitchToChord(const Pitch(step: 'C', octave: 5));
      expect(describeVoice(s, 0), 'C5/4 r/4 r/2');
    });
  });

  group('ties', () {
    test('T in insertion mode writes a tied note of the same pitch', () {
      final s = _inserting();
      s.enterNote('C');
      s.toggleTie();
      expect(describeVoice(s, 0), 'C5/4~ C5/4^ r/2');
      expect(tieProblems(s), isEmpty);
    });

    test('T on a selected chord ties every note', () {
      final s = _inserting();
      s.enterNote('C');
      s.addNoteToChord('E');
      s.toggleTie();
      expect(describeVoice(s, 0), '<C5~ E5~>/4 <C5^ E5^>/4 r/2');
    });

    test('T in selection mode ties to a matching next note, or unties', () {
      final s = _inserting();
      _type(s, 'C C D');
      s.exitInsertMode();
      final first = s.eventsIn(0, 0).first;
      s.select(first);
      s.toggleTie();
      expect(describeVoice(s, 0), 'C5/4~ C5/4^ D5/4 r/4');
      s.select(s.eventsIn(0, 0).first);
      s.toggleTie();
      expect(describeVoice(s, 0), 'C5/4 C5/4 D5/4 r/4');
    });

    test('T before a different pitch writes a tied copy after it', () {
      final s = _inserting();
      _type(s, 'C D');
      s.exitInsertMode();
      s.select(s.eventsIn(0, 0).first);
      s.toggleTie();
      expect(describeVoice(s, 0), 'C5/4~ C5/4^ r/2');
    });

    test('changing the pitch of a tied note removes the broken tie', () {
      final s = _inserting();
      s.enterNote('C');
      s.toggleTie();
      s.exitInsertMode();
      s.select(s.eventsIn(0, 0)[1]);
      s.transposeChromatic(2);
      expect(describeVoice(s, 0), 'C5/4 D5/4 r/2');
      expect(tieProblems(s), isEmpty);
    });

    test('overwriting the second note of a tie removes the tie', () {
      final s = _inserting();
      s.enterNote('C');
      s.toggleTie();
      s.moveCursor(ScorePoint(0, 0, ScoreTime.quarter));
      s.enterNote('E');
      expect(describeVoice(s, 0), 'C5/4 E5/4 r/2');
      expect(tieProblems(s), isEmpty);
    });
  });

  group('pitch changes', () {
    test('arrows move by semitone, spelled by direction', () {
      final s = _inserting();
      s.enterNote('C');
      s.transposeChromatic(1);
      expect(describeVoice(s, 0), startsWith('C#5/4'));
      s.transposeChromatic(-1);
      s.transposeChromatic(-1);
      expect(describeVoice(s, 0), startsWith('B4/4'));
    });

    test('octave, diatonic steps, respelling and explicit accidentals', () {
      final s = _inserting();
      s.enterNote('C');
      s.transposeOctave(-1);
      expect(describeVoice(s, 0), startsWith('C4/4'));
      s.transposeDiatonic(2);
      expect(describeVoice(s, 0), startsWith('E4/4'));
      s.setAlter(-1);
      expect(describeVoice(s, 0), startsWith('Eb4/4'));
      s.respell();
      expect(describeVoice(s, 0), startsWith('D#4/4'));
      s.raiseAccidental();
      expect(describeVoice(s, 0), startsWith('D##4/4'));
      s.raiseAccidental();
      expect(describeVoice(s, 0), startsWith('D##4/4'));
      s.lowerAccidental();
      s.lowerAccidental();
      expect(describeVoice(s, 0), startsWith('D4/4'));
    });

    test('a selected note of a chord moves alone', () {
      final s = _inserting();
      s.enterNote('C');
      s.addNoteToChord('E');
      s.exitInsertMode();
      final chord = s.eventsIn(0, 0).first;
      final e5 = (chord.element as Chord).notes.firstWhere(
        (n) => n.pitch.step == 'E',
      );
      s.select(chord.copyWith(note: e5));
      s.transposeChromatic(1);
      expect(describeVoice(s, 0), startsWith('<C5 F5>/4'));
    });

    test('a dragged note takes the new pitch', () {
      final s = _inserting();
      s.enterNote('C');
      s.exitInsertMode();
      final ref = s.eventsIn(0, 0).first;
      s.setPitch(ref, const Pitch(step: 'A', octave: 4));
      expect(describeVoice(s, 0), startsWith('A4/4'));
      expect(s.undoLabel, 'Move A4');
    });
  });

  group('durations of selected elements', () {
    test('a number key in selection mode changes the selected note', () {
      final s = _inserting();
      _type(s, 'C D E F');
      s.exitInsertMode();
      s.select(s.eventsIn(0, 0).first);
      s.durationKey(6);
      expect(describeVoice(s, 0), 'C5/2 E5/4 F5/4');
      s.durationKey(4);
      expect(describeVoice(s, 0), 'C5/8 r/8 r/4 E5/4 F5/4');
    });

    test('a dot on a selected note overwrites what follows', () {
      final s = _inserting();
      _type(s, 'C D E F');
      s.exitInsertMode();
      s.select(s.eventsIn(0, 0).first);
      s.toggleDot();
      expect(describeVoice(s, 0), 'C5/4. r/8 E5/4 F5/4');
      expect(barProblems(s), isEmpty);
    });
  });

  group('deleting', () {
    test('a note becomes a rest of the same length', () {
      final s = _inserting();
      _type(s, 'C D E F');
      s.exitInsertMode();
      s.select(s.eventsIn(0, 0)[1]);
      s.deleteSelection();
      expect(describeVoice(s, 0), 'C5/4 r/4 E5/4 F5/4');
      expect(barProblems(s), isEmpty);
    });

    test('a selected chord tone leaves the chord', () {
      final s = _inserting();
      s.enterNote('C');
      s.addNoteToChord('E');
      s.addNoteToChord('G');
      s.exitInsertMode();
      final chord = s.eventsIn(0, 0).first;
      s.select(chord.copyWith(note: (chord.element as Chord).notes[1]));
      s.deleteSelection();
      expect(describeVoice(s, 0), startsWith('<C5 G5>/4'));
      final again = s.eventsIn(0, 0).first;
      s.select(again.copyWith(note: (again.element as Chord).notes[1]));
      s.deleteSelection();
      expect(describeVoice(s, 0), startsWith('C5/4 '));
    });

    test('a range becomes rests on the beat', () {
      final s = _inserting(measures: 2);
      _type(s, 'C D E F G A B C');
      s.exitInsertMode();
      s.selectRange(
        ScorePoint(0, 0, ScoreTime.quarter),
        ScorePoint(0, 1, ScoreTime.quarter),
      );
      s.deleteSelection();
      expect(describeVoice(s, 0), 'C5/4 r/4 r/2');
      expect(describeVoice(s, 1), 'r/4 A5/4 B5/4 C6/4');
      expect(barProblems(s), isEmpty);
    });

    test('whole measures', () {
      final s = _inserting(measures: 2);
      _type(s, 'C D E F G A B C');
      s.exitInsertMode();
      s.selectMeasures(0, 0);
      s.deleteSelection();
      expect(describeVoice(s, 0), 'r/1');
      expect(describeVoice(s, 1), 'G5/4 A5/4 B5/4 C6/4');
    });
  });

  group('voices', () {
    test('voice 2 gets its own list and fills with rests', () {
      final s = _inserting();
      _type(s, 'C D E F');
      s.setVoice(2);
      s.moveCursor(const ScorePoint(0, 0));
      s.durationKey(6);
      s.enterNote('A');
      expect(s.staves.first.measures.first, isA<MultiVoiceMeasure>());
      expect(describeVoice(s, 0), 'C5/4 D5/4 E5/4 F5/4');
      expect(describeVoice(s, 0, voice: 2), 'A4/2 r/2');
      expect(barProblems(s), isEmpty);
    });

    test('capacity is per voice: voice 2 overflow ties into its next bar', () {
      final s = _inserting();
      s.setVoice(2);
      s.moveCursor(ScorePoint(0, 0, ScoreTime(3, 4)));
      s.durationKey(6);
      s.enterNote('A');
      expect(describeVoice(s, 0), 'r/1');
      expect(describeVoice(s, 0, voice: 2), 'r/2 r/4 A4/4~');
      expect(describeVoice(s, 1, voice: 2), 'A4/4^ r/4 r/2');
      expect(describeVoice(s, 1), 'r/1');
      expect(barProblems(s), isEmpty);
    });

    test('deleting the only notes of voice 2 empties it', () {
      final s = _inserting();
      s.setVoice(2);
      s.enterNote('A');
      s.exitInsertMode();
      s.selectMeasures(0, 0);
      s.deleteSelection();
      expect(describeVoice(s, 0, voice: 2), '');
      expect(barProblems(s), isEmpty);
    });

    test('notes in voice 2 carry their voice number', () {
      final s = _inserting();
      s.setVoice(2);
      s.enterNote('A');
      final n = s.eventsIn(0, 0, voice: 2).first.element as Note;
      expect(n.voice, 2);
      expect(() => s.setVoice(5), throwsArgumentError);
    });
  });

  group('tuplets', () {
    test('an empty triplet at the cursor is filled by entering notes', () {
      final s = _inserting();
      s.makeTuplet(3, 2);
      s.durationKey(4);
      _type(s, 'C D E');
      expect(describeVoice(s, 0), '[3:2 C5/8 D5/8 E5/8] r/4 r/2');
      expect(s.input.cursor, ScorePoint(0, 0, ScoreTime.quarter));
      s.durationKey(5);
      s.enterNote('F');
      expect(describeVoice(s, 0), '[3:2 C5/8 D5/8 E5/8] F5/4 r/2');
      expect(barProblems(s), isEmpty);
    });

    test('a selected note becomes the first of a tuplet', () {
      final s = _inserting();
      s.durationKey(6);
      s.enterNote('C');
      s.exitInsertMode();
      s.select(s.eventsIn(0, 0).first);
      s.makeTuplet(3, 2);
      expect(describeVoice(s, 0), '[3:2 C5/4 r/4 r/4] r/2');
    });

    test('a note inside a tuplet is cut to the room left in it', () {
      final s = _inserting();
      s.makeTuplet(3, 2);
      s.durationKey(4);
      s.enterNote('C');
      s.durationKey(6);
      s.enterNote('D');
      expect(describeVoice(s, 0), '[3:2 C5/8 D5/8~ D5/8^] r/4 r/2');
      expect(s.input.cursor, ScorePoint(0, 0, ScoreTime.quarter));
      expect(barProblems(s), isEmpty);
    });

    test('a span that cannot be divided is refused', () {
      final s = _inserting();
      s.toggleDot();
      expect(() => s.makeTuplet(3, 2), throwsA(isA<EditException>()));
    });

    test('deleting every note of a tuplet turns it back into rests', () {
      final s = _inserting();
      s.makeTuplet(3, 2);
      s.durationKey(4);
      _type(s, 'C D E');
      s.exitInsertMode();
      final events = s.eventsIn(0, 0).take(3).toList();
      s.clearSelection();
      for (final e in events) {
        s.toggleInSelection(e);
      }
      s.deleteSelection();
      expect(describeVoice(s, 0), 'r/4 r/4 r/2');
    });

    test('a long note written over a tuplet removes it whole', () {
      final s = _inserting();
      s.makeTuplet(3, 2);
      s.durationKey(4);
      _type(s, 'C D E');
      s.moveCursor(const ScorePoint(0, 0));
      s.durationKey(6);
      s.enterNote('G');
      expect(describeVoice(s, 0), 'G4/2 r/2');
    });
  });
}
