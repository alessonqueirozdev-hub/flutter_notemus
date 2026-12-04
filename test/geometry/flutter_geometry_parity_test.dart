// The core's Offset2D / Rect2D / Size2D stand in for dart:ui's Offset / Rect /
// Size inside package:notemus_core. The pixel goldens stay byte-identical
// across that substitution only if every operation returns the SAME double
// Flutter would have returned. This compares them operation by operation on
// values drawn from a fixed seed, including negative, zero-width and
// inverted rectangles, with `==` on doubles (no tolerance).

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_notemus/src/geometry/flutter_geometry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final random = math.Random(20261204);
  double value() => switch (random.nextInt(6)) {
    0 => 0.0,
    1 => -random.nextDouble() * 500,
    2 => random.nextDouble() * 1e-3,
    _ => random.nextDouble() * 1000 - 200,
  };

  Rect rect() => Rect.fromLTWH(value(), value(), value(), value());
  Offset offset() => Offset(value(), value());

  test('Offset2D matches Offset', () {
    for (var i = 0; i < 2000; i++) {
      final a = offset(), b = offset();
      final a2 = a.toOffset2D(), b2 = b.toOffset2D();
      final k = value();
      expect(a2.distance, a.distance);
      expect(a2.distanceSquared, a.distanceSquared);
      expect(a2.direction, a.direction);
      expect((a2 + b2).toOffset(), a + b);
      expect((a2 - b2).toOffset(), a - b);
      expect((-a2).toOffset(), -a);
      expect((a2 * k).toOffset(), a * k);
      if (k != 0) expect((a2 / k).toOffset(), a / k);
      expect(a2.translate(k, -k).toOffset(), a.translate(k, -k));
      expect(a2.scale(k, 2).toOffset(), a.scale(k, 2));
      expect(a2.toOffset(), a);
    }
  });

  test('Rect2D matches Rect', () {
    for (var i = 0; i < 2000; i++) {
      final r = rect(), s = rect();
      final r2 = r.toRect2D(), s2 = s.toRect2D();
      final o = offset();
      final k = value();
      expect(r2.width, r.width);
      expect(r2.height, r.height);
      expect(r2.isEmpty, r.isEmpty);
      expect(r2.center.toOffset(), r.center);
      expect(r2.topLeft.toOffset(), r.topLeft);
      expect(r2.bottomRight.toOffset(), r.bottomRight);
      expect(r2.size.toSize(), r.size);
      expect(r2.overlaps(s2), r.overlaps(s));
      expect(r2.intersect(s2).toRect(), r.intersect(s));
      expect(r2.expandToInclude(s2).toRect(), r.expandToInclude(s));
      expect(r2.inflate(k).toRect(), r.inflate(k));
      expect(r2.deflate(k).toRect(), r.deflate(k));
      expect(r2.shift(o.toOffset2D()).toRect(), r.shift(o));
      expect(r2.translate(k, -k).toRect(), r.translate(k, -k));
      expect(r2.contains(o.toOffset2D()), r.contains(o));
      expect(
        Rect2D.fromPoints(o.toOffset2D(), r2.center).toRect(),
        Rect.fromPoints(o, r.center),
      );
      expect(
        Rect2D.fromLTWH(r.left, r.top, k, -k).toRect(),
        Rect.fromLTWH(r.left, r.top, k, -k),
      );
    }
  });

  test('Size2D matches Size', () {
    for (var i = 0; i < 500; i++) {
      final size = Size(value(), value());
      expect(size.toSize2D().isEmpty, size.isEmpty);
      expect(size.toSize2D().toSize(), size);
    }
  });
}
