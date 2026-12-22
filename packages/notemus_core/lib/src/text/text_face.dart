// packages/notemus_core/lib/src/text/text_face.dart
//
// Text as a score painter draws it (ADR-006, the painters' move): one line
// of text in one style, laid out by a TextFace into a TextRun that says how
// wide and tall it is, where its baseline falls and where every character
// starts. A painter places a run with NotationCanvas.drawTextRun.
//
// Two faces answer the same interface:
//
// * the Flutter engine's, in package:flutter_notemus, so the screen and a
//   recording of it stay exactly what they were;
// * [SfntTextFace], over [TextShaper] and a [TextFontCollection], for a
//   score rendered with no Flutter at all.

import 'dart:math' as math;

import 'text_fonts.dart';
import 'text_shaper.dart';

/// The style of a run of text.
class TextRunStyle {
  /// The family asked for first.
  final String fontFamily;

  /// The families tried, in order, for a character [fontFamily] lacks.
  final List<String> fontFallback;

  /// Font size in logical pixels.
  final double fontSize;

  /// CSS weight (400 regular, 700 bold).
  final int fontWeight;

  /// Italic.
  final bool italic;

  /// Extra space after every character.
  final double letterSpacing;

  /// Line height as a multiple of [fontSize], or null for the face's own.
  final double? height;

  /// Colour (ARGB).
  final int color;

  /// The platform style this one was read from, which a platform face may
  /// lay the run out with instead (in Flutter, the `TextStyle`, so that
  /// everything this class does not describe — decorations, shadows, font
  /// features — still reaches the screen). Pure-Dart faces ignore it.
  final Object? native;

  /// Creates a style.
  const TextRunStyle({
    required this.fontFamily,
    this.fontFallback = const [],
    required this.fontSize,
    this.fontWeight = 400,
    this.italic = false,
    this.letterSpacing = 0,
    this.height,
    this.color = 0xFF000000,
    this.native,
  });
}

/// What a run's line looks like beyond its size: the baseline, ascent and
/// descent of the line and every code unit's box.
typedef TextRunLine = ({
  double baseline,
  double ascent,
  double descent,
  List<double> charLeft,
  List<double> charRight,
});

/// One line of text laid out by a [TextFace], with its top-left corner at
/// the origin.
class TextRun {
  /// The text.
  final String text;

  /// Its style.
  final TextRunStyle style;

  /// Width of the line.
  final double width;

  /// Height of the line.
  final double height;

  /// What the face laid the run out with (in Flutter, the `TextPainter`), for
  /// a canvas of the same platform to paint as it is. Opaque to the core.
  final Object? handle;

  TextRunLine? _line;
  final TextRunLine Function()? _readLine;

  /// Creates a run.
  TextRun({
    required this.text,
    required this.style,
    required this.width,
    required this.height,
    required double baseline,
    required double ascent,
    required double descent,
    required List<double> charLeft,
    required List<double> charRight,
    this.handle,
  }) : _line = (
         baseline: baseline,
         ascent: ascent,
         descent: descent,
         charLeft: charLeft,
         charRight: charRight,
       ),
       _readLine = null;

  /// Creates a run whose line is read only when asked for: a canvas that
  /// paints [handle] as it is never needs it, a recording does.
  TextRun.deferred({
    required this.text,
    required this.style,
    required this.width,
    required this.height,
    required TextRunLine Function() line,
    this.handle,
  }) : _readLine = line;

  TextRunLine get _resolved => _line ??= _readLine!();

  /// Distance from the top of the line to the baseline, the line height
  /// already rounded (what a laid-out line's metrics report).
  double get baseline => _resolved.baseline;

  /// Ascent of the line above the baseline.
  double get ascent => _resolved.ascent;

  /// Descent of the line below the baseline.
  double get descent => _resolved.descent;

  /// Left edge of every UTF-16 code unit's box, from the line's left edge.
  List<double> get charLeft => _resolved.charLeft;

  /// Right edge of every UTF-16 code unit's box.
  List<double> get charRight => _resolved.charRight;
}

/// Lays out runs of text.
abstract interface class TextFace {
  /// Lays out [text] on one line in [style].
  TextRun layout(String text, TextRunStyle style);
}

/// A [TextFace] over font files, in pure Dart: [TextShaper] on the faces of
/// [fonts] the style's families resolve to.
class SfntTextFace implements TextFace {
  /// The fonts.
  final TextFontCollection fonts;

  /// How advances are scaled (see [AdvanceScaling]).
  final AdvanceScaling advanceScaling;

  /// Creates a face over [fonts].
  SfntTextFace(this.fonts, {this.advanceScaling = AdvanceScaling.exact});

  @override
  TextRun layout(String text, TextRunStyle style) {
    final faces = fonts.resolve(
      [style.fontFamily, ...style.fontFallback],
      weight: style.fontWeight,
      italic: style.italic,
    );
    if (faces.isEmpty) {
      throw StateError(
        'no font for ${[style.fontFamily, ...style.fontFallback]}',
      );
    }
    final shaped = TextShaper.shape(
      text,
      faces,
      TextLayoutStyle(
        fontSize: style.fontSize,
        height: style.height,
        letterSpacing: style.letterSpacing,
        advanceScaling: advanceScaling,
      ),
    );
    final left = shaped.charX;
    // A character's box ends where the next one starts, less the letter
    // spacing laid between them; the last one ends at the line's width.
    final right = [
      for (var i = 0; i < left.length; i++)
        i + 1 < left.length
            ? math.max(left[i], left[i + 1] - shaped.letterSpacing)
            : shaped.width - shaped.letterSpacing / 2,
    ];
    return TextRun(
      text: text,
      style: style,
      width: shaped.width,
      height: shaped.height,
      // The line's baseline, as a laid-out line reports it: the line height
      // is rounded to a whole pixel and the whole difference goes above the
      // baseline (measured on Flutter's engine: at 13.7 px and height 1.0,
      // 13.7 rounds to 14 and the baseline sits 0.3 px lower than
      // `ascent + leading / 2`).
      baseline:
          shaped.alphabeticBaseline +
          (shaped.height - (shaped.ascent + shaped.descent + shaped.leading)),
      ascent: shaped.ascent,
      descent: shaped.descent,
      charLeft: left,
      charRight: right,
    );
  }
}
