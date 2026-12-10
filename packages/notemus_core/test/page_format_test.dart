import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

void main() {
  group('PageFormat', () {
    test('A4 portrait and landscape dimensions', () {
      const portrait = PageFormat();
      expect(portrait.widthMm, 210);
      expect(portrait.heightMm, 297);
      final landscape = portrait.copyWith(
        orientation: PageOrientation.landscape,
      );
      expect(landscape.widthMm, 297);
      expect(landscape.heightMm, 210);
    });

    test('custom sizes in inches and points', () {
      final letter = PaperSize.custom(8.5, 11, unit: PageUnit.inch);
      expect(letter.widthMm, closeTo(PaperSize.letter.widthMm, 1e-9));
      expect(letter.heightMm, closeTo(PaperSize.letter.heightMm, 1e-9));
      final points = PaperSize.custom(595.276, 841.89, unit: PageUnit.point);
      expect(points.widthMm, closeTo(210, 0.01));
      expect(points.heightMm, closeTo(297, 0.01));
    });

    test('content area and staff spaces', () {
      const format = PageFormat(
        margins: PageMargins.all(10),
        staffSize: StaffSize.mm(8),
        footerHeightMm: 7,
      );
      expect(format.contentWidthMm, 190);
      expect(format.contentHeightMm, 297 - 20 - 7);
      expect(format.staffSpaceMm, 2);
      expect(format.contentWidthSpaces, 95);
      // 72 points per inch.
      expect(format.staffSpaceAt(72 / 25.4), closeTo(2 * 72 / 25.4, 1e-12));
    });

    test('rastral sizes', () {
      expect(StaffSize.rastral(0).heightMm, 9.2);
      expect(StaffSize.rastral(3).heightMm, 7.0);
      expect(StaffSize.rastral(8).heightMm, 3.7);
      expect(() => StaffSize.rastral(9), throwsRangeError);
      expect(StaffSize.custom(0.25).heightMm, closeTo(6.35, 1e-9));
    });

    test('page numbers can skip the first page', () {
      const skip = PageFormat(pageNumbering: PageNumbering.skipFirst);
      expect(skip.showsNumberOn(0), isFalse);
      expect(skip.showsNumberOn(1), isTrue);
      const all = PageFormat(pageNumbering: PageNumbering.all);
      expect(all.showsNumberOn(0), isTrue);
      const none = PageFormat(pageNumbering: PageNumbering.none);
      expect(none.showsNumberOn(3), isFalse);
    });
  });

  group('PagePlanner', () {
    const format = PageFormat(systemGapSpaces: 8, maxSystemGapFactor: 3);
    List<SystemExtent> systems(int n, {Set<int> pageBreaks = const {}}) => [
      for (var i = 0; i < n; i++)
        SystemExtent(
          above: 3,
          staffSpan: 15,
          below: 2,
          pageBreakBefore: pageBreaks.contains(i),
        ),
    ];

    test('fills pages and keeps every system exactly once', () {
      final plan = PagePlanner.plan(systems(23), format, pageHeight: 100);
      var expected = 0;
      for (final page in plan.pages) {
        expect(page.firstSystem, expected);
        expected = page.endSystem;
        // 20-space systems with 8-space gaps: three fit in 100 (20*3+8*2),
        // four would need 104.
        expect(page.systemCount, lessThanOrEqualTo(3));
      }
      expect(expected, 23);
      expect(plan.pageCount, 8);
    });

    test('justifies full pages to the bottom of the music area', () {
      final plan = PagePlanner.plan(systems(8), format, pageHeight: 100);
      final page = plan.pages.first;
      expect(page.justified, isTrue);
      // Last system's bottom ink lands on the page bottom.
      final lastTop = page.staffTops.last;
      expect(lastTop + 15 + 2, closeTo(100, 1e-9));
    });

    test('caps the stretch and leaves sparse last pages at the top', () {
      final plan = PagePlanner.plan(systems(4), format, pageHeight: 100);
      final last = plan.pages.last;
      expect(last.systemCount, 1);
      expect(last.justified, isFalse);
      expect(last.staffTops.single, 3);

      // Two systems on a tall page: the gap stops growing at 3 x 8.
      final tall = PagePlanner.plan(systems(2), format, pageHeight: 1000);
      expect(tall.pages.single.justified, isFalse);
      final capped = PagePlanner.plan(
        systems(2),
        format.copyWith(justifyLastPageFill: 0),
        pageHeight: 1000,
      );
      final tops = capped.pages.single.staffTops;
      expect(tops[1] - tops[0] - 20, closeTo(24, 1e-9));
    });

    test('honours forced page breaks and the first-page reserve', () {
      final plan = PagePlanner.plan(
        systems(6, pageBreaks: {2}),
        format,
        pageHeight: 100,
        firstPageReserve: 30,
      );
      expect(plan.pages.first.systemCount, 2);
      expect(plan.pages.first.staffTops.first, 33);
      expect(plan.pages.first.justified, isFalse);
      expect(plan.pages[1].firstSystem, 2);
      expect(plan.pageOfSystem(5)!.index, 2);
    });

    test('a system taller than the page gets a page of its own', () {
      final plan = PagePlanner.plan(
        [
          const SystemExtent(above: 2, staffSpan: 10, below: 2),
          const SystemExtent(above: 2, staffSpan: 200, below: 2),
          const SystemExtent(above: 2, staffSpan: 10, below: 2),
        ],
        format,
        pageHeight: 100,
      );
      expect([for (final p in plan.pages) p.systemCount], [1, 1, 1]);
    });
  });
  group('PagePlanner with outlines', () {
    const format = PageFormat(systemGapSpaces: 8, maxSystemGapFactor: 3);
    // A system whose ink reaches 6 spaces above its top line at its first
    // columns only, and 6 below its bottom line at its last columns only.
    SystemExtent outlined() => SystemExtent(
      above: 6,
      staffSpan: 15,
      below: 6,
      topContour: [for (var c = 0; c < 40; c++) c < 4 ? 6.0 : 0.0],
      bottomContour: [for (var c = 0; c < 40; c++) c >= 36 ? 6.0 : 0.0],
    );

    test('boxes add up, outlines that do not face each other do not', () {
      final a = outlined(), b = outlined();
      const boxed = SystemExtent(above: 6, staffSpan: 15, below: 6);
      expect(PagePlanner.separation(boxed, boxed, 8), 6 + 8 + 6);
      // The low ink at the end of one system faces nothing at the start of
      // the next: only the farther reach of the two counts.
      expect(PagePlanner.separation(a, b, 8), 6 + 8);
    });

    test('outlines that face each other add up as boxes do', () {
      final a = SystemExtent(
        above: 0,
        staffSpan: 15,
        below: 5,
        bottomContour: [for (var c = 0; c < 40; c++) c == 20 ? 5.0 : 1.0],
      );
      final b = SystemExtent(
        above: 4,
        staffSpan: 15,
        below: 0,
        topContour: [for (var c = 0; c < 40; c++) c == 21 ? 4.0 : 0.0],
      );
      // Column 20 against column 21: within half a staff space.
      expect(PagePlanner.separation(a, b, 8), 5 + 4 + 8);
    });

    test('the plan stacks systems by their outlines', () {
      final boxed = PagePlanner.plan(
        [
          for (var i = 0; i < 3; i++)
            const SystemExtent(above: 6, staffSpan: 15, below: 6),
        ],
        format,
        pageHeight: 500,
      );
      final outlinedPlan = PagePlanner.plan(
        [for (var i = 0; i < 3; i++) outlined()],
        format,
        pageHeight: 500,
      );
      final boxTops = boxed.pages.single.staffTops;
      final outlineTops = outlinedPlan.pages.single.staffTops;
      expect(boxTops[1] - boxTops[0], 15 + 6 + 8 + 6);
      expect(outlineTops[1] - outlineTops[0], 15 + 6 + 8);
      expect(outlineTops[0], 6);
    });

    test('outlines fit more systems on a page, never fewer', () {
      final boxed = PagePlanner.plan(
        [
          for (var i = 0; i < 12; i++)
            const SystemExtent(above: 6, staffSpan: 15, below: 6),
        ],
        format,
        pageHeight: 150,
      );
      final outlinedPlan = PagePlanner.plan(
        [for (var i = 0; i < 12; i++) outlined()],
        format,
        pageHeight: 150,
      );
      expect(outlinedPlan.pageCount, lessThanOrEqualTo(boxed.pageCount));
      expect(
        outlinedPlan.pages.first.systemCount,
        greaterThan(boxed.pages.first.systemCount),
      );
    });
  });
}
