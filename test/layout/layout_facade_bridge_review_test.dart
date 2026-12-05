// Review findings on the facade bridge (#77, Codex P2), each pinned by a test
// that failed before the fix.
//
// 1. A caller may change the list `layout()` returned before handing it back
//    to a measurement method. The bridge used to answer such a list with the
//    core list recorded for it, which still held the removed elements.
// 3. A LayoutCursor kept a link for every element it ever appended, with
//    nothing to read them back: a cursor reused for a long time grew without
//    bound.

import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_notemus/src/layout/positioned_element_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

Note _q(String step, int octave) => Note(
  pitch: Pitch(step: step, octave: octave),
  duration: const MusicDuration(DurationType.quarter),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SmuflMetadata metadata;
  setUpAll(() async {
    metadata = SmuflMetadata();
    await metadata.load();
  });

  LayoutEngine engine() => LayoutEngine(
    Staff(
      measures: [
        Measure()
          ..add(Clef(clefType: ClefType.treble))
          ..add(TimeSignature(numerator: 4, denominator: 4))
          ..elements.addAll([_q('C', 5), _q('E', 5), _q('G', 5), _q('B', 4)]),
        Measure()..elements.addAll([_q('D', 5), _q('F', 5)]),
      ],
    ),
    availableWidth: 800,
    metadata: metadata,
  );

  test('finding 1: a list changed after layout() is measured as it is now', () {
    final e = engine();
    final elements = e.layout();
    // What the methods answer for the CURRENT contents, through a list the
    // bridge has never seen (so no shortcut can apply).
    double expectWidth(List<PositionedElement> l) => e.contentWidth(List.of(l));
    double expectHeight(List<PositionedElement> l) =>
        e.calculateTotalHeight(List.of(l));

    // Drop the rightmost element: the content gets narrower.
    final rightmost = elements.reduce(
      (a, b) => a.position.dx >= b.position.dx ? a : b,
    );
    elements.remove(rightmost);
    expect(e.contentWidth(elements), expectWidth(elements));
    expect(e.calculateTotalHeight(elements), expectHeight(elements));

    // Replace an element in place: same length, different contents.
    elements[0] = elements[0].movedTo(const Offset(500, 300));
    expect(e.contentWidth(elements), expectWidth(elements));
    expect(e.calculateTotalHeight(elements), expectHeight(elements));

    // And the per-element links still pair each element with its own twin.
    final twins = twinsOf(e);
    for (final positioned in elements) {
      final c = twins.toCore(positioned);
      expect(c.position.dx, positioned.position.dx);
      expect(c.position.dy, positioned.position.dy);
      expect(identical(c.element, positioned.element), isTrue);
    }
  });

  test('finding 1: the unchanged list still takes the shortcut', () {
    final e = engine();
    final elements = e.layout();
    final twins = twinsOf(e);
    expect(
      identical(twins.allToCore(elements), twins.allToCore(elements)),
      isTrue,
    );
  });

  test('finding 3: a reused LayoutCursor keeps no links', () {
    final cursor = LayoutCursor(
      staffSpace: 12,
      availableWidth: 100000,
      systemMargin: 2.5,
    );
    final elements = <PositionedElement>[];
    for (var i = 0; i < 1000; i++) {
      cursor.addElement(_q('C', 5), elements);
      cursor.advance(10);
    }
    expect(elements, hasLength(1000));
    expect(elements.last.position.dx, greaterThan(elements.first.position.dx));
    // Nothing is recorded per element: a cursor has no links to keep.
    expect(() => twinsOf(cursor), throwsArgumentError);
  });
}
