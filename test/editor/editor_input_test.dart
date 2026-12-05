// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_test/flutter_test.dart';

import '../golden/_harness.dart' show loadNotemusFonts;

Staff _rests({int bars = 2}) {
  final staff = Staff();
  for (var bar = 0; bar < bars; bar++) {
    final m = Measure();
    if (bar == 0) {
      m.elements
        ..add(Clef(clefType: ClefType.treble))
        ..add(TimeSignature(numerator: 4, denominator: 4));
    }
    m.elements.add(Rest(duration: const MusicDuration(DurationType.whole)));
    staff.add(m);
  }
  return staff;
}

String _pitches(EditSession s, int bar) => [
  for (final r in s.eventsIn(0, bar))
    switch (r.element) {
      Note n => '${n.pitch.step}${n.pitch.octave}',
      Chord c =>
        '<${c.notes.map((n) => '${n.pitch.step}${n.pitch.octave}').join(' ')}>',
      Rest _ => 'r',
      _ => '?',
    },
].join(' ');

Future<EditableScoreState> _pump(
  WidgetTester tester,
  ScoreEditorController controller,
) async {
  await tester.binding.setSurfaceSize(const Size(800, 400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: EditableScore(controller: controller, autofocus: true),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return tester.state<EditableScoreState>(find.byType(EditableScore));
}

void main() {
  setUpAll(loadNotemusFonts);

  group('ScoreEditorShortcuts', () {
    late ScoreEditorController controller;
    late ScoreEditorShortcuts keys;
    late EditSession s;

    setUp(() {
      controller = ScoreEditorController.forStaff(_rests());
      keys = ScoreEditorShortcuts(controller);
      s = controller.session;
    });
    tearDown(() => controller.dispose());

    KeyEventResult press(
      LogicalKeyboardKey key, {
      bool ctrl = false,
      bool shift = false,
      bool alt = false,
      String? character,
    }) => keys.handleKey(
      key,
      ctrl: ctrl,
      shift: shift,
      alt: alt,
      character: character,
    );

    test('N, letters, durations, rest and Esc', () {
      expect(press(LogicalKeyboardKey.keyC), KeyEventResult.ignored);
      press(LogicalKeyboardKey.keyN);
      expect(s.input.isInserting, isTrue);
      press(LogicalKeyboardKey.keyC);
      press(LogicalKeyboardKey.digit4);
      press(LogicalKeyboardKey.keyD);
      press(LogicalKeyboardKey.keyE);
      press(LogicalKeyboardKey.digit0);
      press(LogicalKeyboardKey.digit6);
      press(LogicalKeyboardKey.keyG);
      // G is nearest the E before the rest; the half note runs into bar 2.
      expect(_pitches(s, 0), startsWith('C5 D5 E5 r G5'));
      press(LogicalKeyboardKey.escape);
      expect(s.input.isInserting, isFalse);
      expect(s.selection, isA<ElementSelection>());
    });

    test(
      'the same letter is a pitch in one state and a command in the other',
      () {
        press(LogicalKeyboardKey.keyN);
        press(LogicalKeyboardKey.keyF);
        press(LogicalKeyboardKey.escape);
        // Selection mode: F is a fermata on the selected note.
        press(LogicalKeyboardKey.keyF);
        final n = s.eventsIn(0, 0).first.element as Note;
        expect(n.pitch.step, 'F');
        expect(n.ornaments.single.type, OrnamentType.fermata);
      },
    );

    test('chords, intervals, ties and accidentals', () {
      press(LogicalKeyboardKey.keyN);
      press(LogicalKeyboardKey.keyC);
      press(LogicalKeyboardKey.keyE, shift: true);
      // A third above the top note, E.
      press(LogicalKeyboardKey.digit3, alt: true);
      expect(_pitches(s, 0), startsWith('<C5 E5 G5>'));
      press(LogicalKeyboardKey.keyT);
      expect(_pitches(s, 0), startsWith('<C5 E5 G5> <C5 E5 G5>'));
      press(LogicalKeyboardKey.keyD);
      press(LogicalKeyboardKey.arrowUp);
      expect(_pitches(s, 0), endsWith('D5 r'));
      final d = s.eventsIn(0, 0)[2].element as Note;
      expect(d.pitch, const Pitch(step: 'D', octave: 5, alter: 1));
      press(LogicalKeyboardKey.arrowDown, ctrl: true);
      expect((s.eventsIn(0, 0)[2].element as Note).pitch.octave, 4);
      press(LogicalKeyboardKey.keyJ);
      expect(
        (s.eventsIn(0, 0)[2].element as Note).pitch,
        const Pitch(step: 'E', octave: 4, alter: -1),
      );
      press(LogicalKeyboardKey.minus, character: '-');
      expect(
        (s.eventsIn(0, 0)[2].element as Note).pitch,
        const Pitch(step: 'E', octave: 4, alter: -2),
      );
    });

    test('undo, redo, select all, delete, copy and paste', () {
      press(LogicalKeyboardKey.keyN);
      for (final k in [LogicalKeyboardKey.keyC, LogicalKeyboardKey.keyD]) {
        press(k);
      }
      press(LogicalKeyboardKey.keyZ, ctrl: true);
      expect(_pitches(s, 0), startsWith('C5 r'));
      press(LogicalKeyboardKey.keyZ, ctrl: true, shift: true);
      expect(_pitches(s, 0), startsWith('C5 D5'));
      press(LogicalKeyboardKey.escape);
      s.selectMeasures(0, 0);
      press(LogicalKeyboardKey.keyC, ctrl: true);
      expect(keys.clipboard, isNotNull);
      s.selectMeasures(1, 1);
      press(LogicalKeyboardKey.keyV, ctrl: true);
      expect(_pitches(s, 1), _pitches(s, 0));
      press(LogicalKeyboardKey.delete);
      expect(_pitches(s, 1), 'r');
      press(LogicalKeyboardKey.keyA, ctrl: true);
      expect(s.selection, isA<RangeSelection>());
      press(LogicalKeyboardKey.keyY, ctrl: true);
    });

    test('arrows navigate, Shift extends, Ctrl jumps bars', () {
      press(LogicalKeyboardKey.keyN);
      for (final k in [
        LogicalKeyboardKey.keyC,
        LogicalKeyboardKey.keyD,
        LogicalKeyboardKey.keyE,
        LogicalKeyboardKey.keyF,
        LogicalKeyboardKey.keyG,
      ]) {
        press(k);
      }
      press(LogicalKeyboardKey.escape);
      s.select(s.eventsIn(0, 0).first);
      press(LogicalKeyboardKey.arrowRight);
      expect(
        ((s.selection as ElementSelection).primary.element as Note).pitch.step,
        'D',
      );
      press(LogicalKeyboardKey.arrowRight, shift: true);
      expect(s.selection, isA<RangeSelection>());
      s.select(s.eventsIn(0, 0).first);
      press(LogicalKeyboardKey.arrowRight, ctrl: true);
      expect((s.selection as ElementSelection).primary.measure, 1);
    });

    test('voices, triplets, slurs, grace notes and breath marks', () {
      press(LogicalKeyboardKey.keyN);
      press(LogicalKeyboardKey.digit2, ctrl: true, alt: true);
      expect(s.input.voice, 2);
      press(LogicalKeyboardKey.digit1, ctrl: true, alt: true);
      press(LogicalKeyboardKey.keyQ);
      press(LogicalKeyboardKey.digit4);
      for (final k in [
        LogicalKeyboardKey.keyC,
        LogicalKeyboardKey.keyD,
        LogicalKeyboardKey.keyE,
      ]) {
        press(k);
      }
      expect(_pitches(s, 0), 'C5 D5 E5 r r');
      press(LogicalKeyboardKey.escape);
      s.selectRange(
        const ScorePoint(0, 0),
        ScorePoint(0, 0, ScoreTime.quarter),
      );
      press(LogicalKeyboardKey.keyS);
      final first = s.eventsIn(0, 0).first.element as Note;
      expect(first.slur, SlurType.start);
      s.select(s.eventsIn(0, 0)[1]);
      press(LogicalKeyboardKey.keyG);
      expect(s.eventsIn(0, 0).any((r) => r.isGrace), isTrue);
      s.select(s.eventsIn(0, 0).last);
      press(LogicalKeyboardKey.keyB);
      expect(
        s.staves.first.measures.first.elements.whereType<Breath>(),
        hasLength(1),
      );
    });

    test('Ctrl+Shift+letter inserts and pushes the music on', () {
      press(LogicalKeyboardKey.keyN);
      for (final k in [
        LogicalKeyboardKey.keyC,
        LogicalKeyboardKey.keyD,
        LogicalKeyboardKey.keyE,
        LogicalKeyboardKey.keyF,
      ]) {
        press(k);
      }
      s.moveCursor(const ScorePoint(0, 0));
      press(LogicalKeyboardKey.keyB, ctrl: true, shift: true);
      expect(_pitches(s, 0), 'B4 C5 D5 E5');
      expect(_pitches(s, 1), startsWith('F5'));
    });

    test('a command that does not apply is swallowed, not thrown', () {
      press(LogicalKeyboardKey.keyN);
      press(LogicalKeyboardKey.period);
      expect(press(LogicalKeyboardKey.keyQ), KeyEventResult.handled);
    });
  });

  group('EditableScore input', () {
    testWidgets('keys reach the focused widget', (tester) async {
      final controller = ScoreEditorController.forStaff(_rests());
      addTearDown(controller.dispose);
      await _pump(tester, controller);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      expect(_pitches(controller.session, 0), startsWith('A4'));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(_pitches(controller.session, 0), 'r');
    });

    testWidgets('dragging a note changes its pitch, with a preview', (
      tester,
    ) async {
      final controller = ScoreEditorController.forStaff(_rests());
      addTearDown(controller.dispose);
      final s = controller.session;
      s.enterInsertMode();
      s.enterNote('C');
      s.enterNote('E');
      s.exitInsertMode();
      final state = await _pump(tester, controller);
      final layout = state.layout!;
      final e = s.eventsIn(0, 0)[1];
      final box = layout.boundsOf(e.element)!;
      final system = layout.systemOf(0)!;
      // The notehead of E5 is on staff position 3; drag it to position 5 (G5).
      final from = Offset(
        layout.engine.noteXPositions[e.element as Note]! + 4,
        layout.yForStaffPosition(3, system),
      );
      expect(box.contains(from), isTrue);
      state.handlePanStart(from);
      state.handlePanUpdate(
        Offset(from.dx, layout.yForStaffPosition(5, system)),
      );
      expect(controller.drag!.pitch, const Pitch(step: 'G', octave: 5));
      expect(_pitches(s, 0), startsWith('C5 E5'));
      state.handlePanEnd();
      expect(controller.drag, isNull);
      expect(_pitches(s, 0), startsWith('C5 G5'));
      expect(s.undoLabel, 'Move G5');
    });

    testWidgets('a marquee selects the range it covers', (tester) async {
      final controller = ScoreEditorController.forStaff(_rests());
      addTearDown(controller.dispose);
      final s = controller.session;
      s.enterInsertMode();
      for (final l in ['C', 'D', 'E', 'F', 'G', 'A', 'B', 'C']) {
        s.enterNote(l);
      }
      s.exitInsertMode();
      final state = await _pump(tester, controller);
      final layout = state.layout!;
      final system = layout.systemOf(0)!;
      final extent = layout.staffExtent(system)!;
      final x0 = layout.eventsOf(0)[1].x - 3;
      final x1 = layout.eventsOf(0)[2].x + 12;
      state.handlePanStart(Offset(x0, extent.top - 40));
      state.handlePanUpdate(Offset(x1, extent.bottom + 40));
      await tester.pump();
      state.handlePanEnd();
      final range = s.selection as RangeSelection;
      expect(range.start, ScorePoint(0, 0, ScoreTime.quarter));
      expect(range.end, ScorePoint(0, 0, ScoreTime(3, 4)));
    });
  });
}
