// lib/src/layout/page_planner.dart
//
// Distributes laid-out systems onto pages of a [PageFormat] and justifies
// them vertically. Pure geometry in staff spaces: the caller measures each
// system (how far its ink reaches above its top staff line and below its
// bottom one) and draws the result.

import 'dart:math' as math;

import 'page_format.dart';

/// How tall one system is, in staff spaces.
class SystemExtent {
  /// A system whose ink reaches [above] spaces over its top staff line and
  /// [below] spaces under its bottom staff line, with [staffSpan] spaces from
  /// the top line of its first staff to the bottom line of its last.
  const SystemExtent({
    required this.above,
    required this.staffSpan,
    required this.below,
    this.pageBreakBefore = false,
    this.topContour,
    this.bottomContour,
    this.contourResolution = 0.25,
  }) : assert(above >= 0 && staffSpan >= 0 && below >= 0),
       assert(contourResolution > 0);

  /// Ink above the top staff line.
  final double above;

  /// Top line of the first staff to bottom line of the last.
  final double staffSpan;

  /// Ink below the bottom staff line.
  final double below;

  /// Whether this system must start a new page (MusicXML
  /// `<print new-page="yes">`, MEI `<pb/>`).
  final bool pageBreakBefore;

  /// How far the ink reaches above the top staff line, per column of
  /// [contourResolution] staff spaces from the left edge of the music (0
  /// where nothing reaches above the line). Null when only the box is known.
  ///
  /// With the [bottomContour] of the system before it, the planner spaces two
  /// systems by their facing outlines instead of their boxes: a high note at
  /// one end of a system and a low one at the other end of the next do not
  /// add up.
  final List<double>? topContour;

  /// How far the ink reaches below the bottom staff line, per column (see
  /// [topContour]).
  final List<double>? bottomContour;

  /// Width of one contour column, in staff spaces.
  final double contourResolution;

  /// Total height.
  double get height => above + staffSpan + below;
}

/// One page of a [PagePlan].
class PlannedPage {
  /// A page holding systems [firstSystem] .. [firstSystem] + [systemCount]
  /// - 1, whose top staff lines are at [staffTops].
  const PlannedPage({
    required this.index,
    required this.firstSystem,
    required this.systemCount,
    required this.staffTops,
    required this.reserved,
    required this.justified,
  });

  /// 0-based page index.
  final int index;

  /// Index of the first system on the page.
  final int firstSystem;

  /// Number of systems on the page.
  final int systemCount;

  /// For each system on the page, the y of its top staff line, in staff
  /// spaces from the top of the page's music area.
  final List<double> staffTops;

  /// Space reserved at the top of the music area before the first system
  /// (the title block on the first page), in staff spaces.
  final double reserved;

  /// Whether the gaps between systems were stretched to fill the page.
  final bool justified;

  /// Index one past the last system on the page.
  int get endSystem => firstSystem + systemCount;
}

/// Systems distributed onto pages.
class PagePlan {
  /// A plan of [pages].
  const PagePlan(this.pages);

  /// The pages, in order.
  final List<PlannedPage> pages;

  /// Number of pages.
  int get pageCount => pages.length;

  /// The page holding system [systemIndex], or null when there is none.
  PlannedPage? pageOfSystem(int systemIndex) {
    for (final page in pages) {
      if (systemIndex >= page.firstSystem && systemIndex < page.endSystem) {
        return page;
      }
    }
    return null;
  }
}

/// Fills pages with systems and spreads them vertically.
///
/// Systems go onto a page while they fit (a system taller than a whole page
/// gets a page of its own), a forced page break always starts a new page, and
/// on every full page the gaps between systems grow evenly until the last
/// system reaches the bottom of the music area, up to
/// [PageFormat.maxSystemGapFactor] times the least gap. The last page is
/// justified only when it is already [PageFormat.justifyLastPageFill] full.
abstract final class PagePlanner {
  /// Bottom staff line of [upper] to top staff line of [lower], in staff
  /// spaces, when the two are stacked with [gap] of clear room between
  /// their ink: between their boxes, or, when both outlines are known,
  /// between the outlines (compared column by column, half a staff space to
  /// either side), which is never more.
  static double separation(SystemExtent upper, SystemExtent lower, double gap) {
    final box = upper.below + gap + lower.above;
    final below = upper.bottomContour, above = lower.topContour;
    if (below == null || above == null) return box;
    final window = (0.5 / lower.contourResolution).ceil();
    var worst = 0.0;
    for (var c = 0; c < below.length; c++) {
      var reach = 0.0;
      final to = math.min(above.length - 1, c + window);
      for (var k = math.max(0, c - window); k <= to; k++) {
        if (above[k] > reach) reach = above[k];
      }
      final need = below[c] + reach;
      if (need > worst) worst = need;
    }
    for (final reach in above) {
      if (reach > worst) worst = reach;
    }
    return math.min(box, worst + gap);
  }

  /// Plans [systems] onto pages of [format].
  ///
  /// [firstPageReserve] is room kept free at the top of the first page (the
  /// title block), in staff spaces. Heights come from
  /// [PageFormat.contentHeightSpaces] unless [pageHeight] (staff spaces)
  /// overrides it.
  static PagePlan plan(
    List<SystemExtent> systems,
    PageFormat format, {
    double firstPageReserve = 0.0,
    double? pageHeight,
  }) {
    final height = pageHeight ?? format.contentHeightSpaces;
    final gap = format.systemGapSpaces;
    final pages = <PlannedPage>[];
    var first = 0;
    while (first < systems.length) {
      final reserve = pages.isEmpty ? firstPageReserve : 0.0;
      var used = reserve + systems[first].height;
      // Bottom staff line of the last system placed so far.
      var lastLine = reserve + systems[first].above + systems[first].staffSpan;
      final steps = <double>[];
      var count = 1;
      while (first + count < systems.length) {
        final previous = systems[first + count - 1];
        final next = systems[first + count];
        if (next.pageBreakBefore) break;
        final step = separation(previous, next, gap);
        final nextLine = lastLine + step + next.staffSpan;
        final nextUsed = math.max(used, nextLine + next.below);
        if (nextUsed > height) break;
        used = nextUsed;
        lastLine = nextLine;
        steps.add(step);
        count++;
      }
      final isLast = first + count >= systems.length;
      final forcedNext = !isLast && systems[first + count].pageBreakBefore;
      final free = height - used;
      var extra = 0.0;
      final full = !isLast || used >= height * format.justifyLastPageFill;
      // A page that ends on a forced break is not full: its systems stay at
      // the top like the last page's.
      if (count > 1 && free > 0 && full && !forcedNext) {
        extra = free / (count - 1);
        final cap = gap * (format.maxSystemGapFactor - 1.0);
        if (extra > cap) extra = cap;
      }
      final tops = <double>[];
      var y = reserve + systems[first].above;
      for (var i = 0; i < count; i++) {
        final system = systems[first + i];
        if (i > 0) y += steps[i - 1] + extra;
        tops.add(y);
        y += system.staffSpan;
      }
      pages.add(
        PlannedPage(
          index: pages.length,
          firstSystem: first,
          systemCount: count,
          staffTops: tops,
          reserved: reserve,
          justified: extra > 0,
        ),
      );
      first += count;
    }
    return PagePlan(pages);
  }
}
