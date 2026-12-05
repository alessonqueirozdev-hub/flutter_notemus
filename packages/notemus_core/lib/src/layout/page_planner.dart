// lib/src/layout/page_planner.dart
//
// Distributes laid-out systems onto pages of a [PageFormat] and justifies
// them vertically. Pure geometry in staff spaces: the caller measures each
// system (how far its ink reaches above its top staff line and below its
// bottom one) and draws the result.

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
  }) : assert(above >= 0 && staffSpan >= 0 && below >= 0);

  /// Ink above the top staff line.
  final double above;

  /// Top line of the first staff to bottom line of the last.
  final double staffSpan;

  /// Ink below the bottom staff line.
  final double below;

  /// Whether this system must start a new page (MusicXML
  /// `<print new-page="yes">`, MEI `<pb/>`).
  final bool pageBreakBefore;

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
      var count = 1;
      while (first + count < systems.length) {
        final next = systems[first + count];
        if (next.pageBreakBefore) break;
        if (used + gap + next.height > height) break;
        used += gap + next.height;
        count++;
      }
      final isLast = first + count >= systems.length;
      final forcedNext =
          !isLast && systems[first + count].pageBreakBefore;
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
      var y = reserve;
      for (var i = 0; i < count; i++) {
        final system = systems[first + i];
        if (i > 0) y += gap + extra;
        tops.add(y + system.above);
        y += system.height;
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
