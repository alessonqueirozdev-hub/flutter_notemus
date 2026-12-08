// The Flutter side of `notemus render --flutter` (packages/notemus_cli).
//
// The pure-Dart CLI cannot load dart:ui, so for PNG and PDF it runs this file
// with `flutter test`, which provides a headless engine, and passes the job as
// a JSON file named by the NOTEMUS_RENDER_REQUEST environment variable:
//
//   {
//     "input": "/abs/score.musicxml", "format": "musicXml",
//     "output": "/abs/out.png", "kind": "png" | "pdf",
//     "paper": "a4", "pages": [1, 2] | null, "pixelRatio": 2.0,
//     "textFont": "/abs/serif.ttf" | null,
//     "result": "/abs/result.json"
//   }
//
// It writes the pages and a result JSON:
// {"files": [...], "warnings": [...], "error": null}.
// Without the variable the test is skipped, so `flutter test tool/` stays
// green.
//
// Fonts: Bravura comes from assets/. `flutter test` has no system fonts, so
// text (titles, numbers, lyrics) needs a font file ("textFont"); without one
// it is drawn with the test font's boxes and a warning says so.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_test/flutter_test.dart';

const String _textFamily = 'NotemusRenderText';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requestPath = Platform.environment['NOTEMUS_RENDER_REQUEST'];

  test(
    'notemus render --flutter',
    () async {
      final request =
          jsonDecode(File(requestPath!).readAsStringSync())
              as Map<String, dynamic>;
      final result = <String, Object?>{
        'files': <String>[],
        'warnings': <String>[],
        'error': null,
      };
      final warnings = result['warnings']! as List<String>;
      try {
        await _render(request, result, warnings);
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

Future<void> _render(
  Map<String, dynamic> request,
  Map<String, Object?> result,
  List<String> warnings,
) async {
  await _loadFonts(request['textFont'] as String?, warnings);
  final metadata = SmuflMetadata();
  await metadata.load();

  final format = NotationFileFormat.values.byName(request['format'] as String);
  final score = NotationConverter.read(
    File(request['input'] as String).readAsBytesSync(),
    format,
    warnings: warnings,
  );
  final pageFormat = PageFormat(paper: _paper(request['paper'] as String?));
  final output = request['output'] as String;
  final files = result['files']! as List<String>;

  if (request['kind'] == 'pdf') {
    final exporter = PdfExporter(score: score, metadata: metadata);
    final bytes = await exporter.exportPages(format: pageFormat);
    warnings.addAll(exporter.warnings);
    File(output).writeAsBytesSync(bytes);
    files.add(output);
    return;
  }

  final pages = ScorePages(
    score: score,
    metadata: metadata,
    format: pageFormat,
  );
  final wanted = (request['pages'] as List?)?.cast<int>();
  final numbers = [
    for (var i = 1; i <= pages.pageCount; i++)
      if (wanted == null || wanted.contains(i)) i,
  ];
  final ratio = (request['pixelRatio'] as num?)?.toDouble() ?? 2.0;
  for (final number in numbers) {
    final png = await pages.toPng(number - 1, pixelRatio: ratio);
    final path = numbers.length == 1 ? output : _pagePath(output, number);
    File(path).writeAsBytesSync(png);
    files.add(path);
  }
  if (numbers.isEmpty) {
    warnings.add('No page to render (the score has ${pages.pageCount}).');
  }
}

String _pagePath(String output, int page) {
  final dot = output.lastIndexOf('.');
  final slash = output.lastIndexOf(RegExp(r'[/\\]'));
  if (dot <= slash) return '$output-$page';
  return '${output.substring(0, dot)}-$page${output.substring(dot)}';
}

PaperSize _paper(String? name) => switch (name?.toLowerCase()) {
  'a3' => PaperSize.a3,
  'a5' => PaperSize.a5,
  'b4' => PaperSize.b4,
  'letter' => PaperSize.letter,
  'legal' => PaperSize.legal,
  _ => PaperSize.a4,
};

Future<void> _loadFonts(String? textFont, List<String> warnings) async {
  final bravura = await File('assets/smufl/Bravura.otf').readAsBytes();
  for (final family in const ['packages/flutter_notemus/Bravura', 'Bravura']) {
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.view(bravura.buffer)))).load();
  }
  if (textFont == null) {
    warnings.add(
      'No text font was found, so text is drawn with the Flutter test font '
      '(boxes). Pass --text-font with a .ttf or .otf file.',
    );
    return;
  }
  final bytes = await File(textFont).readAsBytes();
  await (FontLoader(
        _textFamily,
      )..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer))))
      .load();
  MusicTextFont.use(_textFamily);
}
