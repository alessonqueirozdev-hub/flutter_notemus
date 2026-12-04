// lib/src/smufl/glyph_metrics.dart
//
// What the core needs to know about a SMuFL font, without a Flutter asset
// loader. The engines that place stems, flags, accidentals, grace notes and
// beams ask a [GlyphMetrics]; they never load anything.
//
// Two implementations:
//
// * [SmuflJsonGlyphMetrics], here: reads the font's metadata JSON (for
//   Bravura, `bravura_metadata.json`) and SMuFL's `glyphnames.json` from
//   strings, so a server, a CLI or a Wasm module can lay out music with no
//   Flutter at all;
// * an adapter over `SmuflMetadata` in package:flutter_notemus, which keeps
//   loading the same two files from the Flutter asset bundle.
//
// Both answer with the same rules `SmuflMetadata` has always used, so the
// numbers do not depend on which one is plugged in.

import 'dart:convert';

import '../geometry/geometry.dart';

/// A glyph's bounding box in staff spaces, SMuFL axes (y grows upwards).
class GlyphBox {
  /// The south-west (lower-left) corner, `bBoxSW`.
  final Offset2D southWest;

  /// The north-east (upper-right) corner, `bBoxNE`.
  final Offset2D northEast;

  /// Creates a box from its two corners.
  const GlyphBox({required this.southWest, required this.northEast});

  /// `bBoxNE.x - bBoxSW.x`.
  double get width => northEast.dx - southWest.dx;

  /// `bBoxNE.y - bBoxSW.y`.
  double get height => northEast.dy - southWest.dy;

  @override
  bool operator ==(Object other) =>
      other is GlyphBox &&
      other.southWest == southWest &&
      other.northEast == northEast;

  @override
  int get hashCode => Object.hash(southWest, northEast);

  @override
  String toString() => 'GlyphBox(sw: $southWest, ne: $northEast)';
}

/// Font metrics for SMuFL glyphs, in staff spaces.
///
/// Every method answers "unknown" (null, or 0.0 where documented) when the
/// font has not been loaded yet or does not describe the glyph.
abstract interface class GlyphMetrics {
  /// Whether the font maps [glyphName] to a codepoint.
  bool hasGlyph(String glyphName);

  /// The anchor [anchorName] of [glyphName] (`glyphsWithAnchors`), or null.
  Offset2D? glyphAnchor(String glyphName, String anchorName);

  /// The bounding box of [glyphName] (`glyphBBoxes`), or null. Like
  /// `SmuflMetadata.getGlyphBoundingBox`, null also for a glyph that has a box
  /// but no entry in `glyphnames.json`.
  GlyphBox? glyphBox(String glyphName);

  /// The advance width the font publishes for [glyphName]
  /// (`glyphAdvanceWidths`), or null.
  double? glyphAdvanceWidth(String glyphName);

  /// The advance width if the font publishes one, else the box width, else 0.
  double glyphWidth(String glyphName);

  /// The box height, or 0.
  double glyphHeight(String glyphName);

  /// The `engravingDefaults` value for [key], or null.
  double? engravingDefaultValue(String key);
}

/// [GlyphMetrics] read from a SMuFL font's metadata JSON and `glyphnames.json`.
class SmuflJsonGlyphMetrics implements GlyphMetrics {
  final Map<String, dynamic> _glyphnames;
  final Map<String, dynamic>? _anchors;
  final Map<String, dynamic>? _boxes;
  final Map<String, dynamic>? _advanceWidths;
  final Map<String, dynamic>? _engravingDefaults;
  final Map<String, GlyphBox?> _boxCache = {};

  SmuflJsonGlyphMetrics._(Map<String, dynamic> metadata, this._glyphnames)
    : _anchors = metadata['glyphsWithAnchors'] as Map<String, dynamic>?,
      _boxes = metadata['glyphBBoxes'] as Map<String, dynamic>?,
      _advanceWidths = metadata['glyphAdvanceWidths'] as Map<String, dynamic>?,
      _engravingDefaults =
          metadata['engravingDefaults'] as Map<String, dynamic>?;

  /// Parses the font metadata ([metadataJson]) and the glyph-name table
  /// ([glyphnamesJson]).
  factory SmuflJsonGlyphMetrics.fromJson(
    String metadataJson,
    String glyphnamesJson,
  ) => SmuflJsonGlyphMetrics._(
    json.decode(metadataJson) as Map<String, dynamic>,
    json.decode(glyphnamesJson) as Map<String, dynamic>,
  );

  @override
  bool hasGlyph(String glyphName) => _glyphnames.containsKey(glyphName);

  @override
  Offset2D? glyphAnchor(String glyphName, String anchorName) {
    final glyphData = _anchors?[glyphName] as Map<String, dynamic>?;
    if (glyphData == null) return null;
    final anchorData = glyphData[anchorName];
    if (anchorData is List && anchorData.length >= 2) {
      return Offset2D(
        (anchorData[0] as num).toDouble(),
        (anchorData[1] as num).toDouble(),
      );
    }
    return null;
  }

  @override
  GlyphBox? glyphBox(String glyphName) => _boxCache.putIfAbsent(glyphName, () {
    // Same gate as SmuflMetadata.getGlyphInfo: no glyphnames entry, no box.
    if (_glyphnames[glyphName] is! Map<String, dynamic>) return null;
    final data = _boxes?[glyphName] as Map<String, dynamic>?;
    if (data == null) return null;
    final ne = data['bBoxNE'] as List<dynamic>?;
    final sw = data['bBoxSW'] as List<dynamic>?;
    return GlyphBox(
      southWest: Offset2D(
        (sw?[0] as num?)?.toDouble() ?? 0.0,
        (sw?[1] as num?)?.toDouble() ?? 0.0,
      ),
      northEast: Offset2D(
        (ne?[0] as num?)?.toDouble() ?? 0.0,
        (ne?[1] as num?)?.toDouble() ?? 0.0,
      ),
    );
  });

  @override
  double? glyphAdvanceWidth(String glyphName) {
    final advance = _advanceWidths?[glyphName];
    return advance is num ? advance.toDouble() : null;
  }

  @override
  double glyphWidth(String glyphName) =>
      glyphAdvanceWidth(glyphName) ?? glyphBox(glyphName)?.width ?? 0.0;

  @override
  double glyphHeight(String glyphName) => glyphBox(glyphName)?.height ?? 0.0;

  @override
  double? engravingDefaultValue(String key) {
    final value = _engravingDefaults?[key];
    return value is num ? value.toDouble() : null;
  }
}
