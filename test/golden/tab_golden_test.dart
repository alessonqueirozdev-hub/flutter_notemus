@Tags(['golden'])
// Pixel goldens are NOT portable across platforms; like the rest of the
// suite these are recorded on Windows (see .github/workflows/ci.yml).
library;

// Tablature goldens: tab staves through MusicScore, and notation above a
// linked tab staff through GrandStaff.
//
// Generate / refresh:  flutter test --update-goldens test/golden/tab_golden_test.dart

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;

import '_harness.dart';
import 'tab_corpus.dart';

void main() {
  setUpAll(loadNotemusFonts);

  for (final c in tabCorpus) {
    testWidgets('golden ${c.id} — ${c.title}', (tester) async {
      await tester.binding.setSurfaceSize(c.size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final theme = textFontAvailable
          ? const MusicScoreTheme(
              measureNumberTextStyle: TextStyle(fontFamily: kTextFontFamily),
              textStyle: TextStyle(fontFamily: kTextFontFamily),
            )
          : const MusicScoreTheme();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            backgroundColor: Colors.white,
            body: Center(
              child: RepaintBoundary(
                key: kGoldenBoundaryKey,
                child: Container(
                  width: c.size.width,
                  height: c.size.height,
                  color: Colors.white,
                  child: c.build(theme),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await expectLater(
        find.byKey(kGoldenBoundaryKey),
        matchesGoldenFile('goldens/${c.id}.png'),
      );
    });
  }
}
