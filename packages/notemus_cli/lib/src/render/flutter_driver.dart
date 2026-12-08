// `notemus render --flutter`: PNG and PDF through the Flutter SDK.
//
// The CLI stays pure Dart. This file only starts `flutter test` on the
// entry point tool/flutter_render/render_test.dart of a flutter_notemus
// checkout, which does the drawing with dart:ui, and reads back what it
// wrote. Nothing here imports Flutter.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../errors.dart';

/// The entry point, relative to the flutter_notemus checkout.
const String flutterRenderEntryPoint = 'tool/flutter_render/render_test.dart';

/// The first of [starts] (or a parent of one) that is a flutter_notemus
/// checkout with the render entry point, or null.
String? findFlutterRoot(Iterable<String> starts) {
  for (final start in starts) {
    var dir = p.normalize(p.absolute(start));
    while (true) {
      if (isFlutterRoot(dir)) return dir;
      final parent = p.dirname(dir);
      if (parent == dir) break;
      dir = parent;
    }
  }
  return null;
}

/// Whether [dir] is a flutter_notemus checkout with the render entry point.
bool isFlutterRoot(String dir) {
  final pubspec = File(p.join(dir, 'pubspec.yaml'));
  if (!pubspec.existsSync()) return false;
  if (!File(p.join(dir, flutterRenderEntryPoint)).existsSync()) return false;
  return RegExp(
    r'^name:\s*flutter_notemus\s*$',
    multiLine: true,
  ).hasMatch(pubspec.readAsStringSync());
}

/// Serif fonts commonly installed on each desktop system, tried in order
/// when no --text-font is given.
const List<String> commonTextFonts = [
  '/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf',
  '/usr/share/fonts/TTF/DejaVuSerif.ttf',
  '/usr/share/fonts/dejavu/DejaVuSerif.ttf',
  '/usr/share/fonts/truetype/liberation/LiberationSerif-Regular.ttf',
  '/System/Library/Fonts/Supplemental/Times New Roman.ttf',
  r'C:\Windows\Fonts\times.ttf',
];

/// The text font to use: [option], else `NOTEMUS_TEXT_FONT`, else the first
/// of [commonTextFonts] that exists, else null.
String? resolveTextFont(String? option) {
  final explicit = option ?? Platform.environment['NOTEMUS_TEXT_FONT'];
  if (explicit != null) {
    if (!File(explicit).existsSync()) {
      throw CliException(
        '$explicit: no such font file.',
        exitCode: ExitCode.noInput,
      );
    }
    return p.absolute(explicit);
  }
  for (final candidate in commonTextFonts) {
    if (File(candidate).existsSync()) return candidate;
  }
  return null;
}

/// The request tool/flutter_render/render_job.dart reads (`RenderJob`).
Map<String, Object?> renderRequest({
  required String input,
  required String format,
  required String output,
  required String kind,
  required String paper,
  required List<int>? pages,
  required double pixelRatio,
  required bool vector,
  required String? textFont,
  required String result,
}) => {
  'input': p.absolute(input),
  'format': format,
  'output': p.absolute(output),
  'kind': kind,
  'paper': paper,
  'pages': pages,
  'pixelRatio': pixelRatio,
  'vector': vector,
  'textFont': textFont,
  'result': result,
};

/// What the Flutter side wrote.
class FlutterRenderResult {
  FlutterRenderResult(this.files, this.warnings);

  final List<String> files;
  final List<String> warnings;
}

/// Renders [input] (a file in [format], a `NotationFileFormat` name) to
/// [output] as [kind] (`png` or `pdf`) by running `flutter test` in
/// [flutterRoot].
Future<FlutterRenderResult> renderWithFlutter({
  required String flutterRoot,
  required String input,
  required String format,
  required String output,
  required String kind,
  required String paper,
  required List<int>? pages,
  required double pixelRatio,
  bool vector = true,
  required String? textFont,
  void Function(String line)? log,
}) async {
  final work = Directory.systemTemp.createTempSync('notemus_render_');
  try {
    final requestFile = File(p.join(work.path, 'request.json'));
    final resultFile = File(p.join(work.path, 'result.json'));
    requestFile.writeAsStringSync(
      jsonEncode(
        renderRequest(
          input: input,
          format: format,
          output: output,
          kind: kind,
          paper: paper,
          pages: pages,
          pixelRatio: pixelRatio,
          vector: vector,
          textFont: textFont,
          result: resultFile.path,
        ),
      ),
    );
    final ProcessResult run;
    try {
      run = await Process.run(
        'flutter',
        ['test', flutterRenderEntryPoint, '--reporter', 'expanded'],
        workingDirectory: flutterRoot,
        environment: {'NOTEMUS_RENDER_REQUEST': requestFile.path},
        runInShell: Platform.isWindows,
      );
    } on ProcessException catch (e) {
      throw CliException(
        '--flutter needs the Flutter SDK, and `flutter` could not be started '
        '(${e.message}). Install Flutter and put it on PATH.',
        exitCode: ExitCode.unavailable,
      );
    }
    log?.call('${run.stdout}${run.stderr}');
    if (!resultFile.existsSync()) {
      final tail = '${run.stdout}\n${run.stderr}'
          .trim()
          .split('\n')
          .reversed
          .take(15)
          .toList()
          .reversed
          .join('\n');
      throw CliException(
        '`flutter test $flutterRenderEntryPoint` failed (exit ${run.exitCode}) '
        'in $flutterRoot:\n$tail',
        exitCode: ExitCode.software,
      );
    }
    final result =
        jsonDecode(resultFile.readAsStringSync()) as Map<String, dynamic>;
    final error = result['error'] as String?;
    if (error != null) {
      throw CliException('The Flutter renderer failed: $error');
    }
    return FlutterRenderResult(
      (result['files'] as List).cast<String>(),
      (result['warnings'] as List).cast<String>(),
    );
  } finally {
    work.deleteSync(recursive: true);
  }
}
