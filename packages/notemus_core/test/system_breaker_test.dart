import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

void main() {
  List<MeasureSpan> uniform(
    int count, {
    double fixed = 5,
    double elastic = 15,
  }) => List.generate(
    count,
    (_) => MeasureSpan(fixed: fixed, elastic: elastic, systemStart: 4),
  );

  void expectPartition(List<SystemLine> lines, int count) {
    expect(lines.first.start, 0);
    expect(lines.last.end, count - 1);
    for (var i = 1; i < lines.length; i++) {
      expect(lines[i].start, lines[i - 1].end + 1);
    }
  }

  group('SystemBreaker.breakSystems', () {
    test('every measure lands in one system, in order', () {
      final spans = uniform(37);
      final lines = SystemBreaker.breakSystems(spans, 100);
      expectPartition(lines, 37);
    });

    test('no system needs a scale below the minimum', () {
      final spans = [
        for (var i = 0; i < 60; i++)
          MeasureSpan(
            fixed: 4 + (i % 5),
            elastic: 10 + (i * 7) % 23,
            systemStart: 5,
          ),
      ];
      const options = SystemBreakerOptions();
      final lines = SystemBreaker.breakSystems(spans, 120, options: options);
      expectPartition(lines, 60);
      for (final line in lines) {
        final scale = SystemBreaker.scaleFor(spans, line.start, line.end, 120);
        expect(scale, greaterThanOrEqualTo(options.minimumScale));
        expect(line.overfull, isFalse);
      }
    });

    test('non-last systems are justified to the width', () {
      final spans = uniform(20);
      final lines = SystemBreaker.breakSystems(spans, 100);
      for (final line in lines.take(lines.length - 1)) {
        var width = line.start > 0 ? spans[line.start].systemStart : 0.0;
        for (var i = line.start; i <= line.end; i++) {
          width += spans[i].widthAt(line.scale);
        }
        expect(width, closeTo(100, 1e-6));
      }
    });

    test('the last system keeps natural spacing when it fits', () {
      final spans = uniform(5);
      final lines = SystemBreaker.breakSystems(spans, 1000);
      expect(lines, hasLength(1));
      expect(lines.single.scale, 1.0);
    });

    test('balances systems instead of filling the first ones', () {
      // Five measures of 30 at natural spacing on a 100-wide line: greedy at
      // natural spacing gives 3 + 2 (one full system, one at 60 %); the
      // optimal breaker squeezes the remainder evenly or balances them.
      final spans = List.generate(
        5,
        (_) => const MeasureSpan(fixed: 10, elastic: 20),
      );
      final lines = SystemBreaker.breakSystems(spans, 100);
      expectPartition(lines, 5);
      expect(lines.length, lessThanOrEqualTo(2));
    });

    test('squeezes to save a system when that is cheap', () {
      // Eleven measures at 10 wide on a 100-wide line: natural spacing needs
      // two systems, a 10 % squeeze fits all eleven on one.
      final spans = List.generate(
        11,
        (_) => const MeasureSpan(fixed: 2, elastic: 8),
      );
      final lines = SystemBreaker.breakSystems(spans, 100);
      expect(lines, hasLength(1));
      expect(lines.single.scale, lessThan(1.0));
    });

    test('honours forced breaks', () {
      final spans = [
        for (var i = 0; i < 12; i++)
          MeasureSpan(fixed: 2, elastic: 6, breakBefore: i == 4 || i == 9),
      ];
      final lines = SystemBreaker.breakSystems(spans, 1000);
      expect([for (final l in lines) l.start], [0, 4, 9]);
    });

    test('a measure wider than the line gets a system of its own', () {
      final spans = [
        const MeasureSpan(fixed: 10, elastic: 10),
        const MeasureSpan(fixed: 150, elastic: 50),
        const MeasureSpan(fixed: 10, elastic: 10),
      ];
      final lines = SystemBreaker.breakSystems(spans, 100);
      expectPartition(lines, 3);
      final wide = lines.firstWhere((l) => l.start <= 1 && l.end >= 1);
      expect(wide.length, 1);
      expect(wide.overfull, isTrue);
    });

    test('falls back to greedy past the limit, with the same guarantees', () {
      final spans = uniform(500);
      const options = SystemBreakerOptions(optimalLimit: 100);
      final lines = SystemBreaker.breakSystems(spans, 100, options: options);
      expectPartition(lines, 500);
      for (final line in lines) {
        expect(line.scale, greaterThanOrEqualTo(options.minimumScale));
      }
    });

    test('MeasureSpan.measured recovers fixed and elastic parts', () {
      final span = MeasureSpan.measured(
        natural: 30,
        compressed: 20,
        compressedScale: 0.5,
      );
      expect(span.elastic, closeTo(20, 1e-9));
      expect(span.fixed, closeTo(10, 1e-9));
      expect(span.widthAt(0.75), closeTo(25, 1e-9));
    });

    test('is fast on long scores', () {
      final spans = uniform(5000);
      final watch = Stopwatch()..start();
      final lines = SystemBreaker.breakSystems(spans, 100);
      expect(watch.elapsedMilliseconds, lessThan(2000));
      expectPartition(lines, 5000);
    });
  });
}
