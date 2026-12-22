// lib/src/rendering/renderers/primitives/flag_renderer.dart

import 'package:flutter/widgets.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../../flutter_music_font_face.dart';
import '../../flutter_notation_canvas.dart';
import '../../../../core/core.dart';
import '../../../theme/music_score_theme.dart';
import '../../smufl_positioning_engine.dart';
import '../base_glyph_renderer.dart';

/// Renderer especializado Only for bandeirolas (flags) de notes.
///
/// Responsabilidade única: desenhar bandeirolas using
/// âncoras SMuFL for posicionamento preciso.
class FlagRenderer extends BaseGlyphRenderer {
  final MusicScoreTheme theme;
  final SMuFLPositioningEngine positioningEngine;

  /// Small downward optical nudge for the down-flag, in staff spaces.
  /// (~0.5 px at the documented default staffSpace of 12, now proportional.)
  static const double flagDownYNudgeSS = core.FlagPainter.flagDownYNudgeSS;

  FlagRenderer({
    required super.metadata,
    required this.theme,
    required super.coordinates,
    required super.glyphSize,
    required this.positioningEngine,
  });

  late final core.FlagPainter _painter = core.FlagPainter(
    face: FlutterMusicFontFace.of(metadata),
    positioningEngine: positioningEngine,
    staffSpace: coordinates.staffSpace,
    glyphSize: glyphSize,
    color: theme.stemColor.toARGB32(),
  );

  /// The core painter this renderer draws with (for a renderer that
  /// assembles it with others, such as the note renderer).
  core.FlagPainter get corePainter => _painter;

  /// Registers a glyph the core drew for this renderer with its collision
  /// detector, with the options this renderer always drew it with.
  void coreGlyphDrawn(core.PlacedGlyph placed, String requested) =>
      registerPlacedGlyph(placed, requested, const GlyphDrawOptions());

  /// Draws the flag of a note on the stem ending at [stemEnd]: the core's
  /// [core.FlagPainter], registered with the collision detector as before.
  void render(
    Canvas canvas,
    Offset stemEnd,
    DurationType duration,
    bool stemUp,
  ) => _painter.paint(
    notationCanvasOf(canvas),
    core.Offset2D(stemEnd.dx, stemEnd.dy),
    duration,
    stemUp,
    onGlyph: coreGlyphDrawn,
  );
}
