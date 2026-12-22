// packages/notemus_core/lib/src/rendering/painting/note_primitives_painter.dart
//
// The parts a note is drawn from, in pure Dart: its stem (attached at the
// notehead's SMuFL stem anchor), its flag (on the stem's end by the flag's
// own anchor), its augmentation dots (in the space above a note on a line),
// its ledger lines (centred on the notehead, `legerLineExtension` beyond it)
// and its accidental (with cautionary parentheses or editorial brackets).

import '../../../core/core.dart';
import '../../geometry/geometry.dart';
import '../../layout/chord_geometry.dart' show AccidentalGlyphs, ChordLayout;
import '../../vector/display_list.dart';
import '../../vector/notation_canvas.dart';
import '../accidental_resolver.dart' show AccidentalDisplay;
import '../smufl_positioning_engine.dart';
import '../staff_position_calculator.dart';
import 'articulation_painter.dart' show GlyphDrawn;
import 'glyph_painting.dart';
import 'music_font_face.dart';

/// Paints stems.
class StemPainter {
  /// The positioning engine (stem anchors and lengths).
  final SMuFLPositioningEngine positioningEngine;

  /// Distance between two staff lines.
  final double staffSpace;

  /// Thickness of a stem, in pixels.
  final double stemThickness;

  /// Colour of the stems (ARGB).
  final int color;

  /// Creates a painter.
  const StemPainter({
    required this.positioningEngine,
    required this.staffSpace,
    required this.stemThickness,
    required this.color,
  });

  /// Paints the stem of the note whose notehead [noteheadGlyph] has its
  /// origin at [notePosition], and returns the stem's end (where a flag
  /// goes).
  Offset2D paint(
    NotationCanvas canvas,
    Offset2D notePosition,
    String noteheadGlyph,
    int staffPosition,
    bool stemUp,
    int beamCount, {
    bool isBeamed = false,
  }) {
    // The SMuFL stem anchor of the notehead plus half a stem thickness, in
    // staff spaces, so stems stay proportional at any staff space.
    final attachment = positioningEngine.calculateStemAttachmentOffset(
      noteheadGlyphName: noteheadGlyph,
      stemUp: stemUp,
      staffSpace: staffSpace,
    );
    final stemX = notePosition.dx + attachment.dx;
    final stemStartY = notePosition.dy + attachment.dy;
    final stemLength =
        positioningEngine.calculateStemLength(
          staffPosition: staffPosition,
          stemUp: stemUp,
          beamCount: beamCount,
          isBeamed: isBeamed,
        ) *
        staffSpace;
    final stemEndY = stemUp ? stemStartY - stemLength : stemStartY + stemLength;
    canvas.drawLine(
      Offset2D(stemX, stemStartY),
      Offset2D(stemX, stemEndY),
      DlPaint(color: color, stroke: true, strokeWidth: stemThickness),
    );
    return Offset2D(stemX, stemEndY);
  }
}

/// Paints flags.
class FlagPainter {
  /// The music font.
  final MusicFontFace face;

  /// The positioning engine (flag anchors, stem thickness).
  final SMuFLPositioningEngine positioningEngine;

  /// Distance between two staff lines.
  final double staffSpace;

  /// The glyph size of the staff.
  final double glyphSize;

  /// Colour of the flags (ARGB; the stem colour).
  final int color;

  /// Small downward optical nudge of a down-flag, in staff spaces.
  static const double flagDownYNudgeSS = 0.0417;

  /// Creates a painter.
  const FlagPainter({
    required this.face,
    required this.positioningEngine,
    required this.staffSpace,
    required this.glyphSize,
    required this.color,
  });

  /// Paints the flag of a note of [duration] on the stem ending at
  /// [stemEnd], if the duration has one.
  void paint(
    NotationCanvas canvas,
    Offset2D stemEnd,
    DurationType duration,
    bool stemUp, {
    GlyphDrawn? onGlyph,
  }) {
    final flagGlyph = glyphNameFor(duration, stemUp: stemUp);
    if (flagGlyph == null) return;
    final flagAnchor = positioningEngine.getFlagAnchor(flagGlyph);
    final anchorX = flagAnchor.dx * staffSpace;
    final anchorY = -flagAnchor.dy * staffSpace;
    // Aligned to the stem's edge by half a stem thickness; the down-flag
    // keeps a tiny proportional nudge.
    final halfStemPx = (positioningEngine.stemThickness / 2) * staffSpace;
    final yNudge = stemUp ? 0.0 : flagDownYNudgeSS * staffSpace;
    final flagX = stemEnd.dx - anchorX - halfStemPx;
    final flagY = stemEnd.dy - anchorY - yNudge;
    final placed = drawSmuflGlyphWithBBox(
      canvas,
      face,
      glyphName: flagGlyph,
      position: Offset2D(flagX, flagY),
      color: color,
      staffSpace: staffSpace,
      defaultSize: glyphSize,
    );
    if (placed != null) onGlyph?.call(placed, flagGlyph);
  }

  /// The SMuFL flag of [duration], or null for a duration without one.
  static String? glyphNameFor(DurationType duration, {required bool stemUp}) =>
      switch (duration) {
        DurationType.eighth => stemUp ? 'flag8thUp' : 'flag8thDown',
        DurationType.sixteenth => stemUp ? 'flag16thUp' : 'flag16thDown',
        DurationType.thirtySecond => stemUp ? 'flag32ndUp' : 'flag32ndDown',
        DurationType.sixtyFourth => stemUp ? 'flag64thUp' : 'flag64thDown',
        _ => null,
      };
}

/// Paints the augmentation dots of a note.
class AugmentationDotPainter {
  /// The music font.
  final MusicFontFace face;

  /// Distance between two staff lines.
  final double staffSpace;

  /// The glyph size of the staff.
  final double glyphSize;

  /// The y of the middle staff line.
  final double staffMiddleY;

  /// Colour of the dots (ARGB; the notehead colour).
  final int color;

  /// Creates a painter.
  const AugmentationDotPainter({
    required this.face,
    required this.staffSpace,
    required this.glyphSize,
    required this.staffMiddleY,
    required this.color,
  });

  /// The staff position of the dots of a note at [noteStaffPosition]: the
  /// space above a note on a line, the note's own space otherwise.
  static int dotStaffPosition(int noteStaffPosition) =>
      noteStaffPosition.isEven ? noteStaffPosition + 1 : noteStaffPosition;

  /// The y of staff position [dotStaffPosition].
  double dotY(int dotStaffPosition) =>
      staffMiddleY - (dotStaffPosition * staffSpace * 0.5);

  /// Paints the dots of [note], whose notehead origin is at [notePosition].
  void paint(
    NotationCanvas canvas,
    Note note,
    Offset2D notePosition,
    int staffPosition,
  ) => paintDots(canvas, note.duration.dots, notePosition, staffPosition);

  /// Paints [count] dots for a notehead at [staffPosition], the first one a
  /// staff space right of [notePosition] (each note of a chord has its own).
  void paintDots(
    NotationCanvas canvas,
    int count,
    Offset2D notePosition,
    int staffPosition,
  ) {
    if (count == 0) return;
    final y = dotY(dotStaffPosition(staffPosition));
    final dotStartX = notePosition.dx + (staffSpace * 1.0);
    for (int index = 0; index < count; index++) {
      final dotX = dotStartX + (index * staffSpace * 0.6);
      drawSmuflGlyphWithBBox(
        canvas,
        face,
        glyphName: 'augmentationDot',
        position: Offset2D(dotX, y),
        color: color,
        staffSpace: staffSpace,
        defaultSize: glyphSize,
        placement: const GlyphPlacement(centerHorizontally: true),
      );
    }
  }
}

/// Paints ledger lines.
class LedgerLinePainter {
  /// The music font.
  final MusicFontFace face;

  /// Distance between two staff lines.
  final double staffSpace;

  /// The y of the middle staff line.
  final double staffMiddleY;

  /// Colour of the ledger lines (ARGB; the staff line colour).
  final int color;

  /// Creates a painter.
  const LedgerLinePainter({
    required this.face,
    required this.staffSpace,
    required this.staffMiddleY,
    required this.color,
  });

  /// Paints the ledger lines of a note at [staffPosition] whose notehead
  /// [noteheadGlyph] has its left edge at [noteX].
  void paint(
    NotationCanvas canvas,
    double noteX,
    int staffPosition,
    String noteheadGlyph,
  ) {
    if (!StaffPositionCalculator.needsLedgerLines(staffPosition)) return;

    // Heavier than staff lines: SMuFL legerLineThickness (0.16 SS) against
    // staffLineThickness (0.13 SS).
    final paint = DlPaint(
      color: color,
      stroke: true,
      strokeWidth:
          (face.metrics.engravingDefaultValue('legerLineThickness') ?? 0.16) *
          staffSpace,
    );

    // Centred on the notehead: [noteX] is the glyph's left edge.
    final box = face.metrics.glyphBox(noteheadGlyph);
    final centerOffsetSS = box != null
        ? (box.southWest.dx + box.northEast.dx) / 2
        : 1.18 / 2;
    final noteCenterX = noteX + centerOffsetSS * staffSpace;
    final noteWidth = box != null
        ? (box.northEast.dx - box.southWest.dx) * staffSpace
        : (staffSpace * 1.18);
    final extension =
        (face.metrics.engravingDefaultValue('legerLineExtension') ?? 0.4) *
        staffSpace;
    final totalWidth = noteWidth + (2 * extension);

    for (final pos in StaffPositionCalculator.getLedgerLinePositions(
      staffPosition,
    )) {
      final y = StaffPositionCalculator.toPixelY(pos, staffSpace, staffMiddleY);
      final lineStartX = noteCenterX - (totalWidth / 2);
      final lineEndX = noteCenterX + (totalWidth / 2);
      canvas.drawLine(Offset2D(lineStartX, y), Offset2D(lineEndX, y), paint);
    }
  }
}

/// Paints accidentals, enclosed by cautionary parentheses or editorial
/// brackets when asked.
class AccidentalPainter {
  /// The music font.
  final MusicFontFace face;

  /// The positioning engine (accidental positions).
  final SMuFLPositioningEngine positioningEngine;

  /// Distance between two staff lines.
  final double staffSpace;

  /// The glyph size of the staff.
  final double glyphSize;

  /// Colour of the accidentals (ARGB).
  final int color;

  /// Creates a painter.
  const AccidentalPainter({
    required this.face,
    required this.positioningEngine,
    required this.staffSpace,
    required this.glyphSize,
    required this.color,
  });

  void _glyph(
    NotationCanvas canvas,
    String glyphName,
    Offset2D position,
    int color,
    GlyphPlacement placement,
    GlyphDrawn? onGlyph,
  ) {
    final placed = drawSmuflGlyphWithBBox(
      canvas,
      face,
      glyphName: glyphName,
      position: position,
      color: color,
      staffSpace: staffSpace,
      defaultSize: glyphSize,
      placement: placement,
    );
    if (placed != null) onGlyph?.call(placed, glyphName);
  }

  /// Draws [glyphName] enclosed by [paren], the whole group starting at
  /// [leftX] on the [y] baseline: the left sign, a gap, the accidental, a
  /// gap, the right sign (the group spans
  /// `ChordLayout.decoratedAccidentalWidthSpaces` staff spaces).
  void paintDecorated(
    NotationCanvas canvas, {
    required String glyphName,
    required double leftX,
    required double y,
    required int color,
    AccidentalParenthesis paren = AccidentalParenthesis.none,
    GlyphPlacement placement = const GlyphPlacement(),
    GlyphDrawn? onGlyph,
  }) {
    final left = AccidentalGlyphs.leftSignGlyph(paren);
    final right = AccidentalGlyphs.rightSignGlyph(paren);
    if (left == null || right == null) {
      _glyph(canvas, glyphName, Offset2D(leftX, y), color, placement, onGlyph);
      return;
    }
    final gap = AccidentalGlyphs.parenthesisGapSpaces * staffSpace;
    final leftWidth =
        AccidentalGlyphs.glyphWidthSpacesFor(face.metrics, left) * staffSpace;
    final accidentalWidth =
        AccidentalGlyphs.glyphWidthSpacesFor(face.metrics, glyphName) *
        staffSpace;
    final accidentalX = leftX + leftWidth + gap;
    _glyph(canvas, left, Offset2D(leftX, y), color, placement, onGlyph);
    _glyph(
      canvas,
      glyphName,
      Offset2D(accidentalX, y),
      color,
      placement,
      onGlyph,
    );
    _glyph(
      canvas,
      right,
      Offset2D(accidentalX + accidentalWidth + gap, y),
      color,
      placement,
      onGlyph,
    );
  }

  /// Paints the accidental of [note], whose notehead origin is at
  /// [notePosition], as the within-measure decision [display] says;
  /// [parenthesis] defaults to the note's own.
  ///
  /// An enclosure claims its width on the LEFT: the group's right edge stays
  /// where the bare accidental's was, so the right sign never meets the
  /// notehead.
  void paint(
    NotationCanvas canvas,
    Note note,
    Offset2D notePosition,
    double staffPosition, {
    AccidentalDisplay display = AccidentalDisplay.show,
    AccidentalParenthesis? parenthesis,
    GlyphDrawn? onGlyph,
  }) {
    if (display == AccidentalDisplay.hide) return;
    final String? accidentalGlyph = display == AccidentalDisplay.natural
        ? 'accidentalNatural'
        : note.pitch.accidentalGlyph;
    if (accidentalGlyph == null) return;

    final paren = parenthesis ?? note.accidentalParenthesis;
    final noteheadGlyph = note.duration.type.glyphName;
    final accidentalPosition = positioningEngine.calculateAccidentalPosition(
      accidentalGlyph: accidentalGlyph,
      noteheadGlyph: noteheadGlyph,
      staffPosition: staffPosition,
    );
    final accidentalX = notePosition.dx + (accidentalPosition.dx * staffSpace);
    final accidentalY = notePosition.dy + (accidentalPosition.dy * staffSpace);

    final bareWidth =
        AccidentalGlyphs.glyphWidthSpacesFor(face.metrics, accidentalGlyph) *
        staffSpace;
    final groupWidth =
        ChordLayout.decoratedAccidentalWidthSpaces(
          face.metrics,
          accidentalGlyph,
          paren,
        ) *
        staffSpace;
    paintDecorated(
      canvas,
      glyphName: accidentalGlyph,
      leftX: accidentalX + bareWidth - groupWidth,
      y: accidentalY,
      color: color,
      paren: paren,
      onGlyph: onGlyph,
    );
  }
}
