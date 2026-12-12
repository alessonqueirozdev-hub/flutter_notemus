// packages/notemus_core/lib/src/rendering/painting/rest_painter.dart
//
// Rests, in pure Dart: the SMuFL glyph of the duration on the staff position
// the layout chose (or the standard one for the voice), and its
// augmentation dots in the space above.

import '../../../core/core.dart';
import '../../geometry/geometry.dart';
import '../../layout/chord_geometry.dart' show RestGlyphs;
import '../../vector/notation_canvas.dart';
import 'articulation_painter.dart' show GlyphDrawn;
import 'glyph_painting.dart';
import 'music_font_face.dart';

/// Paints rests.
class RestPainter {
  /// The music font.
  final MusicFontFace face;

  /// Distance between two staff lines.
  final double staffSpace;

  /// The glyph size of the staff.
  final double glyphSize;

  /// Colour of the rests (ARGB).
  final int color;

  /// How a rest glyph is placed: centred on its box horizontally, its SMuFL
  /// origin on the staff position.
  static const GlyphPlacement restPlacement = GlyphPlacement(
    centerHorizontally: true,
  );

  /// How an augmentation dot is placed.
  static const GlyphPlacement dotPlacement = GlyphPlacement();

  /// Creates a painter.
  const RestPainter({
    required this.face,
    required this.staffSpace,
    required this.glyphSize,
    required this.color,
  });

  /// Paints [rest] at [position]'s x, on the staff whose middle line is at
  /// [staffMiddleY], and returns where the rest glyph was placed.
  ///
  /// [staffPosition] is the layout's decision (a rest of a polyphonic
  /// passage moved clear of the other voice and of its own beam) and wins
  /// when given; without it the rest takes the standard position for
  /// [voiceNumber] (Behind Bars p.109-110: odd voices up, even voices down).
  ///
  /// The SMuFL origin (y = 0) lands on the staff position: a whole rest
  /// hangs from it, a half rest sits on it, the shorter rests are centred
  /// on it.
  Offset2D paint(
    NotationCanvas canvas,
    Rest rest,
    Offset2D position, {
    required double staffMiddleY,
    int? voiceNumber,
    int? staffPosition,
    GlyphDrawn? onGlyph,
  }) {
    final glyphName = RestGlyphs.glyphNameFor(rest.duration.type);
    staffPosition ??= RestGlyphs.staffPositionFor(
      rest.duration.type,
      voiceNumber: voiceNumber,
    );
    final restY = staffMiddleY - (staffPosition * staffSpace * 0.5);
    final restPosition = Offset2D(position.dx, restY);

    final placed = drawSmuflGlyphWithBBox(
      canvas,
      face,
      glyphName: glyphName,
      position: restPosition,
      color: color,
      staffSpace: staffSpace,
      defaultSize: glyphSize,
      placement: restPlacement,
    );
    if (placed != null) onGlyph?.call(placed, glyphName);

    // Augmentation dot(s): to the right of the rest, in the space above its
    // body (one half-space up), spaced apart for multiple dots.
    if (rest.duration.dots > 0) {
      final advance =
          (face.metrics.glyphAdvanceWidth(glyphName) ?? 1.0) * staffSpace;
      var dotX = position.dx + advance + staffSpace * 0.25;
      final dotY = restY - staffSpace * 0.5;
      for (var d = 0; d < rest.duration.dots; d++) {
        final dot = drawSmuflGlyphWithBBox(
          canvas,
          face,
          glyphName: 'augmentationDot',
          position: Offset2D(dotX, dotY),
          color: color,
          staffSpace: staffSpace,
          defaultSize: glyphSize,
          placement: dotPlacement,
        );
        if (dot != null) onGlyph?.call(dot, 'augmentationDot');
        dotX += staffSpace * 0.45;
      }
    }
    return restPosition;
  }
}
