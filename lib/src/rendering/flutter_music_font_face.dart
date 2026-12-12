// lib/src/rendering/flutter_music_font_face.dart
//
// The Flutter side of the core's MusicFontFace: glyphs measured by the
// engine itself (a one-glyph `TextPainter`, laid out as the painters lay it
// out), so a painter moved to the core places every glyph exactly where the
// Flutter painter did, on screen and in a recording.

import 'package:flutter/painting.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../smufl/smufl_glyph_metrics.dart';
import '../smufl/smufl_metadata_loader.dart';

/// A [core.MusicFontFace] over a loaded [SmuflMetadata].
class FlutterMusicFontFace implements core.MusicFontFace {
  /// Creates a face for [metadata].
  FlutterMusicFontFace(this.metadata);

  /// The metadata of the music font.
  final SmuflMetadata metadata;

  /// The faces already made, one per metadata (they hold the measurements).
  static final Expando<FlutterMusicFontFace> _faces = Expando();

  /// The face of [metadata], shared by every painter that draws with it.
  static FlutterMusicFontFace of(SmuflMetadata metadata) =>
      _faces[metadata] ??= FlutterMusicFontFace(metadata);

  final Map<(int, double), core.GlyphMeasure> _measures = {};

  @override
  String get fontFamily {
    final font = metadata.font;
    final package = font.fontPackage;
    return package == null || package.isEmpty
        ? font.fontFamily
        : 'packages/$package/${font.fontFamily}';
  }

  @override
  late final core.GlyphMetrics metrics = metadata.glyphMetrics;

  @override
  int? codepointOf(String glyphName) {
    final s = metadata.getCodepoint(glyphName);
    return s.isEmpty ? null : s.runes.first;
  }

  @override
  core.GlyphMeasure measure(int codepoint, double fontSize) =>
      _measures.putIfAbsent((codepoint, fontSize), () {
        final font = metadata.font;
        final painter = TextPainter(
          text: TextSpan(
            text: String.fromCharCode(codepoint),
            style: TextStyle(
              // Font independence: the family comes from the metadata, as in
              // GlyphRenderer.
              fontFamily: font.fontFamily,
              package: font.fontPackage,
              fontSize: fontSize,
              height: 1.0,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final lines = painter.computeLineMetrics();
        final measure = core.GlyphMeasure(
          width: painter.width,
          height: painter.height,
          alphabeticBaseline: lines.isNotEmpty
              ? lines.first.baseline
              : painter.computeDistanceToActualBaseline(
                  TextBaseline.alphabetic,
                ),
        );
        painter.dispose();
        return measure;
      });
}
