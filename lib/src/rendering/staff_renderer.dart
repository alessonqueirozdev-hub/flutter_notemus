// lib/src/rendering/staff_renderer.dart
// Professional music engraving — corrected implementation
// Refactoring pass: Using tipos of the core/

import 'dart:math' as math;
import 'package:flutter/widgets.dart';
import '../../core/core.dart'; // 🆕 Tipos do core
import 'package:notemus_core/core/voice.dart' as voice_model show StemDirection;
import '../layout/beam_grouper.dart';
import '../layout/layout_engine.dart';
import 'accidental_resolver.dart';
import '../smufl/smufl_metadata_loader.dart';
import '../theme/music_score_theme.dart';
import '../beaming/beaming.dart'; // Sistema de beaming avançado
import 'renderers/articulation_renderer.dart';
import 'renderers/bar_element_renderer.dart';
import 'renderers/barline_renderer.dart';
import 'renderers/breath_renderer.dart';
import 'renderers/chord_renderer.dart';
import 'renderers/chord_symbol_renderer.dart';
import 'renderers/glyph_renderer.dart';
import 'renderers/group_renderer.dart';
import 'renderers/note_renderer.dart';
import 'renderers/ornament_renderer.dart';
import 'renderers/rest_renderer.dart';
import 'renderers/slur_renderer.dart'; // ✅ NOVO: Ligaduras profissionais
import '../layout/slur_calculator.dart' show CubicBezierCurve;
import 'renderers/symbol_and_text_renderer.dart';
import 'ink_probe_canvas.dart';
// ignore: implementation_imports
import 'package:notemus_core/src/layout/slur_shaper.dart';
import 'renderers/tuplet_renderer.dart';
import 'smufl_positioning_engine.dart';
import 'staff_coordinate_system.dart';
import 'staff_position_calculator.dart';
import 'text_font.dart';
import 'lyric_layout.dart';
import '../export/display_list_canvas.dart';
import 'deferred_marks.dart';
import 'ink_tracking_canvas.dart';
import 'package:notemus_core/notemus_core.dart'
    as core
    show InkProfile, MarkKind, MarkPlacementMetrics, Rect2D;

class StaffRenderer {
  // CONSTANTES DE AJUSTE MANUAL

  // Margin after Barlines NORMAIS (single, double, dashed, etc)
  // Controla where as staff lines end when o system ends
  // with a barline normal (not a final barline)
  //
  // Fórmula: endX = bounds.endX + (staffSpace + systemEndMargin)
  //
  // applies-if a:
  //   - BarlineType.single (barra simples)
  //   - BarlineType.double (double barline)
  //   - BarlineType.dashed (barra tracejada)
  //   - All os tipos EXCETO BarlineType.final_
  //
  // Valores sugeridos:
  //   -12.0 = Lines end exatamente na barline
  //    0.0 = Margin default de 1 staff space
  //   -3.0 = Lines end a pouco before of the barra
  static const double systemEndMargin =
      -12.0; //  Termina exatamente na barra de compasso

  // Margin after Final barline (BarlineType.final_)
  // Controla where as staff lines end when o system ends
  // with a final barline (line fina + line grossa)
  //
  // applies-if Only a:
  //   - BarlineType.final_ (final barline) ✅
  //
  // Valores sugeridos:
  //   -1.5 = Lines end exatamente na final barline ✅
  //    0.0 = Margin default de 1 staff space
  static const double finalBarlineMargin =
      -1.5; // ✅ Termina exatamente na barra final

  final StaffCoordinateSystem coordinates;
  final SmuflMetadata metadata;
  final MusicScoreTheme theme;

  late final double glyphSize;
  late final double staffLineThickness;
  late final double stemThickness;
  late final SMuFLPositioningEngine positioningEngine;

  Clef? currentClef;

  late final GlyphRenderer glyphRenderer;
  late final ArticulationRenderer articulationRenderer;
  late final BarElementRenderer barElementRenderer;
  late final BarlineRenderer barlineRenderer;
  late final BeamRenderer beamRenderer;
  late final BreathRenderer breathRenderer;
  late final ChordRenderer chordRenderer;
  late final GroupRenderer groupRenderer;
  late final NoteRenderer noteRenderer;
  late final OrnamentRenderer ornamentRenderer;
  late final RestRenderer restRenderer;
  late final SymbolAndTextRenderer symbolAndTextRenderer;
  late final ChordSymbolRenderer chordSymbolRenderer;
  late final TupletRenderer tupletRenderer;
  late SlurRenderer slurRenderer; // ✅ NOVO: Renderizador profissional

  StaffRenderer({
    required this.coordinates,
    required this.metadata,
    required this.theme,
  }) {
    // CORREÇÃO TIPOGRÃIs: Size correct of the glifo based on SMuFL
    glyphSize = coordinates.staffSpace * 4.0;

    // Fix: Use valores corretos of the metadata Bravura
    // Always pass a fallback: `getEngravingDefault` returns 0.0 for a missing
    // key, and a 0-thickness staff line is an INVISIBLE staff with no error.
    staffLineThickness =
        metadata.getEngravingDefault('staffLineThickness', 0.13) *
        coordinates.staffSpace;
    stemThickness =
        metadata.getEngravingDefault('stemThickness', 0.12) *
        coordinates.staffSpace;

    // Initialize SMuFL positioning engine with already loaded metadata
    positioningEngine = SMuFLPositioningEngine(
      metadataLoader: metadata.glyphMetrics,
    );

    // Initialize all the specialized renderers
    glyphRenderer = GlyphRenderer(metadata: metadata);

    chordSymbolRenderer = ChordSymbolRenderer(
      coordinates: coordinates,
      metadata: metadata,
      theme: theme,
    );

    ornamentRenderer = OrnamentRenderer(
      coordinates: coordinates,
      metadata: metadata,
      theme: theme,
      glyphSize: glyphSize,
      staffLineThickness: staffLineThickness,
    );

    articulationRenderer = ArticulationRenderer(
      coordinates: coordinates,
      metadata: metadata,
      theme: theme,
      glyphSize: glyphSize,
    );

    barElementRenderer = BarElementRenderer(
      coordinates: coordinates,
      metadata: metadata,
      theme: theme,
      glyphSize: glyphSize,
    );

    barlineRenderer = BarlineRenderer(
      coordinates: coordinates,
      metadata: metadata,
      theme: theme,
      glyphRenderer: glyphRenderer,
      glyphSize: glyphSize,
    );

    beamRenderer = BeamRenderer(
      theme: theme,
      staffSpace: coordinates.staffSpace,
      noteheadWidth:
          metadata.getGlyphWidth('noteheadBlack') * coordinates.staffSpace,
      positioningEngine: positioningEngine,
    );

    breathRenderer = BreathRenderer(
      coordinates: coordinates,
      metadata: metadata,
      theme: theme,
      glyphSize: glyphSize,
      glyphRenderer: glyphRenderer,
    );

    noteRenderer = NoteRenderer(
      coordinates: coordinates,
      metadata: metadata,
      theme: theme,
      glyphSize: glyphSize,
      staffLineThickness: staffLineThickness,
      stemThickness: stemThickness,
      articulationRenderer: articulationRenderer,
      ornamentRenderer: ornamentRenderer,
      positioningEngine: positioningEngine,
    );

    chordRenderer = ChordRenderer(
      coordinates: coordinates,
      metadata: metadata,
      theme: theme,
      glyphSize: glyphSize,
      staffLineThickness: staffLineThickness,
      stemThickness: stemThickness,
      noteRenderer: noteRenderer,
    );

    restRenderer = RestRenderer(
      coordinates: coordinates,
      metadata: metadata,
      theme: theme,
      glyphSize: glyphSize,
      ornamentRenderer: ornamentRenderer,
    );

    symbolAndTextRenderer = SymbolAndTextRenderer(
      coordinates: coordinates,
      metadata: metadata,
      theme: theme,
      glyphSize: glyphSize,
    );

    groupRenderer = GroupRenderer(
      coordinates: coordinates,
      metadata: metadata,
      theme: theme,
      glyphSize: glyphSize,
      staffLineThickness: staffLineThickness,
      stemThickness: stemThickness,
    );

    tupletRenderer = TupletRenderer(
      coordinates: coordinates,
      metadata: metadata,
      theme: theme,
      glyphSize: glyphSize,
      noteRenderer: noteRenderer,
      restRenderer: restRenderer,
      positioningEngine: positioningEngine,
      // Chords inside tuplets used to be skipped by every render branch.
      chordRenderer: chordRenderer,
    );

    // ✅ Initialise SlurRenderer profissional
    slurRenderer = SlurRenderer(
      staffSpace: coordinates.staffSpace,
      staffBaselineY: coordinates.staffBaseline.dy,
      metadata: metadata,
    );
  }

  // Set de notes that are in advanced beam groups
  final Set<Note> _notesInAdvancedBeams = {};

  /// Beam keys (`BeamGrouper.chordBeamKey`) of the chords whose stems the
  /// beam pass draws in this [renderStaff] call.
  final Set<Note> _beamedChordKeys = Set<Note>.identity();
  final Map<Note, Clef> _noteClefs = {};

  /// 8va/8vb displacement in force at each note, filled during the first pass.
  ///
  /// The bracket axis is tracked exactly like [_noteClefs] and for the same
  /// reason: the later passes (beams, ties, slurs, ornament lines) re-derive a
  /// notehead's Y from its pitch, so they need the SAME displacement the first
  /// pass drew with. Before this existed the bracket had no reader at all —
  /// C6 measured staffPosition 8 / Y 12.0 with no mark and staffPosition 8 /
  /// Y 12.0 under each of 8va/8vb/15ma/15mb/22da/22db.
  final Map<Note, int> _noteOctaveShifts = {};

  /// Bracket spans of the element list currently being rendered, resolved by
  /// (measure, onset) rather than by document position.
  ///
  /// The octave bracket belongs to the STAFF, not to one voice
  /// ([OctaveSpanTimeline] carries the MusicXML/MEI reasoning), and a
  /// polyphonic bar reaches this renderer with voice 1 serialised in full
  /// before voice 2 — so a document-order walk gave the same marking two
  /// different meanings depending on which voice it was typed in. Every
  /// `PositionedElement` already carries the onset and measure index the
  /// layout gave it, which is exactly what the timeline needs, so this
  /// rebuilds the engine's own answer from the list alone.
  OctaveSpanTimeline _octaveSpan = OctaveSpanTimeline.empty;

  // Notes to skip drawing (drawn elsewhere, e.g. by the cross-staff beam pass).
  Set<Note> _skipNotes = const {};

  /// Within-measure accidental decisions for the current render pass (set from
  /// the layout engine, which resolves them from the model).
  Map<Note, AccidentalDisplay> _accidentalDecisions = const {};

  /// Beam membership of the notes INSIDE tuplets, decided by the layout engine
  /// and read (never recomputed, never written back) by `TupletRenderer`.
  /// See `LayoutEngine.tupletBeams` for why this is a value and not a mutation.
  Map<Note, BeamType>? _tupletBeams;

  /// Beam membership of the notes OUTSIDE tuplets, decided by the layout engine
  /// and read — never recomputed, never written back — by this renderer and by
  /// `GroupRenderer`. See `LayoutEngine.beams`: painting a score must leave the
  /// caller's `Note.beam` fields exactly as it found them.
  Map<Note, BeamType>? _beams;

  /// The beam in force for [note]: the engine's decision when it made one, the
  /// author's own [Note.beam] hint otherwise (and the hint alone when this
  /// renderer runs with no layout engine at all).
  BeamType? _beamOf(Note note) => _beams?[note] ?? note.beam;

  /// `LayoutEngine.stemDirections`: the stem each note and chord takes, voice
  /// forcing only where another voice is present.
  Map<MusicalElement, voice_model.StemDirection>? _stemDirections;

  /// `LayoutEngine.restStaffPositions`: where each rest of a polyphonic bar
  /// is drawn.
  Map<Rest, int>? _restStaffPositions;

  /// `LayoutEngine.aboveStaffLevels`: which row above the staff each floating
  /// mark was packed into, so two tempo directions stop being drawn on top of
  /// each other.
  Map<MusicalElement, int> _aboveStaffLevels = const {};
  double _aboveStaffLevelHeight = 0.0;

  /// `LayoutEngine.elementLeftExtent`, handed to `TupletRenderer` so the grid
  /// it draws on is the accidental-aware grid the layout reserved space for.
  /// Null only when this renderer runs without a layout engine.
  double Function(MusicalElement)? _elementLeftExtent;

  /// `LayoutEngine.tupletContextFloor`, handed to `TupletRenderer` for the same
  /// reason: the legibility scale of the tuplet grid is measured over the whole
  /// MEASURE (findings M-08 / M-31) and a renderer holding one tuplet cannot
  /// see the measure. Null only when this renderer runs without a layout
  /// engine, in which case the grid falls back to the per-group scale.
  Map<Tuplet, double>? _tupletContextFloor;

  /// `LayoutEngine.tupletSlotWidths`: the slots each tuplet was laid out with.
  Map<Tuplet, List<double>>? _tupletSlotWidths;

  void renderStaff(
    Canvas canvas,
    List<PositionedElement> elements,
    Size size, {
    LayoutEngine? layoutEngine,
    bool renderBarlines = true,
    Set<Note> skipNotes = const {},
    bool renderMeasureNumbers = true,
    bool drawStaffLines = true,
    Map<MusicalElement, Set<(int, bool)>> crossStaffSlurBoundaries = const {},
    bool deferCurves = false,
    StaffCurveCache? curveCache,
  }) {
    collectStaff(
      canvas,
      elements,
      size,
      layoutEngine: layoutEngine,
      renderBarlines: renderBarlines,
      skipNotes: skipNotes,
      renderMeasureNumbers: renderMeasureNumbers,
      drawStaffLines: drawStaffLines,
      crossStaffSlurBoundaries: crossStaffSlurBoundaries,
      deferCurves: deferCurves,
      curveCache: curveCache,
    )?.finish(canvas);
  }

  /// Draws the staff like [renderStaff] except its floating marks (dynamics,
  /// hairpins, tempo, expression and rehearsal text, lyrics), which are
  /// returned unplaced. Call [PendingStaffMarks.finish] on the same canvas
  /// state to place and paint them; a caller that draws several staves of one
  /// system (`GrandStaffPainter`) finishes each one knowing its neighbours'
  /// ink, so the marks between two staves keep clear of both.
  ///
  /// Returns null when there is nothing left to place: placement is off
  /// ([MarkPlacementStyle.enabled]), or [elements] spans several systems, and
  /// everything has been drawn at its nominal place.
  PendingStaffMarks? collectStaff(
    Canvas canvas,
    List<PositionedElement> elements,
    Size size, {
    LayoutEngine? layoutEngine,
    bool renderBarlines = true,
    Set<Note> skipNotes = const {},
    bool renderMeasureNumbers = true,
    bool drawStaffLines = true,
    Map<MusicalElement, Set<(int, bool)>> crossStaffSlurBoundaries = const {},
    bool deferCurves = false,
    StaffCurveCache? curveCache,
  }) {
    final style = theme.markPlacement;
    _strokeInk = null;
    // The ink profile is per system: a caller handing several systems at once
    // (each at its own height) gets the nominal placement.
    final oneSystem =
        elements.isEmpty ||
        elements.every((e) => e.system == elements.first.system);
    if (!style.enabled || !oneSystem) {
      _renderStaffBody(
        canvas,
        elements,
        size,
        layoutEngine: layoutEngine,
        renderBarlines: renderBarlines,
        skipNotes: skipNotes,
        renderMeasureNumbers: renderMeasureNumbers,
        drawStaffLines: drawStaffLines,
        crossStaffSlurBoundaries: crossStaffSlurBoundaries,
        deferCurves: deferCurves,
        curveCache: curveCache,
      );
      return null;
    }

    // Dynamics, hairpins, text and lyrics are placed against the ink the
    // staff really carries (see `deferred_marks.dart`): everything else is
    // drawn first through a canvas that records where its ink went, the
    // floating marks are collected instead of drawn, and only then are they
    // placed and painted.
    final staffSpace = coordinates.staffSpace;
    final profile = core.InkProfile(resolution: staffSpace / 4);
    final strokes = core.InkProfile(resolution: staffSpace / 4);
    _strokeInk = strokes;
    final tracker = InkTrackingCanvas(
      inner: canvas,
      metadata: metadata,
      profile: profile,
      resolution: staffSpace / 4,
    );
    final marks = DeferredMarks(
      target: tracker,
      metadata: metadata,
      staffSpace: staffSpace,
      style: style,
      vocal: elements.any(_isSung),
    );
    final outer = DeferredMarks.current;
    DeferredMarks.current = marks;
    try {
      _renderStaffBody(
        tracker,
        elements,
        size,
        layoutEngine: layoutEngine,
        renderBarlines: renderBarlines,
        skipNotes: skipNotes,
        renderMeasureNumbers: renderMeasureNumbers,
        drawStaffLines: drawStaffLines,
        lyricExtras: false,
        crossStaffSlurBoundaries: crossStaffSlurBoundaries,
        deferCurves: deferCurves,
        curveCache: curveCache,
      );
    } finally {
      DeferredMarks.current = outer;
    }
    return PendingStaffMarks._(this, elements, marks, profile, strokes);
  }

  core.MarkPlacementMetrics _placementMetrics(MarkPlacementStyle style) {
    final staffSpace = coordinates.staffSpace;
    return core.MarkPlacementMetrics(
      staffTop: coordinates.getStaffLineY(5),
      staffBottom: coordinates.getStaffLineY(1),
      dynamicPadding: style.dynamicPadding * staffSpace,
      textPadding: style.textPadding * staffSpace,
      lyricPadding: style.lyricPadding * staffSpace,
      horizontalPadding: style.horizontalPadding * staffSpace,
      alignmentGap: style.alignmentGap * staffSpace,
      alignDynamics: style.alignDynamics,
      lyricsBelowDynamics: style.lyricsBelowDynamics,
      maxNudge: style.maxNudge * staffSpace,
      alignChordSymbols: theme.chordSymbols.alignOnOneLine,
    );
  }

  void _finishMarks(
    Canvas canvas,
    List<PositionedElement> elements,
    DeferredMarks marks,
    core.InkProfile profile, {
    core.InkProfile? strokes,
    core.InkProfile? below,
    core.InkProfile? belowStrokes,
    double belowOffset = 0.0,
    core.InkProfile? above,
    core.InkProfile? aboveStrokes,
    double aboveOffset = 0.0,
  }) {
    _strokeInk = null;
    final staffSpace = coordinates.staffSpace;
    // Where the hyphens and melisma lines will go with the lyric line at its
    // nominal height: placed as part of the line.
    var lyricLines = const <core.Rect2D>[];
    if (currentClef != null &&
        marks.marks.any((m) => m.kind == core.MarkKind.lyric)) {
      final probe = InkTrackingCanvas(
        inner: null,
        metadata: metadata,
        resolution: staffSpace / 4,
      );
      _renderLyricHyphens(probe, elements);
      _renderMelismaLines(probe, elements);
      lyricLines = probe.boxes;
    }
    marks.resolveAndPaint(
      canvas,
      profile: profile,
      lyricLines: lyricLines,
      metrics: _placementMetrics(marks.style),
      barlines: [
        for (final pe in elements)
          if (pe.element case final Barline bar
              when bar.type != BarlineType.none)
            (
              left: pe.position.dx - staffSpace * 0.25,
              right:
                  pe.position.dx +
                  (bar.type == BarlineType.single ||
                          bar.type == BarlineType.dashed ||
                          bar.type == BarlineType.tick ||
                          bar.type == BarlineType.short_
                      ? staffSpace * 0.25
                      : staffSpace * 1.1),
            ),
      ],
      strokes: strokes,
      below: below,
      belowStrokes: belowStrokes,
      belowOffset: belowOffset,
      above: above,
      aboveStrokes: aboveStrokes,
      aboveOffset: aboveOffset,
    );

    // Hyphens and melisma lines follow the lyric line wherever it went.
    if (currentClef != null) {
      final rec = DisplayListCanvas.of(canvas);
      canvas.save();
      canvas.translate(0, marks.lyricDy);
      rec?.beginElement('lyricHyphen');
      _renderLyricHyphens(canvas, elements);
      rec?.endElement();
      rec?.beginElement('melisma');
      _renderMelismaLines(canvas, elements);
      rec?.endElement();
      canvas.restore();
    }
  }

  static bool _isSung(PositionedElement positioned) {
    final element = positioned.element;
    if (element is Note) return element.syllables?.isNotEmpty ?? false;
    if (element is Chord) {
      return element.notes.any((n) => n.syllables?.isNotEmpty ?? false);
    }
    return false;
  }

  void _renderStaffBody(
    Canvas canvas,
    List<PositionedElement> elements,
    Size size, {
    LayoutEngine? layoutEngine,
    bool renderBarlines = true,
    Set<Note> skipNotes = const {},
    bool renderMeasureNumbers = true,
    bool drawStaffLines = true,
    bool lyricExtras = true,
    Map<MusicalElement, Set<(int, bool)>> crossStaffSlurBoundaries = const {},
    bool deferCurves = false,
    StaffCurveCache? curveCache,
  }) {
    _skipNotes = skipNotes;
    _deferredCurves = null;
    _shapedCurves = null;
    _ownInk = 0;
    _curveCache = curveCache;
    // Curves already shaped by an earlier paint need no ink to shape against.
    final shaped = curveCache?.curves;
    // Limpar set de notes beamed
    _notesInAdvancedBeams.clear();
    _noteClefs.clear();
    _noteOctaveShifts.clear();
    _octaveSpan = OctaveSpanTimeline([
      for (final positioned in elements)
        if (positioned.element case final OctaveMark mark)
          OctaveSpanEvent(positioned.measureIndex, positioned.onset, mark),
    ]);
    // Prefer the engine's own answer: `renderStaff` may be handed ONE SYSTEM at
    // a time (`ScoreRasterizer` does), and a tracker restarted per system would
    // lose a bracket that opened on an earlier one. The tracker below is the
    // fallback for the no-layout-engine path and for notes the engine did not
    // register (a bare element list built by hand in a test, for instance).
    final layoutShifts = layoutEngine?.noteOctaveShifts ?? const <Note, int>{};
    _noteOctaveShifts.addAll(layoutShifts);
    _accidentalDecisions = layoutEngine?.accidentalDecisions ?? const {};
    _tupletBeams = layoutEngine?.tupletBeams;
    _beams = layoutEngine?.beams;
    // The layout's stem and rest decisions (doc/engraving/voices.md): every
    // renderer that derives a stem from a voice number asks these first.
    _stemDirections = layoutEngine?.stemDirections;
    _restStaffPositions = layoutEngine?.restStaffPositions;
    final voice_model.StemDirection? Function(MusicalElement)? stemOf =
        layoutEngine?.stemDirectionOf;
    noteRenderer.stemDirectionOf = stemOf;
    chordRenderer.stemDirectionOf = stemOf;
    ornamentRenderer.stemDirectionOf = stemOf;
    // Stacking rows for marks above the staff. A direction has no horizontal
    // advance by design, so when two of them overlap the only way out is up.
    _aboveStaffLevels = layoutEngine?.aboveStaffLevels ?? const {};
    _aboveStaffLevelHeight = layoutEngine?.aboveStaffLevelHeight ?? 0.0;
    _elementLeftExtent = layoutEngine?.elementLeftExtent;
    _tupletContextFloor = layoutEngine?.tupletContextFloor;
    _tupletSlotWidths = layoutEngine?.tupletSlotWidths;

    // Coletar notes that are in advanced beam groups
    if (layoutEngine != null) {
      for (final group in layoutEngine.advancedBeamGroups) {
        _notesInAdvancedBeams.addAll(group.notes);
      }
    }
    // Chords whose stem the beam pass draws: a member of a group that is
    // drawn here (a group with a cross-staff note is not, and its chords keep
    // their own stems).
    _beamedChordKeys.clear();
    if (layoutEngine != null) {
      for (final group in layoutEngine.advancedBeamGroups) {
        if (group.stemStartY.isEmpty) continue;
        if (skipNotes.isNotEmpty && group.notes.any(skipNotes.contains)) {
          continue;
        }
        _beamedChordKeys.addAll(group.stemStartY.keys);
      }
    }

    // Desenhar staff lines By System. A tablature staff draws its own lines
    // and passes `drawStaffLines: false` for the marks it borrows from here.
    final rec = DisplayListCanvas.of(canvas);
    if (drawStaffLines) {
      // The staff itself is not ink a mark has to clear: the placer keeps
      // every mark outside the five lines anyway.
      final tracker = canvas is InkTrackingCanvas ? canvas : null;
      tracker?.tracking = false;
      rec?.beginElement('staffLines');
      _drawStaffLinesBySystem(canvas, elements);
      rec?.endElement();
      tracker?.tracking = true;
    }
    currentClef = Clef(clefType: ClefType.treble); // Default clef

    // The notes, their stems, beams and marks are drawn through a probe that
    // records where their ink lands, so slurs and ties can be shaped around
    // it (doc/engraving/slurs-and-ties.md). Drawing is unchanged.
    final obstacles = InkObstacleMap();
    final probe = InkProbeCanvas(
      canvas,
      metadata: metadata,
      obstacles: obstacles,
    );

    // The notes and chords a tuplet draws are not in [elements]; they are
    // collected as they are drawn so slurs and ties can reach them.
    final tupletContents =
        Map<PositionedElement, List<(MusicalElement, Offset)>>.identity();
    List<(MusicalElement, Offset)>? drawnInTuplet;
    noteRenderer.onRendered = (note, position) =>
        drawnInTuplet?.add((note, position));
    chordRenderer.onRendered = (chord, position) =>
        drawnInTuplet?.add((chord, position));

    // Primeira passagem: renderizar elementos individuais
    for (int i = 0; i < elements.length; i++) {
      final element = elements[i].element;
      probe.recording =
          shaped == null &&
          (element is Note ||
              element is Chord ||
              element is Rest ||
              element is Tuplet);
      probe.softRecording =
          shaped == null && (element is Dynamic || element is MusicText);
      drawnInTuplet = element is Tuplet
          ? (tupletContents[elements[i]] = [])
          : null;
      _renderElement(
        probe,
        elements[i],
        elements,
        i,
        renderBarlines: renderBarlines,
      );
    }
    drawnInTuplet = null;
    noteRenderer.onRendered = null;
    chordRenderer.onRendered = null;
    probe.recording = shaped == null;
    probe.softRecording = false;

    // Segunda passagem: renderizar ADVANCED BEAMS (if disponível)
    if (layoutEngine != null && layoutEngine.advancedBeamGroups.isNotEmpty) {
      final noteXPositions = layoutEngine.noteXPositions;
      final noteYPositions = layoutEngine.noteYPositions;

      for (final advancedGroup in layoutEngine.advancedBeamGroups) {
        // A beam group with any skipped (cross-staff) note is redrawn whole by
        // the grand-staff cross-staff beam pass.
        if (_skipNotes.isNotEmpty &&
            advancedGroup.notes.any(_skipNotes.contains)) {
          continue;
        }
        rec?.beginElement('beam', source: advancedGroup);
        beamRenderer.renderAdvancedBeamGroup(
          probe,
          advancedGroup,
          noteXPositions: noteXPositions,
          noteYPositions: noteYPositions,
        );
        rec?.endElement();
        _recordBeamStroke(advancedGroup);
      }
    }

    // Measure numbers above the first bar of every system (Behind Bars).
    if (renderMeasureNumbers &&
        theme.showMeasureNumbers &&
        layoutEngine != null) {
      rec?.beginElement('measureNumber');
      _renderMeasureNumbers(canvas, elements, layoutEngine.measureNumbers);
      rec?.endElement();
    }

    // Terceira passagem: renderizar elementos de grupo (beams simples, ties, slurs)
    if (currentClef != null) {
      rec?.beginElement('lines');
      _renderLineOrnaments(canvas, elements);
      rec?.endElement();
      if (lyricExtras) {
        rec?.beginElement('lyricHyphen');
        _renderLyricHyphens(canvas, elements);
        rec?.endElement();
        rec?.beginElement('melisma');
        _renderMelismaLines(canvas, elements);
        rec?.endElement();
      }

      // Pular beams simples if temos advanced beams
      if (layoutEngine == null || layoutEngine.advancedBeamGroups.isEmpty) {
        // Exclude skipped (cross-staff) notes so their beam isn't drawn here —
        // the grand-staff cross-staff pass draws it between the staves.
        final beamElements = _skipNotes.isEmpty
            ? elements
            : elements
                  .where(
                    (pe) =>
                        !(pe.element is Note &&
                            _skipNotes.contains(pe.element)),
                  )
                  .toList();
        rec?.beginElement('beam');
        groupRenderer.renderBeams(
          probe,
          beamElements,
          currentClef!,
          octaveShifts: _noteOctaveShifts,
          beamTypes: _beams,
        );
        rec?.endElement();
      }

      // Slurs and ties are shaped against the recorded ink. The stem
      // direction of a beamed note is its beam group's.
      final stemDirections = <Note, bool>{
        if (layoutEngine != null)
          for (final group in layoutEngine.advancedBeamGroups)
            if (group.stemDirection.name != 'auto')
              for (final note in group.notes)
                note: group.stemDirection.name == 'up',
      };
      slurRenderer = SlurRenderer(
        staffSpace: coordinates.staffSpace,
        staffBaselineY: coordinates.staffBaseline.dy,
        metadata: metadata,
        octaveShifts: _noteOctaveShifts,
        obstacles: obstacles,
        stemDirections: stemDirections,
        noteClefs: _noteClefs,
        crossStaffSlurBoundaries: crossStaffSlurBoundaries,
      )..stemDirectionOf = layoutEngine?.stemDirectionOf;

      // ✅ Use SLURRENDERER PROFISSIONAL to the invés of the GroupRenderer
      if (shaped != null) {
        // Drawn where shaped curves would be drawn, so the output is the
        // same, element scopes included.
        _shapedCurves = shaped;
        if (!deferCurves) renderDeferredCurves(canvas);
        return;
      }
      final slurElements = SlurRenderer.inReadingOrder(
        _withTupletContents(elements, tupletContents),
      );
      final tieGroups = groupRenderer.identifyTieGroups(slurElements);
      final slurGroups = groupRenderer.identifySlurGroups(slurElements);

      _deferredCurves = (
        elements: slurElements,
        tieGroups: tieGroups,
        slurGroups: slurGroups,
        clef: currentClef!,
      );
      _ownInk = obstacles.length;
      if (!deferCurves) {
        renderDeferredCurves(canvas);
      }
    }
  }

  /// Ties and slurs of the last [renderStaff] call still to be drawn.
  ({
    List<PositionedElement> elements,
    Map<int, List<int>> tieGroups,
    Map<int, List<int>> slurGroups,
    Clef clef,
  })?
  _deferredCurves;

  /// Number of boxes of this staff's own notes in its ink map.
  int _ownInk = 0;

  /// Draws the ties and slurs that `renderStaff(deferCurves: true)` held
  /// back. The notes of [neighbours] (the staves above and below, each with
  /// how far below this staff it is drawn) join this staff's ink as soft
  /// marks: a slur whose arch would reach into the next staff is made
  /// flatter when the notes under it allow, but never climbs over that
  /// staff's notes.
  /// Where this staff's slurs, ties and beams went, apart from the rest of its
  /// ink: a hairpin may enclose a stem but should not be crossed by a long
  /// stroke, so the placer weighs these against a hairpin's whole wedge. Set
  /// while [collectStaff] collects marks.
  core.InkProfile? _strokeInk;

  /// Adds the band [group]'s beams cover (not their stems) to [_strokeInk].
  void _recordBeamStroke(AdvancedBeamGroup group) {
    final strokes = _strokeInk;
    if (strokes == null) return;
    var levels = 1;
    for (final segment in group.beamSegments) {
      if (segment.level > levels) levels = segment.level;
    }
    final depth =
        beamRenderer.beamThickness +
        (levels - 1) * (beamRenderer.beamThickness + beamRenderer.beamGap);
    final up = group.stemDirection.name == 'up';
    final step = coordinates.staffSpace / 4;
    for (var x = group.leftX; x < group.rightX; x += step) {
      final right = math.min(x + step, group.rightX);
      final y0 = group.interpolateBeamY(x), y1 = group.interpolateBeamY(right);
      final outer = up ? math.min(y0, y1) : math.max(y0, y1);
      final inner = up ? math.max(y0, y1) + depth : math.min(y0, y1) - depth;
      strokes.addLTRB(x, math.min(outer, inner), right, math.max(outer, inner));
    }
  }

  void renderDeferredCurves(
    Canvas canvas, {
    List<(StaffRenderer, double)> neighbours = const [],
  }) {
    final curveInk = _strokeInk;
    if (curveInk != null) {
      canvas = InkTrackingCanvas(
        inner: canvas,
        metadata: metadata,
        profile: curveInk,
        resolution: coordinates.staffSpace / 4,
      );
    }
    final shapedCurves = _shapedCurves;
    if (shapedCurves != null) {
      _shapedCurves = null;
      slurRenderer.drawRecordedCurves(
        canvas,
        shapedCurves,
        slurColor: theme.slurColor ?? theme.noteheadColor,
        tieColor: theme.tieColor ?? theme.noteheadColor,
      );
      return;
    }
    final pending = _deferredCurves;
    if (pending == null) return;
    _deferredCurves = null;
    final cache = _curveCache;
    final log = cache == null ? null : <(CubicBezierCurve, bool)>[];
    slurRenderer.drawLog = log;
    final ink = slurRenderer.obstacles;
    if (ink != null) {
      for (final (other, dy) in neighbours) {
        final theirs = other.slurRenderer.obstacles;
        if (theirs == null) continue;
        var i = 0;
        for (final box in theirs.boxes) {
          if (i++ >= other._ownInk) break;
          ink.add(
            InkBox(
              box.left,
              box.top + dy,
              box.right,
              box.bottom + dy,
              kind: InkBoxKind.soft,
            ),
          );
        }
      }
    }

    slurRenderer.renderTies(
      canvas: canvas,
      tieGroups: pending.tieGroups,
      positions: pending.elements,
      currentClef: pending.clef,
      color: theme.tieColor ?? theme.noteheadColor,
    );

    slurRenderer.renderSlurs(
      canvas: canvas,
      slurGroups: pending.slurGroups,
      positions: pending.elements,
      currentClef: pending.clef,
      color: theme.slurColor ?? theme.noteheadColor,
    );
    slurRenderer.drawLog = null;
    if (cache != null) cache.curves = log;
  }

  StaffCurveCache? _curveCache;

  /// Curves from [StaffCurveCache] waiting to be drawn by
  /// [renderDeferredCurves].
  List<(CubicBezierCurve, bool)>? _shapedCurves;

  /// [elements] with every tuplet followed by the notes and chords it drew,
  /// at the positions it drew them, so a slur or tie that starts or ends
  /// inside a tuplet finds its note (a tuplet's notes are not elements of the
  /// staff's list). The tuplet itself stays, so indices of other elements
  /// keep their order.
  List<PositionedElement> _withTupletContents(
    List<PositionedElement> elements,
    Map<PositionedElement, List<(MusicalElement, Offset)>> tupletContents,
  ) {
    if (tupletContents.values.every((drawn) => drawn.isEmpty)) {
      return elements;
    }
    final out = <PositionedElement>[];
    for (final positioned in elements) {
      out.add(positioned);
      final drawn = tupletContents[positioned];
      if (drawn == null || drawn.isEmpty) continue;
      final chordNotes = Set<Note>.identity()
        ..addAll([
          for (final (element, _) in drawn)
            if (element is Chord) ...element.notes,
        ]);
      for (final (element, position) in drawn) {
        if (element is Note && chordNotes.contains(element)) continue;
        out.add(
          PositionedElement(
            element,
            position,
            system: positioned.system,
            voiceNumber: positioned.voiceNumber,
            onset: positioned.onset,
            measureIndex: positioned.measureIndex,
            staffBaselineY: positioned.staffBaselineY,
            stemDirection: _stemDirections?[element],
          ),
        );
      }
    }
    return out;
  }

  /// Post-layout pass (#14): draws the connecting hyphen CENTERED between
  /// consecutive syllables of a hyphenated word, instead of gluing it to the
  /// syllable text. Operates per verse line, within a single system (this method
  /// only sees the current system's elements).
  void _renderLyricHyphens(Canvas canvas, List<PositionedElement> elements) {
    final lyricNotes = <({Note note, double x})>[];
    for (final pe in elements) {
      final el = pe.element;
      if (el is Note && el.syllables != null && el.syllables!.isNotEmpty) {
        lyricNotes.add((note: el, x: pe.position.dx));
      }
    }
    if (lyricNotes.length < 2) return;

    final fontSize = coordinates.staffSpace * 0.85;
    final lineHeight = fontSize * 1.3;
    // The same measured lyric line `NoteRenderer` drew the syllables on, so the
    // hyphens and melisma lines cannot land somewhere else. This was three
    // copies of one fixed offset; it is one function now, and it measures.
    final firstLineY = LyricLayout.firstLineY(
      elements: elements,
      system: elements.isEmpty ? 0 : elements.first.system,
      staffBaselineY: coordinates.staffBaseline.dy,
      staffSpace: coordinates.staffSpace,
    );
    final color = theme.noteheadColor.withValues(alpha: 0.85);

    TextStyle styleFor(bool italic) {
      final base = theme.lyricTextStyle ?? const TextStyle();
      return base.copyWith(
        fontSize: base.fontSize ?? fontSize,
        color: base.color ?? color,
        fontStyle: italic
            ? FontStyle.italic
            : (base.fontStyle ?? FontStyle.normal),
        height: 1.0,
      );
    }

    double measure(String text, bool italic) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: styleFor(italic).withMusicTextFallback(),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      return tp.width;
    }

    for (int verse = 0; verse < 32; verse++) {
      var anyAtVerse = false;
      ({Note note, double x})? prev;
      for (final ln in lyricNotes) {
        final syls = ln.note.syllables!;
        if (verse >= syls.length) continue;
        anyAtVerse = true;
        final syl = syls[verse];
        if (prev != null) {
          final prevSyl = prev.note.syllables![verse];
          if (prevSyl.type == SyllableType.initial ||
              prevSyl.type == SyllableType.middle) {
            final prevRight =
                prev.x + measure(prevSyl.text, prevSyl.italic) / 2;
            final curLeft = ln.x - measure(syl.text, syl.italic) / 2;
            final midX = (prevRight + curLeft) / 2;
            final lyricY = firstLineY + verse * lineHeight;
            final hp = TextPainter(
              text: TextSpan(
                text: '-',
                style: styleFor(prevSyl.italic).withMusicTextFallback(),
              ),
              textDirection: TextDirection.ltr,
            )..layout();
            paintTextPainter(
              canvas,
              hp,
              Offset(midX - hp.width / 2, lyricY - hp.height / 2),
            );
          }
        }
        prev = ln;
      }
      if (!anyAtVerse) break;
    }
  }

  /// Post-layout pass (#13): draws melisma extension lines. A single/terminal
  /// syllable (end of a word) sung over subsequent note(s) that carry no
  /// syllable extends a horizontal line from the syllable to the last melisma
  /// note. The melisma ends at the next syllable, a rest, or the system end.
  void _renderMelismaLines(Canvas canvas, List<PositionedElement> elements) {
    var maxVerses = 0;
    for (final pe in elements) {
      final el = pe.element;
      if (el is Note && el.syllables != null) {
        if (el.syllables!.length > maxVerses) maxVerses = el.syllables!.length;
      }
    }
    if (maxVerses == 0) return;

    final fontSize = coordinates.staffSpace * 0.85;
    final lineHeight = fontSize * 1.3;
    // The same measured lyric line `NoteRenderer` drew the syllables on, so the
    // hyphens and melisma lines cannot land somewhere else. This was three
    // copies of one fixed offset; it is one function now, and it measures.
    final firstLineY = LyricLayout.firstLineY(
      elements: elements,
      system: elements.isEmpty ? 0 : elements.first.system,
      staffBaselineY: coordinates.staffBaseline.dy,
      staffSpace: coordinates.staffSpace,
    );
    final color = theme.noteheadColor.withValues(alpha: 0.85);
    final noteHalfWidth =
        ((metadata.getGlyphInfo('noteheadBlack')?.boundingBox?.width ?? 1.18) *
            coordinates.staffSpace) *
        0.5;

    double measure(String text, bool italic) {
      final base = theme.lyricTextStyle ?? const TextStyle();
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: base
              .copyWith(
                fontSize: base.fontSize ?? fontSize,
                fontStyle: italic
                    ? FontStyle.italic
                    : (base.fontStyle ?? FontStyle.normal),
              )
              .withMusicTextFallback(),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      return tp.width;
    }

    for (int verse = 0; verse < maxVerses; verse++) {
      double? startX; // right edge of the held syllable text
      double? endX; // right edge of the last melisma note
      final y = firstLineY + verse * lineHeight + fontSize * 0.28;

      void flush() {
        if (startX != null &&
            endX != null &&
            endX! - startX! > coordinates.staffSpace * 0.6) {
          final paint = Paint()
            ..color = color
            ..strokeWidth = coordinates.staffSpace * 0.1
            ..strokeCap = StrokeCap.round
            ..style = PaintingStyle.stroke;
          canvas.drawLine(Offset(startX!, y), Offset(endX!, y), paint);
        }
        startX = null;
        endX = null;
      }

      for (final pe in elements) {
        final el = pe.element;
        if (el is Note) {
          final syls = el.syllables;
          final hasSyl =
              syls != null &&
              verse < syls.length &&
              syls[verse].text.isNotEmpty;
          if (hasSyl) {
            flush();
            final syl = syls[verse];
            if (syl.type == SyllableType.single ||
                syl.type == SyllableType.terminal) {
              startX =
                  pe.position.dx +
                  measure(syl.text, syl.italic) / 2 +
                  coordinates.staffSpace * 0.35;
              endX = null;
            }
          } else if (startX != null) {
            endX = pe.position.dx + noteHalfWidth;
          }
        } else if (el is Rest) {
          flush();
        }
      }
      flush();
    }
  }

  void _renderLineOrnaments(Canvas canvas, List<PositionedElement> elements) {
    final linePaint = Paint()
      ..color = theme.ornamentColor ?? theme.noteheadColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = coordinates.staffSpace * 0.12
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final noteheadInfo = metadata.getGlyphInfo('noteheadBlack');
    final bbox = noteheadInfo?.boundingBox;
    final noteheadHalfWidth =
        ((bbox?.width ?? 1.18) * coordinates.staffSpace) * 0.5;
    final noteheadHalfHeight =
        ((bbox?.height ?? 1.0) * coordinates.staffSpace) * 0.5;
    final noteheadCenterX =
        ((bbox?.centerX ?? ((bbox?.width ?? 1.18) * 0.5)) *
        coordinates.staffSpace);
    final noteheadCenterY = (bbox?.centerY ?? 0.0) * coordinates.staffSpace;

    for (int i = 0; i < elements.length; i++) {
      final current = elements[i];
      if (current.element is! Note) continue;

      final note = current.element as Note;
      final lineOrnament = note.ornaments.where((ornament) {
        return ornament.type == OrnamentType.glissando ||
            ornament.type == OrnamentType.portamento ||
            ornament.type == OrnamentType.slide;
      }).firstOrNull;
      if (lineOrnament == null) continue;

      final next = _findNextNote(elements, i, current.system);
      if (next == null) continue;

      final currentCenter = _resolveRenderedNoteCenter(
        current,
        noteheadCenterX,
        noteheadCenterY,
      );
      final nextCenter = _resolveRenderedNoteCenter(
        next,
        noteheadCenterX,
        noteheadCenterY,
      );
      final start = _ellipseBoundaryToward(
        currentCenter,
        nextCenter,
        noteheadHalfWidth,
        noteheadHalfHeight,
      );
      final end = _ellipseBoundaryToward(
        nextCenter,
        currentCenter,
        noteheadHalfWidth,
        noteheadHalfHeight,
      );
      final startX = start.dx;
      final endX = end.dx;
      if (endX <= startX) continue;
      final startY = start.dy;
      final endY = end.dy;

      if (lineOrnament.type == OrnamentType.glissando) {
        final path = newPath()
          ..moveTo(startX, startY)
          ..lineTo(endX, endY);
        canvas.drawPath(path, linePaint);
      } else {
        final path = newPath()..moveTo(startX, startY);
        final segments =
            (((endX - startX) / coordinates.staffSpace).round() * 3).clamp(
              8,
              36,
            );
        final amplitude = coordinates.staffSpace * 0.18;
        for (int s = 1; s <= segments; s++) {
          final t = s / segments;
          final x = startX + ((endX - startX) * t);
          final yLinear = startY + ((endY - startY) * t);
          final yWave = yLinear + ((s.isEven ? -1 : 1) * amplitude);
          path.lineTo(x, yWave);
        }
        canvas.drawPath(path, linePaint);
      }

      if (lineOrnament.type == OrnamentType.glissando) {
        final labelStyle =
            theme.textStyle?.copyWith(
              fontSize: coordinates.staffSpace * 0.62,
              fontStyle: FontStyle.italic,
              color: theme.ornamentColor ?? theme.noteheadColor,
            ) ??
            TextStyle(
              fontSize: coordinates.staffSpace * 0.62,
              fontStyle: FontStyle.italic,
              color: theme.ornamentColor ?? theme.noteheadColor,
            );
        final label = TextPainter(
          text: TextSpan(
            text: 'gliss.',
            style: labelStyle.withMusicTextFallback(),
          ),
          textDirection: TextDirection.ltr,
        )..layout();

        final midX = (startX + endX) / 2;
        final midY = (startY + endY) / 2;
        final angle = math.atan2(endY - startY, endX - startX);
        canvas.save();
        canvas.translate(midX, midY - (coordinates.staffSpace * 0.28));
        canvas.rotate(angle);
        paintTextPainter(
          canvas,
          label,
          Offset(-(label.width * 0.5), -label.height),
        );
        canvas.restore();
      }
    }
  }

  /// Records the bracket displacement for every note nested inside [tuplet]
  /// (recursively), so the later beam/tie/slur passes — which only ever see the
  /// tuplet as one opaque positioned element — can still look each inner note up
  /// in [_noteOctaveShifts].
  void _recordTupletOctaveShifts(Tuplet tuplet, int extraOctaveShift) {
    for (final inner in tuplet.elements) {
      if (inner is Note) {
        // putIfAbsent, never `=`: the layout engine already registered these in
        // `_registerTupletNotes` and its answer wins.
        _noteOctaveShifts.putIfAbsent(inner, () => extraOctaveShift);
      } else if (inner is Chord) {
        for (final note in inner.notes) {
          _noteOctaveShifts.putIfAbsent(note, () => extraOctaveShift);
        }
      } else if (inner is Tuplet) {
        _recordTupletOctaveShifts(inner, extraOctaveShift);
      }
    }
  }

  /// Bracket displacement the layout engine gave the first note nested anywhere
  /// inside [tuplet], or null when the engine registered none of them.
  int? _tupletOctaveShift(Tuplet tuplet) {
    for (final inner in tuplet.elements) {
      if (inner is Note) {
        final shift = _noteOctaveShifts[inner];
        if (shift != null) return shift;
      } else if (inner is Chord) {
        for (final note in inner.notes) {
          final shift = _noteOctaveShifts[note];
          if (shift != null) return shift;
        }
      } else if (inner is Tuplet) {
        final shift = _tupletOctaveShift(inner);
        if (shift != null) return shift;
      }
    }
    return null;
  }

  Offset _resolveRenderedNoteCenter(
    PositionedElement positioned,
    double noteheadCenterX,
    double noteheadCenterY,
  ) {
    final element = positioned.element;
    if (element is! Note) {
      return positioned.position;
    }

    final clef = _noteClefs[element] ?? currentClef;
    if (clef == null) {
      return Offset(
        positioned.position.dx + noteheadCenterX,
        positioned.position.dy + noteheadCenterY,
      );
    }

    final staffPosition = StaffPositionCalculator.calculate(
      element.pitch,
      clef,
      extraOctaveShift: _noteOctaveShifts[element] ?? 0,
    );
    final renderedY = StaffPositionCalculator.toPixelY(
      staffPosition,
      coordinates.staffSpace,
      coordinates.staffBaseline.dy,
    );

    return Offset(
      positioned.position.dx + noteheadCenterX,
      renderedY + noteheadCenterY,
    );
  }

  Offset _ellipseBoundaryToward(
    Offset center,
    Offset target,
    double halfWidth,
    double halfHeight,
  ) {
    final dx = target.dx - center.dx;
    final dy = target.dy - center.dy;
    if (dx.abs() < 0.0001 && dy.abs() < 0.0001) {
      return center;
    }

    final divisor = math.sqrt(
      ((dx * dx) / (halfWidth * halfWidth)) +
          ((dy * dy) / (halfHeight * halfHeight)),
    );
    final scale = divisor == 0 ? 0.0 : 1 / divisor;
    return Offset(center.dx + (dx * scale), center.dy + (dy * scale));
  }

  PositionedElement? _findNextNote(
    List<PositionedElement> elements,
    int fromIndex,
    int system,
  ) {
    for (int i = fromIndex + 1; i < elements.length; i++) {
      final candidate = elements[i];
      if (candidate.system != system) continue;
      if (candidate.element is Note) return candidate;
    }
    return null;
  }

  /// Desenha staff lines By System
  /// Each system tem their lines ending na última barline daquele system
  /// Draws the measure number above the first measure of each system.
  ///
  /// `Measure.number` (MEI `<measure @n>`) has existed in the model since 2.x
  /// but nothing ever rendered it — a professional score without bar numbers is
  /// unusable for rehearsal. Convention (Gould): number at the start of every
  /// system, above the staff, left-aligned on the first element; bar 1 is not
  /// numbered.
  void _renderMeasureNumbers(
    Canvas canvas,
    List<PositionedElement> elements,
    Map<int, int> measureNumbers,
  ) {
    if (elements.isEmpty) return;

    // First positioned element of each (system, measure) pair.
    final firstOfSystem = <int, PositionedElement>{};
    for (final pe in elements) {
      if (pe.measureIndex < 0) continue;
      final current = firstOfSystem[pe.system];
      if (current == null ||
          pe.measureIndex < current.measureIndex ||
          (pe.measureIndex == current.measureIndex &&
              pe.position.dx < current.position.dx)) {
        firstOfSystem[pe.system] = pe;
      }
    }

    // Merge, do not replace: a theme that only supplies a font family must not
    // lose the staff-derived size and colour.
    final base = TextStyle(
      fontSize: coordinates.staffSpace * 0.9,
      color: theme.textColor ?? theme.staffLineColor,
      fontWeight: FontWeight.w500,
    );
    final override = theme.measureNumberTextStyle;
    final style = override == null ? base : base.merge(override);

    for (final entry in firstOfSystem.entries) {
      final pe = entry.value;
      final number = measureNumbers[pe.measureIndex];
      if (number == null || number <= 1) continue;

      final painter = TextPainter(
        text: TextSpan(text: '$number', style: style.withMusicTextFallback()),
        textDirection: TextDirection.ltr,
      )..layout();

      // Staff top line sits 2 staff spaces above the system baseline.
      // (Never use pe.position.dy: for a Note that is the NOTEHEAD's y.)
      final staffTopY =
          coordinates.staffBaseline.dy - 2 * coordinates.staffSpace;
      paintTextPainter(
        canvas,
        painter,
        Offset(
          pe.position.dx,
          staffTopY - coordinates.staffSpace * 1.4 - painter.height,
        ),
      );
    }
  }

  void _drawStaffLinesBySystem(
    Canvas canvas,
    List<PositionedElement> elements,
  ) {
    if (elements.isEmpty) return;

    // Agrupar elementos by system and Calculate limites
    final systemBounds = <int, ({double startX, double endX, double y})>{};
    final lastBarlineType =
        <int, BarlineType>{}; // Tipo da última barra de cada sistema

    final lastBarlineX = <int, double>{};

    for (final positioned in elements) {
      final system = positioned.system;
      final x = positioned.position.dx;
      final y = positioned.position.dy;

      if (!systemBounds.containsKey(system)) {
        systemBounds[system] = (startX: x, endX: x, y: y);
      } else {
        final current = systemBounds[system]!;
        systemBounds[system] = (
          startX: current.startX < x ? current.startX : x,
          endX: current.endX > x ? current.endX : x,
          y: current.y,
        );
      }

      // Guardar o type of the última barline de each system
      if (positioned.element is Barline) {
        lastBarlineType[system] = (positioned.element as Barline).type;
        lastBarlineX[system] = positioned.position.dx;
      }
    }

    final paint = Paint()
      ..color = theme.staffLineColor
      ..strokeWidth = staffLineThickness
      ..style = PaintingStyle.stroke;
    final thinBarlineThickness =
        metadata.getEngravingDefault('thinBarlineThickness', 0.16) *
        coordinates.staffSpace;
    final thickBarlineThickness =
        metadata.getEngravingDefault('thickBarlineThickness', 0.5) *
        coordinates.staffSpace;

    // Desenhar lines for each system separadamente
    for (final entry in systemBounds.entries) {
      final systemNumber = entry.key;
      final bounds = entry.value;
      final barlineType = lastBarlineType[systemNumber];

      // Use margin baseada no Type DE BARRA, not na position of the system
      // Final barline (BarlineType.final_) Uses finalBarlineMargin
      // Other barras use systemEndMargin
      final barlineX = lastBarlineX[systemNumber];
      final contentEndX = bounds.endX + (coordinates.staffSpace * 0.8);
      final barlineEndX = (barlineType != null && barlineX != null)
          ? barlineX +
                _barlineGlyphWidth(
                  barlineType,
                  thinBarlineThickness,
                  thickBarlineThickness,
                )
          : contentEndX;
      // A system that ENDS on its barline stops there. Padding the content
      // edge by 0.8 spaces was only hidden by a final barline's width: a
      // wrapped system ending on a single barline had its lines run past it.
      final endsOnBarline = barlineX != null && barlineX >= bounds.endX - 0.5;
      final endX = endsOnBarline
          ? barlineEndX
          : math.max(contentEndX, barlineEndX);

      // Desenhar as 5 staff lines for this system
      // ✅ CORREÇÃO: Use coordinates.getStaffLineY() diretamente, that already tem
      // a Y position correct for this system (baseada in staffBaseline.dy).
      // Not Use bounds.y pois can be a Y position de a note (pitch-based)
      // and not o centre of the staff.
      for (int line = 1; line <= 5; line++) {
        final lineY = coordinates.getStaffLineY(line);

        canvas.drawLine(
          Offset(coordinates.staffBaseline.dx, lineY),
          Offset(endX, lineY),
          paint,
        );
      }
    }
  }

  /// How far a hairpin with no explicit length should reach, or null.
  ///
  /// A hairpin spans to the next dynamic or the barline in the same system
  /// (Behind Bars), leaving a small gap before it.
  ///
  /// This used to live inline in the branch that draws a STANDALONE `Dynamic`,
  /// which meant a hairpin attached to a note — `Note(dynamicElement: ...)`,
  /// the form every example in this package uses — never got a musical span at
  /// all. It fell through to `staffSpace * 6`, a fixed stub with no
  /// relationship to the music, which is why the crescendo and diminuendo on
  /// the dynamics page sat bunched at the left of their bars instead of
  /// reaching across them.
  double? _hairpinSpan(
    Dynamic dynamic, {
    required double fromX,
    required int index,
    required int system,
    required List<PositionedElement> allElements,
  }) {
    if (!dynamic.isHairpin || dynamic.length != null) return null;

    double? stopX;
    var stopIsDynamic = false;
    for (int j = index + 1; j < allElements.length; j++) {
      final pe = allElements[j];
      if (pe.system != system) break;
      final other = pe.element;
      // A note carrying its own dynamic stops the hairpin just as a standalone
      // one does — otherwise a crescendo would run straight through the mark
      // that is supposed to end it.
      if (other is Dynamic || (other is Note && other.dynamicElement != null)) {
        stopX = pe.position.dx;
        stopIsDynamic = true;
        break;
      }
      if (other is Barline) {
        stopX = pe.position.dx;
        break;
      }
    }
    if (stopX == null) return null;

    // The next dynamic letter is drawn centered on its X, so leave room for its
    // left half plus a margin; a barline only needs a small gap.
    final gap = stopIsDynamic
        ? coordinates.staffSpace * 1.4
        : coordinates.staffSpace * 0.5;
    final span = stopX - fromX - gap;
    return span >= coordinates.staffSpace * 2 ? span : null;
  }

  void _renderElement(
    Canvas canvas,
    PositionedElement positioned,
    List<PositionedElement> allElements,
    int index, {
    required bool renderBarlines,
  }) {
    final rec = DisplayListCanvas.of(canvas);
    if (rec == null) {
      _renderElementBody(
        canvas,
        positioned,
        allElements,
        index,
        renderBarlines: renderBarlines,
      );
      return;
    }
    final element = positioned.element;
    final marks = DeferredMarks.current;
    if (marks != null &&
        marks.collects(canvas) &&
        (element is Dynamic ||
            element is MusicText ||
            element is TempoMark ||
            (element is RepeatMark &&
                symbolAndTextRenderer.repeatMarkFloats(element)))) {
      // The mark is painted later, by `DeferredMarks`, inside this scope.
      marks.elementScope = (
        kind: notemusElementKind(element),
        source: element,
        data: {
          'system': '${positioned.system}',
          if (positioned.measureIndex >= 0)
            'measure': '${positioned.measureIndex + 1}',
          'onset': '${positioned.onset}',
          if (positioned.voiceNumber != null)
            'voice': '${positioned.voiceNumber}',
          ...notemusElementData(element),
        },
      );
      try {
        _renderElementBody(
          canvas,
          positioned,
          allElements,
          index,
          renderBarlines: renderBarlines,
        );
      } finally {
        marks.elementScope = null;
      }
      return;
    }
    rec.beginElement(
      notemusElementKind(element),
      source: element,
      data: {
        'system': '${positioned.system}',
        if (positioned.measureIndex >= 0)
          'measure': '${positioned.measureIndex + 1}',
        'onset': '${positioned.onset}',
        if (positioned.voiceNumber != null)
          'voice': '${positioned.voiceNumber}',
        ...notemusElementData(element),
      },
    );
    try {
      _renderElementBody(
        canvas,
        positioned,
        allElements,
        index,
        renderBarlines: renderBarlines,
      );
    } finally {
      rec.endElement();
    }
  }

  /// Where a chord symbol starts: over the note it is written before, or,
  /// when it has an [ChordSymbol.offset] in the bar, at that moment of the
  /// bar, between the notes around it in proportion to time (a chord change
  /// in the middle of a whole note).
  double _chordSymbolX(
    ChordSymbol symbol,
    PositionedElement positioned,
    List<PositionedElement> allElements,
    int index,
  ) {
    final offset = symbol.offset;
    final measure = positioned.measureIndex;
    if (offset == null || measure < 0) return positioned.position.dx;
    // Never over the symbol before it in the bar: a chord change inside a
    // note starts after the symbol at the note's onset ends.
    var floor = double.negativeInfinity;
    for (var i = index - 1; i >= 0; i--) {
      final pe = allElements[i];
      if (pe.measureIndex != measure || pe.system != positioned.system) break;
      final e = pe.element;
      if (e is ChordSymbol && e.offset == null && e.visible) {
        floor =
            pe.position.dx +
            chordSymbolRenderer.widthOf(e) +
            coordinates.staffSpace * 0.8;
        break;
      }
    }
    final x = _chordSymbolTimeX(positioned, allElements, offset);
    return x < floor ? floor : x;
  }

  double _chordSymbolTimeX(
    PositionedElement positioned,
    List<PositionedElement> allElements,
    double offset,
  ) {
    final measure = positioned.measureIndex;
    var start = double.infinity;
    final events = <(double, double)>[];
    double? end;
    for (final pe in allElements) {
      if (pe.system != positioned.system) continue;
      if (pe.measureIndex == measure) {
        if (pe.onset < start) start = pe.onset;
        final e = pe.element;
        if (e is Note || e is Chord || e is Rest || e is Tuplet) {
          events.add((pe.onset, pe.position.dx));
        }
      } else if (pe.measureIndex > measure && end == null) {
        end = pe.position.dx;
      }
    }
    if (events.isEmpty || !start.isFinite) return positioned.position.dx;
    events.sort((a, b) => a.$1.compareTo(b.$1));
    final target = start + offset;
    (double, double)? before;
    (double, double)? after;
    for (final e in events) {
      if (e.$1 <= target + 1e-9) {
        before = e;
      } else {
        after ??= e;
      }
    }
    if (before == null) return events.first.$2;
    if ((before.$1 - target).abs() < 1e-9) return before.$2;
    if (after == null) {
      // After the last note of the bar: towards the barline.
      final right = end ?? (before.$2 + coordinates.staffSpace * 4);
      final last = events.last;
      final barEnd = start + _measureLengthGuess(allElements, measure, start);
      if (barEnd <= last.$1) return before.$2;
      final t = ((target - last.$1) / (barEnd - last.$1)).clamp(0.0, 1.0);
      return last.$2 + (right - coordinates.staffSpace - last.$2) * t;
    }
    final t = (target - before.$1) / (after.$1 - before.$1);
    return before.$2 + (after.$2 - before.$2) * t;
  }

  /// The length of bar [measure] in whole notes, from the onset its next
  /// bar starts at (or the end of its last event).
  double _measureLengthGuess(
    List<PositionedElement> allElements,
    int measure,
    double start,
  ) {
    var next = double.infinity;
    var lastEnd = start;
    for (final pe in allElements) {
      if (pe.measureIndex > measure && pe.onset < next) next = pe.onset;
      if (pe.measureIndex == measure) {
        final e = pe.element;
        final d = e is Note
            ? e.duration.realValue
            : e is Chord
            ? e.duration.realValue
            : e is Rest
            ? e.duration.realValue
            : 0.0;
        if (pe.onset + d > lastEnd) lastEnd = pe.onset + d;
      }
    }
    return (next.isFinite ? next : lastEnd) - start;
  }

  void _renderElementBody(
    Canvas canvas,
    PositionedElement positioned,
    List<PositionedElement> allElements,
    int index, {
    required bool renderBarlines,
  }) {
    final element = positioned.element;
    final basePosition = positioned.position;

    // A bracket takes effect at the musical INSTANT the author put it at and
    // applies to every voice of the staff from there on, so it is resolved
    // against the timeline by (measure, onset) — not by this list's order,
    // which puts all of voice 1 before all of voice 2.
    final trackedOctaveShift = _octaveSpan.shiftAt(
      measureIndex: positioned.measureIndex,
      onset: positioned.onset,
    );
    final extraOctaveShift = switch (element) {
      Note() => _noteOctaveShifts[element] ?? trackedOctaveShift,
      Chord(notes: final ns) when ns.isNotEmpty =>
        _noteOctaveShifts[ns.first] ?? trackedOctaveShift,
      Tuplet() => _tupletOctaveShift(element) ?? trackedOctaveShift,
      _ => trackedOctaveShift,
    };

    if (element is Clef) {
      currentClef = element;
      // A clef appearing after musical content in the same system is a change,
      // drawn at cue size (~72%, Behind Bars/Verovio); the opening or restated
      // clef at a system start stays full size.
      var isCueClef = false;
      for (int j = index - 1; j >= 0; j--) {
        final prev = allElements[j];
        if (prev.system != positioned.system) break;
        if (prev.element is Note ||
            prev.element is Rest ||
            prev.element is Chord) {
          isCueClef = true;
          break;
        }
      }
      barElementRenderer.renderClef(
        canvas,
        element,
        basePosition,
        sizeFactor: isCueClef ? 0.72 : 1.0,
      );
    } else if (element is KeySignature && currentClef != null) {
      barElementRenderer.renderKeySignature(
        canvas,
        element,
        currentClef!,
        basePosition,
      );
    } else if (element is TimeSignature) {
      barElementRenderer.renderTimeSignature(canvas, element, basePosition);
    } else if (element is Note && currentClef != null) {
      _noteClefs[element] = currentClef!;
      _noteOctaveShifts[element] = extraOctaveShift;
      // Cross-staff notes are drawn (notehead + stem + beam) by the grand-staff
      // pass on the target staff, so skip them here.
      if (_skipNotes.contains(element)) return;
      // `NoteRenderer` suppresses stem + flag for a beamed note by testing
      // `note.beam == null`. The engine no longer writes its answer there
      // (M-26), so the suppression is decided HERE, off the resolved value, and
      // handed over as `renderOnlyNotehead`. `!renderOnlyNotehead &&
      // note.beam == null` and `!(onlyNotehead || beam != null)` are the same
      // predicate, so this moves no ink.
      final onlyNotehead =
          _notesInAdvancedBeams.contains(element) || _beamOf(element) != null;
      // The lyric line belongs to the SYSTEM, not to the note: it has to clear
      // the lowest notehead in the system and sit at one height across it.
      noteRenderer.lyricFirstLineY = LyricLayout.firstLineY(
        elements: allElements,
        system: positioned.system,
        staffBaselineY: coordinates.staffBaseline.dy,
        staffSpace: coordinates.staffSpace,
      );
      noteRenderer.render(
        canvas,
        element,
        basePosition,
        currentClef!,
        dynamicLengthOverride: element.dynamicElement == null
            ? null
            : _hairpinSpan(
                element.dynamicElement!,
                fromX: basePosition.dx,
                index: index,
                system: positioned.system,
                allElements: allElements,
              ),
        renderOnlyNotehead: onlyNotehead,
        voiceNumber: positioned.voiceNumber,
        accidentalDisplay:
            _accidentalDecisions[element] ?? AccidentalDisplay.show,
        extraOctaveShift: extraOctaveShift,
      );
    } else if (element is Rest) {
      restRenderer.render(
        canvas,
        element,
        basePosition,
        voiceNumber: positioned.voiceNumber,
        staffPosition: _restStaffPositions?[element],
      );
    } else if (element is Barline) {
      if (renderBarlines) {
        barlineRenderer.render(canvas, element, basePosition);
      }
    } else if (element is Chord && currentClef != null) {
      for (final note in element.notes) {
        _noteClefs[note] = currentClef!;
      }
      for (final note in element.notes) {
        _noteOctaveShifts[note] = extraOctaveShift;
      }
      chordRenderer.render(
        canvas,
        element,
        basePosition,
        currentClef!,
        voiceNumber: positioned.voiceNumber,
        accidentalDecisions: _accidentalDecisions,
        extraOctaveShift: extraOctaveShift,
        // A beamed chord's stem runs to the beam, drawn by the beam pass.
        suppressStem:
            element.notes.isNotEmpty &&
            _beamedChordKeys.contains(BeamGrouper.chordBeamKey(element)),
      );
    } else if (element is Tuplet && currentClef != null) {
      _recordTupletOctaveShifts(element, extraOctaveShift);
      tupletRenderer.render(
        canvas,
        element,
        basePosition,
        currentClef!,
        extraOctaveShift: extraOctaveShift,
        // M-11: without these the tuplet drew every inner note with the
        // default `AccidentalDisplay.show`, so a triplet of three C#4 after a
        // C#4 in the same bar printed three sharps the resolver had decided to
        // hide — while the identical figure outside a tuplet was correct.
        accidentalDecisions: _accidentalDecisions,
        beamTypes: _tupletBeams,
        leftExtent: _elementLeftExtent,
        contextSmallestLeafSpaces: _tupletContextFloor?[element],
        slotWidths: _tupletSlotWidths,
      );
    } else if (element is RepeatMark) {
      symbolAndTextRenderer.renderRepeatMark(canvas, element, basePosition);
    } else if (element is Dynamic) {
      symbolAndTextRenderer.renderDynamic(
        canvas,
        element,
        basePosition,
        lengthOverride: _hairpinSpan(
          element,
          fromX: basePosition.dx,
          index: index,
          system: positioned.system,
          allElements: allElements,
        ),
      );
    } else if (element is ChordSymbol) {
      chordSymbolRenderer.render(
        canvas,
        element,
        _chordSymbolX(element, positioned, allElements, index),
      );
    } else if (element is MusicText) {
      symbolAndTextRenderer.renderMusicText(canvas, element, basePosition);
    } else if (element is TempoMark) {
      symbolAndTextRenderer.renderTempoMark(
        canvas,
        element,
        basePosition,
        levelOffset: (_aboveStaffLevels[element] ?? 0) * _aboveStaffLevelHeight,
      );
    } else if (element is Breath) {
      breathRenderer.render(canvas, element, basePosition);
    } else if (element is Caesura) {
      symbolAndTextRenderer.renderCaesura(canvas, element, basePosition);
    } else if (element is OctaveMark) {
      final desiredEndX =
          basePosition.dx +
          (element.length > 0 ? element.length : coordinates.staffSpace * 3);
      final endAnchorX =
          _findNextBarlineAnchorX(
            allElements,
            index,
            positioned.system,
            desiredEndX,
            side: _BarlineAnchorSide.left,
            minimumX: basePosition.dx,
          ) ??
          desiredEndX;
      final markEndX = endAnchorX > basePosition.dx ? endAnchorX : desiredEndX;

      // Encontrar Y more extremo das notes no span for avoid overlap with ledger lines
      final isAboveOctave =
          element.type == OctaveType.va8 ||
          element.type == OctaveType.va15 ||
          element.type == OctaveType.va22;
      double? referenceNoteY;
      for (final pe in allElements) {
        if (pe.element is Note &&
            pe.position.dx >= basePosition.dx &&
            pe.position.dx <= markEndX) {
          if (isAboveOctave) {
            if (referenceNoteY == null || pe.position.dy < referenceNoteY) {
              referenceNoteY = pe.position.dy;
            }
          } else {
            if (referenceNoteY == null || pe.position.dy > referenceNoteY) {
              referenceNoteY = pe.position.dy;
            }
          }
        }
      }

      symbolAndTextRenderer.renderOctaveMark(
        canvas,
        element,
        basePosition,
        startX: basePosition.dx,
        endX: markEndX,
        referenceNoteY: referenceNoteY,
      );
    } else if (element is VoltaBracket) {
      final startAnchorX =
          _findPreviousBarlineAnchorX(
            allElements,
            index,
            positioned.system,
            side: _BarlineAnchorSide.right,
          ) ??
          basePosition.dx;
      final desiredRightX =
          startAnchorX +
          (element.length > 0 ? element.length : coordinates.staffSpace * 4);
      final endAnchorX =
          _findNextBarlineAnchorX(
            allElements,
            index,
            positioned.system,
            desiredRightX,
            side: _BarlineAnchorSide.left,
            minimumX: startAnchorX,
          ) ??
          desiredRightX;

      symbolAndTextRenderer.renderVoltaBracket(
        canvas,
        element,
        basePosition,
        startX: startAnchorX,
        endX: endAnchorX > startAnchorX ? endAnchorX : desiredRightX,
      );
    }
  }

  double? _findPreviousBarlineAnchorX(
    List<PositionedElement> elements,
    int fromIndex,
    int system, {
    required _BarlineAnchorSide side,
  }) {
    for (int i = fromIndex - 1; i >= 0; i--) {
      final positioned = elements[i];
      if (positioned.system != system) continue;
      if (positioned.element is Barline) {
        return _barlineAnchorX(positioned, side: side);
      }
    }
    return null;
  }

  double? _findNextBarlineAnchorX(
    List<PositionedElement> elements,
    int fromIndex,
    int system,
    double desiredRightX, {
    required _BarlineAnchorSide side,
    double? minimumX,
  }) {
    final candidates = <double>[];
    for (int i = fromIndex + 1; i < elements.length; i++) {
      final positioned = elements[i];
      if (positioned.system != system) continue;
      if (positioned.element is Barline) {
        final anchorX = _barlineAnchorX(positioned, side: side);
        if (minimumX != null && anchorX <= minimumX + 0.01) continue;
        candidates.add(anchorX);
      }
    }

    if (candidates.isEmpty) {
      return null;
    }

    var best = candidates.first;
    var bestDistance = (best - desiredRightX).abs();
    for (int i = 1; i < candidates.length; i++) {
      final candidate = candidates[i];
      final distance = (candidate - desiredRightX).abs();
      if (distance < bestDistance) {
        best = candidate;
        bestDistance = distance;
      }
    }
    return best;
  }

  double _barlineAnchorX(
    PositionedElement positioned, {
    required _BarlineAnchorSide side,
  }) {
    final element = positioned.element;
    if (element is! Barline) return positioned.position.dx;

    final x = positioned.position.dx;
    final barline = element;
    final thin =
        metadata.getEngravingDefault('thinBarlineThickness', 0.16) *
        coordinates.staffSpace;
    final thick =
        metadata.getEngravingDefault('thickBarlineThickness', 0.5) *
        coordinates.staffSpace;
    final glyphWidth = _barlineGlyphWidth(barline.type, thin, thick);

    double leftCenter;
    double rightCenter;

    switch (barline.type) {
      case BarlineType.double:
      case BarlineType.lightLight:
        leftCenter = x + (thin * 0.5);
        rightCenter = x + glyphWidth - (thin * 0.5);
        break;
      case BarlineType.final_:
      case BarlineType.lightHeavy:
        leftCenter = x + (thin * 0.5);
        rightCenter = x + glyphWidth - (thick * 0.5);
        break;
      case BarlineType.heavyLight:
        leftCenter = x + (thick * 0.5);
        rightCenter = x + glyphWidth - (thin * 0.5);
        break;
      case BarlineType.heavyHeavy:
        leftCenter = x + (thick * 0.5);
        rightCenter = x + glyphWidth - (thick * 0.5);
        break;
      case BarlineType.repeatForward:
        leftCenter = x + (thin * 0.5);
        rightCenter = leftCenter + (thin * 1.8);
        break;
      case BarlineType.repeatBackward:
        rightCenter = x + glyphWidth - (thin * 0.5);
        leftCenter = rightCenter - (thin * 1.8);
        break;
      case BarlineType.repeatBoth:
        leftCenter = x + (thin * 0.5);
        rightCenter = x + glyphWidth - (thin * 0.5);
        break;
      case BarlineType.single:
      case BarlineType.dashed:
      case BarlineType.heavy:
      case BarlineType.tick:
      case BarlineType.short_:
      case BarlineType.none:
        leftCenter = x + (glyphWidth * 0.5);
        rightCenter = leftCenter;
        break;
    }

    return side == _BarlineAnchorSide.left ? leftCenter : rightCenter;
  }

  double _barlineGlyphWidth(BarlineType type, double thin, double thick) {
    final glyphName = _barlineGlyphName(type);
    if (glyphName != null) {
      final width = metadata.getGlyphWidth(glyphName) * coordinates.staffSpace;
      if (width > 0) return width;
    }

    switch (type) {
      case BarlineType.double:
      case BarlineType.lightLight:
        return (thin * 2) + (coordinates.staffSpace * 0.3);
      case BarlineType.final_:
      case BarlineType.lightHeavy:
      case BarlineType.heavyLight:
        return thin + thick + (coordinates.staffSpace * 0.3);
      case BarlineType.heavyHeavy:
        return (thick * 2) + (coordinates.staffSpace * 0.3);
      case BarlineType.repeatForward:
      case BarlineType.repeatBackward:
      case BarlineType.repeatBoth:
        return coordinates.staffSpace * 1.5;
      default:
        return thin;
    }
  }

  String? _barlineGlyphName(BarlineType type) {
    switch (type) {
      case BarlineType.single:
        return 'barlineSingle';
      case BarlineType.double:
      case BarlineType.lightLight:
        return 'barlineDouble';
      case BarlineType.final_:
      case BarlineType.lightHeavy:
        return 'barlineFinal';
      case BarlineType.repeatForward:
        return 'repeatLeft';
      case BarlineType.repeatBackward:
        return 'repeatRight';
      case BarlineType.repeatBoth:
        return 'repeatLeftRight';
      case BarlineType.dashed:
        return 'barlineDashed';
      case BarlineType.heavy:
        return 'barlineHeavy';
      case BarlineType.heavyHeavy:
        return 'barlineHeavyHeavy';
      case BarlineType.heavyLight:
        // Reverse-final (heavy then light) — used at section starts.
        return 'barlineReverseFinal';
      case BarlineType.tick:
        return 'barlineTick';
      case BarlineType.short_:
        return 'barlineShort';
      case BarlineType.none:
        return null;
    }
  }
}

enum _BarlineAnchorSide { left, right }

/// The ties and slurs one staff of one system drew, kept by the caller so
/// later paints draw them again without recording ink or shaping curves.
///
/// Shaping depends only on the layout and the font, never on colours, so a
/// painter keeps one per staff and system for as long as its layout lives.
class StaffCurveCache {
  /// `(curve, isSlur)` in drawing order; null until the first paint.
  List<(CubicBezierCurve, bool)>? curves;
}

/// The floating marks of one staff of one system, collected by
/// [StaffRenderer.collectStaff] and not yet placed.
class PendingStaffMarks {
  PendingStaffMarks._(
    this._renderer,
    this._elements,
    this._marks,
    this.ink,
    this.strokes,
  );

  final StaffRenderer _renderer;
  final List<PositionedElement> _elements;
  final DeferredMarks _marks;
  bool _finished = false;

  /// Where the staff's ink is, in its own coordinates. Grows with the marks
  /// once [finish] has placed them.
  final core.InkProfile ink;

  /// The part of [ink] that is long strokes a hairpin must not be crossed
  /// by: slurs, ties and beams.
  final core.InkProfile strokes;

  /// Places and paints the marks on [canvas] (in the staff's coordinates, as
  /// it was for [StaffRenderer.collectStaff]).
  ///
  /// [below] / [above] are the neighbouring staves of the same system, drawn
  /// [belowOffset] lower / [aboveOffset] higher (pixels, both positive): the
  /// marks between two staves keep clear of both. Painting twice is a no-op.
  void finish(
    Canvas canvas, {
    PendingStaffMarks? below,
    double belowOffset = 0.0,
    PendingStaffMarks? above,
    double aboveOffset = 0.0,
  }) {
    if (_finished) return;
    _finished = true;
    _renderer._finishMarks(
      canvas,
      _elements,
      _marks,
      ink,
      strokes: strokes,
      below: below?.ink,
      belowStrokes: below?.strokes,
      belowOffset: belowOffset,
      above: above?.ink,
      aboveStrokes: above?.strokes,
      aboveOffset: -aboveOffset,
    );
  }
}
