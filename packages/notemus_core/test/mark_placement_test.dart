import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

// Staff of 10 px spaces: top line at y = 0, bottom line at y = 40.
const _metrics = MarkPlacementMetrics(
  staffTop: 0,
  staffBottom: 40,
  dynamicPadding: 6,
  textPadding: 5,
  lyricPadding: 5,
  horizontalPadding: 2,
  alignmentGap: 40,
);

FloatingMark _mark(
  MarkKind kind,
  MarkSide side,
  double left,
  double top,
  double right,
  double bottom,
) => FloatingMark(
  kind: kind,
  side: side,
  box: Rect2D.fromLTRB(left, top, right, bottom),
);

void main() {
  group('InkProfile', () {
    test('reports the extreme ink of the columns it is asked about', () {
      final p = InkProfile(resolution: 2.5)
        ..addLTRB(10, 30, 20, 70)
        ..addLTRB(40, -20, 45, 50);
      expect(p.bottomIn(0, 25), 70);
      expect(p.bottomIn(30, 60), 50);
      expect(p.topIn(0, 100), -20);
      expect(p.bottomIn(100, 200), double.negativeInfinity);
      expect(p.topIn(100, 200), double.infinity);
    });

    test('ignores non-finite and inverted boxes', () {
      final p = InkProfile(resolution: 2.5)
        ..addLTRB(0, double.nan, 10, 20)
        ..addLTRB(10, 30, 5, 40);
      expect(p.isEmpty, isTrue);
    });
  });

  group('MarkPlacer', () {
    test('a mark with nothing in the way keeps its nominal place', () {
      final p = _mark(MarkKind.dynamic, MarkSide.below, 0, 55, 10, 65);
      MarkPlacer(_metrics).place([p], InkProfile(resolution: 2.5));
      expect(p.dy, 0);
    });

    test('a dynamic clears the lowest ink above it, with padding', () {
      // A notehead on a ledger line far below the staff.
      final profile = InkProfile(resolution: 2.5)..addLTRB(0, 60, 12, 66);
      final p = _mark(MarkKind.dynamic, MarkSide.below, 0, 55, 10, 65);
      MarkPlacer(_metrics).place([p], profile);
      expect(p.placed.top, closeTo(66 + 6, 1e-9));
    });

    test('neighbouring dynamics share one line', () {
      final profile = InkProfile(resolution: 2.5)..addLTRB(0, 60, 12, 66);
      final low = _mark(MarkKind.dynamic, MarkSide.below, 0, 55, 10, 65);
      final next = _mark(MarkKind.hairpin, MarkSide.below, 15, 57, 60, 63);
      final far = _mark(MarkKind.dynamic, MarkSide.below, 300, 55, 310, 65);
      MarkPlacer(_metrics).place([low, next, far], profile);
      expect(next.dy, low.dy);
      expect(far.dy, 0, reason: 'a dynamic far away keeps its own line');
    });

    test('text above stacks outward and never overlaps', () {
      final profile = InkProfile(resolution: 2.5);
      final expression = _mark(MarkKind.text, MarkSide.above, 0, -25, 50, -12);
      final tempo = _mark(MarkKind.tempo, MarkSide.above, 10, -27, 80, -13);
      final rehearsal = _mark(
        MarkKind.rehearsal,
        MarkSide.above,
        0,
        -40,
        15,
        -25,
      );
      MarkPlacer(_metrics).place([rehearsal, tempo, expression], profile);
      expect(expression.dy, 0, reason: 'expression text is nearest the staff');
      expect(tempo.placed.bottom, lessThanOrEqualTo(expression.placed.top));
      expect(rehearsal.placed.bottom, lessThanOrEqualTo(tempo.placed.top));
    });

    test('lyrics form one line below the dynamics', () {
      final profile = InkProfile(resolution: 2.5)..addLTRB(100, 40, 110, 80);
      final dyn = _mark(MarkKind.dynamic, MarkSide.below, 0, 55, 10, 65);
      final a = _mark(MarkKind.lyric, MarkSide.below, 0, 60, 20, 70);
      final b = _mark(MarkKind.lyric, MarkSide.below, 100, 60, 120, 70);
      MarkPlacer(_metrics).place([a, b, dyn], profile);
      expect(a.dy, b.dy, reason: 'one line across the system');
      expect(a.placed.top, greaterThanOrEqualTo(dyn.placed.bottom));
      expect(b.placed.top, greaterThanOrEqualTo(80));
    });

    test('lyrics can go directly under the staff, dynamics below them', () {
      const metrics = MarkPlacementMetrics(
        staffTop: 0,
        staffBottom: 40,
        dynamicPadding: 6,
        textPadding: 5,
        lyricPadding: 5,
        horizontalPadding: 2,
        alignmentGap: 40,
        lyricsBelowDynamics: false,
      );
      final dyn = _mark(MarkKind.dynamic, MarkSide.below, 0, 55, 10, 65);
      final a = _mark(MarkKind.lyric, MarkSide.below, 0, 50, 20, 60);
      MarkPlacer(metrics).place([a, dyn], InkProfile(resolution: 2.5));
      expect(a.dy, 0);
      expect(dyn.placed.top, greaterThanOrEqualTo(a.placed.bottom));
    });

    test('the final pass separates two marks of one aligned run', () {
      final a = _mark(MarkKind.dynamic, MarkSide.below, 0, 55, 10, 65);
      final b = _mark(MarkKind.dynamic, MarkSide.below, 5, 55, 15, 65);
      MarkPlacer(_metrics).place([a, b], InkProfile(resolution: 2.5));
      final pa = a.placed, pb = b.placed;
      final overlap =
          pa.left < pb.right &&
          pb.left < pa.right &&
          pa.top < pb.bottom &&
          pb.top < pa.bottom;
      expect(overlap, isFalse);
    });

    test('a mark between two staves keeps clear of the staff below', () {
      // This staff's lowest ink reaches y = 60; the staff below (110 px
      // lower) has a high note whose top is at y = -25 in its coordinates,
      // i.e. y = 85 here. A 10 px dynamic fits between 66 and 79.
      final own = InkProfile(resolution: 2.5)..addLTRB(0, 50, 12, 60);
      final next = InkProfile(resolution: 2.5)..addLTRB(0, -25, 12, 30);
      final p = _mark(MarkKind.dynamic, MarkSide.below, 0, 55, 10, 65);
      MarkPlacer(_metrics).place([p], own, below: next, belowOffset: 110);
      expect(p.placed.top, greaterThanOrEqualTo(60 + 6 - 1e-9));
      expect(p.placed.bottom, lessThanOrEqualTo(85 - 6 + 1e-9));
    });

    test('with no clear room, a mark overlaps as little ink as it can', () {
      // One low note under the start of the mark (2.5 px wide), a whole
      // row of high notes on the staff below: grazing the one note costs
      // less than sitting on the row.
      final own = InkProfile(resolution: 2.5)..addLTRB(0, 50, 2.5, 80);
      final next = InkProfile(resolution: 2.5)..addLTRB(0, -25, 12, 30);
      final p = _mark(MarkKind.dynamic, MarkSide.below, 0, 55, 10, 65);
      MarkPlacer(_metrics).place([p], own, below: next, belowOffset: 110);
      expect(p.placed.bottom, lessThanOrEqualTo(85 - 6 + 1e-9));
    });

    test('a run that cannot share a line without hitting the next staff '
        'is placed mark by mark', () {
      final own = InkProfile(resolution: 2.5)..addLTRB(0, 50, 12, 70);
      final next = InkProfile(resolution: 2.5)..addLTRB(20, -25, 60, 30);
      final a = _mark(MarkKind.dynamic, MarkSide.below, 0, 55, 10, 65);
      final b = _mark(MarkKind.hairpin, MarkSide.below, 15, 57, 60, 63);
      MarkPlacer(_metrics).place([a, b], own, below: next, belowOffset: 110);
      expect(a.placed.top, greaterThanOrEqualTo(76 - 1e-9));
      expect(b.dy, lessThan(a.dy));
    });

    test('with no room outside, a mark may sit in the hole between the '
        'staff and a slur hanging under it', () {
      // A slur 5 px thick at y = 70..75 under the staff (bottom line 40);
      // the staff below starts 50 px lower, its notes reach up to y = 80
      // here. The hole 40..70 holds a 10 px dynamic, the gap below does not.
      final own = InkProfile(resolution: 2.5)..addLTRB(0, 70, 12, 75);
      final next = InkProfile(resolution: 2.5)..addLTRB(0, -30, 12, 30);
      final p = _mark(MarkKind.dynamic, MarkSide.below, 0, 55, 10, 65);
      MarkPlacer(_metrics).place([p], own, below: next, belowOffset: 110);
      expect(p.placed.top, greaterThanOrEqualTo(40));
      expect(p.placed.bottom, lessThanOrEqualTo(70));
    });
  });
}
