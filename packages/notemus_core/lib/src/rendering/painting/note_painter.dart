// packages/notemus_core/lib/src/rendering/painting/note_painter.dart
//
// A note, in pure Dart: its ledger lines, accidental, notehead, stem, flag,
// tremolo strokes, articulations, ornaments and augmentation dots, assembled
// from the primitive painters in the order the Flutter renderer always drew
// them. The note's dynamic and its lyrics, which are text the core does not
// draw yet, are drawn by the caller through two hooks at the same point of
// that order.

import '../../../core/core.dart';
import '../../geometry/geometry.dart';
import '../../vector/notation_canvas.dart';
import '../accidental_resolver.dart' show AccidentalDisplay;
import '../staff_position_calculator.dart';
import '../stem_decision.dart';
import 'articulation_painter.dart';
import 'glyph_painting.dart';
import 'music_font_face.dart';
import 'note_primitives_painter.dart';
import 'ornament_painter.dart';

/// Paints notes.
class NotePainter {
  /// The music font.
  final MusicFontFace face;

  /// Distance between two staff lines.
  final double staffSpace;

  /// The glyph size of the staff.
  final double glyphSize;

  /// The y of the middle staff line.
  final double staffMiddleY;

  /// Colour of noteheads and tremolo strokes (ARGB).
  final int noteheadColor;

  /// Whether ledger lines are drawn.
  final bool showLedgerLines;

  /// The parts.
  final LedgerLinePainter ledgerLines;

  /// The accidentals.
  final AccidentalPainter accidentals;

  /// The stems.
  final StemPainter stems;

  /// The flags.
  final FlagPainter flags;

  /// The augmentation dots.
  final AugmentationDotPainter dots;

  /// The articulations.
  final ArticulationPainter articulations;

  /// The ornaments.
  final OrnamentPainter ornaments;

  /// The layout's stem decision for an element
  /// (`LayoutEngine.stemDirectionOf`), read at paint time; it wins over the
  /// voice number when it answers.
  final StemDirection? Function(MusicalElement element)? stemDirectionOf;

  /// Creates a painter from its parts.
  const NotePainter({
    required this.face,
    required this.staffSpace,
    required this.glyphSize,
    required this.staffMiddleY,
    required this.noteheadColor,
    this.showLedgerLines = true,
    required this.ledgerLines,
    required this.accidentals,
    required this.stems,
    required this.flags,
    required this.dots,
    required this.articulations,
    required this.ornaments,
    this.stemDirectionOf,
  });

  /// How a notehead is placed: its SMuFL origin on the staff position.
  static const GlyphPlacement noteheadPlacement = GlyphPlacement();

  /// How a tremolo is placed: centred on the stem.
  static const GlyphPlacement tremoloPlacement = GlyphPlacement(
    centerHorizontally: true,
    centerVertically: true,
  );

  /// Paints [note] at [basePosition] (the notehead's left edge; its y is
  /// replaced by the staff position of the note in [currentClef], shifted by
  /// [extraOctaveShift] octaves under an 8va/8vb bracket).
  ///
  /// [renderOnlyNotehead] leaves the stem and flag out (a note of a beamed
  /// group whose stem the beam draws). [accidentalDisplay] is the layout's
  /// within-measure decision. [paintDynamic] draws the note's dynamic and
  /// [paintLyrics] its syllables centred on the given x, when it has them.
  /// The `on…Glyph` hooks hear every glyph drawn, part by part, for
  /// collision tracking.
  void paint(
    NotationCanvas canvas,
    Note note,
    Offset2D basePosition,
    Clef currentClef, {
    bool renderOnlyNotehead = false,
    int? voiceNumber,
    AccidentalDisplay accidentalDisplay = AccidentalDisplay.show,
    int extraOctaveShift = 0,
    void Function()? paintDynamic,
    void Function(double centerX)? paintLyrics,
    GlyphDrawn? onNoteheadGlyph,
    GlyphDrawn? onTremoloGlyph,
    GlyphDrawn? onAccidentalGlyph,
    GlyphDrawn? onFlagGlyph,
    GlyphDrawn? onArticulationGlyph,
    GlyphDrawn? onOrnamentGlyph,
  }) {
    // The bracket's displacement must match what the layout used: the
    // notehead, stem, ledger lines and accidental all derive from this one
    // staff position.
    final staffPosition = StaffPositionCalculator.calculate(
      note.pitch,
      currentClef,
      extraOctaveShift: extraOctaveShift,
    );
    // The voice's horizontal offset is already in basePosition.
    final noteY = StaffPositionCalculator.toPixelY(
      staffPosition,
      staffSpace,
      staffMiddleY,
    );
    final stemUp = stemUpFor(note, staffPosition, voiceNumber);
    final noteheadGlyph = note.duration.type.glyphName;

    if (showLedgerLines) {
      ledgerLines.paint(canvas, basePosition.dx, staffPosition, noteheadGlyph);
    }

    final notePos = Offset2D(basePosition.dx, noteY);
    final box = face.metrics.glyphBox(noteheadGlyph);
    final centerX = box != null
        ? ((box.southWest.dx + box.northEast.dx) / 2) * staffSpace
        : (1.18 / 2) * staffSpace;
    final centerY = box != null
        ? (((box.northEast.dy + box.southWest.dy) / 2) * staffSpace)
        : 0.0;
    final noteCenter = Offset2D(basePosition.dx + centerX, noteY + centerY);

    // The accidental always follows the layout's decision (show, hide,
    // natural), with the note's cautionary or editorial enclosure.
    accidentals.paint(
      canvas,
      note,
      notePos,
      staffPosition.toDouble(),
      display: accidentalDisplay,
      parenthesis: note.accidentalParenthesis,
      onGlyph: onAccidentalGlyph,
    );

    final notehead = drawSmuflGlyphWithBBox(
      canvas,
      face,
      glyphName: noteheadGlyph,
      position: notePos,
      color: noteheadColor,
      staffSpace: staffSpace,
      defaultSize: glyphSize,
      placement: noteheadPlacement,
    );
    if (notehead != null) onNoteheadGlyph?.call(notehead, noteheadGlyph);

    if (!renderOnlyNotehead &&
        note.duration.type != DurationType.whole &&
        note.beam == null) {
      final stemEnd = stems.paint(
        canvas,
        notePos,
        noteheadGlyph,
        staffPosition,
        stemUp,
        beamCountFor(note.duration.type),
      );
      if (note.duration.type.value < 0.25) {
        flags.paint(
          canvas,
          stemEnd,
          note.duration.type,
          stemUp,
          onGlyph: onFlagGlyph,
        );
      }
      if (note.tremoloStrokes > 0 && note.tremoloStrokes <= 5) {
        final tremoloGlyph = 'tremolo${note.tremoloStrokes}';
        final tremoloY = stemUp
            ? stemEnd.dy - staffSpace * 0.8
            : stemEnd.dy + staffSpace * 0.8;
        final tremolo = drawSmuflGlyphWithBBox(
          canvas,
          face,
          glyphName: tremoloGlyph,
          position: Offset2D(notePos.dx, tremoloY),
          color: noteheadColor,
          staffSpace: staffSpace,
          defaultSize: glyphSize,
          placement: tremoloPlacement,
        );
        if (tremolo != null) onTremoloGlyph?.call(tremolo, tremoloGlyph);
      }
    }

    // Articulations and ornaments against the centre of the notehead.
    articulations.paint(
      canvas,
      note.articulations,
      noteCenter,
      stemUp: stemUp,
      onGlyph: onArticulationGlyph,
    );
    ornaments.paintForNote(
      canvas,
      note,
      noteCenter,
      staffPosition,
      voiceNumber: voiceNumber,
      onGlyph: onOrnamentGlyph,
    );

    if (note.dynamicElement != null) paintDynamic?.call();

    if (note.duration.dots > 0) {
      dots.paint(canvas, note, noteCenter, staffPosition);
    }

    final syllables = note.syllables;
    if (syllables != null && syllables.isNotEmpty) {
      paintLyrics?.call(noteCenter.dx);
    }
  }

  /// Number of beams or flags a [duration] carries.
  static int beamCountFor(DurationType duration) => switch (duration) {
    DurationType.eighth => 1,
    DurationType.sixteenth => 2,
    DurationType.thirtySecond => 3,
    DurationType.sixtyFourth => 4,
    _ => 0,
  };

  /// Whether the stem of [note] at [staffPosition] goes up: the layout's
  /// decision first, then [voiceNumber], then the note's own voice (odd
  /// voices up, even down), and without any, the positional rule (Gould:
  /// below the middle line up, on or above it down).
  bool stemUpFor(Note note, int staffPosition, int? voiceNumber) {
    final voice = stemVoiceFor(
      stemDirectionOf?.call(note),
      voiceNumber,
      note.voice,
    );
    if (voice != null) return voice.isOdd;
    return StaffPositionCalculator.stemUpFor(staffPosition);
  }
}
