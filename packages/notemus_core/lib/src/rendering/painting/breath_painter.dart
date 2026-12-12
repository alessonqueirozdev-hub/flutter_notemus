// packages/notemus_core/lib/src/rendering/painting/breath_painter.dart
//
// Breath marks and caesuras, in pure Dart: one SMuFL glyph two and a half
// staff spaces above the position.

import '../../../core/core.dart';
import '../../geometry/geometry.dart';
import '../../vector/notation_canvas.dart';
import 'glyph_painting.dart';
import 'music_font_face.dart';

/// Paints breath marks and caesuras.
class BreathPainter {
  /// The music font.
  final MusicFontFace face;

  /// Distance between two staff lines.
  final double staffSpace;

  /// The glyph size of the staff.
  final double glyphSize;

  /// Colour of the marks (ARGB; the articulation colour).
  final int color;

  /// Creates a painter.
  const BreathPainter({
    required this.face,
    required this.staffSpace,
    required this.glyphSize,
    required this.color,
  });

  /// Paints [breath] at [position].
  void paint(NotationCanvas canvas, Breath breath, Offset2D position) {
    final yOffset = -staffSpace * 2.5;
    drawSmuflGlyph(
      canvas,
      face,
      glyphName: glyphNameFor(breath.type),
      position: Offset2D(position.dx, position.dy + yOffset),
      size: glyphSize,
      color: color,
    );
  }

  /// The SMuFL glyph of a breath mark [type].
  static String glyphNameFor(BreathType type) => switch (type) {
    BreathType.comma => 'breathMarkComma',
    BreathType.tick => 'breathMarkTick',
    BreathType.upbow => 'breathMarkUpbow',
    BreathType.caesura => 'caesura',
    BreathType.shortCaesura => 'caesuraShort',
    BreathType.longCaesura => 'caesuraThick',
    // An approximation.
    BreathType.chokeCymbal => 'brassMuteHalfClosed',
  };
}
