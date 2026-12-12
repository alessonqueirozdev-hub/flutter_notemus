// lib/src/rendering/flutter_notation_canvas.dart
//
// The Flutter side of the pure-Dart drawing surface (ADR-006, step 2): a
// core `NotationCanvas` that draws on a `dart:ui` Canvas. A painter moved to
// the core draws on a `NotationCanvas`; on screen it gets one of these, while
// an export recording gets the recorder's own `DisplayListBuilder`
// ([notationCanvasOf]).

import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../export/display_list_canvas.dart';
import 'text_font.dart';

/// The [core.NotationCanvas] to draw on [canvas]: the recorder's
/// [core.DisplayListBuilder] when [canvas] is a [DisplayListCanvas] itself,
/// else a [FlutterNotationCanvas] over it (which keeps any ink recorder
/// wrapping it informed, and a recorder under such a wrapper too).
core.NotationCanvas notationCanvasOf(Canvas canvas) =>
    canvas is DisplayListCanvas
    ? canvas.builder
    : FlutterNotationCanvas(canvas);

/// A [core.NotationCanvas] that draws on a `dart:ui` [Canvas].
///
/// Shapes go straight to the canvas. Glyphs and text are laid out with a
/// [TextPainter] (glyphs at `height: 1.0`, as the painters draw them) and
/// painted through [paintTextPainter], so their baseline origin lands on the
/// requested point and a recorder or ink tracker under [canvas] still sees
/// them. The [charX], `width` and `box` a caller passes to [drawText] are
/// for recorders; Flutter lays the run out again.
class FlutterNotationCanvas implements core.NotationCanvas {
  /// Creates an adapter drawing on [canvas].
  FlutterNotationCanvas(this.canvas);

  /// The canvas drawn on.
  final Canvas canvas;

  /// One-glyph painters and their baselines by family, size, code point and
  /// colour, most recently used last. Process-wide, like
  /// `PerformanceOptimizer`'s glyph cache: the same glyphs are drawn by every
  /// painter and every frame.
  static final Map<(String, double, int, int), (TextPainter, double)> _glyphs =
      {};
  static const int _maxGlyphs = 256;

  /// Number of glyph painters in the cache.
  static int get glyphCacheSize => _glyphs.length;

  /// Releases the cached glyph painters.
  static void clearGlyphCache() {
    for (final (p, _) in _glyphs.values) {
      p.dispose();
    }
    _glyphs.clear();
  }

  // ---------------------------------------------------------------------------
  // State

  @override
  void save() => canvas.save();

  @override
  void restore() => canvas.restore();

  @override
  int get saveCount => canvas.getSaveCount();

  @override
  void restoreToCount(int count) => canvas.restoreToCount(count);

  @override
  void translate(double dx, double dy) => canvas.translate(dx, dy);

  @override
  void scale(double sx, [double? sy]) => canvas.scale(sx, sy);

  @override
  void rotate(double radians) => canvas.rotate(radians);

  @override
  void transform(core.Affine2D t) => canvas.transform(
    Float64List.fromList([
      t.a, t.b, 0, 0, //
      t.c, t.d, 0, 0, //
      0, 0, 1, 0, //
      t.e, t.f, 0, 1,
    ]),
  );

  @override
  core.Affine2D get currentTransform =>
      core.Affine2D.fromMatrix4(canvas.getTransform());

  @override
  void clipRect(core.Rect2D rect) => canvas.clipRect(_rect(rect));

  @override
  void clipPath(core.DlPath path) => canvas.clipPath(pathOf(path));

  // ---------------------------------------------------------------------------
  // Shapes

  @override
  void drawLine(core.Offset2D p1, core.Offset2D p2, core.DlPaint paint) =>
      canvas.drawLine(
        Offset(p1.dx, p1.dy),
        Offset(p2.dx, p2.dy),
        paintOf(paint, forceStroke: true),
      );

  @override
  void drawRect(core.Rect2D rect, core.DlPaint paint) =>
      canvas.drawRect(_rect(rect), paintOf(paint));

  @override
  void drawOval(core.Rect2D rect, core.DlPaint paint) =>
      canvas.drawOval(_rect(rect), paintOf(paint));

  @override
  void drawCircle(core.Offset2D center, double radius, core.DlPaint paint) =>
      canvas.drawCircle(Offset(center.dx, center.dy), radius, paintOf(paint));

  @override
  void drawRoundRect(
    core.Rect2D rect,
    double radiusX,
    double radiusY,
    core.DlPaint paint,
  ) => canvas.drawRRect(
    RRect.fromRectXY(_rect(rect), radiusX, radiusY),
    paintOf(paint),
  );

  @override
  void drawPath(core.DlPath path, core.DlPaint paint) =>
      canvas.drawPath(pathOf(path), paintOf(paint));

  // ---------------------------------------------------------------------------
  // Glyphs and text

  @override
  void drawGlyph({
    required int codepoint,
    String? name,
    required String fontFamily,
    required double fontSize,
    required core.Offset2D origin,
    required int color,
  }) {
    final key = (fontFamily, fontSize, codepoint, color);
    var entry = _glyphs.remove(key);
    if (entry == null) {
      final painter = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(codepoint),
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: fontSize,
            height: 1.0,
            letterSpacing: 0.0,
            color: Color(color),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      entry = (painter, _baselineOf(painter));
      if (_glyphs.length >= _maxGlyphs) {
        final oldest = _glyphs.keys.first;
        _glyphs.remove(oldest)!.$1.dispose();
      }
    }
    _glyphs[key] = entry;
    final (painter, baseline) = entry;
    paintTextPainter(
      canvas,
      painter,
      Offset(origin.dx, origin.dy - baseline),
      glyphName: name,
    );
  }

  @override
  void drawText({
    required String text,
    required String fontFamily,
    List<String> fontFallback = const [],
    required double fontSize,
    int fontWeight = 400,
    bool italic = false,
    double letterSpacing = 0,
    required int color,
    required core.Offset2D origin,
    List<double>? charX,
    required double width,
    core.Rect2D? box,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback.isEmpty ? null : fontFallback,
          fontSize: fontSize,
          fontWeight: _weight(fontWeight),
          fontStyle: italic ? FontStyle.italic : FontStyle.normal,
          letterSpacing: letterSpacing,
          color: Color(color),
        ).withMusicTextFallback(),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    _paintAtBaseline(painter, origin);
    painter.dispose();
  }

  @override
  void drawTextRun(core.TextRun run, core.Offset2D topLeft) {
    final handle = run.handle;
    if (handle is TextPainter) {
      // Laid out by the engine: painted as it is, exactly where a Flutter
      // painter would have painted it.
      paintTextPainter(canvas, handle, Offset(topLeft.dx, topLeft.dy));
      return;
    }
    final style = run.style;
    drawText(
      text: run.text,
      fontFamily: style.fontFamily,
      fontFallback: style.fontFallback,
      fontSize: style.fontSize,
      fontWeight: style.fontWeight,
      italic: style.italic,
      letterSpacing: style.letterSpacing,
      color: style.color,
      origin: core.Offset2D(topLeft.dx, topLeft.dy + run.baseline),
      width: run.width,
    );
  }

  void _paintAtBaseline(TextPainter painter, core.Offset2D origin) =>
      paintTextPainter(
        canvas,
        painter,
        Offset(origin.dx, origin.dy - _baselineOf(painter)),
      );

  /// The first line's baseline, as a recorder reads it back
  /// (`computeDistanceToActualBaseline` can differ from it by a fraction).
  static double _baselineOf(TextPainter painter) {
    final lines = painter.computeLineMetrics();
    return lines.isNotEmpty
        ? lines.first.baseline
        : painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
  }

  static FontWeight _weight(int w) =>
      FontWeight.values[((w + 50) ~/ 100 - 1).clamp(0, 8)];

  // ---------------------------------------------------------------------------
  // Element scopes: forwarded to a recorder under the canvas, if any.

  @override
  void beginElement(
    String kind, {
    Object? source,
    String? id,
    Map<String, String> data = const {},
  }) => DisplayListCanvas.of(
    canvas,
  )?.beginElement(kind, source: source, id: id, data: data);

  @override
  void endElement() => DisplayListCanvas.of(canvas)?.endElement();

  // ---------------------------------------------------------------------------
  // Conversions

  static Rect _rect(core.Rect2D r) =>
      Rect.fromLTRB(r.left, r.top, r.right, r.bottom);

  /// A Flutter [Paint] for [paint].
  static Paint paintOf(core.DlPaint paint, {bool forceStroke = false}) =>
      Paint()
        ..color = Color(paint.color)
        ..style = forceStroke || paint.stroke
            ? PaintingStyle.stroke
            : PaintingStyle.fill
        ..strokeWidth = paint.strokeWidth
        ..strokeCap = switch (paint.cap) {
          core.DlStrokeCap.butt => StrokeCap.butt,
          core.DlStrokeCap.round => StrokeCap.round,
          core.DlStrokeCap.square => StrokeCap.square,
        }
        ..strokeJoin = switch (paint.join) {
          core.DlStrokeJoin.miter => StrokeJoin.miter,
          core.DlStrokeJoin.round => StrokeJoin.round,
          core.DlStrokeJoin.bevel => StrokeJoin.bevel,
        }
        ..strokeMiterLimit = paint.miterLimit;

  /// A path to draw [path] with: a [RecordingPath] while a recorder is open
  /// (see [newPath]), so it is recorded exactly, else a native one.
  static Path pathOf(core.DlPath path) {
    final p = newPath()
      ..fillType = path.evenOdd ? PathFillType.evenOdd : PathFillType.nonZero;
    for (final s in path.segments) {
      switch (s) {
        case core.DlMoveTo():
          p.moveTo(s.x, s.y);
        case core.DlLineTo():
          p.lineTo(s.x, s.y);
        case core.DlQuadTo():
          p.quadraticBezierTo(s.x1, s.y1, s.x, s.y);
        case core.DlCubicTo():
          p.cubicTo(s.x1, s.y1, s.x2, s.y2, s.x, s.y);
        case core.DlClose():
          p.close();
      }
    }
    return p;
  }
}
