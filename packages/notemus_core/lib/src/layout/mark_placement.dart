// lib/src/layout/mark_placement.dart
//
// Vertical placement of the marks that float outside the staff — dynamics,
// hairpins, expression and tempo text, rehearsal marks, lyrics — against the
// ink the staff actually carries.
//
// The engraving rules are documented, with their sources, in
// `doc/engraving/placement.md`. In short (Gould, *Behind Bars*, ch. 2 and 5;
// Ross, *The Art of Music Engraving*):
//
// * a mark never enters the staff and keeps a minimum clearance from every
//   piece of ink it sits next to: noteheads, stems, beams, slurs and ties,
//   articulations, ledger lines, tuplet brackets;
// * dynamics and hairpins of one passage share a line, so a run of them does
//   not zigzag with the notes;
// * text above the staff is stacked outward in a fixed order — expression
//   text nearest the staff, then tempo, then rehearsal marks;
// * the lines of a lyric are horizontal across a system, below everything
//   else (or directly under the staff, by house style).
//
// Pure Dart: the Flutter renderers measure each mark's ink box and paint it at
// the offset this file returns.

import 'dart:math' as math;

import '../geometry/geometry.dart';

/// Which side of the staff a floating mark is placed on.
enum MarkSide { above, below }

/// What a floating mark is. The kind decides the stacking order.
enum MarkKind {
  /// A dynamic letter group (`p`, `sfz`) or a dynamic word (`cresc.`).
  dynamic,

  /// A crescendo or diminuendo hairpin.
  hairpin,

  /// Expression, instruction and other free text.
  text,

  /// A tempo indication, with or without its metronome mark.
  tempo,

  /// A boxed rehearsal mark.
  rehearsal,

  /// One syllable of a lyric.
  lyric,

  /// A chord symbol (with its chord diagram, when one is drawn). Above the
  /// expression text and below tempo and rehearsal marks; the symbols of a
  /// system share one baseline where the room allows.
  chordSymbol,
}

/// One mark to place: its ink box as it would be drawn with no offset, and,
/// after [MarkPlacer.place], the vertical offset [dy] to draw it with.
class FloatingMark {
  FloatingMark({
    required this.kind,
    required this.side,
    required this.box,
    this.alignable = true,
    this.ink,
    this.extender = false,
  });

  final MarkKind kind;
  final MarkSide side;

  /// Ink box at offset zero, in the staff's own coordinates (y down).
  final Rect2D box;

  /// Whether the mark may share a common line with its neighbours (dynamics
  /// and hairpins only). A mark the caller pinned can opt out.
  final bool alignable;

  /// The boxes the mark's ink really covers at offset zero, when they are
  /// much less than [box]: a hairpin is two thin lines, not the wedge they
  /// enclose. Null means [box] is the ink.
  ///
  /// The clearance (where the mark goes when there is room) is still measured
  /// on [box], and once placed the mark claims its whole [box] for the marks
  /// after it. Only when there is no clear place is the overlap counted on
  /// these boxes, so a hairpin can thread between the stems of two hands that
  /// leave no room for its whole wedge.
  final List<Rect2D>? ink;

  /// A hyphen or melisma (extender) line of a lyric: it moves with the
  /// syllables, and the line clears it wherever there is room for that; when
  /// there is not, only the syllables decide where the line goes.
  final bool extender;

  /// The vertical offset the mark is drawn with. Positive is down.
  double dy = 0.0;

  /// The horizontal offset the mark is drawn with: zero unless the mark had
  /// no clear place and sliding it by at most [MarkPlacementMetrics.maxNudge]
  /// found one.
  double dx = 0.0;

  /// [box] moved by [dx] and [dy].
  Rect2D get placed => Rect2D.fromLTRB(
    box.left + dx,
    box.top + dy,
    box.right + dx,
    box.bottom + dy,
  );

  /// [ink] (or [box]) moved by [dx] and [dy]: what the mark really draws.
  Iterable<Rect2D> get placedInk {
    final boxes = ink;
    if (boxes == null) return [placed];
    return [
      for (final b in boxes)
        Rect2D.fromLTRB(b.left + dx, b.top + dy, b.right + dx, b.bottom + dy),
    ];
  }
}

/// Highest and lowest ink per column of one staff in one system.
///
/// Columns are [resolution] wide from x = 0; ink left of 0 is folded into the
/// first column. Grows to the right as ink arrives.
class InkProfile {
  InkProfile({required this.resolution}) : assert(resolution > 0);

  /// Column width, in the same unit as the coordinates (pixels).
  final double resolution;

  final List<double> _top = <double>[];
  final List<double> _bottom = <double>[];

  /// Every vertical run of ink per column, as flat (top, bottom) pairs: the
  /// extremes above lose the holes, e.g. the free space between a staff and
  /// a slur hanging below it, which is where a mark with nowhere else to go
  /// can still sit clear.
  final List<List<double>> _spans = <List<double>>[];

  /// Whether any ink has been added.
  bool get isEmpty => _top.isEmpty;

  int _column(double x) {
    final c = (x / resolution).floor();
    return c < 0 ? 0 : c;
  }

  void _grow(int column) {
    while (_top.length <= column) {
      _top.add(double.infinity);
      _bottom.add(double.negativeInfinity);
      _spans.add(<double>[]);
    }
  }

  /// Adds the ink of [r].
  void add(Rect2D r) => addLTRB(r.left, r.top, r.right, r.bottom);

  /// Adds the ink of the rectangle [left]..[right] x [top]..[bottom].
  void addLTRB(double left, double top, double right, double bottom) {
    if (!(left.isFinite && right.isFinite && top.isFinite && bottom.isFinite)) {
      return;
    }
    if (right < left || bottom < top) return;
    final first = _column(left);
    // A box ending exactly on a column boundary does not reach into it.
    final last = math.max(first, _column(right - 1e-9));
    // Guard against a runaway box (a broken transform) allocating megabytes.
    if (last - first > 100000) return;
    _grow(last);
    for (var c = first; c <= last; c++) {
      if (top < _top[c]) _top[c] = top;
      if (bottom > _bottom[c]) _bottom[c] = bottom;
      _addSpan(_spans[c], top, bottom);
    }
  }

  /// Adds the run [top]..[bottom] to [spans], merged with every run it
  /// touches (a stroke recorded as a chain of small boxes stays one run).
  static void _addSpan(List<double> spans, double top, double bottom) {
    var t = top, b = bottom;
    var i = 0;
    while (i + 1 < spans.length) {
      if (t <= spans[i + 1] && b >= spans[i]) {
        if (spans[i] < t) t = spans[i];
        if (spans[i + 1] > b) b = spans[i + 1];
        spans.removeRange(i, i + 2);
      } else {
        i += 2;
      }
    }
    spans
      ..add(t)
      ..add(b);
  }

  /// How deep the band [top]..[bottom] overlaps the ink of the column holding
  /// [x], with the ink moved down by [shift]: the largest overlap with any
  /// one run of ink, 0 when the band is clear.
  double overlapAt(double x, double top, double bottom, {double shift = 0}) {
    final c = _column(x);
    if (c >= _spans.length) return 0.0;
    final spans = _spans[c];
    var out = 0.0;
    for (var i = 0; i + 1 < spans.length; i += 2) {
      final o =
          math.min(bottom, spans[i + 1] + shift) -
          math.max(top, spans[i] + shift);
      if (o > out) out = o;
    }
    return out;
  }

  /// Number of columns that have been reached so far (empty ones included).
  int get columnCount => _top.length;

  /// Highest ink (smallest y) of every column, infinity for an empty one:
  /// the top outline of the ink, for vertical spacing.
  List<double> get topContour => List.unmodifiable(_top);

  /// Lowest ink (largest y) of every column, negative infinity for an empty
  /// one: the bottom outline of the ink, for vertical spacing.
  List<double> get bottomContour => List.unmodifiable(_bottom);

  /// Lowest ink (largest y) of the column holding [x].
  double bottomAt(double x) {
    final c = _column(x);
    return c < _bottom.length ? _bottom[c] : double.negativeInfinity;
  }

  /// Highest ink (smallest y) of the column holding [x].
  double topAt(double x) {
    final c = _column(x);
    return c < _top.length ? _top[c] : double.infinity;
  }

  /// Lowest ink (largest y) between [left] and [right], or negative infinity
  /// when the columns are empty.
  double bottomIn(double left, double right) {
    var out = double.negativeInfinity;
    if (_bottom.isEmpty) return out;
    final first = _column(left);
    final last = math.min(_column(right - 1e-9), _bottom.length - 1);
    for (var c = first; c <= last; c++) {
      if (_bottom[c] > out) out = _bottom[c];
    }
    return out;
  }

  /// Highest ink (smallest y) between [left] and [right], or infinity when the
  /// columns are empty.
  double topIn(double left, double right) {
    var out = double.infinity;
    if (_top.isEmpty) return out;
    final first = _column(left);
    final last = math.min(_column(right - 1e-9), _top.length - 1);
    for (var c = first; c <= last; c++) {
      if (_top[c] < out) out = _top[c];
    }
    return out;
  }
}

/// Distances used by [MarkPlacer], in pixels.
class MarkPlacementMetrics {
  const MarkPlacementMetrics({
    required this.staffTop,
    required this.staffBottom,
    required this.dynamicPadding,
    required this.textPadding,
    required this.lyricPadding,
    required this.horizontalPadding,
    required this.alignmentGap,
    this.alignDynamics = true,
    this.lyricsBelowDynamics = true,
    this.maxNudge = 0.0,
    this.alignChordSymbols = true,
  });

  /// Whether the chord symbols above a staff share one baseline per system
  /// (the lead-sheet convention) where the room allows.
  final bool alignChordSymbols;

  /// How far a dynamic or a word with no clear place may slide sideways to
  /// find one (0 = never).
  final double maxNudge;

  /// Y of the top and bottom staff lines. No mark is placed inside them.
  final double staffTop;
  final double staffBottom;

  /// Minimum clear space between a dynamic or hairpin and other ink.
  final double dynamicPadding;

  /// Minimum clear space between text (tempo, expression, rehearsal) and other
  /// ink.
  final double textPadding;

  /// Minimum clear space above a lyric line.
  final double lyricPadding;

  /// Extra width checked on either side of a mark, so a mark does not end up
  /// touching a stem that is just beside it.
  final double horizontalPadding;

  /// Dynamics and hairpins closer than this (edge to edge) share one line.
  final double alignmentGap;

  /// Whether dynamics and hairpins are aligned on common lines.
  final bool alignDynamics;

  /// Whether the lyric lines go below the dynamics (true, Gould's default for
  /// the rare dynamic left below a sung staff) or directly under the staff.
  final bool lyricsBelowDynamics;
}

/// Places [FloatingMark]s against an [InkProfile].
///
/// Marks move AWAY from the staff: the offset at which a caller measured a
/// mark is its nearest position, so a score with nothing in the way keeps the
/// placement it always had. The one exception is a mark squeezed by the
/// neighbouring staff, which may come closer to its own staff as long as it
/// still clears that staff's ink.
class MarkPlacer {
  MarkPlacer(this.metrics);

  final MarkPlacementMetrics metrics;

  /// Sets [FloatingMark.dy] of every mark in [marks], adding each placed mark
  /// to [profile] as it goes so the next one clears it.
  ///
  /// [below] and [above] are the ink of the neighbouring staves of the same
  /// system (in their own coordinates, [belowOffset] / [aboveOffset] below or
  /// above this staff's). The gap between two staves is shared: a mark that
  /// cannot clear its own staff's ink without running into the next staff's
  /// is given the middle of what room there is, and a run of dynamics that
  /// cannot share a line without that is placed mark by mark.
  void place(
    List<FloatingMark> marks,
    InkProfile profile, {
    InkProfile? strokes,
    InkProfile? below,
    InkProfile? belowStrokes,
    double belowOffset = 0.0,
    InkProfile? above,
    InkProfile? aboveStrokes,
    double aboveOffset = 0.0,
  }) {
    if (marks.isEmpty) return;
    _strokes = strokes;
    _below = below;
    _belowStrokes = belowStrokes;
    _belowOffset = belowOffset;
    _above = above;
    _aboveStrokes = aboveStrokes;
    _aboveOffset = aboveOffset;

    final belowMarks = marks.where((m) => m.side == MarkSide.below).toList();
    final aboveMarks = marks.where((m) => m.side == MarkSide.above).toList();

    // Below the staff, from the staff outward.
    final belowDynamics = belowMarks
        .where((m) => m.kind == MarkKind.dynamic || m.kind == MarkKind.hairpin)
        .toList();
    final belowText = belowMarks
        .where(
          (m) =>
              m.kind == MarkKind.text ||
              m.kind == MarkKind.tempo ||
              m.kind == MarkKind.rehearsal ||
              m.kind == MarkKind.chordSymbol,
        )
        .toList();
    final lyrics = belowMarks.where((m) => m.kind == MarkKind.lyric).toList();

    final placedBelow = <FloatingMark>[];
    if (metrics.lyricsBelowDynamics) {
      _placeDynamics(belowDynamics, profile, MarkSide.below, placedBelow);
      _placeEach(belowText, profile, MarkSide.below, placedBelow);
      _placeLyrics(lyrics, profile, placedBelow);
    } else {
      _placeLyrics(lyrics, profile, placedBelow);
      _placeDynamics(belowDynamics, profile, MarkSide.below, placedBelow);
      _placeEach(belowText, profile, MarkSide.below, placedBelow);
    }

    // Above the staff, from the staff outward: dynamics (vocal staves), then
    // expression text, tempo, and the rehearsal mark outermost.
    final placedAbove = <FloatingMark>[];
    _placeDynamics(
      aboveMarks
          .where(
            (m) => m.kind == MarkKind.dynamic || m.kind == MarkKind.hairpin,
          )
          .toList(),
      profile,
      MarkSide.above,
      placedAbove,
    );
    for (final kind in const [
      MarkKind.text,
      MarkKind.lyric,
      MarkKind.chordSymbol,
      MarkKind.tempo,
      MarkKind.rehearsal,
    ]) {
      final ofKind = aboveMarks.where((m) => m.kind == kind).toList();
      if (kind == MarkKind.chordSymbol && metrics.alignChordSymbols) {
        _placeChordLine(ofKind, profile, placedAbove);
      } else {
        _placeEach(ofKind, profile, MarkSide.above, placedAbove);
      }
    }

    _resolveRemaining(placedBelow, MarkSide.below);
    _resolveRemaining(placedAbove, MarkSide.above);
  }

  double _padding(FloatingMark m) => switch (m.kind) {
    MarkKind.dynamic || MarkKind.hairpin => metrics.dynamicPadding,
    MarkKind.lyric => metrics.lyricPadding,
    _ => metrics.textPadding,
  };

  InkProfile? _strokes;
  InkProfile? _belowStrokes;
  InkProfile? _aboveStrokes;
  InkProfile? _below;
  double _belowOffset = 0.0;
  InkProfile? _above;
  double _aboveOffset = 0.0;

  /// The offsets [m] may take: [lo] is how far it must go out to clear this
  /// staff's ink (it may be closer to the staff than the nominal place), [hi]
  /// how far it may go before reaching the neighbouring staff. For a mark
  /// below the staff "out" is +y; above it, the values are negated so the
  /// same comparisons hold.
  ({double lo, double hi}) _range(
    FloatingMark m,
    InkProfile profile,
    MarkSide side,
  ) {
    final pad = _padding(m);
    final left = m.box.left - metrics.horizontalPadding;
    final right = m.box.right + metrics.horizontalPadding;
    if (side == MarkSide.below) {
      final ink = math.max(profile.bottomIn(left, right), metrics.staffBottom);
      final lo = ink + pad - m.box.top;
      var hi = double.infinity;
      final next = _below;
      if (next != null) {
        final limit =
            math.min(next.topIn(left, right), metrics.staffTop) + _belowOffset;
        hi = limit - pad - m.box.bottom;
      }
      return (lo: lo, hi: hi);
    }
    final ink = math.min(profile.topIn(left, right), metrics.staffTop);
    final lo = -(ink - pad - m.box.bottom);
    var hi = double.infinity;
    final previous = _above;
    if (previous != null) {
      final limit =
          math.max(previous.bottomIn(left, right), metrics.staffBottom) +
          _aboveOffset;
      hi = -(limit + pad - m.box.top);
    }
    return (lo: lo, hi: hi);
  }

  /// Outward distance for a mark with [range]: the nominal place when it is
  /// clear, further out when its own staff's ink is in the way, closer to the
  /// staff when the neighbouring staff's ink comes that far, and, when there
  /// is no clear place at all, the height that overlaps the least ink.
  double _choose(
    ({double lo, double hi}) range, {
    List<FloatingMark> marks = const [],
    InkProfile? profile,
    MarkSide side = MarkSide.below,
  }) {
    final out = math.max(0.0, range.lo);
    if (out <= range.hi) return out;
    if (range.lo <= range.hi) return range.hi;
    if (profile == null || marks.isEmpty) return (range.lo + range.hi) / 2;
    // No clear place. Search the gap for the offset that overlaps the fewest
    // columns of ink, on either staff (then the shallowest overlap): a mark
    // that grazes one low note beats one that sits in the middle of two.
    final step = profile.resolution;
    // From touching the staff (a hole between the staff and a slur hanging
    // under it may be clear) to just past this staff's ink.
    var from = range.hi - step * 2;
    for (final m in marks) {
      final touching = side == MarkSide.below
          ? metrics.staffBottom - m.box.top
          : m.box.bottom - metrics.staffTop;
      from = math.min(from, touching);
    }
    final to = range.lo + step * 2;
    var best = (range.lo + range.hi) / 2;
    var bestCost = double.infinity;
    for (var o = from; o <= to + 1e-9; o += step * 2) {
      var cost = 0.0;
      for (final m in marks) {
        cost += _overlap(
          m,
          _dy(side, o),
          profile,
          side,
          budget: bestCost - cost,
        );
        if (cost > bestCost) break;
      }
      final tie = (o - (range.lo + range.hi) / 2).abs() * 1e-6;
      if (cost + tie < bestCost) {
        bestCost = cost + tie;
        best = o;
      }
    }
    return best;
  }

  /// How badly [m] drawn at [dy] overlaps ink: one point per column where
  /// it overlaps this staff's ink or the neighbouring staff's (a tenth where
  /// it only enters the padding), plus a small share of the depth. (Counting runs of columns, i.e. objects hit, was
  /// measured too: it trades slur overlaps for stem overlaps and is worse
  /// overall on the engraving-bench corpus.)
  /// One column's cost: 1 (plus a share of the depth) where the band
  /// overlaps ink, a tenth where only its padding does, 0 where it is clear.
  /// Grazing the padding is cheap so that in a tight gap the mark may touch
  /// its neighbours rather than sit on them.
  static double _bandCost(
    InkProfile ink,
    double x,
    double top,
    double bottom,
    double pad,
    double shift,
  ) {
    final real = ink.overlapAt(x, top, bottom, shift: shift);
    if (real > 0) return 1 + real * 0.01;
    return ink.overlapAt(x, top - pad, bottom + pad, shift: shift) > 0
        ? 0.1
        : 0.0;
  }

  double _overlap(
    FloatingMark m,
    double dy,
    InkProfile profile,
    MarkSide side, {
    double budget = double.infinity,
  }) {
    final pad = _padding(m);
    final step = profile.resolution;
    final neighbour = side == MarkSide.below ? _below : _above;
    final shift = side == MarkSide.below ? _belowOffset : _aboveOffset;
    var cost = 0.0;
    // A mark measured by its lines (a hairpin) may enclose a stem or a
    // notehead, but a long stroke (a slur, a tie, a beam) crossing its wedge
    // counts as if the box were ink: the wedge reads as a shape, and a stroke
    // through it reads as a collision.
    if (m.ink != null) {
      final top = m.box.top + dy, bottom = m.box.bottom + dy;
      final own = _strokes;
      final next = side == MarkSide.below ? _belowStrokes : _aboveStrokes;
      if (own != null || next != null) {
        for (var x = m.box.left; x < m.box.right; x += step) {
          if (own != null) cost += _bandCost(own, x, top, bottom, 0.0, 0.0);
          if (next != null) {
            cost += _bandCost(next, x, top, bottom, 0.0, shift);
          }
          if (cost > budget) return cost;
        }
      }
    }
    for (final b in m.ink ?? [m.box]) {
      final top = b.top + dy, bottom = b.bottom + dy;
      for (
        var x = b.left - metrics.horizontalPadding;
        x < b.right + metrics.horizontalPadding;
        x += step
      ) {
        cost += _bandCost(profile, x, top, bottom, pad, 0.0);
        if (neighbour != null) {
          cost += _bandCost(neighbour, x, top, bottom, pad, shift);
        }
        // Already worse than the best place found: no need to finish.
        if (cost > budget) return cost;
      }
    }
    // Never into either staff.
    final top = m.box.top + dy, bottom = m.box.bottom + dy;
    if (side == MarkSide.below) {
      if (top < metrics.staffBottom) cost += 1000;
      if (_below != null && bottom > metrics.staffTop + _belowOffset) {
        cost += 1000;
      }
    } else {
      if (bottom > metrics.staffTop) cost += 1000;
      if (_above != null && top < metrics.staffBottom + _aboveOffset) {
        cost += 1000;
      }
    }
    return cost;
  }

  /// [m]'s offset, from an outward distance.
  static double _dy(MarkSide side, double out) =>
      side == MarkSide.below ? out : -out;

  /// The smallest outward offset that clears [profile] and the staff.
  double _need(FloatingMark m, InkProfile profile, MarkSide side) => _dy(
    side,
    _choose(_range(m, profile, side), marks: [m], profile: profile, side: side),
  );

  void _commit(FloatingMark m, InkProfile profile, List<FloatingMark> placed) {
    profile.add(m.placed);
    placed.add(m);
  }

  /// Dynamics and hairpins: one line per run of neighbouring marks.
  void _placeDynamics(
    List<FloatingMark> marks,
    InkProfile profile,
    MarkSide side,
    List<FloatingMark> placed,
  ) {
    if (marks.isEmpty) return;
    marks.sort((a, b) => a.box.left.compareTo(b.box.left));
    final ranges = <FloatingMark, ({double lo, double hi})>{};
    for (final m in marks) {
      final range = _range(m, profile, side);
      ranges[m] = range;
      m.dy = _dy(
        side,
        _choose(range, marks: [m], profile: profile, side: side),
      );
    }
    _ranges = ranges;
    if (metrics.alignDynamics) {
      var start = 0;
      var reach = marks.first.box.right;
      for (var i = 1; i <= marks.length; i++) {
        final breaks =
            i == marks.length ||
            !marks[i].alignable ||
            !marks[i - 1].alignable ||
            marks[i].box.left - reach > metrics.alignmentGap;
        if (breaks) {
          _alignRun(marks.sublist(start, i), side);
          start = i;
          if (i < marks.length) reach = marks[i].box.right;
        } else {
          reach = math.max(reach, marks[i].box.right);
        }
      }
    }
    for (final m in marks) {
      if (m.kind == MarkKind.dynamic && !_aligned.contains(m)) {
        _nudge(m, profile, side);
      }
      _commit(m, profile, placed);
    }
  }

  /// Last resort for a mark that still overlaps ink where it was placed:
  /// slide it sideways, by up to [MarkPlacementMetrics.maxNudge], to the
  /// nearest offset where it can be placed clear (or overlaps less).
  void _nudge(FloatingMark m, InkProfile profile, MarkSide side) {
    if (metrics.maxNudge <= 0) return;
    var bestCost = _overlap(m, m.dy, profile, side);
    // Only real overlap: grazing the padding is not worth leaving the note.
    if (bestCost < 1) return;
    final step = profile.resolution * 2;
    final n = (metrics.maxNudge / step).floor();
    for (var i = 1; i <= n; i++) {
      for (final sign in const [1, -1]) {
        final dx = sign * i * step;
        final probe = FloatingMark(
          kind: m.kind,
          side: m.side,
          box: Rect2D.fromLTRB(
            m.box.left + dx,
            m.box.top,
            m.box.right + dx,
            m.box.bottom,
          ),
        );
        final dy = _need(probe, profile, side);
        final cost = _overlap(probe, dy, profile, side);
        if (cost < bestCost - 1e-9) {
          bestCost = cost;
          m.dx = dx;
          m.dy = dy;
        }
      }
      if (bestCost == 0) return;
    }
  }

  /// Puts every mark of [run] on the line of the one that has to go furthest
  /// out. The caller measures every dynamic and hairpin on one nominal line,
  /// so a shared offset is a shared line: aligning on box centres instead
  /// would make a `p` (which descends) and an `f` (which ascends) zigzag.
  void _alignRun(List<FloatingMark> run, MarkSide side) {
    if (run.length < 2) return;
    var out = 0.0;
    for (final m in run) {
      out = math.max(out, side == MarkSide.below ? m.dy : -m.dy);
    }
    // Only when the shared line fits: a line that would push one of the marks
    // into the neighbouring staff is worse than a line that bends.
    for (final m in run) {
      final range = _ranges[m];
      if (range != null && out > range.hi + 1e-9) return;
    }
    for (final m in run) {
      m.dy = _dy(side, out);
    }
    _aligned.addAll(run);
  }

  Map<FloatingMark, ({double lo, double hi})> _ranges = const {};

  /// Marks that share a line with their neighbours: never nudged apart.
  final Set<FloatingMark> _aligned = Set.identity();

  /// Text: each mark on its own, in order, so later ones stack over earlier.
  void _placeEach(
    List<FloatingMark> marks,
    InkProfile profile,
    MarkSide side,
    List<FloatingMark> placed,
  ) {
    marks.sort((a, b) => a.box.left.compareTo(b.box.left));
    for (final m in marks) {
      m.dy = _need(m, profile, side);
      _nudge(m, profile, side);
      _commit(m, profile, placed);
    }
  }

  /// Chord symbols above the staff: one line for the whole system, as far
  /// out as the symbol that needs it most, so they read as a line (Gould:
  /// chord symbols are aligned). When that line would run into the staff
  /// above, each symbol is placed on its own instead.
  void _placeChordLine(
    List<FloatingMark> marks,
    InkProfile profile,
    List<FloatingMark> placed,
  ) {
    if (marks.isEmpty) return;
    marks.sort((a, b) => a.box.left.compareTo(b.box.left));
    var lo = 0.0;
    var hi = double.infinity;
    for (final m in marks) {
      final range = _range(m, profile, MarkSide.above);
      lo = math.max(lo, range.lo);
      hi = math.min(hi, range.hi);
    }
    if (lo > hi) {
      _placeEach(marks, profile, MarkSide.above, placed);
      return;
    }
    for (final m in marks) {
      m.dy = _dy(MarkSide.above, lo);
      _commit(m, profile, placed);
    }
  }

  /// Lyrics: one offset for every syllable of the system, so each verse stays
  /// a straight line.
  void _placeLyrics(
    List<FloatingMark> marks,
    InkProfile profile,
    List<FloatingMark> placed,
  ) {
    if (marks.isEmpty) return;
    // One range for the whole line: it must clear every syllable's ink and
    // stay above the staff below wherever a syllable is.
    var lo = double.negativeInfinity;
    var hi = double.infinity;
    for (final m in marks) {
      if (m.extender) continue;
      final range = _range(m, profile, MarkSide.below);
      lo = math.max(lo, range.lo);
      hi = math.min(hi, range.hi);
    }
    // The hyphens and melisma lines too, when the line still fits: an
    // extender under a low beam takes the whole line below the beam.
    var withLines = lo;
    var hiWithLines = hi;
    for (final m in marks) {
      if (!m.extender) continue;
      final range = _range(m, profile, MarkSide.below);
      withLines = math.max(withLines, range.lo);
      hiWithLines = math.min(hiWithLines, range.hi);
    }
    final syllables = [
      for (final m in marks)
        if (!m.extender) m,
    ];
    final dy = withLines.isFinite && math.max(0.0, withLines) <= hiWithLines
        ? math.max(0.0, withLines)
        : _choose(
            (lo: lo, hi: hi),
            marks: syllables.isEmpty ? marks : syllables,
            profile: profile,
            side: MarkSide.below,
          );
    for (final m in marks) {
      m.dy = dy;
    }
    for (final m in marks) {
      _commit(m, profile, placed);
    }
  }

  /// The final pass: overlaps left between the placed marks themselves (two
  /// marks of one aligned run that share an x, say) are resolved by moving
  /// the later mark outward. Lyrics never move here: their line is common to
  /// the whole system.
  void _resolveRemaining(List<FloatingMark> placed, MarkSide side) {
    for (var i = 1; i < placed.length; i++) {
      final m = placed[i];
      if (m.kind == MarkKind.lyric) continue;
      for (var pass = 0; pass < 8; pass++) {
        var moved = false;
        for (var j = 0; j < i; j++) {
          final o = placed[j];
          final a = m.placed;
          final b = o.placed;
          final pad = _padding(m) * 0.5;
          final overlapX = a.left < b.right && b.left < a.right;
          final overlapY = a.top < b.bottom + pad && b.top < a.bottom + pad;
          if (!overlapX || !overlapY) continue;
          if (side == MarkSide.below) {
            m.dy += b.bottom + pad - a.top;
          } else {
            m.dy -= a.bottom - (b.top - pad);
          }
          moved = true;
        }
        if (!moved) break;
      }
    }
  }
}
