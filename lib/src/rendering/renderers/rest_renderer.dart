// lib/src/rendering/renderers/rest_renderer.dart
// Refactored implementation: Herda de BaseGlyphRenderer
//
// MELHORIAS IMPLEMENTADAS (Fase 2):
// ✅ Herda de BaseGlyphRenderer for Rendering consistente
// ✅ Uses drawGlyphWithBBox for 100% conformidade SMuFL
// ✅ Cache automático de TextPainters for melhor performance
// ✅ Elimina method _drawGlyph duplicado (30 lines)

import 'package:flutter/widgets.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../../../core/core.dart';
import '../flutter_music_font_face.dart';
import '../flutter_notation_canvas.dart';
import '../../layout/collision_detector.dart'; // CORREÇÃO: Import collision detector
import '../../smufl/smufl_metadata_loader.dart';
import '../../theme/music_score_theme.dart';
import '../staff_coordinate_system.dart';
import 'base_glyph_renderer.dart';
import 'ornament_renderer.dart';
// ignore: implementation_imports
import 'package:notemus_core/src/layout/chord_geometry.dart' show RestGlyphs;

class RestRenderer extends BaseGlyphRenderer {
  final MusicScoreTheme theme;
  final OrnamentRenderer ornamentRenderer;

  // ignore: use_super_parameters
  RestRenderer({
    required StaffCoordinateSystem coordinates,
    required SmuflMetadata metadata,
    required this.theme,
    required double glyphSize,
    required this.ornamentRenderer,
    CollisionDetector?
    collisionDetector, // CORREÇÃO: Adicionar collision detector
  }) : super(
         coordinates: coordinates,
         metadata: metadata,
         glyphSize: glyphSize,
         collisionDetector: collisionDetector, // CORREÇÃO: Passar para super
       );

  /// SMuFL glyph this renderer draws for a rest of [durationType].
  ///
  /// Exposed as a pure function because `LayoutEngine` has to reserve the
  /// advance width of the glyph that will ACTUALLY be drawn. It used to give
  /// every rest a flat 1.5 staff spaces whatever its duration, while Bravura's
  /// measured advances are `restWhole` 1.132, `restHalf` 1.132,
  /// `restQuarter` 1.08, `rest8th` 1.0, `rest16th` 1.28, `rest32nd` 1.452,
  /// `rest64th` 1.696 — so an eighth rest was over-reserved by half a staff
  /// space (6.00 px at staffSpace 12) while a 64th, which is wider than the
  /// flat constant, was under-reserved.
  ///
  /// Durations below a 64th fall back to `restQuarter`, which is what this
  /// renderer has always drawn for them; the reservation matches the drawing
  /// by construction, and adding the missing `rest128th`/`rest256th`/… glyphs
  /// is a rendering change, not a spacing one.
  static String glyphNameFor(DurationType durationType) =>
      RestGlyphs.glyphNameFor(durationType);

  /// Staff position the rest glyph hangs from / sits on, per Behind Bars
  /// (Gould p.109-110) and the SMuFL baseline convention documented in
  /// [render]. Even voice numbers are placed below the middle line.
  ///
  /// Delegates to [RestGlyphs.staffPositionFor], which the layout also reads
  /// to keep beams of another voice clear of the rest.
  static int staffPositionFor(DurationType durationType, {int? voiceNumber}) =>
      RestGlyphs.staffPositionFor(durationType, voiceNumber: voiceNumber);

  late final core.RestPainter _painter = core.RestPainter(
    face: FlutterMusicFontFace.of(metadata),
    staffSpace: coordinates.staffSpace,
    glyphSize: glyphSize,
    color: theme.restColor.toARGB32(),
  );

  /// Draws [rest] at [position]: the core's [core.RestPainter], with every
  /// glyph registered with the collision detector as before, then the
  /// rest's ornaments.
  ///
  /// [staffPosition] is the layout's decision (`LayoutEngine.restStaffPositions`:
  /// a rest of a polyphonic passage moved clear of the other voice and of its
  /// own beam) and wins when given; without it the rest takes the standard
  /// position for [voiceNumber].
  void render(
    Canvas canvas,
    Rest rest,
    Offset position, {
    int? voiceNumber,
    int? staffPosition,
  }) {
    final restPosition = _painter.paint(
      notationCanvasOf(canvas),
      rest,
      core.Offset2D(position.dx, position.dy),
      staffMiddleY: coordinates.staffBaseline.dy,
      voiceNumber: voiceNumber,
      staffPosition: staffPosition,
      onGlyph: (placed, requested) => registerPlacedGlyph(
        placed,
        requested,
        requested == 'augmentationDot'
            ? const GlyphDrawOptions()
            : GlyphDrawOptions.restDefault,
      ),
    );

    // Ornaments of the rest, still drawn by the Flutter ornament renderer.
    if (rest.ornaments.isNotEmpty) {
      final placeholderNote = Note(
        pitch: Pitch(step: 'B', octave: 4), // middle of the staff
        duration: rest.duration,
        ornaments: rest.ornaments,
      );
      ornamentRenderer.renderForNote(
        canvas,
        placeholderNote,
        Offset(restPosition.dx, restPosition.dy),
        0,
      );
    }
  }
}
