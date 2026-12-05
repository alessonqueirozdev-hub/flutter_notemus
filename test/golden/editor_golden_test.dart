@Tags(['golden'])
library;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_test/flutter_test.dart';

import '_harness.dart';

/// C D E F | G A B C with a quarter rest in the second bar, in 4/4.
Staff _staff() {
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
      if (k == 6) {
        m.elements.add(
          Rest(duration: const MusicDuration(DurationType.quarter)),
        );
        continue;
      }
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

const _size = Size(640, 200);

Future<(Finder, EditableScoreState)> _pump(
  WidgetTester tester,
  ScoreEditorController controller,
) async {
  await tester.binding.setSurfaceSize(_size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: RepaintBoundary(
            key: kGoldenBoundaryKey,
            child: Container(
              width: _size.width,
              height: _size.height,
              color: Colors.white,
              child: EditableScore(controller: controller, staffSpace: 10),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return (
    find.byKey(kGoldenBoundaryKey),
    tester.state<EditableScoreState>(find.byType(EditableScore)),
  );
}

void main() {
  setUpAll(loadNotemusFonts);

  testWidgets(
    'golden editor_selection — a note, a chord tone list and a range',
    (tester) async {
      final controller = ScoreEditorController.forStaff(_staff());
      addTearDown(controller.dispose);
      final session = controller.session;
      final bar0 = session.eventsIn(0, 0);
      session.toggleInSelection(bar0[1]);
      session.toggleInSelection(bar0[3]);
      final (finder, _) = await _pump(tester, controller);
      await expectLater(
        finder,
        matchesGoldenFile('goldens/editor_selection.png'),
      );

      session.selectRange(
        ScorePoint(0, 1, ScoreTime.quarter),
        const ScorePoint(0, 2),
      );
      await tester.pump();
      await expectLater(finder, matchesGoldenFile('goldens/editor_range.png'));
    },
  );

  testWidgets('golden editor_caret — the insertion caret and the ghost note', (
    tester,
  ) async {
    final controller = ScoreEditorController.forStaff(_staff());
    addTearDown(controller.dispose);
    final session = controller.session;
    session.enterInsertMode(at: ScorePoint(0, 0, ScoreTime.half));
    session.durationKey(6);
    final (finder, state) = await _pump(tester, controller);
    final layout = state.layout!;
    // A ghost half note on the A above the staff (a ledger line) at beat 3
    // of the second bar.
    controller.ghost = GhostNote(
      point: ScorePoint(0, 1, ScoreTime.half),
      pitch: const Pitch(step: 'A', octave: 5),
      staffPosition: EditorLayout.staffPositionFor(
        const Pitch(step: 'A', octave: 5),
        Clef(clefType: ClefType.treble),
      ),
    );
    expect(layout.xFor(ScorePoint(0, 1, ScoreTime.half)), isNotNull);
    await tester.pump();
    await expectLater(finder, matchesGoldenFile('goldens/editor_caret.png'));
  });

  testWidgets('golden editor_colors — coloured notes and a loop band', (
    tester,
  ) async {
    final controller = ScoreEditorController.forStaff(_staff());
    addTearDown(controller.dispose);
    final session = controller.session;
    final bar0 = session.eventsIn(0, 0);
    final bar1 = session.eventsIn(0, 1);
    controller.setColor(bar0[0].element, const Color(0xFFDC2626));
    controller.setColor(bar0[2].element, const Color(0xFF16A34A));
    controller.setColor(bar1[2].element, const Color(0xFF2563EB));
    controller.setLoop(const ScorePoint(0, 1), const ScorePoint(0, 2));
    final (finder, _) = await _pump(tester, controller);
    await expectLater(finder, matchesGoldenFile('goldens/editor_colors.png'));
  });
}
