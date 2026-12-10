// packages/notemus_core/lib/src/layout/slur_shaper.dart
//
// Shapes slurs and ties so that they clear the ink between their endpoints.
// The rules and their sources are documented in
// doc/engraving/slurs-and-ties.md; this file is the implementation.
//
// Everything here is our own design, written from the engraving literature
// (Gould, *Behind Bars*; Ross, *The Art of Music Engraving*; Chlapik, *Die
// Praxis des Notengraphikers*) and the SMuFL `engravingDefaults`. No code from
// GPL/LGPL engravers is used.

import 'dart:math' as math;
import 'dart:typed_data';

import '../geometry/geometry.dart';
import 'slur_calculator.dart' show CubicBezierCurve;

/// What an [InkBox] stands for.
enum InkBoxKind {
  /// Ink of the music itself: noteheads, stems, beams, flags, accidentals,
  /// dots, articulations, rests, ledger lines, tuplet brackets, ties.
  ink,

  /// A slur that was already placed. Another slur clears it in its middle (so
  /// nested slurs stack) but may share an endpoint with it.
  curve,

  /// Marks placed around the slurs rather than under them: dynamics,
  /// hairpins, words. A slur never climbs over them; when its arch reaches
  /// into one, it is made flatter, as long as the ink it must clear allows.
  soft,
}

/// One axis-aligned box of ink, in the same pixel space as the curves.
class InkBox {
  final double left;
  final double top;
  final double right;
  final double bottom;
  final InkBoxKind kind;

  const InkBox(
    this.left,
    this.top,
    this.right,
    this.bottom, {
    this.kind = InkBoxKind.ink,
  });

  @override
  String toString() =>
      'InkBox(${left.toStringAsFixed(1)}, ${top.toStringAsFixed(1)}, '
      '${right.toStringAsFixed(1)}, ${bottom.toStringAsFixed(1)}, ${kind.name})';
}

/// The ink a slur or tie has to clear: every box drawn on one staff of one
/// system, in that staff's pixel space.
///
/// A renderer fills it while it paints the notes (see `InkProbeCanvas` in the
/// Flutter package), then hands it to [SlurShaper]. Placed ties are added as
/// [InkBoxKind.ink] (a slur goes outside a tie), placed slurs as
/// [InkBoxKind.curve] (an enclosing slur goes outside an inner one).
class InkObstacleMap {
  final List<InkBox> _boxes = [];

  /// The boxes sorted by left edge, and the ones added since, not sorted
  /// yet. Placing a slur adds a few dozen boxes to a map of thousands, so
  /// the new ones wait in [_recent] and are merged in when they pile up,
  /// instead of the whole map being sorted again for every slur.
  final List<InkBox> _byLeft = [];
  final List<InkBox> _recent = [];
  double _widest = 0;

  /// Number of boxes.
  int get length => _boxes.length;

  /// All boxes, in insertion order.
  Iterable<InkBox> get boxes => _boxes;

  /// Adds one box. Degenerate and non-finite boxes are ignored.
  void add(InkBox box) {
    if (!box.left.isFinite ||
        !box.top.isFinite ||
        !box.right.isFinite ||
        !box.bottom.isFinite ||
        box.right < box.left ||
        box.bottom < box.top) {
      return;
    }
    _boxes.add(box);
    _recent.add(box);
    if (_recent.length > 512) _mergeRecent();
    _widest = math.max(_widest, box.right - box.left);
  }

  /// Adds a rectangle of ordinary ink.
  void addRect(Rect2D rect, {InkBoxKind kind = InkBoxKind.ink}) =>
      add(InkBox(rect.left, rect.top, rect.right, rect.bottom, kind: kind));

  /// Adds the band covered by [curve] drawn [thickness] pixels thick, as a
  /// chain of small boxes.
  void addCurve(
    CubicBezierCurve curve, {
    required double thickness,
    InkBoxKind kind = InkBoxKind.curve,
    int segments = 24,
  }) {
    final half = thickness / 2;
    var previous = curve.pointAt(0);
    for (var i = 1; i <= segments; i++) {
      final point = curve.pointAt(i / segments);
      add(
        InkBox(
          math.min(previous.dx, point.dx),
          math.min(previous.dy, point.dy) - half,
          math.max(previous.dx, point.dx),
          math.max(previous.dy, point.dy) + half,
          kind: kind,
        ),
      );
      previous = point;
    }
  }

  /// Sorts [_recent] and merges it into [_byLeft].
  void _mergeRecent() {
    _recent.sort((a, b) => a.left.compareTo(b.left));
    final merged = <InkBox>[];
    var i = 0;
    var j = 0;
    while (i < _byLeft.length || j < _recent.length) {
      if (j >= _recent.length ||
          (i < _byLeft.length && _byLeft[i].left <= _recent[j].left)) {
        merged.add(_byLeft[i++]);
      } else {
        merged.add(_recent[j++]);
      }
    }
    _byLeft
      ..clear()
      ..addAll(merged);
    _recent.clear();
  }

  /// Boxes that overlap the horizontal range [x0, x1], by left edge.
  List<InkBox> overlapping(double x0, double x1) {
    final lo = math.min(x0, x1);
    final hi = math.max(x0, x1);
    final sorted = _byLeft;
    // First box whose left edge could still reach [lo].
    var first = 0;
    var last = sorted.length;
    final from = lo - _widest;
    while (first < last) {
      final mid = (first + last) >> 1;
      if (sorted[mid].left < from) {
        first = mid + 1;
      } else {
        last = mid;
      }
    }
    final out = <InkBox>[];
    for (var i = first; i < sorted.length; i++) {
      final box = sorted[i];
      if (box.left > hi) break;
      if (box.right >= lo) out.add(box);
    }
    if (_recent.isNotEmpty) {
      for (final box in _recent) {
        if (box.right >= lo && box.left <= hi) out.add(box);
      }
      out.sort((a, b) => a.left.compareTo(b.left));
    }
    return out;
  }
}

/// Distances and limits used by [SlurShaper], in staff spaces.
///
/// The defaults follow Gould (*Behind Bars*, pp. 104-117 for slurs and
/// pp. 59-66 for ties) and Ross (*The Art of Music Engraving*, ch. "Slurs" and
/// "Ties"); `doc/engraving/slurs-and-ties.md` explains each one.
class SlurShapeRules {
  /// Minimum white space between a slur's ink and any other ink along its
  /// length.
  final double clearance;

  /// Minimum white space between a slur's end and the ink it attaches to.
  final double endpointClearance;

  /// Half the width of the column, around an endpoint's x, whose ink the end
  /// has to clear (the notehead, a stem on the slur's side, a beam,
  /// articulations stacked on that side).
  final double endpointWindow;

  /// Base arch height of a slur: `heightBase + heightFactor * sqrt(span)`,
  /// clamped to [minHeight]..[maxHeight] and to [maxHeightRatio] of the span.
  final double heightBase;
  final double heightFactor;
  final double minHeight;
  final double maxHeight;
  final double maxHeightRatio;

  /// Steepest chord (rise over run) a slur may have before its inner end is
  /// moved outward, and how far that end may move.
  final double maxSlope;
  final double maxSlopeShift;

  /// How far the endpoint pass may move an end outward to clear the ink it
  /// sits on (a stem on the slur's side can be 3.5 spaces long, and a beam
  /// sits beyond it).
  final double maxEndpointLift;

  /// How far a slur rises within its endpoint column: ink nearer the end
  /// than this (beyond the clearance) is climbed over, not passed under.
  final double endpointRise;

  /// How far the obstacle pass may move an end outward when the ink to clear
  /// lies close to that end.
  final double maxCurveEndpointLift;

  /// How far a control point may move outward of its base position.
  final double maxControlLift;

  /// Control points sit at this fraction of the span from each end.
  final double controlInset;

  /// Tie height: `tieHeightBase + tieHeightFactor * span`, clamped.
  final double tieHeightBase;
  final double tieHeightFactor;
  final double tieMinHeight;
  final double tieMaxHeight;

  /// Shortest a tie may become when it is shortened to clear a dot or an
  /// accidental.
  final double tieMinLength;

  /// Gap kept between a shortened tie end and the ink it stopped at.
  final double tieEndGap;

  /// White space between the middle of a tie and a staff line.
  final double tieStaffLineClearance;

  const SlurShapeRules({
    this.clearance = 0.2,
    this.endpointClearance = 0.18,
    this.endpointWindow = 0.32,
    this.heightBase = 0.25,
    this.heightFactor = 0.33,
    this.minHeight = 0.45,
    this.maxHeight = 2.0,
    this.maxHeightRatio = 0.3,
    this.maxSlope = 0.7,
    this.maxSlopeShift = 1.5,
    this.maxEndpointLift = 7.0,
    this.endpointRise = 0.6,
    this.maxCurveEndpointLift = 2.0,
    this.maxControlLift = 7.0,
    this.controlInset = 0.25,
    this.tieHeightBase = 0.15,
    this.tieHeightFactor = 0.05,
    this.tieMinHeight = 0.22,
    this.tieMaxHeight = 0.55,
    this.tieMinLength = 0.7,
    this.tieEndGap = 0.12,
    this.tieStaffLineClearance = 0.05,
  });
}

/// A shaped slur or tie.
class SlurShape {
  /// The centre line of the curve; the renderer strokes it with the SMuFL
  /// endpoint and midpoint thicknesses.
  final CubicBezierCurve curve;

  /// Smallest white space between the curve's ink and the ink it had to clear,
  /// in pixels (negative when it still touches something it could not clear
  /// within the limits). `double.infinity` when there was nothing to clear.
  final double clearance;

  const SlurShape(this.curve, this.clearance);
}

/// Shapes slurs and ties against an [InkObstacleMap].
///
/// A slur is a cubic Bézier whose height grows with the square root of its
/// span. It is then sampled against the ink between its ends: wherever the
/// curve comes closer than [SlurShapeRules.clearance] to a box it does not
/// pass entirely beneath, the control points (or, near an end, the end
/// itself) move outward until the clearance holds. Control points only ever
/// move outward and stay convex, so the curve never turns into an S.
class SlurShaper {
  /// Pixels per staff space.
  final double staffSpace;
  final SlurShapeRules rules;

  /// SMuFL `slurEndpointThickness`/`slurMidpointThickness` (or the tie
  /// equivalents), in pixels.
  final double endThickness;
  final double midThickness;

  const SlurShaper({
    required this.staffSpace,
    this.rules = const SlurShapeRules(),
    required this.endThickness,
    required this.midThickness,
  });

  double get _sp => staffSpace;

  /// Ink thickness of the curve at parameter [t] (the renderer's profile).
  double thicknessAt(double t) {
    final c = 2 * t - 1;
    return endThickness + (midThickness - endThickness) * (1 - c * c);
  }

  /// Base arch height of a slur spanning [spanPixels], in pixels.
  double slurHeight(double spanPixels) {
    final span = math.max(spanPixels, 0.0) / _sp;
    var h = rules.heightBase + rules.heightFactor * math.sqrt(span);
    h = h.clamp(rules.minHeight, rules.maxHeight);
    h = math.min(h, math.max(rules.maxHeightRatio * span, 0.25));
    return h * _sp;
  }

  /// Tie height for a tie spanning [spanPixels], in pixels.
  double tieHeight(double spanPixels) {
    final span = math.max(spanPixels, 0.0) / _sp;
    final h = (rules.tieHeightBase + rules.tieHeightFactor * span).clamp(
      rules.tieMinHeight,
      rules.tieMaxHeight,
    );
    return h * _sp;
  }

  // -- Outward coordinates -------------------------------------------------
  //
  // "Outward" is away from the notes: up for a slur above, down for a slur
  // below. Working in outward units lets every rule be written once.

  static double _out(double y, bool above) => above ? -y : y;
  static double _y(double out, bool above) => above ? -out : out;

  /// Outward extent of [box]: (near edge, far edge).
  static (double, double) _outRange(InkBox box, bool above) =>
      above ? (-box.bottom, -box.top) : (box.top, box.bottom);

  /// Moves an end outward until it clears the ink in its column.
  ///
  /// Returns the new end. [ignoreCurves] keeps placed slurs out of it, so
  /// two slurs can meet on one note.
  Offset2D clearEndpoint(
    Offset2D point, {
    required bool above,
    required List<InkBox> boxes,
    double? window,
  }) {
    final w = (window ?? rules.endpointWindow) * _sp;
    final column = [
      for (final box in boxes)
        if (box.kind == InkBoxKind.ink &&
            box.right >= point.dx - w &&
            box.left <= point.dx + w)
          box,
    ];
    if (column.isEmpty) return point;
    final pad = endThickness / 2 + rules.endpointClearance * _sp;
    final rise = rules.endpointRise * _sp;
    final start = _out(point.dy, above);
    final limit = start + rules.maxEndpointLift * _sp;
    var o = start;
    for (var pass = 0; pass < 12; pass++) {
      var need = o;
      for (final box in column) {
        final (near, far) = _outRange(box, above);
        // A box wholly beyond the end, with room for the curve to rise under
        // it (a fermata above the slur), is passed underneath, not climbed
        // over. A dot or accent right on the head is climbed over.
        if (near > o + pad + rise) continue;
        need = math.max(need, far + pad);
      }
      if (need <= o + 1e-6) break;
      o = math.min(need, limit);
      if (o >= limit) break;
    }
    return Offset2D(point.dx, _y(o, above));
  }

  /// Shapes a slur from [start] to [end] (already attached to their notes)
  /// on the [above] side, clearing [obstacles].
  ///
  /// A free end ([startFree]/[endFree]) is the "in the air" end of a slur
  /// broken by a system break: it is not attached to anything and is not
  /// moved by the endpoint pass.
  SlurShape shapeSlur({
    required Offset2D start,
    required Offset2D end,
    required bool above,
    InkObstacleMap? obstacles,
    bool startFree = false,
    bool endFree = false,
    double extraHeight = 0.0,
  }) {
    var p0 = start;
    var p3 = end;
    if (p3.dx < p0.dx) {
      final swap = p0;
      p0 = p3;
      p3 = swap;
      final f = startFree;
      startFree = endFree;
      endFree = f;
    }
    final span = math.max(p3.dx - p0.dx, 1e-6);
    final relevant = obstacles == null
        ? const <InkBox>[]
        : obstacles.overlapping(
            p0.dx - rules.endpointWindow * _sp,
            p3.dx + rules.endpointWindow * _sp,
          );

    // 1. Ends clear the ink they sit on: a stem or beam on the slur's side,
    //    staccato/tenuto dots and other articulations on that side.
    if (!startFree) {
      p0 = clearEndpoint(p0, above: above, boxes: relevant);
    }
    if (!endFree) {
      p3 = clearEndpoint(p3, above: above, boxes: relevant);
    }

    // 2. Slope limit: the inner end (the one nearer the notes' side) moves
    //    outward until the chord is no steeper than maxSlope.
    var o0 = _out(p0.dy, above);
    var o3 = _out(p3.dy, above);
    final maxRise = rules.maxSlope * span;
    if ((o3 - o0).abs() > maxRise) {
      final shift = rules.maxSlopeShift * _sp;
      if (o3 > o0) {
        o0 = math.max(o0, math.min(o3 - maxRise, o0 + shift));
      } else {
        o3 = math.max(o3, math.min(o0 - maxRise, o3 + shift));
      }
    }

    // 3. Base shape and 4. the obstacle pass. When ink close to an end
    // cannot be cleared with the control points at their usual place, they
    // move nearer the ends, which lets the curve rise faster there.
    final base = slurHeight(span) * (4 / 3) + extraHeight * (4 / 3);
    _CurveState? best;
    var bestClearance = double.negativeInfinity;
    for (final inset in [rules.controlInset, rules.controlInset * 0.5]) {
      final state = _CurveState(
        x0: p0.dx,
        x3: p3.dx,
        o0: o0,
        o3: o3,
        a: base,
        b: base,
        f1: inset,
        f2: 1 - inset,
      );
      final clearance = _clearObstacles(
        state,
        above: above,
        boxes: relevant,
        startFree: startFree,
        endFree: endFree,
      );
      if (clearance > bestClearance) {
        best = state;
        bestClearance = clearance;
      }
      if (clearance >= 0) break;
    }

    return SlurShape(best!.toCurve(above), bestClearance);
  }

  /// Runs the obstacle pass on [state] and returns the final clearance.
  double _clearObstacles(
    _CurveState state, {
    required bool above,
    required List<InkBox> boxes,
    required bool startFree,
    required bool endFree,
  }) {
    final span = state.x3 - state.x0;
    final n = (span / (_sp * 0.2)).ceil().clamp(16, 160);
    final ts = [
      for (var i = 0; i <= n; i++)
        if (!(i == 0 && startFree) && !(i == n && endFree)) i / n,
    ];
    final xs = [for (final t in ts) state.xAt(t)];
    final margin = _sp * 0.05;
    final nearEnd = _sp * 1.0;

    // Candidate boxes for each sample column. The hard boxes are sorted by
    // left edge once, so each column is a binary search and a short walk
    // instead of a scan of every box.
    final hard = [
      for (final box in boxes)
        if (box.kind == InkBoxKind.ink || box.kind == InkBoxKind.curve) box,
    ]..sort((a, b) => a.left.compareTo(b.left));
    var widest = 0.0;
    for (final box in hard) {
      widest = math.max(widest, box.right - box.left);
    }
    final columns = <List<InkBox>>[];
    for (var i = 0; i < ts.length; i++) {
      final x = xs[i];
      final left = (i > 0 ? (xs[i - 1] + x) / 2 : x) - margin;
      final right = (i + 1 < xs.length ? (xs[i + 1] + x) / 2 : x) + margin;
      final awayFromEnds = x - state.x0 >= nearEnd && state.x3 - x >= nearEnd;
      var lo = 0;
      var hi = hard.length;
      final from = left - widest;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (hard[mid].left < from) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      final column = <InkBox>[];
      for (var k = lo; k < hard.length; k++) {
        final box = hard[k];
        if (box.left > right) break;
        if (box.right < left) continue;
        if (box.kind == InkBoxKind.curve && !awayFromEnds) continue;
        column.add(box);
      }
      columns.add(column);
    }

    // Clearance required at each sample: full clearance in the middle, the
    // endpoint clearance within one staff space of an end.
    final pads = <double>[];
    for (var i = 0; i < ts.length; i++) {
      final fromEnd = math.min(xs[i] - state.x0, state.x3 - xs[i]);
      final blend = (fromEnd / nearEnd).clamp(0.0, 1.0);
      final c =
          rules.endpointClearance +
          (rules.clearance - rules.endpointClearance) * blend;
      pads.add(thicknessAt(ts[i]) / 2 + c * _sp);
    }

    final maxControl = rules.maxControlLift * _sp;
    final maxEndLift = rules.maxCurveEndpointLift * _sp;
    final o0Start = state.o0;
    final o3Start = state.o3;
    final tol = _sp * 0.01;

    // Worst deficit: how far the curve must move outward at sample i.
    // The curve's lowest point over a sample's column is at one of its
    // neighbours when the curve is steep there, so the test uses the lowest
    // of the three.
    final outs = List<double>.filled(ts.length, 0);
    // Each column as its boxes' near edges, sorted, with the running maximum
    // of their far edges: the boxes a sample must clear are those whose near
    // edge is within its reach, and what it must reach is the largest far
    // edge among them, found by one binary search.
    final nears = <Float64List>[];
    final farMax = <Float64List>[];
    for (final column in columns) {
      final ranges = [for (final box in column) _outRange(box, above)]
        ..sort((a, b) => a.$1.compareTo(b.$1));
      final n = Float64List(ranges.length);
      final f = Float64List(ranges.length);
      var running = double.negativeInfinity;
      for (var k = 0; k < ranges.length; k++) {
        n[k] = ranges[k].$1;
        running = math.max(running, ranges[k].$2);
        f[k] = running;
      }
      nears.add(n);
      farMax.add(f);
    }

    (int, double) worst() {
      var index = -1;
      var deficit = tol;
      for (var i = 0; i < ts.length; i++) {
        outs[i] = state.outAt(ts[i]);
      }
      for (var i = 0; i < ts.length; i++) {
        var o = outs[i];
        if (i > 0) o = math.min(o, (outs[i - 1] + outs[i]) / 2);
        if (i + 1 < ts.length) o = math.min(o, (outs[i + 1] + outs[i]) / 2);
        final pad = pads[i];
        var need = o;
        final n = nears[i];
        if (n.isNotEmpty) {
          // Count of boxes with near <= o + pad.
          final reach = o + pad;
          var lo = 0;
          var hi = n.length;
          while (lo < hi) {
            final mid = (lo + hi) >> 1;
            if (n[mid] <= reach) {
              lo = mid + 1;
            } else {
              hi = mid;
            }
          }
          if (lo > 0) need = math.max(need, farMax[i][lo - 1] + pad);
        }
        if (need - o > deficit) {
          deficit = need - o;
          index = i;
        }
      }
      return (index, deficit);
    }

    for (var iteration = 0; iteration < 48; iteration++) {
      final (i, d) = worst();
      if (i < 0) break;
      final t = ts[i];
      var moved = false;

      // Near an end, moving the end is what fixes it; a control point there
      // would have to move several times as far.
      if (t < 0.12 && !startFree && state.o0 < o0Start + maxEndLift) {
        final w = state.endWeight0(t);
        state.o0 = math.min(state.o0 + d / w, o0Start + maxEndLift);
        moved = true;
      } else if (t > 0.88 && !endFree && state.o3 < o3Start + maxEndLift) {
        final w = state.endWeight3(t);
        state.o3 = math.min(state.o3 + d / w, o3Start + maxEndLift);
        moved = true;
      } else {
        // Smallest move of the two control points that lifts sample i by d.
        final u = 1 - t;
        final w1 = 3 * u * u * t;
        final w2 = 3 * u * t * t;
        final norm = math.max(w1 * w1 + w2 * w2, 1e-9);
        final newA = math.min(state.a + d * w1 / norm, maxControl);
        final newB = math.min(state.b + d * w2 / norm, maxControl);
        if (newA > state.a + 1e-6 || newB > state.b + 1e-6) {
          state.a = newA;
          state.b = newB;
          moved = true;
        } else if (t < 0.5 && !startFree && state.o0 < o0Start + maxEndLift) {
          state.o0 = math.min(
            state.o0 + d / state.endWeight0(t),
            o0Start + maxEndLift,
          );
          moved = true;
        } else if (!endFree && state.o3 < o3Start + maxEndLift) {
          state.o3 = math.min(
            state.o3 + d / state.endWeight3(t),
            o3Start + maxEndLift,
          );
          moved = true;
        }
      }
      state.keepConvex();
      if (!moved) break;
    }

    _flattenUnderSoftMarks(
      state,
      above: above,
      boxes: boxes,
      ts: ts,
      xs: xs,
      worst: worst,
    );

    // Final clearance, for the caller's diagnostics and the tests.
    var best = double.infinity;
    for (var i = 0; i < ts.length; i++) {
      final o = state.outAt(ts[i]);
      final half = thicknessAt(ts[i]) / 2;
      for (final box in columns[i]) {
        final (near, far) = _outRange(box, above);
        if (near > o + pads[i]) {
          // Beyond the curve: measure the gap on that side.
          best = math.min(best, near - (o + half));
        } else {
          best = math.min(best, o - half - far);
        }
      }
    }
    return best;
  }

  /// Makes the arch flatter where it reaches into a soft mark (a dynamic, a
  /// hairpin, words), as long as every hard clearance still holds: the
  /// control points move back towards the chord in steps, never below a
  /// minimal arch.
  void _flattenUnderSoftMarks(
    _CurveState state, {
    required bool above,
    required List<InkBox> boxes,
    required List<double> ts,
    required List<double> xs,
    required (int, double) Function() worst,
  }) {
    final soft = [
      for (final box in boxes)
        if (box.kind == InkBoxKind.soft) box,
    ];
    if (soft.isEmpty) return;
    final pad = rules.clearance * _sp;
    // The soft boxes over each sample, found once (sorted by left edge).
    soft.sort((a, b) => a.left.compareTo(b.left));
    var widest = 0.0;
    for (final box in soft) {
      widest = math.max(widest, box.right - box.left);
    }
    final columns = <List<InkBox>>[];
    for (final x in xs) {
      var lo = 0;
      var hi = soft.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (soft[mid].left < x - widest) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      columns.add([
        for (var k = lo; k < soft.length && soft[k].left <= x; k++)
          if (soft[k].right >= x) soft[k],
      ]);
    }
    bool hitsSoft() {
      for (var i = 0; i < ts.length; i++) {
        final column = columns[i];
        if (column.isEmpty) continue;
        final o = state.outAt(ts[i]);
        final half = thicknessAt(ts[i]) / 2;
        for (final box in column) {
          final (near, far) = _outRange(box, above);
          // Only marks beyond the curve's centre line: flattening moves the
          // curve away from those, not from marks between it and the notes.
          if (far < o) continue;
          if (near <= o + half + pad) return true;
        }
      }
      return false;
    }

    final floor = rules.minHeight * 0.6 * _sp * (4 / 3);
    for (var step = 0; step < 10 && hitsSoft(); step++) {
      final a = state.a;
      final b = state.b;
      if (a <= floor && b <= floor) break;
      state.a = math.max(floor, a * 0.85);
      state.b = math.max(floor, b * 0.85);
      state.keepConvex();
      if (worst().$1 >= 0) {
        state.a = a;
        state.b = b;
        break;
      }
    }
  }

  /// Shapes a tie from [start] to [end] on the [above] side.
  ///
  /// The tie keeps its ends on its notes. Ink in its path near an end (a dot
  /// after the first note, an accidental before the second) shortens it from
  /// that end; ink in its middle lifts it. When [staffLineYs] is given, a tie
  /// whose middle would sit on a staff line is moved (or its height changed)
  /// so that it lies in the space (Ross; Gould p. 60).
  SlurShape shapeTie({
    required Offset2D start,
    required Offset2D end,
    required bool above,
    InkObstacleMap? obstacles,
    List<double> staffLineYs = const [],
    bool startFree = false,
    bool endFree = false,
  }) {
    var x0 = math.min(start.dx, end.dx);
    var x3 = math.max(start.dx, end.dx);
    final y0 = start.dx <= end.dx ? start.dy : end.dy;
    final y3 = start.dx <= end.dx ? end.dy : start.dy;
    var o0 = _out(y0, above);
    var o3 = _out(y3, above);
    final minLength = rules.tieMinLength * _sp;
    final gap = rules.tieEndGap * _sp;
    final relevant = obstacles == null
        ? const <InkBox>[]
        : [
            for (final box in obstacles.overlapping(x0, x3))
              if (box.kind == InkBoxKind.ink) box,
          ];

    var lift = 0.0;
    final maxLift = 0.6 * _sp;
    _CurveState build() {
      final h = tieHeight(x3 - x0) * (4 / 3);
      return _CurveState(
        x0: x0,
        x3: x3,
        o0: o0 + lift,
        o3: o3 + lift,
        a: h,
        b: h,
        f1: 0.25,
        f2: 0.75,
      );
    }

    // Conflicts of the current tie with the ink in its path: (t, box).
    List<(double, InkBox)> conflicts(_CurveState s) {
      final out = <(double, InkBox)>[];
      // Every column of the tie is looked at, ends included: a stem is a
      // fraction of a staff space wide and must not fall between samples.
      final n = ((s.x3 - s.x0) / (_sp * 0.1)).ceil().clamp(16, 120);
      final reach = (s.x3 - s.x0) / n * 0.5 + 0.25;
      for (var i = 0; i <= n; i++) {
        final t = i / n;
        if ((i == 0 && startFree) || (i == n && endFree)) continue;
        final x = s.xAt(t);
        final o = s.outAt(t);
        final pad = thicknessAt(t) / 2 + rules.endpointClearance * 0.6 * _sp;
        for (final box in relevant) {
          if (box.right < x - reach || box.left > x + reach) continue;
          final (near, far) = _outRange(box, above);
          if (near > o + pad || far < o - pad) continue;
          out.add((t, box));
        }
      }
      return out;
    }

    var state = build();
    for (var pass = 0; pass < 8; pass++) {
      final found = conflicts(state);
      if (found.isEmpty) break;
      var changed = false;
      for (final (t, box) in found) {
        if (t < 0.5 && !startFree && box.right + gap < x3 - minLength) {
          if (box.right + gap > x0) {
            x0 = box.right + gap;
            changed = true;
          }
        } else if (t >= 0.5 && !endFree && box.left - gap > x0 + minLength) {
          if (box.left - gap < x3) {
            x3 = box.left - gap;
            changed = true;
          }
        }
      }
      if (!changed) {
        if (lift >= maxLift) break;
        lift = math.min(lift + 0.15 * _sp, maxLift);
      }
      state = build();
    }

    // In the space, not on a line: the middle of an arc that lies inside the
    // staff must not sit on a staff line.
    if (staffLineYs.isNotEmpty) {
      state = _avoidStaffLines(state, above: above, staffLineYs: staffLineYs);
    }

    return SlurShape(state.toCurve(above), double.infinity);
  }

  _CurveState _avoidStaffLines(
    _CurveState state, {
    required bool above,
    required List<double> staffLineYs,
  }) {
    final top = staffLineYs.reduce(math.min);
    final bottom = staffLineYs.reduce(math.max);
    final half = midThickness / 2;
    final clear = rules.tieStaffLineClearance * _sp;

    bool onLine(_CurveState s) {
      final apex = _y(s.outAt(0.5), above);
      if (apex < top - half - clear || apex > bottom + half + clear) {
        return false;
      }
      for (final line in staffLineYs) {
        if ((apex - line).abs() < half + clear) return true;
      }
      return false;
    }

    if (!onLine(state)) return state;
    // Try small outward moves first, then a change of height.
    final step = 0.05 * _sp;
    for (var k = 1; k <= 6; k++) {
      final moved = state.copy()
        ..o0 += k * step
        ..o3 += k * step;
      if (!onLine(moved)) return moved;
      final taller = state.copy()
        ..a += k * step * (4 / 3)
        ..b += k * step * (4 / 3);
      if (!onLine(taller)) return taller;
      final flatter = state.copy()
        ..a = math.max(state.a - k * step * (4 / 3), 0.15 * _sp)
        ..b = math.max(state.b - k * step * (4 / 3), 0.15 * _sp);
      if (!onLine(flatter)) return flatter;
    }
    return state;
  }

  /// Smallest white space between [curve] and the [boxes] it passes beneath
  /// (or above, when [above] is false), sampled at [samples] points. Boxes
  /// wholly beyond the curve are measured on that side. Used by the tests to
  /// assert the clearance a shape promises.
  double clearanceOf(
    CubicBezierCurve curve,
    Iterable<InkBox> boxes, {
    required bool above,
    int samples = 64,
    bool skipEnds = true,
  }) {
    var best = double.infinity;
    for (
      var i = skipEnds ? 1 : 0;
      i <= (skipEnds ? samples - 1 : samples);
      i++
    ) {
      final t = i / samples;
      final p = curve.pointAt(t);
      final o = _out(p.dy, above);
      final half = thicknessAt(t) / 2;
      for (final box in boxes) {
        if (box.right < p.dx || box.left > p.dx) continue;
        final (near, far) = _outRange(box, above);
        if (near >= o) {
          best = math.min(best, near - (o + half));
        } else {
          best = math.min(best, o - half - far);
        }
      }
    }
    return best;
  }
}

/// A slur being shaped, in outward units: ends at [o0]/[o3], control points
/// [a]/[b] beyond the chord at [f1]/[f2] of the span.
class _CurveState {
  final double x0;
  final double x3;
  double o0;
  double o3;
  double a;
  double b;
  final double f1;
  final double f2;

  _CurveState({
    required this.x0,
    required this.x3,
    required this.o0,
    required this.o3,
    required this.a,
    required this.b,
    required this.f1,
    required this.f2,
  });

  _CurveState copy() =>
      _CurveState(x0: x0, x3: x3, o0: o0, o3: o3, a: a, b: b, f1: f1, f2: f2);

  double get _o1 => o0 + (o3 - o0) * f1 + a;
  double get _o2 => o0 + (o3 - o0) * f2 + b;

  double xAt(double t) {
    final u = 1 - t;
    final x1 = x0 + (x3 - x0) * f1;
    final x2 = x0 + (x3 - x0) * f2;
    return u * u * u * x0 +
        3 * u * u * t * x1 +
        3 * u * t * t * x2 +
        t * t * t * x3;
  }

  double outAt(double t) {
    final u = 1 - t;
    return u * u * u * o0 +
        3 * u * u * t * _o1 +
        3 * u * t * t * _o2 +
        t * t * t * o3;
  }

  /// How much the curve at [t] moves per unit move of the start.
  double endWeight0(double t) {
    final u = 1 - t;
    return u * u * u + 3 * u * u * t * (1 - f1) + 3 * u * t * t * (1 - f2);
  }

  /// How much the curve at [t] moves per unit move of the end.
  double endWeight3(double t) {
    final u = 1 - t;
    return t * t * t + 3 * u * u * t * f1 + 3 * u * t * t * f2;
  }

  /// Keeps the control polygon convex, so the curve has no inflection.
  void keepConvex() {
    final minB = a * (1 - f2) / (1 - f1);
    final minA = b * f1 / f2;
    if (b < minB) b = minB;
    if (a < minA) a = minA;
  }

  CubicBezierCurve toCurve(bool above) {
    double y(double out) => above ? -out : out;
    return CubicBezierCurve(
      p0: Offset2D(x0, y(o0)),
      p1: Offset2D(x0 + (x3 - x0) * f1, y(_o1)),
      p2: Offset2D(x0 + (x3 - x0) * f2, y(_o2)),
      p3: Offset2D(x3, y(o3)),
    );
  }
}
