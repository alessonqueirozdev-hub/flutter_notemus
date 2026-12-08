// The rendering job behind `notemus render --flutter`, apart from its
// entry point (render_test.dart) so that test/tool/flutter_render_job_test.dart
// can run it in the Flutter suite.
//
// It needs a Flutter test binding (dart:ui), Bravura registered as a font,
// and SMuFL metadata loaded; [loadRenderFonts] does the first two.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;

/// The family a `--text-font` file is registered and embedded under.
const String renderTextFamily = 'NotemusRenderText';

/// What `notemus render --flutter` asks for (the request JSON, decoded).
class RenderJob {
  RenderJob({
    required this.input,
    required this.format,
    required this.output,
    required this.kind,
    this.paper,
    this.pages,
    this.pixelRatio = 2.0,
    this.vector = true,
    this.textFont,
  });

  factory RenderJob.fromJson(Map<String, dynamic> json) => RenderJob(
    input: json['input'] as String,
    format: json['format'] as String,
    output: json['output'] as String,
    kind: json['kind'] as String,
    paper: json['paper'] as String?,
    pages: (json['pages'] as List?)?.cast<int>(),
    pixelRatio: (json['pixelRatio'] as num?)?.toDouble() ?? 2.0,
    vector: json['vector'] as bool? ?? true,
    textFont: json['textFont'] as String?,
  );

  /// The score file and its `NotationFileFormat` name.
  final String input;
  final String format;

  /// Where to write. A multi-page SVG or PNG writes `out-1.svg`, `out-2.svg`.
  final String output;

  /// `svg`, `png` or `pdf`.
  final String kind;

  /// Paper name (`a4`, `letter`, ...); null for A4.
  final String? paper;

  /// 1-based pages to write (SVG and PNG); null for every page.
  final List<int>? pages;

  /// Pixels per point for PNG.
  final double pixelRatio;

  /// PDF only: vector pages (true) or one raster image per page.
  final bool vector;

  /// A .ttf/.otf for text, or null.
  final String? textFont;
}

/// Registers Bravura (from assets/, as `Bravura` and under the package) and
/// [textFont] as [renderTextFamily]. Returns the text font's bytes, or null
/// with a warning in [warnings] when there is none.
Future<Uint8List?> loadRenderFonts(
  String? textFont,
  List<String> warnings,
) async {
  final bravura = await File('assets/smufl/Bravura.otf').readAsBytes();
  for (final family in const ['packages/flutter_notemus/Bravura', 'Bravura']) {
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.view(bravura.buffer)))).load();
  }
  if (textFont == null) {
    MusicTextFont.reset();
    warnings.add(
      'No text font was found, so text is drawn with the Flutter test font '
      '(boxes). Pass --text-font with a .ttf or .otf file.',
    );
    return null;
  }
  final bytes = await File(textFont).readAsBytes();
  await (FontLoader(
    renderTextFamily,
  )..addFont(Future.value(ByteData.view(bytes.buffer)))).load();
  MusicTextFont.use(renderTextFamily);
  return bytes;
}

/// Runs [job]: reads the score, engraves it on pages and writes them.
/// Returns the files written; appends what had to be dropped to [warnings].
Future<List<String>> runRenderJob(RenderJob job, List<String> warnings) async {
  final textFontBytes = await loadRenderFonts(job.textFont, warnings);
  final textFonts = <String, Uint8List>{renderTextFamily: ?textFontBytes};
  final metadata = SmuflMetadata();
  if (metadata.isNotLoaded) await metadata.load();

  final score = NotationConverter.read(
    File(job.input).readAsBytesSync(),
    NotationFileFormat.values.byName(job.format),
    warnings: warnings,
  );
  final pageFormat = PageFormat(paper: renderPaper(job.paper));

  switch (job.kind) {
    case 'pdf':
      final exporter = PdfExporter(score: score, metadata: metadata);
      final bytes = await exporter.exportPages(
        format: pageFormat,
        vector: job.vector,
        textFonts: textFonts,
      );
      warnings.addAll(exporter.warnings);
      File(job.output).writeAsBytesSync(bytes);
      return [job.output];
    case 'svg':
      final svgs = await exportScorePagesToSvg(
        score,
        metadata: metadata,
        format: pageFormat,
        textFonts: textFonts,
      );
      return _writePages(
        job,
        svgs.length,
        warnings,
        (index) async => utf8.encode(svgs[index]),
      );
    case 'png':
      final pages = ScorePages(
        score: score,
        metadata: metadata,
        format: pageFormat,
      );
      return _writePages(
        job,
        pages.pageCount,
        warnings,
        (index) => pages.toPng(index, pixelRatio: job.pixelRatio),
      );
    default:
      throw ArgumentError.value(job.kind, 'kind', 'svg, png or pdf');
  }
}

Future<List<String>> _writePages(
  RenderJob job,
  int pageCount,
  List<String> warnings,
  Future<Uint8List> Function(int index) page,
) async {
  final numbers = [
    for (var i = 1; i <= pageCount; i++)
      if (job.pages == null || job.pages!.contains(i)) i,
  ];
  if (numbers.isEmpty) {
    warnings.add('No page to render (the score has $pageCount).');
  }
  final files = <String>[];
  for (final number in numbers) {
    final path = numbers.length == 1
        ? job.output
        : renderPagePath(job.output, number);
    File(path).writeAsBytesSync(await page(number - 1));
    files.add(path);
  }
  return files;
}

/// `out-2.svg` for page 2 of `out.svg`.
String renderPagePath(String output, int page) {
  final dot = output.lastIndexOf('.');
  final slash = output.lastIndexOf(RegExp(r'[/\\]'));
  if (dot <= slash) return '$output-$page';
  return '${output.substring(0, dot)}-$page${output.substring(dot)}';
}

/// The paper a `--page-format` name means; A4 for null or an unknown name.
PaperSize renderPaper(String? name) => switch (name?.toLowerCase()) {
  'a3' => PaperSize.a3,
  'a5' => PaperSize.a5,
  'b4' => PaperSize.b4,
  'letter' => PaperSize.letter,
  'legal' => PaperSize.legal,
  _ => PaperSize.a4,
};
