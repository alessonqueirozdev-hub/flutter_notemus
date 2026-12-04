// The geometry value types and the layout helpers that moved with them run on
// the plain Dart VM. Parity with Flutter's Offset/Rect, double for double, is
// proven on the Flutter side (test/geometry/flutter_geometry_parity_test.dart),
// where both types exist.

import 'package:notemus_core/notemus_core.dart';
import 'package:notemus_core/src/geometry/geometry.dart';
import 'package:notemus_core/src/layout/measure_validator.dart';
import 'package:notemus_core/src/layout/slur_calculator.dart';
import 'package:notemus_core/src/layout/spacing/spacing.dart';
import 'package:test/test.dart';

void main() {
  group('geometry', () {
    test('Rect2D follows Flutter semantics for empty and inverted rects', () {
      const r = Rect2D.fromLTWH(10, 10, -5, 4);
      expect(r.width, -5);
      expect(r.isEmpty, isTrue);
      expect(
        const Rect2D.fromLTWH(
          0,
          0,
          10,
          10,
        ).intersect(const Rect2D.fromLTWH(5, 5, 10, 10)),
        const Rect2D.fromLTRB(5, 5, 10, 10),
      );
      expect(
        const Rect2D.fromLTWH(
          0,
          0,
          10,
          10,
        ).overlaps(const Rect2D.fromLTWH(10, 0, 10, 10)),
        isFalse,
        reason: 'touching edges do not overlap',
      );
    });

    test('Offset2D arithmetic', () {
      const a = Offset2D(3, 4);
      expect(a.distance, 5);
      expect(a - const Offset2D(1, 1), const Offset2D(2, 3));
      expect(a * 2, const Offset2D(6, 8));
    });
  });

  group('spacing collision detector', () {
    test('finds overlapping boxes', () {
      const detector = CollisionDetector(minSafeDistance: 2.0);
      final pairs = detector.detectAllCollisions(const [
        Rect2D.fromLTWH(0, 0, 10, 10),
        Rect2D.fromLTWH(5, 0, 10, 10),
        Rect2D.fromLTWH(40, 0, 10, 10),
      ]);
      expect(pairs, hasLength(1));
      expect((pairs.single.index1, pairs.single.index2), (0, 1));
    });
  });

  group('slur calculator', () {
    test('a slur above arches above its endpoints', () {
      final curve = SlurCalculator().calculateSlur(
        startPoint: const Offset2D(100, 200),
        endPoint: const Offset2D(220, 200),
        placement: true,
        staffSpace: 12,
      );
      final top = curve.pointAt(0.5);
      expect(top.dy, lessThan(200));
      expect(top.dx, inInclusiveRange(100, 220));
    });
  });

  group('measure validator', () {
    test('the report goes to the log hook, not to stdout', () {
      final measure = Measure()
        ..add(TimeSignature(numerator: 2, denominator: 4))
        ..add(
          Note(
            pitch: const Pitch(step: 'C', octave: 4),
            duration: const Duration(DurationType.half),
          ),
        );
      final result = MeasureValidator.validate(measure);
      final lines = <String>[];
      MeasureValidator.printValidationReport([result], log: lines.add);
      expect(lines, isNotEmpty);
      expect(lines.join('\n'), contains('Total de compassos'));
    });
  });
}
