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
