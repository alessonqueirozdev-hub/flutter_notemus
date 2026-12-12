// packages/notemus_core/lib/src/vector/notation_canvas.dart
//
// The pure-Dart drawing surface of the road to pure-Dart rendering
// (ADR-006, step 3): what a score painter needs from a canvas, on core value
// types (Offset2D, Rect2D, Affine2D, DlPaint, DlPath, ARGB colours), with no
// dart:ui.
//
// Two implementations:
//
// * [DisplayListBuilder], here: records the drawing into a [DisplayList], the
//   input of the SVG and PDF writers. It holds the whole recording state
//   (transforms, clips, element scopes and their ids, warnings) that
//   package:flutter_notemus's `DisplayListCanvas` used to hold; that class is
//   now a `dart:ui` front end converting Flutter values and forwarding here.
// * `FlutterNotationCanvas` in package:flutter_notemus, which forwards to a
//   `dart:ui` Canvas for on-screen painting.

import 'dart:math' as math;

import '../geometry/geometry.dart';
import 'display_list.dart';
import '../text/text_face.dart';
import 'font/vector_font_set.dart';

/// A drawing surface for score painters, on pure-Dart value types.
///
/// Coordinates are logical units, y down. Text and glyphs are placed by
/// their baseline origin, as in a [DisplayList].
abstract interface class NotationCanvas {
  /// Pushes the current transform and clip.
  void save();

  /// Pops what the matching [save] pushed.
  void restore();

  /// Number of saved states, the initial one included.
  int get saveCount;

  /// Pops states until [saveCount] is [count].
  void restoreToCount(int count);

  /// Moves the origin by ([dx], [dy]).
  void translate(double dx, double dy);

  /// Scales by [sx] horizontally and [sy] (default [sx]) vertically.
  void scale(double sx, [double? sy]);

  /// Rotates clockwise (on screen) by [radians].
  void rotate(double radians);

  /// Multiplies the current transform by [transform].
  void transform(Affine2D transform);

  /// The current transform, from user units to the surface.
  Affine2D get currentTransform;

  /// Intersects the clip with [rect].
  void clipRect(Rect2D rect);

  /// Intersects the clip with [path].
  void clipPath(DlPath path);

  /// Strokes a segment from [p1] to [p2].
  void drawLine(Offset2D p1, Offset2D p2, DlPaint paint);

  /// Fills or strokes [rect].
  void drawRect(Rect2D rect, DlPaint paint);

  /// Fills or strokes the ellipse inscribed in [rect].
  void drawOval(Rect2D rect, DlPaint paint);

  /// Fills or strokes a circle.
  void drawCircle(Offset2D center, double radius, DlPaint paint);

  /// Fills or strokes [rect] with every corner rounded by an ellipse of radii
  /// [radiusX] and [radiusY].
  void drawRoundRect(
    Rect2D rect,
    double radiusX,
    double radiusY,
    DlPaint paint,
  );

  /// Fills or strokes [path].
  void drawPath(DlPath path, DlPaint paint);

  /// Draws one glyph of [fontFamily] (a SMuFL glyph, a chant neume) with its
  /// baseline origin at [origin]. [name] is the glyph's SMuFL name when
  /// known.
  void drawGlyph({
    required int codepoint,
    String? name,
    required String fontFamily,
    required double fontSize,
    required Offset2D origin,
    required int color,
  });

  /// Draws a run of [text] on one line, its first character's baseline
  /// origin at [origin]. [charX] are the x of every UTF-16 code unit relative
  /// to [origin], [width] the run's width, [box] its line box (top of the
  /// ascent to bottom of the descent), all as laid out by the caller.
  void drawText({
    required String text,
    required String fontFamily,
    List<String> fontFallback,
    required double fontSize,
    int fontWeight,
    bool italic,
    double letterSpacing,
    required int color,
    required Offset2D origin,
    List<double>? charX,
    required double width,
    Rect2D? box,
  });

  /// Draws [run], laid out by a [TextFace], with the top-left corner of its
  /// line at [topLeft].
  void drawTextRun(TextRun run, Offset2D topLeft);

  /// Opens a scope: what is drawn until [endElement] belongs to an element
  /// of [kind] (`note`, `rest`, `beam`, ...). [source] gives it a stable id.
  /// A canvas that does not record ignores scopes.
  void beginElement(
    String kind, {
    Object? source,
    String? id,
    Map<String, String> data,
  });

  /// Closes the innermost scope.
  void endElement();
}

class _State {
  Affine2D transform;
  int clip;
  _State(this.transform, this.clip);
  _State copy() => _State(transform, clip);
}

/// A [NotationCanvas] that records into a [DisplayList].
///
/// ```dart
/// final builder = DisplayListBuilder(size: const Size2D(400, 200));
/// builder.drawLine(Offset2D(0, 10), Offset2D(400, 10), const DlPaint(
///   stroke: true, strokeWidth: 1));
/// final list = builder.finish();
/// ```
class DisplayListBuilder implements NotationCanvas {
  /// Creates a recorder for a surface of [size]. [fonts], when given,
  /// supplies glyph outlines so that glyph commands carry their ink box.
  /// [idOf] proposes an id for an element scope's source (for example its
  /// `xmlId`); a taken or missing id falls back to `kind-n`.
  DisplayListBuilder({required this.size, this.fonts, this.idOf});

  /// Size of the recorded surface.
  final Size2D size;

  /// Fonts for glyph ink boxes, or null.
  final VectorFontSet? fonts;

  /// The preferred id of a scope's source, or null.
  final String? Function(Object source)? idOf;

  final List<DlCommand> _commands = [];
  final List<DlClip> _clips = [];
  final List<DlElement> _elements = [];
  final List<String> _warnings = [];
  final List<_State> _stack = [_State(Affine2D.identity, -1)];
  final List<int> _open = [];
  final Map<Object, String> _ids = Map.identity();
  final Set<String> _usedIds = {};
  final Map<String, int> _counters = {};

  _State get _top => _stack.last;
  Affine2D get _t => _top.transform;
  int get _element => _open.isEmpty ? -1 : _open.last;

  /// Index of the active clip in the list's clips, or -1.
  int get currentClip => _top.clip;

  /// Index of the innermost open element scope, or -1.
  int get currentElement => _element;

  /// Records a problem found while drawing (see [DisplayList.warnings]).
  void addWarning(String warning) => _warnings.add(warning);

  /// Ends the recording and returns what was drawn.
  DisplayList finish() {
    if (_open.isNotEmpty) {
      _warnings.add('${_open.length} element scope(s) were never closed');
    }
    return DisplayList(
      size: size,
      commands: List.unmodifiable(_commands),
      clips: List.unmodifiable(_clips),
      elements: List.unmodifiable(_elements),
      warnings: List.unmodifiable(_warnings),
    );
  }

  // ---------------------------------------------------------------------------
  // Element scopes

  @override
  void beginElement(
    String kind, {
    Object? source,
    String? id,
    Map<String, String> data = const {},
  }) {
    final resolved = id ?? _idFor(kind, source);
    final e = DlElement(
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

  @override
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
    if (source != null) candidate = idOf?.call(source);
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
  int get saveCount => _stack.length;

  @override
  void translate(double dx, double dy) =>
      _top.transform = _t.multiply(Affine2D.translation(dx, dy));

  @override
  void scale(double sx, [double? sy]) =>
      _top.transform = _t.multiply(Affine2D.scaling(sx, sy));

  @override
  void rotate(double radians) =>
      _top.transform = _t.multiply(Affine2D.rotation(radians));

  @override
  void transform(Affine2D transform) => _top.transform = _t.multiply(transform);

  @override
  Affine2D get currentTransform => _t;

  /// Replaces the current transform (for a front end whose canvas exposes a
  /// matrix setter, or that must draw in surface coordinates).
  set currentTransform(Affine2D transform) => _top.transform = transform;

  void _clip(DlPath local, {Rect2D? rect}) {
    final t = _t;
    Rect2D? pageRect;
    if (rect != null && t.isAxisAligned) pageRect = t.applyRect(rect);
    _clips.add(
      DlClip(parent: _top.clip, path: local.transformed(t), rect: pageRect),
    );
    _top.clip = _clips.length - 1;
  }

  @override
  void clipRect(Rect2D rect) => _clip(DlPath.rect(rect), rect: rect);

  @override
  void clipPath(DlPath path) => _clip(path);

  /// The clip, intersected with the surface, in surface coordinates.
  Rect2D get destinationClipBounds {
    var l = 0.0, t = 0.0, r = size.width, b = size.height;
    for (var i = _top.clip; i >= 0; i = _clips[i].parent) {
      final c = _clips[i].rect ?? _clips[i].path.controlBounds;
      if (c != null) {
        l = math.max(l, c.left);
        t = math.max(t, c.top);
        r = math.min(r, c.right);
        b = math.min(b, c.bottom);
      }
    }
    return Rect2D.fromLTRB(l, t, r, b);
  }

  // ---------------------------------------------------------------------------
  // Drawing

  void _add(DlCommand c) => _commands.add(c);

  @override
  void drawLine(Offset2D p1, Offset2D p2, DlPaint paint) => _add(
    DlLine(p1, p2, paint, transform: _t, clip: _top.clip, element: _element),
  );

  @override
  void drawRect(Rect2D rect, DlPaint paint) => _add(
    DlRect(rect, paint, transform: _t, clip: _top.clip, element: _element),
  );

  @override
  void drawOval(Rect2D rect, DlPaint paint) => _add(
    DlOval(rect, paint, transform: _t, clip: _top.clip, element: _element),
  );

  @override
  void drawCircle(Offset2D center, double radius, DlPaint paint) => drawOval(
    Rect2D.fromLTRB(
      center.dx - radius,
      center.dy - radius,
      center.dx + radius,
      center.dy + radius,
    ),
    paint,
  );

  @override
  void drawRoundRect(
    Rect2D rect,
    double radiusX,
    double radiusY,
    DlPaint paint,
  ) => addPath(
    DlPath.roundedRect(
      rect,
      tlx: radiusX,
      tly: radiusY,
      trx: radiusX,
      tryy: radiusY,
      brx: radiusX,
      bry: radiusY,
      blx: radiusX,
      bly: radiusY,
    ),
    paint,
    approximated: false,
  );

  @override
  void drawPath(DlPath path, DlPaint paint) =>
      addPath(path, paint, approximated: false);

  /// Records [path]; [approximated] marks a path sampled from a native path
  /// instead of recorded segment by segment.
  void addPath(DlPath path, DlPaint paint, {required bool approximated}) =>
      _add(
        DlPathCommand(
          path,
          paint,
          approximated: approximated,
          transform: _t,
          clip: _top.clip,
          element: _element,
        ),
      );

  @override
  void drawGlyph({
    required int codepoint,
    String? name,
    required String fontFamily,
    required double fontSize,
    required Offset2D origin,
    required int color,
  }) => _add(
    DlGlyph(
      name: name,
      codepoint: codepoint,
      fontFamily: fontFamily,
      fontSize: fontSize,
      origin: origin,
      color: color,
      inkBounds: _glyphInk(fontFamily, codepoint, fontSize, origin),
      transform: _t,
      clip: _top.clip,
      element: _element,
    ),
  );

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
    required Offset2D origin,
    List<double>? charX,
    required double width,
    Rect2D? box,
  }) => _add(
    DlText(
      text: text,
      fontFamily: fontFamily,
      fontFallback: fontFallback,
      fontSize: fontSize,
      fontWeight: fontWeight,
      italic: italic,
      letterSpacing: letterSpacing,
      color: color,
      origin: origin,
      charX: charX,
      width: width,
      box: box == null ? null : _t.applyRect(box),
      transform: _t,
      clip: _top.clip,
      element: _element,
    ),
  );

  @override
  void drawTextRun(TextRun run, Offset2D topLeft) {
    final xs = run.charLeft;
    if (xs.isEmpty) return;
    // As a recorder reads a laid-out line back: the first character's box
    // starts the run, its baseline is the line's, and the run ends at the
    // rightmost box edge.
    final ox = topLeft.dx + xs.first;
    final oy = topLeft.dy + run.baseline;
    final right = topLeft.dx + run.charRight.reduce(math.max);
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
      origin: Offset2D(ox, oy),
      charX: [for (final x in xs) x - xs.first],
      width: right - ox,
      box: Rect2D.fromLTRB(ox, oy - run.ascent, right, oy + run.descent),
    );
  }

  Rect2D? _glyphInk(
    String family,
    int codepoint,
    double fontSize,
    Offset2D origin,
  ) {
    final font = fonts?.resolve(family);
    if (font == null) return null;
    final box = font.outlineForCodepoint(codepoint)?.controlBox;
    if (box == null) return null;
    final s = fontSize / font.unitsPerEm;
    return _t.applyRect(
      Rect2D.fromLTRB(
        origin.dx + box[0] * s,
        origin.dy - box[3] * s,
        origin.dx + box[2] * s,
        origin.dy - box[1] * s,
      ),
    );
  }
}
