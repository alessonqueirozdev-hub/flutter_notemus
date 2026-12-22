// packages/notemus_core/lib/src/rendering/painting/chord_painter.dart
//
// A chord, in pure Dart: its accidental columns, noteheads with their
// ledger lines and dots (displaced across a second), one stem from the far
// notehead, its flag, and the articulations, ornaments, dynamic and lyrics
// of the chord, all placed from the ChordGeometry the layout reserved space
// with, in the order the Flutter renderer always drew them.

import 'dart:math' as math;

import '../../../core/core.dart';
import '../../geometry/geometry.dart';
import '../../layout/chord_geometry.dart';
import '../../vector/display_list.dart';
import '../../vector/notation_canvas.dart';
import '../accidental_resolver.dart' show AccidentalDisplay;
import '../smufl_positioning_engine.dart';
import '../staff_position_calculator.dart';
import 'articulation_painter.dart';
import 'glyph_painting.dart';
import 'music_font_face.dart';
import 'note_painter.dart';
import 'note_primitives_painter.dart';
import 'ornament_painter.dart';

/// Paints chords.
class ChordPainter {
  /// The music font.
  final MusicFontFace face;

  /// The positioning engine (stem anchors and chord stem lengths).
  final SMuFLPositioningEngine positioningEngine;

  /// Distance between two staff lines.
  final double staffSpace;

  /// The glyph size of the staff.
  final double glyphSize;

  /// The y of the middle staff line.
  final double staffMiddleY;

  /// Colour of noteheads and dots (ARGB).
  final int noteheadColor;

  /// Colour of accidentals (ARGB).
  final int accidentalColor;

  /// Colour of the stem (ARGB).
  final int stemColor;

  /// Thickness of the stem, in pixels.
  final double stemThickness;

  /// Whether ledger lines are drawn.
  final bool showLedgerLines;

  /// The ledger lines.
  final LedgerLinePainter ledgerLines;

  /// The accidentals.
  final AccidentalPainter accidentals;

  /// The flags.
  final FlagPainter flags;

  /// The dots.
  final AugmentationDotPainter dots;

  /// The articulations.
  final ArticulationPainter articulations;

  /// The ornaments.
  final OrnamentPainter ornaments;

  /// The layout's stem decision for an element, read at paint time.
  final StemDirection? Function(MusicalElement element)? stemDirectionOf;

  /// Creates a painter from its parts.
  const ChordPainter({
    required this.face,
    required this.positioningEngine,
    required this.staffSpace,
    required this.glyphSize,
    required this.staffMiddleY,
    required this.noteheadColor,
    required this.accidentalColor,
    required this.stemColor,
    required this.stemThickness,
    this.showLedgerLines = true,
    required this.ledgerLines,
    required this.accidentals,
    required this.flags,
    required this.dots,
    required this.articulations,
    required this.ornaments,
    this.stemDirectionOf,
  });

  /// The geometry [chord] is drawn with: the same call the layout makes to
  /// reserve its space.
  ChordGeometry geometryOf(
    Chord chord,
    Clef clef, {
    int extraOctaveShift = 0,
    int? voiceNumber,
    Map<Note, AccidentalDisplay>? accidentalDecisions,
  }) => ChordLayout.resolveGeometry(
    chord: chord,
    clef: clef,
    metadata: face.metrics,
    staffSpace: staffSpace,
    extraOctaveShift: extraOctaveShift,
    voiceNumber: voiceNumber,
    accidentalDecisions: accidentalDecisions,
    stemDirection: stemDirectionOf?.call(chord),
  );

  double _y(int staffPosition) =>
      StaffPositionCalculator.toPixelY(staffPosition, staffSpace, staffMiddleY);

  /// Paints [chord] at [basePosition] in [currentClef].
  ///
  /// [suppressFlag] drops the flag (a caller drawing the beam but not the
  /// stems); [suppressStem] drops the stem too (a caller drawing both, with
  /// [stemAnchor]); [stemEndY] draws the stem to exactly that y (the beam
  /// line) and implies no flag. [paintDynamic] and [paintLyrics] draw the
  /// chord's dynamic and syllables at the given centre x.
  void paint(
    NotationCanvas canvas,
    Chord chord,
    Offset2D basePosition,
    Clef currentClef, {
    int? voiceNumber,
    Map<Note, AccidentalDisplay>? accidentalDecisions,
    int extraOctaveShift = 0,
    bool suppressFlag = false,
    bool suppressStem = false,
    double? stemEndY,
    void Function(double centerX)? paintDynamic,
    void Function(Note lyricNote, double centerX)? paintLyrics,
    GlyphDrawn? onNoteheadGlyph,
    GlyphDrawn? onAccidentalGlyph,
    GlyphDrawn? onFlagGlyph,
    GlyphDrawn? onArticulationGlyph,
    GlyphDrawn? onOrnamentGlyph,
  }) {
    final geometry = geometryOf(
      chord,
      currentClef,
      extraOctaveShift: extraOctaveShift,
      voiceNumber: voiceNumber,
      accidentalDecisions: accidentalDecisions,
    );
    final sortedNotes = geometry.notesTopToBottom;
    final positions = geometry.staffPositions;
    final stemUp = geometry.stemUp;
    final clusterOffsets = geometry.clusterOffsets;

    final noteheadGlyph = chord.duration.type.glyphName;
    final box = face.metrics.glyphBox(noteheadGlyph);
    final noteheadCenterX = box != null
        ? ((box.southWest.dx + box.northEast.dx) / 2) * staffSpace
        : (1.18 / 2) * staffSpace;
    final noteheadCenterY = box != null
        ? ((box.northEast.dy + box.southWest.dy) / 2) * staffSpace
        : 0.0;
    final noteCenters = <Offset2D>[];

    final accidentalColumns = geometry.accidentalColumnOfNote;
    if (accidentalColumns.isNotEmpty) {
      // The space the block uses must equal the width reserved for the
      // columns in use.
      assert(
        (geometry.accidentalColumnLeftX.last -
                    (clusterOffsets.reduce(math.min) -
                        geometry.accidentalBlockWidth))
                .abs() <
            1e-3,
        'chord accidental block width does not match the columns in use',
      );
      for (final entry in accidentalColumns.entries) {
        final i = entry.key;
        accidentals.paintDecorated(
          canvas,
          glyphName: ChordLayout.effectiveAccidentalGlyph(
            sortedNotes[i],
            accidentalDecisions,
          )!,
          leftX: basePosition.dx + geometry.accidentalColumnLeftX[entry.value],
          y: _y(positions[i]),
          color: accidentalColor,
          paren: sortedNotes[i].accidentalParenthesis,
          onGlyph: onAccidentalGlyph,
        );
      }
    }

    for (int index = 0; index < sortedNotes.length; index++) {
      final staffPosition = positions[index];
      final noteY = _y(staffPosition);
      final noteX = basePosition.dx + clusterOffsets[index];
      final noteCenter = Offset2D(
        noteX + noteheadCenterX,
        noteY + noteheadCenterY,
      );
      noteCenters.add(noteCenter);

      // Ledger lines centred on the notehead's visual centre.
      if (showLedgerLines) {
        ledgerLines.paint(canvas, noteX, staffPosition, noteheadGlyph);
      }
      final notehead = drawSmuflGlyphWithBBox(
        canvas,
        face,
        glyphName: noteheadGlyph,
        position: Offset2D(noteX, noteY),
        color: noteheadColor,
        staffSpace: staffSpace,
        defaultSize: glyphSize,
        placement: NotePainter.noteheadPlacement,
      );
      if (notehead != null) onNoteheadGlyph?.call(notehead, noteheadGlyph);
      dots.paintDots(canvas, chord.duration.dots, noteCenter, staffPosition);
    }

    if (chord.duration.type != DurationType.whole &&
        positions.isNotEmpty &&
        !suppressStem) {
      final stemNoteIndex = stemUp ? positions.length - 1 : 0;
      final stemNotePosition = Offset2D(
        basePosition.dx + clusterOffsets[stemNoteIndex],
        _y(positions[stemNoteIndex]),
      );
      final double length;
      if (stemEndY != null) {
        // The caller owns the beam line: the stem reaches it.
        final anchorY = positioningEngine.calculateStemStartY(
          noteY: stemNotePosition.dy,
          noteheadGlyphName: noteheadGlyph,
          stemUp: stemUp,
          staffSpace: staffSpace,
        );
        length =
            (stemUp ? anchorY - stemEndY : stemEndY - anchorY) / staffSpace;
      } else {
        length = positioningEngine.calculateChordStemLength(
          noteStaffPositions: positions,
          stemUp: stemUp,
          beamCount: NotePainter.beamCountFor(chord.duration.type),
        );
      }
      final stemEnd = _stem(
        canvas,
        stemNotePosition,
        noteheadGlyph,
        stemUp,
        length,
      );
      if (chord.duration.type.value < 0.25 &&
          chord.beam == null &&
          !suppressFlag &&
          stemEndY == null) {
        flags.paint(
          canvas,
          stemEnd,
          chord.duration.type,
          stemUp,
          onGlyph: onFlagGlyph,
        );
      }
    }

    if (noteCenters.isEmpty) return;

    final minCenterX = noteCenters
        .map((center) => center.dx)
        .reduce((left, right) => left < right ? left : right);
    final maxCenterX = noteCenters
        .map((center) => center.dx)
        .reduce((left, right) => left > right ? left : right);
    final chordCenter = Offset2D(
      (minCenterX + maxCenterX) * 0.5,
      basePosition.dy,
    );

    // Chord articulations attach to the outermost notehead opposite the
    // stem (Behind Bars).
    if (chord.articulations.isNotEmpty) {
      final lowestNoteY = noteCenters
          .map((c) => c.dy)
          .reduce((a, b) => a > b ? a : b);
      final highestNoteY = noteCenters
          .map((c) => c.dy)
          .reduce((a, b) => a < b ? a : b);
      articulations.paint(
        canvas,
        chord.articulations,
        Offset2D(chordCenter.dx, stemUp ? lowestNoteY : highestNoteY),
        stemUp: stemUp,
        onGlyph: onArticulationGlyph,
      );
    }

    if (chord.ornaments.isNotEmpty) {
      ornaments.paintForChord(
        canvas,
        chord,
        chordCenter,
        positions.first,
        positions.last,
        voiceNumber: voiceNumber,
        leadingNoteCenterX: minCenterX,
        // The chord's left drawing edge: an arpeggio sign goes to the left
        // of the chord whatever the stem does (Behind Bars p.137).
        arpeggioReferenceCenterX:
            basePosition.dx + clusterOffsets.reduce((a, b) => a < b ? a : b),
        stemUp: stemUp,
        onGlyph: onOrnamentGlyph,
      );
    }

    if (chord.dynamic != null) paintDynamic?.call(chordCenter.dx);

    final lyricNote = ChordLayout.lyricNoteFor(chord);
    if (lyricNote != null) paintLyrics?.call(lyricNote, chordCenter.dx);
  }

  Offset2D _stem(
    NotationCanvas canvas,
    Offset2D notePosition,
    String noteheadGlyph,
    bool stemUp,
    double length,
  ) {
    final stemX = positioningEngine.calculateStemX(
      noteX: notePosition.dx,
      noteheadGlyphName: noteheadGlyph,
      stemUp: stemUp,
      staffSpace: staffSpace,
    );
    final stemStartY = positioningEngine.calculateStemStartY(
      noteY: notePosition.dy,
      noteheadGlyphName: noteheadGlyph,
      stemUp: stemUp,
      staffSpace: staffSpace,
    );
    final stemLength = length * staffSpace;
    final stemEndY = stemUp ? stemStartY - stemLength : stemStartY + stemLength;
    canvas.drawLine(
      Offset2D(stemX, stemStartY),
      Offset2D(stemX, stemEndY),
      DlPaint(color: stemColor, stroke: true, strokeWidth: stemThickness),
    );
    return Offset2D(stemX, stemEndY);
  }

  /// Where a beamed chord's stem starts and what the beam must clear: the
  /// stem's x, `nearY` on the notehead the stem attaches to (the bottom one
  /// stem up, the top one stem down) and `farY` the notehead at the other
  /// extreme. [stemUp] is the beamed group's direction. Null for a chord
  /// with no notes.
  ({double x, double nearY, double farY})? stemAnchor(
    Chord chord,
    Offset2D basePosition,
    Clef currentClef, {
    required bool stemUp,
    int? voiceNumber,
    Map<Note, AccidentalDisplay>? accidentalDecisions,
    int extraOctaveShift = 0,
  }) {
    final geometry = geometryOf(
      chord,
      currentClef,
      extraOctaveShift: extraOctaveShift,
      voiceNumber: voiceNumber,
      accidentalDecisions: accidentalDecisions,
    );
    final positions = geometry.staffPositions;
    if (positions.isEmpty) return null;
    final nearIndex = stemUp ? positions.length - 1 : 0;
    final farIndex = stemUp ? 0 : positions.length - 1;
    final glyph = chord.duration.type.glyphName;
    return (
      x: positioningEngine.calculateStemX(
        noteX: basePosition.dx + geometry.clusterOffsets[nearIndex],
        noteheadGlyphName: glyph,
        stemUp: stemUp,
        staffSpace: staffSpace,
      ),
      nearY: positioningEngine.calculateStemStartY(
        noteY: _y(positions[nearIndex]),
        noteheadGlyphName: glyph,
        stemUp: stemUp,
        staffSpace: staffSpace,
      ),
      farY: _y(positions[farIndex]),
    );
  }
}
