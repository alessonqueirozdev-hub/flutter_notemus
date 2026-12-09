// lib/src/rendering/ink_probe_canvas.dart
//
// A pass-through canvas that remembers where ink was drawn, so slurs and ties
// can be shaped around what is actually on the page (see
// doc/engraving/slurs-and-ties.md).

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
// ignore: implementation_imports
import 'package:notemus_core/src/layout/slur_shaper.dart';

import '../smufl/smufl_metadata_loader.dart';

/// Forwards every call to [delegate] and, while [recording] is true, adds a
/// box for each thing drawn to [obstacles].
///
/// Coordinates are those of the canvas as it was when the probe was created
/// (the staff's own space); transforms made through the probe are tracked.
/// Glyphs are boxed from their SMuFL bounding box, not from the text line box,
/// so a notehead is as tall as its ink. Text without a glyph name (lyrics,
/// words, dynamics spelled as text) is never recorded, and neither are
/// glyphs that a slur must not climb over ([excludedGlyph]).
///
/// The probe records geometry only: what it records never depends on colours,
/// so a theme that hides a category paints the same shapes.
class InkProbeCanvas implements Canvas {
  InkProbeCanvas(
    this.delegate, {
    required this.metadata,
    required this.obstacles,
  });

  /// The canvas that actually draws.
  final Canvas delegate;
  final SmuflMetadata metadata;

  /// Where boxes go.
  final InkObstacleMap obstacles;

  /// Whether draw calls are recorded right now.
  bool recording = false;

  /// Whether draw calls are recorded as soft marks right now (dynamics,
  /// hairpins, words): a slur flattens under them but never climbs over
  /// them. Glyphs named `dynamic…` and text are always soft.
  bool softRecording = false;

  // Affine transform x' = a*x + c*y + e, y' = b*x + d*y + f.
  final List<List<double>> _stack = [
    [1, 0, 0, 1, 0, 0],
  ];
  List<double> get _m => _stack.last;

  static const bool _softMarks = bool.fromEnvironment('EXP_SOFT');

  /// Glyphs a slur passes over or under rather than around: dynamics, clefs,
  /// meters, pedal marks, segni and codas.
  static bool excludedGlyph(String name) =>
      name.startsWith('dynamic') ||
      name.startsWith('timeSig') ||
      name.startsWith('keyboardPedal') ||
      name.startsWith('segno') ||
      name.startsWith('coda') ||
      name.startsWith('lyrics') ||
      name.startsWith('brace') ||
      name.startsWith('bracket') ||
      name.contains('Clef');

  // ---------------------------------------------------------------------------
  // Recording

  void _addLocal(double l, double t, double r, double b, {InkBoxKind? kind}) {
    final k =
        kind ??
        (recording ? InkBoxKind.ink : (softRecording ? InkBoxKind.soft : null));
    if (k == null) return;
    final m = _m;
    if (m[1] == 0 && m[2] == 0) {
      final x0 = m[0] * l + m[4];
      final x1 = m[0] * r + m[4];
      final y0 = m[3] * t + m[5];
      final y1 = m[3] * b + m[5];
      obstacles.add(
        InkBox(
          math.min(x0, x1),
          math.min(y0, y1),
          math.max(x0, x1),
          math.max(y0, y1),
          kind: k,
        ),
      );
      return;
    }
    var minX = double.infinity, minY = double.infinity;
    var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
    for (final (x, y) in [(l, t), (r, t), (l, b), (r, b)]) {
      final px = m[0] * x + m[2] * y + m[4];
      final py = m[1] * x + m[3] * y + m[5];
      minX = math.min(minX, px);
      maxX = math.max(maxX, px);
      minY = math.min(minY, py);
      maxY = math.max(maxY, py);
    }
    obstacles.add(InkBox(minX, minY, maxX, maxY, kind: k));
  }

  void _addRect(Rect rect, Paint paint) {
    final pad = paint.style == PaintingStyle.stroke
        ? paint.strokeWidth / 2
        : 0.0;
    _addLocal(
      rect.left - pad,
      rect.top - pad,
      rect.right + pad,
      rect.bottom + pad,
    );
  }

  /// Records a path as boxes along its outline, so a slanted beam is boxed
  /// where it is and not by its whole bounding rectangle.
  void _addPath(Path path, Paint paint) {
    if (!recording && !softRecording) return;
    final pad = paint.style == PaintingStyle.stroke
        ? paint.strokeWidth / 2
        : 0.0;
    final bounds = path.getBounds();
    if (bounds.width <= 2 || bounds.height <= 2) {
      _addRect(bounds.inflate(pad), Paint());
      return;
    }
    final step = math.max(1.0, math.min(bounds.width, bounds.height) / 2);
    for (final metric in path.computeMetrics()) {
      final length = metric.length;
      if (length <= 0) continue;
      final n = (length / step).ceil().clamp(1, 400);
      Offset? previous;
      for (var i = 0; i <= n; i++) {
        final tangent = metric.getTangentForOffset(length * i / n);
        if (tangent == null) continue;
        final p = tangent.position;
        if (previous != null) {
          _addLocal(
            math.min(previous.dx, p.dx) - pad,
            math.min(previous.dy, p.dy) - pad,
            math.max(previous.dx, p.dx) + pad,
            math.max(previous.dy, p.dy) + pad,
          );
        }
        previous = p;
      }
    }
  }

  /// Records a glyph drawn by `paintTextPainter`, from its SMuFL box.
  void recordTextPainter(
    TextPainter painter,
    Offset offset,
    String? glyphName,
  ) {
    if (!recording && !softRecording) return;
    if (glyphName == null) {
      // Words (lyrics, directions, dynamics spelled as text): soft marks,
      // boxed by their text line.
      if (!_softMarks) return;
      _addLocal(
        offset.dx,
        offset.dy,
        offset.dx + painter.width,
        offset.dy + painter.height,
        kind: InkBoxKind.soft,
      );
      return;
    }
    final isDynamic = glyphName.startsWith('dynamic');
    if (isDynamic && !_softMarks) return;
    if (!isDynamic && excludedGlyph(glyphName)) return;
    final box = metadata.getGlyphInfo(glyphName)?.boundingBox;
    final fontSize = painter.text?.style?.fontSize;
    if (box == null || fontSize == null) return;
    final unit = fontSize / 4; // one staff space at this glyph size
    final baseline =
        offset.dy +
        painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    _addLocal(
      offset.dx + box.bBoxSwX * unit,
      baseline - box.bBoxNeY * unit,
      offset.dx + box.bBoxNeX * unit,
      baseline - box.bBoxSwY * unit,
      kind: isDynamic ? InkBoxKind.soft : null,
    );
  }

  // ---------------------------------------------------------------------------
  // State

  @override
  void save() {
    _stack.add(List.of(_m));
    delegate.save();
  }

  @override
  void saveLayer(Rect? bounds, Paint paint) {
    _stack.add(List.of(_m));
    delegate.saveLayer(bounds, paint);
  }

  @override
  void restore() {
    if (_stack.length > 1) _stack.removeLast();
    delegate.restore();
  }

  @override
  void restoreToCount(int count) {
    final drop = delegate.getSaveCount() - count;
    for (var i = 0; i < drop && _stack.length > 1; i++) {
      _stack.removeLast();
    }
    delegate.restoreToCount(count);
  }

  @override
  int getSaveCount() => delegate.getSaveCount();

  void _concat(double a, double b, double c, double d, double e, double f) {
    final m = _m;
    final na = m[0] * a + m[2] * b;
    final nb = m[1] * a + m[3] * b;
    final nc = m[0] * c + m[2] * d;
    final nd = m[1] * c + m[3] * d;
    final ne = m[0] * e + m[2] * f + m[4];
    final nf = m[1] * e + m[3] * f + m[5];
    m
      ..[0] = na
      ..[1] = nb
      ..[2] = nc
      ..[3] = nd
      ..[4] = ne
      ..[5] = nf;
  }

  @override
  void translate(double dx, double dy) {
    _concat(1, 0, 0, 1, dx, dy);
    delegate.translate(dx, dy);
  }

  @override
  void scale(double sx, [double? sy]) {
    _concat(sx, 0, 0, sy ?? sx, 0, 0);
    delegate.scale(sx, sy);
  }

  @override
  void rotate(double radians) {
    final c = math.cos(radians), s = math.sin(radians);
    _concat(c, s, -s, c, 0, 0);
    delegate.rotate(radians);
  }

  @override
  void skew(double sx, double sy) {
    _concat(1, sy, sx, 1, 0, 0);
    delegate.skew(sx, sy);
  }

  @override
  void transform(Float64List matrix4) {
    _concat(
      matrix4[0],
      matrix4[1],
      matrix4[4],
      matrix4[5],
      matrix4[12],
      matrix4[13],
    );
    delegate.transform(matrix4);
  }

  @override
  Float64List getTransform() => delegate.getTransform();

  @override
  void clipRect(
    Rect rect, {
    ui.ClipOp clipOp = ui.ClipOp.intersect,
    bool doAntiAlias = true,
  }) => delegate.clipRect(rect, clipOp: clipOp, doAntiAlias: doAntiAlias);

  @override
  void clipRRect(RRect rrect, {bool doAntiAlias = true}) =>
      delegate.clipRRect(rrect, doAntiAlias: doAntiAlias);

  @override
  void clipPath(Path path, {bool doAntiAlias = true}) =>
      delegate.clipPath(path, doAntiAlias: doAntiAlias);

  @override
  Rect getLocalClipBounds() => delegate.getLocalClipBounds();

  @override
  Rect getDestinationClipBounds() => delegate.getDestinationClipBounds();

  // ---------------------------------------------------------------------------
  // Drawing

  @override
  void drawColor(Color color, BlendMode blendMode) =>
      delegate.drawColor(color, blendMode);

  @override
  void drawPaint(Paint paint) => delegate.drawPaint(paint);

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) {
    final pad = paint.strokeWidth / 2;
    _addLocal(
      math.min(p1.dx, p2.dx) - pad,
      math.min(p1.dy, p2.dy) - pad,
      math.max(p1.dx, p2.dx) + pad,
      math.max(p1.dy, p2.dy) + pad,
    );
    delegate.drawLine(p1, p2, paint);
  }

  @override
  void drawRect(Rect rect, Paint paint) {
    _addRect(rect, paint);
    delegate.drawRect(rect, paint);
  }

  @override
  void drawRRect(RRect rrect, Paint paint) {
    _addRect(rrect.outerRect, paint);
    delegate.drawRRect(rrect, paint);
  }

  @override
  void drawDRRect(RRect outer, RRect inner, Paint paint) {
    _addRect(outer.outerRect, paint);
    delegate.drawDRRect(outer, inner, paint);
  }

  @override
  void drawOval(Rect rect, Paint paint) {
    _addRect(rect, paint);
    delegate.drawOval(rect, paint);
  }

  @override
  void drawCircle(Offset c, double radius, Paint paint) {
    _addRect(Rect.fromCircle(center: c, radius: radius), paint);
    delegate.drawCircle(c, radius, paint);
  }

  @override
  void drawArc(
    Rect rect,
    double startAngle,
    double sweepAngle,
    bool useCenter,
    Paint paint,
  ) {
    _addRect(rect, paint);
    delegate.drawArc(rect, startAngle, sweepAngle, useCenter, paint);
  }

  @override
  void drawPath(Path path, Paint paint) {
    _addPath(path, paint);
    delegate.drawPath(path, paint);
  }

  @override
  void drawImage(ui.Image image, Offset offset, Paint paint) =>
      delegate.drawImage(image, offset, paint);

  @override
  void drawImageRect(ui.Image image, Rect src, Rect dst, Paint paint) =>
      delegate.drawImageRect(image, src, dst, paint);

  @override
  void drawImageNine(ui.Image image, Rect center, Rect dst, Paint paint) =>
      delegate.drawImageNine(image, center, dst, paint);

  @override
  void drawPicture(ui.Picture picture) => delegate.drawPicture(picture);

  @override
  void drawParagraph(ui.Paragraph paragraph, Offset offset) =>
      delegate.drawParagraph(paragraph, offset);

  @override
  void drawPoints(ui.PointMode pointMode, List<Offset> points, Paint paint) {
    if (points.isNotEmpty) {
      final pad = paint.strokeWidth / 2;
      var l = points.first.dx, r = l, t = points.first.dy, b = t;
      for (final p in points) {
        l = math.min(l, p.dx);
        r = math.max(r, p.dx);
        t = math.min(t, p.dy);
        b = math.max(b, p.dy);
      }
      _addLocal(l - pad, t - pad, r + pad, b + pad);
    }
    delegate.drawPoints(pointMode, points, paint);
  }

  @override
  void drawRawPoints(ui.PointMode pointMode, Float32List points, Paint paint) =>
      delegate.drawRawPoints(pointMode, points, paint);

  @override
  void drawVertices(ui.Vertices vertices, BlendMode blendMode, Paint paint) =>
      delegate.drawVertices(vertices, blendMode, paint);

  @override
  void drawAtlas(
    ui.Image atlas,
    List<RSTransform> transforms,
    List<Rect> rects,
    List<Color>? colors,
    BlendMode? blendMode,
    Rect? cullRect,
    Paint paint,
  ) => delegate.drawAtlas(
    atlas,
    transforms,
    rects,
    colors,
    blendMode,
    cullRect,
    paint,
  );

  @override
  void drawRawAtlas(
    ui.Image atlas,
    Float32List rstTransforms,
    Float32List rects,
    Int32List? colors,
    BlendMode? blendMode,
    Rect? cullRect,
    Paint paint,
  ) => delegate.drawRawAtlas(
    atlas,
    rstTransforms,
    rects,
    colors,
    blendMode,
    cullRect,
    paint,
  );

  @override
  void drawShadow(
    Path path,
    Color color,
    double elevation,
    bool transparentOccluder,
  ) => delegate.drawShadow(path, color, elevation, transparentOccluder);

  // Members added to `Canvas` by later Flutter versions (rounded superellipses
  // and the like) are not used by the renderers.
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'InkProbeCanvas does not support ${invocation.memberName}',
  );
}
