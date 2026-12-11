// lib/src/layout/system_breaker.dart
//
// Breaks a run of measures into systems (lines of music). The algorithm is an
// optimal-fit breaker in the style of Knuth and Plass's paragraph breaker: it
// minimises the total "badness" of stretching or squeezing every system to the
// line width, rather than filling each system greedily and leaving whatever is
// left to the next one. A greedy breaker is kept as a cheap fallback for very
// long scores.
//
// The breaker knows nothing about notes. Each measure is described by how wide
// it is at a given spacing scale (see [MeasureSpan]); the caller measures those
// widths with the same layout that later draws the systems, so what the breaker
// plans is what gets drawn.

import 'dart:math' as math;

/// How wide one measure is, as a function of the spacing scale.
///
/// The width of the measure at spacing scale `s` is modelled as
/// `fixed + elastic * s`: [fixed] is everything that does not follow the
/// rhythm (glyph advances, the minimum air around barlines, clef and key
/// changes) and [elastic] is the duration-dependent space at natural spacing
/// (`s == 1`). Build one from two measured widths with [MeasureSpan.measured].
class MeasureSpan {
  /// A measure that is [fixed] + [elastic] × scale wide.
  ///
  /// [systemStart] is the extra width the measure takes when it OPENS a
  /// system: the clef and key signature restated at the start of every system,
  /// minus the space after the barline it no longer follows. [systemEnd] is
  /// the extra width (usually negative) when it CLOSES a system: the space
  /// that would follow its barline belongs to the next measure. [breakBefore]
  /// forces a system break in front of the measure (an explicit
  /// `<print new-system>` or MEI `<sb>`).
  const MeasureSpan({
    required this.fixed,
    required this.elastic,
    this.systemStart = 0.0,
    this.systemEnd = 0.0,
    this.breakBefore = false,
    this.shortest = 0.0,
    this.reference = 0.0,
  });

  /// Derives the model from the measure's width at two spacing scales:
  /// [natural] at scale 1 and [compressed] at [compressedScale] (< 1).
  ///
  /// When the two widths are equal (nothing in the measure follows the
  /// scale) the measure is all [fixed].
  factory MeasureSpan.measured({
    required double natural,
    required double compressed,
    required double compressedScale,
    double systemStart = 0.0,
    double systemEnd = 0.0,
    bool breakBefore = false,
    double shortest = 0.0,
    double reference = 0.0,
  }) {
    assert(compressedScale < 1.0, 'compressedScale must be below 1');
    final elastic = math.max(
      0.0,
      (natural - compressed) / (1 - compressedScale),
    );
    return MeasureSpan(
      fixed: natural - elastic,
      elastic: elastic,
      systemStart: systemStart,
      systemEnd: systemEnd,
      breakBefore: breakBefore,
      shortest: shortest,
      reference: reference,
    );
  }

  /// Shortest value in the measure, in whole notes (0 when unknown). With a
  /// spacing law relative to the shortest value of the SYSTEM, the system a
  /// measure lands in decides its width: see
  /// [SystemBreakerOptions.referenceExponent].
  final double shortest;

  /// Shortest value, in whole notes, [elastic] was measured against (0 when
  /// the width does not depend on it).
  final double reference;

  /// Width that does not change with the spacing scale.
  final double fixed;

  /// Width that scales with the spacing, at natural spacing.
  final double elastic;

  /// Extra width when the measure is the first of a system.
  final double systemStart;

  /// Extra width when the measure is the last of a system.
  final double systemEnd;

  /// Whether a system break is forced in front of this measure.
  final bool breakBefore;

  /// The modelled width at spacing scale [scale].
  double widthAt(double scale) => fixed + elastic * scale;

  @override
  String toString() =>
      'MeasureSpan(fixed: ${fixed.toStringAsFixed(2)}, '
      'elastic: ${elastic.toStringAsFixed(2)}, '
      'systemStart: ${systemStart.toStringAsFixed(2)}'
      '${breakBefore ? ', breakBefore' : ''})';
}

/// Tuning for [SystemBreaker].
class SystemBreakerOptions {
  /// Options with the defaults the score painters use.
  const SystemBreakerOptions({
    this.idealScale = 1.0,
    this.minimumScale = 0.6,
    this.stretchTolerance = 1.8,
    this.linePenalty = 10.0,
    this.adjacentDemerits = 2000.0,
    this.raggedLast = true,
    this.optimalLimit = 20000,
    this.greedyScale = 0.85,
    this.referenceExponent = 0.0,
    this.shortLastPenalty = 0.0,
  }) : assert(minimumScale > 0 && minimumScale < idealScale),
       assert(stretchTolerance > idealScale);

  /// The spacing scale a system is best laid out at (badness 0). 1 is the
  /// layout's natural spacing; a lower value packs more measures per system,
  /// treating the natural spacing as generous. The last system of a ragged
  /// layout is never stretched past 1.
  final double idealScale;

  /// The tightest spacing scale a system may be squeezed to. A system that
  /// would need less is not considered, unless it holds a single measure (a
  /// measure wider than the line has nowhere else to go).
  final double minimumScale;

  /// The spacing scale at which a stretched system counts as bad as one
  /// squeezed to [minimumScale] (badness 100). Looser systems are allowed,
  /// with a badness that keeps growing.
  final double stretchTolerance;

  /// Added to every system's badness before squaring. Larger values favour
  /// fewer systems.
  final double linePenalty;

  /// Extra demerits when two consecutive systems are far apart in tightness
  /// (one squeezed next to one stretched), as in Knuth and Plass.
  final double adjacentDemerits;

  /// Whether the last system keeps its natural spacing instead of being
  /// stretched to the full width. It is still squeezed when it does not fit.
  final bool raggedLast;

  /// Above this many measures the breaker falls back to [SystemBreaker.greedy],
  /// which is linear in the number of measures and needs no tables.
  final int optimalLimit;

  /// The spacing scale the greedy fallback fills systems to: it adds measures
  /// while the system still fits at this scale or looser.
  final double greedyScale;

  /// How the elastic width of a measure depends on the shortest value of the
  /// system it lands in: it is `elastic * (reference / s) ^ referenceExponent`
  /// for a system whose shortest value is `s` (see [MeasureSpan.shortest] and
  /// [MeasureSpan.reference]). 0 (the default) ignores it.
  final double referenceExponent;

  /// Demerits added when the LAST system holds a single measure although the
  /// piece has more than one: a piece should not end with a lonely bar.
  /// 0 (the default) adds none.
  final double shortLastPenalty;
}

/// One system chosen by [SystemBreaker]: measures [start]..[end] inclusive,
/// laid out at spacing [scale].
class SystemLine {
  /// A system of measures [start]..[end] at spacing [scale].
  const SystemLine({
    required this.start,
    required this.end,
    required this.scale,
    this.overfull = false,
  });

  /// Index of the first measure.
  final int start;

  /// Index of the last measure (inclusive).
  final int end;

  /// Spacing scale that makes the system exactly as wide as the line (for the
  /// last system of a ragged layout, its natural scale, at most 1).
  final double scale;

  /// True when even [SystemBreakerOptions.minimumScale] does not make the
  /// system fit: a single measure wider than the line.
  final bool overfull;

  /// Number of measures in the system.
  int get length => end - start + 1;

  @override
  String toString() =>
      'SystemLine($start..$end, scale ${scale.toStringAsFixed(3)}'
      '${overfull ? ', overfull' : ''})';
}

/// Chooses where systems break.
///
/// ```dart
/// final lines = SystemBreaker.breakSystems(spans, lineWidth);
/// for (final line in lines) {
///   // lay out measures line.start..line.end at spacing line.scale
/// }
/// ```
abstract final class SystemBreaker {
  /// The spacing scale at which measures [start]..[end] are exactly [width]
  /// wide, or `double.infinity` when nothing in them is elastic and they fit.
  static double scaleFor(
    List<MeasureSpan> measures,
    int start,
    int end,
    double width, {
    SystemBreakerOptions options = const SystemBreakerOptions(),
  }) {
    var fixed =
        (start > 0 ? measures[start].systemStart : 0.0) +
        measures[end].systemEnd;
    for (var i = start; i <= end; i++) {
      fixed += measures[i].fixed;
    }
    return _scale(fixed, elasticOf(measures, start, end, options), width);
  }

  /// Elastic width of measures [start]..[end] laid out as one system: the
  /// sum of their [MeasureSpan.elastic], corrected for the shortest value of
  /// the system when [SystemBreakerOptions.referenceExponent] is set.
  static double elasticOf(
    List<MeasureSpan> measures,
    int start,
    int end,
    SystemBreakerOptions options,
  ) {
    final g = options.referenceExponent;
    var shortest = double.infinity;
    if (g > 0) {
      for (var i = start; i <= end; i++) {
        final m = measures[i].shortest;
        if (m > 0 && m < shortest) shortest = m;
      }
    }
    var elastic = 0.0;
    for (var i = start; i <= end; i++) {
      elastic +=
          measures[i].elastic * _referenceFactor(measures[i], shortest, g);
    }
    return elastic;
  }

  static double _referenceFactor(MeasureSpan span, double shortest, double g) {
    if (g <= 0 || !shortest.isFinite || span.reference <= 0) return 1.0;
    return math.pow(span.reference / shortest, g).toDouble();
  }

  static double _scale(double fixed, double elastic, double width) {
    if (elastic <= 1e-9) {
      return fixed <= width ? double.infinity : double.negativeInfinity;
    }
    return (width - fixed) / elastic;
  }

  /// Breaks [measures] into systems of [width], minimising the total
  /// demerits of all systems (optimal fit). Falls back to [greedy] above
  /// [SystemBreakerOptions.optimalLimit] measures.
  ///
  /// Every measure lands in exactly one system, systems are in order, and a
  /// system never spans a measure whose [MeasureSpan.breakBefore] is set.
  static List<SystemLine> breakSystems(
    List<MeasureSpan> measures,
    double width, {
    SystemBreakerOptions options = const SystemBreakerOptions(),
  }) {
    final n = measures.length;
    if (n == 0) return const [];
    if (n > options.optimalLimit) {
      return greedy(measures, width, options: options);
    }

    // Prefix sums: the measures [i, j) cost fixed[j] - fixed[i] etc. With a
    // reference exponent g, a measure's elastic width in a system whose
    // shortest value is s is `elastic * reference^g * s^-g`, so the prefix
    // sum holds `elastic * reference^g` and the system multiplies by s^-g.
    final g = options.referenceExponent;
    final fixedSum = List<double>.filled(n + 1, 0.0);
    final elasticSum = List<double>.filled(n + 1, 0.0);
    final weightedSum = List<double>.filled(n + 1, 0.0);
    final unweightedSum = List<double>.filled(n + 1, 0.0);
    for (var i = 0; i < n; i++) {
      fixedSum[i + 1] = fixedSum[i] + measures[i].fixed;
      elasticSum[i + 1] = elasticSum[i] + measures[i].elastic;
      final m = measures[i];
      weightedSum[i + 1] =
          weightedSum[i] +
          (g > 0 && m.reference > 0
              ? m.elastic * math.pow(m.reference, g)
              : 0.0);
      unweightedSum[i + 1] =
          unweightedSum[i] + (g > 0 && m.reference > 0 ? 0.0 : m.elastic);
    }

    const classes = 4;
    // best[j * classes + c]: least demerits of a layout of measures [0, j)
    // whose last system has fitness class c. `from` remembers its start.
    final best = List<double>.filled((n + 1) * classes, double.infinity);
    final from = List<int>.filled((n + 1) * classes, -1);
    final fromClass = List<int>.filled((n + 1) * classes, -1);
    best[0 * classes + 1] = 0.0; // as if a decent line came before

    for (var j = 1; j <= n; j++) {
      final isLast = j == n;
      // Candidate systems [i, j), widest last: walk the start leftwards until
      // the system no longer fits at the minimum scale.
      var shortest = double.infinity;
      for (var i = j - 1; i >= 0; i--) {
        final fixed =
            fixedSum[j] -
            fixedSum[i] +
            (i > 0 ? measures[i].systemStart : 0.0) +
            measures[j - 1].systemEnd;
        final m = measures[i].shortest;
        if (m > 0 && m < shortest) shortest = m;
        var elastic = elasticSum[j] - elasticSum[i];
        if (g > 0 && shortest.isFinite) {
          // Spans measured without a reference keep their own elastic width.
          elastic =
              unweightedSum[j] -
              unweightedSum[i] +
              (weightedSum[j] - weightedSum[i]) *
                  math.pow(shortest, -g).toDouble();
        }
        final scale = _scale(fixed, elastic, width);
        final single = j - i == 1;
        if (scale < options.minimumScale && !single) break;

        final fit = _fitness(scale, isLast, options);
        var lineDemerits = math
            .pow(options.linePenalty + fit.badness, 2)
            .toDouble();
        if (isLast && single && n > 1) {
          lineDemerits += options.shortLastPenalty;
        }
        for (var c = 0; c < classes; c++) {
          final previous = best[i * classes + c];
          if (previous == double.infinity) continue;
          var total = previous + lineDemerits;
          if ((c - fit.fitnessClass).abs() > 1) {
            total += options.adjacentDemerits;
          }
          final slot = j * classes + fit.fitnessClass;
          if (total < best[slot]) {
            best[slot] = total;
            from[slot] = i;
            fromClass[slot] = c;
          }
        }
        // A forced break in front of measure i: no system may start left of
        // it and still reach j.
        if (measures[i].breakBefore) break;
      }
    }

    // Walk back from the best final state.
    var c = 0;
    for (var k = 1; k < classes; k++) {
      if (best[n * classes + k] < best[n * classes + c]) c = k;
    }
    if (best[n * classes + c] == double.infinity) {
      return greedy(measures, width, options: options);
    }
    final lines = <SystemLine>[];
    var j = n;
    while (j > 0) {
      final slot = j * classes + c;
      final i = from[slot];
      lines.add(_line(measures, i, j - 1, width, j == n, options));
      c = fromClass[slot];
      j = i;
    }
    return lines.reversed.toList(growable: false);
  }

  /// Breaks [measures] greedily: each system takes measures while it still
  /// fits at [SystemBreakerOptions.greedyScale]. Linear time; used for scores
  /// longer than [SystemBreakerOptions.optimalLimit].
  static List<SystemLine> greedy(
    List<MeasureSpan> measures,
    double width, {
    SystemBreakerOptions options = const SystemBreakerOptions(),
  }) {
    final n = measures.length;
    final lines = <SystemLine>[];
    var start = 0;
    while (start < n) {
      var fixed = (start > 0 ? measures[start].systemStart : 0.0);
      var end = start;
      fixed += measures[start].fixed;
      while (end + 1 < n && !measures[end + 1].breakBefore) {
        final nextFixed = fixed + measures[end + 1].fixed;
        final nextElastic = elasticOf(measures, start, end + 1, options);
        final closing = measures[end + 1].systemEnd;
        if (_scale(nextFixed + closing, nextElastic, width) <
            options.greedyScale) {
          break;
        }
        fixed = nextFixed;
        end++;
      }
      lines.add(_line(measures, start, end, width, end == n - 1, options));
      start = end + 1;
    }
    return lines;
  }

  static SystemLine _line(
    List<MeasureSpan> measures,
    int start,
    int end,
    double width,
    bool isLast,
    SystemBreakerOptions options,
  ) {
    var scale = scaleFor(measures, start, end, width, options: options);
    final overfull = scale < options.minimumScale;
    if (isLast && options.raggedLast) scale = math.min(scale, 1.0);
    if (scale == double.infinity) scale = 1.0;
    if (overfull) scale = options.minimumScale;
    return SystemLine(start: start, end: end, scale: scale, overfull: overfull);
  }

  /// Badness (0 = natural spacing, 100 = squeezed to the minimum scale or
  /// stretched to the tolerance) and Knuth–Plass fitness class (0 tight,
  /// 1 decent, 2 loose, 3 very loose).
  static ({double badness, int fitnessClass}) _fitness(
    double scale,
    bool isLast,
    SystemBreakerOptions options,
  ) {
    final ideal = options.idealScale;
    if (scale >= ideal && isLast && options.raggedLast) {
      return (badness: 0.0, fitnessClass: 1);
    }
    if (scale < ideal) {
      final r = math.min(1.0, (ideal - scale) / (ideal - options.minimumScale));
      return (badness: 100.0 * r * r * r, fitnessClass: r > 0.5 ? 0 : 1);
    }
    if (scale == double.infinity) {
      // Nothing elastic and it fits: a line of fixed-width material only.
      return (badness: 0.0, fitnessClass: 1);
    }
    final r = (scale - ideal) / (options.stretchTolerance - ideal);
    final badness = math.min(10000.0, 100.0 * r * r * r);
    return (badness: badness, fitnessClass: r <= 0.5 ? 1 : (r <= 1.0 ? 2 : 3));
  }
}
