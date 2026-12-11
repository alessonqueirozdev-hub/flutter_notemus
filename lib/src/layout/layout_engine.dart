// lib/src/layout/layout_engine.dart
//
// The LAYOUT runs in package:notemus_core (src/layout/layout_engine.dart), on
// pure-Dart geometry (Offset2D) and on GlyphMetrics/TextMeasurer instead of
// SmuflMetadata/TextPainter. This file is the Flutter FACADE over it: the same
// public names, constructors and types flutter_notemus has always exported
// (Offset positions, a SmuflMetadata), converting at the boundary.
//
// Identity: a layout's elements are converted once. The core element and the
// facade element are linked both ways (positioned_element_bridge.dart), so
// every consumer of one layout (renderers, hit-tester, the measurement methods
// below) sees the same PositionedElement instances.
//
// Name clash: notemus_core exports a LayoutEngine, PositionedElement and
// LayoutResult of its own (on Offset2D). package:flutter_notemus hides them
// and exports these. A library that imports BOTH packages sees two of each;
// import one of them with a prefix:
//
//   import 'package:flutter_notemus/flutter_notemus.dart';
//   import 'package:notemus_core/notemus_core.dart' as core;
//
// The facade is planned for removal in 4.0, when the core types take over
// these names (tracked together with #33).

import 'package:flutter/widgets.dart' show Offset;
// ignore: implementation_imports
import 'package:notemus_core/src/layout/chord_geometry.dart' show ChordGeometry;
// ignore: implementation_imports
import 'package:notemus_core/src/layout/layout_engine.dart' as core;

import '../../core/core.dart';
import '../beaming/beam_group.dart';
import '../rendering/accidental_resolver.dart';
import '../smufl/smufl_glyph_metrics.dart';
import '../smufl/smufl_metadata_loader.dart';
import 'flutter_text_measurer.dart';
import 'positioned_element_bridge.dart';
import 'spacing/spacing.dart' as spacing;
import 'tuplet_grid.dart';

/// The Flutter-typed PositionedElement.
///
/// **Two of this class in scope?** `package:notemus_core` has its own
/// `PositionedElement`, on pure-Dart types (`Offset2D`, `GlyphMetrics`), which this
/// package hides. A library that imports both packages sees two; prefix one
/// import:
///
/// ```dart
/// import 'package:flutter_notemus/flutter_notemus.dart';
/// import 'package:notemus_core/notemus_core.dart' as core;
/// ```
///
/// This Flutter-typed class is a facade over the core one and is planned to
/// give way to it in 4.0.
class PositionedElement {
  final MusicalElement element;
  final Offset position;
  final int system;

  /// Voice number (1, 2, ...) in polyphonic contexts. Null = single voice.
  final int? voiceNumber;

  /// Musical onset of this element, measured in whole notes from the start of
  /// the staff (a quarter note is 0.25). Non-rhythmic elements inherit the
  /// onset of the position they occupy.
  ///
  /// This is the shared time coordinate that lets several staves be aligned on
  /// one grid (see `GrandStaffPainter`): two events with the same onset must
  /// end up at the same X, whatever their individual spacing needs.
  final double onset;

  /// Index of the measure this element belongs to, or -1 when unknown.
  /// Used for measure numbering and for future selection by bar.
  final int measureIndex;

  /// Y of the staff's MIDDLE LINE, **in the coordinate space of the
  /// [LayoutEngine] that produced this element**.
  ///
  /// [position] does not mean the same thing for every element: for a [Note] it
  /// is the NOTEHEAD (so the pitch is readable straight off it), while for a
  /// [Chord], a [Clef] or a [Barline] it is the staff baseline. That asymmetry
  /// is a genuine trap — `ScoreHitTester` built a chord's box around
  /// `position.dy` and so drew it around the STAFF while the chord's noteheads
  /// were an octave above it, making high chords unclickable.
  ///
  /// This field removes that ambiguity: whatever `position` means for a given
  /// element, the staff it belongs to is always right here.
  ///
  /// ## It is NOT a screen coordinate on a grand staff
  ///
  /// Under a plain `LayoutEngine` the value is the absolute Y of the system's
  /// middle line and [system] counts systems: measured on a 12-system staff,
  /// `staffBaselineY` steps 60 / 180 / 300 / … / 1380 while `system` goes
  /// 0..11.
  ///
  /// Under `GrandStaffPainter.alignedSystem()` it is neither. Each staff of
  /// each system is laid out by its OWN `LayoutEngine` over a one-system
  /// sub-staff, so every one of them reports `staffBaselineY == 60.0` and
  /// `system == 0` — 3 staves x 12 systems, 36 lists, all identical — and
  /// `paint()` then translates the canvas to put each list where it belongs.
  /// Measured consequence: a `ScoreHitTester` built over `alignedSystem(0)[1]`
  /// hits at the LOCAL point (116.2, 96.0) and misses at the SCREEN point
  /// (142.6, 228.0); the delta is exactly 132.0 px — one `staffGap`.
  ///
  /// So: a consumer that mixes several engines' output (hit-testing a grand
  /// staff, exporting a page) must add the same translation the painter
  /// applies before comparing this value — or any [position] — against a point
  /// in screen space.
  final double staffBaselineY;

  /// The stem direction the layout decided for this note or chord
  /// ([LayoutEngine.stemDirectionOf]): up or down in a passage where another
  /// voice of the staff is present, [StemDirection.auto] (by staff position)
  /// in a single-line passage, `null` when no decision was made (an element
  /// built by hand, a rest), in which case the voice-parity rule applies.
  final StemDirection? stemDirection;

  PositionedElement(
    this.element,
    this.position, {
    this.system = 0,
    this.voiceNumber,
    this.onset = 0.0,
    this.measureIndex = -1,
    this.staffBaselineY = 0.0,
    this.stemDirection,
  });

  /// A copy of this element placed at [newPosition], keeping every other field.
  ///
  /// The post-layout passes (justification, full-bar-rest centring, cross-voice
  /// displacement, multi-staff alignment) all move elements horizontally, and
  /// each used to spell the copy out by hand — so adding a field to this class
  /// meant finding every one of them or silently losing it.
  PositionedElement movedTo(Offset newPosition) => PositionedElement(
    element,
    newPosition,
    system: system,
    voiceNumber: voiceNumber,
    onset: onset,
    measureIndex: measureIndex,
    staffBaselineY: staffBaselineY,
    stemDirection: stemDirection,
  );

  /// Stable signature used to cheaply compare large positioned element lists.
  ///
  /// The signature is **structural**, not identity based: laying the same
  /// [Staff] out twice must produce the same number, otherwise `shouldRepaint`
  /// can never return false and viewport culling saves nothing. (It used to mix
  /// in `element.hashCode`, which is identity for musical elements, and the
  /// engine replaced beamed notes with fresh objects on every run.)
  static int computeSignature(List<PositionedElement> elements) {
    int hash = 17;
    for (final item in elements) {
      hash = Object.hash(
        hash,
        structuralHash(item.element),
        item.position.dx,
        item.position.dy,
        item.system,
        item.voiceNumber,
        item.onset,
        item.measureIndex,
        item.stemDirection,
      );
    }
    return Object.hash(hash, elements.length);
  }

  /// Content-based hash for a musical element, so two runs over the same model
  /// agree even though the objects are compared by identity elsewhere.
  static int structuralHash(MusicalElement element) =>
      core.PositionedElement.structuralHash(element);
}

/// Layout output bundle with positioned elements and deterministic signature.
///
/// **Two of this class in scope?** `package:notemus_core` has its own
/// `LayoutResult`, on pure-Dart types (`Offset2D`, `GlyphMetrics`), which this
/// package hides. A library that imports both packages sees two; prefix one
/// import:
///
/// ```dart
/// import 'package:flutter_notemus/flutter_notemus.dart';
/// import 'package:notemus_core/notemus_core.dart' as core;
/// ```
///
/// This Flutter-typed class is a facade over the core one and is planned to
/// give way to it in 4.0.
class LayoutResult {
  final List<PositionedElement> elements;
  final int signature;

  const LayoutResult({required this.elements, required this.signature});
}

/// The Flutter-typed LayoutCursor.
///
/// **Two of this class in scope?** `package:notemus_core` has its own
/// `LayoutCursor`, on pure-Dart types (`Offset2D`, `GlyphMetrics`), which this
/// package hides. A library that imports both packages sees two; prefix one
/// import:
///
/// ```dart
/// import 'package:flutter_notemus/flutter_notemus.dart';
/// import 'package:notemus_core/notemus_core.dart' as core;
/// ```
///
/// This Flutter-typed class is a facade over the core one and is planned to
/// give way to it in 4.0.
class LayoutCursor {
  final core.LayoutCursor _core;

  LayoutCursor({
    required double staffSpace,
    required double availableWidth,
    required double systemMargin,
    double systemHeight = 10.0,
    Map<Note, double>? noteXPositions,
    Map<Note, int>? noteStaffPositions,
    Map<Note, double>? noteYPositions,
    Map<Note, int>? noteOctaveShifts,
    OctaveSpanTimeline octaveTimeline = OctaveSpanTimeline.empty,
    ChordGeometry Function(
      Chord chord,
      Clef clef,
      int extraOctaveShift,
      int? voiceNumber,
    )?
    chordGeometry,
  }) : _core = core.LayoutCursor(
         staffSpace: staffSpace,
         availableWidth: availableWidth,
         systemMargin: systemMargin,
         systemHeight: systemHeight,
         noteXPositions: noteXPositions,
         noteStaffPositions: noteStaffPositions,
         noteYPositions: noteYPositions,
         noteOctaveShifts: noteOctaveShifts,
         octaveTimeline: octaveTimeline,
         chordGeometry: chordGeometry,
       ) {
    _register();
  }

  double get staffSpace => _core.staffSpace;

  double get availableWidth => _core.availableWidth;

  double get systemMargin => _core.systemMargin;

  double get systemHeight => _core.systemHeight;

  Map<Note, double>? get noteXPositions => _core.noteXPositions;

  Map<Note, int>? get noteStaffPositions => _core.noteStaffPositions;

  Map<Note, double>? get noteYPositions => _core.noteYPositions;

  /// 8va/8vb displacement applied to each note, so the renderers can reuse the
  /// engine's answer instead of re-walking the element stream. That matters
  /// because `StaffRenderer.renderStaff` is sometimes handed ONE SYSTEM at a
  /// time (`ScoreRasterizer` does exactly that): a tracker restarted per system
  /// would lose a span that opened on the previous one, and the notehead would
  /// then be drawn an octave away from the position layout gave it.
  Map<Note, int>? get noteOctaveShifts => _core.noteOctaveShifts;

  ChordGeometry Function(
    Chord chord,
    Clef clef,
    int extraOctaveShift,
    int? voiceNumber,
  )?
  get chordGeometry => _core.chordGeometry;

  /// Staff-scoped bracket timeline, resolved by (measure, onset) rather than
  /// by document position.
  ///
  /// The bracket belongs to the STAFF, not to one voice, so it cannot be
  /// resolved by walking a serialised element stream: `MultiVoiceMeasure`
  /// emits voice 1 in full before voice 2, and a tracker therefore gave the
  /// same marking two different meanings depending on which voice it was typed
  /// in (measured: mark in voice 1 -> both voices +1; mark in voice 2 ->
  /// voice 1 got 0). [OctaveSpanTimeline] carries the reasoning and the
  /// MusicXML/MEI citations.
  OctaveSpanTimeline get octaveTimeline => _core.octaveTimeline;

  double get currentX => _core.currentX;

  double get currentY => _core.currentY;

  int get currentSystem => _core.currentSystem;

  bool get isFirstMeasureInSystem => _core.isFirstMeasureInSystem;

  double get usableWidth => _core.usableWidth;

  /// Clef currently in force at the cursor, or null before the first clef.
  Clef? get activeClef => _core.activeClef;

  /// Octave displacement contributed by the active [OctaveMark] bracket at the
  /// point of the last [addElement] (0 outside every span). See
  /// [OctaveSpanTimeline] for the activation rule and for why an imported span
  /// ends at its own barline.
  int get activeOctaveShift => _core.activeOctaveShift;

  /// Index of the measure currently being laid out (set by the engine).
  int get currentMeasureIndex => _core.currentMeasureIndex;
  set currentMeasureIndex(int value) => _core.currentMeasureIndex = value;

  void advance(double width) => _core.advance(width);

  /// Set cursor X to an absolute position (used for multi-voice layout)
  void setX(double x) => _core.setX(x);

  bool needsSystemBreak(double measureWidth) =>
      _core.needsSystemBreak(measureWidth);

  void startNewSystem() => _core.startNewSystem();

  void endMeasure() => _core.endMeasure();

  void addBarline(List<PositionedElement> elements, {double onset = 0.0}) {
    // The core cursor only APPENDS to the list it is given, so it is handed a
    // fresh one and what it appended is converted and appended here.
    final added = <core.PositionedElement>[];
    _core.addBarline(added, onset: onset);
    elements.addAll(LayoutTwins.convertAll(added));
  }

  /// Adds double barline final (end of the peça)
  void addDoubleBarline(
    List<PositionedElement> elements, {
    double onset = 0.0,
  }) {
    // The core cursor only APPENDS to the list it is given, so it is handed a
    // fresh one and what it appended is converted and appended here.
    final added = <core.PositionedElement>[];
    _core.addDoubleBarline(added, onset: onset);
    elements.addAll(LayoutTwins.convertAll(added));
  }

  void addElement(
    MusicalElement element,
    List<PositionedElement> elements, {
    int? voiceNumber,
    double onset = 0.0,
  }) {
    // The core cursor only APPENDS to the list it is given, so it is handed a
    // fresh one and what it appended is converted and appended here.
    final added = <core.PositionedElement>[];
    _core.addElement(element, added, voiceNumber: voiceNumber, onset: onset);
    elements.addAll(LayoutTwins.convertAll(added));
  }
}

/// The Flutter-typed LayoutEngine.
///
/// **Two of this class in scope?** `package:notemus_core` has its own
/// `LayoutEngine`, on pure-Dart types (`Offset2D`, `GlyphMetrics`), which this
/// package hides. A library that imports both packages sees two; prefix one
/// import:
///
/// ```dart
/// import 'package:flutter_notemus/flutter_notemus.dart';
/// import 'package:notemus_core/notemus_core.dart' as core;
/// ```
///
/// This Flutter-typed class is a facade over the core one and is planned to
/// give way to it in 4.0.
class LayoutEngine {
  /// The engine in notemus_core that does the work.
  final core.LayoutEngine _core;
  final LayoutTwins _twins = LayoutTwins();

  final SmuflMetadata? metadata;

  LayoutEngine(
    Staff staff, {
    required double availableWidth,
    double staffSpace = 12.0,
    this.metadata,
    bool verboseValidation = false,
    int measureNumberOffset = 0,
    bool continuesAfter = false,
    spacing.SpacingPreferences? spacingPreferences,
    double spacingScale = 1.0,
    double? spacingReference,
  }) : _core = core.LayoutEngine(
         staff,
         availableWidth: availableWidth,
         staffSpace: staffSpace,
         metadata: metadata?.glyphMetrics,
         verboseValidation: verboseValidation,
         measureNumberOffset: measureNumberOffset,
         continuesAfter: continuesAfter,
         spacingPreferences: spacingPreferences,
         textMeasurer: const FlutterTextMeasurer(),
         spacingScale: spacingScale,
         spacingReference: spacingReference,
       ) {
    _register();
  }

  @Deprecated(
    'Renamed to barlineTrailingSpace: this is not SMuFL barlineSeparation',
  )
  static const double barlineSeparation = barlineTrailingSpace;

  /// Space left AFTER a barline before the next measure's content, in staff
  /// spaces.
  ///
  /// NOTE: this is NOT SMuFL's `barlineSeparation` engraving default (0.4),
  /// which describes the gap BETWEEN the two strokes of a double/final barline
  /// and is read straight from the metadata by `BarlineRenderer`. The name
  /// collision was misleading, so the constant is now [barlineTrailingSpace];
  /// [barlineSeparation] stays as a deprecated alias.
  static const double barlineTrailingSpace =
      core.LayoutEngine.barlineTrailingSpace;

  /// Extra vertical room a note needs because a slur or tie arches off it.
  ///
  /// The layout could not see curves AT ALL. A slur is drawn BETWEEN two notes
  /// by `SlurRenderer`; it is not a positioned element, so it never appeared in
  /// the list `contentTopOverflow` walks, and the canvas was sized as if the
  /// arc were not there. Measured on a seven-note rising phrase under one slur
  /// at `staffSpace = 12`: the raster came back 219 px tall with **12 px of ink
  /// hard against row 0** — the apex of the arc, cut off by the top edge.
  ///
  /// The allowance is the bound `SlurCalculator` itself draws by rather than a
  /// number invented here: the arc height is
  /// `0.55 * sqrt(lengthInStaffSpaces)` **clamped to 2.8 staff spaces**, and
  /// the curve starts `EngravingRules.slurNoteHeadYOffset` (0.5) clear of the
  /// notehead. So 3.3 staff spaces is the most a curve can reach past the note
  /// it hangs from, and reserving that is exact at the clamp and generous
  /// below it.
  ///
  /// Added on BOTH sides deliberately. Which side a curve takes is decided by
  /// the renderer from stem direction and chord geometry, and duplicating that
  /// decision here would be a second source of truth for it — the same defect
  /// class as the clef that reported treble while drawing bass. Over-reserving
  /// by 3.3 staff spaces on the unused side costs vertical whitespace; getting
  /// it wrong costs the arc.
  static const double curveReachSpaces = core.LayoutEngine.curveReachSpaces;

  /// Vertical distance, in staff spaces, from the top of a system's block to
  /// its staff baseline. The painter places system N's baseline at
  /// `N * systemHeightSpaces + firstBaselineSpaces` staff spaces.
  static const double firstBaselineSpaces =
      core.LayoutEngine.firstBaselineSpaces;

  static const double legerLineExtension = core.LayoutEngine.legerLineExtension;

  static const double measureEndPadding = core.LayoutEngine.measureEndPadding;

  static const double measureMinWidth = core.LayoutEngine.measureMinWidth;

  /// Size factor applied to a clef/key/meter change that happens INSIDE a bar
  /// (Behind Bars / Verovio draw those at cue size). Matches the 0.72 used by
  /// `StaffRenderer` when it detects a mid-system clef.
  static const double midMeasureCueScale = core.LayoutEngine.midMeasureCueScale;

  /// Lower bound for [_spacingScale]; past this the notes would collide, so the
  /// measure is allowed to overflow (the canvas is horizontally scrollable).
  static const double minimumSpacingScale =
      core.LayoutEngine.minimumSpacingScale;

  static const double noteMinSpacing = core.LayoutEngine.noteMinSpacing;

  static const double systemHeightSpaces = core.LayoutEngine.systemHeightSpaces;

  static const double systemMargin = core.LayoutEngine.systemMargin;

  /// Slot width, in staff spaces, of a quarter note inside a tuplet.
  ///
  /// Kept for source compatibility; the real grid is
  /// [TupletGrid], which BOTH this engine and `TupletRenderer` read. It used to
  /// be a flat step applied to every child regardless of duration, which is why
  /// a quarter and an eighth in the same triplet were 30.00 px apart each.
  @Deprecated('Use TupletGrid.quarterSlotSpaces; the grid is proportional now')
  static const double tupletInnerSpacing = TupletGrid.quarterSlotSpaces;

  Staff get staff => _core.staff;

  double get availableWidth => _core.availableWidth;

  double get staffSpace => _core.staffSpace;

  bool get verboseValidation => _core.verboseValidation;

  /// Display number of the bar just before this [staff] in the real score —
  /// the number of counted bars that precede it.
  ///
  /// A wrapped system is laid out from a SUB-staff, so its measure indices
  /// restart at 0. Rather than stamping the absolute number onto the caller's
  /// `Measure` objects (a surprising mutation of the model, and one that gets
  /// anacrusis numbering wrong), the offset is passed here and the count
  /// continues from it (see [displayMeasureNumbers]).
  int get measureNumberOffset => _core.measureNumberOffset;

  /// See the core `LayoutEngine.spacingScale`.
  double get spacingScale => _core.spacingScale;

  /// Whether the music carries on after this [staff]'s last bar — true for a
  /// wrapped system that `GrandStaffPainter` lays out on its own. The last bar
  /// then closes with an ordinary barline, not the final one: every system of
  /// a grand staff used to end with a final (thin-thick) barline, as if the
  /// piece ended on every line.
  bool get continuesAfter => _core.continuesAfter;

  /// Width of the notehead preta
  double get noteheadBlackWidth => _core.noteheadBlackWidth;

  /// Width of the treble clef (G clef)
  double get gClefWidth => _core.gClefWidth;

  /// Width of the bass clef (F clef)
  double get fClefWidth => _core.fClefWidth;

  /// Width of the C clef (C clef)
  double get cClefWidth => _core.cClefWidth;

  /// Width of the sharp
  double get accidentalSharpWidth => _core.accidentalSharpWidth;

  /// Width of the flat
  double get accidentalFlatWidth => _core.accidentalFlatWidth;

  /// Height of one stacking row, in pixels.
  double get aboveStaffLevelHeight => _core.aboveStaffLevelHeight;

  /// Returns os Advanced Beam Groups Calculados pelo last layout
  List<AdvancedBeamGroup> get advancedBeamGroups => _core.advancedBeamGroups;

  /// Non-fatal layout problems recorded by the last [layout] /
  /// [layoutWithSignature] call. Empty when everything fitted.
  ///
  /// Same shape — a plain `List<String>` that the run clears and refills — as
  /// `MidiMapper`'s `MidiConversionResult.warnings`, `PdfExporter.warnings` and
  /// the parsers' `warnings`, so a host can surface all four the same way.
  ///
  /// Today it carries exactly one kind of entry: a measure whose natural width
  /// exceeded the line, whose compression therefore bottomed out at
  /// [minimumSpacingScale], and which STILL does not fit. That combination is
  /// the only case where the engine knowingly produces geometry wider than the
  /// viewport it was given.
  ///
  /// Why a diagnostic and not a behaviour change (finding M-46). Measured: 40
  /// whole notes written into a single 4/4 bar lay out as 43 elements on ONE
  /// system reaching `maxX = 1865.2 px` in a 900 px viewport — 2.07x. The
  /// engine used to THROW on that bar; it no longer does, and `MusicScore` and
  /// `GrandStaff` both scroll horizontally, so every note is reachable. Nothing
  /// better is available: compressing further would overlap noteheads (the
  /// floor exists for that reason) and breaking mid-measure is not something
  /// this engine does. What was still missing is that the engine had no way to
  /// SAY so — [overflowsAvailableWidth] answers "did it overflow" for the whole
  /// staff, with no measure named and no magnitude. A host that lays music out
  /// for a fixed-width medium (a PDF page, a printed part) needs to know which
  /// bar to re-bar or re-scale, and needs to know it without rasterising.
  ///
  /// The list is diagnostic ONLY: nothing in the engine reads it back, and the
  /// laid-out geometry is byte-for-byte what it was before this existed.
  List<String> get warnings => _core.warnings;

  /// Display number for each measure index, honouring `Measure.number`
  /// (MEI `<measure @n>`) and otherwise counting bars from 1.
  ///
  /// The model has carried `Measure.number` since 2.x but nothing ever drew it;
  /// measure numbers are part of any professional score, so `StaffRenderer`
  /// now reads this map.
  Map<int, int> get measureNumbers => _core.measureNumbers;

  /// The meter a bar INHERITS from an earlier bar, keyed by identity — the
  /// sibling of [beams] and [tupletBeams] for time signatures.
  ///
  /// A map entry exists only for a measure that declares no [TimeSignature] of
  /// its own but follows one that does; a bar with its own meter, and every bar
  /// before the first meter of the staff, is absent. Read the effective meter
  /// through [timeSignatureOf], never off the model.
  ///
  /// **This is ADR-005 action item 8, and it was the worst engine-writes-the-
  /// model defect in the package because it changed whether a public API
  /// throws.** `layout()` used to do `measure.inheritedTimeSignature =
  /// timeSignatureToUse` on the CALLER'S OWN [Measure], and [Measure.add] reads
  /// that field to decide the bar's capacity. Measured on a two-bar staff whose
  /// bar 2 declares no meter of its own and already holds four quarters under
  /// an inherited 4/4:
  ///
  /// | | `m2.inheritedTimeSignature` | `m2.add(<fifth quarter>)` |
  /// |---|---|---|
  /// | fresh | `null` | accepted (5 elements) |
  /// | after `layout()` | `TimeSignature(4/4)` | **threw `MeasureCapacityException`** |
  ///
  /// So whether *building* a score succeeded depended on whether it had been
  /// *displayed* — the same category of defect as `Note.beam` (items 1-7), one
  /// layer more dangerous. The derivation is a VALUE now and nothing writes to
  /// the model, so a [Measure] is field-for-field identical before and after
  /// [layout] and after `ScoreRasterizer.renderStaffToPng`, and the fifth
  /// quarter is accepted in all three states.
  ///
  /// [Measure.inheritedTimeSignature] is still honoured on INPUT, exactly as
  /// [Note.beam] is: a caller may set it to opt a bar into preventive
  /// validation, and `GrandStaffPainter` sets it on the sub-measures IT builds
  /// so a system that starts mid-score keeps the meter declared before it. The
  /// walk therefore seeds itself from the first such hint it meets (see
  /// [_resolveInheritedTimeSignatures]).
  Map<Measure, TimeSignature> get inheritedTimeSignatures =>
      _core.inheritedTimeSignatures;

  /// Stacking level for each mark that floats ABOVE the staff, per system.
  ///
  /// Level 0 is the row nearest the staff; each level above it is one text
  /// line further out. Empty for anything that does not float.
  ///
  /// Marks like tempo text and rehearsal letters are deliberately given NO
  /// horizontal advance — they are co-positioned with the rhythmic element
  /// that follows, so that adding a direction never changes where the notes
  /// sit. That invariant is right, and it has a consequence nobody handled:
  /// two directions close together have nothing keeping them apart, and they
  /// were simply drawn on top of each other. Reported from the tempo page,
  /// where "Quarter = Eighth (metronome 120)" ran straight through
  /// "Range 120-132".
  ///
  /// Since they cannot move sideways, they move OUT. This packs them into
  /// rows: each mark takes the lowest row whose previous occupant has already
  /// finished, which is the standard interval-packing answer and gives the
  /// minimum number of rows.
  Map<MusicalElement, int> get aboveStaffLevels => _core.aboveStaffLevels;

  /// Within-measure accidental display decision per note (Behind Bars rule),
  /// resolved from the model so layout width and rendering agree.
  Map<Note, AccidentalDisplay> get accidentalDecisions =>
      _core.accidentalDecisions;

  /// Beam membership of every note OUTSIDE a tuplet, resolved from the model
  /// (identity-keyed) - the sibling of [tupletBeams] for ordinary beam groups.
  ///
  /// This is the other half of finding M-26. `_processBeamsWithAnacrusis` used
  /// to stamp the answer onto the caller's own [Note] objects with
  /// `note.beam = ...`. Two things were measured on that:
  ///
  /// * the MEASURING (dry-run) pass writes every note a second time - 32 writes
  ///   for 16 notes, measure 0 written in full again before measure 1 starts;
  /// * a `Staff` exported differently depending on whether it had been laid out
  ///   or displayed. Two bars of loose eighths: MusicXML **3346 -> 3970
  ///   characters**, `<beam>` tags **0 -> 16**, and the JSON export moved with
  ///   it. Whether a user got beam tags in their file depended on whether the
  ///   score happened to have been rendered first.
  ///
  /// The decision is a VALUE now. Nothing writes to the model, so
  /// `staffToMusicXML` and `staffToJson` are byte-identical before and after
  /// [layout] and before and after `ScoreRasterizer.renderStaffToPng`.
  ///
  /// [Note.beam] is still honoured on INPUT - that is ADR-001's contract and
  /// `BeamingMode.manual` rests on it. Read the effective beam through
  /// [beamOf], never off the model directly: the map holds only the notes that
  /// landed in a VALID group, and everything else keeps the author's own hint,
  /// exactly as the in-place version left it.
  Map<Note, BeamType> get beams => _core.beams;

  /// The stem direction the layout decided for every note and chord, keyed by
  /// identity: forced up/down only where another voice of the staff is
  /// present, [StemDirection.auto] (by staff position) elsewhere. See the
  /// core `LayoutEngine.stemDirections`.
  Map<MusicalElement, StemDirection> get stemDirections => _core.stemDirections;

  /// The stem direction [stemDirections] holds for [element], or `null`.
  StemDirection? stemDirectionOf(MusicalElement element) =>
      _core.stemDirectionOf(element);

  /// The staff position (0 = middle line) the layout decided for each rest of
  /// a polyphonic bar, keyed by identity: clear of the other voice and of the
  /// rest's own beam. See the core `LayoutEngine.restStaffPositions`.
  Map<Rest, int> get restStaffPositions => _core.restStaffPositions;

  /// The staff position [rest] is drawn at: [restStaffPositions] when the
  /// layout decided one, the standard position for [voiceNumber] otherwise.
  int restStaffPositionOf(Rest rest, {int? voiceNumber}) =>
      _core.restStaffPositionOf(rest, voiceNumber: voiceNumber);

  /// Beam membership of every note that lives INSIDE a [Tuplet], resolved from
  /// the model (identity-keyed). Notes outside a tuplet are absent — those live
  /// in the sibling map [beams] and reach the geometry through `BeamAnalyzer`.
  ///
  /// This is the layout's answer to finding M-26: the beam decision for a
  /// tuplet used to be taken by `TupletRenderer` DURING PAINT, and taken by
  /// writing [Note.beam] on the caller's own objects. Measured: a `Staff`
  /// holding a triplet of eighths exported 1620 characters of MusicXML with 0
  /// `<beam>` tags; after a single `ScoreRasterizer.renderStaffToPng` the same
  /// `Staff` exported 1735 characters with 3 `<beam>` tags. The export a user
  /// got therefore depended on whether the score had been displayed first.
  ///
  /// The decision now belongs to the layout and is published as a VALUE. The
  /// renderer reads this map; nothing writes to the model, so painting a score
  /// leaves it byte-for-byte identical.
  Map<Note, BeamType> get tupletBeams => _core.tupletBeams;

  /// ✅ Expor positions X das notes for Rendering needs
  Map<Note, double> get noteXPositions => _core.noteXPositions;

  /// ✅ Expor positions Y das notes for Rendering de stems
  Map<Note, double> get noteYPositions => _core.noteYPositions;

  /// 8va/8vb bracket displacement the layout applied to each note.
  ///
  /// This is the SAME number that produced [noteStaffPositions], so a renderer
  /// that re-derives a notehead's Y from its pitch (they all do — a positioned
  /// element carries the system baseline, not the note's own Y) can look it up
  /// here and be guaranteed to agree with the layout, even when it is handed a
  /// single system whose bracket opened on an earlier one.
  Map<Note, int> get noteOctaveShifts => _core.noteOctaveShifts;

  /// Staff position of each note (0 = middle line, +1 per diatonic step up).
  ///
  /// Exposed so consumers that need to reason about a note's DRAWN geometry —
  /// stem direction, ledger lines, hit-test boxes — can do it from the same
  /// numbers the renderers use instead of re-deriving them and drifting.
  Map<Note, int> get noteStaffPositions => _core.noteStaffPositions;

  /// Denominator of the tuplet legibility scale, per [Tuplet]
  /// (identity-keyed), computed over the whole MEASURE the tuplet lives in.
  ///
  /// The value is `min` of [TupletGrid.smallestRawLeafSpaces] over every tuplet
  /// of that measure, and it is what `TupletGrid.slotWidths` divides
  /// `TupletGrid.minimumSlotSpaces` by. Nested tuplets are keyed too, with
  /// their parent's number, so a recursive call cannot pick a different scale.
  ///
  /// Findings M-08 / M-31. The grid used to take that minimum over ONE group,
  /// which meant the legibility floor was reached by every group independently
  /// and no two groups in a bar could be told apart. Measured at
  /// `staffSpace = 12` on a 4/4 bar holding a 3:2 triplet of eighths and a 3:2
  /// triplet of sixteenths: both came out at **1.9000 SS per slot, ratio
  /// 1.0000**, where the eighths should be √2 = 1.4142 wider per note. With one
  /// scale per measure they measure **2.6870 SS** and **1.9000 SS**, ratio
  /// **1.4142**, and the narrowest slot is still exactly on the floor so the
  /// ink gap between adjacent noteheads is unchanged at 0.750 SS.
  ///
  /// This is published as a VALUE for the same reason [tupletBeams] is
  /// (ADR-005): `TupletRenderer` cannot see the measure — it is handed one
  /// tuplet at a time — so if it re-derived a scale it would derive the
  /// per-group one and draw a different grid from the one the layout reserved
  /// space for. `StaffRenderer` passes this map's entry into
  /// `TupletRenderer.render`.
  ///
  /// A measure whose narrowest tuplet note is a quarter or longer maps to a
  /// value at or above [TupletGrid.minimumSlotSpaces], which makes the scale
  /// exactly 1.0 — the raw law, untouched.
  Map<Tuplet, double> get tupletContextFloor => _core.tupletContextFloor;

  /// See the core `LayoutEngine.tupletSlotWidths`: the slot widths every
  /// tuplet was laid out with, for `TupletRenderer` to draw from. Empty under
  /// the legacy spacing law.
  Map<Tuplet, List<double>> get tupletSlotWidths => _core.tupletSlotWidths;

  /// See the core `LayoutEngine.spacingPreferences`.
  spacing.SpacingPreferences get spacingPreferences => _core.spacingPreferences;

  /// See the core `LayoutEngine.spacingReference`.
  double? get spacingReference => _core.spacingReference;

  /// See the core `LayoutEngine.effectiveSpacingReference`.
  double get effectiveSpacingReference => _core.effectiveSpacingReference;

  /// See the core `LayoutEngine.shortestDurationIn`.
  static double shortestDurationIn(Iterable<Measure> measures) =>
      core.LayoutEngine.shortestDurationIn(measures);

  List<PositionedElement> layout() {
    final twins = _twins..clear();
    return twins.allFromCore(_core.layout());
  }

  LayoutResult layoutWithSignature() {
    final result = _core.layoutWithSignature();
    final twins = _twins..clear();
    return LayoutResult(
      elements: twins.allFromCore(result.elements),
      signature: result.signature,
    );
  }

  /// The beam in force for [note]: the engine's decision when it made one, the
  /// author's [Note.beam] hint otherwise.
  ///
  /// Renderers MUST go through here. `note.beam` alone is the author hint only
  /// and no longer carries the engine's answer.
  ///
  /// BOTH engine maps are consulted, and the [tupletBeams] half was missing
  /// until the 2.7.2 sign-off. While it was, this method — advertised as "the
  /// only supported read" — returned `null` for exactly the notes
  /// [tupletBeams] exists to describe. Measured on a 3:2 triplet of eighths
  /// after [layout]: `beams[first]` `null`, `tupletBeams[first]`
  /// `BeamType.start`, `beamOf(first)` `null`. Nothing looked broken only
  /// because `TupletRenderer` reads [tupletBeams] directly; every other caller
  /// — `TupletBracket.shouldShow`, `ScoreHitTester`, user code — silently got
  /// the wrong answer, and `shouldShow(notes, beamOf: engine.beamOf)` printed a
  /// bracket over a fully beamed triplet because of it.
  ///
  /// The two maps are DISJOINT by construction: [_resolveOrdinaryBeams] walks
  /// measure/voice elements and [_resolveTupletBeams] walks only `Tuplet`
  /// children, so no note is in both and the order between them is arbitrary.
  /// Folding the tuplet map in therefore changes no answer for a note outside a
  /// tuplet — verified against the full suite and all 53 goldens, none of which
  /// moved.
  BeamType? beamOf(Note note) => _core.beamOf(note);

  /// The meter in force for [measure]: its own [TimeSignature] when it declares
  /// one, otherwise the meter it inherits from an earlier bar.
  ///
  /// Every internal consumer goes through here. Returns `null` for a bar that
  /// is not under any meter (nothing has been declared yet), which is the
  /// signal to skip capacity validation rather than to assume 4/4.
  TimeSignature? timeSignatureOf(Measure measure) =>
      _core.timeSignatureOf(measure);

  /// The measure-wide legibility denominator for [tuplet], or null when the
  /// tuplet is not part of this staff (a renderer driven without a layout for
  /// this exact model). Null means "no context": the grid then falls back to
  /// the tuplet's own smallest leaf.
  double? tupletContextFloorFor(Tuplet tuplet) =>
      _core.tupletContextFloorFor(tuplet);

  /// Overrides a note's horizontal position after layout (used by the
  /// multi-staff aligner so beams follow re-aligned noteheads). No-op for notes
  /// the engine never positioned.
  void overrideNoteX(Note note, double x) => _core.overrideNoteX(note, x);

  /// Re-anchors every note inside [tuplet] after the tuplet itself has moved.
  ///
  /// The multi-staff aligner remaps X for `Note` and `Chord` elements, but a
  /// tuplet is positioned as one element and its children live on their own
  /// grid, so they kept their PRE-ALIGNMENT coordinates on a grand staff — and
  /// beams, hit-testing and the public position API all read those.
  void overrideTupletX(Tuplet tuplet, double x) =>
      _core.overrideTupletX(tuplet, x);

  /// Horizontal advance this element occupies, in pixels.
  ///
  /// Public so hit-testing and export can build the same boxes the layout used
  /// (they must not re-derive them, or selection drifts from what is drawn).
  /// Width an element hangs to the LEFT of its own origin (the accidental).
  ///
  /// Exposed so hit-testing and collision code can build a box that matches
  /// what is drawn instead of assuming the whole width lies to the right.
  double elementLeftExtent(MusicalElement element) =>
      _core.elementLeftExtent(element);

  double elementWidth(MusicalElement element) => _core.elementWidth(element);

  /// How far this element's INK reaches to the right of its own origin, in
  /// pixels — which is not the same thing as [elementWidth].
  ///
  /// [elementWidth] is the horizontal ADVANCE: how far the cursor moves on, and
  /// therefore what spacing is built from. A flag deliberately hangs over the
  /// gap that follows its note rather than widening it (Gould), so the advance
  /// correctly ignores it.
  ///
  /// Two consumers do not want the advance, though — they want the ink:
  ///
  ///  * `ScoreHitTester`, because a box built from the advance stops at the
  ///    stem and the flag is unclickable;
  ///  * the raster/PDF content width, because a page sized to the advance clips
  ///    the flag of the last note on a system.
  ///
  /// Measured at `staffSpace = 48` before this existed: a stem-up eighth painted
  /// 101 px into a 56.6 px reservation — 44.5 px, 0.93 staff spaces, of flag
  /// outside every box built from the advance. `flag8thUp` alone advances 1.056
  /// staff spaces past the stem.
  ///
  /// The flag is only counted when the stem points UP: SMuFL draws the down
  /// flag on the left of a down stem, which sits at the notehead's left edge, so
  /// a down flag adds nothing to the right of the origin. Stem direction is
  /// taken from the layout's own [noteStaffPositions] when the note was laid out
  /// by this engine, so the answer matches what was drawn rather than guessing.
  double elementPaintedRightExtent(MusicalElement element) =>
      _core.elementPaintedRightExtent(element);

  double coordinatesTextPaddingFor(TextType type) =>
      _core.coordinatesTextPaddingFor(type);

  /// Total horizontal extent of [elements], including the right-hand glyph of
  /// the last element and the right margin.
  ///
  /// The widget sizes its canvas from this number. If it under-reports, music
  /// is clipped away with no way to scroll to it (F-05b).
  /// The right edge of an element is `dx + width - leftExtent`, not
  /// `dx + width`: [_getElementWidthSimple] is the TOTAL advance and part of it
  /// (an accidental, a chord's accidental column block, a stem-down cluster
  /// notehead) hangs to the LEFT of `dx`. Measured: a note carrying a double
  /// flat placed at x = 115.63 has a true right edge of 129.79 px but
  /// contributed 153.21 px — 23.42 px of phantom width, exactly the accidental
  /// it draws BEHIND itself, reported once again in front.
  double contentWidth(List<PositionedElement> elements) =>
      _core.contentWidth(_twins.allToCore(elements));

  /// Whether the laid-out music is wider than the line it was given, i.e. the
  /// host must provide horizontal scrolling for all of it to be reachable.
  bool overflowsAvailableWidth(List<PositionedElement> elements) =>
      _core.overflowsAvailableWidth(_twins.allToCore(elements));

  /// How much taller than the default headroom this score needs above the first
  /// staff line, in pixels. Zero when everything fits.
  ///
  /// The canvas used to start exactly [firstBaselineSpaces] staff spaces above
  /// the first baseline, whatever the music did. Anything reaching higher was
  /// simply cut off with no scroll and no warning: a C9 in treble clef landed at
  /// y = -114 on a canvas 192 px tall, and a boxed rehearsal mark sat entirely
  /// above the top edge. Callers add this to their canvas height and translate
  /// the origin down by the same amount.
  double contentTopOverflow(List<PositionedElement> elements) =>
      _core.contentTopOverflow(_twins.allToCore(elements));

  /// How much taller than the default bottom margin this score needs below the
  /// last staff line, in pixels. Zero when everything fits.
  ///
  /// The mirror of [contentTopOverflow]: a C0 in treble clef lands 264 px down
  /// on a canvas the old formula sized at 192 px, so it was cut off exactly the
  /// same way — the bug simply had two sides.
  double contentBottomOverflow(List<PositionedElement> elements) =>
      _core.contentBottomOverflow(_twins.allToCore(elements));

  /// See the core `LayoutEngine.inkExtent`: how far the ink reaches above and
  /// below the middle line of the staff, in pixels.
  ({double above, double below}) inkExtent(List<PositionedElement> elements) =>
      _core.inkExtent(_twins.allToCore(elements));

  double calculateTotalHeight(List<PositionedElement> elements) =>
      _core.calculateTotalHeight(_twins.allToCore(elements));

  /// Sorts a measure's OPENING run of system elements into engraving order:
  /// clef, then key signature, then time signature (Behind Bars p.78; the same
  /// order Verovio, Finale, Sibelius and MuseScore all emit).
  ///
  /// Why this is not "document order"
  /// --------------------------------
  /// F-01 made the engine keep system elements where the author wrote them,
  /// which is REQUIRED for a mid-measure change: `[treble, C4, bass, C4]` must
  /// draw the bass clef after the first C4. But it also applied to the opening
  /// block, and MusicXML's `<attributes>` has a FIXED child order of
  /// `divisions, key, time, ..., clef` — the clef comes LAST in the file. So
  /// every imported score drew its key signature and meter before its clef.
  /// Measured on a 3-flat 4/4 import: KeySignature@30.0, TimeSignature@69.6,
  /// Clef@105.6.
  ///
  /// The distinction is positional, not textual: elements BEFORE the first
  /// rhythmic event describe the start of the system and have a canonical
  /// order; elements after it are events in time and keep document order.
  ///
  /// The sort is stable, so two elements of the same kind (a courtesy meter
  /// change written twice, say) keep their relative order.
  static List<MusicalElement> canonicalOpeningBlock(
    List<MusicalElement> leading,
  ) => core.LayoutEngine.canonicalOpeningBlock(leading);

  static Map<int, int> displayMeasureNumbers(
    List<Measure> measures, {
    int offset = 0,
  }) => core.LayoutEngine.displayMeasureNumbers(measures, offset: offset);
}

/// Lets positioned_element_bridge.dart (and the test that proves the identity
/// guarantee) reach the private links of an engine. A cursor keeps none: it
/// only appends, and nothing hands its elements back.
LayoutTwins _twinsOfOwner(Object owner) => switch (owner) {
  LayoutEngine e => e._twins,
  _ => throw ArgumentError.value(owner, 'owner', 'not a facade engine'),
};

bool _registered = false;

void _register() {
  if (_registered) return;
  registerTwinsLookup(_twinsOfOwner);
  _registered = true;
}
