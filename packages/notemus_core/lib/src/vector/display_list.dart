// packages/notemus_core/lib/src/vector/display_list.dart
//
// The renderer-agnostic display list: what a painter drew, in pure-Dart
// values, so that SVG and PDF writers (and the engraving bench) can read it
// without Flutter. See doc/adr/ADR-006-vector-output-through-a-display-list.md.

import 'dart:math' as math;

import '../geometry/geometry.dart';

/// A 2D affine transform, in the order SVG writes it:
/// `x' = a*x + c*y + e`, `y' = b*x + d*y + f`.
class Affine2D {
  final double a, b, c, d, e, f;

  const Affine2D(this.a, this.b, this.c, this.d, this.e, this.f);

  /// The identity transform.
  static const Affine2D identity = Affine2D(1, 0, 0, 1, 0, 0);

  /// A translation.
  const Affine2D.translation(double dx, double dy)
    : a = 1,
      b = 0,
      c = 0,
      d = 1,
      e = dx,
      f = dy;

  /// A scale about the origin.
  const Affine2D.scaling(double sx, [double? sy])
    : a = sx,
      b = 0,
      c = 0,
      d = sy ?? sx,
      e = 0,
      f = 0;

  /// A rotation about the origin by [radians] (clockwise on a y-down canvas).
  factory Affine2D.rotation(double radians) {
    final cos = math.cos(radians);
    final sin = math.sin(radians);
    return Affine2D(cos, sin, -sin, cos, 0, 0);
  }

  /// Builds a transform from a 4x4 column-major matrix (Flutter's
  /// `Matrix4.storage` / `Canvas.transform` layout), keeping its 2D part.
  factory Affine2D.fromMatrix4(List<double> m) =>
      Affine2D(m[0], m[1], m[4], m[5], m[12], m[13]);

  /// `this * other`: applies [other] first, then this.
  Affine2D multiply(Affine2D o) => Affine2D(
    a * o.a + c * o.b,
    b * o.a + d * o.b,
    a * o.c + c * o.d,
    b * o.c + d * o.d,
    a * o.e + c * o.f + e,
    b * o.e + d * o.f + f,
  );

  /// Maps a point.
  Offset2D apply(Offset2D p) =>
      Offset2D(a * p.dx + c * p.dy + e, b * p.dx + d * p.dy + f);

  /// Maps the point (x, y).
  Offset2D applyXY(double x, double y) =>
      Offset2D(a * x + c * y + e, b * x + d * y + f);

  /// The axis-aligned box around [r] once mapped.
  Rect2D applyRect(Rect2D r) {
    if (isTranslation) return r.translate(e, f);
    final p1 = applyXY(r.left, r.top);
    final p2 = applyXY(r.right, r.top);
    final p3 = applyXY(r.left, r.bottom);
    final p4 = applyXY(r.right, r.bottom);
    return Rect2D.fromLTRB(
      math.min(math.min(p1.dx, p2.dx), math.min(p3.dx, p4.dx)),
      math.min(math.min(p1.dy, p2.dy), math.min(p3.dy, p4.dy)),
      math.max(math.max(p1.dx, p2.dx), math.max(p3.dx, p4.dx)),
      math.max(math.max(p1.dy, p2.dy), math.max(p3.dy, p4.dy)),
    );
  }

  /// True when the transform only translates.
  bool get isTranslation => a == 1 && b == 0 && c == 0 && d == 1;

  /// True for the identity.
  bool get isIdentity => isTranslation && e == 0 && f == 0;

  /// True when the transform keeps axes aligned (no rotation or skew).
  bool get isAxisAligned => b == 0 && c == 0;

  /// The mean scale factor (sqrt of the absolute determinant).
  double get meanScale => math.sqrt((a * d - b * c).abs());

  @override
  bool operator ==(Object other) =>
      other is Affine2D &&
      other.a == a &&
      other.b == b &&
      other.c == c &&
      other.d == d &&
      other.e == e &&
      other.f == f;

  @override
  int get hashCode => Object.hash(a, b, c, d, e, f);

  @override
  String toString() => 'Affine2D($a, $b, $c, $d, $e, $f)';
}

/// How a stroke ends.
enum DlStrokeCap { butt, round, square }

/// How two stroke segments meet.
enum DlStrokeJoin { miter, round, bevel }

/// Fill or stroke parameters of a command.
class DlPaint {
  /// Colour as 0xAARRGGBB.
  final int color;

  /// True to stroke the outline, false to fill it.
  final bool stroke;

  /// Stroke width in user units; 0 means a hairline (one device pixel).
  final double strokeWidth;

  final DlStrokeCap cap;
  final DlStrokeJoin join;
  final double miterLimit;

  const DlPaint({
    this.color = 0xFF000000,
    this.stroke = false,
    this.strokeWidth = 0,
    this.cap = DlStrokeCap.butt,
    this.join = DlStrokeJoin.miter,
    this.miterLimit = 4,
  });

  /// Alpha channel, 0..255.
  int get alpha => (color >> 24) & 0xFF;

  /// True when nothing would be painted.
  bool get isInvisible => alpha == 0;

  /// `#rrggbb`.
  String get hexRgb =>
      '#${(color & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  @override
  bool operator ==(Object other) =>
      other is DlPaint &&
      other.color == color &&
      other.stroke == stroke &&
      other.strokeWidth == strokeWidth &&
      other.cap == cap &&
      other.join == join &&
      other.miterLimit == miterLimit;

  @override
  int get hashCode =>
      Object.hash(color, stroke, strokeWidth, cap, join, miterLimit);
}

/// One segment of a [DlPath].
sealed class DlPathSegment {
  const DlPathSegment();
}

/// Starts a new contour at (x, y).
final class DlMoveTo extends DlPathSegment {
  final double x, y;
  const DlMoveTo(this.x, this.y);
}

/// A straight segment to (x, y).
final class DlLineTo extends DlPathSegment {
  final double x, y;
  const DlLineTo(this.x, this.y);
}

/// A quadratic Bézier to (x, y) with control point (x1, y1).
final class DlQuadTo extends DlPathSegment {
  final double x1, y1, x, y;
  const DlQuadTo(this.x1, this.y1, this.x, this.y);
}

/// A cubic Bézier to (x, y) with control points (x1, y1) and (x2, y2).
final class DlCubicTo extends DlPathSegment {
  final double x1, y1, x2, y2, x, y;
  const DlCubicTo(this.x1, this.y1, this.x2, this.y2, this.x, this.y);
}

/// Closes the current contour.
final class DlClose extends DlPathSegment {
  const DlClose();
}

/// A path made of straight and curved segments.
class DlPath {
  final List<DlPathSegment> segments;

  /// Even-odd fill rule when true, non-zero otherwise.
  final bool evenOdd;

  const DlPath(this.segments, {this.evenOdd = false});

  /// A closed rectangle.
  factory DlPath.rect(Rect2D r) => DlPath([
    DlMoveTo(r.left, r.top),
    DlLineTo(r.right, r.top),
    DlLineTo(r.right, r.bottom),
    DlLineTo(r.left, r.bottom),
    const DlClose(),
  ]);

  /// An ellipse inscribed in [r], as four cubic arcs.
  factory DlPath.oval(Rect2D r) {
    const k = 0.5522847498307936; // 4/3 * (sqrt(2) - 1)
    final cx = (r.left + r.right) / 2, cy = (r.top + r.bottom) / 2;
    final rx = r.width / 2, ry = r.height / 2;
    final ox = rx * k, oy = ry * k;
    return DlPath([
      DlMoveTo(cx + rx, cy),
      DlCubicTo(cx + rx, cy + oy, cx + ox, cy + ry, cx, cy + ry),
      DlCubicTo(cx - ox, cy + ry, cx - rx, cy + oy, cx - rx, cy),
      DlCubicTo(cx - rx, cy - oy, cx - ox, cy - ry, cx, cy - ry),
      DlCubicTo(cx + ox, cy - ry, cx + rx, cy - oy, cx + rx, cy),
      const DlClose(),
    ]);
  }

  /// A rounded rectangle with per-corner elliptical radii
  /// (top-left, top-right, bottom-right, bottom-left).
  factory DlPath.roundedRect(
    Rect2D r, {
    required double tlx,
    required double tly,
    required double trx,
    required double tryy,
    required double brx,
    required double bry,
    required double blx,
    required double bly,
  }) {
    const k = 1 - 0.5522847498307936;
    return DlPath([
      DlMoveTo(r.left + tlx, r.top),
      DlLineTo(r.right - trx, r.top),
      DlCubicTo(
        r.right - trx * k,
        r.top,
        r.right,
        r.top + tryy * k,
        r.right,
        r.top + tryy,
      ),
      DlLineTo(r.right, r.bottom - bry),
      DlCubicTo(
        r.right,
        r.bottom - bry * k,
        r.right - brx * k,
        r.bottom,
        r.right - brx,
        r.bottom,
      ),
      DlLineTo(r.left + blx, r.bottom),
      DlCubicTo(
        r.left + blx * k,
        r.bottom,
        r.left,
        r.bottom - bly * k,
        r.left,
        r.bottom - bly,
      ),
      DlLineTo(r.left, r.top + tly),
      DlCubicTo(
        r.left,
        r.top + tly * k,
        r.left + tlx * k,
        r.top,
        r.left + tlx,
        r.top,
      ),
      const DlClose(),
    ]);
  }

  /// This path with every point mapped by [t].
  DlPath transformed(Affine2D t) {
    if (t.isIdentity) return this;
    return DlPath([
      for (final s in segments)
        switch (s) {
          DlMoveTo() => () {
            final p = t.applyXY(s.x, s.y);
            return DlMoveTo(p.dx, p.dy);
          }(),
          DlLineTo() => () {
            final p = t.applyXY(s.x, s.y);
            return DlLineTo(p.dx, p.dy);
          }(),
          DlQuadTo() => () {
            final c = t.applyXY(s.x1, s.y1);
            final p = t.applyXY(s.x, s.y);
            return DlQuadTo(c.dx, c.dy, p.dx, p.dy);
          }(),
          DlCubicTo() => () {
            final c1 = t.applyXY(s.x1, s.y1);
            final c2 = t.applyXY(s.x2, s.y2);
            final p = t.applyXY(s.x, s.y);
            return DlCubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p.dx, p.dy);
          }(),
          DlClose() => s,
        },
    ], evenOdd: evenOdd);
  }

  /// The box around every point of the path, control points included (a
  /// conservative bound), or null for an empty path.
  Rect2D? get controlBounds {
    var minX = double.infinity, minY = double.infinity;
    var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
    void add(double x, double y) {
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
    }

    for (final s in segments) {
      switch (s) {
        case DlMoveTo():
          add(s.x, s.y);
        case DlLineTo():
          add(s.x, s.y);
        case DlQuadTo():
          add(s.x1, s.y1);
          add(s.x, s.y);
        case DlCubicTo():
          add(s.x1, s.y1);
          add(s.x2, s.y2);
          add(s.x, s.y);
        case DlClose():
          break;
      }
    }
    if (minX > maxX) return null;
    return Rect2D.fromLTRB(minX, minY, maxX, maxY);
  }

  bool get isEmpty => segments.isEmpty;
}

/// A clip region, in the coordinates of the page (already transformed).
class DlClip {
  /// The enclosing clip, or -1.
  final int parent;

  /// The clip outline, in page coordinates.
  final DlPath path;

  /// The clip as an axis-aligned rectangle, when it is one.
  final Rect2D? rect;

  const DlClip({required this.parent, required this.path, this.rect});
}

/// A score element that owns the commands drawn inside its scope.
class DlElement {
  /// Index of this element in [DisplayList.elements].
  final int index;

  /// The enclosing element, or -1.
  final int parent;

  /// What it is: `note`, `rest`, `chord`, `clef`, `beam`, `slur`, ...
  final String kind;

  /// A document-unique id (the element's `xmlId` when it has one).
  final String id;

  /// Extra attributes, written as `data-*` in SVG.
  final Map<String, String> data;

  /// The object the scope was opened for (a `MusicalElement`, a beam group,
  /// ...), for in-process consumers such as the engraving bench. Never
  /// serialized.
  final Object? source;

  const DlElement({
    required this.index,
    required this.parent,
    required this.kind,
    required this.id,
    this.data = const {},
    this.source,
  });
}

/// Base class of every drawing command.
sealed class DlCommand {
  /// Current transform when the command was recorded.
  final Affine2D transform;

  /// Active clip (index into [DisplayList.clips]), or -1.
  final int clip;

  /// Innermost element scope (index into [DisplayList.elements]), or -1.
  final int element;

  const DlCommand({
    required this.transform,
    required this.clip,
    required this.element,
  });

  /// Bounding box in page coordinates (transform applied), or null when it is
  /// unknown (for example a glyph whose font is not available).
  Rect2D? get bounds;
}

/// A straight stroked segment.
final class DlLine extends DlCommand {
  final Offset2D p1, p2;
  final DlPaint paint;

  const DlLine(
    this.p1,
    this.p2,
    this.paint, {
    required super.transform,
    required super.clip,
    required super.element,
  });

  @override
  Rect2D? get bounds {
    final half = paint.strokeWidth / 2;
    return transform.applyRect(
      Rect2D.fromLTRB(
        math.min(p1.dx, p2.dx) - half,
        math.min(p1.dy, p2.dy) - half,
        math.max(p1.dx, p2.dx) + half,
        math.max(p1.dy, p2.dy) + half,
      ),
    );
  }
}

/// A filled or stroked rectangle.
final class DlRect extends DlCommand {
  final Rect2D rect;
  final DlPaint paint;

  const DlRect(
    this.rect,
    this.paint, {
    required super.transform,
    required super.clip,
    required super.element,
  });

  @override
  Rect2D? get bounds => transform.applyRect(
    paint.stroke ? rect.inflate(paint.strokeWidth / 2) : rect,
  );
}

/// A filled or stroked ellipse inscribed in [rect].
final class DlOval extends DlCommand {
  final Rect2D rect;
  final DlPaint paint;

  const DlOval(
    this.rect,
    this.paint, {
    required super.transform,
    required super.clip,
    required super.element,
  });

  @override
  Rect2D? get bounds => transform.applyRect(
    paint.stroke ? rect.inflate(paint.strokeWidth / 2) : rect,
  );
}

/// A filled or stroked path.
final class DlPathCommand extends DlCommand {
  final DlPath path;
  final DlPaint paint;

  /// True when the segments were reconstructed by sampling an opaque path
  /// instead of being recorded exactly.
  final bool approximated;

  const DlPathCommand(
    this.path,
    this.paint, {
    this.approximated = false,
    required super.transform,
    required super.clip,
    required super.element,
  });

  @override
  Rect2D? get bounds {
    final b = path.controlBounds;
    if (b == null) return null;
    return transform.applyRect(
      paint.stroke ? b.inflate(paint.strokeWidth / 2) : b,
    );
  }
}

/// One glyph of a font (a SMuFL glyph, a Greciliae neume, ...), placed by its
/// baseline origin.
final class DlGlyph extends DlCommand {
  /// The glyph's name (a SMuFL name such as `noteheadBlack`), when known.
  final String? name;

  /// The Unicode code point drawn.
  final int codepoint;

  /// Font family as the painter named it (may carry a `packages/` prefix).
  final String fontFamily;

  /// Font size in user units (the em size).
  final double fontSize;

  /// Baseline origin of the glyph, in user units.
  final Offset2D origin;

  final int color;

  /// Ink box in page coordinates, when the recorder knew it.
  final Rect2D? inkBounds;

  const DlGlyph({
    required this.name,
    required this.codepoint,
    required this.fontFamily,
    required this.fontSize,
    required this.origin,
    required this.color,
    this.inkBounds,
    required super.transform,
    required super.clip,
    required super.element,
  });

  @override
  Rect2D? get bounds => inkBounds;
}

/// A run of text in one style.
final class DlText extends DlCommand {
  final String text;

  /// Font family as the painter named it.
  final String fontFamily;

  /// Fallback families, in order.
  final List<String> fontFallback;

  final double fontSize;

  /// CSS weight (100..900).
  final int fontWeight;
  final bool italic;
  final double letterSpacing;
  final int color;

  /// Baseline origin of the first character, in user units.
  final Offset2D origin;

  /// X of every UTF-16 code unit's left edge, relative to [origin], as the
  /// painter laid them out; null when they could not be measured. Writers use
  /// these to place each character where the screen placed it.
  final List<double>? charX;

  /// Width of the run as laid out.
  final double width;

  /// Box of the run in page coordinates.
  final Rect2D? box;

  const DlText({
    required this.text,
    required this.fontFamily,
    this.fontFallback = const [],
    required this.fontSize,
    this.fontWeight = 400,
    this.italic = false,
    this.letterSpacing = 0,
    required this.color,
    required this.origin,
    this.charX,
    required this.width,
    this.box,
    required super.transform,
    required super.clip,
    required super.element,
  });

  @override
  Rect2D? get bounds => box;
}

/// Everything a painter drew, in drawing order.
class DisplayList {
  /// Size of the drawing surface, in user units.
  final Size2D size;

  final List<DlCommand> commands;
  final List<DlClip> clips;
  final List<DlElement> elements;

  /// Problems found while recording (an opaque paragraph that could not be
  /// read, an unsupported canvas call, ...). Empty for a faithful recording.
  final List<String> warnings;

  DisplayList({
    required this.size,
    required this.commands,
    this.clips = const [],
    this.elements = const [],
    this.warnings = const [],
  });

  /// Children of each element, for writers that rebuild the tree.
  List<List<int>> get elementChildren {
    final children = List.generate(elements.length + 1, (_) => <int>[]);
    for (final e in elements) {
      children[e.parent + 1].add(e.index);
    }
    return children;
  }

  /// The chain of elements from the outermost scope to [index].
  List<DlElement> elementPath(int index) {
    final path = <DlElement>[];
    var i = index;
    while (i >= 0) {
      path.add(elements[i]);
      i = elements[i].parent;
    }
    return path.reversed.toList();
  }

  /// Every drawn item with its category, glyph name, owning element and
  /// bounding box. See [DlItem] and [DlCategory].
  List<DlItem> get items => [
    for (var i = 0; i < commands.length; i++)
      DlItem._(this, i, commands[i], classifyCommand(this, commands[i])),
  ];
}

/// Ink categories of the element map, chosen to match the engraving bench's
/// collision layers (`tool/engraving_bench`), plus the categories the bench
/// does not count.
enum DlCategory {
  notehead,
  stem,
  flag,
  beam,
  accidental,
  rest,
  articulation,
  dynamic,
  slur,
  text,
  clefkey,
  barline,
  staffLine,
  ledgerLine,
  dot,
  tuplet,
  octave,
  measureNumber,
  lyric,
  ornament,
  bracket,
  other,

  /// A chord symbol and its chord diagram.
  chordSymbol,
}

/// One drawn item of a [DisplayList], resolved for consumers.
class DlItem {
  final DisplayList _list;

  /// Index into [DisplayList.commands].
  final int index;

  final DlCommand command;
  final DlCategory category;

  DlItem._(this._list, this.index, this.command, this.category);

  /// The SMuFL (or other font) glyph name, for glyphs.
  String? get glyphName => switch (command) {
    DlGlyph(:final name) => name,
    _ => null,
  };

  /// The innermost element scope, or null.
  DlElement? get element =>
      command.element >= 0 ? _list.elements[command.element] : null;

  /// The nearest enclosing scope of one of [kinds], or null.
  DlElement? ownerOfKind(Set<String> kinds) {
    var i = command.element;
    while (i >= 0) {
      final e = _list.elements[i];
      if (kinds.contains(e.kind)) return e;
      i = e.parent;
    }
    return null;
  }

  /// Bounding box in page coordinates.
  Rect2D? get bounds => command.bounds;

  @override
  String toString() =>
      'DlItem(${category.name}, ${glyphName ?? command.runtimeType}, '
      '${element?.kind}#${element?.id}, $bounds)';
}

/// Classifies [c] for the element map: by the kind of its owning element
/// first, then by glyph name, then by geometry (vertical line in a note scope
/// = stem, horizontal one = ledger line).
DlCategory classifyCommand(DisplayList list, DlCommand c) {
  final kinds = <String>[];
  var i = c.element;
  while (i >= 0) {
    kinds.add(list.elements[i].kind);
    i = list.elements[i].parent;
  }
  final kind = kinds.isEmpty ? '' : kinds.first;
  if (kinds.contains('chordSymbol')) return DlCategory.chordSymbol;
  if (c is DlGlyph) {
    final byName = _glyphCategory(c.name);
    switch (kind) {
      case 'clef':
      case 'keySignature':
      case 'timeSignature':
        return DlCategory.clefkey;
      case 'dynamic':
        return DlCategory.dynamic;
      case 'barline':
      case 'repeat':
        return DlCategory.barline;
      case 'tuplet':
        return byName == DlCategory.notehead ? byName : DlCategory.tuplet;
      case 'octave':
        return DlCategory.octave;
    }
    return byName;
  }
  if (c is DlText) {
    if (kinds.contains('dynamic')) return DlCategory.dynamic;
    if (kinds.contains('measureNumber')) return DlCategory.measureNumber;
    if (kinds.contains('tuplet')) return DlCategory.tuplet;
    if (kinds.contains('octave')) return DlCategory.octave;
    if (kinds.contains('lyric')) return DlCategory.lyric;
    return DlCategory.text;
  }
  switch (kind) {
    case 'staffLines':
      return DlCategory.staffLine;
    case 'beam':
      // Beam painters draw the stems of their group as lines.
      return c is DlLine ? DlCategory.stem : DlCategory.beam;
    case 'slur':
    case 'tie':
      return DlCategory.slur;
    case 'barline':
    case 'repeat':
      return DlCategory.barline;
    case 'tuplet':
      return DlCategory.tuplet;
    case 'octave':
      return DlCategory.octave;
    case 'bracket':
    case 'brace':
      return DlCategory.bracket;
    case 'dynamic':
      return DlCategory.dynamic;
    case 'lyric':
    case 'lyricHyphen':
    case 'melisma':
      return DlCategory.lyric;
    case 'stem':
      return DlCategory.stem;
    case 'ledgerLines':
      return DlCategory.ledgerLine;
  }
  if (kinds.contains('note') || kinds.contains('chord')) {
    if (c is DlLine) {
      final dx = (c.p1.dx - c.p2.dx).abs(), dy = (c.p1.dy - c.p2.dy).abs();
      if (dy > dx) return DlCategory.stem;
      return DlCategory.ledgerLine;
    }
    if (c is DlRect) {
      return c.rect.height > c.rect.width
          ? DlCategory.stem
          : DlCategory.ledgerLine;
    }
  }
  return DlCategory.other;
}

DlCategory _glyphCategory(String? name) {
  if (name == null) return DlCategory.other;
  if (name.startsWith('notehead')) return DlCategory.notehead;
  if (name.startsWith('accidental')) return DlCategory.accidental;
  if (name.startsWith('rest')) return DlCategory.rest;
  if (name.startsWith('flag')) return DlCategory.flag;
  if (name.startsWith('artic') ||
      name.startsWith('fermata') ||
      name.startsWith('caesura') ||
      name.startsWith('breathMark') ||
      name.startsWith('stringsUpBow') ||
      name.startsWith('stringsDownBow')) {
    return DlCategory.articulation;
  }
  if (name.startsWith('dynamic')) return DlCategory.dynamic;
  if (name.contains('Clef') || name.startsWith('timeSig')) {
    return DlCategory.clefkey;
  }
  if (name.startsWith('barline') || name.startsWith('repeat')) {
    return DlCategory.barline;
  }
  if (name.startsWith('augmentationDot')) return DlCategory.dot;
  if (name.startsWith('tuplet')) return DlCategory.tuplet;
  if (name.startsWith('ottava') || name.startsWith('quindicesima')) {
    return DlCategory.octave;
  }
  if (name.startsWith('ornament')) return DlCategory.ornament;
  if (name.startsWith('brace') || name.startsWith('bracket')) {
    return DlCategory.bracket;
  }
  return DlCategory.other;
}
