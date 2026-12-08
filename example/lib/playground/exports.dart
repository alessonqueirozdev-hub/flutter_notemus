// Running an export: the format writers, the PDF exporter and the page
// rasteriser. Loaded on demand (`deferred as exports`): the PDF library and
// the writers stay out of the first download.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;

import 'export_targets.dart';

/// The bytes of an export and what the exporter had to leave out.
class ExportOutput {
  const ExportOutput(this.bytes, this.warnings);

  final Uint8List bytes;
  final List<String> warnings;
}

/// Writes [score] as [target]. [pageFormat] and [page] are the page view's
/// paper and current page, for the PDF and PNG.
Future<ExportOutput> exportScore(
  ExportTarget target,
  Score score, {
  required PageFormat pageFormat,
  int page = 0,
}) async {
  final format = target.format;
  if (format != null) {
    final warnings = <String>[];
    final bytes = NotationConverter.write(score, format, warnings: warnings);
    return ExportOutput(bytes, warnings);
  }
  switch (target.rendered!) {
    case RenderedExport.pdf:
    case RenderedExport.pdfVector:
      final exporter = PdfExporter(score: score);
      final bytes = await exporter.exportPages(
        format: pageFormat,
        vector: target.rendered == RenderedExport.pdfVector,
      );
      return ExportOutput(bytes, List.of(exporter.warnings));
    case RenderedExport.svg:
      final svgPages = await exportScorePagesToSvg(score, format: pageFormat);
      final index = page.clamp(0, svgPages.length - 1);
      return ExportOutput(
        Uint8List.fromList(utf8.encode(svgPages[index])),
        const [],
      );
    case RenderedExport.png:
      final metadata = SmuflMetadata();
      await metadata.load();
      final pages = ScorePages(
        score: score,
        metadata: metadata,
        format: pageFormat,
      );
      final index = page.clamp(0, pages.pageCount - 1);
      final bytes = await pages.toPng(index, pixelRatio: 2);
      return ExportOutput(bytes, const []);
  }
}

/// Writes the chant [gabc] as [target] (MIDI only).
ExportOutput exportChant(ExportTarget target, String gabc) {
  final sequence = gabcToMidiSequence(gabc);
  return ExportOutput(MidiFileWriter.write(sequence), sequence.warnings);
}
