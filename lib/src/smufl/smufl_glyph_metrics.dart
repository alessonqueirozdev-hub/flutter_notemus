// lib/src/smufl/smufl_glyph_metrics.dart
//
// The Flutter side of the core's GlyphMetrics: an adapter over SmuflMetadata,
// which loads the font metadata from the asset bundle. Every answer is
// SmuflMetadata's own, converted from Offset to Offset2D (a copy of the two
// doubles), so the engines in notemus_core see exactly the numbers the
// renderers used to read directly.

// ignore: implementation_imports
import 'package:notemus_core/src/smufl/glyph_metrics.dart';

import '../geometry/flutter_geometry.dart';
import 'smufl_metadata_loader.dart';

// ignore: implementation_imports
export 'package:notemus_core/src/smufl/glyph_metrics.dart';

/// [GlyphMetrics] answered by a [SmuflMetadata].
class SmuflMetadataGlyphMetrics implements GlyphMetrics {
  /// The metadata answering for this adapter.
  final SmuflMetadata metadata;

  /// Wraps [metadata].
  const SmuflMetadataGlyphMetrics(this.metadata);

  @override
  bool hasGlyph(String glyphName) => metadata.hasGlyph(glyphName);

  @override
  Offset2D? glyphAnchor(String glyphName, String anchorName) =>
      metadata.getGlyphAnchor(glyphName, anchorName)?.toOffset2D();

  @override
  GlyphBox? glyphBox(String glyphName) {
    final box = metadata.getGlyphBoundingBox(glyphName);
    if (box == null) return null;
    return GlyphBox(
      southWest: Offset2D(box.bBoxSwX, box.bBoxSwY),
      northEast: Offset2D(box.bBoxNeX, box.bBoxNeY),
    );
  }

  @override
  double? glyphAdvanceWidth(String glyphName) =>
      metadata.getGlyphAdvanceWidth(glyphName);

  @override
  double glyphWidth(String glyphName) => metadata.getGlyphWidth(glyphName);

  @override
  double glyphHeight(String glyphName) => metadata.getGlyphHeight(glyphName);

  @override
  double? engravingDefaultValue(String key) =>
      metadata.getEngravingDefaultValue(key);

  @override
  bool operator ==(Object other) =>
      other is SmuflMetadataGlyphMetrics && identical(other.metadata, metadata);

  @override
  int get hashCode => identityHashCode(metadata);
}

/// `metadata.glyphMetrics`: the [GlyphMetrics] view of a [SmuflMetadata], for
/// the engines in notemus_core.
extension SmuflMetadataAsGlyphMetrics on SmuflMetadata {
  /// This metadata as core [GlyphMetrics].
  GlyphMetrics get glyphMetrics => SmuflMetadataGlyphMetrics(this);
}
