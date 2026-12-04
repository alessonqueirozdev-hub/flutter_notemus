// lib/src/layout/text_measurer.dart
//
// How the layout learns the width of a string (lyrics, tempo text) without
// Flutter's TextPainter. The layout asks; the host measures. In
// package:flutter_notemus the answer comes from a TextPainter configured
// exactly as the renderers draw text (FlutterTextMeasurer), so what the layout
// reserves is what gets drawn.

/// Measures the advance width of a single line of text.
abstract interface class TextMeasurer {
  /// The width, in logical pixels, of [text] laid out on one line in the
  /// package's text face at [fontSize], italic when [italic], with
  /// [fontWeight] (100-900, as in CSS; null for the face's regular weight)
  /// and [letterSpacing] (null for none), at a line height of 1.0.
  double measureWidth(
    String text, {
    required double fontSize,
    bool italic = false,
    int? fontWeight,
    double? letterSpacing,
  });
}

/// A [TextMeasurer] for hosts with no text engine (a server, a CLI, a Wasm
/// module): it ESTIMATES a width from the character count, at 0.5 em per
/// character plus the letter spacing, 10 % wider for weights of 600 and up.
///
/// It is an approximation, meant to keep lyrics and tempo marks from
/// colliding, not to match any font. Where real glyph widths are available,
/// pass a measurer that uses them; package:flutter_notemus does.
class ApproximateTextMeasurer implements TextMeasurer {
  /// Creates the estimator. It holds no state.
  const ApproximateTextMeasurer();

  @override
  double measureWidth(
    String text, {
    required double fontSize,
    bool italic = false,
    int? fontWeight,
    double? letterSpacing,
  }) {
    final characters = text.runes.length;
    final bold = (fontWeight ?? 400) >= 600 ? 1.1 : 1.0;
    return characters * (fontSize * 0.5 * bold + (letterSpacing ?? 0.0));
  }
}
