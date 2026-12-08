// The extension point of `notemus render`: one ScoreRenderer per output
// format. A renderer that is not built yet says so instead of pretending.

import 'dart:typed_data';

import 'package:notemus_core/notemus_core.dart';

/// What to draw and how big.
class RenderOptions {
  const RenderOptions({this.pages, this.pageFormat = 'a4', this.scale = 1.0});

  /// 1-based page numbers to draw; null draws every page.
  final List<int>? pages;

  /// Page size name, as `PageFormat` knows it (`a4`, `letter`).
  final String pageFormat;

  /// Size factor applied to the default staff size.
  final double scale;
}

/// One page of rendered output.
class RenderedPage {
  const RenderedPage(this.number, this.bytes);

  /// 1-based page number.
  final int number;

  final Uint8List bytes;
}

/// Draws a [Score] into one file format.
///
/// To add a format, implement this and add it to [Renderers.all]. A format
/// that writes one file per page ([multiPage] false, like SVG or PNG) gets
/// one [RenderedPage] per page and the CLI names the files; a format that
/// holds every page in one file (PDF) returns a single [RenderedPage].
abstract interface class ScoreRenderer {
  /// The format's name, as `--format` takes it (`svg`).
  String get name;

  /// File extensions, lower case, without the dot.
  List<String> get extensions;

  /// Whether one output file holds every page.
  bool get multiPage;

  /// Null when the renderer works in this build, else why it does not.
  String? get unavailableReason;

  /// Draws [score].
  Future<List<RenderedPage>> render(Score score, RenderOptions options);
}

/// A renderer that is not part of this build yet.
class UnavailableRenderer implements ScoreRenderer {
  const UnavailableRenderer({
    required this.name,
    required this.extensions,
    required this.unavailableReason,
    this.multiPage = false,
  });

  @override
  final String name;

  @override
  final List<String> extensions;

  @override
  final bool multiPage;

  @override
  final String unavailableReason;

  @override
  Future<List<RenderedPage>> render(Score score, RenderOptions options) =>
      throw UnsupportedError(unavailableReason);
}

/// Why SVG, PDF and PNG are not drawn by the pure-Dart CLI itself.
const String _needsFlutter =
    'This output is engraved by flutter_notemus, which measures and draws '
    'through dart:ui, so the pure-Dart CLI cannot draw it on its own. Run '
    'the same command with --flutter: it renders through the Flutter SDK '
    '(`flutter` on PATH and a flutter_notemus checkout; see '
    '`notemus help render`).';

/// The renderers `notemus render` knows.
abstract final class Renderers {
  /// Every renderer, available or not, in the order `--help` lists them.
  static final List<ScoreRenderer> all = <ScoreRenderer>[
    const UnavailableRenderer(
      name: 'svg',
      extensions: ['svg'],
      unavailableReason: _needsFlutter,
    ),
    const UnavailableRenderer(
      name: 'pdf',
      extensions: ['pdf'],
      multiPage: true,
      unavailableReason: _needsFlutter,
    ),
    const UnavailableRenderer(
      name: 'png',
      extensions: ['png'],
      unavailableReason: _needsFlutter,
    ),
  ];

  /// The renderer for a format name or a file extension, or null.
  static ScoreRenderer? forName(String nameOrExtension) {
    final key = nameOrExtension.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    for (final renderer in all) {
      if (renderer.name == key || renderer.extensions.contains(key)) {
        return renderer;
      }
    }
    return null;
  }
}
