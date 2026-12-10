// Scores engraved on real pages: ScorePages, PagedScoreView with a
// pageFormat, PdfExporter.exportPages, explicit breaks and hidden staves.

import 'dart:convert';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_notemus/flutter_notemus.dart' as fn show Duration;

Note _n(String step, int octave, DurationType type) => Note(
  pitch: Pitch(step: step, octave: octave),
  duration: fn.Duration(type),
);

Measure _bar(int i, {required bool bass, bool rest = false}) => Measure()
  ..elements.addAll([
    if (i == 0) Clef(clefType: bass ? ClefType.bass : ClefType.treble),
    if (i == 0) TimeSignature(numerator: 4, denominator: 4),
    if (rest)
      Rest(duration: const fn.Duration(DurationType.whole))
    else
      for (var k = 0; k < 4; k++)
        _n(const ['C', 'E', 'G', 'B'][k], bass ? 3 : 5, DurationType.quarter),
  ]);

StaffGroup _piano(int bars) => StaffGroup(
  bracket: BracketType.brace,
  staves: [
    Staff(measures: [for (var i = 0; i < bars; i++) _bar(i, bass: false)]),
    Staff(measures: [for (var i = 0; i < bars; i++) _bar(i, bass: true)]),
  ],
);

int _pdfPageCount(Uint8List bytes) =>
    RegExp(r'/Type\s*/Page(?!s)').allMatches(latin1.decode(bytes)).length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SmuflMetadata metadata;
  setUpAll(() async {
    metadata = SmuflMetadata();
    await metadata.load();
  });

  ScorePages pagesOf(Score score, [PageFormat format = const PageFormat()]) =>
      ScorePages(score: score, metadata: metadata, format: format);

  group('ScorePages', () {
    test('an A4 page is 210 x 297 mm in points', () {
      final pages = pagesOf(Score(staffGroups: [_piano(4)]));
      expect(pages.pageSize.width, closeTo(595.28, 0.01));
      expect(pages.pageSize.height, closeTo(841.89, 0.01));
      expect(pages.staffSpace, closeTo(7.0 / 4 * 72 / 25.4, 1e-9));
    });

    test('Letter landscape and a rastral staff size', () {
      final pages = pagesOf(
        Score(staffGroups: [_piano(4)]),
        PageFormat(
          paper: PaperSize.letter,
          orientation: PageOrientation.landscape,
          staffSize: StaffSize.rastral(5),
        ),
      );
      expect(pages.pageSize.width, closeTo(11 * 72, 0.01));
      expect(pages.pageSize.height, closeTo(8.5 * 72, 0.01));
      expect(pages.staffSpace, closeTo(6.0 / 4 * 72 / 25.4, 1e-9));
    });

    test('every system lands on exactly one page, inside the margins', () {
      const format = PageFormat();
      final pages = pagesOf(Score(staffGroups: [_piano(80)]), format);
      expect(pages.pageCount, greaterThan(1));
      final mm = ScorePages.pointsPerMm;
      final bottom =
          pages.pageSize.height -
          (format.margins.bottom + format.footerHeightMm) * mm;
      var next = 0;
      for (final page in pages.plan.pages) {
        expect(page.firstSystem, next);
        next = page.endSystem;
        for (var k = 0; k < page.systemCount; k++) {
          final extent = pages.painter.systemExtent(page.firstSystem + k);
          final lineY =
              (format.margins.top + format.headerHeightMm) * mm +
              page.staffTops[k] * pages.staffSpace;
          expect(
            lineY + extent.staffSpan + extent.below,
            lessThanOrEqualTo(bottom + 0.01),
          );
        }
      }
      expect(next, pages.painter.systemCount);
      // Systems are as wide as the printable area, never wider.
      expect(
        pages.painter.contentWidth,
        lessThanOrEqualTo(format.contentWidthMm * mm + 0.5),
      );
    });

    test('the title block pushes the first system down', () {
      final plain = pagesOf(Score(staffGroups: [_piano(8)]));
      final titled = pagesOf(
        Score(
          title: 'Title',
          subtitle: 'Subtitle',
          composer: 'Composer',
          lyricist: 'Lyricist',
          staffGroups: [_piano(8)],
        ),
      );
      expect(plain.plan.pages.first.reserved, 0);
      expect(titled.plan.pages.first.reserved, greaterThan(10));
      expect(
        titled.plan.pages.first.staffTops.first,
        greaterThan(plain.plan.pages.first.staffTops.first + 10),
      );
      final noBlock = pagesOf(
        titled.score,
        const PageFormat(titleBlock: false),
      );
      expect(noBlock.plan.pages.first.reserved, 0);
    });

    test('explicit system and page breaks are honoured', () {
      final group = _piano(12);
      for (final staff in group.staves) {
        staff.measures[3].breakBefore = MeasureBreak.system;
        staff.measures[7].breakBefore = MeasureBreak.page;
      }
      final pages = pagesOf(Score(staffGroups: [group]));
      final starts = [for (final r in pages.painter.systemRanges) r.start];
      expect(starts, containsAll([0, 3, 7]));
      final system7 = pages.painter.systemOfMeasure(7)!;
      expect(pages.plan.pageOfSystem(system7)!.firstSystem, system7);
      expect(pages.pageCount, 2);
    });

    test('empty staves are hidden after the first system', () {
      // Three staves; the middle one rests from bar 4 on.
      const bars = 24;
      final flute = Staff(
        measures: [for (var i = 0; i < bars; i++) _bar(i, bass: false)],
      );
      final oboe = Staff(
        measures: [
          for (var i = 0; i < bars; i++) _bar(i, bass: false, rest: i >= 4),
        ],
      );
      final cello = Staff(
        measures: [for (var i = 0; i < bars; i++) _bar(i, bass: true)],
      );
      final score = Score(
        staffGroups: [
          StaffGroup(staves: [flute, oboe, cello]),
        ],
      );
      final shown = pagesOf(score);
      final hidden = pagesOf(score, const PageFormat(hideEmptyStaves: true));
      expect(hidden.painter.systemStaves(0), [0, 1, 2]);
      final later = hidden.painter.systemOfMeasure(bars - 1)!;
      expect(later, greaterThan(0));
      expect(hidden.painter.systemStaves(later), [0, 2]);
      expect(shown.painter.systemStaves(later), [0, 1, 2]);
      expect(
        hidden.painter.systemExtent(later).staffSpan,
        lessThan(shown.painter.systemExtent(later).staffSpan),
      );
    });

    test('a hidden staff is reported by its score-wide index on tap', () {
      const bars = 24;
      final score = Score(
        staffGroups: [
          StaffGroup(
            staves: [
              Staff(
                measures: [
                  for (var i = 0; i < bars; i++)
                    _bar(i, bass: false, rest: i >= 2),
                ],
              ),
              Staff(
                measures: [for (var i = 0; i < bars; i++) _bar(i, bass: true)],
              ),
            ],
          ),
        ],
      );
      final painter = pagesOf(
        score,
        const PageFormat(hideEmptyStaves: true),
      ).painter;
      final last = painter.systemCount - 1;
      expect(painter.systemStaves(last), [1]);
      // Inside the last system's first bar (a last system is not justified,
      // so the middle of the canvas can lie past its music): just right of
      // its first note, past the brace gutter.
      final firstNoteX = painter
          .alignedSystem(last)
          .expand((staff) => staff)
          .where((e) => e.element is Note)
          .map((e) => e.position.dx)
          .reduce((a, b) => a < b ? a : b);
      final tap = painter.measureTapAt(
        Offset(
          firstNoteX + painter.staffSpace * 2.2 + 2,
          painter.systemTopLineY(last) + 10,
        ),
      );
      expect(tap, isNotNull);
      expect(tap!.staffIndex, 1);
    });

    test('page numbers can skip the first page', () {
      final pages = pagesOf(
        Score(staffGroups: [_piano(80)]),
        const PageFormat(pageNumbering: PageNumbering.skipFirst),
      );
      expect(pages.format.showsNumberOn(0), isFalse);
      expect(pages.format.showsNumberOn(1), isTrue);
      expect(pages.pageNumberOf(1), 2);
    });

    test('PNG export per page has the page size times the ratio', () async {
      final pages = pagesOf(Score(staffGroups: [_piano(4)]));
      final png = await pages.toPng(0, pixelRatio: 2);
      // PNG signature, then IHDR width and height (big-endian).
      expect(png.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      final header = ByteData.sublistView(png, 16, 24);
      expect(header.getUint32(0), (pages.pageSize.width * 2).ceil());
      expect(header.getUint32(4), (pages.pageSize.height * 2).ceil());
    });
  });

  group('PdfExporter.exportPages', () {
    test('one PDF page per engraved page, at the paper size', () async {
      final score = Score(title: 'Pages', staffGroups: [_piano(80)]);
      final pages = pagesOf(score);
      final exporter = PdfExporter(
        score: score,
        metadata: metadata,
        quality: const PdfQualitySettings(dpi: 72),
      );
      final bytes = await exporter.exportPages();
      expect(exporter.warnings, isEmpty);
      expect(_pdfPageCount(bytes), pages.pageCount);
    }, timeout: const Timeout.factor(10));
  });

  group('PagedScoreView with a pageFormat', () {
    testWidgets('shows the engraved pages', (tester) async {
      final controller = PagedScoreController();
      final score = Score(staffGroups: [_piano(80)]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 850,
              child: PagedScoreView(
                score: score,
                controller: controller,
                pageFormat: const PageFormat(),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 100 && controller.pageCount == 0; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(controller.pageCount, pagesOf(score).pageCount);
      controller.dispose();
    });
  });
}
