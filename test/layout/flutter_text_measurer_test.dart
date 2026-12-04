// LayoutEngine used to build its own TextPainter to measure lyrics and tempo
// text; it now asks a TextMeasurer, which is what lets the engine move to the
// pure-Dart core. The Flutter implementation must measure exactly what that
// painter measured, or every lyric and tempo reservation shifts.

import 'package:flutter/widgets.dart';
import 'package:flutter_notemus/src/layout/flutter_text_measurer.dart';
import 'package:flutter_notemus/src/rendering/text_font.dart';
import 'package:flutter_test/flutter_test.dart';

double _oldMeasure(
  String text,
  double fontSize,
  bool italic, {
  FontWeight? fontWeight,
  double? letterSpacing,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontSize: fontSize,
        fontStyle: italic ? FontStyle.italic : FontStyle.normal,
        fontWeight: fontWeight,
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

void main() {
  const measurer = FlutterTextMeasurer();

  test('same width as the TextPainter LayoutEngine used to build', () {
    for (final text in ['Al-', 'le-', 'lu-', 'ia', 'Allegro moderato', '']) {
      for (final size in [9.0, 15.6, 24.0]) {
        for (final italic in [false, true]) {
          expect(
            measurer.measureWidth(text, fontSize: size, italic: italic),
            _oldMeasure(text, size, italic),
          );
          expect(
            measurer.measureWidth(
              text,
              fontSize: size,
              italic: italic,
              fontWeight: 600,
              letterSpacing: 0.15,
            ),
            _oldMeasure(
              text,
              size,
              italic,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.15,
            ),
          );
        }
      }
    }
  });

  test('every CSS weight maps to its FontWeight; others are rejected', () {
    for (final weight in FontWeight.values) {
      expect(
        measurer.measureWidth('Wg', fontSize: 12, fontWeight: weight.value),
        _oldMeasure('Wg', 12, false, fontWeight: weight),
      );
    }
    expect(
      () => measurer.measureWidth('x', fontSize: 12, fontWeight: 650),
      throwsArgumentError,
    );
  });
}
