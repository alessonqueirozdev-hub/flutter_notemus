// packages/notemus_core/lib/src/rendering/painting/ornament_painter.dart
//
// Ornaments, in pure Dart: trills, mordents, turns and fermatas centred on
// their SMuFL optical centre above or below the note, grace notes before it
// with a short tapered slur to it, and arpeggio signs as a column of rotated
// wiggle tiles to the left of the chord.

import 'dart:math' as math;

import '../../../core/core.dart';
import '../../geometry/geometry.dart';
import '../../vector/display_list.dart';
import '../../vector/notation_canvas.dart';
import '../grace_note_geometry.dart';
import '../staff_position_calculator.dart';
import '../stem_decision.dart';
import 'articulation_painter.dart' show GlyphDrawn;
import 'glyph_painting.dart';
import 'music_font_face.dart';

/// Paints the ornaments of notes and chords.
class OrnamentPainter {
  /// The music font.
  final MusicFontFace face;

  /// Distance between two staff lines.
  final double staffSpace;

  /// The glyph size of the staff.
  final double glyphSize;

  /// Colour of the ornaments (ARGB).
  final int color;

  /// The y of the middle staff line.
  final double staffMiddleY;

  /// The layout's stem decision for an element
  /// (`LayoutEngine.stemDirectionOf`); it wins over the voice number when it
  /// answers.
  final StemDirection? Function(MusicalElement element)? stemDirectionOf;

  /// Creates a painter.
  const OrnamentPainter({
    required this.face,
    required this.staffSpace,
    required this.glyphSize,
    required this.color,
    required this.staffMiddleY,
    this.stemDirectionOf,
  });

  /// The y of staff line [lineNumber] (1 = bottom, 5 = top).
  double _staffLineY(int lineNumber) {
    final offsetFromBaseline = (lineNumber - 3) * staffSpace;
    return staffMiddleY - offsetFromBaseline;
  }

  /// Paints the ornaments of [note], whose notehead origin is at [notePos]
  /// and whose staff position is [staffPosition]. [onGlyph] hears every
  /// grace note and ornament sign drawn (not the arpeggio tiles).
  void paintForNote(
    NotationCanvas canvas,
    Note note,
    Offset2D notePos,
    int staffPosition, {
    int? voiceNumber,
    GlyphDrawn? onGlyph,
  }) {
    if (note.ornaments.isEmpty) return;

    for (final ornament in note.ornaments) {
      if (isLineOrnament(ornament.type)) continue;

      if (ornament.type == OrnamentType.arpeggio) {
        final verticalHalfExtent = _noteheadVerticalHalfExtent();
        _paintArpeggio(
          canvas,
          notePos,
          notePos.dy + verticalHalfExtent,
          notePos.dy - verticalHalfExtent,
        );
        continue;
      }

      final glyphName = glyphNameFor(ornament.type);
      if (glyphName == null) continue;

      final isGraceNote = isGraceNoteOrnament(ornament.type);
      final ornamentSize = isGraceNote ? glyphSize * 0.6 : glyphSize * 0.85;
      final noteStemUp = _resolveStemUp(note, staffPosition, voiceNumber);

      if (isGraceNote) {
        // Grace notes: before the main note, at its pitch.
        final graceGlyphName = resolveGraceGlyphName(note) ?? glyphName;
        final graceStemUp = !graceGlyphName.contains('StemDown');
        final graceOrigin = graceGlyphOriginForNote(note, notePos, staffSpace);
        _glyph(
          canvas,
          graceGlyphName,
          graceOrigin,
          GlyphPlacement(centerHorizontally: true, size: ornamentSize),
          onGlyph,
        );
        _paintGraceSlur(
          canvas,
          graceOrigin: graceOrigin,
          mainNotePos: notePos,
          ornamentSize: ornamentSize,
          placementAbove: !noteStemUp,
          graceStemUp: graceStemUp,
          mainNoteStemUp: noteStemUp,
        );
      } else {
        final ornamentAbove = _isOrnamentAbove(note, ornament, voiceNumber);
        final ornamentY = _ornamentY(
          notePos.dy,
          ornamentAbove,
          staffPosition,
          stemUp: noteStemUp,
        );
        final ornamentX = _ornamentX(
          note,
          notePos.dx,
          ornamentAbove: ornamentAbove,
          stemUp: noteStemUp,
          voiceNumber: voiceNumber,
        );
        _anchored(
          canvas,
          glyphName,
          Offset2D(ornamentX, ornamentY),
          ornamentSize,
          onGlyph,
        );
      }
    }
  }

  /// Paints the ornaments of [chord] at [chordPos] (its left drawing edge),
  /// whose highest and lowest notes are at staff positions [highestPos] and
  /// [lowestPos].
  void paintForChord(
    NotationCanvas canvas,
    Chord chord,
    Offset2D chordPos,
    int highestPos,
    int lowestPos, {
    int? voiceNumber,
    double? leadingNoteCenterX,
    double? arpeggioReferenceCenterX,
    bool stemUp = true,
    GlyphDrawn? onGlyph,
  }) {
    if (chord.ornaments.isEmpty) return;
    final highestY = staffMiddleY - (highestPos * staffSpace * 0.5);
    final lowestY = staffMiddleY - (lowestPos * staffSpace * 0.5);

    for (final ornament in chord.ornaments) {
      if (ornament.type == OrnamentType.arpeggio) {
        final arpeggioAnchorX = arpeggioReferenceCenterX ?? chordPos.dx;
        final verticalHalfExtent = _noteheadVerticalHalfExtent();
        _paintArpeggio(
          canvas,
          Offset2D(arpeggioAnchorX, chordPos.dy),
          lowestY + verticalHalfExtent,
          highestY - verticalHalfExtent,
        );
        continue;
      }

      final glyphName = glyphNameFor(ornament.type);
      if (glyphName == null) continue;

      final isGraceNote = isGraceNoteOrnament(ornament.type);
      final ornamentSize = isGraceNote ? glyphSize * 0.6 : glyphSize * 0.9;

      if (isGraceNote) {
        final graceGlyphName =
            resolveGraceGlyphNameFromOrnaments(chord.ornaments) ?? glyphName;
        final graceStemUp = !graceGlyphName.contains('StemDown');
        final gracePlacementAbove = !stemUp;
        final graceTargetY = gracePlacementAbove ? highestY : lowestY;
        final graceOrigin = graceGlyphOriginForChord(
          chord,
          chordPos,
          graceTargetY,
          staffSpace,
        );
        _glyph(
          canvas,
          graceGlyphName,
          graceOrigin,
          GlyphPlacement(centerHorizontally: true, size: ornamentSize),
          onGlyph,
        );
        _paintGraceSlur(
          canvas,
          graceOrigin: graceOrigin,
          mainNotePos: Offset2D(
            leadingNoteCenterX ?? chordPos.dx,
            graceTargetY,
          ),
          ornamentSize: ornamentSize,
          placementAbove: gracePlacementAbove,
          graceStemUp: graceStemUp,
          mainNoteStemUp: stemUp,
        );
      } else {
        final effectiveVoice = stemVoiceFor(
          stemDirectionOf?.call(chord),
          voiceNumber,
          chord.voice,
        );
        final ornamentAbove = _isChordOrnamentAbove(ornament, effectiveVoice);
        final referenceY = ornamentAbove ? highestY : lowestY;
        final referenceStaffPosition = ornamentAbove ? highestPos : lowestPos;
        final voiceStemUp = effectiveVoice?.isOdd ?? true;
        final ornamentY = _ornamentY(
          referenceY,
          ornamentAbove,
          referenceStaffPosition,
          stemUp: voiceStemUp,
        );
        final ornamentX =
            chordPos.dx +
            ((!ornamentAbove && !voiceStemUp) ? staffSpace * 0.45 : 0.0);
        _anchored(
          canvas,
          glyphName,
          Offset2D(ornamentX, ornamentY),
          ornamentSize,
          onGlyph,
        );
      }
    }
  }

  void _glyph(
    NotationCanvas canvas,
    String glyphName,
    Offset2D position,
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

  void _anchored(
    NotationCanvas canvas,
    String glyphName,
    Offset2D target,
    double size,
    GlyphDrawn? onGlyph,
  ) {
    final placed = drawSmuflGlyphAlignedToAnchor(
      canvas,
      face,
      glyphName: glyphName,
      anchorName: 'opticalCenter',
      target: target,
      color: color,
      staffSpace: staffSpace,
      defaultSize: glyphSize,
      placement: GlyphPlacement(centerHorizontally: true, size: size),
    );
    if (placed != null) onGlyph?.call(placed, glyphName);
  }

  bool _isOrnamentAbove(Note note, Ornament ornament, int? voiceNumber) {
    if (ornament.type == OrnamentType.fermata) return true;
    if (ornament.type == OrnamentType.fermataBelow) return false;
    final effectiveVoice = stemVoiceFor(
      stemDirectionOf?.call(note),
      voiceNumber,
      note.voice,
    );
    if (effectiveVoice == null) return ornament.above;
    return effectiveVoice.isOdd;
  }

  bool _isChordOrnamentAbove(Ornament ornament, int? voiceNumber) {
    if (ornament.type == OrnamentType.fermata) return true;
    if (ornament.type == OrnamentType.fermataBelow) return false;
    if (voiceNumber == null) return true;
    return voiceNumber.isOdd;
  }

  /// Whether [type] is drawn as a line between notes (glissando, portamento,
  /// slide) rather than by this painter.
  static bool isLineOrnament(OrnamentType type) =>
      type == OrnamentType.glissando ||
      type == OrnamentType.portamento ||
      type == OrnamentType.slide;

  /// An arpeggio sign: tiles of `wiggleArpeggiatoUp` rotated -90 degrees, from
  /// above [topY] to below [bottomY], to the LEFT of the chord whose left
  /// drawing edge is [chordPos].dx (the sign is read before the notes; the
  /// stem has nothing to do with it).
  void _paintArpeggio(
    NotationCanvas canvas,
    Offset2D chordPos,
    double bottomY,
    double topY,
  ) {
    const glyphName = 'wiggleArpeggiatoUp';
    final box = face.metrics.glyphBox(glyphName);
    if (box == null) return;
    final boxWidth = box.northEast.dx - box.southWest.dx;
    final boxHeight = box.northEast.dy - box.southWest.dy;
    if (boxWidth <= 0) return;

    final tileW = boxWidth * staffSpace;

    // Rotated -90 degrees, the box HEIGHT is the horizontal extent (`.abs()`:
    // a box can report it either way round).
    final rotatedHalfWidth = (boxHeight * staffSpace * 0.5).abs();
    final gap = staffSpace * 0.4;
    // The rotation swaps the axes `centerHorizontally` and `centerVertically`
    // act on, leaving the glyph's own width uncentred along the canvas x.
    final rotationResidual = boxWidth * staffSpace;
    final tileCenterX = chordPos.dx - gap - rotatedHalfWidth - rotationResidual;

    final arpeggioTopY = math.min(topY, bottomY) - (staffSpace * 0.18);
    final arpeggioBottomY = math.max(topY, bottomY) + (staffSpace * 0.18);

    final tileVertical = tileW;
    final step = tileVertical * 0.85;
    final firstCenterY = arpeggioTopY + tileVertical * 0.5;
    final lastCenterY = arpeggioBottomY - tileVertical * 0.5;

    void drawTile(double centerY) {
      canvas
        ..save()
        ..translate(tileCenterX, centerY)
        // The horizontal glyph turned vertical, read bottom to top.
        ..rotate(-math.pi / 2);
      drawSmuflGlyphWithBBox(
        canvas,
        face,
        glyphName: glyphName,
        position: Offset2D.zero,
        color: color,
        staffSpace: staffSpace,
        defaultSize: glyphSize,
        placement: const GlyphPlacement(
          centerHorizontally: true,
          centerVertically: true,
          disableBaselineCorrection: true,
        ),
      );
      canvas.restore();
    }

    if (lastCenterY <= firstCenterY) {
      drawTile((arpeggioTopY + arpeggioBottomY) * 0.5);
      return;
    }
    for (
      double centerY = firstCenterY;
      centerY <= lastCenterY + 0.001;
      centerY += step
    ) {
      drawTile(centerY);
    }
  }

  double _noteheadVerticalHalfExtent() {
    final box = face.metrics.glyphBox('noteheadBlack');
    if (box != null) {
      final height = box.northEast.dy - box.southWest.dy;
      if (height > 0) {
        return (height * staffSpace * 0.5) + (staffSpace * 0.12);
      }
    }
    return staffSpace * 0.42;
  }

  double _ornamentY(
    double noteY,
    bool ornamentAbove,
    int staffPosition, {
    required bool stemUp,
  }) {
    final stemHeight = staffSpace * 3.5;
    if (ornamentAbove) {
      // A fixed height above the staff, for a consistent line of marks;
      // it follows the notehead only with many ledger lines.
      final standardY = _staffLineY(5) - (staffSpace * 1.8);
      if (staffPosition > 6) return noteY - (staffSpace * 1.2);
      if (stemUp) {
        final stemTipY = noteY - stemHeight;
        final clearanceFromStem = stemTipY - (staffSpace * 0.8);
        return clearanceFromStem < standardY ? clearanceFromStem : standardY;
      }
      return standardY;
    } else {
      final standardY = _staffLineY(1) + (staffSpace * 1.8);
      if (staffPosition < -6) return noteY + (staffSpace * 1.2);
      if (!stemUp) {
        final stemTipY = noteY + stemHeight;
        final clearanceFromStem = stemTipY + (staffSpace * 0.8);
        return clearanceFromStem > standardY ? clearanceFromStem : standardY;
      }
      return standardY;
    }
  }

  double _ornamentX(
    Note note,
    double noteX, {
    required bool ornamentAbove,
    required bool stemUp,
    int? voiceNumber,
  }) {
    double baseX = noteX;
    if (note.pitch.accidentalType != null) baseX += staffSpace * 0.8;
    final effectiveVoice = stemVoiceFor(
      stemDirectionOf?.call(note),
      voiceNumber,
      note.voice,
    );
    if (effectiveVoice != null &&
        effectiveVoice.isEven &&
        !ornamentAbove &&
        !stemUp) {
      baseX += staffSpace * 0.45;
    }
    return baseX;
  }

  bool _resolveStemUp(Note note, int staffPosition, int? voiceNumber) {
    final effectiveVoice = stemVoiceFor(
      stemDirectionOf?.call(note),
      voiceNumber,
      note.voice,
    );
    if (effectiveVoice != null) return effectiveVoice.isOdd;
    return StaffPositionCalculator.stemUpFor(staffPosition);
  }

  /// The SMuFL glyph of an ornament [type], or null for one this painter
  /// does not draw.
  static String? glyphNameFor(OrnamentType type) => _ornamentGlyphs[type];

  static const Map<OrnamentType, String> _ornamentGlyphs = {
    OrnamentType.trill: 'ornamentTrill',
    OrnamentType.trillFlat: 'ornamentTrillFlat',
    OrnamentType.trillNatural: 'ornamentTrillNatural',
    OrnamentType.trillSharp: 'ornamentTrillSharp',
    OrnamentType.shortTrill: 'ornamentShortTrill',
    OrnamentType.trillLigature: 'ornamentPrecompTrillLowerMordent',
    OrnamentType.mordent: 'ornamentMordent',
    OrnamentType.invertedMordent: 'ornamentMordentInverted',
    OrnamentType.mordentUpperPrefix: 'ornamentPrecompMordentUpperPrefix',
    OrnamentType.mordentLowerPrefix: 'ornamentPrecompMordentLowerPrefix',
    OrnamentType.turn: 'ornamentTurn',
    OrnamentType.turnInverted: 'ornamentTurnInverted',
    OrnamentType.invertedTurn: 'ornamentTurnInverted',
    OrnamentType.turnSlash: 'ornamentTurnSlash',
    // An appoggiatura has no slash; an acciaccatura does.
    OrnamentType.appoggiaturaUp: 'graceNoteAppoggiaturaStemUp',
    OrnamentType.appoggiaturaDown: 'graceNoteAppoggiaturaStemDown',
    OrnamentType.acciaccatura: 'graceNoteAcciaccaturaStemUp',
    OrnamentType.fermata: 'fermataAbove',
    OrnamentType.fermataBelow: 'fermataBelow',
    OrnamentType.fermataBelowInverted: 'fermataBelowInverted',
    OrnamentType.schleifer: 'ornamentSchleifer',
    OrnamentType.haydn: 'ornamentHaydn',
    OrnamentType.shake: 'ornamentShake3',
    OrnamentType.wavyLine: 'ornamentPrecompSlide',
    OrnamentType.zigZagLineNoRightEnd: 'ornamentZigZagLineNoRightEnd',
    OrnamentType.zigZagLineWithRightEnd: 'ornamentZigZagLineWithRightEnd',
    OrnamentType.zigzagLine: 'ornamentZigZagLineWithRightEnd',
    OrnamentType.scoop: 'brassBendUp',
    OrnamentType.fall: 'brassFallMedium',
    OrnamentType.doit: 'brassDoitMedium',
    OrnamentType.plop: 'brassPlop',
    OrnamentType.bend: 'brassBendUp',
    OrnamentType.grace: 'graceNoteAcciaccaturaStemUp',
  };

  /// Whether [type] is a grace note (drawn at 60 % size, per SMuFL).
  static bool isGraceNoteOrnament(OrnamentType type) =>
      type == OrnamentType.appoggiaturaUp ||
      type == OrnamentType.appoggiaturaDown ||
      type == OrnamentType.acciaccatura ||
      type == OrnamentType.grace;

  /// The short slur from a grace note to its main note: a cubic Bézier
  /// filled as a tapered outline (thin at the ends, thicker in the middle),
  /// like the engraved slurs.
  void _paintGraceSlur(
    NotationCanvas canvas, {
    required Offset2D graceOrigin,
    required Offset2D mainNotePos,
    required double ornamentSize,
    required bool placementAbove,
    required bool graceStemUp,
    required bool mainNoteStemUp,
  }) {
    final scaleFactor = ornamentSize / glyphSize;
    final box = face.metrics.glyphBox('noteheadBlack');
    final boxWidth = box == null ? null : box.northEast.dx - box.southWest.dx;
    final boxHeight = box == null ? null : box.northEast.dy - box.southWest.dy;
    final graceNoteheadWidth = (boxWidth ?? 1.18) * staffSpace * scaleFactor;
    final mainNoteheadWidth = (boxWidth ?? 1.18) * staffSpace;
    final graceNoteheadHalfHeight =
        ((boxHeight ?? 0.88) * staffSpace * scaleFactor) * 0.5;
    final mainNoteheadHalfHeight = ((boxHeight ?? 0.88) * staffSpace) * 0.5;

    // Short grace slurs hug the noteheads without touching the stem side.
    final graceClearance = math.max(
      graceNoteheadHalfHeight + staffSpace * 0.08,
      staffSpace * 0.22,
    );
    final mainClearance = math.max(
      mainNoteheadHalfHeight + staffSpace * 0.08,
      staffSpace * 0.22,
    );

    final graceCenterX = graceOrigin.dx + (graceNoteheadWidth * 0.5);
    final startX = _stemSafeAnchorX(
      centerX: graceCenterX,
      width: graceNoteheadWidth,
      stemUp: graceStemUp,
      placementAbove: placementAbove,
      isStart: true,
    );
    final startY =
        graceOrigin.dy + (placementAbove ? -graceClearance : graceClearance);
    final endX = _stemSafeAnchorX(
      centerX: mainNotePos.dx,
      width: mainNoteheadWidth,
      stemUp: mainNoteStemUp,
      placementAbove: placementAbove,
      isStart: false,
    );
    final endY =
        mainNotePos.dy + (placementAbove ? -mainClearance : mainClearance);

    // Control points angled inward for a calligraphic curve.
    final span = endX - startX;
    final arch = staffSpace * (placementAbove ? -0.55 : 0.55);
    final cp1 = Offset2D(startX + span * 0.35, startY + arch);
    final cp2 = Offset2D(startX + span * 0.65, endY + arch);

    final endThicknessPx = staffSpace * 0.06;
    final midThicknessPx = staffSpace * 0.14;
    const steps = 30;

    Offset2D evalCubic(double t) {
      final mt = 1 - t;
      return Offset2D(
        mt * mt * mt * startX +
            3 * mt * mt * t * cp1.dx +
            3 * mt * t * t * cp2.dx +
            t * t * t * endX,
        mt * mt * mt * startY +
            3 * mt * mt * t * cp1.dy +
            3 * mt * t * t * cp2.dy +
            t * t * t * endY,
      );
    }

    Offset2D evalDerivative(double t) {
      final mt = 1 - t;
      return Offset2D(
        3 *
            (mt * mt * (cp1.dx - startX) +
                2 * mt * t * (cp2.dx - cp1.dx) +
                t * t * (endX - cp2.dx)),
        3 *
            (mt * mt * (cp1.dy - startY) +
                2 * mt * t * (cp2.dy - cp1.dy) +
                t * t * (endY - cp2.dy)),
      );
    }

    (double, double) offsetAt(double t) {
      final deriv = evalDerivative(t);
      final angle = math.atan2(deriv.dy, deriv.dx);
      final perp = angle + math.pi / 2;
      final tCentered = 2 * t - 1;
      final halfThick =
          (endThicknessPx +
              (midThicknessPx - endThicknessPx) * (1 - tCentered * tCentered)) /
          2;
      return (math.cos(perp) * halfThick, math.sin(perp) * halfThick);
    }

    // The outline: the upper edge forward, the lower edge back.
    final segments = <DlPathSegment>[];
    for (int i = 0; i <= steps; i++) {
      final t = i / steps;
      final pt = evalCubic(t);
      final (dx, dy) = offsetAt(t);
      segments.add(
        i == 0
            ? DlMoveTo(pt.dx + dx, pt.dy + dy)
            : DlLineTo(pt.dx + dx, pt.dy + dy),
      );
    }
    for (int i = steps; i >= 0; i--) {
      final t = i / steps;
      final pt = evalCubic(t);
      final (dx, dy) = offsetAt(t);
      segments.add(DlLineTo(pt.dx - dx, pt.dy - dy));
    }
    segments.add(const DlClose());
    canvas.drawPath(DlPath(segments), DlPaint(color: color));
  }

  double _stemSafeAnchorX({
    required double centerX,
    required double width,
    required bool stemUp,
    required bool placementAbove,
    required bool isStart,
  }) {
    final stemSafeInset = math.min(width * 0.18, staffSpace * 0.22);
    final directionalInset = math.min(width * 0.08, staffSpace * 0.12);
    if (placementAbove && !stemUp) {
      return centerX + (isStart ? stemSafeInset : directionalInset);
    }
    if (!placementAbove && stemUp) {
      return centerX - (isStart ? directionalInset : stemSafeInset);
    }
    final edgeInset = math.min(width * 0.16, staffSpace * 0.12);
    final halfWidth = width * 0.5;
    return isStart
        ? centerX + halfWidth - edgeInset
        : centerX - halfWidth + edgeInset;
  }
}
