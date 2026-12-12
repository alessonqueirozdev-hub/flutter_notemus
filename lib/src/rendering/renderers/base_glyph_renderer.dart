// lib/src/rendering/renderers/base_glyph_renderer.dart
// Base class: unified SMuFL glyph rendering.
//
// Provides the single method every renderer uses to draw a glyph, always
// positioning it from the SMuFL bounding box rather than from TextPainter
// metrics — which is what removes the inconsistent use of
// centerVertically/centerHorizontally that used to misalign glyphs.

import 'package:flutter/widgets.dart';
import '../performance_optimizer.dart';
import '../../layout/collision_detector.dart';
import '../../smufl/smufl_metadata_loader.dart';
import '../staff_coordinate_system.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../flutter_music_font_face.dart';
import '../flutter_notation_canvas.dart';

/// Base class for SMuFL glyph renderers.
///
/// Provides the unified [drawGlyphWithBBox] method, which always positions a
/// glyph from its SMuFL bounding box. Every renderer must extend this class and
/// draw exclusively through [drawGlyphWithBBox].
///
/// ## Font independence
///
/// **No renderer may name a music font literally.** Writing `'Bravura'` (or any
/// other family) into a [TextStyle] is a defect, not a shortcut: it silently
/// re-pins the engine to one font while the package advertises SMuFL
/// compliance, and it desynchronises drawing from measuring.
///
/// The font actually in use is carried by [SmuflMetadata.font], a
/// [SmuflFontDescriptor] holding the family and the package that ships it.
/// Renderers read `metadata.font.fontFamily` together with
/// `package: metadata.font.fontPackage` when the [TextStyle] accepts a package,
/// or [SmuflFontDescriptor.resolvedFamily] when it does not.
///
/// This matters because *every geometric decision in this package already comes
/// from the loaded font's metadata* — `engravingDefaults` (stem, beam, barline
/// and staff-line thicknesses), `glyphBBoxes` (bounding boxes, hence every
/// alignment computed above), `glyphAdvanceWidths` (spacing and digit advance)
/// and `glyphsWithAnchors` (stem attachment, optical centres). Point
/// [SmuflMetadata.load] at Petaluma, Leland or Sebastian and all of those
/// numbers change accordingly. A hardcoded family would keep drawing Bravura
/// outlines under another font's metrics: glyphs measured from one font and
/// rasterised from another, which is worse than either font alone.
///
/// **Where the TextPainters come from**
///
/// Building (and laying out) a [TextPainter] per glyph per frame is the single
/// most expensive thing a score painter does. Every painter used here is
/// therefore obtained from [PerformanceOptimizer.glyphPainter], the process-wide
/// LRU cache (`lib/src/rendering/performance_optimizer.dart`, capacity
/// [PerformanceOptimizer.glyphPainterCacheCapacity]) keyed by character, font
/// family/package, quantised size and colour. That class documents the full
/// invalidation policy; the two rules that matter to renderers are:
///
/// * the returned painter is **shared and must not be mutated** (never call
///   `layout()` on it, never reassign `text`) — it is only ever painted;
/// * pass `GlyphDrawOptions(disableCache: true)` to get a private painter
///   instead (built by [PerformanceOptimizer.buildGlyphPainter]).
abstract class BaseGlyphRenderer {
  final StaffCoordinateSystem coordinates;
  final SmuflMetadata metadata;
  final double glyphSize;

  /// Optional collision detector (may be shared between renderers).
  CollisionDetector? collisionDetector;

  BaseGlyphRenderer({
    required this.coordinates,
    required this.metadata,
    required this.glyphSize,
    this.collisionDetector,
  });

  /// Draws a SMuFL glyph, positioning it from its bounding box.
  ///
  /// This is the ONLY method that may be used to render a glyph. It guarantees:
  /// 1. correct use of the SMuFL bounding box (never TextPainter.height/width);
  /// 2. precise centring based on bbox.centerX / bbox.centerY;
  /// 3. TextPainter caching, drawn with the loaded font (see *Font
  ///    independence* above).
  ///
  /// [canvas] Flutter canvas to draw on.
  /// [glyphName] SMuFL glyph name (e.g. 'noteheadBlack', 'gClef').
  /// [position] Reference point where the glyph is drawn.
  /// [color] Colour of the glyph.
  /// [options] Alignment and transform options.
  void drawGlyphWithBBox(
    Canvas canvas, {
    required String glyphName,
    required Offset position,
    required Color color,
    GlyphDrawOptions options = const GlyphDrawOptions(),
  }) {
    // The placement itself is the core's (drawSmuflGlyphWithBBox), drawn on
    // the canvas through the NotationCanvas the core paints on; what stays
    // here is the collision bookkeeping, a Flutter-side concern for now.
    final placed = core.drawSmuflGlyphWithBBox(
      notationCanvasOf(canvas),
      FlutterMusicFontFace.of(metadata),
      glyphName: glyphName,
      position: core.Offset2D(position.dx, position.dy),
      color: color.toARGB32(),
      staffSpace: coordinates.staffSpace,
      defaultSize: glyphSize,
      placement: options.toPlacement(),
    );
    if (placed != null) registerPlacedGlyph(placed, glyphName, options);
  }

  /// Registers a glyph the core drew ([placed], requested as [requestedName]
  /// with [options]) with the [collisionDetector], as [drawGlyphWithBBox]
  /// always has: its SMuFL box, at the position it was drawn at.
  @protected
  void registerPlacedGlyph(
    core.PlacedGlyph placed,
    String requestedName,
    GlyphDrawOptions options,
  ) {
    // A fallback glyph is bookkept with the options it was drawn with, as
    // when drawGlyphWithBBox recursed into it.
    final drawnOptions = placed.glyphName == requestedName
        ? options
        : options.copyWith(fallbackGlyph: null);
    final glyphInfo = metadata.getGlyphInfo(placed.glyphName);
    if (drawnOptions.trackBounds &&
        collisionDetector != null &&
        glyphInfo != null &&
        glyphInfo.hasBoundingBox) {
      final position = placed.position;
      final bbox = glyphInfo.boundingBox!;
      final bounds = Rect.fromLTWH(
        position.dx + placed.xOffset + (bbox.bBoxSwX * coordinates.staffSpace),
        position.dy + placed.yOffset + (bbox.bBoxSwY * coordinates.staffSpace),
        bbox.widthInPixels(coordinates.staffSpace),
        bbox.heightInPixels(coordinates.staffSpace),
      );
      collisionDetector!.register(
        id: '${placed.glyphName}_${position.dx.toStringAsFixed(1)}_${position.dy.toStringAsFixed(1)}',
        bounds: bounds,
        category: _getCategoryForGlyph(placed.glyphName, drawnOptions),
        priority: drawnOptions.collisionPriority ?? CollisionPriority.medium,
      );
    }
  }

  /// Draws a glyph with one of its SMuFL anchors placed on a target point.
  ///
  /// E.g. put the glyph's 'opticalCenter' exactly at `target`.
  void drawGlyphAlignedToAnchor(
    Canvas canvas, {
    required String glyphName,
    required String anchorName,
    required Offset target,
    required Color color,
    GlyphDrawOptions options = const GlyphDrawOptions(),
  }) {
    final anchor = metadata.getGlyphAnchor(glyphName, anchorName);
    if (anchor == null) {
      // No such anchor: fall back to the default centring.
      drawGlyphWithBBox(
        canvas,
        glyphName: glyphName,
        position: target,
        color: color,
        options: options,
      );
      return;
    }

    // Convert the anchor from staff spaces to pixels.
    final anchorPx = Offset(
      anchor.dx * coordinates.staffSpace,
      -anchor.dy * coordinates.staffSpace,
    );

    // To land the anchor on the target, draw the glyph at (target - anchorPx).
    drawGlyphWithBBox(
      canvas,
      glyphName: glyphName,
      position: Offset(target.dx - anchorPx.dx, target.dy - anchorPx.dy),
      color: color,
      options: options.copyWith(
        // Anchor alignment generally needs no additional centring.
        centerHorizontally: false,
        centerVertically: false,
        alignLeft: false,
        alignRight: false,
        alignTop: false,
        alignBottom: false,
        disableBaselineCorrection: true,
      ),
    );
  }

  /// Clears the TextPainter cache shared by every renderer.
  ///
  /// Clears the process-wide glyph caches ([PerformanceOptimizer]'s and
  /// the one the core's glyphs are drawn from, `FlutterNotationCanvas`'s),
  /// for every renderer, not just this one. Needed when the font assets
  /// change; **not** needed on theme changes, since the colour is part of
  /// the cache key.
  void clearCache() {
    PerformanceOptimizer.clearGlyphCache();
    FlutterNotationCanvas.clearGlyphCache();
  }

  /// Number of glyph painters alive in the shared caches.
  int get cacheSize =>
      PerformanceOptimizer.glyphCacheSize +
      FlutterNotationCanvas.glyphCacheSize;

  /// Picks the collision category from the glyph name and the draw options.
  CollisionCategory _getCategoryForGlyph(
    String glyphName,
    GlyphDrawOptions options,
  ) {
    // Map from the glyph name first.
    if (glyphName.startsWith('notehead')) return CollisionCategory.notehead;
    if (glyphName.startsWith('accidental')) return CollisionCategory.accidental;
    if (glyphName.startsWith('flag')) return CollisionCategory.flag;
    if (glyphName.startsWith('rest')) return CollisionCategory.notehead;
    if (glyphName.contains('Clef')) return CollisionCategory.clef;
    if (glyphName.startsWith('artic')) return CollisionCategory.articulation;
    if (glyphName.contains('dynamic') || glyphName.startsWith('dynamic')) {
      return CollisionCategory.dynamic;
    }
    if (glyphName.contains('ornament')) return CollisionCategory.ornament;

    // Otherwise fall back to the category implied by the preset options.
    if (options == GlyphDrawOptions.noteheadDefault) {
      return CollisionCategory.notehead;
    }
    if (options == GlyphDrawOptions.accidentalDefault) {
      return CollisionCategory.accidental;
    }
    if (options == GlyphDrawOptions.articulationDefault) {
      return CollisionCategory.articulation;
    }
    if (options == GlyphDrawOptions.ornamentDefault) {
      return CollisionCategory.ornament;
    }

    return CollisionCategory.text; // Fallback
  }
}

/// Options for drawing a glyph.
class GlyphDrawOptions {
  /// Centre horizontally on the bounding-box centre.
  final bool centerHorizontally;

  /// Centre vertically on the bounding-box centre.
  final bool centerVertically;

  /// Align to the bounding box's left edge.
  final bool alignLeft;

  /// Align to the bounding box's right edge.
  final bool alignRight;

  /// Align to the bounding box's top edge.
  final bool alignTop;

  /// Align to the bounding box's bottom edge.
  final bool alignBottom;

  /// Custom size (when null, the renderer's default glyphSize is used).
  final double? size;

  /// Rotation in degrees (clockwise positive).
  final double rotation;

  /// Scale (1.0 = natural size).
  final double scale;

  /// Glyph to draw instead when the requested one is missing from the font.
  final String? fallbackGlyph;

  /// Bypass the shared painter cache (for glyphs that change every frame).
  final bool disableCache;

  /// Register the drawn bounds with the collision detector.
  final bool trackBounds;

  /// Collision priority (used when [trackBounds] is true).
  final CollisionPriority? collisionPriority;

  /// Disable the automatic baseline correction (needed by noteheads, which
  /// must sit exactly on the staff/ledger lines).
  final bool disableBaselineCorrection;

  const GlyphDrawOptions({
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
    this.disableCache = false,
    this.trackBounds =
        true, // CORREÇÃO: Ativado por padrão para collision detection
    this.collisionPriority,
    this.disableBaselineCorrection = false,
  });

  /// Returns a copy with the given fields replaced.
  GlyphDrawOptions copyWith({
    bool? centerHorizontally,
    bool? centerVertically,
    bool? alignLeft,
    bool? alignRight,
    bool? alignTop,
    bool? alignBottom,
    double? size,
    double? rotation,
    double? scale,
    String? fallbackGlyph,
    bool? disableCache,
    bool? trackBounds,
    CollisionPriority? collisionPriority,
    bool? disableBaselineCorrection,
  }) {
    return GlyphDrawOptions(
      centerHorizontally: centerHorizontally ?? this.centerHorizontally,
      centerVertically: centerVertically ?? this.centerVertically,
      alignLeft: alignLeft ?? this.alignLeft,
      alignRight: alignRight ?? this.alignRight,
      alignTop: alignTop ?? this.alignTop,
      alignBottom: alignBottom ?? this.alignBottom,
      size: size ?? this.size,
      rotation: rotation ?? this.rotation,
      scale: scale ?? this.scale,
      fallbackGlyph: fallbackGlyph ?? this.fallbackGlyph,
      disableCache: disableCache ?? this.disableCache,
      trackBounds: trackBounds ?? this.trackBounds,
      collisionPriority: collisionPriority ?? this.collisionPriority,
      disableBaselineCorrection:
          disableBaselineCorrection ?? this.disableBaselineCorrection,
    );
  }

  /// The core's placement for these options (the collision fields stay on
  /// the Flutter side).
  core.GlyphPlacement toPlacement() => core.GlyphPlacement(
    centerHorizontally: centerHorizontally,
    centerVertically: centerVertically,
    alignLeft: alignLeft,
    alignRight: alignRight,
    alignTop: alignTop,
    alignBottom: alignBottom,
    size: size,
    rotation: rotation,
    scale: scale,
    fallbackGlyph: fallbackGlyph,
    disableBaselineCorrection: disableBaselineCorrection,
  );

  /// Defaults for noteheads.
  ///
  /// Critical: the baseline correction is REQUIRED to position notes correctly,
  /// because the stem anchors (stemUpSE, stemDownNW) are relative to the SMuFL
  /// baseline. Note that this introduces an offset on the augmentation dots,
  /// which DotRenderer compensates for.
  static const GlyphDrawOptions noteheadDefault = GlyphDrawOptions(
    centerHorizontally: false,
    centerVertically: false,
    // disableBaselineCorrection: false (the default) — required!
    trackBounds: true,
    collisionPriority: CollisionPriority.veryHigh,
  );

  /// Defaults for accidentals.
  ///
  /// Critical: centerVertically stays false, for consistency with the SMuFL
  /// baseline.
  static const GlyphDrawOptions accidentalDefault = GlyphDrawOptions(
    centerHorizontally: true,
    centerVertically: false,
    trackBounds: true,
    collisionPriority: CollisionPriority.veryHigh,
  );

  /// Defaults for articulations.
  ///
  /// Critical: centerVertically stays false, for consistency with the SMuFL
  /// baseline.
  static const GlyphDrawOptions articulationDefault = GlyphDrawOptions(
    centerHorizontally: true,
    centerVertically: false,
    trackBounds: true, // enabled so collision detection sees these glyphs
    collisionPriority: CollisionPriority.high,
  );

  /// Defaults for ornaments.
  ///
  /// Critical: centerVertically stays false, for consistency with the SMuFL
  /// baseline.
  static const GlyphDrawOptions ornamentDefault = GlyphDrawOptions(
    centerHorizontally: true,
    centerVertically: false,
    trackBounds: true, // enabled so collision detection sees these glyphs
    collisionPriority: CollisionPriority.medium,
  );

  /// Defaults for rests.
  ///
  /// Critical: centerVertically stays false, for consistency with the SMuFL
  /// baseline.
  static const GlyphDrawOptions restDefault = GlyphDrawOptions(
    centerHorizontally: true,
    centerVertically: false,
    trackBounds: true, // enabled so collision detection sees these glyphs
    collisionPriority: CollisionPriority.high,
  );
}
