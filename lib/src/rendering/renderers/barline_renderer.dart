import 'package:flutter/painting.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../../../core/core.dart';
import '../../smufl/smufl_metadata_loader.dart';
import '../../theme/music_score_theme.dart';
import '../flutter_music_font_face.dart';
import '../flutter_notation_canvas.dart';
import '../staff_coordinate_system.dart';
import 'glyph_renderer.dart';

/// Renders barlines: the Flutter front end of the core's
/// [core.BarlinePainter], which places one SMuFL glyph four staff spaces
/// tall with its top on the top staff line.
///
/// We intentionally avoid bbox-top alignment here because text-baseline and
/// SMuFL bbox origins differ for barline glyphs and can vertically detach the
/// final barline from the staff.
class BarlineRenderer {
  static const double barlineHeightMultiplier =
      core.BarlinePainter.barlineHeightMultiplier;
  static const double barlineYOffset = core.BarlinePainter.barlineYOffset;
  static const double barlineXOffset = core.BarlinePainter.barlineXOffset;

  final StaffCoordinateSystem coordinates;
  final SmuflMetadata metadata;
  final MusicScoreTheme theme;
  final GlyphRenderer glyphRenderer;
  final double glyphSize;

  BarlineRenderer({
    required this.coordinates,
    required this.metadata,
    required this.theme,
    required this.glyphRenderer,
    required this.glyphSize,
  });

  late final core.BarlinePainter _painter = core.BarlinePainter(
    face: FlutterMusicFontFace.of(metadata),
    staffSpace: coordinates.staffSpace,
    color: theme.barlineColor.toARGB32(),
  );

  void render(Canvas canvas, Barline barline, Offset position) =>
      _painter.paint(
        notationCanvasOf(canvas),
        barline,
        position.dx,
        coordinates.getStaffLineY(1),
      );
}
