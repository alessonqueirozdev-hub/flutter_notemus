// packages/notemus_core/lib/src/rendering/painting/articulation_painter.dart
//
// Articulations, in pure Dart: stacked outward from the notehead (dot and
// tenuto closest, accent and marcato outside, bowings and mutes outermost),
// opposite the stem except marcato, which always goes above (Behind Bars
// p.117), each centred on its SMuFL `opticalCenter` anchor.

import '../../../core/core.dart';
import '../../geometry/geometry.dart';
import '../../vector/notation_canvas.dart';
import 'glyph_painting.dart';
import 'music_font_face.dart';

/// Called for every glyph a painter draws, with the glyph as drawn and the
/// name it asked for: the hook a caller tracks collisions with.
typedef GlyphDrawn = void Function(PlacedGlyph placed, String requestedName);

/// Paints the articulations of a note.
class ArticulationPainter {
  /// The music font.
  final MusicFontFace face;

  /// Distance between two staff lines.
  final double staffSpace;

  /// The glyph size of the staff (articulations are drawn at 80 % of it).
  final double glyphSize;

  /// Colour of the articulations (ARGB).
  final int color;

  /// Creates a painter.
  const ArticulationPainter({
    required this.face,
    required this.staffSpace,
    required this.glyphSize,
    required this.color,
  });

  /// Paints [articulations] of the note whose notehead origin is at
  /// [notePos] and whose stem goes up when [stemUp].
  void paint(
    NotationCanvas canvas,
    List<ArticulationType> articulations,
    Offset2D notePos, {
    required bool stemUp,
    GlyphDrawn? onGlyph,
  }) {
    if (articulations.isEmpty) return;

    // Marcato is always placed above the note (Behind Bars p.117), regardless
    // of stem direction; otherwise articulations sit opposite the stem.
    final hasMarcato = articulations.any(
      (a) =>
          a == ArticulationType.marcato || a == ArticulationType.strongAccent,
    );
    final articulationAbove = hasMarcato ? true : !stemUp;

    // Stack multiple articulations outward from the notehead (Behind Bars):
    // dot/tenuto closest, accent/marcato outside, bowing/mutes outermost.
    final ordered = [...articulations]
      ..sort((a, b) => stackRank(a).compareTo(stackRank(b)));

    var nextClearSS = 0.0;
    var first = true;
    for (final articulation in ordered) {
      final glyphName = glyphNameFor(articulation, above: articulationAbove);
      if (glyphName == null) continue;

      // Behind Bars: 0.5 SS clearance from the notehead to the optical centre
      // of the FIRST articulation; each further mark stacks beyond it.
      if (first) {
        nextClearSS = clearanceSS(articulation);
        first = false;
      }
      final clearance = nextClearSS;
      final yOffsetPx = articulationAbove
          ? -staffSpace * clearance
          : staffSpace * clearance;
      final target = Offset2D(notePos.dx, notePos.dy + yOffsetPx);
      final placed = drawSmuflGlyphAlignedToAnchor(
        canvas,
        face,
        glyphName: glyphName,
        anchorName: 'opticalCenter',
        target: target,
        color: color,
        staffSpace: staffSpace,
        defaultSize: glyphSize,
        placement: GlyphPlacement(
          centerHorizontally: true,
          size: glyphSize * 0.8,
        ),
      );
      if (placed != null) onGlyph?.call(placed, glyphName);

      final box = face.metrics.glyphBox(glyphName);
      final glyphHeight = box == null
          ? 0.8
          : box.northEast.dy - box.southWest.dy;
      nextClearSS += glyphHeight + 0.3;
    }
  }

  /// Stacking order from the notehead outward (lower = closer).
  static int stackRank(ArticulationType type) => switch (type) {
    ArticulationType.staccato || ArticulationType.staccatissimo => 0,
    ArticulationType.tenuto || ArticulationType.portato => 1,
    ArticulationType.accent => 2,
    ArticulationType.strongAccent || ArticulationType.marcato => 3,
    _ => 4,
  };

  /// The SMuFL glyph of [type], above or below the note, or null for an
  /// articulation drawn otherwise (legato is a slur).
  static String? glyphNameFor(
    ArticulationType type, {
    required bool above,
  }) => switch (type) {
    ArticulationType.staccato => 'augmentationDot',
    ArticulationType.staccatissimo =>
      above ? 'articStaccatissimoAbove' : 'articStaccatissimoBelow',
    ArticulationType.accent => above ? 'articAccentAbove' : 'articAccentBelow',
    ArticulationType.strongAccent || ArticulationType.marcato =>
      above ? 'articMarcatoAbove' : 'articMarcatoBelow',
    ArticulationType.tenuto => above ? 'articTenutoAbove' : 'articTenutoBelow',
    ArticulationType.upBow => 'stringsUpBow',
    ArticulationType.downBow => 'stringsDownBow',
    ArticulationType.harmonics => 'stringsHarmonic',
    ArticulationType.pizzicato => 'pluckedPizzicato',
    ArticulationType.portato =>
      above ? 'articTenutoStaccatoAbove' : 'articTenutoStaccatoBelow',
    ArticulationType.snap =>
      above ? 'pluckedSnapPizzicatoAbove' : 'pluckedSnapPizzicatoBelow',
    ArticulationType.thumb => 'stringsThumbPosition',
    ArticulationType.stopped => 'brassMuteClosed',
    ArticulationType.open => 'brassMuteOpen',
    ArticulationType.halfStopped => 'brassMuteHalfClosed',
    ArticulationType.legato => null,
  };

  /// Distance from the notehead origin to the optical centre of the first
  /// articulation [type], in staff spaces.
  ///
  /// Clearance is measured from the notehead Y origin (SMuFL glyph origin =
  /// vertical centre of the notehead). Behind Bars: minimum 0.5 SS from the
  /// notehead EDGE; with a notehead about 0.7 SS tall, centre to edge is
  /// about 0.35 SS, so centre to articulation is 0.35 + the gap.
  static double clearanceSS(ArticulationType type) => switch (type) {
    ArticulationType.staccato => 1.0,
    ArticulationType.tenuto => 1.1,
    ArticulationType.accent => 1.2,
    ArticulationType.strongAccent || ArticulationType.marcato => 1.3,
    ArticulationType.staccatissimo => 1.2,
    ArticulationType.upBow ||
    ArticulationType.downBow ||
    ArticulationType.harmonics ||
    ArticulationType.pizzicato => 1.3,
    _ => 1.0,
  };
}
