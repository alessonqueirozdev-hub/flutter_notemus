// The Flutter side of `notemus render --flutter` (packages/notemus_cli).
//
// The pure-Dart CLI cannot load dart:ui, so for SVG, PNG and PDF it runs this
// file with `flutter test`, which provides a headless engine, and passes the
// job as a JSON file named by the NOTEMUS_RENDER_REQUEST environment variable:
//
//   {
//     "input": "/abs/score.musicxml", "format": "musicXml",
//     "output": "/abs/out.svg", "kind": "svg" | "png" | "pdf",
//     "paper": "a4", "pages": [1, 2] | null, "pixelRatio": 2.0,
//     "vector": true, "textFont": "/abs/serif.ttf" | null,
//     "result": "/abs/result.json"
//   }
//
// It writes the pages and a result JSON:
// {"files": [...], "warnings": [...], "error": null}.
// Without the variable the test is skipped, so `flutter test tool/` stays
// green. The work itself is in render_job.dart, which
// test/tool/flutter_render_job_test.dart runs in the Flutter suite.
//
// Fonts: Bravura comes from assets/. `flutter test` has no system fonts, so
// text (titles, numbers, lyrics) needs a font file ("textFont"); without one
// it is drawn with the test font's boxes and a warning says so. SVG and the
// vector PDF embed that same font.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'render_job.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requestPath = Platform.environment['NOTEMUS_RENDER_REQUEST'];

  test(
    'notemus render --flutter',
    () async {
      final request =
          jsonDecode(File(requestPath!).readAsStringSync())
              as Map<String, dynamic>;
      final warnings = <String>[];
      final result = <String, Object?>{
        'files': <String>[],
        'warnings': warnings,
        'error': null,
      };
      try {
        result['files'] = await runRenderJob(
          RenderJob.fromJson(request),
          warnings,
        );
      } catch (error) {
        result['error'] = '$error';
      }
      File(request['result'] as String).writeAsStringSync(jsonEncode(result));
    },
    skip: requestPath == null
        ? 'Run through `notemus render --flutter` (NOTEMUS_RENDER_REQUEST).'
        : false,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
