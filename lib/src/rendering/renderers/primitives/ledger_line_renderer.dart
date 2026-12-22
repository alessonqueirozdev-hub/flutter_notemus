// lib/src/rendering/renderers/primitives/ledger_line_renderer.dart

import 'package:flutter/widgets.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../../flutter_music_font_face.dart';
import '../../flutter_notation_canvas.dart';
import '../../../theme/music_score_theme.dart';
import '../base_glyph_renderer.dart';

/// Renderer especializado Only for ledger lines (ledger lines).
///
/// Responsabilidade única: desenhar ledger lines for notes
/// outside of the staff.
class LedgerLineRenderer extends BaseGlyphRenderer {
  final MusicScoreTheme theme;
  final double staffLineThickness;

  LedgerLineRenderer({
    required super.metadata,
    required this.theme,
    required super.coordinates,
    required super.glyphSize,
    required this.staffLineThickness,
  });

  late final core.LedgerLinePainter _painter = core.LedgerLinePainter(
    face: FlutterMusicFontFace.of(metadata),
    staffSpace: coordinates.staffSpace,
    staffMiddleY: coordinates.staffBaseline.dy,
    color: theme.staffLineColor.toARGB32(),
  );

  /// The core painter this renderer draws with (for a renderer that
  /// assembles it with others, such as the note renderer).
  core.LedgerLinePainter get corePainter => _painter;

  /// Draws the ledger lines of a note whose notehead's left edge is at
  /// [notePosition]: the core's [core.LedgerLinePainter].
  void render(
    Canvas canvas,
    double notePosition,
    int staffPosition,
    String noteheadGlyph,
  ) {
    if (!theme.showLedgerLines) return;
    _painter.paint(
      notationCanvasOf(canvas),
      notePosition,
      staffPosition,
      noteheadGlyph,
    );
  }
}
