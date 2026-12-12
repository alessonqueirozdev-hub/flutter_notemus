// lib/src/rendering/renderers/breath_renderer.dart

import 'package:flutter/widgets.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../../../core/core.dart';
import '../flutter_music_font_face.dart';
import '../flutter_notation_canvas.dart';
import '../../smufl/smufl_metadata_loader.dart';
import '../../theme/music_score_theme.dart';
import '../staff_coordinate_system.dart';
import 'glyph_renderer.dart';

class BreathRenderer {
  final StaffCoordinateSystem coordinates;
  final SmuflMetadata metadata;
  final MusicScoreTheme theme;
  final double glyphSize;
  final GlyphRenderer glyphRenderer;

  BreathRenderer({
    required this.coordinates,
    required this.metadata,
    required this.theme,
    required this.glyphSize,
    required this.glyphRenderer,
  });

  late final core.BreathPainter _painter = core.BreathPainter(
    face: FlutterMusicFontFace.of(metadata),
    staffSpace: coordinates.staffSpace,
    glyphSize: glyphSize,
    color: theme.articulationColor.toARGB32(),
  );

  /// Draws [breath] above [position]: the core's [core.BreathPainter].
  void render(Canvas canvas, Breath breath, Offset position) => _painter.paint(
    notationCanvasOf(canvas),
    breath,
    core.Offset2D(position.dx, position.dy),
  );
}
