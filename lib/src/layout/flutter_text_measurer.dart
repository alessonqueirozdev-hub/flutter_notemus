// lib/src/layout/flutter_text_measurer.dart
//
// The Flutter implementation of the core's TextMeasurer: a TextPainter set up
// the way LayoutEngine has always measured text (the package's text-font
// fallback chain, height 1.0, left to right), so the widths are unchanged.

import 'package:flutter/widgets.dart';
// ignore: implementation_imports
import 'package:notemus_core/src/layout/text_measurer.dart';

import '../rendering/text_font.dart';

// ignore: implementation_imports
export 'package:notemus_core/src/layout/text_measurer.dart';

/// [TextMeasurer] backed by a Flutter [TextPainter].
class FlutterTextMeasurer implements TextMeasurer {
  /// Creates the measurer. It holds no state.
  const FlutterTextMeasurer();

  @override
  double measureWidth(
    String text, {
    required double fontSize,
    bool italic = false,
    int? fontWeight,
    double? letterSpacing,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: fontSize,
          fontStyle: italic ? FontStyle.italic : FontStyle.normal,
          fontWeight: fontWeight == null ? null : _weight(fontWeight),
          letterSpacing: letterSpacing,
          height: 1.0,
        ).withMusicTextFallback(),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  static FontWeight _weight(int value) => FontWeight.values.firstWhere(
    (w) => w.value == value,
    orElse: () => throw ArgumentError.value(
      value,
      'fontWeight',
      'must be one of 100, 200, ..., 900',
    ),
  );
}
