// lib/src/rendering/renderers/ornament_renderer.dart

import 'package:flutter/widgets.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../../../core/core.dart';
import '../../theme/music_score_theme.dart';
import '../flutter_music_font_face.dart';
import '../flutter_notation_canvas.dart';
import 'base_glyph_renderer.dart';

class OrnamentRenderer extends BaseGlyphRenderer {
  final MusicScoreTheme theme;
  final double staffLineThickness;

  OrnamentRenderer({
    required super.coordinates,
    required super.metadata,
    required this.theme,
    required super.glyphSize,
    required this.staffLineThickness,
    super.collisionDetector, // CORREÇÃO: Passar collision detector para BaseGlyphRenderer
  });

  /// The layout's stem decision for an element (`LayoutEngine.stemDirectionOf`),
  /// set by `StaffRenderer`; it wins over the voice number when it answers.
  StemDirection? Function(MusicalElement element)? stemDirectionOf;

  late final core.OrnamentPainter _painter = core.OrnamentPainter(
    face: FlutterMusicFontFace.of(metadata),
    staffSpace: coordinates.staffSpace,
    glyphSize: glyphSize,
    color: (theme.ornamentColor ?? theme.noteheadColor).toARGB32(),
    staffMiddleY: coordinates.staffBaseline.dy,
    // Read at paint time: StaffRenderer sets [stemDirectionOf] after
    // construction.
    stemDirectionOf: (element) => stemDirectionOf?.call(element),
  );

  /// The core painter this renderer draws with (for a renderer that
  /// assembles it with others, such as the note renderer).
  core.OrnamentPainter get corePainter => _painter;

  /// Every grace note and ornament sign is registered with the collision
  /// detector as before (the arpeggio tiles never were).
  void coreGlyphDrawn(core.PlacedGlyph placed, String requested) =>
      registerPlacedGlyph(
        placed,
        requested,
        GlyphDrawOptions.ornamentDefault.copyWith(),
      );

  /// Draws the ornaments of [note]: the core's [core.OrnamentPainter].
  void renderForNote(
    Canvas canvas,
    Note note,
    Offset notePos,
    int staffPosition, {
    int? voiceNumber,
  }) {
    if (note.ornaments.isEmpty) return;
    _painter.paintForNote(
      notationCanvasOf(canvas),
      note,
      core.Offset2D(notePos.dx, notePos.dy),
      staffPosition,
      voiceNumber: voiceNumber,
      onGlyph: coreGlyphDrawn,
    );
  }

  /// Draws the ornaments of [chord]: the core's [core.OrnamentPainter].
  void renderForChord(
    Canvas canvas,
    Chord chord,
    Offset chordPos,
    int highestPos,
    int lowestPos, {
    int? voiceNumber,
    double? leadingNoteCenterX,
    double? arpeggioReferenceCenterX,
    bool stemUp = true,
  }) {
    if (chord.ornaments.isEmpty) return;
    _painter.paintForChord(
      notationCanvasOf(canvas),
      chord,
      core.Offset2D(chordPos.dx, chordPos.dy),
      highestPos,
      lowestPos,
      voiceNumber: voiceNumber,
      leadingNoteCenterX: leadingNoteCenterX,
      arpeggioReferenceCenterX: arpeggioReferenceCenterX,
      stemUp: stemUp,
      onGlyph: coreGlyphDrawn,
    );
  }
}
