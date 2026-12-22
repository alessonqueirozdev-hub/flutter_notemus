// lib/src/rendering/renderers/articulation_renderer.dart

import 'package:flutter/widgets.dart';
import '../../../core/core.dart'; // 🆕 Tipos do core
import 'package:notemus_core/notemus_core.dart' as core;

import '../../theme/music_score_theme.dart';
import '../flutter_music_font_face.dart';
import '../flutter_notation_canvas.dart';
import 'base_glyph_renderer.dart';

class ArticulationRenderer extends BaseGlyphRenderer {
  final MusicScoreTheme theme;

  ArticulationRenderer({
    required super.coordinates,
    required super.metadata,
    required this.theme,
    required super.glyphSize,
    super.collisionDetector, // CORREÇÃO: Passar collision detector para BaseGlyphRenderer
  });

  late final core.ArticulationPainter _painter = core.ArticulationPainter(
    face: FlutterMusicFontFace.of(metadata),
    staffSpace: coordinates.staffSpace,
    glyphSize: glyphSize,
    color: theme.articulationColor.toARGB32(),
  );

  /// The core painter this renderer draws with (for a renderer that
  /// assembles it with others, such as the note renderer).
  core.ArticulationPainter get corePainter => _painter;

  /// Registers an articulation glyph the core drew with the collision
  /// detector, as [render] does.
  void coreGlyphDrawn(core.PlacedGlyph placed, String requested) =>
      registerPlacedGlyph(
        placed,
        requested,
        GlyphDrawOptions.articulationDefault.copyWith(size: glyphSize * 0.8),
      );

  /// Draws [articulations] of the note at [notePos]: the core's
  /// [core.ArticulationPainter], with every glyph registered with the
  /// collision detector as before.
  void render(
    Canvas canvas,
    List<ArticulationType> articulations,
    Offset notePos, {
    required bool stemUp,
  }) {
    if (articulations.isEmpty) return;
    _painter.paint(
      notationCanvasOf(canvas),
      articulations,
      core.Offset2D(notePos.dx, notePos.dy),
      stemUp: stemUp,
      onGlyph: coreGlyphDrawn,
    );
  }

  static double getArticulationClearanceSS(ArticulationType type) =>
      core.ArticulationPainter.clearanceSS(type);
}
