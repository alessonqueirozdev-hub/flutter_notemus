import 'package:flutter/widgets.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../../flutter_music_font_face.dart';
import '../../flutter_notation_canvas.dart';

import '../../../../core/core.dart';
import '../../staff_coordinate_system.dart';
import '../../../theme/music_score_theme.dart';
import '../base_glyph_renderer.dart';

/// Renderer especializado for points de aumento.
class DotRenderer extends BaseGlyphRenderer {
  DotRenderer({
    required super.metadata,
    required this.theme,
    required super.coordinates,
    required super.glyphSize,
  });

  final MusicScoreTheme theme;

  /// Regra typographic:
  /// - notes in line -> point no space above
  /// - notes in space -> point no same space
  static int resolveDotStaffPosition(int noteStaffPosition) {
    if (noteStaffPosition.isEven) {
      return noteStaffPosition + 1;
    }
    return noteStaffPosition;
  }

  static double calculateDotY({
    required int dotStaffPosition,
    required StaffCoordinateSystem coordinates,
  }) {
    return coordinates.staffBaseline.dy -
        (dotStaffPosition * coordinates.staffSpace * 0.5);
  }

  late final core.AugmentationDotPainter _painter = core.AugmentationDotPainter(
    face: FlutterMusicFontFace.of(metadata),
    staffSpace: coordinates.staffSpace,
    glyphSize: glyphSize,
    staffMiddleY: coordinates.staffBaseline.dy,
    color: theme.noteheadColor.toARGB32(),
  );

  /// The core painter this renderer draws with (for a renderer that
  /// assembles it with others, such as the note renderer).
  core.AugmentationDotPainter get corePainter => _painter;

  /// Draws the augmentation dots of [note]: the core's
  /// [core.AugmentationDotPainter].
  void render(
    Canvas canvas,
    Note note,
    Offset notePosition,
    int staffPosition,
  ) => _painter.paint(
    notationCanvasOf(canvas),
    note,
    core.Offset2D(notePosition.dx, notePosition.dy),
    staffPosition,
  );
}
