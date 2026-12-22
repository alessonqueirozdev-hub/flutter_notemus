// lib/src/rendering/flutter_text_face.dart
//
// The Flutter side of the core's TextFace: runs laid out by the engine
// itself (a `TextPainter`), with every character's box read back exactly as
// a recorder reads a painted `TextPainter`, so a painter moved to the core
// draws text where the Flutter painter did, on screen and in a recording.

import 'package:flutter/painting.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import 'text_font.dart';

/// The core style of a Flutter [style]: its family, fallback, size, weight,
/// slant, letter spacing, line height and colour as a recorder reads them,
/// with [style] itself carried as [core.TextRunStyle.native] so a Flutter
/// face lays the run out with all of it.
core.TextRunStyle textRunStyleOf(TextStyle style, {double textScale = 1.0}) =>
    core.TextRunStyle(
      fontFamily: style.fontFamily ?? '',
      fontFallback: style.fontFamilyFallback ?? const [],
      fontSize: (style.fontSize ?? 14.0) * textScale,
      fontWeight: style.fontWeight?.value ?? 400,
      italic: style.fontStyle == FontStyle.italic,
      letterSpacing: style.letterSpacing ?? 0,
      height: style.height,
      color: (style.foreground?.color ?? style.color ?? const Color(0xFF000000))
          .toARGB32(),
      native: style,
    );

/// A [core.TextFace] laid out by Flutter's engine.
class FlutterTextFace implements core.TextFace {
  /// Creates a face.
  const FlutterTextFace();

  /// The face every painter shares.
  static const FlutterTextFace instance = FlutterTextFace();

  @override
  core.TextRun layout(String text, core.TextRunStyle style) {
    final native = style.native;
    final textStyle = native is TextStyle
        ? native
        : TextStyle(
            fontFamily: style.fontFamily,
            fontFamilyFallback: style.fontFallback.isEmpty
                ? null
                : style.fontFallback,
            fontSize: style.fontSize,
            fontWeight: FontWeight
                .values[((style.fontWeight + 50) ~/ 100 - 1).clamp(0, 8)],
            fontStyle: style.italic ? FontStyle.italic : FontStyle.normal,
            letterSpacing: style.letterSpacing,
            height: style.height,
            color: Color(style.color),
          );
    final painter = TextPainter(
      // A style that already carries the chain (every style a painter hands
      // over) comes back unchanged.
      text: TextSpan(text: text, style: textStyle.withMusicTextFallback()),
      textDirection: TextDirection.ltr,
    )..layout();
    return runOf(painter, style);
  }

  /// The run [painter] (one line, laid out) holds, in [style]: every code
  /// unit's box as `DisplayListCanvas` reads it back (a surrogate pair's box
  /// counted for both its units).
  static core.TextRun runOf(TextPainter painter, core.TextRunStyle style) =>
      core.TextRun.deferred(
        text: painter.plainText,
        style: style,
        width: painter.width,
        height: painter.height,
        // Read only by a recording: painting [painter] as it is needs none
        // of it.
        line: () => _lineOf(painter, style),
        handle: painter,
      );

  static core.TextRunLine _lineOf(
    TextPainter painter,
    core.TextRunStyle style,
  ) {
    final text = painter.plainText;
    final lefts = <double>[];
    final rights = <double>[];
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      final pair = unit >= 0xD800 && unit <= 0xDBFF && i + 1 < text.length;
      final boxes = painter.getBoxesForSelection(
        TextSelection(baseOffset: i, extentOffset: i + (pair ? 2 : 1)),
      );
      final box = boxes.isEmpty ? null : boxes.first;
      final left = box?.left ?? (lefts.isEmpty ? 0.0 : rights.last);
      final right = box?.right ?? left;
      lefts.add(left);
      rights.add(right);
      if (pair) {
        lefts.add(left);
        rights.add(right);
        i++;
      }
    }
    final lines = painter.computeLineMetrics();
    final line = lines.isEmpty ? null : lines.first;
    return (
      baseline:
          line?.baseline ??
          painter.computeDistanceToActualBaseline(TextBaseline.alphabetic),
      ascent: line?.ascent ?? style.fontSize,
      descent: line?.descent ?? 0,
      charLeft: lefts,
      charRight: rights,
    );
  }
}
