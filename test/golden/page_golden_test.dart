@Tags(['golden'])
// Pixel goldens are NOT portable across platforms; see
// grand_staff_golden_test.dart. They run only on the platform they were
// recorded on.
library;

// Goldens for scores engraved on real pages (ScorePages): an A4 portrait
// page, a page of a multi-page score with its page number, and a first page
// with the full title block.
//
// Generate / refresh:  flutter test --update-goldens test/golden/page_golden_test.dart

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_notemus/flutter_notemus.dart' as fn show Duration;

import '_harness.dart';

Note _n(String step, int octave, DurationType type) => Note(
  pitch: Pitch(step: step, octave: octave),
  duration: fn.Duration(type),
);

/// A piano piece of [bars] bars: quavers over crotchets, a C-major figure.
StaffGroup _piano(int bars) {
  const steps = ['C', 'D', 'E', 'F', 'G', 'A', 'B'];
  return StaffGroup(
    bracket: BracketType.brace,
    staves: [
      Staff(
        measures: [
          for (var i = 0; i < bars; i++)
            Measure()
              ..elements.addAll([
                if (i == 0) Clef(clefType: ClefType.treble),
                if (i == 0) KeySignature(1),
                if (i == 0) TimeSignature(numerator: 4, denominator: 4),
                for (var k = 0; k < 8; k++)
                  _n(steps[(i + k) % 7], 5, DurationType.eighth),
              ]),
        ],
      ),
      Staff(
        measures: [
          for (var i = 0; i < bars; i++)
            Measure()
              ..elements.addAll([
                if (i == 0) Clef(clefType: ClefType.bass),
                if (i == 0) KeySignature(1),
                if (i == 0) TimeSignature(numerator: 4, denominator: 4),
                for (var k = 0; k < 4; k++)
                  _n(steps[(i * 3 + k) % 7], 3, DurationType.quarter),
              ]),
        ],
      ),
    ],
  );
}

void main() {
  setUpAll(loadNotemusFonts);

  Future<void> pumpPage(
    WidgetTester tester,
    ScorePages pages,
    int index,
  ) async {
    final size = pages.pageSize;
    await tester.binding.setSurfaceSize(
      Size(size.width.ceilToDouble(), size.height.ceilToDouble()),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: Colors.white,
          body: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: kGoldenBoundaryKey,
              child: CustomPaint(size: size, painter: _Page(pages, index)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('A4 portrait page', (tester) async {
    final pages = ScorePages(
      score: Score(staffGroups: [_piano(12)]),
      metadata: SmuflMetadata(),
    );
    expect(pages.pageCount, 1);
    await pumpPage(tester, pages, 0);
    await expectLater(
      find.byKey(kGoldenBoundaryKey),
      matchesGoldenFile('goldens/page_a4_portrait.png'),
    );
  });

  testWidgets('a multi-page score, page 2 with its number', (tester) async {
    final pages = ScorePages(
      score: Score(title: 'Study', staffGroups: [_piano(64)]),
      metadata: SmuflMetadata(),
      format: const PageFormat(
        pageNumbering: PageNumbering.skipFirst,
        staffSize: StaffSize.mm(6.5),
      ),
    );
    expect(pages.pageCount, greaterThan(1));
    await pumpPage(tester, pages, 1);
    await expectLater(
      find.byKey(kGoldenBoundaryKey),
      matchesGoldenFile('goldens/page_multipage_numbers.png'),
    );
  });

  testWidgets('first page with the title block', (tester) async {
    final pages = ScorePages(
      score: Score(
        title: 'Lied ohne Worte',
        subtitle: 'for piano',
        composer: 'A. Composer',
        lyricist: 'Words: A. Poet',
        copyright: 'CC0 — test score',
        staffGroups: [_piano(10)],
      ),
      metadata: SmuflMetadata(),
    );
    await pumpPage(tester, pages, 0);
    await expectLater(
      find.byKey(kGoldenBoundaryKey),
      matchesGoldenFile('goldens/page_title_block.png'),
    );
  });
}

class _Page extends CustomPainter {
  _Page(this.pages, this.index);
  final ScorePages pages;
  final int index;

  @override
  void paint(Canvas canvas, Size size) => pages.paintPage(canvas, index);

  @override
  bool shouldRepaint(covariant _Page old) => false;
}
