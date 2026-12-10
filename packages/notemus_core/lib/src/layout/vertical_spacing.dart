// lib/src/layout/vertical_spacing.dart
//
// How far apart the staves of a system, and the systems of a score, are
// drawn. The rules and their sources are in `doc/engraving/vertical-spacing.md`;
// in short (Gould, *Behind Bars*, "Layout"; Ross, *The Art of Music
// Engraving*):
//
// * the space between two staves is decided by what is printed in it: the
//   lowest ink of the upper staff (its notes, beams and slurs, and the marks
//   placed under it) has to clear the highest ink of the lower staff (and the
//   marks placed over it);
// * the comparison is made column by column, along a contour of the ink,
//   so one high note does not push a whole system apart where nothing else
//   comes near;
// * there is a least distance, closer within one instrument (a grand staff)
//   than between two instruments, and a system keeps one distance between two
//   staves all along its width;
// * systems are spaced the same way, bottom contour of one against the top
//   contour of the next.
//
// Pure Dart: the Flutter painter measures the contours and moves the staves.

import 'dart:math' as math;

/// The vertical spacing rules of a score: least distances and the clearance
/// kept between the ink of two staves, in staff spaces.
///
/// With [adaptive] on (the default), the distance between two staves (and
/// between two systems) is the least distance for that pair, grown until the
/// ink of the two clears by [staffPadding] ([systemPadding] between systems).
/// With it off ([VerticalSpacing.fixed]) every staff of every system is the
/// painter's fixed `staffGap` apart, as before this existed.
///
/// The least distances are measured between staff LINES: from the bottom line
/// of one staff to the top line of the next, so a staff space of clear room
/// means the same thing whatever the staves' size.
class VerticalSpacing {
  /// Adaptive spacing. The defaults reproduce the fixed distances used before
  /// (11 staff spaces from middle line to middle line, i.e. 7 of clear room
  /// between two staves, and 6 between systems), so music whose ink stays in
  /// that room is laid out exactly as before.
  const VerticalSpacing({
    this.grandStaffDistance = 7.0,
    this.groupDistance = 7.0,
    this.partDistance = 7.0,
    this.systemDistance = 6.0,
    this.staffPadding = 1.0,
    this.systemPadding = 1.5,
    this.horizontalPadding = 0.5,
  }) : adaptive = true,
       assert(grandStaffDistance >= 0),
       assert(groupDistance >= 0),
       assert(partDistance >= 0),
       assert(systemDistance >= 0),
       assert(staffPadding >= 0),
       assert(systemPadding >= 0),
       assert(horizontalPadding >= 0);

  /// Fixed spacing: every pair of staves the painter's `staffGap` apart and a
  /// fixed distance between systems, whatever the ink. The behaviour before
  /// adaptive spacing; kept for apps that rely on the old geometry.
  const VerticalSpacing.fixed()
    : adaptive = false,
      grandStaffDistance = 7.0,
      groupDistance = 7.0,
      partDistance = 7.0,
      systemDistance = 6.0,
      staffPadding = 1.0,
      systemPadding = 1.5,
      horizontalPadding = 0.5;

  /// Whether distances grow with the ink.
  final bool adaptive;

  /// Least clear room between the two staves of one braced instrument (a
  /// piano's hands, a harp), line to line.
  final double grandStaffDistance;

  /// Least clear room between two staves of one bracketed group that are not
  /// one instrument (the voices of a choir), line to line.
  final double groupDistance;

  /// Least clear room between the last staff of one group (part) and the
  /// first staff of the next, line to line.
  final double partDistance;

  /// Least clear room between the bottom line of a system and the top line of
  /// the next.
  final double systemDistance;

  /// Clear room kept between the lowest ink of a staff and the highest ink of
  /// the staff below it, marks included.
  final double staffPadding;

  /// Clear room kept between the lowest ink of a system and the highest ink
  /// of the next.
  final double systemPadding;

  /// How far to each side a column of ink is compared with the other staff's
  /// contour: two pieces of ink side by side but this close count as
  /// facing each other.
  final double horizontalPadding;

  /// A copy with the given fields replaced.
  VerticalSpacing copyWith({
    double? grandStaffDistance,
    double? groupDistance,
    double? partDistance,
    double? systemDistance,
    double? staffPadding,
    double? systemPadding,
    double? horizontalPadding,
  }) => adaptive
      ? VerticalSpacing(
          grandStaffDistance: grandStaffDistance ?? this.grandStaffDistance,
          groupDistance: groupDistance ?? this.groupDistance,
          partDistance: partDistance ?? this.partDistance,
          systemDistance: systemDistance ?? this.systemDistance,
          staffPadding: staffPadding ?? this.staffPadding,
          systemPadding: systemPadding ?? this.systemPadding,
          horizontalPadding: horizontalPadding ?? this.horizontalPadding,
        )
      : this;

  @override
  bool operator ==(Object other) =>
      other is VerticalSpacing &&
      other.adaptive == adaptive &&
      other.grandStaffDistance == grandStaffDistance &&
      other.groupDistance == groupDistance &&
      other.partDistance == partDistance &&
      other.systemDistance == systemDistance &&
      other.staffPadding == staffPadding &&
      other.systemPadding == systemPadding &&
      other.horizontalPadding == horizontalPadding;

  @override
  int get hashCode => Object.hash(
    adaptive,
    grandStaffDistance,
    groupDistance,
    partDistance,
    systemDistance,
    staffPadding,
    systemPadding,
    horizontalPadding,
  );

  @override
  String toString() => adaptive
      ? 'VerticalSpacing(grandStaff: $grandStaffDistance, group: '
            '$groupDistance, part: $partDistance, system: $systemDistance, '
            'padding: $staffPadding/$systemPadding)'
      : 'VerticalSpacing.fixed()';
}

/// The outline of a staff's (or a system's) ink seen from one side: per
/// column of [resolution] width from x = 0, how far the ink reaches.
///
/// A top contour holds, per column, the highest ink (smallest y); a bottom
/// contour the lowest (largest y). An empty column holds the staff's own
/// outer line, so it never counts as reaching further than the staff.
class VerticalContour {
  /// A contour of [values], one per column of [resolution] width.
  VerticalContour(this.values, {required this.resolution})
    : assert(resolution > 0);

  /// Column width, in the unit of the values.
  final double resolution;

  /// The reach of the ink per column.
  final List<double> values;

  /// The least distance, middle line to middle line (or any reference line
  /// to the same line), at which a staff whose ink has the bottom contour
  /// [upper] clears a staff below it whose ink has the top contour [lower]
  /// by [padding].
  ///
  /// Both contours are in their own staff's coordinates (y down). A column of
  /// [upper] is compared with every column of [lower] within [window]
  /// columns either side. Columns one contour has and the other has not are
  /// skipped. Returns negative infinity when no column is shared.
  static double clearance(
    VerticalContour upper,
    VerticalContour lower, {
    double padding = 0.0,
    int window = 0,
  }) {
    final a = upper.values, b = lower.values;
    final n = math.min(a.length, b.length);
    var out = double.negativeInfinity;
    for (var c = 0; c < n; c++) {
      final bottom = a[c];
      if (!bottom.isFinite) continue;
      var top = double.infinity;
      final from = math.max(0, c - window);
      final to = math.min(b.length - 1, c + window);
      for (var k = from; k <= to; k++) {
        if (b[k] < top) top = b[k];
      }
      if (!top.isFinite) continue;
      final need = bottom - top + padding;
      if (need > out) out = need;
    }
    return out;
  }

  /// The largest value, or negative infinity for an empty contour.
  double get max {
    var out = double.negativeInfinity;
    for (final v in values) {
      if (v > out) out = v;
    }
    return out;
  }

  /// The smallest value, or infinity for an empty contour.
  double get min {
    var out = double.infinity;
    for (final v in values) {
      if (v < out) out = v;
    }
    return out;
  }
}
