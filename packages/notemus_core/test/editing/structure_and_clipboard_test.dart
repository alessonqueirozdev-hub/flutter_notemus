import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

import 'editing_test_support.dart';

EditSession _scale({int measures = 2}) {
  final s = restSession(measures: measures);
  s.enterInsertMode(at: const ScorePoint(0, 0));
  for (final l in 'C D E F G A B C'.split(' ')) {
    s.enterNote(l);
  }
  s.exitInsertMode();
  s.clearSelection();
  return s;
}

void main() {
  group('clef and key changes', () {
    test('a clef at the start of a bar replaces its clef', () {
      final s = _scale();
      s.select(s.eventsIn(0, 0).first);
      s.setClef(Clef(clefType: ClefType.bass));
      final clefs = s.staves.first.measures.first.elements.whereType<Clef>();
      expect(clefs.single.actualClefType, ClefType.bass);
      // The opening block stays in order.
      final m = s.staves.first.measures.first.elements;
      expect(
        m.indexOf(clefs.single),
        lessThan(m.indexWhere((e) => e is TimeSignature)),
      );
    });

    test('a clef change mid-bar stands before its note', () {
      final s = _scale();
      s.select(s.eventsIn(0, 0)[2]);
      s.setClef(Clef(clefType: ClefType.alto));
      final m = s.staves.first.measures.first.elements;
      final i = m.indexWhere(
        (e) => e is Clef && e.actualClefType == ClefType.alto,
      );
      expect((m[i + 1] as Note).pitch.step, 'E');
      expect(
        s.clefAt(ScorePoint(0, 0, ScoreTime(3, 4)))!.actualClefType,
        ClefType.alto,
      );
      expect(
        s.clefAt(ScorePoint(0, 0, ScoreTime.quarter))!.actualClefType,
        ClefType.treble,
      );
    });

    test('a key change applies from its bar and records the old key', () {
      final s = _scale();
      s.setKeySignature(2, measure: 1);
      expect(s.keyAt(0, 0), 0);
      expect(s.keyAt(0, 1), 2);
      final ks = s.staves.first.measures[1].elements
          .whereType<KeySignature>()
          .single;
      expect(ks.previousCount, 0);
      // Pitches did not change.
      expect(describeVoice(s, 1), 'G5/4 A5/4 B5/4 C6/4');
      s.enterInsertMode(at: const ScorePoint(0, 1));
      s.enterNote('F');
      expect(describeVoice(s, 1), startsWith('F#5/4'));
      expect(() => s.setKeySignature(8), throwsArgumentError);
    });
  });

  group('measures', () {
    test('inserting empty measures', () {
      final s = _scale();
      s.insertMeasures(2, before: 1);
      expect(s.staves.first.measures, hasLength(4));
      expect(describeVoice(s, 1), 'r/1');
      expect(describeVoice(s, 2), 'r/1');
      expect(describeVoice(s, 3), 'G5/4 A5/4 B5/4 C6/4');
      expect(barProblems(s), isEmpty);
    });

    test('inserting before the first bar moves the clef, key and meter', () {
      final s = _scale();
      s.insertMeasures(1, before: 0);
      final first = s.staves.first.measures.first.elements;
      expect(first.whereType<Clef>(), hasLength(1));
      expect(first.whereType<TimeSignature>(), hasLength(1));
      expect(s.staves.first.measures[1].elements.whereType<Clef>(), isEmpty);
      expect(barProblems(s), isEmpty);
    });

    test('appending and deleting', () {
      final s = _scale();
      s.appendMeasures(2);
      expect(s.staves.first.measures, hasLength(4));
      s.selectMeasures(1, 2);
      s.deleteMeasures();
      expect(s.staves.first.measures, hasLength(2));
      expect(describeVoice(s, 0), 'C5/4 D5/4 E5/4 F5/4');
      expect(describeVoice(s, 1), 'r/1');
    });

    test('deleting the first bar keeps the opening block', () {
      final s = _scale();
      s.deleteMeasures(first: 0, last: 0);
      final first = s.staves.first.measures.first.elements;
      expect(first.whereType<Clef>(), hasLength(1));
      expect(first.whereType<TimeSignature>(), hasLength(1));
      expect(describeVoice(s, 0), 'G5/4 A5/4 B5/4 C6/4');
    });

    test('deleting every bar leaves one empty bar', () {
      final s = _scale();
      s.deleteMeasures(first: 0, last: 1);
      expect(s.staves.first.measures, hasLength(1));
      expect(describeVoice(s, 0), 'r/1');
      expect(
        s.staves.first.measures.first.elements.whereType<Clef>(),
        hasLength(1),
      );
    });

    test('every staff keeps the same bars', () {
      final s = EditSession(
        Score.grandStaff(
          restStaff(measures: 2),
          restStaff(measures: 2, clef: ClefType.bass),
        ),
      );
      s.insertMeasures(1, before: 1);
      s.appendMeasures(1);
      expect(s.staves.map((st) => st.measures.length), [4, 4]);
      s.deleteMeasures(first: 0, last: 1);
      expect(s.staves.map((st) => st.measures.length), [2, 2]);
      expect(barProblems(s), isEmpty);
    });
  });

  group('copy, cut and paste', () {
    test('copy a bar and paste it over another', () {
      final s = _scale(measures: 3);
      s.selectMeasures(0, 0);
      final clip = s.copy()!;
      expect(clip.length, ScoreTime.whole);
      s.paste(clip, at: const ScorePoint(0, 2));
      expect(describeVoice(s, 2), 'C5/4 D5/4 E5/4 F5/4');
      // The pasted notes are new objects.
      final a = s.eventsIn(0, 0).first.element;
      final b = s.eventsIn(0, 2).first.element;
      expect(identical(a, b), isFalse);
      expect(s.selection, isA<RangeSelection>());
    });

    test('paste across a barline ties what straddles it', () {
      final s = _scale(measures: 3);
      s.selectRange(const ScorePoint(0, 0), ScorePoint(0, 0, ScoreTime.half));
      final clip = s.copy()!;
      s.paste(clip, at: ScorePoint(0, 1, ScoreTime(3, 4)));
      expect(describeVoice(s, 1), 'G5/4 A5/4 B5/4 C5/4');
      expect(describeVoice(s, 2), 'D5/4 r/4 r/2');
    });

    test('paste past the end adds measures', () {
      final s = _scale();
      s.selectMeasures(0, 1);
      final clip = s.copy()!;
      s.paste(clip, at: const ScorePoint(0, 1));
      expect(s.staves.first.measures, hasLength(3));
      expect(describeVoice(s, 2), 'G5/4 A5/4 B5/4 C6/4');
      expect(barProblems(s), isEmpty);
    });

    test('cut leaves rests, and a single element copies alone', () {
      final s = _scale();
      s.select(s.eventsIn(0, 0)[1]);
      final clip = s.cut()!;
      expect(describeVoice(s, 0), 'C5/4 r/4 E5/4 F5/4');
      expect(clip.length, ScoreTime.quarter);
      s.paste(clip, at: ScorePoint(0, 1, ScoreTime.half));
      expect(describeVoice(s, 1), 'G5/4 A5/4 D5/4 C6/4');
      expect(s.undoHistory.last, 'Paste');
    });

    test('tuplets, ties and dynamics are copied', () {
      final s = restSession(measures: 2);
      s.enterInsertMode();
      s.makeTuplet(3, 2);
      s.durationKey(4);
      for (final l in ['C', 'D', 'E']) {
        s.enterNote(l);
      }
      s.durationKey(5);
      s.enterNote('F');
      s.toggleTie();
      s.exitInsertMode();
      s.select(s.eventsIn(0, 0)[3]);
      s.addDynamic(DynamicType.p);
      s.selectMeasures(0, 0);
      s.paste(s.copy()!, at: const ScorePoint(0, 1));
      expect(describeVoice(s, 1), describeVoice(s, 0));
      expect(
        s.staves.first.measures[1].elements.whereType<Dynamic>(),
        hasLength(1),
      );
      expect(tieProblems(s), isEmpty);
    });
  });

  group('selection and navigation', () {
    test('arrows move through elements and across bars', () {
      final s = _scale();
      s.select(s.eventsIn(0, 0)[3]);
      s.selectNext();
      final p = (s.selection as ElementSelection).primary;
      expect(p.measure, 1);
      expect((p.element as Note).pitch.step, 'G');
      s.selectPrevious();
      expect(
        ((s.selection as ElementSelection).primary.element as Note).pitch.step,
        'F',
      );
    });

    test('Shift+arrows grow a range', () {
      final s = _scale();
      s.select(s.eventsIn(0, 0)[1]);
      s.selectNext(extend: true);
      s.selectNext(extend: true);
      final r = s.selection as RangeSelection;
      expect(r.start, ScorePoint(0, 0, ScoreTime.quarter));
      expect(r.end, const ScorePoint(0, 1));
      expect(s.selectedElements(), hasLength(3));
    });

    test('next and previous measure, staff up and down, chord tones', () {
      final s = EditSession(
        Score.grandStaff(
          restStaff(measures: 2),
          restStaff(measures: 2, clef: ClefType.bass),
        ),
      );
      s.enterInsertMode();
      s.enterNote('C');
      s.addNoteToChord('E');
      s.addNoteToChord('G');
      s.exitInsertMode();
      s.nextMeasure();
      expect((s.selection as ElementSelection).primary.measure, 1);
      s.previousMeasure();
      s.moveStaff(1);
      expect((s.selection as ElementSelection).primary.staff, 1);
      s.moveStaff(-1);
      s.moveInChord(1);
      expect((s.selection as ElementSelection).primary.note!.pitch.step, 'C');
      s.moveInChord(1);
      expect((s.selection as ElementSelection).primary.note!.pitch.step, 'E');
      s.moveInChord(-1);
      expect((s.selection as ElementSelection).primary.note!.pitch.step, 'C');
    });

    test('in insertion mode the arrows move the cursor', () {
      final s = _scale();
      s.enterInsertMode(at: const ScorePoint(0, 0));
      s.selectNext();
      expect(s.input.cursor, ScorePoint(0, 0, ScoreTime.quarter));
      s.selectPrevious();
      expect(s.input.cursor, const ScorePoint(0, 0));
      s.nextMeasure();
      expect(s.input.cursor, const ScorePoint(0, 1));
    });

    test('Ctrl+click toggles elements in a list', () {
      final s = _scale();
      final e = s.eventsIn(0, 0);
      s.toggleInSelection(e[0]);
      s.toggleInSelection(e[2]);
      expect((s.selection as ElementSelection).elements, hasLength(2));
      s.toggleInSelection(e[0]);
      expect(
        (s.selection as ElementSelection).elements.single.element,
        e[2].element,
      );
    });

    test('measure selection and select all', () {
      final s = _scale();
      s.selectMeasures(1, 1);
      expect(s.selectedElements(), hasLength(4));
      s.selectAll();
      expect(s.selectedElements(), hasLength(8));
    });

    test('refFor finds a model element, a chord tone too', () {
      final s = _scale();
      final g = s.eventsIn(0, 1).first.element;
      expect(s.refFor(g)!.measure, 1);
      s.enterInsertMode(at: const ScorePoint(0, 0));
      s.enterNote('C');
      s.addNoteToChord('E');
      final chord = s.eventsIn(0, 0).first.element as Chord;
      final ref = s.refFor(chord.notes.last)!;
      expect(ref.element, same(chord));
      expect(ref.note, same(chord.notes.last));
    });

    test('elementAt and resolve', () {
      final s = _scale();
      final at = s.elementAt(ScorePoint(0, 0, ScoreTime(3, 8)))!;
      expect((at.element as Note).pitch.step, 'D');
      final old = s.eventsIn(0, 0).first;
      s.select(old);
      s.toggleArticulation(ArticulationType.tenuto);
      final now = s.resolve(old)!;
      expect(identical(now.element, old.element), isFalse);
      expect((now.element as Note).articulations, [ArticulationType.tenuto]);
    });
  });
}
