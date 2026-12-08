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
}

/// One mark to place: its ink box as it would be drawn with no offset, and,
/// after [MarkPlacer.place], the vertical offset [dy] to draw it with.
class FloatingMark {
  FloatingMark({
    required this.kind,
    required this.side,
    required this.box,
    this.alignable = true,
  });

  final MarkKind kind;
  final MarkSide side;

  /// Ink box at offset zero, in the staff's own coordinates (y down).
  final Rect2D box;

  /// Whether the mark may share a common line with its neighbours (dynamics
  /// and hairpins only). A mark the caller pinned can opt out.
  final bool alignable;

  /// The vertical offset the mark is drawn with. Positive is down.
  double dy = 0.0;

  /// [box] moved by [dy].
  Rect2D get placed =>
      Rect2D.fromLTRB(box.left, box.top + dy, box.right, box.bottom + dy);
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
    }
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
  });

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
/// Marks only ever move AWAY from the staff: the offset at which a caller
/// measured a mark is its nearest allowed position, so a score with nothing in
/// the way keeps the placement it always had.
class MarkPlacer {
  MarkPlacer(this.metrics);

  final MarkPlacementMetrics metrics;

  /// Sets [FloatingMark.dy] of every mark in [marks], adding each placed mark
  /// to [profile] as it goes so the next one clears it.
  void place(List<FloatingMark> marks, InkProfile profile) {
    if (marks.isEmpty) return;

    final below = marks.where((m) => m.side == MarkSide.below).toList();
    final above = marks.where((m) => m.side == MarkSide.above).toList();

    // Below the staff, from the staff outward.
    final belowDynamics = below
        .where((m) => m.kind == MarkKind.dynamic || m.kind == MarkKind.hairpin)
        .toList();
    final belowText = below
        .where(
          (m) =>
              m.kind == MarkKind.text ||
              m.kind == MarkKind.tempo ||
              m.kind == MarkKind.rehearsal,
        )
        .toList();
    final lyrics = below.where((m) => m.kind == MarkKind.lyric).toList();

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
      above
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
      MarkKind.tempo,
      MarkKind.rehearsal,
    ]) {
      _placeEach(
        above.where((m) => m.kind == kind).toList(),
        profile,
        MarkSide.above,
        placedAbove,
      );
    }

    _resolveRemaining(placedBelow, MarkSide.below);
    _resolveRemaining(placedAbove, MarkSide.above);
  }

  double _padding(FloatingMark m) => switch (m.kind) {
    MarkKind.dynamic || MarkKind.hairpin => metrics.dynamicPadding,
    MarkKind.lyric => metrics.lyricPadding,
    _ => metrics.textPadding,
  };

  /// The smallest outward offset that clears [profile] and the staff.
  double _need(FloatingMark m, InkProfile profile, MarkSide side) {
    final pad = _padding(m);
    final left = m.box.left - metrics.horizontalPadding;
    final right = m.box.right + metrics.horizontalPadding;
    if (side == MarkSide.below) {
      final ink = math.max(profile.bottomIn(left, right), metrics.staffBottom);
      final dy = ink + pad - m.box.top;
      return dy > 0 ? dy : 0.0;
    }
    final ink = math.min(profile.topIn(left, right), metrics.staffTop);
    final dy = ink - pad - m.box.bottom;
    return dy < 0 ? dy : 0.0;
  }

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
    for (final m in marks) {
      m.dy = _need(m, profile, side);
    }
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
      _commit(m, profile, placed);
    }
  }

  /// Puts every mark of [run] on the line of the one that has to go furthest
  /// out. The caller measures every dynamic and hairpin on one nominal line,
  /// so a shared offset is a shared line: aligning on box centres instead
  /// would make a `p` (which descends) and an `f` (which ascends) zigzag.
  void _alignRun(List<FloatingMark> run, MarkSide side) {
    if (run.length < 2) return;
    var dy = run.first.dy;
    for (final m in run) {
      dy = side == MarkSide.below ? math.max(dy, m.dy) : math.min(dy, m.dy);
    }
    for (final m in run) {
      m.dy = dy;
    }
  }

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
    var dy = 0.0;
    for (final m in marks) {
      dy = math.max(dy, _need(m, profile, MarkSide.below));
    }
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
