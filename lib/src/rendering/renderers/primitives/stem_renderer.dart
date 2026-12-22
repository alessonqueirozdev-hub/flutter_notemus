// lib/src/rendering/renderers/primitives/stem_renderer.dart

import 'package:flutter/widgets.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../../flutter_notation_canvas.dart';
import '../../../theme/music_score_theme.dart';
import '../../smufl_positioning_engine.dart';
import '../base_glyph_renderer.dart';

/// Renderer especializado Only for stems (stems) de notes.
///
/// Responsabilidade única: desenhar stems de notes using
/// âncoras SMuFL for posicionamento preciso.
class StemRenderer extends BaseGlyphRenderer {
  final MusicScoreTheme theme;
  final double stemThickness;
  final SMuFLPositioningEngine positioningEngine;

  StemRenderer({
    required super.metadata,
    required this.theme,
    required super.coordinates,
    required super.glyphSize,
    required this.stemThickness,
    required this.positioningEngine,
  });

  late final core.StemPainter _painter = core.StemPainter(
    positioningEngine: positioningEngine,
    staffSpace: coordinates.staffSpace,
    stemThickness: stemThickness,
    color: theme.stemColor.toARGB32(),
  );

  /// The core painter this renderer draws with (for a renderer that
  /// assembles it with others, such as the note renderer).
  core.StemPainter get corePainter => _painter;

  /// Draws the stem of a note and returns its end (where a flag goes): the
  /// core's [core.StemPainter].
  Offset render(
    Canvas canvas,
    Offset notePosition,
    String noteheadGlyph,
    int staffPosition,
    bool stemUp,
    int beamCount, {
    bool isBeamed = false,
  }) {
    final end = _painter.paint(
      notationCanvasOf(canvas),
      core.Offset2D(notePosition.dx, notePosition.dy),
      noteheadGlyph,
      staffPosition,
      stemUp,
      beamCount,
      isBeamed: isBeamed,
    );
    return Offset(end.dx, end.dy);
  }
}
