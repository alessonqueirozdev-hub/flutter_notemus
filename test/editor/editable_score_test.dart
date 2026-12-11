import 'package:flutter/gestures.dart' show PointerDeviceKind;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_test/flutter_test.dart';

import '../golden/_harness.dart' show loadNotemusFonts;

/// Two bars of 4/4 in the treble clef: C D E F | G A B C.
Staff _scale() {
  final staff = Staff();
  const steps = ['C', 'D', 'E', 'F', 'G', 'A', 'B', 'C'];
  for (var bar = 0; bar < 2; bar++) {
    final m = Measure();
    if (bar == 0) {
      m.elements
        ..add(Clef(clefType: ClefType.treble))
        ..add(TimeSignature(numerator: 4, denominator: 4));
    }
    for (var i = 0; i < 4; i++) {
      final k = bar * 4 + i;
      m.elements.add(
        Note(
          pitch: Pitch(step: steps[k], octave: k == 7 ? 5 : 4),
          duration: const MusicDuration(DurationType.quarter),
        ),
      );
    }
    staff.add(m);
  }
  return staff;
}

Future<EditableScoreState> _pump(
  WidgetTester tester,
  ScoreEditorController controller, {
  Size size = const Size(800, 400),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: size.width,
          height: size.height,
          child: EditableScore(controller: controller),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return tester.state<EditableScoreState>(find.byType(EditableScore));
}

Offset _centerOf(EditableScoreState state, MusicalElement e) =>
    state.layout!.boundsOf(e)!.center;

void main() {
  setUpAll(loadNotemusFonts);

  testWidgets('lays out the session staff and exposes its geometry', (
    tester,
  ) async {
    final controller = ScoreEditorController.forStaff(_scale());
    addTearDown(controller.dispose);
    final state = await _pump(tester, controller);
    final layout = state.layout!;
    expect(controller.layout, same(layout));
    expect(layout.measureCount, 2);
    expect(layout.eventsOf(0), hasLength(4));
    expect(layout.eventsOf(1).map((e) => e.offset), [
      ScoreTime.zero,
      ScoreTime.quarter,
      ScoreTime.half,
      ScoreTime(3, 4),
    ]);
    // Rhythmic positions grow left to right.
    final xs = [
      for (var i = 0; i < 4; i++)
        layout.xFor(ScorePoint(0, 0, ScoreTime.quarter * i))!,
    ];
    for (var i = 1; i < 4; i++) {
      expect(xs[i], greaterThan(xs[i - 1]));
    }
  });

  testWidgets('a tap selects the note under it, Ctrl+tap adds to it', (
    tester,
  ) async {
    final controller = ScoreEditorController.forStaff(_scale());
    addTearDown(controller.dispose);
    final state = await _pump(tester, controller);
    final notes = controller.session.eventsIn(0, 0);
    state.handleTap(
      _centerOf(state, notes[1].element),
      ctrl: false,
      shift: false,
    );
    var sel = controller.selection as ElementSelection;
    expect(sel.primary.element, same(notes[1].element));
    state.handleTap(
      _centerOf(state, notes[3].element),
      ctrl: true,
      shift: false,
    );
    sel = controller.selection as ElementSelection;
    expect(sel.elements.map((r) => r.element), [
      notes[1].element,
      notes[3].element,
    ]);
    // Shift+tap from a single element makes a range.
    state.handleTap(
      _centerOf(state, notes[0].element),
      ctrl: false,
      shift: false,
    );
    state.handleTap(
      _centerOf(state, notes[2].element),
      ctrl: false,
      shift: true,
    );
    final range = controller.selection as RangeSelection;
    expect(range.start, const ScorePoint(0, 0));
    expect(range.end, ScorePoint(0, 0, ScoreTime(3, 4)));
  });

  testWidgets('a tap on an empty part of a bar selects the bar', (
    tester,
  ) async {
    final controller = ScoreEditorController.forStaff(_scale());
    addTearDown(controller.dispose);
    final state = await _pump(tester, controller);
    final layout = state.layout!;
    final system = layout.systemOf(1)!;
    final extent = layout.staffExtent(system)!;
    final events = layout.eventsOf(1);
    // Between two notes, on the top line, clear of both notes' boxes: a
    // note's box runs from its origin past its head (plus the tap
    // tolerance), so the free white is nearer the second note than the
    // midpoint once crotchets are spaced as tightly as engraved music.
    final x = events[1].x + (events[2].x - events[1].x) * 0.7;
    state.handleTap(Offset(x, extent.top), ctrl: false, shift: false);
    final range = controller.selection as RangeSelection;
    expect(range.firstMeasure, 1);
    expect(range.lastMeasure, 1);
    // Far below the staff clears it.
    state.handleTap(Offset(x, extent.bottom + 300), ctrl: false, shift: false);
    expect(controller.selection, isA<EmptySelection>());
  });

  testWidgets(
    'insertion mode: the ghost follows the pointer, a tap writes it',
    (tester) async {
      final controller = ScoreEditorController.forStaff(_scale());
      addTearDown(controller.dispose);
      final state = await _pump(tester, controller);
      final session = controller.session;
      session.enterInsertMode(at: const ScorePoint(0, 0));
      await tester.pump();
      final layout = state.layout!;
      final system = layout.systemOf(0)!;
      final x = layout.eventsOf(0)[2].x + 2;
      // The top line of the treble staff is F5.
      final y = layout.yForStaffPosition(4, system);
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      final origin = tester.getTopLeft(find.byType(CustomPaint).last);
      await gesture.addPointer(location: origin + Offset(x, y));
      await gesture.moveTo(origin + Offset(x, y + 1));
      await tester.pump();
      final ghost = controller.ghost!;
      expect(ghost.point, ScorePoint(0, 0, ScoreTime.half));
      expect(ghost.pitch, const Pitch(step: 'F', octave: 5));
      expect(ghost.staffPosition, 4);

      state.handleTap(Offset(x, y));
      await tester.pump();
      final written = session.eventsIn(0, 0)[2].element as Note;
      expect(written.pitch, const Pitch(step: 'F', octave: 5));
      expect(session.input.cursor, ScorePoint(0, 0, ScoreTime(3, 4)));
      expect(session.undoLabel, 'Enter F5');
      // The layout was redone for the new revision.
      expect(state.layout, isNot(same(layout)));
    },
  );

  testWidgets('the key signature applies to a clicked pitch', (tester) async {
    final staff = _scale();
    staff.measures.first.elements.insert(1, KeySignature(-1));
    final controller = ScoreEditorController.forStaff(staff);
    addTearDown(controller.dispose);
    final state = await _pump(tester, controller);
    controller.session.enterInsertMode(at: const ScorePoint(0, 0));
    final layout = state.layout!;
    final system = layout.systemOf(0)!;
    // The middle line of the treble staff is B: B flat in F major.
    state.handleTap(
      Offset(layout.eventsOf(0)[0].x, layout.yForStaffPosition(0, system)),
    );
    final n = controller.session.eventsIn(0, 0).first.element as Note;
    expect(n.pitch, const Pitch(step: 'B', octave: 4, alter: -1));
  });

  testWidgets('colours, loop band and scrolling', (tester) async {
    final staff = _scale();
    for (var i = 0; i < 30; i++) {
      final m = Measure();
      for (var k = 0; k < 4; k++) {
        m.elements.add(
          Note(
            pitch: const Pitch(step: 'G', octave: 4),
            duration: const MusicDuration(DurationType.quarter),
          ),
        );
      }
      staff.add(m);
    }
    final controller = ScoreEditorController.forStaff(staff);
    addTearDown(controller.dispose);
    final state = await _pump(tester, controller, size: const Size(600, 300));
    var notified = 0;
    controller.addListener(() => notified++);
    final first = controller.session.eventsIn(0, 0).first.element;
    controller.setColor(first, const Color(0xFFE11D48));
    expect(controller.colors[first], const Color(0xFFE11D48));
    controller.highlight([first], null);
    expect(controller.colors, isEmpty);
    controller.setLoop(const ScorePoint(0, 1), const ScorePoint(0, 3));
    expect(
      controller.loop,
      const ScoreBand(ScorePoint(0, 1), ScorePoint(0, 3)),
    );
    expect(notified, 3);
    await tester.pump();
    expect(state.scrollController.offset, 0);
    final last = controller.session.eventsIn(0, 31).first.element;
    final future = controller.scrollTo(last);
    await tester.pumpAndSettle();
    expect(await future, isTrue);
    expect(state.scrollController.offset, greaterThan(0));
    controller.clearLoop();
    expect(controller.loop, isNull);
  });

  testWidgets('undo through the controller relays out the score', (
    tester,
  ) async {
    final controller = ScoreEditorController.forStaff(_scale());
    addTearDown(controller.dispose);
    final state = await _pump(tester, controller);
    final before = controller.revision;
    controller.session.select(controller.session.eventsIn(0, 0).first);
    controller.session.deleteSelection();
    expect(controller.revision, before + 1);
    await tester.pump();
    final after = state.layout!;
    expect(after.eventsOf(0).first.positioned.element, isA<Rest>());
    controller.session.undo();
    await tester.pump();
    expect(state.layout!.eventsOf(0).first.positioned.element, isA<Note>());
  });
}
