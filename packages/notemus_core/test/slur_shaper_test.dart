// Geometry of SlurShaper: the curve shape and the obstacle pass. Every test
// asserts on sampled points, not on control-point values, so it states what a
// reader sees: where the ink is and how far it stays from other ink.

import 'dart:math' as math;

import 'package:notemus_core/notemus_core.dart';
// ignore: implementation_imports
import 'package:notemus_core/src/layout/slur_calculator.dart';
// ignore: implementation_imports
import 'package:notemus_core/src/layout/slur_shaper.dart';
import 'package:test/test.dart';

const sp = 10.0;
const rules = SlurShapeRules();
const shaper = SlurShaper(
  staffSpace: sp,
  endThickness: 0.1 * sp,
  midThickness: 0.22 * sp,
);

List<Offset2D> sample(CubicBezierCurve c, [int n = 200]) => [
  for (var i = 0; i <= n; i++) c.pointAt(i / n),
];

/// Signed curvature sign changes along the curve (an S-shape has one).
int inflections(CubicBezierCurve c) {
  var changes = 0;
  double? last;
  for (var i = 1; i < 100; i++) {
    final t = i / 100;
    final d1 = c.derivativeAt(t);
    final d2 = c.derivativeAt(t + 1e-3) - c.derivativeAt(t - 1e-3);
    final cross = d1.dx * d2.dy - d1.dy * d2.dx;
    if (cross.abs() < 1e-9) continue;
    if (last != null && cross.sign != last.sign) changes++;
    last = cross;
  }
  return changes;
}

InkObstacleMap boxes(List<InkBox> list) {
  final map = InkObstacleMap();
  for (final b in list) {
    map.add(b);
  }
  return map;
}

/// A notehead-sized box centred on (x, y).
InkBox head(double x, double y) =>
    InkBox(x - 0.6 * sp, y - 0.5 * sp, x + 0.6 * sp, y + 0.5 * sp);

void main() {
  group('curve shape', () {
    test('a free slur keeps its ends and arches by the span height', () {
      const start = Offset2D(0, 100);
      const end = Offset2D(80, 100);
      final shape = shaper.shapeSlur(start: start, end: end, above: true);
      final points = sample(shape.curve);
      expect(points.first.dx, closeTo(start.dx, 1e-9));
      expect(points.first.dy, closeTo(start.dy, 1e-9));
      expect(points.last.dx, closeTo(end.dx, 1e-9));
      expect(points.last.dy, closeTo(end.dy, 1e-9));

      final apex = points.map((p) => p.dy).reduce(math.min);
      expect(start.dy - apex, closeTo(shaper.slurHeight(80), 0.05 * sp));
      // x only moves forward: no loop, no fold-back.
      for (var i = 1; i < points.length; i++) {
        expect(points[i].dx, greaterThanOrEqualTo(points[i - 1].dx - 1e-9));
      }
      expect(inflections(shape.curve), 0);
    });

    test('height grows with the span and stays within its limits', () {
      final short = shaper.slurHeight(2 * sp) / sp;
      final medium = shaper.slurHeight(10 * sp) / sp;
      final long = shaper.slurHeight(60 * sp) / sp;
      expect(short, lessThan(medium));
      expect(medium, lessThan(long));
      expect(short, lessThanOrEqualTo(rules.maxHeightRatio * 2 + 1e-9));
      expect(long, lessThanOrEqualTo(rules.maxHeight + 1e-9));
    });

    test('a slur below mirrors a slur above', () {
      const start = Offset2D(0, 100);
      const end = Offset2D(60, 104);
      final up = shaper.shapeSlur(start: start, end: end, above: true).curve;
      final down = shaper
          .shapeSlur(
            start: const Offset2D(0, -100),
            end: const Offset2D(60, -104),
            above: false,
          )
          .curve;
      for (var i = 0; i <= 20; i++) {
        final a = up.pointAt(i / 20);
        final b = down.pointAt(i / 20);
        expect(a.dx, closeTo(b.dx, 1e-9));
        expect(a.dy, closeTo(-b.dy, 1e-9));
      }
    });

    test('a steep chord is flattened by moving its inner end outward', () {
      // Above: the start is 6 spaces lower than the end over 5 spaces.
      const start = Offset2D(0, 160);
      const end = Offset2D(50, 100);
      final curve = shaper.shapeSlur(start: start, end: end, above: true).curve;
      expect(curve.p0.dy, lessThan(start.dy)); // moved up (outward)
      expect(
        start.dy - curve.p0.dy,
        lessThanOrEqualTo(rules.maxSlopeShift * sp + 1e-6),
      );
      expect(curve.p3.dy, closeTo(end.dy, 1e-9));
    });
  });

  group('obstacle pass', () {
    test('clears a high note in the middle by the minimum clearance', () {
      // Two notes on the bottom line, a high note between them.
      const start = Offset2D(0, 95);
      const end = Offset2D(80, 95);
      final ink = boxes([head(0, 100), head(40, 70), head(80, 100)]);
      final shape = shaper.shapeSlur(
        start: start,
        end: end,
        above: true,
        obstacles: ink,
      );
      final clearance = shaper.clearanceOf(shape.curve, [
        head(40, 70),
      ], above: true);
      expect(clearance, greaterThanOrEqualTo(rules.clearance * sp - 0.05 * sp));
      expect(shape.clearance, greaterThanOrEqualTo(0));
      expect(inflections(shape.curve), 0);
    });

    test('clears a beam and stems below a slur', () {
      // Stems up to y = 60 and a beam across them; the slur sits below the
      // heads, so the beam above does not matter... unless the slur is above.
      final ink = boxes([
        head(0, 100),
        head(20, 95),
        head(40, 90),
        const InkBox(5, 55, 6.3, 100), // stem
        const InkBox(25, 52, 26.3, 95),
        const InkBox(45, 49, 46.3, 90),
        const InkBox(5, 49, 46.3, 55), // beam
      ]);
      final shape = shaper.shapeSlur(
        start: const Offset2D(5.6, 95),
        end: const Offset2D(45.6, 85),
        above: true,
        obstacles: ink,
      );
      final clearance = shaper.clearanceOf(
        shape.curve,
        ink.boxes,
        above: true,
        skipEnds: false,
      );
      expect(
        clearance,
        greaterThanOrEqualTo(rules.endpointClearance * sp - 0.05 * sp),
      );
      // The ends attach beyond the stem tips, not inside the beam.
      expect(shape.curve.p0.dy, lessThan(49));
      expect(shape.curve.p3.dy, lessThan(49));
    });

    test('passes under a mark wholly beyond the curve', () {
      // A fermata far above the arch: the slur stays under it.
      final ink = boxes([
        head(0, 100),
        head(60, 100),
        const InkBox(25, 40, 35, 46),
      ]);
      final shape = shaper.shapeSlur(
        start: const Offset2D(0, 92),
        end: const Offset2D(60, 92),
        above: true,
        obstacles: ink,
      );
      final apex = sample(shape.curve).map((p) => p.dy).reduce(math.min);
      expect(apex, greaterThan(46));
    });

    test('moves an end outward past a staccato dot on its side', () {
      final ink = boxes([
        head(0, 100),
        const InkBox(-1.5, 86, 1.5, 89), // staccato above the head
        head(50, 100),
      ]);
      final shape = shaper.shapeSlur(
        start: const Offset2D(0, 92.3),
        end: const Offset2D(50, 92.3),
        above: true,
        obstacles: ink,
      );
      expect(
        shape.curve.p0.dy,
        lessThanOrEqualTo(86 - rules.endpointClearance * sp - 0.5 + 1e-6),
      );
    });

    test('an inner slur is cleared by the slur that encloses it', () {
      final ink = boxes([head(0, 100), head(30, 100), head(60, 100)]);
      final inner = shaper.shapeSlur(
        start: const Offset2D(30, 92),
        end: const Offset2D(60, 92),
        above: true,
        obstacles: ink,
      );
      ink.addCurve(inner.curve, thickness: shaper.midThickness);
      final outer = shaper.shapeSlur(
        start: const Offset2D(0, 92),
        end: const Offset2D(60, 87),
        above: true,
        obstacles: ink,
      );
      // Away from the shared end, the outer curve stays clear of the inner.
      for (var i = 1; i < 40; i++) {
        final t = i / 40;
        final p = inner.curve.pointAt(t);
        if (p.dx > 50) continue;
        final q = _yAt(outer.curve, p.dx);
        expect(p.dy - q, greaterThan(shaper.midThickness));
      }
    });

    test('random ink below reachable heights is always cleared', () {
      final random = math.Random(7);
      for (var trial = 0; trial < 300; trial++) {
        final above = random.nextBool();
        final span = (2 + random.nextDouble() * 30) * sp;
        final y0 = 100 + (random.nextDouble() - 0.5) * 2 * sp;
        final y3 = 100 + (random.nextDouble() - 0.5) * 2 * sp;
        final dir = above ? -1.0 : 1.0;
        final ink = <InkBox>[];
        final count = random.nextInt(8);
        for (var k = 0; k < count; k++) {
          final x = sp + random.nextDouble() * (span - 2 * sp);
          // Up to 3 spaces beyond the chord: within the lift limits.
          final reach = random.nextDouble() * 3 * sp;
          final base = y0 + (y3 - y0) * (x / span);
          final far = base + dir * reach;
          ink.add(
            InkBox(
              x - 0.6 * sp,
              math.min(far, base - dir * sp),
              x + 0.6 * sp,
              math.max(far, base - dir * sp),
            ),
          );
        }
        final shape = shaper.shapeSlur(
          start: Offset2D(0, y0),
          end: Offset2D(span, y3),
          above: above,
          obstacles: boxes(ink),
        );
        final clearance = shaper.clearanceOf(shape.curve, ink, above: above);
        expect(
          clearance,
          greaterThanOrEqualTo(rules.endpointClearance * sp - 0.05 * sp),
          reason: 'trial $trial',
        );
        expect(inflections(shape.curve), 0, reason: 'trial $trial');
      }
    });
  });

  group('ties', () {
    test('a tie starts after a dot in its path', () {
      // A dot just right of the first head, at the tie's height.
      final ink = boxes([const InkBox(8, 91, 11, 94)]);
      final shape = shaper.shapeTie(
        start: const Offset2D(4, 93),
        end: const Offset2D(40, 93),
        above: true,
        obstacles: ink,
      );
      expect(shape.curve.p0.dx, greaterThanOrEqualTo(11));
      expect(shape.curve.p3.dx, closeTo(40, 1e-9));
    });

    test('a tie on the stem side starts after the stem', () {
      // An up-stem 0.12 spaces wide at the right of the first head, through
      // the tie's height; columns that thin must not fall between samples.
      final ink = boxes([const InkBox(10.6, 60, 11.8, 100)]);
      final shape = shaper.shapeTie(
        start: const Offset2D(9, 94),
        end: const Offset2D(40, 94),
        above: true,
        obstacles: ink,
      );
      expect(shape.curve.p0.dx, greaterThan(11.8));
    });

    test('a tie stops before an accidental of the second note', () {
      final ink = boxes([const InkBox(30, 80, 36, 110)]);
      final shape = shaper.shapeTie(
        start: const Offset2D(4, 107),
        end: const Offset2D(41, 107),
        above: false,
        obstacles: ink,
      );
      expect(shape.curve.p3.dx, lessThanOrEqualTo(30));
      expect(shape.curve.p0.dx, closeTo(4, 1e-9));
    });

    test('the middle of a tie lies in a space, not on a staff line', () {
      final lines = [for (var k = -2; k <= 2; k++) 100.0 + k * sp];
      for (var y = 70.0; y <= 130; y += 1) {
        for (final above in [true, false]) {
          final shape = shaper.shapeTie(
            start: Offset2D(0, y),
            end: Offset2D(30, y),
            above: above,
            staffLineYs: lines,
          );
          final apex = shape.curve.pointAt(0.5).dy;
          if (apex < 80 - sp || apex > 120 + sp) continue;
          for (final line in lines) {
            expect(
              (apex - line).abs(),
              greaterThanOrEqualTo(shaper.midThickness / 2),
              reason: 'y $y above $above apex $apex line $line',
            );
          }
        }
      }
    });

    test('a tie arches gently and stays on its side', () {
      final shape = shaper.shapeTie(
        start: const Offset2D(0, 100),
        end: const Offset2D(30, 100),
        above: false,
      );
      final low = sample(shape.curve).map((p) => p.dy).reduce(math.max);
      expect(low - 100, closeTo(shaper.tieHeight(30), 0.02 * sp));
      expect(low - 100, lessThanOrEqualTo(rules.tieMaxHeight * sp + 1e-9));
      expect(inflections(shape.curve), 0);
    });
  });
}

/// Y of [curve] at x (the curve is monotonic in x).
double _yAt(CubicBezierCurve curve, double x) {
  var lo = 0.0, hi = 1.0;
  for (var i = 0; i < 50; i++) {
    final mid = (lo + hi) / 2;
    if (curve.pointAt(mid).dx < x) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return curve.pointAt((lo + hi) / 2).dy;
}
