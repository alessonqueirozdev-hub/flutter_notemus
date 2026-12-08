// lib/src/widgets/chord_diagram.dart
//
// A guitar chord diagram (chord box): the fret grid seen from the front,
// lowest string on the left, with dots for fretted strings, o/x above the nut
// for open and muted strings, barres, finger numbers and the starting fret.

import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/core.dart';
import '../rendering/text_font.dart';
import '../export/display_list_canvas.dart';

/// Draws a [ChordShape] as a chord diagram.
///
/// ```dart
/// ChordDiagram(
///   shape: ChordShape.parse('x32010', name: 'C', fingers: 'x32010'),
/// )
/// ```
class ChordDiagram extends StatelessWidget {
  final ChordShape shape;

  /// Width of the whole diagram; the height follows from it.
  final double width;

  /// Number of frets drawn.
  final int fretCount;

  /// Print the finger numbers inside the dots.
  final bool showFingers;

  /// Print the chord name above the diagram.
  final bool showName;

  /// Ink colour; null uses the ambient text colour (black by default).
  final Color? color;

  /// Colour of the finger numbers inside the dots; null uses white.
  final Color? fingerColor;

  /// Base text style (its family is used for the name and the numbers).
  final TextStyle? textStyle;

  const ChordDiagram({
    super.key,
    required this.shape,
    this.width = 96,
    this.fretCount = 4,
    this.showFingers = true,
    this.showName = true,
    this.color,
    this.fingerColor,
    this.textStyle,
  }) : assert(fretCount > 0);

  /// Height the diagram takes at [width].
  static double heightFor({
    required double width,
    required int stringCount,
    required int fretCount,
    bool showName = true,
  }) {
    final g = _Geometry(width, stringCount, fretCount, showName);
    return g.height;
  }

  @override
  Widget build(BuildContext context) {
    final ink =
        color ??
        DefaultTextStyle.of(context).style.color ??
        const Color(0xFF000000);
    final g = _Geometry(width, shape.stringCount, fretCount, showName);
    return Semantics(
      label: shape.name == null ? 'Chord diagram' : 'Chord ${shape.name}',
      child: CustomPaint(
        size: Size(width, g.height),
        painter: ChordDiagramPainter(
          shape: shape,
          fretCount: fretCount,
          showFingers: showFingers,
          showName: showName,
          color: ink,
          fingerColor: fingerColor ?? const Color(0xFFFFFFFF),
          textStyle: textStyle ?? const TextStyle(),
        ),
      ),
    );
  }
}

class _Geometry {
  final double width;
  final int strings;
  final int frets;
  final bool showName;

  _Geometry(this.width, int stringCount, this.frets, this.showName)
    : strings = math.max(2, stringCount);

  /// Left margin, wide enough for a "12fr" label.
  double get left => width * 0.22;
  double get right => width * 0.08;
  double get gridWidth => width - left - right;
  double get stringGap => gridWidth / (strings - 1);
  double get fretGap => stringGap * 1.25;
  double get nameHeight => showName ? stringGap * 1.9 : 0;
  double get markerRow => stringGap * 1.0;
  double get top => nameHeight + markerRow;
  double get gridHeight => fretGap * frets;
  double get height => top + gridHeight + stringGap * 0.4;
  double stringX(int i) => left + i * stringGap;
  double fretY(int f) => top + f * fretGap;
}

/// Paints a [ChordShape]. Used by [ChordDiagram]; public so it can be drawn
/// into another canvas (a PDF page, a lead sheet).
class ChordDiagramPainter extends CustomPainter {
  final ChordShape shape;
  final int fretCount;
  final bool showFingers;
  final bool showName;
  final Color color;
  final Color fingerColor;
  final TextStyle textStyle;

  ChordDiagramPainter({
    required this.shape,
    this.fretCount = 4,
    this.showFingers = true,
    this.showName = true,
    this.color = const Color(0xFF000000),
    this.fingerColor = const Color(0xFFFFFFFF),
    this.textStyle = const TextStyle(),
  });

  TextPainter _text(String s, double size, Color c, {FontWeight? weight}) =>
      TextPainter(
        text: TextSpan(
          text: s,
          style: textStyle
              .copyWith(
                fontSize: size,
                color: c,
                height: 1.0,
                fontWeight: weight ?? textStyle.fontWeight,
              )
              .withMusicTextFallback(),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

  void _centered(Canvas canvas, TextPainter tp, Offset center) =>
      paintTextPainter(
        canvas,
        tp,
        center - Offset(tp.width / 2, tp.height / 2),
      );

  @override
  void paint(Canvas canvas, Size size) {
    final n = shape.stringCount;
    if (n < 2) return;
    final g = _Geometry(size.width, n, fretCount, showName);
    final base = shape.resolvedBaseFret(fretCount: fretCount);
    final line = Paint()
      ..color = color
      ..strokeWidth = math.max(1.0, g.stringGap * 0.06);
    final fill = Paint()..color = color;

    if (showName && shape.name != null) {
      _centered(
        canvas,
        _text(shape.name!, g.stringGap * 1.2, color, weight: FontWeight.w600),
        Offset(g.left + g.gridWidth / 2, g.nameHeight * 0.45),
      );
    }

    // Grid.
    for (var i = 0; i < n; i++) {
      final x = g.stringX(i);
      canvas.drawLine(
        Offset(x, g.fretY(0)),
        Offset(x, g.fretY(fretCount)),
        line,
      );
    }
    for (var f = 0; f <= fretCount; f++) {
      final y = g.fretY(f);
      canvas.drawLine(
        Offset(g.stringX(0), y),
        Offset(g.stringX(n - 1), y),
        line,
      );
    }
    if (base == 1) {
      // The nut.
      canvas.drawRect(
        Rect.fromLTRB(
          g.stringX(0) - line.strokeWidth / 2,
          g.fretY(0) - g.stringGap * 0.28,
          g.stringX(n - 1) + line.strokeWidth / 2,
          g.fretY(0),
        ),
        fill,
      );
    } else {
      final label = _text('${base}fr', g.stringGap * 0.75, color);
      paintTextPainter(
        canvas,
        label,
        Offset(
          g.stringX(0) - g.stringGap * 0.35 - label.width,
          g.fretY(0) + g.fretGap / 2 - label.height / 2,
        ),
      );
    }

    final dotRadius = g.stringGap * 0.36;
    final markerY = g.fretY(0) - g.markerRow * 0.6;

    // Barres.
    for (final b in shape.barres) {
      final row = b.fret - base;
      if (row < 0 || row >= fretCount) continue;
      final y = g.fretY(row) + g.fretGap / 2;
      final a = g.stringX(b.firstString.clamp(0, n - 1));
      final c = g.stringX(b.lastString.clamp(0, n - 1));
      canvas.drawRRect(
        RRect.fromLTRBR(
          math.min(a, c) - dotRadius,
          y - dotRadius,
          math.max(a, c) + dotRadius,
          y + dotRadius,
          Radius.circular(dotRadius),
        ),
        fill,
      );
      if (showFingers && b.finger != null && b.finger! > 0) {
        _centered(
          canvas,
          _text('${b.finger}', dotRadius * 1.3, fingerColor),
          Offset(math.min(a, c), y),
        );
      }
    }

    bool underBarre(int string, int fret) => shape.barres.any(
      (b) =>
          b.fret == fret &&
          string >= math.min(b.firstString, b.lastString) &&
          string <= math.max(b.firstString, b.lastString),
    );

    for (var i = 0; i < n; i++) {
      final fret = shape.frets[i];
      final x = g.stringX(i);
      if (fret == null) {
        final r = dotRadius * 0.7;
        final p = Paint()
          ..color = color
          ..strokeWidth = line.strokeWidth * 1.4;
        canvas.drawLine(
          Offset(x - r, markerY - r),
          Offset(x + r, markerY + r),
          p,
        );
        canvas.drawLine(
          Offset(x - r, markerY + r),
          Offset(x + r, markerY - r),
          p,
        );
        continue;
      }
      if (fret == 0) {
        canvas.drawCircle(
          Offset(x, markerY),
          dotRadius * 0.7,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = line.strokeWidth * 1.2,
        );
        continue;
      }
      final row = fret - base;
      if (row < 0 || row >= fretCount) continue;
      if (underBarre(i, fret)) continue;
      final center = Offset(x, g.fretY(row) + g.fretGap / 2);
      canvas.drawCircle(center, dotRadius, fill);
      final finger = i < shape.fingers.length ? shape.fingers[i] : null;
      if (showFingers && finger != null && finger > 0) {
        _centered(
          canvas,
          _text('$finger', dotRadius * 1.3, fingerColor),
          center,
        );
      }
    }
  }

  @override
  bool shouldRepaint(ChordDiagramPainter old) =>
      old.shape != shape ||
      old.fretCount != fretCount ||
      old.showFingers != showFingers ||
      old.showName != showName ||
      old.color != color ||
      old.fingerColor != fingerColor ||
      old.textStyle != textStyle;
}
