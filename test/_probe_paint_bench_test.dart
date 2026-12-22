// Temporary probe (not committed): on-screen paint time of the corpus.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_notemus/flutter_notemus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'golden/_harness.dart';
import 'golden/corpus.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadNotemusFonts);
  test('paint bench', () {
    final metadata = SmuflMetadata();
    final cases = [
      for (final c in corpus)
        () {
          final engine = LayoutEngine(
            c.build(),
            availableWidth: c.size.width,
            staffSpace: c.staffSpace,
            metadata: metadata,
          );
          return (c, engine, engine.layoutWithSignature());
        }(),
    ];
    int round() {
      final sw = Stopwatch()..start();
      for (final (c, engine, result) in cases) {
        final h = ScrollController(), v = ScrollController();
        final painter = MusicScorePainter(
          positionedElements: result.elements,
          positionedElementsSignature: result.signature,
          metadata: metadata,
          theme: const MusicScoreTheme(),
          staffSpace: c.staffSpace,
          layoutEngine: engine,
          viewportSize: c.size,
          horizontalController: h,
          verticalController: v,
        );
        for (var i = 0; i < 3; i++) {
          final recorder = ui.PictureRecorder();
          painter.paint(Canvas(recorder), c.size);
          recorder.endRecording().dispose();
        }
        h.dispose();
        v.dispose();
      }
      return sw.elapsedMicroseconds;
    }
    for (var i = 0; i < 3; i++) {
      round();
    }
    final times = [for (var i = 0; i < 15; i++) round()]..sort();
    // ignore: avoid_print
    print('PAINT ${Platform.environment['BENCH_LABEL']} min_us=${times.first} median_us=${times[times.length ~/ 2]}');
  });
}
