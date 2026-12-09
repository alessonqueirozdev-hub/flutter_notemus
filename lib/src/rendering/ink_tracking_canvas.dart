// lib/src/rendering/ink_tracking_canvas.dart
//
// A Canvas that passes every call through to the canvas it wraps and, on the
// way, writes the ink box of everything drawn into an `InkProfile`.
//
// The placement of dynamics, text and lyrics (`mark_placement.dart` in
// notemus_core) needs to know where the staff's ink really is: noteheads with
// their ledger lines, stems and flags, beams at their slope, slurs along their
// curve, articulations, tuplet brackets. Every one of those is already
// computed exactly by the renderer that draws it, so instead of a second copy
// of all that geometry the profile is read off the drawing itself.
//
// Colour is deliberately ignored: a transparent stroke still takes its place.
// A theme that hides a layer must not move the marks around it.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../smufl/smufl_metadata_loader.dart';

/// Wraps [inner] (or nothing, to only measure) and records ink boxes into
/// [profile] (or into [boxes] when [profile] is null).
class InkTrackingCanvas implements Canvas {
  InkTrackingCanvas({
    required this.inner,
    required this.metadata,
    this.profile,
    required double resolution,
  }) : _step = resolution,
       _baseSaveCount = inner == null ? 0 : inner.getSaveCount() - 1;

  /// The canvas that receives the drawing; null to measure without drawing.
  final Canvas? inner;

  /// SMuFL metadata, for the exact ink box of a music glyph.
  final SmuflMetadata metadata;

  /// Where the ink goes. When null, boxes are kept in [boxes].
  final core.InkProfile? profile;

  /// Every box recorded, when [profile] is null.
  final List<core.Rect2D> boxes = <core.Rect2D>[];

  /// Whether drawing is recorded at all (it is always passed through).
  bool tracking = true;

  final double _step;

  /// Save count of [inner] when it was wrapped, minus one: `getSaveCount` and
  /// `restoreToCount` speak in [inner]'s absolute counts.
  final int _baseSaveCount;
  final List<core.Affine2D> _stack = <core.Affine2D>[core.Affine2D.identity];

  core.Affine2D get _t => _stack.last;

  /// The transform in force, relative to the canvas as it was handed over.
  core.Affine2D get currentTransform => _t;
  set _t(core.Affine2D value) => _stack[_stack.length - 1] = value;

  /// The union of [boxes], or null when nothing was drawn.
  core.Rect2D? get bounds {
    if (boxes.isEmpty) return null;
    var l = boxes.first.left, t = boxes.first.top;
    var r = boxes.first.right, b = boxes.first.bottom;
    for (final box in boxes) {
      l = math.min(l, box.left);
      t = math.min(t, box.top);
      r = math.max(r, box.right);
      b = math.max(b, box.bottom);
    }
    return core.Rect2D.fromLTRB(l, t, r, b);
  }

  /// Records the local rectangle [left]..[right] x [top]..[bottom].
  void _ink(double left, double top, double right, double bottom) {
    if (!tracking) return;
    final r = _t.applyRect(core.Rect2D.fromLTRB(left, top, right, bottom));
    final p = profile;
    if (p != null) {
      p.add(r);
    } else {
      boxes.add(r);
    }
  }

  void _inkRect(Rect r, [double inflate = 0.0]) => _ink(
    r.left - inflate,
    r.top - inflate,
    r.right + inflate,
    r.bottom + inflate,
  );

  double _half(Paint paint) =>
      paint.style == PaintingStyle.stroke || paint.strokeWidth > 0
      ? paint.strokeWidth / 2
      : 0.0;

  /// Records a straight stroke as a chain of small boxes, so a slanted line
  /// (a beam edge, a hairpin) does not claim its whole bounding rectangle.
  void _inkSegment(Offset a, Offset b, double half) {
    final length = (b - a).distance;
    final n = math.max(1, (length / _step).ceil());
    for (var i = 0; i < n; i++) {
      final p = Offset.lerp(a, b, i / n)!;
      final q = Offset.lerp(a, b, (i + 1) / n)!;
      _ink(
        math.min(p.dx, q.dx) - half,
        math.min(p.dy, q.dy) - half,
        math.max(p.dx, q.dx) + half,
        math.max(p.dy, q.dy) + half,
      );
    }
  }

  void _inkPath(Path path, Paint paint) {
    if (!tracking) return;
    final Rect bounds;
    try {
      bounds = path.getBounds();
    } catch (_) {
      return;
    }
    final half = paint.style == PaintingStyle.stroke
        ? paint.strokeWidth / 2
        : 0.0;
    // Small shapes (a dot, a short tie end) are their own box; anything
    // larger is followed along its outline so a curve claims its curve.
    if (bounds.width <= _step * 2 || bounds.height <= _step * 0.5) {
      _inkRect(bounds, half);
      return;
    }
    try {
      for (final metric in path.computeMetrics()) {
        final n = math.max(2, (metric.length / (_step * 0.5)).ceil());
        Offset? previous;
        for (var i = 0; i <= n; i++) {
          final tangent = metric.getTangentForOffset(metric.length * i / n);
          if (tangent == null) continue;
          final point = tangent.position;
          if (previous != null) _inkSegment(previous, point, half);
          previous = point;
        }
      }
    } catch (_) {
      _inkRect(bounds, half);
    }
  }

  /// Records the ink of text painted with `paintTextPainter`.
  ///
  /// A music glyph gets its exact SMuFL bounding box; other text gets its
  /// advance width and the height its letters reach (see [_textExtent]),
  /// which is far closer to the ink than the paragraph's line box.
  void recordText(TextPainter painter, Offset offset, {String? glyphName}) {
    if (!tracking) return;
    final span = painter.text;
    final style = span?.style;
    final fontSize = style?.fontSize ?? 14.0;
    String? name = glyphName;
    final family = (style?.fontFamily ?? '').toLowerCase();
    final musicFamily = metadata.font.fontFamily.toLowerCase();
    if (name == null && family.endsWith(musicFamily) && span is TextSpan) {
      final text = span.text;
      if (text != null && text.runes.length == 1) {
        name = metadata.glyphNameForCodepoint(text.runes.first);
      }
    }
    final baseline =
        offset.dy +
        painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    if (name != null) {
      final info = metadata.getGlyphInfo(name);
      if (info != null && info.hasBoundingBox) {
        final box = info.boundingBox!;
        // SMuFL: one em is four staff spaces.
        final unit = fontSize / 4.0;
        _ink(
          offset.dx + box.bBoxSwX * unit,
          baseline - box.bBoxNeY * unit,
          offset.dx + box.bBoxNeX * unit,
          baseline - box.bBoxSwY * unit,
        );
        return;
      }
    }
    if (painter.width <= 0) return;
    final extent = _textExtent(span?.toPlainText() ?? '');
    if (extent == null) return;
    _ink(
      offset.dx,
      baseline - fontSize * extent.above,
      offset.dx + painter.width,
      baseline + fontSize * extent.below,
    );
  }

  /// How far the letters of [text] reach above and below the baseline, in
  /// ems, from the kind of each character: x-height for plain lowercase,
  /// ascender height for capitals, digits, ascending letters and brackets,
  /// more for accented letters, and a descender for g, j, p, q, y, commas
  /// and brackets. The figures are those of common book faces (x-height
  /// about 0.5 em, cap height about 0.73, descender about 0.24); they keep a
  /// lyric syllable like "sa" from claiming the height of "Ä".
  static ({double above, double below})? _textExtent(String text) {
    var above = 0.0, below = 0.0;
    var any = false;
    for (final rune in text.runes) {
      final c = String.fromCharCode(rune);
      if (c.trim().isEmpty) continue;
      any = true;
      final lower = c.toLowerCase(), upper = c.toUpperCase();
      final isLetter = lower != upper;
      double up;
      if (rune > 0x7f && isLetter) {
        up = c == upper ? 0.95 : 0.78;
      } else if (isLetter && c == upper) {
        up = 0.76;
      } else if ('bdfhklt'.contains(c) ||
          '0123456789()[]{}/|!?\'"&%#@'.contains(c)) {
        up = 0.78;
      } else if ('.,;:_'.contains(c)) {
        up = 0.15;
      } else if (c == '-' || c == '=' || c == '+' || c == '~') {
        up = 0.4;
      } else {
        up = 0.56;
      }
      if (up > above) above = up;
      final down = 'gjpqy,;()[]{}'.contains(c) ? 0.25 : 0.02;
      if (down > below) below = down;
    }
    return any ? (above: above, below: below) : null;
  }

  // --- State -----------------------------------------------------------------

  @override
  void save() {
    _stack.add(_t);
    inner?.save();
  }

  @override
  void saveLayer(Rect? bounds, Paint paint) {
    _stack.add(_t);
    inner?.saveLayer(bounds, paint);
  }

  @override
  void restore() {
    if (_stack.length > 1) _stack.removeLast();
    inner?.restore();
  }

  @override
  void restoreToCount(int count) {
    while (_stack.length > math.max(1, count - _baseSaveCount)) {
      _stack.removeLast();
    }
    inner?.restoreToCount(count);
  }

  @override
  int getSaveCount() => _baseSaveCount + _stack.length;

  @override
  void translate(double dx, double dy) {
    _t = _t.multiply(core.Affine2D.translation(dx, dy));
    inner?.translate(dx, dy);
  }

  @override
  void scale(double sx, [double? sy]) {
    _t = _t.multiply(core.Affine2D.scaling(sx, sy));
    inner?.scale(sx, sy);
  }

  @override
  void rotate(double radians) {
    _t = _t.multiply(core.Affine2D.rotation(radians));
    inner?.rotate(radians);
  }

  @override
  void skew(double sx, double sy) {
    _t = _t.multiply(core.Affine2D(1, sy, sx, 1, 0, 0));
    inner?.skew(sx, sy);
  }

  @override
  void transform(Float64List matrix4) {
    _t = _t.multiply(core.Affine2D.fromMatrix4(matrix4));
    inner?.transform(matrix4);
  }

  @override
  Float64List getTransform() {
    final i = inner;
    if (i != null) return i.getTransform();
    final t = _t;
    return Float64List.fromList([
      t.a, t.b, 0, 0, //
      t.c, t.d, 0, 0, //
      0, 0, 1, 0, //
      t.e, t.f, 0, 1, //
    ]);
  }

  @override
  void clipRect(
    Rect rect, {
    ui.ClipOp clipOp = ui.ClipOp.intersect,
    bool doAntiAlias = true,
  }) => inner?.clipRect(rect, clipOp: clipOp, doAntiAlias: doAntiAlias);

  @override
  void clipRRect(RRect rrect, {bool doAntiAlias = true}) =>
      inner?.clipRRect(rrect, doAntiAlias: doAntiAlias);

  @override
  void clipPath(Path path, {bool doAntiAlias = true}) =>
      inner?.clipPath(path, doAntiAlias: doAntiAlias);

  @override
  Rect getLocalClipBounds() => inner?.getLocalClipBounds() ?? Rect.largest;

  @override
  Rect getDestinationClipBounds() =>
      inner?.getDestinationClipBounds() ?? Rect.largest;

  // --- Drawing ---------------------------------------------------------------

  @override
  void drawColor(Color color, BlendMode blendMode) =>
      inner?.drawColor(color, blendMode);

  @override
  void drawPaint(Paint paint) => inner?.drawPaint(paint);

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) {
    if (tracking) _inkSegment(p1, p2, math.max(paint.strokeWidth / 2, 0.5));
    inner?.drawLine(p1, p2, paint);
  }

  @override
  void drawRect(Rect rect, Paint paint) {
    _inkRect(rect, paint.style == PaintingStyle.stroke ? _half(paint) : 0.0);
    inner?.drawRect(rect, paint);
  }

  @override
  void drawRRect(RRect rrect, Paint paint) {
    _inkRect(
      rrect.outerRect,
      paint.style == PaintingStyle.stroke ? _half(paint) : 0.0,
    );
    inner?.drawRRect(rrect, paint);
  }

  @override
  void drawDRRect(RRect outer, RRect inner, Paint paint) {
    _inkRect(outer.outerRect);
    this.inner?.drawDRRect(outer, inner, paint);
  }

  @override
  void drawOval(Rect rect, Paint paint) {
    _inkRect(rect, paint.style == PaintingStyle.stroke ? _half(paint) : 0.0);
    inner?.drawOval(rect, paint);
  }

  @override
  void drawCircle(Offset c, double radius, Paint paint) {
    _inkRect(
      Rect.fromCircle(center: c, radius: radius),
      paint.style == PaintingStyle.stroke ? _half(paint) : 0.0,
    );
    inner?.drawCircle(c, radius, paint);
  }

  @override
  void drawArc(
    Rect rect,
    double startAngle,
    double sweepAngle,
    bool useCenter,
    Paint paint,
  ) {
    final path = Path()..addArc(rect, startAngle, sweepAngle);
    _inkPath(path, paint);
    inner?.drawArc(rect, startAngle, sweepAngle, useCenter, paint);
  }

  @override
  void drawPath(Path path, Paint paint) {
    _inkPath(path, paint);
    inner?.drawPath(path, paint);
  }

  @override
  void drawImage(ui.Image image, Offset offset, Paint paint) {
    _inkRect(offset & Size(image.width.toDouble(), image.height.toDouble()));
    inner?.drawImage(image, offset, paint);
  }

  @override
  void drawImageRect(ui.Image image, Rect src, Rect dst, Paint paint) {
    _inkRect(dst);
    inner?.drawImageRect(image, src, dst, paint);
  }

  @override
  void drawImageNine(ui.Image image, Rect center, Rect dst, Paint paint) {
    _inkRect(dst);
    inner?.drawImageNine(image, center, dst, paint);
  }

  @override
  void drawPicture(ui.Picture picture) => inner?.drawPicture(picture);

  @override
  void drawParagraph(ui.Paragraph paragraph, Offset offset) {
    _inkRect(offset & Size(paragraph.longestLine, paragraph.height));
    inner?.drawParagraph(paragraph, offset);
  }

  @override
  void drawPoints(ui.PointMode pointMode, List<Offset> points, Paint paint) {
    final half = math.max(paint.strokeWidth / 2, 0.5);
    if (pointMode == ui.PointMode.points) {
      for (final p in points) {
        _ink(p.dx - half, p.dy - half, p.dx + half, p.dy + half);
      }
    } else if (tracking) {
      final stride = pointMode == ui.PointMode.lines ? 2 : 1;
      for (var i = 0; i + 1 < points.length; i += stride) {
        _inkSegment(points[i], points[i + 1], half);
      }
    }
    inner?.drawPoints(pointMode, points, paint);
  }

  @override
  void drawRawPoints(ui.PointMode pointMode, Float32List points, Paint paint) {
    drawPoints(pointMode, [
      for (var i = 0; i + 1 < points.length; i += 2)
        Offset(points[i], points[i + 1]),
    ], paint);
  }

  @override
  void drawVertices(ui.Vertices vertices, BlendMode blendMode, Paint paint) =>
      inner?.drawVertices(vertices, blendMode, paint);

  @override
  void drawAtlas(
    ui.Image atlas,
    List<RSTransform> transforms,
    List<Rect> rects,
    List<Color>? colors,
    BlendMode? blendMode,
    Rect? cullRect,
    Paint paint,
  ) => inner?.drawAtlas(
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
  ) => inner?.drawRawAtlas(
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
  ) => inner?.drawShadow(path, color, elevation, transparentOccluder);

  /// Canvas members newer than the oldest Flutter this package supports
  /// (`clipRSuperellipse`, `drawRSuperellipse`) are passed through
  /// dynamically, so the class compiles on every supported Flutter.
  @override
  dynamic noSuchMethod(Invocation invocation) {
    final target = inner as dynamic;
    if (target == null) return null;
    final name = invocation.memberName;
    final args = invocation.positionalArguments;
    if (name == #clipRSuperellipse) {
      final aa = invocation.namedArguments[#doAntiAlias] as bool? ?? true;
      return target.clipRSuperellipse(args[0], doAntiAlias: aa);
    }
    if (name == #drawRSuperellipse) {
      try {
        _inkRect((args[0] as dynamic).outerRect as Rect);
      } catch (_) {}
      return target.drawRSuperellipse(args[0], args[1]);
    }
    return super.noSuchMethod(invocation);
  }
}
