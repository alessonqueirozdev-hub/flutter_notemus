// The export menu, built from `NotationFileFormat`: every format the core
// can write is offered, so a format added to the enum shows up here with no
// change to the playground. The rendered outputs (PDF, PNG) follow.
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;

import 'playground_document.dart';

/// Outputs drawn from the engraving rather than written by a format
/// exporter: a new one is one more value here and one more case in
/// exports.dart.
enum RenderedExport { pdf, pdfVector, svg, png }

/// One entry of the export menu.
class ExportTarget {
  const ExportTarget.file(NotationFileFormat this.format) : rendered = null;
  const ExportTarget.rendered(RenderedExport this.rendered) : format = null;

  /// The file format, for a format export.
  final NotationFileFormat? format;

  /// The rendering, for a PDF or PNG export.
  final RenderedExport? rendered;

  /// A stable key, used by the tests and by keyboard users' screen readers.
  String get id => 'export-${format?.name ?? rendered!.name}';

  String get label {
    final format = this.format;
    if (format != null) return formatLabel(format);
    return switch (rendered!) {
      RenderedExport.pdf => 'PDF',
      RenderedExport.pdfVector => 'PDF (vector)',
      RenderedExport.svg => 'SVG',
      RenderedExport.png => 'PNG',
    };
  }

  String get extension {
    final format = this.format;
    if (format != null) return formatExtension(format);
    return switch (rendered!) {
      RenderedExport.pdf || RenderedExport.pdfVector => 'pdf',
      RenderedExport.svg => 'svg',
      RenderedExport.png => 'png',
    };
  }

  /// Whether this saves the page on screen rather than the whole score.
  bool get onePage =>
      rendered == RenderedExport.png || rendered == RenderedExport.svg;

  String get mimeType {
    final format = this.format;
    if (format != null) {
      return _mimeTypes[format.name] ?? 'application/octet-stream';
    }
    return switch (rendered!) {
      RenderedExport.pdf || RenderedExport.pdfVector => 'application/pdf',
      RenderedExport.svg => 'image/svg+xml',
      RenderedExport.png => 'image/png',
    };
  }

  String get description {
    final format = this.format;
    if (format != null) {
      return _descriptions[format.name] ??
          'Written by NotationConverter (.${formatExtension(format)}).';
    }
    return switch (rendered!) {
      RenderedExport.pdf => 'Every page as an image, at the paper size '
          'chosen in the page view.',
      RenderedExport.pdfVector => 'Every page as vector graphics with '
          'embedded fonts: sharp at any zoom, text selectable.',
      RenderedExport.svg => 'The page on screen in the page view (page 1 '
          'otherwise), as SVG with SMuFL glyphs and one group per element.',
      RenderedExport.png => 'The page on screen in the page view (page 1 '
          'otherwise), at twice the paper resolution.',
    };
  }
}

const Map<String, String> _mimeTypes = {
  'musicXml': 'application/vnd.recordare.musicxml+xml',
  'mxl': 'application/vnd.recordare.musicxml',
  'mei': 'application/mei+xml',
  'mscx': 'application/xml',
  'mscz': 'application/zip',
  'json': 'application/json',
  'abc': 'text/vnd.abc',
  'humdrum': 'text/plain',
  'midi': 'audio/midi',
  'guitarPro': 'application/zip',
  'lilyPond': 'text/x-lilypond',
};

const Map<String, String> _descriptions = {
  'musicXml': 'Uncompressed MusicXML 4, for every notation program.',
  'mxl': 'MusicXML in a zip archive.',
  'mei': 'MEI 5, for editions and Verovio.',
  'mscx': 'MuseScore 4, uncompressed.',
  'mscz': 'MuseScore 4, its own file format.',
  'json': "The library's own JSON model.",
  'abc': 'ABC 2.1 text.',
  'humdrum': 'Humdrum **kern, one spine per staff.',
  'midi': 'A Standard MIDI File of the playback.',
  'guitarPro': 'Guitar Pro 7/8 (.gp), tab and tuning.',
  'lilyPond': 'LilyPond 2.24, absolute pitches, ready to engrave.',
};

/// The export menu for a score: every writable format, then the renderings.
List<ExportTarget> scoreExportTargets() => [
      for (final format in NotationFileFormat.values)
        if (format.canWrite) ExportTarget.file(format),
      for (final rendered in RenderedExport.values)
        ExportTarget.rendered(rendered),
    ];

/// The export menu for a chant: chant has its own model, which only the
/// MIDI mapper reads.
List<ExportTarget> chantExportTargets() => [
      for (final format in NotationFileFormat.values)
        if (format.canWrite && format.name == 'midi') ExportTarget.file(format),
    ];
