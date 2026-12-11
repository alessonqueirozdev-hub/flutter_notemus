// lib/src/export/display_list_canvas.dart
//
// The Flutter side of vector output (ADR-006): a `Canvas` that records what
// the painters draw into a pure-Dart `DisplayList`, a `Path` that remembers
// its segments, and the call-site helpers that let glyphs and words keep
// their identity. On a real canvas every helper does exactly what the call
// site did before, so on-screen painting and the goldens are unchanged.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../rendering/ink_probe_canvas.dart';
import '../rendering/ink_tracking_canvas.dart';

/// Paints [painter] at [offset] on [canvas].
///
/// On a real canvas this is exactly `painter.paint(canvas, offset)`. On a
/// [DisplayListCanvas] the text is recorded instead, with its style, baseline
/// and the position of every character; [glyphName] names the SMuFL glyph
/// when the painter knows it.
void paintTextPainter(
  Canvas canvas,
  TextPainter painter,
  Offset offset, {
  String? glyphName,
}) {
  // Unwrap the ink recorders (`InkProbeCanvas` for slurs, `InkTrackingCanvas`
  // for the floating marks), recording the text's ink on the way, then paint
  // on whatever they wrap.
  if (canvas is InkProbeCanvas) {
    canvas.recordTextPainter(painter, offset, glyphName);
    paintTextPainter(canvas.delegate, painter, offset, glyphName: glyphName);
    return;
  }
  if (canvas is InkTrackingCanvas) {
    canvas.recordText(painter, offset, glyphName: glyphName);
    final inner = canvas.inner;
    if (inner != null) {
      paintTextPainter(inner, painter, offset, glyphName: glyphName);
    }
    return;
  }
  if (canvas is DisplayListCanvas) {
    canvas.drawTextPainter(painter, offset, glyphName: glyphName);
    return;
  }
  painter.paint(canvas, offset);
}

/// A new, empty path for a painter to draw.
///
/// Outside a recording this is `Path()`. While a [DisplayListCanvas] is
/// recording it is a [RecordingPath], so the recorder sees the exact segments
/// (a native `Path` does not expose them). Only use it for paths drawn in the
/// same paint call: a [RecordingPath] cannot be drawn on a real canvas.
Path newPath() => DisplayListCanvas._recording > 0 ? RecordingPath() : Path();

/// A `Canvas` that records drawing commands into a [core.DisplayList].
///
/// Lines, rectangles, ovals, round rectangles, arcs, paths, clips and
/// transforms are recorded as they arrive. Text must come through
/// [paintTextPainter] (a `ui.Paragraph` is opaque); paths through [newPath]
/// for exact segments (other paths are flattened from their `PathMetrics`).
/// Anything that cannot be represented is listed in
/// [core.DisplayList.warnings].
///
/// ```dart
/// final list = DisplayListCanvas.record(size, (canvas) {
///   painter.paint(canvas, size);
/// });
/// ```
class DisplayListCanvas implements Canvas {
  /// Creates a recorder for a surface of [size].
  ///
  /// [glyphFamilies] are the font families whose characters are glyphs (the
  /// music fonts); text in them is recorded as [core.DlGlyph], one per
  /// character. [glyphNameOf] names a glyph from its code point when the
  /// painter did not. [fonts], when given, supplies glyph outlines so that
  /// glyph commands carry their ink box.
  DisplayListCanvas({
    required this.size,
    Set<String> glyphFamilies = const {'bravura', 'greciliae'},
    this.glyphNameOf,
    this.fonts,
  }) : glyphFamilies = {
         for (final f in glyphFamilies) core.VectorFontSet.normalizeFamily(f),
       } {
    _recording++;
  }

  /// Records what [paint] draws on a surface of [size].
  static core.DisplayList record(
    Size size,
    void Function(Canvas canvas) paint, {
    Set<String> glyphFamilies = const {'bravura', 'greciliae'},
    String? Function(int codepoint)? glyphNameOf,
    core.VectorFontSet? fonts,
  }) {
    final canvas = DisplayListCanvas(
      size: size,
      glyphFamilies: glyphFamilies,
      glyphNameOf: glyphNameOf,
      fonts: fonts,
    );
    try {
      paint(canvas);
    } finally {
      canvas._close();
    }
    return canvas.finish();
  }

  /// The recorder [canvas] is, or null for a real canvas.
  static DisplayListCanvas? of(Canvas canvas) => switch (canvas) {
    DisplayListCanvas() => canvas,
    InkProbeCanvas(:final delegate) => of(delegate),
    InkTrackingCanvas(:final inner?) => of(inner),
    _ => null,
  };

  /// Number of recorders currently open (see [newPath]).
  static int _recording = 0;

  /// Size of the recorded surface.
  final Size size;

  /// Normalized families drawn as glyphs.
  final Set<String> glyphFamilies;

  final String? Function(int codepoint)? glyphNameOf;
  final core.VectorFontSet? fonts;

  final List<core.DlCommand> _commands = [];
  final List<core.DlClip> _clips = [];
  final List<core.DlElement> _elements = [];
  final List<String> _warnings = [];
  final List<_State> _stack = [_State(core.Affine2D.identity, -1)];
  final List<int> _open = [];
  final Map<Object, String> _ids = Map.identity();
  final Set<String> _usedIds = {};
  final Map<String, int> _counters = {};
  bool _closed = false;

  _State get _top => _stack.last;
  core.Affine2D get _t => _top.transform;
  int get _element => _open.isEmpty ? -1 : _open.last;

  void _close() {
    if (!_closed) {
      _closed = true;
      _recording--;
    }
  }

  /// Ends the recording and returns what was drawn.
  core.DisplayList finish() {
    _close();
    if (_open.isNotEmpty) {
      _warnings.add('${_open.length} element scope(s) were never closed');
    }
    return core.DisplayList(
      size: core.Size2D(size.width, size.height),
      commands: List.unmodifiable(_commands),
      clips: List.unmodifiable(_clips),
      elements: List.unmodifiable(_elements),
      warnings: List.unmodifiable(_warnings),
    );
  }

  // ---------------------------------------------------------------------------
  // Element scopes

  /// Opens a scope: commands drawn until [endElement] belong to an element
  /// of [kind]. [source] (a `MusicalElement`, a beam group, ...) gives the
  /// element a stable id, its `xmlId` when it has one.
  void beginElement(
    String kind, {
    Object? source,
    String? id,
    Map<String, String> data = const {},
  }) {
    final resolved = id ?? _idFor(kind, source);
    final e = core.DlElement(
      index: _elements.length,
      parent: _element,
      kind: kind,
      id: resolved,
      data: data,
      source: source,
    );
    _elements.add(e);
    _open.add(e.index);
  }

  /// Closes the innermost scope.
  void endElement() {
    if (_open.isEmpty) {
      _warnings.add('endElement() without beginElement()');
      return;
    }
    _open.removeLast();
  }

  /// The id given to [source] (the same object always gets the same id).
  String _idFor(String kind, Object? source) {
    if (source != null) {
      final known = _ids[source];
      if (known != null) return known;
    }
    String? candidate;
    if (source is core.MusicalElement) candidate = source.xmlId;
    if (candidate == null || _usedIds.contains(candidate)) {
      do {
        final n = _counters[kind] = (_counters[kind] ?? 0) + 1;
        candidate = '$kind-$n';
      } while (_usedIds.contains(candidate));
    }
    _usedIds.add(candidate);
    if (source != null) _ids[source] = candidate;
    return candidate;
  }

  // ---------------------------------------------------------------------------
  // State

  @override
  void save() => _stack.add(_top.copy());

  @override
  void saveLayer(Rect? bounds, Paint paint) {
    if (paint.color.a < 1.0) {
      _warnings.add('saveLayer with group opacity is recorded as save()');
    }
    save();
  }

  @override
  void restore() {
    if (_stack.length > 1) _stack.removeLast();
  }

  @override
  void restoreToCount(int count) {
    while (_stack.length > math.max(1, count)) {
      _stack.removeLast();
    }
  }

  @override
  int getSaveCount() => _stack.length;

  @override
  void translate(double dx, double dy) =>
      _top.transform = _t.multiply(core.Affine2D.translation(dx, dy));

  @override
  void scale(double sx, [double? sy]) =>
      _top.transform = _t.multiply(core.Affine2D.scaling(sx, sy));

  @override
  void rotate(double radians) =>
      _top.transform = _t.multiply(core.Affine2D.rotation(radians));

  @override
  void skew(double sx, double sy) =>
      _top.transform = _t.multiply(core.Affine2D(1, sy, sx, 1, 0, 0));

  @override
  void transform(Float64List matrix4) =>
      _top.transform = _t.multiply(core.Affine2D.fromMatrix4(matrix4));

  @override
  Float64List getTransform() {
    final t = _t;
    return Float64List.fromList([
      t.a, t.b, 0, 0, //
      t.c, t.d, 0, 0, //
      0, 0, 1, 0, //
      t.e, t.f, 0, 1,
    ]);
  }

  void _clip(core.DlPath local, {Rect? rect, bool difference = false}) {
    if (difference) {
      _warnings.add('ClipOp.difference is not recorded');
      return;
    }
    final t = _t;
    core.Rect2D? pageRect;
    if (rect != null && t.isAxisAligned) {
      pageRect = t.applyRect(_r(rect));
    }
    _clips.add(
      core.DlClip(
        parent: _top.clip,
        path: local.transformed(t),
        rect: pageRect,
      ),
    );
    _top.clip = _clips.length - 1;
  }

  @override
  void clipRect(
    Rect rect, {
    ui.ClipOp clipOp = ui.ClipOp.intersect,
    bool doAntiAlias = true,
  }) => _clip(
    core.DlPath.rect(_r(rect)),
    rect: rect,
    difference: clipOp == ui.ClipOp.difference,
  );

  @override
  void clipRRect(RRect rrect, {bool doAntiAlias = true}) =>
      _clip(_rrectPath(rrect));

  @override
  void clipPath(Path path, {bool doAntiAlias = true}) =>
      _clip(_pathOf(path).$1);

  @override
  Rect getLocalClipBounds() {
    final page = getDestinationClipBounds();
    final t = _t;
    if (!t.isAxisAligned || t.a == 0 || t.d == 0) return page;
    final l = (page.left - t.e) / t.a, r = (page.right - t.e) / t.a;
    final tp = (page.top - t.f) / t.d, b = (page.bottom - t.f) / t.d;
    return Rect.fromLTRB(
      math.min(l, r),
      math.min(tp, b),
      math.max(l, r),
      math.max(tp, b),
    );
  }

  @override
  Rect getDestinationClipBounds() {
    var bounds = Offset.zero & size;
    for (var i = _top.clip; i >= 0; i = _clips[i].parent) {
      final b = _clips[i].rect ?? _clips[i].path.controlBounds;
      if (b != null) {
        bounds = bounds.intersect(
          Rect.fromLTRB(b.left, b.top, b.right, b.bottom),
        );
      }
    }
    return bounds;
  }

  // ---------------------------------------------------------------------------
  // Drawing

  void _add(core.DlCommand c) => _commands.add(c);

  @override
  void drawColor(Color color, BlendMode blendMode) =>
      drawRect(Offset.zero & size, Paint()..color = color);

  @override
  void drawPaint(Paint paint) {
    // Covers the whole surface, whatever the transform.
    final saved = _top.transform;
    _top.transform = core.Affine2D.identity;
    drawRect(Offset.zero & size, Paint()..color = paint.color);
    _top.transform = saved;
  }

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) => _add(
    core.DlLine(
      core.Offset2D(p1.dx, p1.dy),
      core.Offset2D(p2.dx, p2.dy),
      _paint(paint, forceStroke: true),
      transform: _t,
      clip: _top.clip,
      element: _element,
    ),
  );

  @override
  void drawRect(Rect rect, Paint paint) => _add(
    core.DlRect(
      _r(rect),
      _paint(paint),
      transform: _t,
      clip: _top.clip,
      element: _element,
    ),
  );

  @override
  void drawOval(Rect rect, Paint paint) => _add(
    core.DlOval(
      _r(rect),
      _paint(paint),
      transform: _t,
      clip: _top.clip,
      element: _element,
    ),
  );

  @override
  void drawCircle(Offset c, double radius, Paint paint) =>
      drawOval(Rect.fromCircle(center: c, radius: radius), paint);

  @override
  void drawRRect(RRect rrect, Paint paint) =>
      _addPath(_rrectPath(rrect), paint);

  @override
  void drawDRRect(RRect outer, RRect inner, Paint paint) => _addPath(
    core.DlPath([
      ..._rrectPath(outer).segments,
      ..._rrectPath(inner).segments,
    ], evenOdd: true),
    paint,
  );

  @override
  void drawArc(
    Rect rect,
    double startAngle,
    double sweepAngle,
    bool useCenter,
    Paint paint,
  ) {
    final segs = <core.DlPathSegment>[];
    if (useCenter) segs.add(core.DlMoveTo(rect.center.dx, rect.center.dy));
    _arcSegments(segs, rect, startAngle, sweepAngle, moveFirst: !useCenter);
    if (useCenter) segs.add(const core.DlClose());
    _addPath(core.DlPath(segs), paint);
  }

  @override
  void drawPath(Path path, Paint paint) {
    final (dl, exact) = _pathOf(path);
    _addPath(dl, paint, approximated: !exact);
  }

  void _addPath(core.DlPath path, Paint paint, {bool approximated = false}) =>
      _add(
        core.DlPathCommand(
          path,
          _paint(paint),
          approximated: approximated,
          transform: _t,
          clip: _top.clip,
          element: _element,
        ),
      );

  @override
  void drawPoints(ui.PointMode pointMode, List<Offset> points, Paint paint) {
    switch (pointMode) {
      case ui.PointMode.points:
        final r = math.max(paint.strokeWidth, 1.0) / 2;
        for (final p in points) {
          if (paint.strokeCap == StrokeCap.round) {
            drawCircle(p, r, Paint()..color = paint.color);
          } else {
            drawRect(
              Rect.fromCircle(center: p, radius: r),
              Paint()..color = paint.color,
            );
          }
        }
      case ui.PointMode.lines:
        for (var i = 0; i + 1 < points.length; i += 2) {
          drawLine(points[i], points[i + 1], paint);
        }
      case ui.PointMode.polygon:
        if (points.isEmpty) return;
        _add(
          core.DlPathCommand(
            core.DlPath([
              core.DlMoveTo(points.first.dx, points.first.dy),
              for (final p in points.skip(1)) core.DlLineTo(p.dx, p.dy),
            ]),
            _paint(paint, forceStroke: true),
            transform: _t,
            clip: _top.clip,
            element: _element,
          ),
        );
    }
  }

  @override
  void drawRawPoints(ui.PointMode pointMode, Float32List points, Paint paint) =>
      drawPoints(pointMode, [
        for (var i = 0; i + 1 < points.length; i += 2)
          Offset(points[i], points[i + 1]),
      ], paint);

  @override
  void drawParagraph(ui.Paragraph paragraph, Offset offset) {
    _warnings.add(
      'drawParagraph at $offset: a ui.Paragraph is opaque; paint text '
      'through paintTextPainter() to record it',
    );
  }

  @override
  void drawImage(ui.Image image, Offset offset, Paint paint) =>
      _warnings.add('drawImage is not recorded');

  @override
  void drawImageRect(ui.Image image, Rect src, Rect dst, Paint paint) =>
      _warnings.add('drawImageRect is not recorded');

  @override
  void drawImageNine(ui.Image image, Rect center, Rect dst, Paint paint) =>
      _warnings.add('drawImageNine is not recorded');

  @override
  void drawPicture(ui.Picture picture) =>
      _warnings.add('drawPicture is not recorded');

  @override
  void drawVertices(ui.Vertices vertices, BlendMode blendMode, Paint paint) =>
      _warnings.add('drawVertices is not recorded');

  @override
  void drawAtlas(
    ui.Image atlas,
    List<RSTransform> transforms,
    List<Rect> rects,
    List<Color>? colors,
    BlendMode? blendMode,
    Rect? cullRect,
    Paint paint,
  ) => _warnings.add('drawAtlas is not recorded');

  @override
  void drawRawAtlas(
    ui.Image atlas,
    Float32List rstTransforms,
    Float32List rects,
    Int32List? colors,
    BlendMode? blendMode,
    Rect? cullRect,
    Paint paint,
  ) => _warnings.add('drawRawAtlas is not recorded');

  @override
  void drawShadow(
    Path path,
    Color color,
    double elevation,
    bool transparentOccluder,
  ) => _warnings.add('drawShadow is not recorded');

  /// Members added to `Canvas` after this class was written (for example
  /// `drawRSuperellipse`) are reported instead of breaking the build.
  @override
  dynamic noSuchMethod(Invocation invocation) {
    _warnings.add('Canvas.${invocation.memberName.toString()} is not recorded');
    return null;
  }

  // ---------------------------------------------------------------------------
  // Text

  /// Records a laid-out [painter] painted at [offset] (see
  /// [paintTextPainter]).
  void drawTextPainter(
    TextPainter painter,
    Offset offset, {
    String? glyphName,
  }) {
    final span = painter.text;
    if (span == null) return;
    final leaves = <(String, TextStyle, int)>[];
    var index = 0;
    void walk(InlineSpan s, TextStyle inherited) {
      if (s is TextSpan) {
        final style = s.style == null ? inherited : inherited.merge(s.style);
        final text = s.text;
        if (text != null && text.isNotEmpty) {
          leaves.add((text, style, index));
          index += text.length;
        }
        for (final child in s.children ?? const <InlineSpan>[]) {
          walk(child, style);
        }
      } else {
        // Placeholders (WidgetSpan) take one code unit and draw nothing here.
        index += 1;
        _warnings.add('A non-text InlineSpan is not recorded');
      }
    }

    walk(span, const TextStyle());
    if (leaves.isEmpty) return;
    final lines = painter.computeLineMetrics();
    for (final (text, style, start) in leaves) {
      _recordLeaf(painter, offset, text, style, start, lines, glyphName);
    }
  }

  void _recordLeaf(
    TextPainter painter,
    Offset offset,
    String text,
    TextStyle style,
    int start,
    List<ui.LineMetrics> lines,
    String? glyphName,
  ) {
    final family = style.fontFamily ?? '';
    final fallback = style.fontFamilyFallback ?? const <String>[];
    final fontSize = painter.textScaler.scale(style.fontSize ?? 14.0);
    final color =
        (style.foreground?.color ?? style.color ?? const Color(0xFF000000))
            .toARGB32();
    final isGlyph = glyphFamilies.contains(
      core.VectorFontSet.normalizeFamily(family),
    );

    // Position of every code unit, grouped into runs on one line.
    final runs =
        <
          ({
            int line,
            double baseline,
            List<double> xs,
            List<double> rs,
            int from,
          })
        >[];
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      final pair = unit >= 0xD800 && unit <= 0xDBFF && i + 1 < text.length;
      final boxes = painter.getBoxesForSelection(
        TextSelection(
          baseOffset: start + i,
          extentOffset: start + i + (pair ? 2 : 1),
        ),
      );
      if (boxes.isEmpty) {
        if (pair) i++;
        continue;
      }
      final box = boxes.first;
      final cy = (box.top + box.bottom) / 2;
      var line = 0;
      for (var k = 0; k < lines.length; k++) {
        final top = lines[k].baseline - lines[k].ascent;
        if (cy >= top && cy <= top + lines[k].height) {
          line = k;
          break;
        }
      }
      final baseline = lines.isEmpty
          ? painter.computeDistanceToActualBaseline(TextBaseline.alphabetic)
          : lines[line].baseline;
      final x = box.left;
      if (runs.isEmpty || runs.last.line != line) {
        runs.add((line: line, baseline: baseline, xs: [], rs: [], from: i));
      }
      runs.last.xs.add(x);
      runs.last.rs.add(box.right);
      if (pair) {
        runs.last.xs.add(x);
        runs.last.rs.add(box.right);
        i++;
      }
    }

    for (final run in runs) {
      final runText = text.substring(run.from, run.from + run.xs.length);
      final ox = offset.dx + run.xs.first;
      final oy = offset.dy + run.baseline;
      if (isGlyph) {
        var k = 0;
        for (final cp in runText.runes) {
          final x = offset.dx + run.xs[k];
          k += cp > 0xFFFF ? 2 : 1;
          final name = runText.length <= 2 && glyphName != null
              ? glyphName
              : glyphNameOf?.call(cp);
          _add(
            core.DlGlyph(
              name: name,
              codepoint: cp,
              fontFamily: family,
              fontSize: fontSize,
              origin: core.Offset2D(x, oy),
              color: color,
              inkBounds: _glyphInk(family, cp, fontSize, x, oy),
              transform: _t,
              clip: _top.clip,
              element: _element,
            ),
          );
        }
        continue;
      }
      final xs = [for (final x in run.xs) x - run.xs.first];
      final line = run.line < lines.length ? lines[run.line] : null;
      final top = line == null ? oy - fontSize : oy - line.ascent;
      final bottom = line == null ? oy : oy + line.descent;
      final right = offset.dx + run.rs.reduce(math.max);
      _add(
        core.DlText(
          text: runText,
          fontFamily: family,
          fontFallback: fallback,
          fontSize: fontSize,
          fontWeight: style.fontWeight?.value ?? 400,
          italic: style.fontStyle == FontStyle.italic,
          letterSpacing: style.letterSpacing ?? 0,
          color: color,
          origin: core.Offset2D(ox, oy),
          charX: xs,
          width: right - ox,
          box: _t.applyRect(core.Rect2D.fromLTRB(ox, top, right, bottom)),
          transform: _t,
          clip: _top.clip,
          element: _element,
        ),
      );
    }
  }

  core.Rect2D? _glyphInk(
    String family,
    int codepoint,
    double fontSize,
    double x,
    double baselineY,
  ) {
    final font = fonts?.resolve(family);
    if (font == null) return null;
    final box = font.outlineForCodepoint(codepoint)?.controlBox;
    if (box == null) return null;
    final s = fontSize / font.unitsPerEm;
    return _t.applyRect(
      core.Rect2D.fromLTRB(
        x + box[0] * s,
        baselineY - box[3] * s,
        x + box[2] * s,
        baselineY - box[1] * s,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Conversions

  static core.Rect2D _r(Rect r) =>
      core.Rect2D.fromLTRB(r.left, r.top, r.right, r.bottom);

  static core.DlPaint _paint(Paint p, {bool forceStroke = false}) =>
      core.DlPaint(
        color: p.color.toARGB32(),
        stroke: forceStroke || p.style == PaintingStyle.stroke,
        strokeWidth: p.strokeWidth,
        cap: switch (p.strokeCap) {
          StrokeCap.butt => core.DlStrokeCap.butt,
          StrokeCap.round => core.DlStrokeCap.round,
          StrokeCap.square => core.DlStrokeCap.square,
        },
        join: switch (p.strokeJoin) {
          StrokeJoin.miter => core.DlStrokeJoin.miter,
          StrokeJoin.round => core.DlStrokeJoin.round,
          StrokeJoin.bevel => core.DlStrokeJoin.bevel,
        },
        miterLimit: p.strokeMiterLimit,
      );

  static core.DlPath _rrectPath(RRect r) => core.DlPath.roundedRect(
    core.Rect2D.fromLTRB(r.left, r.top, r.right, r.bottom),
    tlx: r.tlRadiusX,
    tly: r.tlRadiusY,
    trx: r.trRadiusX,
    tryy: r.trRadiusY,
    brx: r.brRadiusX,
    bry: r.brRadiusY,
    blx: r.blRadiusX,
    bly: r.blRadiusY,
  );

  /// The segments of [path] and whether they are exact.
  (core.DlPath, bool) _pathOf(Path path) {
    if (path is RecordingPath && path._exact) {
      return (
        core.DlPath(
          List.unmodifiable(path._segments),
          evenOdd: path.fillType == PathFillType.evenOdd,
        ),
        true,
      );
    }
    final native = path is RecordingPath ? path._native : path;
    return (_flatten(native), false);
  }

  /// Samples [path] into straight segments (about 0.25 units apart).
  static core.DlPath _flatten(Path path) {
    final segs = <core.DlPathSegment>[];
    for (final metric in path.computeMetrics()) {
      final n = math.max(1, (metric.length / 0.25).ceil());
      for (var i = 0; i <= n; i++) {
        final t = metric.getTangentForOffset(metric.length * i / n);
        if (t == null) continue;
        final p = t.position;
        segs.add(
          i == 0 ? core.DlMoveTo(p.dx, p.dy) : core.DlLineTo(p.dx, p.dy),
        );
      }
      if (metric.isClosed) segs.add(const core.DlClose());
    }
    return core.DlPath(segs, evenOdd: path.fillType == PathFillType.evenOdd);
  }
}

class _State {
  core.Affine2D transform;
  int clip;
  _State(this.transform, this.clip);
  _State copy() => _State(transform, clip);
}

/// Appends cubic arcs for an ellipse arc inscribed in [rect], from
/// [startAngle] sweeping [sweepAngle] (radians, clockwise on screen).
void _arcSegments(
  List<core.DlPathSegment> out,
  Rect rect,
  double startAngle,
  double sweepAngle, {
  required bool moveFirst,
}) {
  final cx = rect.center.dx, cy = rect.center.dy;
  final rx = rect.width / 2, ry = rect.height / 2;
  final n = math.max(1, (sweepAngle.abs() / (math.pi / 2)).ceil());
  final step = sweepAngle / n;
  final k = 4 / 3 * math.tan(step / 4);
  var a = startAngle;
  final sx = cx + rx * math.cos(a), sy = cy + ry * math.sin(a);
  if (moveFirst) {
    out.add(core.DlMoveTo(sx, sy));
  } else {
    out.add(core.DlLineTo(sx, sy));
  }
  for (var i = 0; i < n; i++) {
    final b = a + step;
    final x1 = cx + rx * (math.cos(a) - k * math.sin(a));
    final y1 = cy + ry * (math.sin(a) + k * math.cos(a));
    final x2 = cx + rx * (math.cos(b) + k * math.sin(b));
    final y2 = cy + ry * (math.sin(b) - k * math.cos(b));
    out.add(
      core.DlCubicTo(
        x1,
        y1,
        x2,
        y2,
        cx + rx * math.cos(b),
        cy + ry * math.sin(b),
      ),
    );
    a = b;
  }
}

/// A `Path` that remembers its segments, so a [DisplayListCanvas] can record
/// them exactly. It keeps a native path for geometry queries.
///
/// Created by [newPath] while a recording is open. It cannot be drawn on a
/// real canvas (the engine only accepts its own paths).
class RecordingPath implements Path {
  RecordingPath();

  final Path _native = Path();
  final List<core.DlPathSegment> _segments = [];
  bool _exact = true;
  double _x = 0, _y = 0;
  double _startX = 0, _startY = 0;

  /// The recorded segments.
  List<core.DlPathSegment> get segments => List.unmodifiable(_segments);

  /// False when an operation could not be recorded exactly (the recorder then
  /// flattens the native path instead).
  bool get isExact => _exact;

  @override
  PathFillType get fillType => _native.fillType;

  @override
  set fillType(PathFillType value) => _native.fillType = value;

  void _seg(core.DlPathSegment s, double x, double y) {
    _segments.add(s);
    _x = x;
    _y = y;
  }

  @override
  void moveTo(double x, double y) {
    _native.moveTo(x, y);
    _seg(core.DlMoveTo(x, y), x, y);
    _startX = x;
    _startY = y;
  }

  @override
  void relativeMoveTo(double dx, double dy) => moveTo(_x + dx, _y + dy);

  @override
  void lineTo(double x, double y) {
    _native.lineTo(x, y);
    _seg(core.DlLineTo(x, y), x, y);
  }

  @override
  void relativeLineTo(double dx, double dy) => lineTo(_x + dx, _y + dy);

  @override
  void quadraticBezierTo(double x1, double y1, double x2, double y2) {
    _native.quadraticBezierTo(x1, y1, x2, y2);
    _seg(core.DlQuadTo(x1, y1, x2, y2), x2, y2);
  }

  @override
  void relativeQuadraticBezierTo(double x1, double y1, double x2, double y2) =>
      quadraticBezierTo(_x + x1, _y + y1, _x + x2, _y + y2);

  @override
  void cubicTo(
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
  ) {
    _native.cubicTo(x1, y1, x2, y2, x3, y3);
    _seg(core.DlCubicTo(x1, y1, x2, y2, x3, y3), x3, y3);
  }

  @override
  void relativeCubicTo(
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
  ) => cubicTo(_x + x1, _y + y1, _x + x2, _y + y2, _x + x3, _y + y3);

  @override
  void conicTo(double x1, double y1, double x2, double y2, double w) {
    _native.conicTo(x1, y1, x2, y2, w);
    // A cubic through the conic's ends whose handles follow its control
    // point: exact for w == 1 (a quadratic), close for circular arcs.
    final k = 4 * w / (3 * (1 + w));
    _seg(
      core.DlCubicTo(
        _x + (x1 - _x) * k,
        _y + (y1 - _y) * k,
        x2 + (x1 - x2) * k,
        y2 + (y1 - y2) * k,
        x2,
        y2,
      ),
      x2,
      y2,
    );
  }

  @override
  void relativeConicTo(double x1, double y1, double x2, double y2, double w) =>
      conicTo(_x + x1, _y + y1, _x + x2, _y + y2, w);

  @override
  void arcTo(
    Rect rect,
    double startAngle,
    double sweepAngle,
    bool forceMoveTo,
  ) {
    _native.arcTo(rect, startAngle, sweepAngle, forceMoveTo);
    final before = _segments.length;
    _arcSegments(
      _segments,
      rect,
      startAngle,
      sweepAngle,
      moveFirst: forceMoveTo || _segments.isEmpty,
    );
    _syncPen(before);
  }

  @override
  void arcToPoint(
    Offset arcEnd, {
    Radius radius = Radius.zero,
    double rotation = 0.0,
    bool largeArc = false,
    bool clockwise = true,
  }) {
    _native.arcToPoint(
      arcEnd,
      radius: radius,
      rotation: rotation,
      largeArc: largeArc,
      clockwise: clockwise,
    );
    _exact = false;
    _x = arcEnd.dx;
    _y = arcEnd.dy;
  }

  @override
  void relativeArcToPoint(
    Offset arcEndDelta, {
    Radius radius = Radius.zero,
    double rotation = 0.0,
    bool largeArc = false,
    bool clockwise = true,
  }) => arcToPoint(
    Offset(_x, _y) + arcEndDelta,
    radius: radius,
    rotation: rotation,
    largeArc: largeArc,
    clockwise: clockwise,
  );

  void _syncPen(int from) {
    for (var i = _segments.length - 1; i >= from; i--) {
      final s = _segments[i];
      switch (s) {
        case core.DlMoveTo():
          _x = s.x;
          _y = s.y;
          _startX = s.x;
          _startY = s.y;
          return;
        case core.DlLineTo():
          _x = s.x;
          _y = s.y;
          return;
        case core.DlQuadTo():
          _x = s.x;
          _y = s.y;
          return;
        case core.DlCubicTo():
          _x = s.x;
          _y = s.y;
          return;
        case core.DlClose():
          continue;
      }
    }
  }

  void _addAll(core.DlPath p) {
    final before = _segments.length;
    _segments.addAll(p.segments);
    _syncPen(before);
  }

  @override
  void addRect(Rect rect) {
    _native.addRect(rect);
    _addAll(core.DlPath.rect(DisplayListCanvas._r(rect)));
  }

  @override
  void addOval(Rect oval) {
    _native.addOval(oval);
    _addAll(core.DlPath.oval(DisplayListCanvas._r(oval)));
  }

  @override
  void addArc(Rect oval, double startAngle, double sweepAngle) {
    _native.addArc(oval, startAngle, sweepAngle);
    final before = _segments.length;
    _arcSegments(_segments, oval, startAngle, sweepAngle, moveFirst: true);
    _syncPen(before);
  }

  @override
  void addPolygon(List<Offset> points, bool close) {
    _native.addPolygon(points, close);
    if (points.isEmpty) return;
    _addAll(
      core.DlPath([
        core.DlMoveTo(points.first.dx, points.first.dy),
        for (final p in points.skip(1)) core.DlLineTo(p.dx, p.dy),
        if (close) const core.DlClose(),
      ]),
    );
  }

  @override
  void addRRect(RRect rrect) {
    _native.addRRect(rrect);
    _addAll(DisplayListCanvas._rrectPath(rrect));
  }

  @override
  void addPath(Path path, Offset offset, {Float64List? matrix4}) {
    _native.addPath(
      path is RecordingPath ? path._native : path,
      offset,
      matrix4: matrix4,
    );
    _addAll(_segmentsOf(path, offset, matrix4));
  }

  @override
  void extendWithPath(Path path, Offset offset, {Float64List? matrix4}) {
    _native.extendWithPath(
      path is RecordingPath ? path._native : path,
      offset,
      matrix4: matrix4,
    );
    final segs = _segmentsOf(path, offset, matrix4).segments;
    // The first move becomes a line from the current point.
    _addAll(
      core.DlPath([
        for (var i = 0; i < segs.length; i++)
          if (i == 0 && segs[i] is core.DlMoveTo)
            core.DlLineTo(
              (segs[i] as core.DlMoveTo).x,
              (segs[i] as core.DlMoveTo).y,
            )
          else
            segs[i],
      ]),
    );
  }

  core.DlPath _segmentsOf(Path path, Offset offset, Float64List? matrix4) {
    core.DlPath p;
    if (path is RecordingPath && path._exact) {
      p = core.DlPath(path._segments);
    } else {
      _exact = _exact && path is RecordingPath && path._exact;
      p = DisplayListCanvas._flatten(
        path is RecordingPath ? path._native : path,
      );
    }
    var t = core.Affine2D.translation(offset.dx, offset.dy);
    if (matrix4 != null) t = core.Affine2D.fromMatrix4(matrix4).multiply(t);
    return p.transformed(t);
  }

  @override
  void close() {
    _native.close();
    _segments.add(const core.DlClose());
    _x = _startX;
    _y = _startY;
  }

  @override
  void reset() {
    _native.reset();
    _segments.clear();
    _exact = true;
    _x = _y = _startX = _startY = 0;
  }

  @override
  bool contains(Offset point) => _native.contains(point);

  @override
  Path shift(Offset offset) => _copyTransformed(
    core.Affine2D.translation(offset.dx, offset.dy),
    _native.shift(offset),
  );

  @override
  Path transform(Float64List matrix4) => _copyTransformed(
    core.Affine2D.fromMatrix4(matrix4),
    _native.transform(matrix4),
  );

  Path _copyTransformed(core.Affine2D t, Path native) {
    final copy = RecordingPath();
    copy._native.addPath(native, Offset.zero);
    copy._native.fillType = _native.fillType;
    copy._segments.addAll(core.DlPath(_segments).transformed(t).segments);
    copy._exact = _exact;
    copy._syncPen(0);
    return copy;
  }

  @override
  Rect getBounds() => _native.getBounds();

  @override
  ui.PathMetrics computeMetrics({bool forceClosed = false}) =>
      _native.computeMetrics(forceClosed: forceClosed);

  /// Members added to `Path` later (for example `addRSuperellipse`) mark the
  /// path inexact; the recorder then flattens it.
  @override
  dynamic noSuchMethod(Invocation invocation) {
    _exact = false;
    return null;
  }
}

/// The element kind written for [element] in the element map and in SVG
/// `class` attributes (`note`, `rest`, `clef`, ...).
String notemusElementKind(Object element) => switch (element) {
  core.Note() => 'note',
  core.Rest() => 'rest',
  core.Chord() => 'chord',
  core.Clef() => 'clef',
  core.KeySignature() => 'keySignature',
  core.TimeSignature() => 'timeSignature',
  core.Barline() => 'barline',
  core.Dynamic() => 'dynamic',
  core.Tuplet() => 'tuplet',
  core.Articulation() => 'articulation',
  core.Ornament() => 'ornament',
  core.Breath() => 'breath',
  core.Caesura() => 'caesura',
  core.TempoMark() => 'tempo',
  core.MetronomeMark() => 'tempo',
  core.ChordSymbol() => 'chordSymbol',
  core.MusicText() => 'text',
  core.RepeatMark() => 'repeat',
  core.VoltaBracket() => 'volta',
  core.OctaveMark() => 'octave',
  core.Cluster() => 'cluster',
  core.HarmonicLabel() => 'harmony',
  core.FiguredBass() => 'figuredBass',
  core.PlayingTechnique() => 'technique',
  core.Line() => 'line',
  core.MeasureSpace() => 'space',
  core.Space() => 'space',
  _ => 'element',
};

/// `data-*` attributes for a note, a rest or a chord: pitch and duration.
Map<String, String> notemusElementData(Object element) => switch (element) {
  core.Note(:final pitch, :final duration) => {
    'pitch':
        '${pitch.step}${pitch.alter == 0
            ? ''
            : pitch.alter > 0
            ? '#' * pitch.alter.round()
            : 'b' * (-pitch.alter).round()}${pitch.octave}',
    'duration': duration.type.name,
  },
  core.Rest(:final duration) => {'duration': duration.type.name},
  core.Chord(:final notes) => {
    'pitches': [
      for (final n in notes) '${n.pitch.step}${n.pitch.octave}',
    ].join(' '),
  },
  _ => const {},
};
