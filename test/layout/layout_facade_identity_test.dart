// LayoutEngine now runs in notemus_core on Offset2D; flutter_notemus keeps a
// facade with the Offset-typed PositionedElement it has always exported. The
// facade must not hand different consumers different copies of the same laid
// out element: MusicScore passes one layout's elements to the painter (and
// through it to StaffRenderer) and to the ScoreHitTester, and the engine's own
// measurement methods take them back.
//
// 1. Unit: every facade element of a layout is linked to exactly one core
//    element and back, and converting again returns the same instances.
// 2. End to end: in a real MusicScore, the elements the painter received are
//    those facade twins, and tapping where the painter drew a note reports
//    that very note object.

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_notemus/src/layout/positioned_element_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

Note _q(String step, int octave) => Note(
  pitch: Pitch(step: step, octave: octave),
  duration: const MusicDuration(DurationType.quarter),
);

Staff _staff(List<Note> notes) => Staff(
  measures: [
    Measure()
      ..add(Clef(clefType: ClefType.treble))
      ..add(TimeSignature(numerator: 4, denominator: 4))
      ..elements.addAll(notes),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a layout\'s facade elements and core elements are one-to-one',
    () async {
      final metadata = SmuflMetadata();
      await metadata.load();
      final engine = LayoutEngine(
        _staff([_q('C', 5), _q('E', 5), _q('G', 5), _q('B', 4)]),
        availableWidth: 800,
        metadata: metadata,
      );
      final result = engine.layoutWithSignature();
      final elements = result.elements;
      expect(elements, isNotEmpty);

      final twins = twinsOf(engine);
      final cores = twins.allToCore(elements);
      for (var i = 0; i < elements.length; i++) {
        // Back to the very same facade instance...
        expect(identical(twins.fromCore(cores[i]), elements[i]), isTrue);
        // ...and to the very same core instance, however often it is asked.
        expect(identical(twins.toCore(elements[i]), cores[i]), isTrue);
        expect(cores[i].position.dx, elements[i].position.dx);
        expect(cores[i].position.dy, elements[i].position.dy);
      }
      // The measurement methods convert through the same link: no new twins.
      engine.contentTopOverflow(elements);
      engine.contentWidth(elements);
      for (var i = 0; i < elements.length; i++) {
        expect(identical(twins.toCore(elements[i]), cores[i]), isTrue);
      }
      // The facade's signature function agrees with the core's.
      expect(PositionedElement.computeSignature(elements), result.signature);
    },
  );

  testWidgets('MusicScore: the painter\'s elements are the facade twins, and a '
      'tap where one was drawn reports that element', (tester) async {
    final notes = [_q('C', 5), _q('E', 5), _q('G', 5), _q('B', 4)];
    final taps = <ScoreNoteTap>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 800,
              height: 400,
              child: MusicScore(
                staff: _staff(notes),
                enableResponsiveLayout: false,
                preventVerticalOverflow: false,
                onNoteTap: taps.add,
              ),
            ),
          ),
        ),
      ),
    );
    final canvas = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is MusicScorePainter,
    );
    for (var i = 0; i < 100 && canvas.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    final painter =
        tester.widget<CustomPaint>(canvas).painter! as MusicScorePainter;
    final drawn = painter.positionedElements;
    final twins = twinsOf(painter.layoutEngine!);
    final drawnNotes = drawn.where((e) => e.element is Note).toList();
    expect(drawnNotes, hasLength(notes.length));

    for (final positioned in drawnNotes) {
      // What the painter received is the facade twin of an element of the
      // core layout run by the very engine the painter (and the hit-tester)
      // was given.
      expect(
        identical(twins.fromCore(twins.toCore(positioned)), positioned),
        isTrue,
      );

      await tester.tapAt(
        tester.getTopLeft(canvas) +
            Offset(
              positioned.position.dx + 3,
              positioned.position.dy + painter.topInset,
            ),
      );
      // The hit-tester, built from the same layout, resolves the tap to the
      // very element object the painter drew at that point.
      expect(identical(taps.last.note, positioned.element), isTrue);
    }
    expect(taps, hasLength(notes.length));
  });
}
