// lib/src/rendering/smufl_positioning_engine.dart
//
// Moved to package:notemus_core, which has no Flutter dependency. Re-exported
// here so existing imports of this path keep working.
//
// It now computes in the core's Offset2D and reads a GlyphMetrics; this import
// also brings the Flutter conversions (toOffset(), toOffset2D()) and
// `SmuflMetadata.glyphMetrics`.

export '../geometry/flutter_geometry.dart';
export '../smufl/smufl_glyph_metrics.dart';
// ignore: implementation_imports
export 'package:notemus_core/src/rendering/smufl_positioning_engine.dart';
