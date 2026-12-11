// packages/notemus_core/lib/src/text/sfnt_text_measurer.dart
//
// The pure-Dart TextMeasurer: widths from the font files themselves (`cmap`,
// `hmtx`, GSUB ligatures and GPOS/`kern` kerning) through [TextShaper], so a
// server, a CLI or a Wasm module reserves the same room for lyrics and tempo
// marks as the Flutter renderer draws.

import '../layout/text_measurer.dart';
import 'text_fonts.dart';
import 'text_shaper.dart';

/// The text faces a score names, in order, ending in the generic `serif`:
/// the same chain package:flutter_notemus attaches to every string it draws
/// (`kMusicTextFontFallback`): Edwin, the face it ships, then the faces of
/// `engravingDefaults.textFontFamily` in the SMuFL reference metadata.
const List<String> kNotemusTextFamilies = <String>[
  'Edwin',
  'Academico',
  'Century Schoolbook',
  'serif',
];

/// A [TextMeasurer] that measures with real font files, in pure Dart.
///
/// ```dart
/// final fonts = TextFontCollection()
///   ..addBytes('Edwin', File('Edwin-Roman.otf').readAsBytesSync())
///   ..addBytes('Edwin', File('Edwin-Italic.otf').readAsBytesSync());
/// final engine = LayoutEngine(score, textMeasurer: SfntTextMeasurer(fonts));
/// ```
///
/// Strings are measured in the first registered family of [families], with
/// the later ones as per-character fallbacks; a weight and slant pick the
/// face as Flutter's engine picks it. When no family of the chain is
/// registered the measurer falls back to [fallback] (by default the
/// character-count estimate).
class SfntTextMeasurer implements TextMeasurer {
  /// The fonts measured with.
  final TextFontCollection fonts;

  /// The family chain strings are measured in.
  final List<String> families;

  /// What measures a string when no family of [families] is registered.
  final TextMeasurer fallback;

  /// How glyph advances scale; [AdvanceScaling.freeType] reproduces
  /// Flutter on Linux and Android.
  final AdvanceScaling advanceScaling;

  /// Creates a measurer over [fonts].
  SfntTextMeasurer(
    this.fonts, {
    this.families = kNotemusTextFamilies,
    this.fallback = const ApproximateTextMeasurer(),
    this.advanceScaling = AdvanceScaling.exact,
  });

  @override
  double measureWidth(
    String text, {
    required double fontSize,
    bool italic = false,
    int? fontWeight,
    double? letterSpacing,
  }) {
    final faces = fonts.resolve(
      families,
      weight: fontWeight ?? 400,
      italic: italic,
    );
    if (faces.isEmpty) {
      return fallback.measureWidth(
        text,
        fontSize: fontSize,
        italic: italic,
        fontWeight: fontWeight,
        letterSpacing: letterSpacing,
      );
    }
    return TextShaper.shape(
      text,
      faces,
      TextLayoutStyle(
        fontSize: fontSize,
        height: 1.0,
        letterSpacing: letterSpacing ?? 0,
        advanceScaling: advanceScaling,
      ),
    ).width;
  }
}
