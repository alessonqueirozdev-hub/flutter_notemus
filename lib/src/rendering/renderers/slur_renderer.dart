// lib/src/rendering/renderers/slur_renderer.dart

import 'dart:math' as math;

// material_ui replaces this from Flutter 3.47, but the package supports
// Flutter >=3.0.0, so it stays on the framework's own library for now.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../../core/core.dart';
import '../../engraving/engraving_rules.dart';
import '../../layout/layout_engine.dart';
import '../../layout/skyline_calculator.dart';
import '../../layout/slur_calculator.dart';
// ignore: implementation_imports
import 'package:notemus_core/src/layout/slur_shaper.dart';
import '../../smufl/smufl_metadata_loader.dart';
import '../grace_note_geometry.dart';
import '../staff_position_calculator.dart';
import 'chord_renderer.dart';
import 'group_renderer.dart';
import '../../export/display_list_canvas.dart';
import '../stem_decision.dart';

/// Draws slurs and ties, including the ones broken by a system (line) break.
///
/// ## Slurs and ties across a system break
///
/// A slur or tie whose endpoints land on two different systems is **not** one
/// curve stretched between them — drawn that way it runs backwards and over the
/// staff that sits in between. Gould (*Behind Bars*, p.109 for slurs, p.63 for
/// ties) prescribes two independent segments:
///
/// * on the system it leaves, a segment starts at its note and runs a little
///   past the last barline of that system, ending **in the air** — the curve
///   lifts away from the staff and simply stops, pointing at nothing;
/// * on the system it enters, a second segment starts at the beginning of the
///   staff (after the restated clef and key signature, before the first note)
///   and lands on the closing note.
///
/// [PositionedElement.system] is what identifies the break. Three cases are
/// handled, because the caller may pass one system at a time (the normal path,
/// where a straddling span has only one of its two ends in the list) or the
/// whole staff at once:
///
/// * **(a) start present, end missing** — outgoing segment only;
/// * **(b) end present, start missing** — incoming segment only;
/// * **(c) both present on different systems** — both segments;
/// * both present on the same system — one ordinary curve.
///
/// The horizontal limits of a system are measured from the elements themselves:
/// the right edge from the largest X of that system (or its rightmost
/// [Barline]), the left edge from the smallest X.
class SlurRenderer {
  final EngravingRules rules;
  final SmuflMetadata metadata;
  final double staffSpace;
  final double staffBaselineY;
  final SkyBottomLineCalculator? skylineCalculator;

  /// 8va/8vb displacement per note, keyed by note identity (absent = 0).
  ///
  /// A slur or tie curve is anchored to the notehead, and the notehead's Y is
  /// recomputed here from the pitch (positions carry the system baseline, not
  /// the note's own Y). So this renderer has to apply the SAME bracket
  /// displacement the layout engine and `NoteRenderer` applied, or every curve
  /// under an 8va would hang an octave away from the notes it joins.
  ///
  /// It is a per-note map, not one int, because a slur legitimately straddles
  /// the start or the end of a bracket. It is a constructor field rather than a
  /// parameter because the displacement is needed in a dozen private helpers
  /// down the endpoint/placement/collision chain; `StaffRenderer` rebuilds this
  /// renderer once per pass anyway (for the skyline), so there is no stale-state
  /// window.
  final Map<Note, int> octaveShifts;

  /// The ink already drawn on this staff (noteheads, stems, beams, flags,
  /// accidentals, dots, articulations, rests, ledger lines, tuplets), recorded
  /// by `InkProbeCanvas` while the notes were painted. Slurs and ties are
  /// shaped to clear it; placed ties and slurs are added to it as they are
  /// drawn. Null draws them from the notes alone.
  final InkObstacleMap? obstacles;

  /// Stem direction actually drawn for a note, when the caller knows it (a
  /// beam group decides it for all of its notes). Notes absent from the map
  /// fall back to the voice/position rule.
  final Map<Note, bool> stemDirections;

  /// The layout's stem decision for an element (`LayoutEngine.stemDirectionOf`),
  /// set by `StaffRenderer`; consulted where a note is known without its
  /// positioned element.
  StemDirection? Function(MusicalElement element)? stemDirectionOf;

  /// Clef in force at each note, when the caller tracked it. A staff can
  /// change clef, so the clef at the end of the pass is not every note's.
  final Map<Note, Clef> noteClefs;

  /// Slur boundaries of this staff whose partner is on another staff of the
  /// same system: `(slur number, is start)` per element. They are not drawn
  /// as halves broken by a line break; [renderCrossStaffSlur] draws them.
  final Map<MusicalElement, Set<(int, bool)>> crossStaffSlurBoundaries;

  SlurRenderer({
    required this.staffSpace,
    required this.metadata,
    required this.staffBaselineY,
    EngravingRules? rules,
    this.skylineCalculator,
    this.octaveShifts = const {},
    this.obstacles,
    this.stemDirections = const {},
    this.noteClefs = const {},
    this.crossStaffSlurBoundaries = const {},
  }) : rules = rules ?? EngravingRules();

  Clef _clefOf(Note note, Clef fallback) => noteClefs[note] ?? fallback;

  /// [positions] in reading order: by system, then left to right.
  ///
  /// A staff's element list holds a polyphonic bar voice by voice (all of
  /// voice 1, then voice 2), so a slur that starts in one voice and ends in
  /// the other can have its end listed BEFORE its start. Matched in list
  /// order, such a slur became two halves running to the edges of the
  /// system. Ties and slurs are matched in this order instead. The sort is
  /// stable, so elements at one x keep their order.
  static List<PositionedElement> inReadingOrder(
    List<PositionedElement> positions,
  ) {
    final order = List<int>.generate(positions.length, (i) => i);
    order.sort((a, b) {
      final pa = positions[a];
      final pb = positions[b];
      final bySystem = pa.system.compareTo(pb.system);
      if (bySystem != 0) return bySystem;
      final byX = pa.position.dx.compareTo(pb.position.dx);
      return byX != 0 ? byX : a.compareTo(b);
    });
    return [for (final i in order) positions[i]];
  }

  /// Bracket displacement in force for [note] (0 outside every 8va/8vb span).
  int _octaveShiftOf(Note note) => octaveShifts[note] ?? 0;

  /// Space, in staff spaces, kept past the right edge of a system by the
  /// outgoing half of a slur/tie broken by a line break (Behind Bars: the curve
  /// continues "a little beyond the barline").
  static const double systemBreakTrailingSpaces = 1.0;

  /// Lead-in, in staff spaces, kept before the first note of a system by the
  /// incoming half of a broken slur/tie, so it starts after the restated
  /// clef/key signature and before the note it closes on.
  static const double systemBreakLeadInSpaces = 2.0;

  /// How far the free ("in the air") end of a broken segment lifts away from
  /// the note end, in staff spaces. The lift is what makes the segment read as
  /// "continues on the next system" instead of as a short, complete slur.
  static const double systemBreakAirLiftSpaces = 0.9;

  _NoteheadMetrics _resolveNoteheadMetrics(
    Offset notePos,
    Note note, {
    double scaleFactor = 1.0,
  }) {
    final glyphName = note.duration.type.glyphName;
    final glyphInfo = metadata.getGlyphInfo(glyphName);
    final bbox = glyphInfo?.boundingBox;

    final leftEdge =
        notePos.dx + ((bbox?.bBoxSwX ?? 0.0) * staffSpace * scaleFactor);
    final rightEdge =
        notePos.dx +
        (((bbox?.bBoxNeX ?? metadata.getGlyphWidth(glyphName)) * staffSpace) *
            scaleFactor);
    final width = math.max(
      rightEdge - leftEdge,
      staffSpace * 0.7 * scaleFactor,
    );
    final halfHeight = math.max(
      (((bbox?.height ?? 0.88) * staffSpace * scaleFactor) * 0.5),
      staffSpace * 0.22 * scaleFactor,
    );

    Offset? toAbsoluteAnchor(String anchorName) {
      final anchor = metadata.getGlyphAnchor(glyphName, anchorName);
      if (anchor == null) return null;
      return Offset(
        notePos.dx + (anchor.dx * staffSpace * scaleFactor),
        notePos.dy - (anchor.dy * staffSpace * scaleFactor),
      );
    }

    return _NoteheadMetrics(
      leftEdge: leftEdge,
      rightEdge: rightEdge,
      width: width,
      halfHeight: halfHeight,
      stemUpAnchor: toAbsoluteAnchor('stemUpSE'),
      stemDownAnchor: toAbsoluteAnchor('stemDownNW'),
    );
  }

  void renderSlurs({
    required Canvas canvas,
    required Map<int, List<int>> slurGroups,
    required List<PositionedElement> positions,
    required Clef currentClef,
    Color color = Colors.black,
  }) {
    // Inner slurs first: each placed slur joins the obstacles as a curve, so a
    // slur that encloses it is pushed outside it (Gould p.110-112: nested and
    // phrasing slurs stack, the outer one clearing the inner one).
    final groupList = slurGroups.values.where((g) => g.length >= 2).toList()
      ..sort((a, b) {
        double span(List<int> g) =>
            positions[g.last].position.dx - positions[g.first].position.dx;
        return span(a).compareTo(span(b));
      });

    // Horizontal limits of every system present in [positions], used to break
    // spans that straddle a line break (see the class docs).
    final extents = _measureSystems(positions);
    final referenceSystem = positions.isEmpty ? 0 : positions.first.system;
    final shaper = _shaper(isSlur: true);

    // Slur ends already attached to a note side, so a second slur starting
    // (or ending) on the same note starts outside the first one. A slur that
    // starts where another ends does not count: the two ends are already
    // apart, one left and one right of the head's centre.
    final endsInUse = <(int, bool, bool), int>{};

    // Two slurs over the same two notes (a file that hangs a slur on several
    // notes of a chord) are drawn once.
    final drawnSpans = <(int, int)>{};

    for (final group in groupList) {
      if (!drawnSpans.add((group.first, group.last))) continue;
      final startElement = positions[group.first];
      final endElement = positions[group.last];

      // Grace-note slurs are drawn by the grace-note renderer.
      if (_hasGraceOrnamentOnElement(startElement.element)) {
        continue;
      }

      final slurAbove = _slurAbove(group, positions, currentClef);
      final startNote = _pickNoteFromElement(
        startElement,
        above: slurAbove,
        clef: currentClef,
        preferredSlurType: SlurType.start,
      );
      final endNote = _pickNoteFromElement(
        endElement,
        above: slurAbove,
        clef: currentClef,
        preferredSlurType: SlurType.end,
      );
      if (startNote == null || endNote == null) {
        continue;
      }

      var startPoint = _slurAnchor(startNote, isStart: true, above: slurAbove);
      var endPoint = _slurAnchor(endNote, isStart: false, above: slurAbove);

      // A second slur on the same note side starts outside the first.
      final outward = slurAbove ? -1.0 : 1.0;
      final startKey = (group.first, slurAbove, true);
      final endKey = (group.last, slurAbove, false);
      final startUses = endsInUse[startKey] ?? 0;
      final endUses = endsInUse[endKey] ?? 0;
      startPoint = startPoint.translate(
        0,
        outward * startUses * staffSpace * 0.45,
      );
      endPoint = endPoint.translate(0, outward * endUses * staffSpace * 0.45);
      endsInUse[startKey] = startUses + 1;
      endsInUse[endKey] = endUses + 1;

      // Case (c): the span straddles a line break, so it becomes two segments
      // instead of one curve running backwards across the page.
      if (startElement.system != endElement.system) {
        _drawSystemBreakSegment(
          canvas: canvas,
          anchor: startPoint.translate(
            0,
            _systemBaselineShift(startElement, referenceSystem, currentClef),
          ),
          extent: extents[startElement.system],
          above: slurAbove,
          outgoing: true,
          isSlur: true,
          color: color,
        );
        _drawSystemBreakSegment(
          canvas: canvas,
          anchor: endPoint.translate(
            0,
            _systemBaselineShift(endElement, referenceSystem, currentClef),
          ),
          extent: extents[endElement.system],
          above: slurAbove,
          outgoing: false,
          isSlur: true,
          color: color,
        );
        continue;
      }

      final shift = _systemBaselineShift(
        startElement,
        referenceSystem,
        currentClef,
      );
      final shape = shaper.shapeSlur(
        start: startPoint.translate(0, shift).toOffset2D(),
        end: endPoint.translate(0, shift).toOffset2D(),
        above: slurAbove,
        obstacles: obstacles,
      );
      obstacles?.addCurve(shape.curve, thickness: shaper.midThickness);
      _drawVariableThicknessCurve(canvas, shape.curve, color, isSlur: true);
    }

    _renderHangingSlurs(
      canvas: canvas,
      positions: positions,
      currentClef: currentClef,
      color: color,
      extents: extents,
      referenceSystem: referenceSystem,
    );
  }

  /// Which side a slur goes on (Gould p.106-108; Ross; Chlapik).
  ///
  /// * In polyphony the voice decides: odd voices (the upper part) above,
  ///   even voices below.
  /// * Otherwise the stems of the notes under the slur decide: all stems down
  ///   puts it above the noteheads, all stems up below them, and mixed stems
  ///   put it above. A stemless note counts with the stem it would have.
  bool _slurAbove(
    List<int> group,
    List<PositionedElement> positions,
    Clef clef,
  ) {
    final first = positions[group.first];
    final last = positions[group.last];
    final voice = _stemVoiceOf(first) ?? _stemVoiceOf(last);
    if (voice != null) {
      return voice.isOdd;
    }

    var up = 0;
    var down = 0;
    final from = math.min(group.first, group.last);
    final to = math.max(group.first, group.last);
    for (var i = from; i <= to; i++) {
      final positioned = positions[i];
      if (positioned.voiceNumber != first.voiceNumber ||
          positioned.system != first.system) {
        continue;
      }
      if (positioned.element is! Note && positioned.element is! Chord) {
        continue;
      }
      final placements = _resolveElementPlacements(positioned, clef);
      if (placements.isEmpty) continue;
      if (placements.first.stemUp) {
        up++;
      } else {
        down++;
      }
    }
    if (up == 0 && down == 0) {
      return true;
    }
    return !(up > 0 && down == 0);
  }

  /// Where a slur attaches to a note (Gould p.110-111).
  ///
  /// On the notehead side, the slur starts just outside the head, a little
  /// towards the music. When the stem is on the slur's side, it attaches at
  /// the stem end instead: x at the stem, y beyond the stem (and its beam,
  /// flag or articulations), which [SlurShaper] finds from the ink.
  Offset _slurAnchor(
    _ElementNotePlacement placement, {
    required bool isStart,
    required bool above,
  }) {
    final note = placement.note;
    final metrics = _resolveNoteheadMetrics(placement.noteOrigin, note);
    final noteY = placement.noteOrigin.dy;
    final hasStem = note.duration.type.value < 1.0;
    final stemSide = hasStem && placement.stemUp == above;
    final outward = above ? -1.0 : 1.0;

    if (stemSide) {
      final x = placement.stemUp
          ? metrics.rightEdge - staffSpace * 0.06
          : metrics.leftEdge + staffSpace * 0.06;
      if (obstacles == null) {
        // No ink to measure the stem from: a standard 3.5-space stem.
        return Offset(x, noteY + outward * staffSpace * 3.75);
      }
      return Offset(x, noteY + outward * metrics.halfHeight);
    }

    final endThickness = _thickness(isSlur: true, midpoint: false);
    final clearance =
        metrics.halfHeight +
        endThickness / 2 +
        const SlurShapeRules().endpointClearance * staffSpace;
    final x = _resolveStemSafeAnchorX(
      metrics,
      stemUp: placement.stemUp,
      above: above,
      isStart: isStart,
    );
    return Offset(x, noteY + outward * clearance);
  }

  /// Draws one slur from a note on this staff to a note on another staff of
  /// the same system, drawn by [endStaff] (Gould p.113: a slur between the
  /// staves of a keyboard part is one curve, never two halves running to
  /// the edges of the system).
  ///
  /// [endOffset] is how far [endStaff]'s staff is drawn below this one. The
  /// curve clears the ink of both staves.
  void renderCrossStaffSlur({
    required Canvas canvas,
    required PositionedElement start,
    required PositionedElement end,
    required SlurRenderer endStaff,
    required double endOffset,
    required Clef startClef,
    required Clef endClef,
    Color color = Colors.black,
  }) {
    if (_hasGraceOrnamentOnElement(start.element)) return;
    final probeStart = _pickNoteFromElement(
      start,
      above: true,
      clef: startClef,
      preferredSlurType: SlurType.start,
    );
    final probeEnd = endStaff._pickNoteFromElement(
      end,
      above: true,
      clef: endClef,
      preferredSlurType: SlurType.end,
    );
    if (probeStart == null || probeEnd == null) return;

    // Stems decide the side as for any slur: all down above, all up below,
    // mixed above.
    final above = !(probeStart.stemUp && probeEnd.stemUp);
    final startNote = _pickNoteFromElement(
      start,
      above: above,
      clef: startClef,
      preferredSlurType: SlurType.start,
    )!;
    final endNote = endStaff._pickNoteFromElement(
      end,
      above: above,
      clef: endClef,
      preferredSlurType: SlurType.end,
    )!;

    final ink = InkObstacleMap();
    for (final box in obstacles?.boxes ?? const <InkBox>[]) {
      ink.add(box);
    }
    for (final box in endStaff.obstacles?.boxes ?? const <InkBox>[]) {
      ink.add(
        InkBox(
          box.left,
          box.top + endOffset,
          box.right,
          box.bottom + endOffset,
          kind: box.kind,
        ),
      );
    }

    final startPoint = _slurAnchor(startNote, isStart: true, above: above);
    final endPoint = endStaff
        ._slurAnchor(endNote, isStart: false, above: above)
        .translate(0, endOffset);
    final shaper = _shaper(isSlur: true);
    final shape = shaper.shapeSlur(
      start: startPoint.toOffset2D(),
      end: endPoint.toOffset2D(),
      above: above,
      obstacles: ink,
    );
    _drawVariableThicknessCurve(canvas, shape.curve, color, isSlur: true);
  }

  void renderTies({
    required Canvas canvas,
    required Map<int, List<int>> tieGroups,
    required List<PositionedElement> positions,
    required Clef currentClef,
    Color color = Colors.black,
  }) {
    final extents = _measureSystems(positions);
    final referenceSystem = positions.isEmpty ? 0 : positions.first.system;
    final shaper = _shaper(isSlur: false);
    final placed = <CubicBezierCurve>[];

    for (final group in tieGroups.values) {
      final startElement = positions[group.first];
      final endElement = positions[group.last];
      final tiePairs = _resolveTiePairs(startElement, endElement, currentClef);
      if (tiePairs.isEmpty) continue;
      final column = _resolveElementPlacements(startElement, currentClef);

      for (final pair in tiePairs) {
        final tieAbove = _tieAbove(
          pair.start,
          column,
          _stemVoiceOf(startElement),
        );
        final outer = _isOuterTie(pair.start, column, tieAbove);
        final (startPoint, endPoint) = outer
            ? _calculateTieEndpoints(
                pair.start.noteOrigin,
                pair.start.note,
                pair.end.noteOrigin,
                pair.end.note,
                tieAbove: tieAbove,
                clef: currentClef,
                startStemUp: pair.start.stemUp,
                endStemUp: pair.end.stemUp,
              )
            : _innerTieEndpoints(pair, tieAbove: tieAbove);

        // Case (c): a tie that straddles a line break is engraved as two
        // segments (Behind Bars p.63), never as one curve across systems.
        if (startElement.system != endElement.system) {
          placed.add(
            _drawSystemBreakSegment(
              canvas: canvas,
              anchor: startPoint.translate(
                0,
                _systemBaselineShift(
                  startElement,
                  referenceSystem,
                  currentClef,
                ),
              ),
              extent: extents[startElement.system],
              above: tieAbove,
              outgoing: true,
              isSlur: false,
              color: color,
            ),
          );
          placed.add(
            _drawSystemBreakSegment(
              canvas: canvas,
              anchor: endPoint.translate(
                0,
                _systemBaselineShift(endElement, referenceSystem, currentClef),
              ),
              extent: extents[endElement.system],
              above: tieAbove,
              outgoing: false,
              isSlur: false,
              color: color,
            ),
          );
          continue;
        }

        final shift = _systemBaselineShift(
          startElement,
          referenceSystem,
          currentClef,
        );
        final shape = shaper.shapeTie(
          start: startPoint.translate(0, shift).toOffset2D(),
          end: endPoint.translate(0, shift).toOffset2D(),
          above: tieAbove,
          obstacles: obstacles,
          staffLineYs: [for (final y in _staffLineYs) y + shift],
        );
        placed.add(shape.curve);
        _drawVariableThicknessCurve(canvas, shape.curve, color, isSlur: false);
      }
    }

    placed.addAll(
      _renderHangingTies(
        canvas: canvas,
        positions: positions,
        currentClef: currentClef,
        color: color,
        extents: extents,
        referenceSystem: referenceSystem,
      ),
    );

    // Ties are ink a slur goes outside of.
    for (final curve in placed) {
      obstacles?.addCurve(
        curve,
        thickness: shaper.midThickness,
        kind: InkBoxKind.ink,
      );
    }
  }

  /// Which side a tie goes on (Gould p.59-62; Ross).
  ///
  /// A single note: opposite its stem, or, in polyphony, the voice's side
  /// (upper voice above). In a chord the outer ties curve outward (top note
  /// up, bottom note down), the others towards the nearer outside; the middle
  /// note of an odd chord follows the single-note rule.
  bool _tieAbove(
    _ElementNotePlacement placement,
    List<_ElementNotePlacement> column,
    int? voice,
  ) {
    final single = voice != null ? voice.isOdd : !placement.stemUp;
    if (column.length <= 1) return single;
    final index = column.indexWhere((p) => identical(p.note, placement.note));
    if (index < 0) return single;
    final n = column.length;
    if (index == 0) return true;
    if (index == n - 1) return false;
    if (n.isOdd && index == n ~/ 2) return single;
    return index < n / 2;
  }

  /// Whether a tie sits outside the chord (on the outermost note, curving
  /// outward) rather than between two of its noteheads.
  bool _isOuterTie(
    _ElementNotePlacement placement,
    List<_ElementNotePlacement> column,
    bool tieAbove,
  ) {
    if (column.length <= 1) return true;
    final target = tieAbove ? column.first : column.last;
    return identical(target.note, placement.note);
  }

  /// Ends of a tie inside a chord: from just after the first notehead to just
  /// before the second, beside the heads rather than over them, shifted off a
  /// staff line into the space on the tie's side (Gould p.62).
  (Offset, Offset) _innerTieEndpoints(_TiePair pair, {required bool tieAbove}) {
    final startMetrics = _resolveNoteheadMetrics(
      pair.start.noteOrigin,
      pair.start.note,
    );
    final endMetrics = _resolveNoteheadMetrics(
      pair.end.noteOrigin,
      pair.end.note,
    );
    final onLine = pair.start.staffPosition.isEven;
    final offset = (onLine ? 0.28 : 0.12) * staffSpace * (tieAbove ? -1 : 1);
    return (
      Offset(
        startMetrics.rightEdge + staffSpace * 0.12,
        pair.start.noteOrigin.dy + offset,
      ),
      Offset(
        endMetrics.leftEdge - staffSpace * 0.12,
        pair.end.noteOrigin.dy + offset,
      ),
    );
  }

  /// Y of the five staff lines of the reference system.
  List<double> get _staffLineYs => [
    for (var k = -2; k <= 2; k++) staffBaselineY + k * staffSpace,
  ];

  /// SMuFL `slur*Thickness`/`tie*Thickness`, in pixels.
  double _thickness({required bool isSlur, required bool midpoint}) {
    final key =
        '${isSlur ? 'slur' : 'tie'}${midpoint ? 'Midpoint' : 'Endpoint'}Thickness';
    return (metadata.getEngravingDefaultValue(key) ?? (midpoint ? 0.22 : 0.1)) *
        staffSpace;
  }

  SlurShaper _shaper({required bool isSlur}) => SlurShaper(
    staffSpace: staffSpace,
    endThickness: _thickness(isSlur: isSlur, midpoint: false),
    midThickness: _thickness(isSlur: isSlur, midpoint: true),
  );

  // ==========================================================================
  // System-break support (Behind Bars: slurs p.109, ties p.63)
  // ==========================================================================

  /// Measures the horizontal extent of every system found in [positions].
  ///
  /// The right edge is the largest X of the system — or its rightmost
  /// [Barline], whichever is further right — and the left edge the smallest X.
  /// [_SystemExtent.musicLeft] is the first note/chord/rest of the system, i.e.
  /// where the restated clef and key signature stop.
  Map<int, _SystemExtent> _measureSystems(List<PositionedElement> positions) {
    final left = <int, double>{};
    final right = <int, double>{};
    final musicLeft = <int, double>{};
    final barlineRight = <int, double>{};
    final headerRight = <int, double>{};

    for (final positioned in positions) {
      final system = positioned.system;
      final x = positioned.position.dx;
      final knownLeft = left[system];
      left[system] = knownLeft == null ? x : math.min(knownLeft, x);
      final knownRight = right[system];
      right[system] = knownRight == null ? x : math.max(knownRight, x);

      final element = positioned.element;
      if (element is Barline) {
        final known = barlineRight[system];
        barlineRight[system] = known == null ? x : math.max(known, x);
      }
      if (element is Note || element is Chord || element is Rest) {
        final known = musicLeft[system];
        musicLeft[system] = known == null ? x : math.min(known, x);
      }
      if (element is Clef ||
          element is KeySignature ||
          element is TimeSignature) {
        final known = headerRight[system];
        headerRight[system] = known == null ? x : math.max(known, x);
      }
    }

    return {
      for (final system in left.keys)
        system: _SystemExtent(
          left: left[system]!,
          right: math.max(
            right[system]!,
            barlineRight[system] ?? right[system]!,
          ),
          musicLeft: musicLeft[system] ?? left[system]!,
          headerRight: headerRight[system] ?? left[system]!,
        ),
    };
  }

  /// X where the outgoing half of a broken span stops: a little past the last
  /// barline of the system it leaves, always ahead of its own note.
  double _outgoingBreakX(_SystemExtent? extent, double anchorX) {
    final edge =
        (extent?.right ?? anchorX) + (systemBreakTrailingSpaces * staffSpace);
    return math.max(edge, anchorX + staffSpace * 1.5);
  }

  /// X where the incoming half of a broken span starts: at the beginning of the
  /// staff, after the restated clef/key signature and before the first note.
  double _incomingBreakX(_SystemExtent? extent, double anchorX) {
    if (extent == null) {
      return anchorX - staffSpace * 1.5;
    }

    // The lead-in must start in the GAP between the system's header (restated
    // clef, key signature, meter) and its first note — never at the header's
    // own left edge.
    //
    // It used to be `max(extent.left, musicLeft - leadIn)`, and `extent.left`
    // is the X of the restated CLEF. Whenever the header was wider than
    // `systemBreakLeadInSpaces`, the max picked the clef's own origin and the
    // curve was drawn straight through the clef glyph. Visible in any
    // rasterised multi-system score with a tie across the break.
    //
    // Anchoring at the midpoint of the header-to-note gap is self-normalising:
    // `musicLeft` is by construction already clear of the header, so half of
    // that gap always is too, however wide the header happens to be.
    final headerGap = extent.musicLeft - extent.headerRight;
    final leadIn = headerGap > 0
        ? math.min(systemBreakLeadInSpaces * staffSpace, headerGap * 0.5)
        : systemBreakLeadInSpaces * staffSpace;
    final lead = extent.musicLeft - leadIn;

    // Degenerate case: the closing note IS the leftmost element of the system,
    // so there is no header to start after — fall back to a fixed lead-in.
    return (anchorX - lead) < staffSpace ? anchorX - staffSpace * 1.5 : lead;
  }

  /// Vertical correction for an element that belongs to another system than the
  /// one this renderer was built for.
  ///
  /// Endpoint Y is derived from the pitch and [staffBaselineY], which only
  /// describes [referenceSystem]. When the caller passes several systems at
  /// once, the element's own position carries its system baseline (notes hold
  /// their pixel Y, other elements the baseline itself), so the difference
  /// gives the shift. Elements of [referenceSystem] are never shifted, so the
  /// single-system path is bit-for-bit unchanged.
  double _systemBaselineShift(
    PositionedElement positioned,
    int referenceSystem,
    Clef clef,
  ) {
    if (positioned.system == referenceSystem) {
      return 0.0;
    }
    final element = positioned.element;
    if (element is Note) {
      final staffPosition = StaffPositionCalculator.calculate(
        element.pitch,
        _clefOf(element, clef),
        extraOctaveShift: _octaveShiftOf(element),
      );
      // Inverse of StaffPositionCalculator.toPixelY.
      return (positioned.position.dy + (staffPosition * staffSpace * 0.5)) -
          staffBaselineY;
    }
    return positioned.position.dy - staffBaselineY;
  }

  /// Draws one half of a span broken by a system break.
  ///
  /// [anchor] is the endpoint on the note; the other end is free ("in the air"):
  /// it sits at the system limit and is lifted away from the staff so the
  /// segment stops without pointing at anything. Curvature, control points and
  /// the Bravura endpoint/midpoint thicknesses are the ordinary ones.
  CubicBezierCurve _drawSystemBreakSegment({
    required Canvas canvas,
    required Offset anchor,
    required _SystemExtent? extent,
    required bool above,
    required bool outgoing,
    required bool isSlur,
    required Color color,
  }) {
    final freeX = outgoing
        ? _outgoingBreakX(extent, anchor.dx)
        : _incomingBreakX(extent, anchor.dx);
    final lift = systemBreakAirLiftSpaces * staffSpace * (above ? -1 : 1);
    final free = Offset(freeX, anchor.dy + lift);

    final startPoint = outgoing ? anchor : free;
    final endPoint = outgoing ? free : anchor;

    final shaper = _shaper(isSlur: isSlur);
    final curve = isSlur
        ? shaper
              .shapeSlur(
                start: startPoint.toOffset2D(),
                end: endPoint.toOffset2D(),
                above: above,
                obstacles: obstacles,
                startFree: !outgoing,
                endFree: outgoing,
              )
              .curve
        : shaper
              .shapeTie(
                start: startPoint.toOffset2D(),
                end: endPoint.toOffset2D(),
                above: above,
                obstacles: obstacles,
                startFree: !outgoing,
                endFree: outgoing,
              )
              .curve;

    if (isSlur) {
      obstacles?.addCurve(curve, thickness: shaper.midThickness);
    }
    _drawVariableThicknessCurve(canvas, curve, color, isSlur: isSlur);
    return curve;
  }

  /// Draws the slur boundaries in [positions] whose partner is missing because
  /// it lives on another system (cases (a) and (b) of the class docs).
  ///
  /// Pairing uses [GroupRenderer.slurEventsOf] and the same number-keyed
  /// matching as `GroupRenderer.identifySlurGroups`, so a boundary is reported
  /// here exactly when no complete group was produced for it — a span is never
  /// drawn twice.
  void _renderHangingSlurs({
    required Canvas canvas,
    required List<PositionedElement> positions,
    required Clef currentClef,
    required Color color,
    required Map<int, _SystemExtent> extents,
    required int referenceSystem,
  }) {
    final open = <int, int>{}; // slur number -> element index
    final hanging = <({int index, bool isStart, int number})>[];

    for (int index = 0; index < positions.length; index++) {
      final element = positions[index].element;
      if (element is! Note && element is! Chord) {
        continue;
      }
      for (final event in GroupRenderer.slurEventsOf(element)) {
        if (event.type == SlurType.start) {
          open[event.number] = index;
        } else if (event.type == SlurType.end) {
          if (open.remove(event.number) == null) {
            hanging.add((index: index, isStart: false, number: event.number));
          }
        }
      }
    }
    for (final entry in open.entries) {
      hanging.add((index: entry.value, isStart: true, number: entry.key));
    }

    for (final boundary in hanging) {
      final positioned = positions[boundary.index];
      // Drawn whole, between the staves, by the grand-staff pass.
      if (crossStaffSlurBoundaries[positioned.element]?.contains((
            boundary.number,
            boundary.isStart,
          )) ??
          false) {
        continue;
      }
      // Grace-note slurs belong to the grace-note renderer.
      if (_hasGraceOrnamentOnElement(positioned.element)) {
        continue;
      }

      final preferred = boundary.isStart ? SlurType.start : SlurType.end;
      final probe = _pickNoteFromElement(
        positioned,
        above: true,
        clef: currentClef,
        preferredSlurType: preferred,
      );
      if (probe == null) {
        continue;
      }

      // Only one note is available, so the side comes from its voice or, in a
      // single voice, from its stem alone (a slur sits opposite the stem).
      final stemVoice = _stemVoiceOf(positioned);
      final above = stemVoice != null ? stemVoice.isOdd : !probe.stemUp;
      final note = _pickNoteFromElement(
        positioned,
        above: above,
        clef: currentClef,
        preferredSlurType: preferred,
      )!;

      final anchor = _slurAnchor(note, isStart: boundary.isStart, above: above)
          .translate(
            0,
            _systemBaselineShift(positioned, referenceSystem, currentClef),
          );

      _drawSystemBreakSegment(
        canvas: canvas,
        anchor: anchor,
        extent: extents[positioned.system],
        above: above,
        outgoing: boundary.isStart,
        isSlur: true,
        color: color,
      );
    }
  }

  /// Draws the tied notes in [positions] whose partner note is missing because
  /// it lives on another system (cases (a) and (b) of the class docs).
  List<CubicBezierCurve> _renderHangingTies({
    required Canvas canvas,
    required List<PositionedElement> positions,
    required Clef currentClef,
    required Color color,
    required Map<int, _SystemExtent> extents,
    required int referenceSystem,
  }) {
    final drawn = <CubicBezierCurve>[];
    for (int index = 0; index < positions.length; index++) {
      final positioned = positions[index];
      if (positioned.element is! Note && positioned.element is! Chord) {
        continue;
      }
      final placements = _resolveElementPlacements(positioned, currentClef);
      final tied = placements
          .where((placement) => placement.note.tie != null)
          .toList();
      if (tied.isEmpty) {
        continue;
      }

      final shift = _systemBaselineShift(
        positioned,
        referenceSystem,
        currentClef,
      );
      final extent = extents[positioned.system];

      for (final placement in tied) {
        final tie = placement.note.tie;
        final opensForward = tie == TieType.start || tie == TieType.inner;
        final closesBackward = tie == TieType.end || tie == TieType.inner;
        final hangingStart =
            opensForward &&
            !_hasTiePartner(positions, index, placement.note, forward: true) &&
            _isSystemEdgeEvent(positions, index, forward: true);
        final hangingEnd =
            closesBackward &&
            !_hasTiePartner(positions, index, placement.note, forward: false) &&
            _isSystemEdgeEvent(positions, index, forward: false);
        if (!hangingStart && !hangingEnd) {
          continue;
        }

        // Same side rule as renderTies (Gould p.59-62).
        final tieAbove = _tieAbove(
          placement,
          placements,
          _stemVoiceOf(positioned),
        );

        if (hangingStart) {
          drawn.add(
            _drawSystemBreakSegment(
              canvas: canvas,
              anchor: _tieBreakAnchor(
                placement,
                tieAbove: tieAbove,
                isStart: true,
              ).translate(0, shift),
              extent: extent,
              above: tieAbove,
              outgoing: true,
              isSlur: false,
              color: color,
            ),
          );
        }
        if (hangingEnd) {
          drawn.add(
            _drawSystemBreakSegment(
              canvas: canvas,
              anchor: _tieBreakAnchor(
                placement,
                tieAbove: tieAbove,
                isStart: false,
              ).translate(0, shift),
              extent: extent,
              above: tieAbove,
              outgoing: false,
              isSlur: false,
              color: color,
            ),
          );
        }
      }
    }
    return drawn;
  }

  /// Whether [note] has a partner of the same written pitch elsewhere in
  /// [positions] — later in the list when [forward], earlier otherwise.
  ///
  /// A tie with no partner in the list is a tie broken by a system break: the
  /// other note is on the neighbouring system, which the caller renders in its
  /// own pass.
  bool _hasTiePartner(
    List<PositionedElement> positions,
    int index,
    Note note, {
    required bool forward,
  }) {
    final step = forward ? 1 : -1;
    for (int j = index + step; j >= 0 && j < positions.length; j += step) {
      final element = positions[j].element;
      final candidates = element is Note
          ? <Note>[element]
          : (element is Chord ? element.notes : const <Note>[]);
      for (final candidate in candidates) {
        if (!_sameWrittenPitch(note, candidate)) {
          continue;
        }
        final tie = candidate.tie;
        if (forward && (tie == TieType.end || tie == TieType.inner)) {
          return true;
        }
        if (!forward && (tie == TieType.start || tie == TieType.inner)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Whether the element at [index] is the last event of its system (or the
  /// first, when [forward] is false), counting only the notes of its own voice.
  ///
  /// A tie always joins CONSECUTIVE notes of the same pitch, so it can only be
  /// broken by a line break when its note sits at the very edge of the system:
  /// its partner is then the first note of the next system. An unmatched tie
  /// anywhere else is a defect in the data, not a broken tie, and gets no
  /// segment — otherwise every stray `TieType.start` would sprout a stub.
  bool _isSystemEdgeEvent(
    List<PositionedElement> positions,
    int index, {
    required bool forward,
  }) {
    final anchor = positions[index];
    final step = forward ? 1 : -1;
    for (int j = index + step; j >= 0 && j < positions.length; j += step) {
      final other = positions[j];
      if (other.system != anchor.system ||
          other.voiceNumber != anchor.voiceNumber) {
        continue;
      }
      if (other.element is Note || other.element is Chord) {
        return false;
      }
    }
    return true;
  }

  /// Single-sided tie anchor, used by the broken halves.
  ///
  /// Mirrors [_calculateTieEndpoints]; that method keeps a clearance shared by
  /// both noteheads, which is impossible here because only one of them exists
  /// in this system.
  Offset _tieBreakAnchor(
    _ElementNotePlacement placement, {
    required bool tieAbove,
    required bool isStart,
  }) {
    final metrics = _resolveNoteheadMetrics(
      placement.noteOrigin,
      placement.note,
    );
    final clearance = math.max(
      metrics.halfHeight + staffSpace * _tieHeadGap,
      staffSpace * 0.42,
    );
    return Offset(
      _resolveStemSafeAnchorX(
        metrics,
        stemUp: placement.stemUp,
        above: tieAbove,
        isStart: isStart,
      ),
      placement.noteOrigin.dy + (tieAbove ? -clearance : clearance),
    );
  }

  _ElementNotePlacement? _pickNoteFromElement(
    PositionedElement element, {
    required bool above,
    required Clef clef,
    SlurType? preferredSlurType,
  }) {
    final placements = _resolveElementPlacements(element, clef);
    if (placements.isEmpty) {
      return null;
    }

    // A slur attaches to the outermost note of a chord on its side (Gould
    // p.110), whichever note of the chord the file hung the slur on: ending
    // it on an inner note drew it through the notes beyond.
    final candidates = placements;

    candidates.sort(
      (left, right) => right.staffPosition.compareTo(left.staffPosition),
    );
    return above ? candidates.first : candidates.last;
  }

  List<_ElementNotePlacement> _resolveElementPlacements(
    PositionedElement element,
    Clef clef,
  ) {
    final placements = <_ElementNotePlacement>[];
    if (element.element is Note) {
      final note = element.element as Note;
      final staffPosition = StaffPositionCalculator.calculate(
        note.pitch,
        _clefOf(note, clef),
        extraOctaveShift: _octaveShiftOf(note),
      );
      final noteY = StaffPositionCalculator.toPixelY(
        staffPosition,
        staffSpace,
        staffBaselineY,
      );
      placements.add(
        _ElementNotePlacement(
          note: note,
          noteOrigin: Offset(element.position.dx, noteY),
          staffPosition: staffPosition,
          stemUp:
              stemDirections[note] ??
              _resolveStemUp(
                note,
                staffPosition,
                element.voiceNumber,
                element.stemDirection,
              ),
        ),
      );
      return placements;
    }

    if (element.element is! Chord) {
      return placements;
    }

    final chord = element.element as Chord;
    int chordPosOf(Note n) => StaffPositionCalculator.calculate(
      n.pitch,
      _clefOf(n, clef),
      extraOctaveShift: _octaveShiftOf(n),
    );
    final sortedNotes = [...chord.notes]
      ..sort((left, right) => chordPosOf(right).compareTo(chordPosOf(left)));
    final positions = sortedNotes.map(chordPosOf).toList();
    final stemUp =
        _knownChordStem(chord) ??
        ChordRenderer.resolveStemDirection(
          chord: chord,
          positions: positions,
          voiceNumber: element.voiceNumber,
          stemDirection: element.stemDirection,
        );
    final noteheadBox = metadata
        .getGlyphInfo(chord.duration.type.glyphName)
        ?.boundingBox;
    final noteheadWidth =
        ((noteheadBox?.width ?? metadata.getGlyphWidth('noteheadBlack')).clamp(
          0.7,
          2.2,
        )).toDouble();
    final clusterOffset = noteheadWidth * staffSpace * 1.04;
    final clusterOffsets = ChordRenderer.calculateClusterOffsets(
      positions: positions,
      stemUp: stemUp,
      clusterOffset: clusterOffset,
    );

    for (int index = 0; index < sortedNotes.length; index++) {
      final staffPosition = positions[index];
      final noteY = StaffPositionCalculator.toPixelY(
        staffPosition,
        staffSpace,
        staffBaselineY,
      );
      placements.add(
        _ElementNotePlacement(
          note: sortedNotes[index],
          noteOrigin: Offset(
            element.position.dx + clusterOffsets[index],
            noteY,
          ),
          staffPosition: staffPosition,
          stemUp: stemUp,
        ),
      );
    }

    return placements;
  }

  List<_TiePair> _resolveTiePairs(
    PositionedElement startElement,
    PositionedElement endElement,
    Clef clef,
  ) {
    final startCandidates = _resolveElementPlacements(startElement, clef)
        .where(
          (placement) =>
              placement.note.tie == TieType.start ||
              placement.note.tie == TieType.inner,
        )
        .toList();
    final endCandidates = _resolveElementPlacements(endElement, clef)
        .where(
          (placement) =>
              placement.note.tie == TieType.end ||
              placement.note.tie == TieType.inner,
        )
        .toList();

    if (startCandidates.isEmpty || endCandidates.isEmpty) {
      return const [];
    }

    final pairs = <_TiePair>[];
    final claimedEnds = <int>{};
    for (final start in startCandidates) {
      for (int index = 0; index < endCandidates.length; index++) {
        if (claimedEnds.contains(index)) {
          continue;
        }

        final end = endCandidates[index];
        if (!_sameWrittenPitch(start.note, end.note)) {
          continue;
        }

        pairs.add(_TiePair(start: start, end: end));
        claimedEnds.add(index);
        break;
      }
    }

    return pairs;
  }

  bool _sameWrittenPitch(Note left, Note right) {
    return left.pitch.step == right.pitch.step &&
        left.pitch.octave == right.pitch.octave &&
        left.pitch.alter == right.pitch.alter;
  }

  Offset _calculateSlurEndpoint(
    Offset notePos,
    Note note,
    Clef clef, {
    required bool isStart,
    required bool above,
    bool isGraceSlur = false,
    bool? stemUp,
  }) {
    final effectiveGraceSlur = isGraceSlur || hasGraceOrnament(note);

    final staffPos = StaffPositionCalculator.calculate(
      note.pitch,
      _clefOf(note, clef),
      extraOctaveShift: _octaveShiftOf(note),
    );
    final noteY = StaffPositionCalculator.toPixelY(
      staffPos,
      staffSpace,
      staffBaselineY,
    );

    if (isStart && effectiveGraceSlur) {
      return graceSlurStartPointForNote(
        note: note,
        notePos: Offset2D(notePos.dx, noteY),
        above: above,
        staffSpace: staffSpace,
        glyphSize: staffSpace * 4.0,
        metadata: metadata.glyphMetrics,
      ).toOffset();
    }

    return _slurAnchor(
      _ElementNotePlacement(
        note: note,
        noteOrigin: Offset(notePos.dx, noteY),
        staffPosition: staffPos,
        stemUp: stemUp ?? _resolveStemUp(note, staffPos),
      ),
      isStart: isStart,
      above: above,
    );
  }

  (Offset, Offset) _calculateTieEndpoints(
    Offset startPos,
    Note startNote,
    Offset endPos,
    Note endNote, {
    required bool tieAbove,
    required Clef clef,
    bool? startStemUp,
    bool? endStemUp,
  }) {
    final startMetrics = _resolveNoteheadMetrics(startPos, startNote);
    final endMetrics = _resolveNoteheadMetrics(endPos, endNote);

    // Compute ACTUAL notehead Y from pitch (positions carry system-baseline Y).
    final startStaffPos = StaffPositionCalculator.calculate(
      startNote.pitch,
      _clefOf(startNote, clef),
      extraOctaveShift: _octaveShiftOf(startNote),
    );
    final endStaffPos = StaffPositionCalculator.calculate(
      endNote.pitch,
      _clefOf(endNote, clef),
      extraOctaveShift: _octaveShiftOf(endNote),
    );
    final startNoteY = StaffPositionCalculator.toPixelY(
      startStaffPos,
      staffSpace,
      staffBaselineY,
    );
    final endNoteY = StaffPositionCalculator.toPixelY(
      endStaffPos,
      staffSpace,
      staffBaselineY,
    );

    // The tie sits just outside the notehead (Gould p.60: close to the
    // head, without touching it).
    final clearance = math.max(
      math.max(startMetrics.halfHeight, endMetrics.halfHeight) +
          staffSpace * _tieHeadGap,
      staffSpace * 0.42,
    );

    return (
      Offset(
        _resolveStemSafeAnchorX(
          startMetrics,
          stemUp: startStemUp ?? _resolveStemUp(startNote, startStaffPos),
          above: tieAbove,
          isStart: true,
        ),
        startNoteY + (tieAbove ? -clearance : clearance),
      ),
      Offset(
        _resolveStemSafeAnchorX(
          endMetrics,
          stemUp: endStemUp ?? _resolveStemUp(endNote, endStaffPos),
          above: tieAbove,
          isStart: false,
        ),
        endNoteY + (tieAbove ? -clearance : clearance),
      ),
    );
  }

  double _resolveStemSafeAnchorX(
    _NoteheadMetrics metrics, {
    required bool stemUp,
    required bool above,
    required bool isStart,
  }) {
    final centerX = (metrics.leftEdge + metrics.rightEdge) * 0.5;
    final stemSafeInset = math.min(metrics.width * 0.18, staffSpace * 0.22);
    final directionalInset = math.min(metrics.width * 0.08, staffSpace * 0.12);

    if (above && !stemUp) {
      return centerX + (isStart ? stemSafeInset : directionalInset);
    }

    if (!above && stemUp) {
      return centerX - (isStart ? directionalInset : stemSafeInset);
    }

    final edgeInset = math.min(metrics.width * 0.16, staffSpace * 0.14);
    return isStart
        ? metrics.rightEdge - edgeInset
        : metrics.leftEdge + edgeInset;
  }

  bool? _knownChordStem(Chord chord) {
    for (final note in chord.notes) {
      final known = stemDirections[note];
      if (known != null) return known;
    }
    return null;
  }

  /// Gap between a notehead and the centre line of the tie beside it, in
  /// staff spaces: half the tie's end thickness plus white space.
  static const double _tieHeadGap = 0.17;

  /// The voice number whose parity decides [positioned]'s stem, after the
  /// layout's decision (see [stemVoiceFor]); `null` in a single-line passage.
  int? _stemVoiceOf(PositionedElement positioned) {
    final element = positioned.element;
    return stemVoiceFor(
      positioned.stemDirection,
      positioned.voiceNumber,
      element is Note
          ? element.voice
          : (element is Chord ? element.voice : null),
    );
  }

  bool _resolveStemUp(
    Note note,
    int staffPosition, [
    int? voiceNumber,
    StemDirection? decided,
  ]) {
    final effectiveVoice = stemVoiceFor(
      decided ?? stemDirectionOf?.call(note),
      voiceNumber,
      note.voice,
    );
    if (effectiveVoice != null) {
      return effectiveVoice.isOdd;
    }
    return StaffPositionCalculator.stemUpFor(staffPosition);
  }

  Offset calculateSlurEndpointForTesting(
    Offset notePos,
    Note note,
    Clef clef, {
    required bool isStart,
    required bool above,
    bool isGraceSlur = false,
    bool? stemUp,
  }) {
    return _calculateSlurEndpoint(
      notePos,
      note,
      clef,
      isStart: isStart,
      above: above,
      isGraceSlur: isGraceSlur,
      stemUp: stemUp,
    );
  }

  (Offset, Offset) calculateTieEndpointsForTesting(
    Offset startPos,
    Note startNote,
    Offset endPos,
    Note endNote, {
    required bool tieAbove,
    required Clef clef,
    bool? startStemUp,
    bool? endStemUp,
  }) {
    return _calculateTieEndpoints(
      startPos,
      startNote,
      endPos,
      endNote,
      tieAbove: tieAbove,
      clef: clef,
      startStemUp: startStemUp,
      endStemUp: endStemUp,
    );
  }

  bool _hasGraceOrnamentOnElement(dynamic element) {
    if (element is Note) {
      return hasGraceOrnament(element);
    }
    if (element is Chord) {
      return hasGraceOrnamentInOrnaments(element.ornaments);
    }
    return false;
  }

  /// When set, every curve this renderer draws is also added here, so a
  /// caller can paint the same curves again without shaping them again
  /// (see [drawRecordedCurves]).
  List<(CubicBezierCurve, bool)>? drawLog;

  /// Draws curves recorded through [drawLog] (`(curve, isSlur)`), exactly as
  /// they were drawn the first time.
  void drawRecordedCurves(
    Canvas canvas,
    List<(CubicBezierCurve, bool)> curves, {
    required Color slurColor,
    required Color tieColor,
  }) {
    for (final (curve, isSlur) in curves) {
      _drawVariableThicknessCurve(
        canvas,
        curve,
        isSlur ? slurColor : tieColor,
        isSlur: isSlur,
      );
    }
  }

  void _drawVariableThicknessCurve(
    Canvas canvas,
    CubicBezierCurve curve,
    Color color, {
    required bool isSlur,
  }) {
    drawLog?.add((curve, isSlur));
    final endpointThickness = isSlur
        ? metadata.getEngravingDefaultValue('slurEndpointThickness') ?? 0.1
        : metadata.getEngravingDefaultValue('tieEndpointThickness') ?? 0.1;

    final midpointThickness = isSlur
        ? metadata.getEngravingDefaultValue('slurMidpointThickness') ?? 0.22
        : metadata.getEngravingDefaultValue('tieMidpointThickness') ?? 0.22;

    final endpointThicknessPx = endpointThickness * staffSpace;
    final midpointThicknessPx = midpointThickness * staffSpace;

    final pathTop = newPath();
    final pathBottom = newPath();

    const numPoints = 50;
    final points = <Offset>[];
    final thicknesses = <double>[];

    for (int i = 0; i <= numPoints; i++) {
      final t = i / numPoints;
      final point = curve.pointAt(t);
      points.add(point.toOffset());

      final tCentered = 2 * t - 1;
      final factor = 1 - tCentered * tCentered;
      final thickness =
          endpointThicknessPx +
          (midpointThicknessPx - endpointThicknessPx) * factor;
      thicknesses.add(thickness);
    }

    for (int i = 0; i <= numPoints; i++) {
      final point = points[i];
      final thickness = thicknesses[i];
      final t = i / numPoints;
      final tangent = curve.derivativeAt(t);
      final tangentAngle = math.atan2(tangent.dy, tangent.dx);

      final perpAngle = tangentAngle + math.pi / 2;
      final perpDx = math.cos(perpAngle) * thickness / 2;
      final perpDy = math.sin(perpAngle) * thickness / 2;

      final topPoint = Offset(point.dx + perpDx, point.dy + perpDy);
      final bottomPoint = Offset(point.dx - perpDx, point.dy - perpDy);

      if (i == 0) {
        pathTop.moveTo(topPoint.dx, topPoint.dy);
        pathBottom.moveTo(bottomPoint.dx, bottomPoint.dy);
      } else {
        pathTop.lineTo(topPoint.dx, topPoint.dy);
        pathBottom.lineTo(bottomPoint.dx, bottomPoint.dy);
      }
    }

    final closedPath = newPath()..addPath(pathTop, Offset.zero);

    for (int i = numPoints; i >= 0; i--) {
      final t = i / numPoints;
      final point = curve.pointAt(t);
      final thickness = thicknesses[i];
      final tangent = curve.derivativeAt(t);
      final tangentAngle = math.atan2(tangent.dy, tangent.dx);
      final perpAngle = tangentAngle + math.pi / 2;
      final perpDx = math.cos(perpAngle) * thickness / 2;
      final perpDy = math.sin(perpAngle) * thickness / 2;
      final bottomPoint = Offset(point.dx - perpDx, point.dy - perpDy);
      closedPath.lineTo(bottomPoint.dx, bottomPoint.dy);
    }

    closedPath.close();

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final rec = DisplayListCanvas.of(canvas);
    rec?.beginElement(isSlur ? 'slur' : 'tie');
    canvas.drawPath(closedPath, paint);
    rec?.endElement();
  }
}

/// Horizontal limits of one system, in canvas pixels.
class _SystemExtent {
  /// Smallest X of the system (usually the restated clef).
  final double left;

  /// Largest X of the system, or its rightmost barline.
  final double right;

  /// X of the first note/chord/rest, i.e. where the clef/key restatement ends.
  final double musicLeft;

  /// X of the RIGHTMOST system element (clef, key signature or meter) of this
  /// system — the head of the gap a cross-system slur may lead in through.
  final double headerRight;

  const _SystemExtent({
    required this.left,
    required this.right,
    required this.musicLeft,
    required this.headerRight,
  });
}

class _NoteheadMetrics {
  final double leftEdge;
  final double rightEdge;
  final double width;
  final double halfHeight;
  final Offset? stemUpAnchor;
  final Offset? stemDownAnchor;

  const _NoteheadMetrics({
    required this.leftEdge,
    required this.rightEdge,
    required this.width,
    required this.halfHeight,
    required this.stemUpAnchor,
    required this.stemDownAnchor,
  });
}

class _ElementNotePlacement {
  final Note note;
  final Offset noteOrigin;
  final int staffPosition;
  final bool stemUp;

  const _ElementNotePlacement({
    required this.note,
    required this.noteOrigin,
    required this.staffPosition,
    required this.stemUp,
  });
}

class _TiePair {
  final _ElementNotePlacement start;
  final _ElementNotePlacement end;

  const _TiePair({required this.start, required this.end});
}
