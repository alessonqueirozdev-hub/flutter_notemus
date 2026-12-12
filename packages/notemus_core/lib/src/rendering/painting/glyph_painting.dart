// packages/notemus_core/lib/src/rendering/painting/glyph_painting.dart
//
// Drawing one SMuFL glyph on a NotationCanvas, placed the way the Flutter
// painters place it: a `TextPainter` laid out at `height: 1.0` and painted
// with its top-left corner at a position (optionally centred on it).

import '../../geometry/geometry.dart';
import '../../vector/notation_canvas.dart';
import 'music_font_face.dart';

/// Draws [glyphName] of [face] at [size] with the top-left corner of its line
/// box at [position], or centred on it vertically ([centerVertically]) or
/// horizontally ([centerHorizontally]). Draws nothing when the font lacks
/// the glyph.
void drawSmuflGlyph(
  NotationCanvas canvas,
  MusicFontFace face, {
  required String glyphName,
  required Offset2D position,
  required double size,
  required int color,
  bool centerVertically = false,
  bool centerHorizontally = false,
}) {
  final codepoint = face.codepointOf(glyphName);
  if (codepoint == null) return;
  final line = face.measure(codepoint, size);
  final num yOffset = centerVertically ? -line.height * 0.5 : 0;
  final num xOffset = centerHorizontally ? -line.width * 0.5 : 0;
  // The same arithmetic, in the same order, as painting a TextPainter at
  // `position + offset` and reading its baseline back.
  final top = Offset2D(position.dx + xOffset, position.dy + yOffset);
  canvas.drawGlyph(
    codepoint: codepoint,
    name: glyphName,
    fontFamily: face.fontFamily,
    fontSize: size,
    origin: Offset2D(top.dx, top.dy + line.alphabeticBaseline),
    color: color,
  );
}

/// How [drawSmuflGlyphWithBBox] places a glyph relative to its position: the
/// alignment of its SMuFL bounding box, its size, an optional rotation and
/// scale, and a glyph to draw when the font lacks the requested one.
class GlyphPlacement {
  /// Centre the bounding box horizontally on the position.
  final bool centerHorizontally;

  /// Centre the bounding box vertically on the position.
  final bool centerVertically;

  /// Put the box's left edge on the position.
  final bool alignLeft;

  /// Put the box's right edge on the position.
  final bool alignRight;

  /// Put the box's top edge on the position.
  final bool alignTop;

  /// Put the box's bottom edge on the position.
  final bool alignBottom;

  /// Font size, or null for the painter's glyph size.
  final double? size;

  /// Rotation in degrees, clockwise on screen.
  final double rotation;

  /// Uniform scale.
  final double scale;

  /// Glyph drawn instead when the font lacks the requested one.
  final String? fallbackGlyph;

  /// Do not move the glyph up by half its line height (the correction that
  /// puts the SMuFL origin, y = 0, on the position).
  final bool disableBaselineCorrection;

  /// Creates a placement.
  const GlyphPlacement({
    this.centerHorizontally = false,
    this.centerVertically = false,
    this.alignLeft = false,
    this.alignRight = false,
    this.alignTop = false,
    this.alignBottom = false,
    this.size,
    this.rotation = 0.0,
    this.scale = 1.0,
    this.fallbackGlyph,
    this.disableBaselineCorrection = false,
  });

  /// This placement without its fallback glyph.
  GlyphPlacement withoutFallback() => GlyphPlacement(
    centerHorizontally: centerHorizontally,
    centerVertically: centerVertically,
    alignLeft: alignLeft,
    alignRight: alignRight,
    alignTop: alignTop,
    alignBottom: alignBottom,
    size: size,
    rotation: rotation,
    scale: scale,
    disableBaselineCorrection: disableBaselineCorrection,
  );
}

/// A glyph drawn by [drawSmuflGlyphWithBBox]: the glyph actually drawn (the
/// fallback when the font lacked the requested one), the position it was
/// drawn at, and the offset applied to that position to align its bounding
/// box.
typedef PlacedGlyph = ({
  String glyphName,
  Offset2D position,
  double xOffset,
  double yOffset,
});

/// Font sizes are rounded to this many decimals before a glyph is laid out,
/// so float noise (`12.000000000000002`) lays out like the size it means.
const int glyphFontSizeQuantum = 4;

/// [fontSize] rounded to [glyphFontSizeQuantum] decimals.
double quantizeGlyphFontSize(double fontSize) =>
    double.parse(fontSize.toStringAsFixed(glyphFontSizeQuantum));

/// Draws [glyphName] of [face] at [position], aligned by its SMuFL bounding
/// box as [placement] says, at [defaultSize] unless [placement] gives a
/// size. [staffSpace] converts the box from staff spaces.
///
/// Without an alignment of its own, the glyph moves up by half its line
/// height so that its SMuFL origin (y = 0) lands on [position]. Returns what
/// was drawn, or null when neither the glyph nor its fallback is in the font.
PlacedGlyph? drawSmuflGlyphWithBBox(
  NotationCanvas canvas,
  MusicFontFace face, {
  required String glyphName,
  required Offset2D position,
  required int color,
  required double staffSpace,
  required double defaultSize,
  GlyphPlacement placement = const GlyphPlacement(),
}) {
  final codepoint = face.codepointOf(glyphName);
  if (codepoint == null) {
    final fallback = placement.fallbackGlyph;
    if (fallback == null) return null;
    return drawSmuflGlyphWithBBox(
      canvas,
      face,
      glyphName: fallback,
      position: position,
      color: color,
      staffSpace: staffSpace,
      defaultSize: defaultSize,
      placement: placement.withoutFallback(),
    );
  }

  final fontSize = quantizeGlyphFontSize(placement.size ?? defaultSize);
  final line = face.measure(codepoint, fontSize);
  final box = face.metrics.glyphBox(glyphName);

  var xOffset = 0.0;
  var yOffset = 0.0;
  if (box != null) {
    final sw = box.southWest, ne = box.northEast;
    if (placement.centerHorizontally) {
      xOffset = -(((ne.dx + sw.dx) / 2) * staffSpace);
    } else if (placement.alignLeft) {
      xOffset = -(sw.dx * staffSpace);
    } else if (placement.alignRight) {
      xOffset = -(ne.dx * staffSpace);
    }
    if (placement.centerVertically) {
      yOffset = -(((ne.dy + sw.dy) / 2) * staffSpace);
    } else if (placement.alignTop) {
      yOffset = -(ne.dy * staffSpace);
    } else if (placement.alignBottom) {
      yOffset = -(sw.dy * staffSpace);
    }
  } else {
    if (placement.centerHorizontally) xOffset = -line.width * 0.5;
    if (placement.centerVertically) yOffset = -line.height * 0.5;
  }

  void glyphAt(double x, double top) => canvas.drawGlyph(
    codepoint: codepoint,
    name: glyphName,
    fontFamily: face.fontFamily,
    fontSize: fontSize,
    origin: Offset2D(x, top + line.alphabeticBaseline),
    color: color,
  );

  if (placement.rotation != 0.0 || placement.scale != 1.0) {
    canvas
      ..save()
      ..translate(position.dx + xOffset, position.dy + yOffset);
    if (placement.rotation != 0.0) {
      canvas.rotate(placement.rotation * 3.14159 / 180.0);
    }
    if (placement.scale != 1.0) canvas.scale(placement.scale);
    glyphAt(0.0, 0.0);
    canvas.restore();
  } else {
    final finalX = position.dx + xOffset;
    final finalY = position.dy + yOffset;
    var baselineCorrection = 0.0;
    if (!placement.centerVertically &&
        !placement.alignTop &&
        !placement.alignBottom &&
        !placement.disableBaselineCorrection) {
      baselineCorrection = -line.height * 0.5;
    }
    glyphAt(finalX, finalY + baselineCorrection);
  }
  return (
    glyphName: glyphName,
    position: position,
    xOffset: xOffset,
    yOffset: yOffset,
  );
}

/// Draws [glyphName] with its SMuFL anchor [anchorName] on [target] (the
/// box alignments of [placement] are ignored, and so is the baseline
/// correction: the anchor is in the glyph's own coordinates). Without the
/// anchor, draws it as [drawSmuflGlyphWithBBox] would at [target].
PlacedGlyph? drawSmuflGlyphAlignedToAnchor(
  NotationCanvas canvas,
  MusicFontFace face, {
  required String glyphName,
  required String anchorName,
  required Offset2D target,
  required int color,
  required double staffSpace,
  required double defaultSize,
  GlyphPlacement placement = const GlyphPlacement(),
}) {
  final anchor = face.metrics.glyphAnchor(glyphName, anchorName);
  if (anchor == null) {
    return drawSmuflGlyphWithBBox(
      canvas,
      face,
      glyphName: glyphName,
      position: target,
      color: color,
      staffSpace: staffSpace,
      defaultSize: defaultSize,
      placement: placement,
    );
  }
  final anchorPx = Offset2D(anchor.dx * staffSpace, -anchor.dy * staffSpace);
  final position = Offset2D(target.dx - anchorPx.dx, target.dy - anchorPx.dy);
  final anchored = GlyphPlacement(
    size: placement.size,
    rotation: placement.rotation,
    scale: placement.scale,
    fallbackGlyph: placement.fallbackGlyph,
    disableBaselineCorrection: true,
  );
  return drawSmuflGlyphWithBBox(
    canvas,
    face,
    glyphName: glyphName,
    position: position,
    color: color,
    staffSpace: staffSpace,
    defaultSize: defaultSize,
    placement: anchored,
  );
}
