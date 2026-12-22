import 'package:flutter/widgets.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../../../core/core.dart';
import '../../smufl/smufl_metadata_loader.dart';
import '../../theme/music_score_theme.dart';
import '../accidental_resolver.dart';
import '../flutter_music_font_face.dart';
import '../flutter_notation_canvas.dart';
import 'base_glyph_renderer.dart';
import 'note_renderer.dart';
import '../../smufl/smufl_glyph_metrics.dart';

// ignore: implementation_imports
import 'package:notemus_core/src/layout/chord_geometry.dart';

// ChordGeometry used to be declared here; code that imports this file keeps
// getting it, now from the core.
// ignore: implementation_imports
export 'package:notemus_core/src/layout/chord_geometry.dart' show ChordGeometry;

class ChordRenderer extends BaseGlyphRenderer {
  final MusicScoreTheme theme;
  final double staffLineThickness;
  final double stemThickness;
  final NoteRenderer noteRenderer;

  ChordRenderer({
    required super.coordinates,
    required super.metadata,
    required this.theme,
    required super.glyphSize,
    required this.staffLineThickness,
    required this.stemThickness,
    required this.noteRenderer,
  });

  // The chord-layout rules below moved to package:notemus_core
  // (`ChordLayout` in src/layout/chord_geometry.dart) so the layout can use
  // them without Flutter. These statics keep their names and signatures and
  // delegate, so the renderer and the layout still share ONE implementation.

  /// See [ChordLayout.calculateClusterOffsets].
  static List<double> calculateClusterOffsets({
    required List<int> positions,
    required bool stemUp,
    required double clusterOffset,
  }) => ChordLayout.calculateClusterOffsets(
    positions: positions,
    stemUp: stemUp,
    clusterOffset: clusterOffset,
  );

  /// See [ChordLayout.lyricNoteFor].
  static Note? lyricNoteFor(Chord chord) => ChordLayout.lyricNoteFor(chord);

  /// See [ChordLayout.resolveStemDirection].
  static bool resolveStemDirection({
    required Chord chord,
    required List<int> positions,
    int? voiceNumber,
    StemDirection? stemDirection,
  }) => ChordLayout.resolveStemDirection(
    chord: chord,
    positions: positions,
    voiceNumber: voiceNumber,
    stemDirection: stemDirection,
  );

  /// See [ChordLayout.defaultColumnGapSpaces].
  static const double defaultColumnGapSpaces =
      ChordLayout.defaultColumnGapSpaces;

  /// See [ChordLayout.assignAccidentalColumns].
  static List<int> assignAccidentalColumns(
    List<int> staffPositionsTopToBottom,
    List<double> clearancesHalfSpaces,
  ) => ChordLayout.assignAccidentalColumns(
    staffPositionsTopToBottom,
    clearancesHalfSpaces,
  );

  /// See [ChordLayout.accidentalBlockWidthSpaces].
  static double accidentalBlockWidthSpaces(
    List<double> columnWidthsSpaces, {
    double columnGapSpaces = defaultColumnGapSpaces,
  }) => ChordLayout.accidentalBlockWidthSpaces(
    columnWidthsSpaces,
    columnGapSpaces: columnGapSpaces,
  );

  /// See [ChordLayout.effectiveAccidentalGlyph].
  static String? effectiveAccidentalGlyph(
    Note note,
    Map<Note, AccidentalDisplay>? decisions,
  ) => ChordLayout.effectiveAccidentalGlyph(note, decisions);

  /// See [ChordLayout.decoratedAccidentalWidthSpaces].
  static double decoratedAccidentalWidthSpaces(
    SmuflMetadata metadata,
    String glyphName,
    AccidentalParenthesis paren,
  ) => ChordLayout.decoratedAccidentalWidthSpaces(
    metadata.glyphMetrics,
    glyphName,
    paren,
  );

  /// See [ChordLayout.accidentalClearanceHalfSpaces].
  static double accidentalClearanceHalfSpaces(
    SmuflMetadata metadata,
    String glyph,
  ) => ChordLayout.accidentalClearanceHalfSpaces(metadata.glyphMetrics, glyph);

  /// See [ChordLayout.noteheadWidthSpaces].
  static double noteheadWidthSpaces(
    SmuflMetadata metadata,
    DurationType durationType,
  ) => ChordLayout.noteheadWidthSpaces(metadata.glyphMetrics, durationType);

  /// See [ChordLayout.dotExtentPx].
  static double dotExtentPx(int dots, double staffSpace) =>
      ChordLayout.dotExtentPx(dots, staffSpace);

  /// See [ChordLayout.resolveGeometry].
  static ChordGeometry resolveGeometry({
    required Chord chord,
    required Clef clef,
    required SmuflMetadata metadata,
    required double staffSpace,
    int extraOctaveShift = 0,
    int? voiceNumber,
    Map<Note, AccidentalDisplay>? accidentalDecisions,
    StemDirection? stemDirection,
  }) => ChordLayout.resolveGeometry(
    chord: chord,
    clef: clef,
    metadata: metadata.glyphMetrics,
    staffSpace: staffSpace,
    extraOctaveShift: extraOctaveShift,
    voiceNumber: voiceNumber,
    accidentalDecisions: accidentalDecisions,
    stemDirection: stemDirection,
  );

  /// [suppressStem] and [suppressFlag] exist so a chord can PARTICIPATE IN A
  /// BEAM drawn by someone else, which it could not do before.
  ///
  /// `TupletBeamPlan._carriesBeam` (`tuplet_grid.dart:339`) still refuses to
  /// auto-beam a bare [Chord], and its own dartdoc says why: "`ChordRenderer`
  /// draws a flag whenever [Chord.beam] is null and the duration is shorter
  /// than a quarter - so auto-beaming a bare chord here would print a beam AND
  /// a flag on the same stem". That was true: this method had no way to be told
  /// not to. It now does.
  ///
  /// * [suppressFlag] drops the flag but keeps the chord's own stem - for a
  ///   caller that draws the beam but not the stems.
  /// * [suppressStem] drops BOTH (a stem with no flag would be the wrong
  ///   length: the beam decides where the stem ends, and only the caller knows
  ///   the beam line). Pair it with [chordStemAnchor], which hands the caller
  ///   the exact point the stem must start from.
  /// * [stemEndY], when given, draws the stem from that same anchor to exactly
  ///   this Y - the beam line - instead of to a computed length, and implies
  ///   [suppressFlag]. It is the one-call form for a caller that already knows
  ///   the beam geometry before the chord is drawn.
  ///
  /// None of the three touches [resolveGeometry], so the noteheads, the cluster
  /// displacement and the accidental columns are bit-identical to an ordinary
  /// render and still match what the LAYOUT reserved. A chord drawn with the
  /// default arguments produces exactly the pixels it produced before.
  /// Called with every chord this renderer draws and the position it was
  /// drawn at (see `NoteRenderer.onRendered`).
  void Function(Chord chord, Offset position)? onRendered;

  /// The layout's stem decision for an element (`LayoutEngine.stemDirectionOf`),
  /// set by `StaffRenderer`; it wins over the voice number when it answers.
  StemDirection? Function(MusicalElement element)? stemDirectionOf;

  /// The core painter this renderer draws with: the chord's accidentals,
  /// noteheads, ledger lines, dots, stem and flag, articulations and
  /// ornaments, from the same [ChordGeometry] the layout reserved.
  late final core.ChordPainter _painter = core.ChordPainter(
    face: FlutterMusicFontFace.of(metadata),
    positioningEngine: noteRenderer.positioningEngine,
    staffSpace: coordinates.staffSpace,
    glyphSize: glyphSize,
    staffMiddleY: coordinates.staffBaseline.dy,
    noteheadColor: theme.noteheadColor.toARGB32(),
    accidentalColor: (theme.accidentalColor ?? theme.noteheadColor)
        .toARGB32(),
    stemColor: theme.stemColor.toARGB32(),
    stemThickness: stemThickness,
    showLedgerLines: theme.showLedgerLines,
    ledgerLines: core.LedgerLinePainter(
      face: FlutterMusicFontFace.of(metadata),
      staffSpace: coordinates.staffSpace,
      staffMiddleY: coordinates.staffBaseline.dy,
      color: theme.staffLineColor.toARGB32(),
    ),
    accidentals: noteRenderer.accidentalRenderer.corePainter,
    flags: noteRenderer.flagRenderer.corePainter,
    dots: core.AugmentationDotPainter(
      face: FlutterMusicFontFace.of(metadata),
      staffSpace: coordinates.staffSpace,
      glyphSize: glyphSize,
      staffMiddleY: coordinates.staffBaseline.dy,
      color: theme.noteheadColor.toARGB32(),
    ),
    articulations: noteRenderer.articulationRenderer.corePainter,
    ornaments: noteRenderer.ornamentRenderer.corePainter,
    stemDirectionOf: (element) => stemDirectionOf?.call(element),
  );

  /// The core painter (see [core.ChordPainter]).
  core.ChordPainter get corePainter => _painter;

  void render(
    Canvas canvas,
    Chord chord,
    Offset basePosition,
    Clef currentClef, {
    int? voiceNumber,
    Map<Note, AccidentalDisplay>? accidentalDecisions,
    int extraOctaveShift = 0,
    bool suppressFlag = false,
    bool suppressStem = false,
    double? stemEndY,
  }) {
    onRendered?.call(chord, basePosition);
    // Everything horizontal — staff positions (8va-displaced, ADR-003), stem
    // direction, seconds/cluster offsets and the Behind Bars accidental column
    // packing — comes from [resolveGeometry], which is the SAME call the layout
    // engine makes to reserve space; the core painter makes it.
    _painter.paint(
      notationCanvasOf(canvas),
      chord,
      core.Offset2D(basePosition.dx, basePosition.dy),
      currentClef,
      voiceNumber: voiceNumber,
      accidentalDecisions: accidentalDecisions,
      extraOctaveShift: extraOctaveShift,
      suppressFlag: suppressFlag,
      suppressStem: suppressStem,
      stemEndY: stemEndY,
      paintDynamic: (centerX) => noteRenderer.symbolAndTextRenderer
          .renderDynamic(
            canvas,
            chord.dynamic!,
            Offset(centerX, basePosition.dy),
          ),
      // Lyric syllables for the chord (issue #12), centred under the chord
      // with NoteRenderer's syllable typography.
      paintLyrics: (lyricNote, centerX) =>
          noteRenderer.renderSyllables(canvas, lyricNote.syllables!, centerX),
      onNoteheadGlyph: (placed, requested) => registerPlacedGlyph(
        placed,
        requested,
        GlyphDrawOptions.noteheadDefault,
      ),
      // Chord accidentals are drawn and registered as AccidentalRenderer's
      // (F-16: the same enclosure as a single note's).
      onAccidentalGlyph: noteRenderer.accidentalRenderer.coreGlyphDrawn,
      onFlagGlyph: noteRenderer.flagRenderer.coreGlyphDrawn,
      onArticulationGlyph: noteRenderer.articulationRenderer.coreGlyphDrawn,
      onOrnamentGlyph: noteRenderer.ornamentRenderer.coreGlyphDrawn,
    );
  }

  /// Everything a caller drawing a BEAM needs about this chord's stem.
  ///
  /// * `x` - the stem's X.
  /// * `nearY` - where the stem starts: on the notehead the stem ATTACHES to,
  ///   which is the BOTTOM notehead when [stemUp] and the TOP one when not
  ///   (SMuFL `stemUpSE` / `stemDownNW`).
  /// * `farY` - the notehead at the OTHER extreme, the one the beam has to
  ///   clear. For a single note the two coincide; for a chord they are the
  ///   whole span apart, and confusing them is how a beam ends up drawn THROUGH
  ///   a chord: measured on a stem-down `C4-E4-G4` eighth triplet at
  ///   `staffSpace = 24`, `nearY` (G4) is 312.0 and `farY` (C4) is 360.0, and a
  ///   beam placed from `nearY` landed at y = 348 - twelve pixels ABOVE the C4
  ///   notehead it was supposed to hang below, straight through the E4.
  ///
  /// The other half of the beamed-chord API (see [render]'s [suppressStem]).
  /// A caller that draws the beam needs this BEFORE it can place the beam line,
  /// and it cannot reconstruct it from the chord's origin: the stem hangs off
  /// the top notehead for a stem-up chord and the bottom one for stem-down,
  /// either of which may be cluster-displaced by a full notehead width (Gould
  /// p.68-69), and the attachment point itself is the font's `stemUpSE` /
  /// `stemDownNW` anchor, not the notehead's bounding-box corner. Measured on
  /// `C4-E4-G4` at `staffSpace = 12` with `basePosition.dx = 100`: this returns
  /// x = 114.16, while the chord-origin x that `TupletRenderer`'s beam pass fed
  /// to `calculateStemX` for its own stems is 100.00 - 14.16 px of error, more
  /// than a whole notehead.
  ///
  /// [stemUp] is the CALLER's decision, not the chord's own: every stem in a
  /// beamed group points the same way, and that direction belongs to the group.
  /// It is deliberately NOT fed back into [resolveGeometry] - the layout
  /// reserved this chord's width from the chord's own stem vote, and overriding
  /// the vote here would make the drawing outgrow its reservation, which is the
  /// exact defect (M-16/M-17) [ChordGeometry] exists to prevent. The residual
  /// is narrow and cosmetic: a chord that contains a SECOND and whose group
  /// direction disagrees with its own vote keeps its cluster displacement
  /// mirrored. Nothing overlaps, and the stem still starts on the correct
  /// extreme notehead.
  ///
  /// Returns null for a chord with no notes.
  ({double x, double nearY, double farY})? chordStemAnchor({
    required Chord chord,
    required Offset basePosition,
    required Clef currentClef,
    required bool stemUp,
    int? voiceNumber,
    Map<Note, AccidentalDisplay>? accidentalDecisions,
    int extraOctaveShift = 0,
  }) => _painter.stemAnchor(
    chord,
    core.Offset2D(basePosition.dx, basePosition.dy),
    currentClef,
    stemUp: stemUp,
    voiceNumber: voiceNumber,
    accidentalDecisions: accidentalDecisions,
    extraOctaveShift: extraOctaveShift,
  );
}
