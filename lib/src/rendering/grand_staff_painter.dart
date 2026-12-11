// lib/src/rendering/grand_staff_painter.dart
//
// Multi-staff rendering for one or more [StaffGroup]s (grand staff, SATB, or a
// full multi-section score). Lays out each staff, aligns them on a shared
// horizontal grid (every MUSICAL ONSET lines up across all staves, not just
// the barlines),
// stacks them vertically, wraps into stacked systems when the music is too wide
// for one line, and draws each group's brace/bracket plus continuous system
// barlines (and cross-staff beams).

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'package:notemus_core/notemus_core.dart'
    show
        InkProfile,
        MeasureSpan,
        SystemBreaker,
        SystemBreakerOptions,
        SystemLine,
        VerticalContour,
        VerticalSpacing;

import '../../core/core.dart';
import '../interaction/score_hit_tester.dart';
import '../interaction/score_taps.dart';
import '../layout/onset_grid.dart';
import '../playback/playback_plan.dart';
import '../playback/playhead.dart';
import '../layout/layout_engine.dart';
import '../layout/spacing/spacing.dart'
    show IntelligentSpacingEngine, SpacingPreferences;
import '../smufl/smufl_metadata_loader.dart';
import '../theme/music_score_theme.dart';
import 'renderers/bracket_renderer.dart';
import 'renderers/group_renderer.dart';
import 'renderers/slur_renderer.dart';
import 'renderers/rest_renderer.dart';
import '../layout/slur_calculator.dart' show CubicBezierCurve;
import 'staff_coordinate_system.dart';
import 'staff_position_calculator.dart';
import 'smufl_positioning_engine.dart';
import 'staff_renderer.dart';
import 'ink_tracking_canvas.dart';
import 'tab/tab_staff_renderer.dart';
import '../export/display_list_canvas.dart';
import 'stem_decision.dart';

/// Where the time of a [GrandStaffPainter]'s layout went, stage by stage,
/// in milliseconds of wall-clock time.
///
/// Measured once, in the constructor; see [GrandStaffPainter.layoutTimings].
/// Reading it costs nothing and changes nothing in the layout.
@immutable
class GrandStaffLayoutTimings {
  const GrandStaffLayoutTimings({
    required this.measuringMs,
    required this.breakingMs,
    required this.fittingMs,
    required this.finishingMs,
    required this.hidingEmptyStavesMs,
    this.verticalSpacingMs = 0.0,
  });

  /// Measuring every measure's fixed and elastic width for the line breaker.
  final double measuringMs;

  /// Choosing the system breaks: the first plan and every re-plan after a
  /// system that could not be squeezed into the width.
  final double breakingMs;

  /// Laying out each system's staves on the shared time grid at its spacing
  /// scale, with the correction steps and justification.
  final double fittingMs;

  /// Finishing each system (moving unbeamed cross-staff notes to the staff
  /// they are printed on).
  final double finishingMs;

  /// Dropping empty staves from systems (near zero unless
  /// [GrandStaffPainter.hideEmptyStaves] is on).
  final double hidingEmptyStavesMs;

  /// Spacing the staves and systems vertically: measuring the ink each staff
  /// carries, its floating marks placed, and opening the gaps it needs (zero
  /// with [VerticalSpacing.fixed]).
  final double verticalSpacingMs;

  /// The sum of the stages.
  double get totalMs =>
      measuringMs +
      breakingMs +
      fittingMs +
      finishingMs +
      hidingEmptyStavesMs +
      verticalSpacingMs;
}

/// Layout output for one staff in the group.
class _StaffLayout {
  final List<PositionedElement> elements;
  final LayoutEngine engine;
  _StaffLayout(this.elements, this.engine);
}

/// The clef and key signature in force after walking a run of measures.
///
/// This exists because a scan over `Measure.elements` is NOT a scan over the
/// music. ADR-004 deliberately moved mid-measure attribute changes INTO the
/// voices, so a `Clef` written half way through voice 1 of a polyphonic bar
/// lives in `Voice.elements` and is invisible to `Measure.elements`.
///
/// Measured consequence before this class existed (ten polyphonic bars, a
/// bass clef in the middle of voice 1 of bar 3, painter at 400 px, one bar per
/// system): system 2 opened with NO clef at all and systems 3, 4 and 5
/// restated `treble` while the BASS clef was in force — every note from bar 3
/// on was drawn a twelfth out of place, silently.
///
/// [Measure.allElements] yields the measure-level attributes first and then
/// each voice in ascending voice-number order, which is the same order the
/// layout engine consumes, so the LAST clef it yields is the clef that leaves
/// the bar.
class _ClefKeyTracker {
  Clef? clef;
  KeySignature? key;

  /// The meter last declared, carried for the same reason the clef is: a
  /// system that starts at bar `a` does not contain the meter declared at bar
  /// 1, and since ADR-005 action item 8 the layout engine no longer stamps
  /// `Measure.inheritedTimeSignature` onto the caller's bars, so there is
  /// nothing left in the sub-staff to re-derive it from.
  ///
  /// Without this, every wrapped system after the one holding the meter
  /// validated NOTHING: `LayoutEngine` skips capacity validation when it has no
  /// meter, so an over-full bar in system 2..n was silently counted as valid.
  ///
  /// Unlike clef and key this reads `Measure.timeSignature` — the
  /// measure-level `elements` list — because a meter is a bar attribute and
  /// never lives inside a `Voice`; that is also exactly the scan
  /// `LayoutEngine` performs, so the two cannot disagree.
  TimeSignature? timeSignature;

  /// Absorbs one whole measure, voices included.
  void advance(Measure measure) {
    for (final element in measure.allElements) {
      if (element is Clef) {
        clef = element;
      } else if (element is KeySignature) {
        key = element;
      }
    }
    final meter = measure.timeSignature;
    if (meter != null) timeSignature = meter;
  }
}

/// Renders one or more [StaffGroup]s as a unified, vertically-stacked,
/// horizontally-aligned system (a grand staff, an SATB choir, or a full
/// multi-section score). All staves across all groups share one horizontal
/// grid; each group carries its own brace/bracket.
class GrandStaffPainter extends CustomPainter {
  /// The staff groups, top to bottom. A single group is the common grand-staff
  /// case; multiple groups form an orchestral/ensemble score.
  final List<StaffGroup> groups;
  final double staffSpace;
  final SmuflMetadata metadata;
  final MusicScoreTheme theme;
  final double availableWidth;

  /// Baseline-to-baseline vertical distance between adjacent staves with
  /// fixed spacing ([VerticalSpacing.fixed]).
  ///
  /// With adaptive spacing (the default) the staves are at least
  /// [verticalSpacing]'s least distances apart and further where their ink
  /// needs it; [staffOrigin] gives where each one really is.
  final double staffGap;

  /// How the staves of a system and the systems are spaced vertically.
  ///
  /// Adaptive by default: each gap is the least distance of
  /// [VerticalSpacing], grown until the ink above it (marks placed under the
  /// staff included) clears the ink below it, compared column by column. A
  /// painter given an explicit `staffGap` and no spacing keeps the fixed
  /// spacing it always had.
  final VerticalSpacing verticalSpacing;

  /// Whether a staff holding nothing but rests in a system is left out of
  /// that system ("hide empty staves"). The first system always shows every
  /// staff, and the staves of a braced group (a piano) are hidden only
  /// together. See [systemStaves].
  final bool hideEmptyStaves;

  /// Whether the number of the first bar of every system is printed above
  /// it.
  final bool showMeasureNumbers;

  /// Horizontal spacing every system is laid out with.
  /// [SpacingPreferences.legacy] restores the 3.x spacing and line breaking.
  final SpacingPreferences spacingPreferences;

  /// One aligned list of per-staff layouts per system (the group wraps into
  /// systems when it doesn't fit on one line; every staff breaks at the same
  /// measures so barlines line up).
  late final List<List<_StaffLayout>> _systems;

  /// Left padding reserved for the brace/bracket (and group name).
  late final double _bracePad;

  /// Bars in the longest staff: the score's length.
  int get _measureCount => _allStaves
      .map((s) => s.measures.length)
      .fold<int>(0, (a, b) => a > b ? a : b);

  /// All staves across all groups, top to bottom.
  List<Staff> get _allStaves => [for (final g in groups) ...g.staves];

  /// Display number of the bar just before index [a] on [staff]: what a
  /// system starting at [a] counts on from. A staff shorter than the score has
  /// no bar there, so the count runs on past its last bar; looking it up
  /// directly threw while the painter was being built.
  int _numberBefore(Staff staff, int a) {
    if (a == 0) return 0;
    final numbers = _measureNumbers[staff]!;
    final known = numbers[a - 1];
    if (known != null) return known;
    if (numbers.isEmpty) return a;
    return numbers[numbers.length - 1]! + (a - numbers.length);
  }

  /// Display number of every bar, per staff, computed once for the whole
  /// score so each system can continue the count from the bar before it.
  late final Map<Staff, Map<int, int>> _measureNumbers = Map.identity()
    ..addAll({
      for (final staff in _allStaves)
        staff: LayoutEngine.displayMeasureNumbers(staff.measures),
    });

  /// Aligned, positioned elements for one system, per staff (top to bottom).
  ///
  /// Exposed so the shared-time-grid invariant can be checked end to end: two
  /// staves must place events with the same [PositionedElement.onset] at the
  /// same X. Before 2.7.0 they did not — with four quarters against two halves,
  /// beat 3 landed 38 px (more than three staff spaces) apart.
  ///
  /// A cross-staff note is reported on the staff it is PRINTED on, not on the
  /// voice's home staff — otherwise a hit test built from this list misses a
  /// cross-staff notehead by a whole `staffGap`. The unbeamed ones were
  /// already moved at layout time; this relocates the beamed ones, which the
  /// paint pass draws on the target staff but keeps in their home list so the
  /// spanning beam can be drawn from one run.
  @visibleForTesting
  List<List<PositionedElement>> alignedSystem(int systemIndex) =>
      _relocateCrossStaff([
        for (final layout in _systems[systemIndex]) layout.elements,
      ], (_) => true);

  /// The layout engine of every staff of system [systemIndex], after the
  /// staves were aligned on the shared grid and justified: its
  /// `advancedBeamGroups`, `noteXPositions` and `noteYPositions` are what the
  /// staff renderers draw the beams from.
  @visibleForTesting
  List<LayoutEngine> alignedEngines(int systemIndex) => [
    for (final layout in _systems[systemIndex]) layout.engine,
  ];

  /// Number of wrapped systems this painter produced.
  ///
  /// Public because the PDF rasterizer reports it on each page it emits; it was
  /// `@visibleForTesting` when only tests read it.
  int get systemCount => _systems.length;

  /// Y of the staves' middle line in LAYOUT coordinates: every staff is laid
  /// out with its middle line here and moved down by [staffOffset].
  double get _baseline0 => staffSpace * 5.0;

  // --- Tablature staves -----------------------------------------------------
  //
  // A tablature staff is taller than a five-line staff (one line per string,
  // 1.5 spaces apart) and carries its rhythm below it, so the staves of a
  // system can no longer sit a uniform [staffGap] apart. Each tab staff adds
  // what it needs beyond a five-line staff above and below itself; for a
  // score with no tablature every addition is exactly 0.0 and every position
  // is the uniform one, to the bit.

  /// Tablature metrics per staff (null for a notation staff), parallel to
  /// [_allStaves].
  late final List<TabStaffMetrics?> _tabMetrics = [
    for (final staff in _allStaves)
      staff.isTablature
          ? TabStaffMetrics.of(staff, staffSpace, theme.tablature)
          : null,
  ];

  /// Whether any staff is tablature.
  late final bool _hasTab = _tabMetrics.any((m) => m != null);

  /// Extra room above staff [i] beyond a five-line staff's.
  double _extraAbove(int i) {
    final m = _tabMetrics[i];
    final tab = m == null ? 0.0 : math.max(0.0, m.above - staffSpace * 3.0);
    return tab + _chordSymbolRoom[i];
  }

  /// Room for the chord-symbol line over each staff that carries one, and
  /// for the chord diagrams over it when they are drawn, with fixed spacing
  /// ([VerticalSpacing.fixed]): a lead sheet's chord line sits over the
  /// highest notes, and the fixed gap between staves and systems squeezed it
  /// onto the staff above. Adaptive spacing measures the symbols' ink and
  /// opens the gap by itself.
  late final List<double> _chordSymbolRoom = [
    for (final staff in _allStaves)
      verticalSpacing.adaptive ? 0.0 : _chordRoomOf(staff),
  ];

  double _chordRoomOf(Staff staff) {
    var symbols = false;
    var diagrams = false;
    void scan(Iterable<MusicalElement> elements) {
      for (final e in elements) {
        if (e is ChordSymbol &&
            e.visible &&
            e.placement != TextPlacement.below) {
          symbols = true;
          if (e.chordShape != null) diagrams = true;
        }
      }
    }

    for (final m in staff.measures) {
      scan(m.elements);
      if (m is MultiVoiceMeasure) {
        for (final v in m.voices) {
          scan(v.elements);
        }
      }
      if (diagrams) break;
    }
    if (!symbols) return 0.0;
    final showDiagrams = diagrams && theme.chordSymbols.showDiagrams;
    return staffSpace * (showDiagrams ? 7.5 : 2.5);
  }

  /// Extra room below staff [i] beyond a five-line staff's.
  double _extraBelow(int i) {
    final m = _tabMetrics[i];
    return m == null ? 0.0 : math.max(0.0, m.below - staffSpace * 4.0);
  }

  /// Cumulative extra room before staff [i], parallel to [_allStaves].
  late final List<double> _extraBefore = () {
    final out = List<double>.filled(_allStaves.length, 0.0);
    for (var i = 1; i < out.length; i++) {
      out[i] = out[i - 1] + _extraBelow(i - 1) + _extraAbove(i);
    }
    return out;
  }();

  /// How far staff [i] is drawn below the layout's middle line, inside a
  /// system block.
  ///
  /// Equal to `i * staffGap` when no staff is tablature. A tablature staff on
  /// top is taller than a five-line one, so with one there even staff 0 moves
  /// down, by [_extraAbove] of it.
  ///
  /// This is the fixed-spacing offset. With adaptive [verticalSpacing] each
  /// system has its own; [staffOrigin] gives the real position.
  double staffOffset(int i) => i * staffGap + _extraBefore[i] + _extraAbove(0);

  /// [staffOffset] for the staves [staves] (score-wide indices, top to
  /// bottom) drawn as one system: the offset of row [row].
  double _offsetAlong(List<int> staves, int row) {
    var y = _extraAbove(staves.first);
    for (var k = 1; k <= row; k++) {
      y += staffGap + _extraBelow(staves[k - 1]) + _extraAbove(staves[k]);
    }
    return y;
  }

  /// How far row [row] of [system] is drawn below the layout's middle line.
  /// The same as [staffOffset] unless [hideEmptyStaves] left staves out of
  /// that system, when only the staves it shows take room.
  double _rowOffset(int system, int row) {
    final adaptive = _rowOffsets;
    if (adaptive != null) return adaptive[system][row];
    return _fixedRowOffset(system, row);
  }

  /// [_rowOffset] with fixed spacing.
  double _fixedRowOffset(int system, int row) => _staffIndices == null
      ? staffOffset(row)
      : _offsetAlong(_staffIndices![system], row);

  /// Row offsets of every system with adaptive spacing, parallel to
  /// [_systems]; null with fixed spacing (or before they are known).
  List<List<double>>? _rowOffsets;

  /// Tablature metrics of row [row] of [system] (null for notation).
  TabStaffMetrics? _rowTab(int system, int row) =>
      _tabMetrics[_realStaff(system, row)];

  /// [_lineHalf] of row [row] of [system].
  double _rowHalf(int system, int row) => _lineHalf(_realStaff(system, row));

  /// Canvas position of the middle line of [staff] in [system]: x is where
  /// the layout's x = 0 lands (after the brace gutter), y the middle line.
  ///
  /// A layout position `(x, y)` from [alignedSystem] is drawn at
  /// `staffOrigin(system, staff) + Offset(x, y - firstStaffMiddleY)`.
  Offset staffOrigin(int system, int staff) => Offset(
    _bracePad,
    contentTopInset +
        _systemTop(system) +
        _baseline0 +
        _rowOffset(system, staff),
  );

  /// Y of a staff's middle line in layout coordinates (the y the layout
  /// engine treats as the middle of every staff it lays out).
  double get firstStaffMiddleY => _baseline0;

  /// Half the height of staff [i] (middle line to the outer line).
  double _lineHalf(int i) => _tabMetrics[i]?.halfHeight ?? staffSpace * 2;

  /// Whether staff [i] is a tablature staff.
  bool isTablatureStaff(int i) => _tabMetrics[i] != null;

  /// Total painted WIDTH, in the same coordinate space as [totalHeight]: the
  /// right edge of the rightmost element of any staff of any system, plus the
  /// brace/bracket gutter the paint pass translates everything by.
  ///
  /// The host widget must size its canvas from this number, exactly as
  /// `MusicScore` sizes itself from [LayoutEngine.contentWidth]. It did not,
  /// and the music was unreachable: measured with one bar of 2000 thirty-second
  /// notes at `availableWidth` 300, the painter's content reached x = 57,436.2
  /// px inside a `CustomPaint` pinned at 300.0 px with no scrollable anywhere
  /// in the tree — about 99.5% of the bar could not be brought on screen.
  ///
  /// The right edge of an element is `dx + width - leftExtent`, not
  /// `dx + width`, for the reason spelled out on [LayoutEngine.contentWidth]:
  /// part of an element's advance (an accidental, a stem-down cluster's
  /// notehead) hangs to the LEFT of `dx` and would otherwise be counted twice.
  late final double contentWidth = _computeContentWidth();

  double _computeContentWidth() {
    var maxRight = 0.0;
    for (final system in _systems) {
      for (final layout in system) {
        for (final positioned in layout.elements) {
          final element = positioned.element;
          // Painted extent, not advance: a flag hangs past the advance on
          // purpose, and a canvas sized to the advance clips the flag of the
          // last note on a system (0.93 staff spaces of it, measured at
          // staffSpace 48).
          final right =
              positioned.position.dx +
              layout.engine.elementPaintedRightExtent(element);
          if (right > maxRight) maxRight = right;
        }
      }
    }
    return _bracePad + maxRight + staffSpace * 0.5;
  }

  /// Total painted height (all systems stacked), including the headroom the
  /// music actually needs above the top staff and below the bottom one.
  ///
  /// A flat margin cut off high ledger-line notes, boxed rehearsal marks and
  /// multi-verse lyrics; `LayoutEngine.contentTopOverflow` /
  /// `contentBottomOverflow` measure the real reach.
  double get totalHeight =>
      _systemTop(_systems.length) +
      staffSpace * 2.0 +
      contentTopInset +
      _contentBottomInset;

  /// Extra space reserved above the first staff. The paint pass shifts the
  /// whole drawing down by this much.
  late final double contentTopInset = math.max(
    _maxOverflow((engine, elements) => engine.contentTopOverflow(elements)),
    _topNeed,
  );

  late final double _contentBottomInset = math.max(
    _maxOverflow((engine, elements) => engine.contentBottomOverflow(elements)),
    _bottomNeed,
  );

  /// Headroom the measured ink of the first system (its marks included)
  /// needs above the canvas origin, and the room the last system's needs
  /// below the end of its block; zero with fixed spacing.
  double _topNeed = 0.0;
  double _bottomNeed = 0.0;

  double _maxOverflow(
    double Function(LayoutEngine, List<PositionedElement>) measure,
  ) {
    var worst = 0.0;
    for (var s = 0; s < _systems.length; s++) {
      final system = _systems[s];
      for (var i = 0; i < system.length; i++) {
        // A tablature staff's reach is in its own metrics (see
        // [_extraAbove]); the engine measures it by pitch, which on a tab
        // staff says nothing about where the ink is.
        if (_hasTab && _rowTab(s, i) != null) continue;
        final layout = system[i];
        final value = measure(layout.engine, layout.elements);
        if (value > worst) worst = value;
      }
    }
    return worst;
  }

  /// Baseline-to-baseline distance between the tops of consecutive systems,
  /// with fixed spacing. With adaptive spacing systems differ in height:
  /// [systemBlockTop] gives where each one starts.
  double get systemBlockHeight =>
      (_allStaves.length - 1) * staffGap +
      _extraBefore.last +
      _extraAbove(0) +
      _extraBelow(_allStaves.length - 1) +
      staffSpace * 4.0 + // bottom staff lower half + margin
      staffSpace * 6.0; // inter-system gap

  GrandStaffPainter({
    StaffGroup? staffGroup,
    List<StaffGroup>? groups,
    required this.staffSpace,
    required this.metadata,
    required this.theme,
    required this.availableWidth,
    double? staffGap,
    VerticalSpacing? verticalSpacing,
    this.hideEmptyStaves = false,
    this.showMeasureNumbers = true,
    SpacingPreferences? spacingPreferences,
  }) : spacingPreferences = spacingPreferences ?? SpacingPreferences.normal,
       assert(
         staffGroup != null || groups != null,
         'Provide either staffGroup or groups',
       ),
       groups = groups ?? [staffGroup!],
       verticalSpacing =
           verticalSpacing ??
           (staffGap != null
               ? const VerticalSpacing.fixed()
               : const VerticalSpacing()),
       staffGap = staffGap ?? staffSpace * 11.0 {
    _bracePad = staffSpace * 2.2;
    // Now, not on first read: a lazy signature first read by shouldRepaint
    // AFTER an edit would hash the edited score for the OLD painter too, and
    // the two would compare equal.
    contentSignature = staffGroupsSignature(this.groups);
    _breakAndLayout();
    final hiding = Stopwatch()..start();
    _hideEmptyStaves();
    hiding.stop();
    final spacing = Stopwatch()..start();
    _spaceVertically();
    spacing.stop();
    _layoutTimings = GrandStaffLayoutTimings(
      measuringMs: _ms(_measuring),
      breakingMs: _ms(_breaking),
      fittingMs: _ms(_fitting),
      finishingMs: _ms(_finishing),
      hidingEmptyStavesMs: _ms(hiding),
      verticalSpacingMs: _ms(spacing),
    );
  }

  /// Where the constructor's layout time went, stage by stage (for
  /// benchmarks and profiling; the engraving bench reports it).
  GrandStaffLayoutTimings get layoutTimings => _layoutTimings;
  late final GrandStaffLayoutTimings _layoutTimings;

  static double _ms(Stopwatch watch) => watch.elapsedMicroseconds / 1000.0;

  // Stage clocks of [_breakAndLayout], read once into [layoutTimings].
  final Stopwatch _measuring = Stopwatch();
  final Stopwatch _breaking = Stopwatch();
  final Stopwatch _fitting = Stopwatch();
  final Stopwatch _finishing = Stopwatch();

  // --- Hidden staves ------------------------------------------------------

  /// Score-wide index of each staff of each system, parallel to [_systems].
  /// Null when every system shows every staff.
  List<List<int>>? _staffIndices;

  /// Y of the top of each system's block (and, last, the end of the last
  /// one), when staves are hidden and blocks differ in height.
  List<double>? _systemTops;

  /// Score-wide indices (into the flattened staves of [groups]) of the
  /// staves system [index] shows, top to bottom. Every staff, unless
  /// [hideEmptyStaves] left some out.
  List<int> systemStaves(int index) => List.unmodifiable(
    _staffIndices?[index] ?? [for (var i = 0; i < _allStaves.length; i++) i],
  );

  /// Score-wide index of the [visible]-th staff drawn in [system].
  int _realStaff(int system, int visible) =>
      _staffIndices == null ? visible : _staffIndices![system][visible];

  /// Top of system [system]'s block, in painter coordinates before the top
  /// inset; [_systems.length] gives the bottom of the last block.
  double _systemTop(int system) =>
      _systemTops == null ? system * systemBlockHeight : _systemTops![system];

  /// Whether staff [staffIndex] has a note or chord anywhere in measures
  /// [a]..[b].
  bool _staffHasNotes(int staffIndex, int a, int b) {
    final staff = _allStaves[staffIndex];
    bool sounds(MusicalElement e) =>
        e is Note || e is Chord || (e is Tuplet && e.elements.any(sounds));
    for (var i = a; i <= b && i < staff.measures.length; i++) {
      if (staff.measures[i].allElements.any(sounds)) return true;
    }
    return false;
  }

  void _hideEmptyStaves() {
    if (!hideEmptyStaves || _systems.length < 2 || _allStaves.length < 2) {
      return;
    }
    final indices = <List<int>>[];
    var anyHidden = false;
    for (var s = 0; s < _systems.length; s++) {
      final keep = <int>[];
      if (s == 0) {
        keep.addAll([for (var i = 0; i < _allStaves.length; i++) i]);
      } else {
        final range = _ranges[s];
        var start = 0;
        for (final group in groups) {
          final members = [
            for (var i = start; i < start + group.staves.length; i++) i,
          ];
          final sounding = [
            for (final i in members)
              if (_staffHasNotes(i, range.start, range.end)) i,
          ];
          if (group.bracket == BracketType.brace && sounding.isNotEmpty) {
            keep.addAll(members); // a grand staff is never split
          } else {
            keep.addAll(sounding);
          }
          start += group.staves.length;
        }
        // A system of rests everywhere still shows its top staff.
        if (keep.isEmpty) keep.add(0);
      }
      if (keep.length != _allStaves.length) anyHidden = true;
      indices.add(keep);
    }
    if (!anyHidden) return;
    _staffIndices = indices;
    for (var s = 0; s < _systems.length; s++) {
      final all = _systems[s];
      _systems[s] = [for (final i in indices[s]) all[i]];
    }
    final tops = <double>[0.0];
    for (var s = 0; s < _systems.length; s++) {
      tops.add(tops[s] + _blockHeightOf(indices[s]));
    }
    _systemTops = tops;
  }

  /// Block height of a system showing [staves] (score-wide indices, top to
  /// bottom); see [systemBlockHeight].
  double _blockHeightOf(List<int> staves) =>
      _offsetAlong(staves, staves.length - 1) +
      _extraBelow(staves.last) +
      staffSpace * 4.0 +
      staffSpace * 6.0;

  // --- Vertical spacing ---------------------------------------------------
  //
  // With adaptive [verticalSpacing], the distance between two staves (and
  // between two systems) follows the ink. The marks that float outside the
  // staff are placed at paint time, against the staff's real ink, so the
  // spacing is decided by painting each system once on a measuring canvas
  // first: every staff is drawn and its marks placed into an OPEN gap, as if
  // nothing were above or below it. The top and bottom outline of the ink
  // each staff then carries is compared, column by column, with its
  // neighbour's, and the gap is opened as far as the two need. The real
  // paint places the marks again with the neighbours where they now are; the
  // room was made for exactly those marks, so they land where they were
  // measured. Ties and slurs are shaped on the measuring pass and drawn from
  // the cache afterwards, so they cannot change either. Deterministic: the
  // same score gives the same gaps.
  //
  // See doc/engraving/vertical-spacing.md.

  /// Index of the group of every score-wide staff.
  late final List<int> _groupOfStaff = [
    for (var g = 0; g < groups.length; g++)
      for (var k = 0; k < groups[g].staves.length; k++) g,
  ];

  /// Least clear room, in staff spaces, between score-wide staves [upper] and
  /// [lower] drawn one above the other.
  double _leastClearRoom(int upper, int lower) {
    final g = _groupOfStaff[upper];
    if (g != _groupOfStaff[lower]) return verticalSpacing.partDistance;
    return groups[g].bracket == BracketType.brace
        ? verticalSpacing.grandStaffDistance
        : verticalSpacing.groupDistance;
  }

  /// Whether system [system] is drawn from its measuring pass: laid out by
  /// its measured ink, with nothing spanning two of its staves (cross-staff
  /// slurs and beams are placed once the gap is known, and the marks around
  /// them with them, at every paint).
  bool _isReplayable(int system) => _replayable?[system] ?? false;
  List<bool>? _replayable;

  /// The measuring pass's recording of every staff of the replayable
  /// systems, in the staff's own coordinates (null for a tablature staff and
  /// for a system that is not replayable). [paint] draws them where the
  /// staves end up instead of drawing and placing everything again; a
  /// recording for a vector export ([DisplayListCanvas]) is drawn live, the
  /// same way.
  List<List<ui.Picture?>?>? _pictures;

  /// Draws every system live, as a vector export does, instead of from the
  /// measuring pass's recordings: for tests that check the two agree.
  @visibleForTesting
  bool debugPaintLive = false;

  /// The measured outlines of every row of every system (null for a row
  /// with no measured ink: a tablature staff), parallel to [_systems].
  List<List<({VerticalContour top, VerticalContour bottom})?>>? _contours;

  void _spaceVertically() {
    if (!verticalSpacing.adaptive ||
        metadata.isNotLoaded ||
        _systems.isEmpty ||
        !theme.markPlacement.enabled) {
      return;
    }
    final sp = staffSpace;
    final resolution = sp / 4;
    final n = _systems.length;
    final measuring = InkTrackingCanvas(
      inner: null,
      metadata: metadata,
      resolution: resolution,
    )..tracking = false;
    final size = Size(availableWidth, sp * 12);
    final replayable = List<bool>.filled(n, false);
    final pictures = List<List<ui.Picture?>?>.filled(n, null);
    final inks = <List<InkProfile?>>[];
    for (var s = 0; s < n; s++) {
      final layouts = _systems[s];
      replayable[s] =
          _crossStaffSlurs(layouts, s).isEmpty &&
          [
            for (var i = 0; i < layouts.length; i++)
              _crossStaffNotesOf(layouts, i),
          ].every((notes) => notes.isEmpty);
      final recorders = replayable[s]
          ? [
              for (var i = 0; i < layouts.length; i++)
                _rowTab(s, i) == null ? ui.PictureRecorder() : null,
            ]
          : null;
      final marks = _drawSystem(
        measuring,
        size,
        layouts,
        _baseline0,
        system: s,
        measure: true,
        rowCanvases: recorders == null
            ? null
            : [for (final r in recorders) r == null ? measuring : Canvas(r)],
      );
      if (recorders != null) {
        pictures[s] = [for (final r in recorders) r?.endRecording()];
      }
      inks.add([for (final m in marks) m?.ink]);
    }
    _replayable = replayable;
    _pictures = pictures;
    var columns = 0;
    for (final system in inks) {
      for (final ink in system) {
        if (ink != null && ink.columnCount > columns) columns = ink.columnCount;
      }
    }
    // Every outline as wide as the widest, an empty column holding the
    // staff's own outer line.
    final contours = [
      for (var s = 0; s < n; s++)
        [
          for (var k = 0; k < inks[s].length; k++)
            if (inks[s][k] case final ink?)
              () {
                final half = _rowHalf(s, k);
                final topLine = _baseline0 - half;
                final bottomLine = _baseline0 + half;
                final tops = ink.topContour, bottoms = ink.bottomContour;
                return (
                  top: VerticalContour([
                    for (var c = 0; c < columns; c++)
                      c < tops.length && tops[c] < topLine ? tops[c] : topLine,
                  ], resolution: resolution),
                  bottom: VerticalContour([
                    for (var c = 0; c < columns; c++)
                      c < bottoms.length && bottoms[c] > bottomLine
                          ? bottoms[c]
                          : bottomLine,
                  ], resolution: resolution),
                );
              }()
            else
              null,
        ],
    ];
    _contours = contours;
    final window = (verticalSpacing.horizontalPadding * sp / resolution).ceil();

    final offsets = <List<double>>[];
    for (var s = 0; s < n; s++) {
      final rows = _systems[s].length;
      final row = List<double>.filled(rows, 0.0);
      if (rows > 0) row[0] = _fixedRowOffset(s, 0);
      for (var k = 1; k < rows; k++) {
        final a = contours[s][k - 1], b = contours[s][k];
        var step = _fixedRowOffset(s, k) - _fixedRowOffset(s, k - 1);
        if (a != null && b != null) {
          final upper = _realStaff(s, k - 1), lower = _realStaff(s, k);
          step =
              _leastClearRoom(upper, lower) * sp +
              _lineHalf(upper) +
              _lineHalf(lower);
          final need = VerticalContour.clearance(
            a.bottom,
            b.top,
            padding: verticalSpacing.staffPadding * sp,
            window: window,
          );
          if (need > step) step = need;
        }
        row[k] = row[k - 1] + step;
      }
      offsets.add(row);
    }
    _rowOffsets = offsets;

    // The end of a system's block: as with fixed spacing, the bottom staff's
    // lower half and 6 staff spaces after its last staff.
    double blockEnd(int s, double top) {
      final last = offsets[s].length - 1;
      return top +
          offsets[s][last] +
          _extraBelow(_realStaff(s, last)) +
          sp * 4.0 +
          sp * 6.0;
    }

    final tops = <double>[0.0];
    for (var s = 1; s < n; s++) {
      final previous = s - 1;
      final last = offsets[previous].length - 1;
      var top = blockEnd(previous, tops[previous]);
      final a = contours[previous][last], b = contours[s][0];
      if (a != null && b != null) {
        // Line to line, the least distance between systems.
        top =
            tops[previous] +
            offsets[previous][last] +
            _rowHalf(previous, last) +
            verticalSpacing.systemDistance * sp +
            _rowHalf(s, 0) -
            offsets[s][0];
        final need = VerticalContour.clearance(
          a.bottom,
          b.top,
          padding: verticalSpacing.systemPadding * sp,
          window: window,
        );
        final byInk =
            tops[previous] + offsets[previous][last] + need - offsets[s][0];
        if (byInk > top) top = byInk;
      }
      tops.add(top);
    }
    tops.add(blockEnd(n - 1, tops[n - 1]));
    _systemTops = tops;

    final first = contours[0].isEmpty ? null : contours[0][0];
    if (first != null) {
      _topNeed = math.max(0.0, -(offsets[0][0] + first.top.min));
    }
    final lastRow = offsets[n - 1].length - 1;
    final last = lastRow < 0 ? null : contours[n - 1][lastRow];
    if (last != null) {
      _bottomNeed = math.max(
        0.0,
        tops[n - 1] +
            offsets[n - 1][lastRow] +
            last.bottom.max -
            tops[n] -
            sp * 2,
      );
    }
  }

  /// Y, in this painter's canvas, where system [index]'s block starts; for
  /// [index] equal to [systemCount], where the last one ends. A system's ink
  /// stays inside its block, except above the first system and below the
  /// last, where the canvas has its insets.
  double systemBlockTop(int index) => contentTopInset + _systemTop(index);

  /// How far the ink of system [index] reaches above the top line of its
  /// first staff ([above]) and below the bottom line of its last staff
  /// ([below]), per column of [resolution] pixels from the left edge of the
  /// music (0 where nothing reaches past the line), with its floating marks
  /// placed. Null with fixed spacing, where the ink is not measured.
  ({List<double> above, List<double> below, double resolution})? systemContours(
    int index,
  ) {
    final contours = _contours;
    if (contours == null || index < 0 || index >= contours.length) {
      return null;
    }
    final rows = contours[index];
    if (rows.isEmpty) return null;
    final first = rows.first, last = rows.last;
    if (first == null || last == null) return null;
    final topLine = _baseline0 - _rowHalf(index, 0);
    final bottomLine = _baseline0 + _rowHalf(index, rows.length - 1);
    return (
      above: [for (final v in first.top.values) math.max(0.0, topLine - v)],
      below: [
        for (final v in last.bottom.values) math.max(0.0, v - bottomLine),
      ],
      resolution: first.top.resolution,
    );
  }

  // --- One system at a time (page layout) --------------------------------

  /// Whether system [index] must start a new page: its first bar carries
  /// [MeasureBreak.page] on any staff.
  bool systemStartsPage(int index) {
    if (index <= 0 || index >= _ranges.length) return false;
    final bar = _ranges[index].start;
    for (final staff in _allStaves) {
      if (bar < staff.measures.length &&
          staff.measures[bar].breakBefore == MeasureBreak.page) {
        return true;
      }
    }
    return false;
  }

  /// Vertical extent of system [index], in pixels: how far its ink reaches
  /// above its top staff line ([above]), from that line to the bottom line of
  /// its last staff ([staffSpan]), and below that line ([below]).
  ({double above, double staffSpan, double below}) systemExtent(int index) {
    final layouts = _systems[index];
    final last = layouts.length - 1;
    final firstTab = _rowTab(index, 0);
    final lastTab = _rowTab(index, last);
    // A tablature staff's ink is in its own metrics; the engine measures by
    // pitch, which on a tab staff says nothing about where the ink is.
    final topAbove = firstTab != null
        ? firstTab.above
        : layouts.first.engine.inkExtent(layouts.first.elements).above;
    final bottomBelow = lastTab != null
        ? lastTab.below
        : layouts.last.engine.inkExtent(layouts.last.elements).below;
    final topHalf = _rowHalf(index, 0);
    final bottomHalf = _rowHalf(index, last);
    var above = topAbove - topHalf;
    var below = bottomBelow - bottomHalf;
    // With adaptive spacing the ink was measured, marks included.
    final measured = systemContours(index);
    if (measured != null) {
      for (final v in measured.above) {
        if (v > above) above = v;
      }
      for (final v in measured.below) {
        if (v > below) below = v;
      }
    }
    // The bar number sits above the top staff.
    if (showMeasureNumbers && index > 0 && above < staffSpace * 2.5) {
      above = staffSpace * 2.5;
    }
    return (
      above: math.max(0.0, above),
      staffSpan:
          _rowOffset(index, last) - _rowOffset(index, 0) + topHalf + bottomHalf,
      below: math.max(0.0, below),
    );
  }

  /// Y, in this painter's canvas (the coordinates [paint], [noteTapAt] and
  /// [playheadAt] use), of the top line of system [index]'s first staff.
  double systemTopLineY(int index) =>
      contentTopInset + _systemTop(index) + _topLineIn(index);

  /// Y of the top line of system [index]'s first staff inside its block.
  double _topLineIn(int index) =>
      _baseline0 + _rowOffset(index, 0) - _rowHalf(index, 0);

  /// Paints system [index] alone, with the top line of its first staff at
  /// y = 0 and the brace gutter starting at x = 0 (the music starts the
  /// gutter's width to the right, as in [paint]).
  void paintSystem(Canvas canvas, Size size, int index) {
    if (metadata.isNotLoaded || index < 0 || index >= _systems.length) return;
    canvas.save();
    canvas.translate(_bracePad, -_topLineIn(index));
    final rec = DisplayListCanvas.of(canvas);
    rec?.beginElement('system', data: {'system': '$index'});
    final pictures = rec == null && !debugPaintLive
        ? (_pictures?[index])
        : null;
    if (pictures != null) {
      _replaySystem(canvas, size, index, pictures, _baseline0);
    } else {
      _paintSystem(canvas, size, _systems[index], _baseline0, system: index);
    }
    rec?.endElement();
    canvas.restore();
  }

  /// First and last measure index of each system, parallel to [_systems].
  late final List<({int start, int end})> _ranges;

  /// Spacing scale each system was laid out at, parallel to [_systems]: 1 is
  /// natural spacing, below 1 squeezed, above 1 stretched.
  late final List<double> _scales;

  /// Spacing scale of every system (see `LayoutEngine.spacingScale`), in
  /// order. Every system but the last is justified: squeezed or stretched to
  /// end exactly at the right edge of [availableWidth].
  List<double> get systemScales => List.unmodifiable(_scales);

  /// First and last measure index (inclusive) of every system, in order.
  List<({int start, int end})> get systemRanges => List.unmodifiable(_ranges);

  // --- Pagination -----------------------------------------------------------

  /// Splits the systems into pages no taller than [maxHeight], cut between
  /// systems, so a page holds whole systems only.
  ///
  /// Each page is a band of this painter's canvas: [top] and [height] in its
  /// coordinates. Bands are cut halfway between one system's bottom staff
  /// line and the next system's top line, not at the system BLOCK boundary:
  /// a block starts three spaces above its top line, so notes on ledger
  /// lines above the staff reach into the block before. Cut on the block
  /// boundary, a page showed the next system's high notes along its bottom
  /// edge and the next page lost them off its top. The first band also holds
  /// the headroom above the first system plus [firstPageReserve] (room for a
  /// title); the last runs to the bottom of the canvas. A system taller than
  /// a page gets a page of its own rather than being split.
  List<({int firstSystem, int systemCount, double top, double height})> pages({
    required double maxHeight,
    double firstPageReserve = 0.0,
  }) {
    final n = _systems.length;
    if (n == 0) return const [];
    // Canvas y between system i - 1 and system i; 0 and totalHeight at the
    // ends.
    double cut(int i) => _bandCut(i);

    final result =
        <({int firstSystem, int systemCount, double top, double height})>[];
    var first = 0;
    while (first < n) {
      final reserve = first == 0 ? firstPageReserve : 0.0;
      var count = 1;
      while (first + count < n &&
          cut(first + count + 1) - cut(first) + reserve <= maxHeight) {
        count++;
      }
      result.add((
        firstSystem: first,
        systemCount: count,
        top: cut(first),
        height: cut(first + count) - cut(first),
      ));
      first += count;
    }
    return result;
  }

  /// Canvas y between system [i] - 1 and system [i] where [pages] cuts a
  /// band (0 and [totalHeight] at the ends).
  double _bandCut(int i) {
    final n = _systems.length;
    if (i <= 0) return 0.0;
    if (i >= n) return totalHeight;
    final last = _systems[i - 1].length - 1;
    final previousBottom =
        contentTopInset +
        _systemTop(i - 1) +
        _rowOffset(i - 1, last) +
        _baseline0 +
        (_rowTab(i - 1, last)?.below ?? staffSpace * 2);
    final nextTop =
        contentTopInset +
        _systemTop(i) +
        _baseline0 +
        _rowOffset(i, 0) -
        (_rowTab(i, 0)?.above ?? staffSpace * 2);
    // With measured outlines, cut in the middle of the free band between
    // the lowest ink of one system and the highest of the next, when there
    // is one: a lyric line hanging under a system stays on its page.
    final contours = _contours;
    if (contours != null) {
      final lower = contours[i - 1][last], upper = contours[i][0];
      if (lower != null && upper != null) {
        final inkBottom =
            contentTopInset +
            _systemTop(i - 1) +
            _rowOffset(i - 1, last) +
            lower.bottom.max;
        final inkTop =
            contentTopInset + _systemTop(i) + _rowOffset(i, 0) + upper.top.min;
        if (inkBottom < inkTop) return (inkBottom + inkTop) / 2;
      }
    }
    return (previousBottom + nextTop) / 2;
  }

  /// Index of the system holding bar [measureIndex], or null when no system
  /// does.
  int? systemOfMeasure(int measureIndex) {
    for (var i = 0; i < _ranges.length; i++) {
      if (measureIndex >= _ranges[i].start && measureIndex <= _ranges[i].end) {
        return i;
      }
    }
    return null;
  }

  // --- Playhead -------------------------------------------------------------

  /// Where a playback cursor for [position] stands, in canvas coordinates: its
  /// x, and the top and bottom of the system it spans (every staff, a space
  /// past the outer lines). Null when the position names no laid-out bar.
  ///
  /// The x glides between the bar's rhythmic events on the shared grid, so
  /// it reaches each note — on any staff — as that note starts to sound.
  ({double x, double top, double bottom})? playheadAt(
    PlaybackPosition position,
  ) {
    for (var system = 0; system < _ranges.length; system++) {
      final range = _ranges[system];
      if (position.measureIndex < range.start ||
          position.measureIndex > range.end) {
        continue;
      }
      final local = position.measureIndex - range.start;
      final line = [for (final layout in _systems[system]) ...layout.elements];
      final bar = [
        for (final e in line)
          if (e.measureIndex == local) e,
      ];
      final x = playheadX(
        bar,
        offset: position.offsetInMeasure,
        measureLength: position.measureLength,
        // The whole system: a bar may be closed by the NEXT bar's barline.
        closingX: closingBarlineX(line, local),
      );
      if (x == null) return null;
      final top =
          contentTopInset +
          _systemTop(system) +
          _baseline0 +
          _rowOffset(system, 0) -
          (_hasTab ? _rowHalf(system, 0) + staffSpace : staffSpace * 3);
      final lastStaff = _systems[system].length - 1;
      final bottom =
          contentTopInset +
          _systemTop(system) +
          _rowOffset(system, lastStaff) +
          _baseline0 +
          (_hasTab ? _rowHalf(system, lastStaff) + staffSpace : staffSpace * 3);
      return (x: _bracePad + x, top: top, bottom: bottom);
    }
    return null;
  }

  // --- Hit testing ----------------------------------------------------------

  /// One [ScoreHitTester] per staff of a system, built on first use.
  final Map<int, List<ScoreHitTester>> _testers = {};

  List<ScoreHitTester> _testersFor(int systemIndex) =>
      _testers.putIfAbsent(systemIndex, () {
        final lists = alignedSystem(systemIndex);
        final layouts = _systems[systemIndex];
        return [
          for (var i = 0; i < lists.length; i++)
            ScoreHitTester(
              elements: lists[i],
              staffSpace: staffSpace,
              engine: layouts[i].engine,
            ),
        ];
      });

  /// The system under [point] and [point] in that system's own coordinates
  /// (the space every staff layout is in before the paint pass translates
  /// it), or null on an empty painter.
  ({int system, Offset local})? _locate(Offset point) {
    if (_systems.isEmpty) return null;
    final x = point.dx - _bracePad;
    final y = point.dy - contentTopInset;
    final tops = _systemTops;
    int system;
    if (tops == null) {
      system = (y / systemBlockHeight).floor().clamp(0, _systems.length - 1);
    } else if (_contours != null) {
      // The bands [pages] cuts: a tap on a page lands in a system of that
      // page.
      system = 0;
      while (system < _systems.length - 1 && point.dy >= _bandCut(system + 1)) {
        system++;
      }
    } else {
      system = 0;
      while (system < _systems.length - 1 && y >= tops[system + 1]) {
        system++;
      }
    }
    return (system: system, local: Offset(x, y - _systemTop(system)));
  }

  /// The note under [point] (canvas coordinates, as a `GestureDetector`
  /// around this painter's `CustomPaint` reports them), resolved through
  /// [ScoreHitTester] on every staff of the system and taking the nearest.
  /// [tolerance] is in pixels; it defaults to one staff space.
  ScoreNoteTap? noteTapAt(
    Offset point, {
    Offset? globalPosition,
    double? tolerance,
  }) {
    final located = _locate(point);
    if (located == null) return null;
    final testers = _testersFor(located.system);
    final layouts = _systems[located.system];
    ({ScoreHit hit, int staff, Offset local})? best;
    ({Note note, double distance, int staff, int measureIndex})? tabBest;
    for (var i = 0; i < testers.length; i++) {
      final local = located.local - Offset(0, _rowOffset(located.system, i));
      final tab = _rowTab(located.system, i);
      if (tab != null) {
        // A fret number sits on its STRING, not where the pitch would put a
        // notehead, so the notation hit tester cannot find it.
        final tabHit = _tabRenderer(_realStaff(located.system, i), _baseline0)
            .hitTest(
              layouts[i].elements,
              layouts[i].engine,
              local,
              tolerance: tolerance ?? staffSpace,
            );
        if (tabHit != null &&
            (tabBest == null || tabHit.distance < tabBest.distance)) {
          tabBest = (
            note: tabHit.note,
            distance: tabHit.distance,
            staff: i,
            measureIndex: tabHit.event.measureIndex,
          );
        }
        continue;
      }
      final hit = testers[i].hitTest(local, tolerance: tolerance ?? staffSpace);
      if (hit == null) continue;
      if (best == null || hit.distance < best.hit.distance) {
        best = (hit: hit, staff: i, local: local);
      }
    }
    var note = best == null
        ? null
        : noteForHit(best.hit, layouts[best.staff].engine, best.local);
    var measureIndex = best?.hit.measureIndex;
    var staffIndex = best?.staff;
    if (tabBest != null &&
        (best == null || tabBest.distance < best.hit.distance)) {
      note = tabBest.note;
      measureIndex = tabBest.measureIndex;
      staffIndex = tabBest.staff;
    }

    // Every note of a cross-staff beam group is drawn by
    // [_drawCrossStaffBeams], not by its staff's renderer: its head on the
    // staff it is printed on and its stem running to the group's beam, which
    // can sit anywhere between (or past) the staves. The per-staff testers
    // know none of that — a relocated note lives in its home engine, so the
    // destination's tester guessed a 3.5-space up-stem. Test those notes
    // against the geometry the paint pass actually uses.
    final reach = tolerance ?? staffSpace;
    var bestDistance = math.min(
      best?.hit.distance ?? double.infinity,
      tabBest?.distance ?? double.infinity,
    );
    final p = located.local;
    for (final group in _crossStaffBeamGeometry(
      _systems[located.system],
      _baseline0,
      located.system,
    )) {
      final beamY = group.beamY;
      if (beamY == null) continue;
      for (final head in group.points) {
        final box = Rect.fromLTRB(
          head.x - staffSpace * 0.2,
          math.min(head.y - staffSpace * 0.7, beamY - staffSpace * 0.25),
          head.x + staffSpace * 1.4,
          math.max(head.y + staffSpace * 0.7, beamY + staffSpace * 0.25),
        );
        final dx = p.dx < box.left
            ? box.left - p.dx
            : (p.dx > box.right ? p.dx - box.right : 0.0);
        final dy = p.dy < box.top
            ? box.top - p.dy
            : (p.dy > box.bottom ? p.dy - box.bottom : 0.0);
        final distance = math.sqrt(dx * dx + dy * dy);
        if (distance <= reach && distance < bestDistance) {
          bestDistance = distance;
          note = head.note;
          measureIndex = head.measureIndex;
          staffIndex = head.staff;
        }
      }
    }

    // An UN-beamed cross-staff note is moved onto its destination staff at
    // layout time and drawn there by the ordinary renderer, but that staff's
    // engine has no geometry for it, so its tester always guessed an UP-stem.
    // The renderer decides the stem as `NoteRenderer` does — the layout's
    // voice, else the note's, else its position on THIS staff — so a note
    // above the middle line has a down-stem nobody could tap. Test it the way
    // it is drawn.
    final lists = [for (final l in _systems[located.system]) l.elements];
    final beamed = <Note>{
      for (final group in _crossStaffBeamGeometry(
        _systems[located.system],
        _baseline0,
        located.system,
      ))
        if (group.beamY != null)
          for (final head in group.points) head.note,
    };
    for (var target = 0; target < lists.length; target++) {
      for (final pe in lists[target]) {
        final e = pe.element;
        if (e is! Note || e.crossStaffMove == 0 || beamed.contains(e)) continue;
        final position = StaffPositionCalculator.calculate(
          e.pitch,
          _clefAtX(lists[target], pe.position.dx),
          extraOctaveShift: _octaveShiftOf(e),
        );
        final voice = stemVoiceFor(pe.stemDirection, pe.voiceNumber, e.voice);
        final stemUp = voice != null
            ? voice.isOdd
            : StaffPositionCalculator.stemUpFor(position);
        final headY =
            _baseline0 +
            _rowOffset(located.system, target) -
            position * staffSpace / 2;
        final middle = _baseline0 + _rowOffset(located.system, target);
        // A stem is 3.5 spaces, and reaches the middle line from a ledger note.
        final stemEnd = stemUp
            ? math.min(headY - staffSpace * 3.5, middle)
            : math.max(headY + staffSpace * 3.5, middle);
        final box = Rect.fromLTRB(
          pe.position.dx - staffSpace * 0.2,
          math.min(headY - staffSpace * 0.7, stemEnd),
          pe.position.dx + staffSpace * 1.4,
          math.max(headY + staffSpace * 0.7, stemEnd),
        );
        final dx = p.dx < box.left
            ? box.left - p.dx
            : (p.dx > box.right ? p.dx - box.right : 0.0);
        final dy = p.dy < box.top
            ? box.top - p.dy
            : (p.dy > box.bottom ? p.dy - box.bottom : 0.0);
        final distance = math.sqrt(dx * dx + dy * dy);
        if (distance <= reach && distance < bestDistance) {
          bestDistance = distance;
          note = e;
          measureIndex = pe.measureIndex;
          staffIndex = target;
        }
      }
    }

    if (note == null || measureIndex == null || staffIndex == null) {
      return null;
    }
    return ScoreNoteTap(
      note: note,
      measureIndex: _ranges[located.system].start + measureIndex,
      staffIndex: _realStaff(located.system, staffIndex),
      localPosition: point,
      globalPosition: globalPosition ?? point,
    );
  }

  /// The bar whose horizontal span contains [point], on the staff whose
  /// middle line is nearest it. Null left of the first bar of the system.
  ScoreMeasureTap? measureTapAt(Offset point, {Offset? globalPosition}) {
    final located = _locate(point);
    if (located == null) return null;
    final lists = alignedSystem(located.system);
    if (lists.isEmpty) return null;
    final staff = _hasTab || _rowOffsets != null
        ? _nearestStaff(located.system, located.local.dy, lists.length)
        : ((located.local.dy - _baseline0) / staffGap).round().clamp(
            0,
            lists.length - 1,
          );
    final local = measureIndexAtX(
      lists[staff],
      located.local.dx,
      engine: _systems[located.system][staff].engine,
    );
    if (local == null) return null;
    final index = _ranges[located.system].start + local;
    final realStaff = _realStaff(located.system, staff);
    final staffModel = _allStaves[realStaff];
    return ScoreMeasureTap(
      measureIndex: index,
      measureNumber:
          _measureNumbers[staffModel]![index] ??
          _numberBefore(staffModel, index + 1),
      staffIndex: realStaff,
      localPosition: point,
      globalPosition: globalPosition ?? point,
    );
  }

  /// Lays out + aligns one system's measures (inclusive [a]..[b]) across
  /// staves at spacing [scale], before cross-staff relocation.
  List<_StaffLayout> _layoutAligned(int a, int b, double scale) {
    final layouts = [
      for (final staff in _allStaves)
        _layoutSubStaff(
          _systemStaff(staff, a, b),
          // The number of the bar before the system, not its index: a pickup
          // is not counted, so on a staff that opens with one the two differ.
          measureOffset: _numberBefore(staff, a),
          // Only the last system ends the piece.
          continuesAfter: b < _measureCount - 1,
          spacingScale: scale,
          // Equal durations get equal space across the whole system and
          // every staff: one reference, the system's shortest value.
          spacingReference: _systemReference(a, b),
        ),
    ];
    _alignStaves(layouts);
    return layouts;
  }

  /// Moves the unbeamed cross-staff notes of an aligned system onto the
  /// staff they are printed on (see below).
  List<_StaffLayout> _finishSystem(List<_StaffLayout> layouts) {
    // An UNBEAMED cross-staff note is moved onto the staff it was sent to, so
    // the ordinary staff renderer draws it there with its stem, flag, ledger
    // lines and accidental. Beamed cross-staff groups keep their home list —
    // `_drawCrossStaffBeams` needs the whole run in one place to draw the beam
    // that spans the two staves — and are relocated for REPORTING only, in
    // [alignedSystem].
    // ADR-005: the beam decision is a VALUE on the engine, not a field on the
    // note. `note.beam` alone carries only the AUTHOR's hint, and the engine
    // stopped writing its own answer back into the model in 2.7.2 — so reading
    // the field here classified every automatically beamed note as UNBEAMED
    // and relocated it out of its own beam group, which left
    // `_crossStaffGroups` with nothing to draw. MEASURED on four quavers with
    // the middle two carrying `crossStaffMove: 1`: the model read
    // `[null, null, null, null]` while `engine.beamOf` read
    // `[start, end, start, end]`, and `alignedSystem(0)` reported the two
    // beamed notes on the DESTINATION staff instead of keeping the run whole
    // on the home staff. Every cross-staff beam in the package was silently
    // not drawn.
    final relocated = _relocateCrossStaff([
      for (final l in layouts) l.elements,
    ], (note) => _effectiveBeam(layouts, note) == null);
    for (var i = 0; i < layouts.length; i++) {
      layouts[i] = _StaffLayout(relocated[i], layouts[i].engine);
    }
    return layouts;
  }

  /// The beam [LayoutEngine] resolved for [note], searched across every
  /// sub-staff layout of one system.
  ///
  /// A cross-staff note is laid out by the engine of its HOME staff, but the
  /// caller does not always know which staff that is (the relocation predicate
  /// runs over the flattened element lists of the whole system), so this asks
  /// each engine in turn. `beamOf` falls back to the author's `Note.beam` hint
  /// when the engine made no decision, so an engine that never saw this note
  /// returns null and the search moves on.
  static BeamType? _effectiveBeam(List<_StaffLayout> layouts, Note note) {
    for (final layout in layouts) {
      final beam = layout.engine.beamOf(note);
      if (beam != null) return beam;
    }
    return null;
  }

  /// Moves every cross-staff note that [shouldMove] accepts out of its home
  /// staff's list and into the list of the staff it is actually PRINTED on,
  /// re-deriving its Y from the destination staff's clef.
  ///
  /// `crossStaffMove` used to be honoured only inside beamed groups, and only
  /// at paint time. Measured: a quarter note with `crossStaffMove: 1` stayed
  /// at its home baseline (dy 90.0 on the top staff) instead of appearing on
  /// the staff below, and even for the beamed notes — which the paint pass did
  /// move — [alignedSystem], and therefore every hit test built on it, still
  /// reported the home staff. Doing the move on the element lists fixes both
  /// at once: what is drawn and what is reported come from the same list.
  List<List<PositionedElement>> _relocateCrossStaff(
    List<List<PositionedElement>> lists,
    bool Function(Note) shouldMove,
  ) {
    if (lists.length < 2) return lists;

    final kept = [for (var i = 0; i < lists.length; i++) <PositionedElement>[]];
    final moved = <({int target, PositionedElement pe})>[];
    for (var home = 0; home < lists.length; home++) {
      for (final pe in lists[home]) {
        final e = pe.element;
        if (e is Note && e.crossStaffMove != 0 && shouldMove(e)) {
          final target = (home + e.crossStaffMove).clamp(0, lists.length - 1);
          if (target != home) {
            moved.add((target: target, pe: pe));
            continue;
          }
        }
        kept[home].add(pe);
      }
    }
    if (moved.isEmpty) return lists;

    for (final entry in moved) {
      final note = entry.pe.element as Note;
      final pos = StaffPositionCalculator.calculate(
        note.pitch,
        // The clef IN FORCE at that point of the destination staff, not its
        // first clef: a destination staff that changes clef mid-system would
        // otherwise place every later cross-staff note by the opening clef.
        _clefAtX(kept[entry.target], entry.pe.position.dx),
        extraOctaveShift: _octaveShiftOf(note),
      );
      final y = _baseline0 - pos * staffSpace * 0.5;
      _insertByX(
        kept[entry.target],
        entry.pe.movedTo(Offset(entry.pe.position.dx, y)),
      );
    }
    return kept;
  }

  /// Inserts [pe] after everything already at or before its X, so the list
  /// keeps reading left to right and the note lands BEHIND a clef sharing its
  /// X rather than in front of it (the renderer tracks the clef by list
  /// order). On a polyphonic destination staff, whose list is voice 1 then
  /// voice 2 and therefore not monotonic in X, this puts the note at the end
  /// of the last voice it fits into — still after the attributes that govern
  /// it, which is all the renderer needs.
  static void _insertByX(List<PositionedElement> list, PositionedElement pe) {
    var i = list.length;
    while (i > 0 && list[i - 1].position.dx > pe.position.dx) {
      i--;
    }
    list.insert(i, pe);
  }

  /// The clef in force at [x] on the staff described by [elements], i.e. the
  /// rightmost clef printed at or before that point. Treble when the staff
  /// states none (the engine's own default).
  ///
  /// The list is NOT scanned to the first clef past [x] and stopped there: a
  /// polyphonic staff emits all of voice 1 and then all of voice 2, so its X
  /// is not monotonic in list order and an early exit would miss the clef a
  /// later voice carries.
  static Clef _clefAtX(List<PositionedElement> elements, double x) {
    Clef? found;
    var foundX = double.negativeInfinity;
    for (final pe in elements) {
      final e = pe.element;
      if (e is! Clef) continue;
      if (pe.position.dx > x + 1e-6) continue;
      if (pe.position.dx >= foundX) {
        found = e;
        foundX = pe.position.dx;
      }
    }
    return found ?? Clef(clefType: ClefType.treble);
  }

  _StaffLayout _layoutSubStaff(
    Staff staff, {
    int measureOffset = 0,
    bool continuesAfter = false,
    double spacingScale = 1.0,
    double? spacingReference,
  }) {
    final engine = LayoutEngine(
      staff,
      // Very wide so a system never wraps internally — breaks are decided here.
      availableWidth: (availableWidth - _bracePad) * 1000,
      staffSpace: staffSpace,
      metadata: metadata,
      // Indices restart at 0 inside a system's sub-staff; this restores the
      // absolute bar number without touching the caller's Measure objects.
      measureNumberOffset: measureOffset,
      continuesAfter: continuesAfter,
      spacingScale: spacingScale,
      spacingPreferences: spacingPreferences,
      spacingReference: spacingReference,
    );
    final result = engine.layoutWithSignature();
    return _StaffLayout(result.elements, engine);
  }

  /// Builds a sub-[Staff] holding measures [a]..[b] of [staff]; for a system
  /// that doesn't start the piece, the prevailing clef and key are restated at
  /// the start (Gould/Verovio).
  Staff _systemStaff(Staff staff, int a, int b) {
    // Walk the music, not just the bar-level attribute list: a mid-measure
    // clef change lives inside a VOICE (ADR-004) and `Measure.elements` cannot
    // see it. See [_ClefKeyTracker] for the measured damage that caused.
    final prevailing = _ClefKeyTracker();
    for (var i = 0; i < a && i < staff.measures.length; i++) {
      prevailing.advance(staff.measures[i]);
    }
    final measures = <Measure>[];
    for (var i = a; i <= b && i < staff.measures.length; i++) {
      final orig = staff.measures[i];
      if (i == a && a > 0) {
        measures.add(
          _restated(
            orig,
            clef: prevailing.clef,
            key: prevailing.key,
            inheritedMeter: prevailing.timeSignature,
          ),
        );
      } else {
        measures.add(orig);
      }
    }
    return Staff(
      measures: measures,
      lineCount: staff.lineCount,
      tabTuning: staff.tabTuning,
      capo: staff.capo,
    );
  }

  /// A copy of [orig] with the prevailing [clef] and [key] restated in front,
  /// and the prevailing [inheritedMeter] carried onto it.
  ///
  /// Five things this must get right, all of which some previous version got
  /// wrong:
  ///
  /// 1. **It must not validate.** It used to copy with `Measure.add`, which
  ///    checks bar capacity and throws [MeasureCapacityException]. Importers
  ///    legitimately produce over-full bars — `Measure.elements`' own dartdoc
  ///    says so — and an over-full bar that happened to land first in a wrapped
  ///    system took the whole widget down from this painter's CONSTRUCTOR.
  ///    Validating imported music is the importer's job, not the painter's.
  ///
  /// 2. **It must carry the measure's configuration over.** A fresh `Measure()`
  ///    silently reset `autoBeaming`, `beamingMode`, `manualBeamGroups` and
  ///    `number`, so an author who turned auto-beaming off saw it honoured in
  ///    the first system and quietly overridden in every wrapped one.
  ///
  /// 3. **It must preserve polyphony.** For a [MultiVoiceMeasure] the old copy
  ///    walked `orig.elements` only, which holds the bar's system elements —
  ///    every voice, and therefore every note, was dropped.
  ///
  /// 4. **"Already has a clef" means AT THE HEAD, not anywhere in the bar.**
  ///    The suppression test used to be `orig.allElements.any((e) => e is
  ///    Clef)`, so a bar whose only clef was a MID-measure change suppressed
  ///    the restatement it still needed in front. Measured: the system that
  ///    opened on such a bar printed no clef at all until its mid-bar change.
  ///
  /// 5. **It must carry the meter the system inherits.** The sub-`Staff` starts
  ///    at bar `a`, so a meter declared before `a` is not in it and the
  ///    sub-layout cannot re-derive it — and since ADR-005 action item 8 there
  ///    is no longer a value stamped on `orig` to borrow either. Passing it as
  ///    [inheritedMeter] restores what the engine used to leave behind, on a
  ///    measure THIS PAINTER OWNS rather than on the caller's. `orig`'s own
  ///    field still wins when it has one, so an author's opt-in is never
  ///    overwritten.
  Measure _restated(
    Measure orig, {
    Clef? clef,
    KeySignature? key,
    TimeSignature? inheritedMeter,
  }) {
    final hasClef = _statesAtHead(orig, (e) => e is Clef);
    final hasKey = _statesAtHead(orig, (e) => e is KeySignature);

    final restated = <MusicalElement>[
      if (!hasClef && clef != null) clef,
      if (!hasKey && key != null && key.count != 0) key,
    ];

    if (orig is MultiVoiceMeasure) {
      final copy = MultiVoiceMeasure()
        ..autoBeaming = orig.autoBeaming
        ..beamingMode = orig.beamingMode
        ..manualBeamGroups = orig.manualBeamGroups
        ..inheritedTimeSignature = orig.inheritedTimeSignature ?? inheritedMeter
        ..number = orig.number
        ..isImplicit = orig.isImplicit
        ..isIrregular = orig.isIrregular;
      copy.elements.addAll(restated);
      copy.elements.addAll(orig.elements);
      for (final voice in orig.sortedVoices) {
        copy.addVoice(voice);
      }
      return copy;
    }

    final copy = Measure(
      autoBeaming: orig.autoBeaming,
      beamingMode: orig.beamingMode,
      manualBeamGroups: orig.manualBeamGroups,
      inheritedTimeSignature: orig.inheritedTimeSignature ?? inheritedMeter,
      number: orig.number,
      isImplicit: orig.isImplicit,
      isIrregular: orig.isIrregular,
    );
    copy.elements.addAll(restated);
    copy.elements.addAll(orig.elements);
    return copy;
  }

  /// Whether [orig] states a matching attribute IN FRONT of its first
  /// rhythmic event, i.e. at the bar's head where a system restatement would
  /// go. A clef that appears after a note is a mid-measure CHANGE and says
  /// nothing about what the bar opens with.
  static bool _statesAtHead(
    Measure orig,
    bool Function(MusicalElement) matches,
  ) {
    for (final element in orig.allElements) {
      if (matches(element)) return true;
      if (element is Note ||
          element is Rest ||
          element is Chord ||
          element is Tuplet) {
        return false;
      }
    }
    return false;
  }

  // --- Line breaking --------------------------------------------------------

  /// Spacing scale the second measuring pass runs at. Together with the
  /// natural pass it splits every measure's width into a fixed and an
  /// elastic part ([MeasureSpan.measured]).
  static const double _probeScale = 0.5;

  /// The second measuring scale under the shortest-relative law: close to the
  /// range the breaker works in (0.7..1), because at 0.5 the ink floors
  /// already carry most of the width and the elastic part measured there
  /// underestimates how much a system really gives between 0.7 and 1.
  static const double _relativeProbeScale = 0.8;

  double get _secondProbeScale =>
      spacingPreferences.isLegacy ? _probeScale : _relativeProbeScale;

  /// The tightest scale a system is squeezed to before a measure is moved to
  /// the next system. Looser than the breaker's own minimum: it only absorbs
  /// the difference between the breaker's model and the drawn system.
  static const double _hardMinimumScale = 0.4;

  /// How the breaker trades squeezing against stretching and system count.
  ///
  /// The ideal scale is below 1 because the engine's natural spacing is
  /// generous: a quaver takes 3.6 staff spaces, where Verovio gives it about
  /// 2.2. On the engraving benchmark's 570 scores, systems broken at natural
  /// spacing needed 6,879 systems against Verovio's 4,460; at an ideal of
  /// 0.85 they need 6,269, for 1% more collisions in all. Tighter ideals cut
  /// more systems (0.6: about 5,340) at the price of more collisions and less
  /// even spacing. A score that fits on one system keeps its natural spacing.
  static const SystemBreakerOptions _legacyBreakerOptions =
      SystemBreakerOptions(
        idealScale: 0.85,
        minimumScale: 0.6,
        stretchTolerance: 1.5,
      );

  /// Breaker tuning for the shortest-relative law, whose natural spacing IS
  /// the ideal: a system is best at scale 1, may be squeezed to
  /// [_relativeMinimumScale] (below that the ink floors take over and the
  /// estimate stops being linear), and should not end the piece with a lone
  /// measure.
  static const double _relativeIdealScale = 1.0;
  static const double _relativeMinimumScale = 0.7;
  static const double _relativeStretchTolerance = 1.6;
  static const double _shortLastPenalty = 1e6;

  late final SystemBreakerOptions _breakerOptions = spacingPreferences.isLegacy
      ? _legacyBreakerOptions
      : SystemBreakerOptions(
          idealScale: _relativeIdealScale,
          minimumScale: _relativeMinimumScale,
          stretchTolerance: _relativeStretchTolerance,
          referenceExponent: IntelligentSpacingEngine(
            preferences: spacingPreferences,
          ).referenceExponent,
          shortLastPenalty: _shortLastPenalty,
        );

  /// Shortest value of each measure across every staff, clamped to the
  /// law's range (see `IntelligentSpacingEngine.clampReference`). Empty
  /// under the legacy law.
  late final List<double> _measureShortest = spacingPreferences.isLegacy
      ? const <double>[]
      : [
          for (var i = 0; i < _measureCount; i++)
            IntelligentSpacingEngine.clampReference(
              _allStaves
                  .where((staff) => i < staff.measures.length)
                  .map(
                    (staff) =>
                        LayoutEngine.shortestDurationIn([staff.measures[i]]),
                  )
                  .fold<double>(double.infinity, math.min),
            ),
        ];

  /// The spacing reference of a system holding measures [a]..[b]: the
  /// shortest value in any of them, on any staff. Null under the legacy law.
  double? _systemReference(int a, int b) {
    if (spacingPreferences.isLegacy || _measureShortest.isEmpty) return null;
    var shortest = double.infinity;
    for (var i = a; i <= b && i < _measureShortest.length; i++) {
      if (_measureShortest[i] < shortest) shortest = _measureShortest[i];
    }
    return shortest.isFinite ? shortest : null;
  }

  /// Width a system may take: the canvas width minus the brace gutter and
  /// the half space [contentWidth] adds on the right, so that a full system
  /// makes [contentWidth] exactly [availableWidth].
  double get _lineWidth =>
      math.max(staffSpace * 8.0, availableWidth - _bracePad - staffSpace * 0.5);

  /// Right edge of everything drawn in a system (painted extent, so a flag
  /// or a text that hangs past its element counts), in system coordinates.
  double _systemRight(List<_StaffLayout> layouts) {
    var right = 0.0;
    for (final layout in layouts) {
      for (final pe in layout.elements) {
        final r =
            pe.position.dx +
            layout.engine.elementPaintedRightExtent(pe.element);
        if (r > right) right = r;
      }
    }
    return right;
  }

  /// Chooses the systems and lays each one out at the spacing scale that
  /// makes it as wide as the line.
  ///
  /// The breaker used to add up per-staff measure widths taken from each
  /// staff laid out ALONE, plus a flat 4-space allowance per system for the
  /// restated clef and key, and packed systems greedily at natural spacing.
  /// The drawn system is wider than that: the staves are aligned on one
  /// rhythmic grid (the widest STEP of any staff between two onsets, summed,
  /// is wider than the widest staff), and a restated key signature alone can
  /// take 7 spaces. Measured by the engraving benchmark on 570 real scores:
  /// 355 of them drew music wider than the page, while needing 1.44 times
  /// the systems Verovio needs, because no system was ever squeezed.
  ///
  /// Now the measure widths come from the score laid out as one ALIGNED line,
  /// at two spacing scales, which gives each measure a fixed and an elastic
  /// part; [SystemBreaker] picks the breaks that minimise the total squeeze
  /// and stretch; and every system is laid out at its own scale and
  /// measured. A system that is still too wide is squeezed further, and if
  /// that is not enough its last measure moves to the next system.
  void _breakAndLayout() {
    final n = _measureCount;
    if (n == 0) {
      _ranges = const [(start: 0, end: 0)];
      _scales = const [1.0];
      _fitting.start();
      final layouts = _layoutAligned(0, 0, 1.0);
      _fitting.stop();
      _finishing.start();
      _systems = [_finishSystem(layouts)];
      _finishing.stop();
      return;
    }

    _measuring.start();
    final spans = _measureSpans();
    _measuring.stop();
    final width = _lineWidth;
    final ranges = <({int start, int end})>[];
    final scales = <double>[];
    final systems = <List<_StaffLayout>>[];

    _breaking.start();
    var lines = SystemBreaker.breakSystems(
      spans,
      width,
      options: _breakerOptions,
    );
    _breaking.stop();
    var k = 0;
    while (k < lines.length) {
      final line = lines[k];
      _fitting.start();
      final fitted = _fitSystem(
        line,
        spans,
        width,
        isLast: line.end == n - 1,
        previousScale: scales.isEmpty ? null : scales.last,
      );
      _fitting.stop();
      if (fitted == null) {
        // Too wide even squeezed: break in front of its last measure and
        // plan the rest of the score again. The LAST system of a longer
        // piece breaks in front of its last two measures instead, so the
        // piece does not end with a lone measure.
        final keepPair =
            !spacingPreferences.isLegacy &&
            line.end == n - 1 &&
            line.end - line.start >= 2;
        _breaking.start();
        lines = [
          ...lines.sublist(0, k),
          ..._replan(
            spans,
            line.start,
            keepPair ? line.end - 1 : line.end,
            width,
          ),
        ];
        _breaking.stop();
        continue;
      }
      ranges.add((start: line.start, end: line.end));
      scales.add(fitted.scale);
      _finishing.start();
      systems.add(_finishSystem(fitted.layouts));
      _finishing.stop();
      k++;
    }
    _ranges = ranges;
    _scales = scales;
    _systems = systems;
  }

  /// Breaks measures [start].. again with a forced break in front of [end],
  /// returning lines in the score's measure indices.
  List<SystemLine> _replan(
    List<MeasureSpan> spans,
    int start,
    int end,
    double width,
  ) {
    final sub = [
      for (var i = start; i < spans.length; i++)
        MeasureSpan(
          // The first measure opens a system whatever the breaker decides.
          fixed:
              spans[i].fixed +
              (i == start && start > 0 ? spans[i].systemStart : 0.0),
          elastic: spans[i].elastic,
          systemStart: spans[i].systemStart,
          systemEnd: spans[i].systemEnd,
          breakBefore: spans[i].breakBefore || i == end,
          shortest: spans[i].shortest,
          reference: spans[i].reference,
        ),
    ];
    return [
      for (final line in SystemBreaker.breakSystems(
        sub,
        width,
        options: _breakerOptions,
      ))
        SystemLine(
          start: line.start + start,
          end: line.end + start,
          scale: line.scale,
          overfull: line.overfull,
        ),
    ];
  }

  /// Lays out [line] at the scale that makes it [width] wide, measuring the
  /// real system and correcting the scale (secant steps) when the breaker's
  /// estimate was off. A system narrower than [width] that is not the last is
  /// stretched to it by moving its events apart ([_justify]), never laid out
  /// looser than natural spacing. Returns null when a system of two or more
  /// measures cannot be squeezed into [width].
  ({List<_StaffLayout> layouts, double scale})? _fitSystem(
    SystemLine line,
    List<MeasureSpan> spans,
    double width, {
    required bool isLast,
    double? previousScale,
  }) {
    final tolerance = staffSpace * 0.05;
    final slope = SystemBreaker.elasticOf(
      spans,
      line.start,
      line.end,
      _breakerOptions,
    );
    var scale = line.scale;
    // The last system keeps natural spacing, but is not left looser than the
    // system above it.
    if (isLast && previousScale != null && previousScale < scale) {
      scale = previousScale;
    }
    scale = scale.clamp(_hardMinimumScale, 1.0);

    var layouts = _layoutAligned(line.start, line.end, scale);
    var right = _systemRight(layouts);
    double? lastScale;
    double? lastRight;
    for (var attempt = 0; attempt < 4; attempt++) {
      if (right <= width + tolerance || scale <= _hardMinimumScale + 1e-6) {
        break;
      }
      double next;
      if (lastScale != null && (lastRight! - right).abs() > 1e-6) {
        next =
            scale + (width - right) * (lastScale - scale) / (lastRight - right);
      } else {
        next = scale - (right - width) / math.max(slope, 1e-6);
      }
      // Aim a little under, and always make progress.
      next = math.min(next - 0.005, scale - 0.01);
      if (next < _hardMinimumScale) next = _hardMinimumScale;
      lastScale = scale;
      lastRight = right;
      scale = next;
      layouts = _layoutAligned(line.start, line.end, scale);
      right = _systemRight(layouts);
    }

    if (right > width + tolerance) {
      if (line.end > line.start) return null;
      // One measure wider than the line even squeezed: compress its
      // positions, but only so far. Past 0.7 the noteheads would run into
      // each other, and music that collides is worse than music the reader
      // has to scroll to (the host canvas is sized by [contentWidth]).
      _justify(layouts, width - right, minimumFactor: 0.7);
    } else if (!isLast && right < width - tolerance) {
      _justify(layouts, width - right);
    }
    return (layouts: layouts, scale: scale);
  }

  /// Moves every element of an aligned system so that its right edge moves by
  /// [delta]: the stretch (or squeeze) is spread over the music from the first
  /// rhythmic event on, in proportion to the distance between events, so the
  /// opening clef, key and meter keep their place.
  void _justify(
    List<_StaffLayout> layouts,
    double delta, {
    double minimumFactor = 0.05,
  }) {
    var start = double.infinity;
    var end = double.negativeInfinity;
    for (final layout in layouts) {
      for (final pe in layout.elements) {
        final e = pe.element;
        if ((e is Note || e is Rest || e is Chord || e is Tuplet) &&
            pe.position.dx < start) {
          start = pe.position.dx;
        }
        if (pe.position.dx > end) end = pe.position.dx;
      }
    }
    if (!start.isFinite || end <= start) return;
    final factor = math.max(
      minimumFactor,
      (end - start + delta) / (end - start),
    );
    double map(double x) => x <= start ? x : start + (x - start) * factor;

    final engines = [for (final l in layouts) l.engine];
    // `overrideNoteX` moves the ends of the beam groups anchored on each note
    // too, so a stretched group's beam is not extrapolated past its own ends.
    for (var s = 0; s < layouts.length; s++) {
      final moved = <PositionedElement>[];
      for (final pe in layouts[s].elements) {
        final x = pe.position.dx;
        final nx = map(x);
        moved.add(nx == x ? pe : pe.movedTo(Offset(nx, pe.position.dy)));
        if (nx == x) continue;
        final e = pe.element;
        final shift = nx - x;
        if (e is Note) {
          for (final engine in engines) {
            final old = engine.noteXPositions[e];
            if (old != null) engine.overrideNoteX(e, old + shift);
          }
        } else if (e is Chord) {
          for (final note in e.notes) {
            for (final engine in engines) {
              final old = engine.noteXPositions[note];
              if (old != null) engine.overrideNoteX(note, old + shift);
            }
          }
        } else if (e is Tuplet) {
          layouts[s].engine.overrideTupletX(e, nx);
        }
      }
      layouts[s] = _StaffLayout(moved, layouts[s].engine);
    }
  }

  /// Every measure's width as the line breaker sees it, measured on the whole
  /// score laid out as one aligned line at natural spacing and at
  /// [_probeScale].
  List<MeasureSpan> _measureSpans() {
    final n = _measureCount;
    final natural = _alignedMeasureExtents(1.0, n);
    final squeezed = _alignedMeasureExtents(_secondProbeScale, n);
    final systemStart = _systemStartExtras(natural.layouts, n);
    final reference = _systemReference(0, n - 1) ?? 0.0;
    return [
      for (var i = 0; i < n; i++)
        MeasureSpan.measured(
          natural: natural.widths[i],
          compressed: math.min(squeezed.widths[i], natural.widths[i]),
          compressedScale: _secondProbeScale,
          systemStart: systemStart[i],
          systemEnd: natural.closing[i],
          breakBefore: i > 0 && _asksForBreak(i),
          shortest: reference > 0 ? _measureShortest[i] : 0.0,
          reference: reference,
        ),
    ];
  }

  /// Whether bar [index] asks for a system (or page) break on any staff.
  bool _asksForBreak(int index) {
    for (final staff in _allStaves) {
      if (index < staff.measures.length &&
          staff.measures[index].breakBefore != MeasureBreak.none) {
        return true;
      }
    }
    return false;
  }

  /// Lays out every staff unbroken at [scale], aligns them, and reads each
  /// measure's width (from its first element to the next measure's) and the
  /// extra width it takes when it closes a system (its barline's right edge
  /// minus the next measure's start: the space after the barline belongs to
  /// the next measure).
  ({List<double> widths, List<double> closing, List<_StaffLayout> layouts})
  _alignedMeasureExtents(double scale, int n) {
    final layouts = [
      for (final staff in _allStaves)
        _layoutSubStaff(
          staff,
          continuesAfter: true,
          spacingScale: scale,
          // The whole score as one line: every measure against the score's
          // shortest value; the breaker corrects for each system's own.
          spacingReference: _systemReference(0, n - 1),
        ),
    ];
    _alignStaves(layouts);

    final starts = List<double>.filled(n + 1, double.infinity);
    final barRight = List<double>.filled(n, double.negativeInfinity);
    var right = 0.0;
    for (final layout in layouts) {
      for (final pe in layout.elements) {
        final i = pe.measureIndex;
        if (i < 0 || i >= n) continue;
        final x = pe.position.dx;
        if (x < starts[i]) starts[i] = x;
        final r = x + layout.engine.elementPaintedRightExtent(pe.element);
        if (r > right) right = r;
        if (pe.element is Barline && r > barRight[i]) barRight[i] = r;
      }
    }
    starts[0] = 0.0;
    starts[n] = right;
    // A measure with nothing in it starts where the next one does.
    for (var i = n - 1; i >= 1; i--) {
      if (!starts[i].isFinite) starts[i] = starts[i + 1];
    }
    final widths = [
      for (var i = 0; i < n; i++) math.max(0.0, starts[i + 1] - starts[i]),
    ];
    final closing = [
      for (var i = 0; i < n; i++)
        i == n - 1 || !barRight[i].isFinite
            ? 0.0
            : math.min(0.0, barRight[i] - starts[i + 1]),
    ];
    return (widths: widths, closing: closing, layouts: layouts);
  }

  /// Extra width each measure takes when it opens a system: the left margin
  /// and the clef and key signature restated in front of it, on whichever
  /// staff needs the most. Mirrors what [_systemStaff] and the layout engine
  /// add at the head of a system.
  List<double> _systemStartExtras(List<_StaffLayout> layouts, int n) {
    final extras = List<double>.filled(n, 0.0);
    final margin = LayoutEngine.systemMargin * staffSpace;
    for (var s = 0; s < _allStaves.length; s++) {
      final staff = _allStaves[s];
      final engine = layouts[s].engine;
      final prevailing = _ClefKeyTracker();
      for (var i = 0; i < n && i < staff.measures.length; i++) {
        final measure = staff.measures[i];
        if (i > 0) {
          var restated = 0.0;
          final clef = prevailing.clef;
          if (clef != null && !_statesAtHead(measure, (e) => e is Clef)) {
            restated += engine.elementWidth(clef);
          }
          final key = prevailing.key;
          if (key != null &&
              key.count != 0 &&
              !_statesAtHead(measure, (e) => e is KeySignature)) {
            restated += engine.elementWidth(key);
          }
          if (restated > 0 && !_opensWithAttributes(measure)) {
            // A new opening block: the air after it, and the first note's
            // accidental, which in the unbroken line hung into the space
            // after the barline.
            restated += staffSpace * 1.2;
            final first = _firstRhythmic(measure);
            if (first != null) restated += engine.elementLeftExtent(first);
          }
          final extra = margin + restated;
          if (extra > extras[i]) extras[i] = extra;
        }
        prevailing.advance(measure);
      }
    }
    return extras;
  }

  /// Whether [measure]'s first element is a clef, key or meter (an opening
  /// block the restated attributes join).
  static bool _opensWithAttributes(Measure measure) {
    for (final element in measure.allElements) {
      return element is Clef ||
          element is KeySignature ||
          element is TimeSignature;
    }
    return false;
  }

  static MusicalElement? _firstRhythmic(Measure measure) {
    for (final element in measure.allElements) {
      if (element is Note ||
          element is Rest ||
          element is Chord ||
          element is Tuplet) {
        return element;
      }
    }
    return null;
  }

  // --- Horizontal alignment -------------------------------------------------

  /// Per-staff mapping from MUSICAL ONSET to X.
  ///
  /// Onsets are whole-note offsets from the start of the (sub-)staff, carried
  /// on every [PositionedElement] by the layout engine. When two staves have an
  /// event at the same onset, those events are simultaneous and MUST share an
  /// X — that is the whole point of a system.
  List<({double onset, double x})> _onsetAnchorsOf(
    List<PositionedElement> elements,
  ) {
    final byOnset = <double, double>{};
    for (final pe in elements) {
      final e = pe.element;
      // A GRACE note is deliberately excluded. A grace note has zero musical
      // duration, so it shares the onset of the note it ornaments, and it is
      // printed to that note's LEFT — so as an anchor it dragged the whole
      // instant backwards on the staff that carries the ornament. Measured on
      // a grand staff whose top part had a grace note and whose bottom part
      // did not: onset 0.250 anchored at 172.99 on the top staff (the grace)
      // against 172.99 on the bottom, which put the two REAL notes of that
      // beat 43.32 px apart (216.31 vs 172.99) — the ornament was aligned with
      // the other part instead of the note it belongs to. The main note is the
      // musical instant; the grace rides in front of it and is carried along
      // by the piecewise-linear remap below.
      final counts =
          (e is Note && !e.isGraceNote) ||
          e is Rest ||
          e is Chord ||
          e is Tuplet ||
          e is Barline;
      if (!counts) continue;
      // Quantise so floating-point noise never splits one musical instant.
      //
      // The grid is 1/8192 of a whole note. It used to be 1/1024, which is the
      // value of a 1024th note, so a 2048th note advanced the onset by HALF a
      // grid step and consecutive 2048ths collapsed onto the same key: sixteen
      // distinct onsets produced nine keys. 8192 resolves every duration the
      // model can express (down to 1/2048) with a factor of four to spare for
      // nested-tuplet arithmetic.
      final key = (pe.onset * kOnsetGrid).round() / kOnsetGrid;
      final current = byOnset[key];
      if (current == null || pe.position.dx < current) {
        byOnset[key] = pe.position.dx;
      }
    }
    final keys = byOnset.keys.toList()..sort();
    return [for (final k in keys) (onset: k, x: byOnset[k]!)];
  }

  /// [_xAtOnset] for every one of [onsets] (sorted ascending), in one merged
  /// walk instead of a scan of [anchors] per onset: the whole score laid out
  /// as one line, which the line breaker measures, has thousands of onsets.
  /// Same arithmetic as [_xAtOnset], so the results are bit-identical.
  static List<double> _xAtOnsets(
    List<({double onset, double x})> anchors,
    List<double> onsets,
  ) {
    final out = List<double>.filled(onsets.length, 0.0);
    if (anchors.isEmpty) return out;
    final first = anchors.first;
    final last = anchors.last;
    var i = 0;
    for (var k = 0; k < onsets.length; k++) {
      final onset = onsets[k];
      if (onset <= first.onset) {
        out[k] = first.x;
        continue;
      }
      if (onset >= last.onset) {
        out[k] = last.x;
        continue;
      }
      // First segment whose upper anchor is at or past the onset, as the
      // linear scan in [_xAtOnset] finds it.
      while (i < anchors.length - 2 && onset > anchors[i + 1].onset) {
        i++;
      }
      final lo = anchors[i];
      final hi = anchors[i + 1];
      if (onset < lo.onset || onset > hi.onset) {
        out[k] = _xAtOnset(anchors, onset);
        continue;
      }
      final span = hi.onset - lo.onset;
      out[k] = span.abs() < 1e-9
          ? lo.x
          : lo.x + (hi.x - lo.x) * ((onset - lo.onset) / span);
    }
    return out;
  }

  /// X this staff would use for [onset], interpolating between its own anchors.
  static double _xAtOnset(
    List<({double onset, double x})> anchors,
    double onset,
  ) {
    if (anchors.isEmpty) return 0.0;
    if (onset <= anchors.first.onset) return anchors.first.x;
    if (onset >= anchors.last.onset) return anchors.last.x;
    for (var i = 0; i < anchors.length - 1; i++) {
      final lo = anchors[i];
      final hi = anchors[i + 1];
      if (onset < lo.onset || onset > hi.onset) continue;
      final span = hi.onset - lo.onset;
      if (span.abs() < 1e-9) return lo.x;
      return lo.x + (hi.x - lo.x) * ((onset - lo.onset) / span);
    }
    return anchors.last.x;
  }

  /// Puts every staff of a system on ONE shared horizontal time grid.
  ///
  /// This used to align only the content-start and the BARLINES, remapping the
  /// inside of each measure proportionally to each staff's own spacing. Inside
  /// a bar the staves therefore disagreed: with four quarters in the treble and
  /// two halves in the bass, beat 3 landed 38 px apart (>3 staff spaces) — the
  /// single most damaging engraving defect for keyboard and ensemble music.
  ///
  /// Now the anchors are MUSICAL ONSETS. For every onset present on any staff
  /// the shared X is the widest requirement across staves (so nothing is
  /// squeezed), and each staff is remapped piecewise-linearly onto that grid.
  /// Because the shared X is the max of monotonic functions it is itself
  /// monotonic, so the remap can never reorder a staff's events.
  void _alignStaves(List<_StaffLayout> layouts) {
    if (layouts.isEmpty) return;

    final perStaff = [for (final l in layouts) _onsetAnchorsOf(l.elements)];
    if (perStaff.every((a) => a.isEmpty)) return;

    // Union of every onset on any staff of this system.
    final onsetSet = <double>{};
    for (final anchors in perStaff) {
      for (final a in anchors) {
        onsetSet.add(a.onset);
      }
    }
    final onsets = onsetSet.toList()..sort();
    if (onsets.isEmpty) return;

    // Shared grid, built from the widest STEP any staff needs between
    // consecutive onsets — not from the widest absolute position at each one.
    //
    // Taking the max of absolute X is only correct when every staff has an
    // anchor at every onset. When it does not, `_xAtOnset` INTERPOLATES, and
    // interpolation is where the spacing went. Measured on the ensemble page:
    // four quarters alone space at 61 / 61 / 60 px, and the same four beside a
    // piano triplet collapsed to 118 / 28 / 35 while the system stayed exactly
    // as wide (182 px -> 181 px) despite gaining three columns. The triplet's
    // extra room was being taken out of the beats that followed it.
    //
    // The reason is that absolute-max moves an onset right without moving
    // anything after it: the choir's beat 2 was pulled from 187 to 245 to meet
    // the piano, while its beat 3 stayed at 248 — so a whole crotchet of music
    // was left with 3 px to live in.
    //
    // Stepping the grid instead asks each staff a question it can actually
    // answer: "how much room do YOU need between these two instants?" The
    // answer is the widest of those, accumulated. A staff whose anchors have
    // not started or have already ended contributes 0, which is right — it
    // needs no room there. Ordering is still guaranteed, because every step is
    // non-negative on a staff's own monotonic X.
    final xs = [
      for (final anchors in perStaff)
        anchors.isEmpty ? const <double>[] : _xAtOnsets(anchors, onsets),
    ];
    final shared = <double>[];
    var first = double.negativeInfinity;
    for (var s = 0; s < perStaff.length; s++) {
      if (perStaff[s].isEmpty) continue;
      final x = xs[s][0];
      if (x > first) first = x;
    }
    shared.add(first.isFinite ? first : 0.0);

    for (var k = 1; k < onsets.length; k++) {
      var widestStep = 0.0;
      for (var s = 0; s < perStaff.length; s++) {
        if (perStaff[s].isEmpty) continue;
        final step = xs[s][k] - xs[s][k - 1];
        if (step > widestStep) widestStep = step;
      }
      shared.add(shared[k - 1] + widestStep);
    }

    const double leftMargin = 0.0;

    for (var s = 0; s < layouts.length; s++) {
      final anchors = perStaff[s];
      if (anchors.isEmpty) continue;

      // This staff's own X at each shared onset -> the shared X there.
      final from = xs[s];
      var monotonic = true;
      for (var k = 1; k < from.length; k++) {
        if (from[k] < from[k - 1]) {
          monotonic = false;
          break;
        }
      }

      double remap(double x) {
        if (x <= from.first) {
          final lo = leftMargin, hi = from.first;
          final sLo = leftMargin, sHi = shared.first;
          if (hi - lo < 1e-6) return sLo;
          return sLo + (x - lo) / (hi - lo) * (sHi - sLo);
        }
        // The first segment whose right end is at or past x. On a monotonic
        // staff that is a binary search; otherwise the scan from the left.
        var k0 = 0;
        if (monotonic) {
          var lo = 0;
          var hi = from.length - 1;
          while (lo < hi) {
            final mid = (lo + hi) >> 1;
            if (x <= from[mid + 1]) {
              hi = mid;
            } else {
              lo = mid + 1;
            }
          }
          k0 = lo;
        }
        for (var k = k0; k < from.length - 1; k++) {
          if (x <= from[k + 1]) {
            final lo = from[k], hi = from[k + 1];
            final sLo = shared[k], sHi = shared[k + 1];
            if (hi - lo < 1e-6) return sLo;
            return sLo + (x - lo) / (hi - lo) * (sHi - sLo);
          }
        }
        return x + (shared.last - from.last);
      }

      final remapped = <PositionedElement>[];
      // One snapshot per staff: the getter copies the map.
      final noteXs = layouts[s].engine.noteXPositions;
      for (final pe in layouts[s].elements) {
        final nx = remap(pe.position.dx);
        remapped.add(pe.movedTo(Offset(nx, pe.position.dy)));
        // Keep the engine's note-X map (used by beams) in sync.
        if (pe.element is Note) {
          layouts[s].engine.overrideNoteX(pe.element as Note, nx);
        } else if (pe.element is Chord) {
          // By the chord's own move, not to its origin: a head displaced
          // across the stem (a second in the chord) keeps its offset.
          final shift = nx - pe.position.dx;
          for (final n in (pe.element as Chord).notes) {
            final old = noteXs[n];
            if (old != null) layouts[s].engine.overrideNoteX(n, old + shift);
          }
        } else if (pe.element is Tuplet) {
          // A tuplet's children sit on their own grid anchored on the tuplet;
          // remapping only the tuplet left them at pre-alignment coordinates,
          // which beams and hit-testing read.
          layouts[s].engine.overrideTupletX(pe.element as Tuplet, nx);
        }
      }
      layouts[s] = _StaffLayout(remapped, layouts[s].engine);
    }
  }

  // --- Painting -------------------------------------------------------------

  @override
  void paint(Canvas canvas, Size size) {
    if (metadata.isNotLoaded || _systems.isEmpty) return;

    // Shift the whole system right to leave room for the brace/bracket, and
    // down by whatever headroom the music above the top staff needs.
    canvas.translate(_bracePad, contentTopInset);

    final baseline0 = _baseline0;
    // Only the systems the clip can show. A page of `PagedScoreView` is a
    // clipped band of this one painter, and painting every system for every
    // page made a 40-page score paint 40 times over. A system's ink can reach
    // past its block (ledger lines, lyrics), so one block either side stays.
    final clip = canvas.getLocalClipBounds();
    // The last staff of the system painted just before, and its y: the marks
    // above the next system's first staff keep clear of its ink (the gap
    // between systems is fixed, like the one between staves). A system the
    // clip skips leaves no ceiling; it is then out of view anyway.
    ({PendingStaffMarks marks, double y})? previousLast;
    for (var sysIdx = 0; sysIdx < _systems.length; sysIdx++) {
      final layouts = _systems[sysIdx];
      if (layouts.isEmpty) {
        previousLast = null;
        continue;
      }
      final blockTop = _systemTop(sysIdx);
      if (_systemTop(sysIdx + 1) + systemBlockHeight < clip.top ||
          blockTop - systemBlockHeight > clip.bottom) {
        previousLast = null;
        continue;
      }
      canvas.save();
      canvas.translate(0, _systemTop(sysIdx));
      final rec = DisplayListCanvas.of(canvas);
      rec?.beginElement('system', data: {'system': '$sysIdx'});
      final pictures = rec == null && !debugPaintLive
          ? (_pictures?[sysIdx])
          : null;
      if (pictures != null) {
        _replaySystem(canvas, size, sysIdx, pictures, baseline0);
        previousLast = null;
      } else {
        final last = _paintSystem(
          canvas,
          size,
          layouts,
          baseline0,
          system: sysIdx,
          ceiling: previousLast,
        );
        // A replayable system's marks were placed into the open gap the
        // measuring pass made for them, and are not a ceiling for the next
        // system (whose replay could not see one either).
        previousLast = last == null || _isReplayable(sysIdx)
            ? null
            : (
                marks: last,
                y: _systemTop(sysIdx) + _rowOffset(sysIdx, layouts.length - 1),
              );
      }
      rec?.endElement();
      canvas.restore();
    }
  }

  /// Ties and slurs already shaped, per (system, row): later paints draw them
  /// again without recording ink or shaping (shaping depends on the layout
  /// and the font only).
  final Map<(int, int), StaffCurveCache> _curveCache = {};

  /// The same for the slurs between staves, per system, in pairing order.
  final Map<int, List<List<(CubicBezierCurve, bool)>>> _crossCurveCache = {};

  /// Slurs of [system] that start on one staff and end on another staff of
  /// the same braced part (a piano's two hands).
  ///
  /// Each staff only sees its own notes, so such a slur reaches each of them
  /// as an unmatched boundary, the same as a slur broken by a line break.
  /// A start on one staff is paired with the first later end of the same
  /// number on another staff of the same braced group.
  List<
    ({
      int startRow,
      PositionedElement start,
      int endRow,
      PositionedElement end,
      int number,
    })
  >
  _crossStaffSlurs(List<_StaffLayout> layouts, int system) {
    if (layouts.length < 2) return const [];
    // Braced group of every row (null outside a brace).
    final groupOfStaff = <int?>[];
    for (var g = 0; g < groups.length; g++) {
      final braced =
          groups[g].bracket == BracketType.brace && groups[g].staves.length > 1;
      for (var k = 0; k < groups[g].staves.length; k++) {
        groupOfStaff.add(braced ? g : null);
      }
    }
    int? groupOfRow(int row) {
      final real = _realStaff(system, row);
      return real < groupOfStaff.length ? groupOfStaff[real] : null;
    }

    final starts = <({int row, PositionedElement element, int number})>[];
    final ends = <({int row, PositionedElement element, int number})>[];
    for (var row = 0; row < layouts.length; row++) {
      if (groupOfRow(row) == null || _rowTab(system, row) != null) continue;
      final open = <int, PositionedElement>{};
      for (final positioned in SlurRenderer.inReadingOrder(
        layouts[row].elements,
      )) {
        final element = positioned.element;
        if (element is! Note && element is! Chord) continue;
        for (final event in GroupRenderer.slurEventsOf(element)) {
          if (event.type == SlurType.start) {
            open[event.number] = positioned;
          } else if (event.type == SlurType.end) {
            if (open.remove(event.number) == null) {
              ends.add((row: row, element: positioned, number: event.number));
            }
          }
        }
      }
      for (final entry in open.entries) {
        starts.add((row: row, element: entry.value, number: entry.key));
      }
    }
    if (starts.isEmpty || ends.isEmpty) return const [];

    final pairs =
        <
          ({
            int startRow,
            PositionedElement start,
            int endRow,
            PositionedElement end,
            int number,
          })
        >[];
    final used = <int>{};
    for (final start in starts) {
      final group = groupOfRow(start.row);
      var best = -1;
      for (var k = 0; k < ends.length; k++) {
        if (used.contains(k)) continue;
        final end = ends[k];
        if (end.row == start.row ||
            end.number != start.number ||
            groupOfRow(end.row) != group ||
            end.element.position.dx <= start.element.position.dx) {
          continue;
        }
        if (best < 0 ||
            end.element.position.dx < ends[best].element.position.dx) {
          best = k;
        }
      }
      if (best < 0) continue;
      used.add(best);
      pairs.add((
        startRow: start.row,
        start: start.element,
        endRow: ends[best].row,
        end: ends[best].element,
        number: start.number,
      ));
    }
    return pairs;
  }

  /// Paints one system and returns the floating marks of its last staff
  /// (placed, so their ink is final), for the next system's ceiling.
  PendingStaffMarks? _paintSystem(
    Canvas canvas,
    Size size,
    List<_StaffLayout> layouts,
    double baseline0, {
    required int system,
    ({PendingStaffMarks marks, double y})? ceiling,
  }) {
    final pending = _drawSystem(
      canvas,
      size,
      layouts,
      baseline0,
      system: system,
      ceiling: ceiling,
    );
    return pending.isEmpty ? null : pending.last;
  }

  /// Draws one system and returns the floating marks of every staff, placed
  /// (null for a tablature staff).
  ///
  /// With [measure] on, it is the measuring pass of the vertical spacing:
  /// every staff is drawn with its ties, slurs and floating marks placed as
  /// if nothing were above or below it, and nothing that spans two staves
  /// (cross-staff slurs and beams), no barline and no bracket is drawn.
  List<PendingStaffMarks?> _drawSystem(
    Canvas outer,
    Size size,
    List<_StaffLayout> layouts,
    double baseline0, {
    required int system,
    ({PendingStaffMarks marks, double y})? ceiling,
    bool measure = false,
    List<Canvas>? rowCanvases,
  }) {
    // A system laid out by its measured ink, with nothing spanning two of its
    // staves, keeps its marks where the measuring pass put them (into the
    // open gap): every paint, replayed or live, places them the same way.
    final open = measure || _isReplayable(system);
    // Notes drawn by the cross-staff beam pass (skipped by their home staff).
    final skipPerStaff = [
      for (var i = 0; i < layouts.length; i++) _crossStaffNotesOf(layouts, i),
    ];
    _clearRestsOfCrossStaffBeams(layouts, baseline0, system);

    // Slurs whose two ends are on different staves of one keyboard part.
    final crossSlurs = _crossStaffSlurs(layouts, system);
    final crossBoundaries = [
      for (var i = 0; i < layouts.length; i++)
        Map<MusicalElement, Set<(int, bool)>>.identity(),
    ];
    for (final slur in crossSlurs) {
      crossBoundaries[slur.startRow]
          .putIfAbsent(slur.start.element, () => {})
          .add((slur.number, true));
      crossBoundaries[slur.endRow].putIfAbsent(slur.end.element, () => {}).add((
        slur.number,
        false,
      ));
    }
    final renderers = List<StaffRenderer?>.filled(layouts.length, null);

    final rec = DisplayListCanvas.of(outer);
    // Floating marks (dynamics, text, lyrics) of each staff, placed once every
    // staff of the system is drawn so the marks between two staves can keep
    // clear of both.
    final pending = List<PendingStaffMarks?>.filled(layouts.length, null);
    for (var i = 0; i < layouts.length; i++) {
      final tab = _rowTab(system, i);
      if (tab != null && measure) continue;
      // The measuring pass may draw each staff on a canvas of its own (a
      // recording replayed by [paint]), in the staff's own coordinates.
      final own = rowCanvases?[i];
      final canvas = own ?? outer;
      if (own == null) {
        canvas.save();
        canvas.translate(0, _rowOffset(system, i));
      }
      rec?.beginElement(
        'staff',
        data: {'staff': '${_staffIndices?[system][i] ?? i}'},
      );
      if (tab != null) {
        _paintTabStaff(
          canvas,
          size,
          _realStaff(system, i),
          layouts[i],
          tab,
          baseline0,
          measureNumbers: i == 0 && showMeasureNumbers,
        );
        rec?.endElement();
        canvas.restore();
        continue;
      }
      final coords = StaffCoordinateSystem(
        staffSpace: staffSpace,
        staffBaseline: Offset(0, baseline0),
      );
      final renderer = StaffRenderer(
        coordinates: coords,
        metadata: metadata,
        theme: theme,
      );
      pending[i] = renderer.collectStaff(
        canvas,
        layouts[i].elements,
        size,
        layoutEngine: layouts[i].engine,
        // Barlines are drawn once across the whole system below, so the staves
        // don't draw their own (which would double up and not connect).
        renderBarlines: false,
        skipNotes: skipPerStaff[i],
        // Bar numbers belong to the SYSTEM, so only the top staff prints them.
        renderMeasureNumbers: i == 0 && showMeasureNumbers,
        crossStaffSlurBoundaries: crossBoundaries[i],
        curveCache: _curveCache.putIfAbsent((system, i), StaffCurveCache.new),
        // Ties and slurs wait until every staff's notes are drawn, so each
        // can see the staves next to it.
        deferCurves: true,
      );
      renderers[i] = renderer;
      rec?.endElement();
      if (own == null) canvas.restore();
    }

    for (var i = 0; i < layouts.length; i++) {
      final renderer = renderers[i];
      if (renderer == null) continue;
      final own = rowCanvases?[i];
      final canvas = own ?? outer;
      if (own == null) {
        canvas.save();
        canvas.translate(0, _rowOffset(system, i));
      }
      rec?.beginElement(
        'staff',
        data: {'staff': '${_staffIndices?[system][i] ?? i}'},
      );
      // The curves' ink joins the staff's ink profile: the floating marks are
      // placed after them, around them.
      final ink = pending[i]?.ink;
      renderer.renderDeferredCurves(
        ink == null
            ? canvas
            : InkTrackingCanvas(
                inner: canvas,
                metadata: metadata,
                profile: ink,
                resolution: staffSpace / 4,
              ),
        // Measured into an open gap, a curve keeps its own shape and the gap
        // is opened for it.
        neighbours: open
            ? const []
            : [
                for (final j in [i - 1, i + 1])
                  if (j >= 0 && j < layouts.length && renderers[j] != null)
                    (
                      renderers[j]!,
                      _rowOffset(system, j) - _rowOffset(system, i),
                    ),
              ],
      );
      rec?.endElement();
      if (own == null) canvas.restore();
    }
    final canvas = outer;

    if (measure) {
      for (var i = 0; i < layouts.length; i++) {
        pending[i]?.finish(rowCanvases?[i] ?? canvas);
      }
      return pending;
    }

    // Cross-staff slurs, drawn once the ink of both staves is known.
    final crossCache = _crossCurveCache[system];
    final crossLog = crossCache == null
        ? <List<(CubicBezierCurve, bool)>>[]
        : null;
    for (var k = 0; k < crossSlurs.length; k++) {
      final slur = crossSlurs[k];
      final from = renderers[slur.startRow];
      final to = renderers[slur.endRow];
      if (from == null || to == null) {
        crossLog?.add(const []);
        continue;
      }
      canvas.save();
      canvas.translate(0, _rowOffset(system, slur.startRow));
      rec?.beginElement('slur', data: {'crossStaff': 'true'});
      final slurInk = InkTrackingCanvas(
        inner: canvas,
        metadata: metadata,
        resolution: staffSpace / 4,
      );
      if (crossCache != null) {
        if (k < crossCache.length) {
          from.slurRenderer.drawRecordedCurves(
            slurInk,
            crossCache[k],
            slurColor: theme.slurColor ?? theme.noteheadColor,
            tieColor: theme.tieColor ?? theme.noteheadColor,
          );
        }
      } else {
        final log = <(CubicBezierCurve, bool)>[];
        from.slurRenderer.drawLog = log;
        from.slurRenderer.renderCrossStaffSlur(
          canvas: slurInk,
          start: slur.start,
          end: slur.end,
          endStaff: to.slurRenderer,
          endOffset:
              _rowOffset(system, slur.endRow) -
              _rowOffset(system, slur.startRow),
          startClef: from.currentClef ?? Clef(clefType: ClefType.treble),
          endClef: to.currentClef ?? Clef(clefType: ClefType.treble),
          color: theme.slurColor ?? theme.noteheadColor,
        );
        from.slurRenderer.drawLog = null;
        crossLog!.add(log);
      }
      rec?.endElement();
      canvas.restore();
      // The slur crosses the gap: every staff's profile gets its ink, and its
      // curve profile too (a hairpin is not to be crossed by a slur).
      for (var i = 0; i < layouts.length; i++) {
        final marks = pending[i];
        if (marks == null) continue;
        final dy = _rowOffset(system, i) - _rowOffset(system, slur.startRow);
        for (final b in slurInk.boxes) {
          marks.ink.addLTRB(b.left, b.top - dy, b.right, b.bottom - dy);
          marks.strokes.addLTRB(b.left, b.top - dy, b.right, b.bottom - dy);
        }
      }
    }
    if (crossLog != null) _crossCurveCache[system] = crossLog;

    // Cross-staff beam groups, drawn after the staves so the beam sits
    // between. Their notes, stems and beams live in the gap where the marks
    // between the staves go, so their ink is recorded into every staff's
    // profile (in that staff's coordinates) before any mark is placed.
    final crossInk = InkTrackingCanvas(
      inner: canvas,
      metadata: metadata,
      resolution: staffSpace / 4,
    );
    rec?.beginElement('beam', data: {'crossStaff': 'true'});
    _drawCrossStaffBeams(crossInk, baseline0, layouts, system);
    rec?.endElement();
    if (crossInk.boxes.isNotEmpty) {
      for (var i = 0; i < layouts.length; i++) {
        final ink = pending[i]?.ink;
        if (ink == null) continue;
        final dy = _rowOffset(system, i);
        for (final b in crossInk.boxes) {
          ink.addLTRB(b.left, b.top - dy, b.right, b.bottom - dy);
        }
      }
    }

    // Top to bottom, so a staff's marks above it see the marks the staff
    // over it has just placed below itself.
    for (var i = 0; i < layouts.length; i++) {
      final marks = pending[i];
      if (marks == null) continue;
      canvas.save();
      canvas.translate(0, _rowOffset(system, i));
      rec?.beginElement(
        'staff',
        data: {'staff': '${_staffIndices?[system][i] ?? i}'},
      );
      if (open) {
        marks.finish(canvas);
        rec?.endElement();
        canvas.restore();
        continue;
      }
      marks.finish(
        canvas,
        below: i + 1 < layouts.length ? pending[i + 1] : null,
        belowOffset: i + 1 < layouts.length
            ? _rowOffset(system, i + 1) - _rowOffset(system, i)
            : 0.0,
        above: i > 0 ? pending[i - 1] : ceiling?.marks,
        aboveOffset: i > 0
            ? _rowOffset(system, i) - _rowOffset(system, i - 1)
            : ceiling == null
            ? 0.0
            : _systemTop(system) + _rowOffset(system, 0) - ceiling.y,
      );
      rec?.endElement();
      canvas.restore();
    }

    _paintSystemFrame(canvas, system, layouts, baseline0);
    return pending;
  }

  /// Draws what belongs to the whole of system [system]: its barlines across
  /// the staves, the brace or bracket of each group and the line that joins
  /// the staves at the left edge.
  void _paintSystemFrame(
    Canvas canvas,
    int system,
    List<_StaffLayout> layouts,
    double baseline0,
  ) {
    final rec = DisplayListCanvas.of(canvas);
    // Vertical extent of the system: top line of the first staff to the bottom
    // line of the last staff (staff lines span 4 staff spaces around baseline).
    final lastRow = layouts.length - 1;
    final topY = _rowOffset(system, 0) + baseline0 - _rowHalf(system, 0);
    final bottomY =
        _rowOffset(system, lastRow) + baseline0 + _rowHalf(system, lastRow);

    // Draw every barline once as a continuous line spanning the whole system,
    // so connected staves share unbroken barlines (and the final barline too).
    // A tablature staff keeps its barlines to itself: guitar notation and its
    // tab are read as two staves, and a line through the rhythm below the tab
    // would cross its stems.
    final barlines = _systemBarlines(layouts);
    for (final span in _barlineSpans(system, layouts.length)) {
      final spanTop =
          _rowOffset(system, span.first) +
          baseline0 -
          _rowHalf(system, span.first);
      final spanBottom =
          _rowOffset(system, span.last) +
          baseline0 +
          _rowHalf(system, span.last);
      for (final bl in barlines) {
        rec?.beginElement('barline', data: {'type': bl.type.name});
        _drawSystemBarline(canvas, bl.x, bl.type, spanTop, spanBottom);
        rec?.endElement();
      }
    }

    // Each group carries its own brace/bracket, spanning only its own staves.
    final bracket = BracketRenderer(
      coordinates: StaffCoordinateSystem(
        staffSpace: staffSpace,
        staffBaseline: Offset(0, baseline0),
      ),
      theme: theme,
      metadata: metadata,
    );
    // Staff lines are drawn from x = 0 (the coordinate origin), so the
    // brace/bracket caps them there and extends left into the reserved _bracePad
    // margin (the whole system is already translated right by _bracePad).
    const leftX = 0.0;
    var staffIdx = 0;
    final shown = _staffIndices?[system];
    for (final g in groups) {
      // The group's staves this system shows, by their drawn row.
      final rows = shown == null
          ? [for (var v = staffIdx; v < staffIdx + g.staves.length; v++) v]
          : [
              for (var v = 0; v < shown.length; v++)
                if (shown[v] >= staffIdx &&
                    shown[v] < staffIdx + g.staves.length)
                  v,
            ];
      if (rows.isNotEmpty) {
        final gTop =
            baseline0 +
            _rowOffset(system, rows.first) -
            _rowHalf(system, rows.first);
        final gBottom =
            baseline0 +
            _rowOffset(system, rows.last) +
            _rowHalf(system, rows.last);
        rec?.beginElement('bracket', source: g);
        bracket.render(canvas, g, gTop, gBottom, leftX);
        rec?.endElement();
      }
      staffIdx += g.staves.length;
    }

    // A system-start barline at the left edge joins every staff of the system
    // (the vertical line the brace/bracket caps) — present on any grand staff
    // or multi-staff system, not just multi-group scores.
    if (layouts.length > 1) {
      final paint = Paint()
        ..color = theme.barlineColor
        ..strokeWidth =
            metadata.getEngravingDefault('thinBarlineThickness', 0.16) *
            staffSpace;
      rec?.beginElement('barline', data: {'type': 'systemStart'});
      canvas.drawLine(Offset(leftX, topY), Offset(leftX, bottomY), paint);
      rec?.endElement();
    }
  }

  /// Paints system [system] from the recordings its measuring pass made of
  /// each staff, at the staves' final positions: the floating marks were
  /// placed into the open gap there and the gap made room for them, so
  /// nothing is drawn or placed again. Tablature staves and the frame are
  /// drawn live.
  void _replaySystem(
    Canvas canvas,
    Size size,
    int system,
    List<ui.Picture?> pictures,
    double baseline0,
  ) {
    final layouts = _systems[system];
    for (var i = 0; i < layouts.length; i++) {
      canvas.save();
      canvas.translate(0, _rowOffset(system, i));
      final tab = _rowTab(system, i);
      final picture = i < pictures.length ? pictures[i] : null;
      if (tab != null) {
        _paintTabStaff(
          canvas,
          size,
          _realStaff(system, i),
          layouts[i],
          tab,
          baseline0,
          measureNumbers: i == 0 && showMeasureNumbers,
        );
      } else if (picture != null) {
        canvas.drawPicture(picture);
      }
      canvas.restore();
    }
    _paintSystemFrame(canvas, system, layouts, baseline0);
  }

  /// Runs of staves whose barlines are drawn as one line: all of them when no
  /// staff is tablature, otherwise each tablature staff on its own and each
  /// run of notation staves between them.
  List<({int first, int last})> _barlineSpans(int system, int count) {
    if (!_hasTab) return [(first: 0, last: count - 1)];
    final out = <({int first, int last})>[];
    var start = 0;
    for (var i = 0; i < count; i++) {
      if (_rowTab(system, i) != null) {
        if (i > start) out.add((first: start, last: i - 1));
        out.add((first: i, last: i));
        start = i + 1;
      }
    }
    if (start < count) out.add((first: start, last: count - 1));
    return out;
  }

  /// A renderer for tablature staff [i] with its middle line at [middleY].
  TabStaffRenderer _tabRenderer(int i, double middleY) => TabStaffRenderer(
    staffSpace: staffSpace,
    metadata: metadata,
    theme: theme,
    metrics: _tabMetrics[i]!,
    tuning: _allStaves[i].effectiveTabTuning,
    middleY: middleY,
  );

  /// Paints tablature staff [i] of a system: lines, frets, rhythm and
  /// techniques through [TabStaffRenderer], then the marks a tab staff shares
  /// with notation (tempo, text, repeat signs) through [StaffRenderer], lifted
  /// so they clear the taller staff.
  void _paintTabStaff(
    Canvas canvas,
    Size size,
    int i,
    _StaffLayout layout,
    TabStaffMetrics metrics,
    double baseline0, {
    required bool measureNumbers,
  }) {
    _tabRenderer(i, baseline0).render(
      canvas,
      layout.elements,
      layout.engine,
      measureNumbers: measureNumbers ? layout.engine.measureNumbers : null,
    );
    final marks = [
      for (final pe in layout.elements)
        if (pe.element is! Note &&
            pe.element is! Chord &&
            pe.element is! Rest &&
            pe.element is! Tuplet &&
            pe.element is! Clef &&
            pe.element is! KeySignature &&
            pe.element is! TimeSignature &&
            pe.element is! Dynamic &&
            pe.element is! Space)
          pe,
    ];
    if (!marks.any((pe) => pe.element is! Barline)) return;
    final lift =
        metrics.halfHeight -
        staffSpace * 2 +
        math.max(0.0, metrics.techniqueRoom - staffSpace * 0.6);
    canvas.save();
    canvas.translate(0, -lift);
    StaffRenderer(
      coordinates: StaffCoordinateSystem(
        staffSpace: staffSpace,
        staffBaseline: Offset(0, baseline0),
      ),
      metadata: metadata,
      theme: theme,
    ).renderStaff(
      canvas,
      marks,
      size,
      layoutEngine: layout.engine,
      renderBarlines: false,
      renderMeasureNumbers: false,
      drawStaffLines: false,
    );
    canvas.restore();
  }

  /// Row of [system] whose middle line is nearest [y] (system coordinates).
  int _nearestStaff(int system, double y, int count) {
    var best = 0;
    var bestDistance = double.infinity;
    for (var i = 0; i < count; i++) {
      final d = (y - (_baseline0 + _rowOffset(system, i))).abs();
      if (d < bestDistance) {
        bestDistance = d;
        best = i;
      }
    }
    return best;
  }

  /// The system's barlines (x + type), taken from the (aligned) first staff —
  /// all staves share the same measure structure in a group.
  List<({double x, BarlineType type})> _systemBarlines(
    List<_StaffLayout> layouts,
  ) {
    if (layouts.isEmpty) return const [];
    final out = <({double x, BarlineType type})>[];
    for (final pe in layouts.first.elements) {
      if (pe.element is Barline) {
        out.add((x: pe.position.dx, type: (pe.element as Barline).type));
      }
    }
    return out;
  }

  /// Draws a single system-spanning barline of the given [type] from [topY] to
  /// [bottomY]. Normal barlines are one thin line; final/heavy barlines add a
  /// thick line; double/light-light draws two thin lines.
  void _drawSystemBarline(
    Canvas canvas,
    double x,
    BarlineType type,
    double topY,
    double bottomY,
  ) {
    final thin =
        metadata.getEngravingDefault('thinBarlineThickness', 0.16) * staffSpace;
    final thick =
        metadata.getEngravingDefault('thickBarlineThickness', 0.5) * staffSpace;
    final color = theme.barlineColor;
    Paint p(double w) => Paint()
      ..color = color
      ..strokeWidth = w
      ..strokeCap = StrokeCap.butt;
    void line(double cx, double w) =>
        canvas.drawLine(Offset(cx, topY), Offset(cx, bottomY), p(w));

    switch (type) {
      case BarlineType.final_:
      case BarlineType.lightHeavy:
        line(x, thin);
        line(x + thin * 0.5 + staffSpace * 0.45 + thick * 0.5, thick);
        break;
      case BarlineType.heavy:
        line(x, thick);
        break;
      case BarlineType.double:
      case BarlineType.lightLight:
        line(x, thin);
        line(x + staffSpace * 0.45, thin);
        break;
      case BarlineType.none:
        break;
      default:
        line(x, thin);
    }
  }

  // --- Cross-staff beams ----------------------------------------------------

  /// Notes of staff [home] that belong to a beam group containing a cross-staff
  /// note. The home staff skips drawing them; the cross-staff pass draws them.
  Set<Note> _crossStaffNotesOf(List<_StaffLayout> layouts, int home) {
    final out = <Note>{};
    for (final g in _crossStaffGroups(layouts[home])) {
      out.addAll(g);
    }
    return out;
  }

  /// Beam runs (start..end) among positioned elements that contain a
  /// cross-staff note. Works regardless of whether the beam was rendered via the
  /// advanced or the simple path.
  ///
  /// The run is read through [LayoutEngine.beamOf], never off `Note.beam`
  /// (ADR-005): since 2.7.2 the engine publishes its grouping as a value and
  /// leaves the model alone, so the field is null for every automatically
  /// beamed note and this walk found ZERO runs — measured on four quavers with
  /// the middle two cross-staffed, model `[null, null, null, null]` against
  /// engine `[start, end, start, end]`.
  List<List<Note>> _crossStaffGroups(_StaffLayout layout) {
    final groups = <List<Note>>[];
    List<Note>? cur;
    for (final pe in layout.elements) {
      final e = pe.element;
      if (e is! Note) continue;
      switch (layout.engine.beamOf(e)) {
        case BeamType.start:
          cur = [e];
          break;
        case BeamType.inner:
          cur?.add(e);
          break;
        case BeamType.end:
          if (cur != null) {
            cur.add(e);
            if (cur.any((n) => n.crossStaffMove != 0)) groups.add(cur);
            cur = null;
          }
          break;
        case null:
          cur = null;
          break;
      }
    }
    return groups;
  }

  /// 8va/8vb displacement in force at each note of every staff of the system,
  /// built once on first use.
  ///
  /// The cross-staff beam pass below re-derives a notehead's Y from its pitch,
  /// so it has to apply the SAME bracket displacement `LayoutEngine` and
  /// `StaffRenderer` applied — otherwise a cross-staff note under an 8va would
  /// be drawn an octave away from the very beam it belongs to. The clef comes
  /// from the TARGET staff (that is the staff the notehead is printed on) but
  /// the bracket comes from the note's OWN staff, which is where the bracket is
  /// written.
  Map<Note, int>? _octaveShiftCache;

  int _octaveShiftOf(Note note) {
    final cache = _octaveShiftCache ??= _buildOctaveShifts();
    return cache[note] ?? 0;
  }

  Map<Note, int> _buildOctaveShifts() {
    final shifts = <Note, int>{};
    for (final staff in _allStaves) {
      final span = OctaveSpanTracker();
      for (var i = 0; i < staff.measures.length; i++) {
        for (final element in staff.measures[i].allElements) {
          final shift = span.advance(element, measureIndex: i);
          if (shift == 0) continue;
          if (element is Note) {
            shifts[element] = shift;
          } else if (element is Chord) {
            for (final note in element.notes) {
              shifts[note] = shift;
            }
          }
        }
      }
    }
    return shifts;
  }

  /// Draws beam groups that straddle two staves: each notehead on its target
  /// staff, stems reaching a single beam placed between the staves.
  void _drawCrossStaffBeams(
    Canvas canvas,
    double baseline0,
    List<_StaffLayout> layouts,
    int system,
  ) {
    final ss = staffSpace;
    final noteheadChar = metadata.getCodepoint('noteheadBlack');
    final noteheadW =
        (metadata.getGlyphAdvanceWidth('noteheadBlack') ?? 1.18) * ss;
    final stemW = metadata.getEngravingDefault('stemThickness', 0.12) * ss;
    final beamThick = metadata.getEngravingDefault('beamThickness', 0.5) * ss;
    final fontSize = ss * 4.0;
    final stemPaint = Paint()
      ..color = theme.stemColor
      ..strokeWidth = stemW;
    final beamGap = metadata.getEngravingDefault('beamSpacing', 0.25) * ss;
    // The beam colour, like `BeamRenderer`: a theme that colours beams apart
    // from stems colours these too.
    final beamPaint = Paint()..color = theme.beamColor ?? theme.stemColor;

    for (final group in _crossStaffBeamGeometry(layouts, baseline0, system)) {
      final pts = group.points;
      for (final p in pts) {
        // Notehead glyph (noteheadBlack is ~baseline-centred vertically).
        if (noteheadChar.isNotEmpty) {
          final tp = TextPainter(
            text: TextSpan(
              text: noteheadChar,
              style: TextStyle(
                // Never name the font literally: the engine is SMuFL-based,
                // not Bravura-based, and the descriptor is what makes a
                // different SMuFL font swappable.
                fontFamily: metadata.font.fontFamily,
                package: metadata.font.fontPackage,
                fontSize: fontSize,
                color: theme.noteheadColor,
                height: 1.0,
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          final baselineFromTop = tp.computeDistanceToActualBaseline(
            TextBaseline.alphabetic,
          );
          paintTextPainter(canvas, tp, Offset(p.x, p.y - baselineFromTop));
        }
      }
      final beamY = group.beamY;
      if (beamY == null) continue;

      // Stems attach at the notehead edge nearest the beam: a note below the
      // beam stems up (right edge); a note above stems down (left edge).
      double stemXof(({double x, double y}) p) =>
          p.y > beamY ? p.x + noteheadW - stemW * 0.5 : p.x + stemW * 0.5;
      for (final p in pts) {
        final sx = stemXof((x: p.x, y: p.y));
        canvas.drawLine(Offset(sx, p.y), Offset(sx, beamY), stemPaint);
      }
      final xs = [for (final p in pts) stemXof((x: p.x, y: p.y))]..sort();
      canvas.drawRect(
        Rect.fromLTRB(
          xs.first - stemW * 0.5,
          beamY - beamThick / 2,
          xs.last + stemW * 0.5,
          beamY + beamThick / 2,
        ),
        beamPaint,
      );

      // Secondary beams (sixteenths and shorter), stacked towards the side
      // that holds most of the heads, so the stems of those notes run through
      // the whole stack. A run of notes sharing a level gets one beam; a note
      // alone at its level gets a stub a notehead wide, pointing into the
      // group.
      final ordered = [...pts]..sort((a, b) => a.x.compareTo(b.x));
      final below = ordered.where((p) => p.y > beamY).length;
      final step =
          (beamThick + beamGap) * (below * 2 >= ordered.length ? 1 : -1);
      final counts = [
        for (final p in ordered) _beamCountOf(p.note.duration.type),
      ];
      var levels = 1;
      for (final c in counts) {
        if (c > levels) levels = c;
      }
      for (var level = 2; level <= levels; level++) {
        final y = beamY + (level - 1) * step;
        var i = 0;
        while (i < ordered.length) {
          if (counts[i] < level) {
            i++;
            continue;
          }
          var j = i;
          while (j + 1 < ordered.length && counts[j + 1] >= level) {
            j++;
          }
          final left = stemXof((x: ordered[i].x, y: ordered[i].y));
          var right = stemXof((x: ordered[j].x, y: ordered[j].y));
          var from = left;
          if (i == j) {
            // A stub: rightwards from the first note, leftwards otherwise.
            if (i == 0) {
              right = left + noteheadW;
            } else {
              from = left - noteheadW;
              right = left;
            }
          }
          canvas.drawRect(
            Rect.fromLTRB(
              from - stemW * 0.5,
              y - beamThick / 2,
              right + stemW * 0.5,
              y + beamThick / 2,
            ),
            beamPaint,
          );
          i = j + 1;
        }
      }
    }
  }

  /// Where [_drawCrossStaffBeams] draws each cross-staff beam group of a
  /// system, in system coordinates: every note's head (x, y) on the staff it
  /// is printed on, and the centre of the primary beam ([_crossStaffBeamY]),
  /// or null for a group of one, which draws no beam. Shared with
  /// [noteTapAt] so a tap tests the stems that are actually drawn.
  List<
    ({
      List<({Note note, int staff, int measureIndex, double x, double y})>
      points,
      double? beamY,
    })
  >
  _crossStaffBeamGeometry(
    List<_StaffLayout> layouts,
    double baseline0,
    int system,
  ) {
    final ss = staffSpace;
    final groups =
        <
          ({
            List<({Note note, int staff, int measureIndex, double x, double y})>
            points,
            double? beamY,
          })
        >[];
    for (var home = 0; home < layouts.length; home++) {
      // Note X positions from the (aligned) positioned elements.
      final placed = <Note, PositionedElement>{};
      for (final pe in layouts[home].elements) {
        if (pe.element is Note) placed[pe.element as Note] = pe;
      }
      for (final g in _crossStaffGroups(layouts[home])) {
        final pts =
            <({Note note, int staff, int measureIndex, double x, double y})>[];
        for (final note in g) {
          final pe = placed[note];
          if (pe == null) continue;
          final x = pe.position.dx;
          final target = (home + note.crossStaffMove).clamp(
            0,
            _allStaves.length - 1,
          );
          final pos = StaffPositionCalculator.calculate(
            note.pitch,
            // The clef in force on the DESTINATION staff at this X. It used to
            // be that staff's FIRST clef, so a destination staff that changed
            // clef during the system placed every later cross-staff notehead
            // by its opening clef instead.
            _clefAtX(layouts[target].elements, x),
            extraOctaveShift: _octaveShiftOf(note),
          );
          final y = baseline0 + _rowOffset(system, target) - pos * ss * 0.5;
          pts.add((
            note: note,
            staff: target,
            measureIndex: pe.measureIndex,
            x: x,
            y: y,
          ));
        }
        groups.add((points: pts, beamY: _crossStaffBeamY(pts, system)));
      }
    }
    return groups;
  }

  /// Moves a rest that a cross-staff beam of this system runs through away
  /// from the beam, by whole staff spaces (doc/engraving/voices.md, rule 2).
  ///
  /// A cross-staff beam is placed here, after every staff was laid out on its
  /// own, so no staff's layout could see it: a rest of either staff standing
  /// under it in the gap between the staves was drawn through the beam. The
  /// rest moves to the side of the beam its centre is on. The decision is
  /// written into the staff engine's [LayoutEngine.restStaffPositions], which
  /// the staff renderer reads; it is idempotent (a cleared rest stays put).
  void _clearRestsOfCrossStaffBeams(
    List<_StaffLayout> layouts,
    double baseline0,
    int system,
  ) {
    final ss = staffSpace;
    final groups = _crossStaffBeamGeometry(layouts, baseline0, system);
    if (groups.isEmpty) return;
    final noteheadW = metadata.getGlyphWidth('noteheadBlack') * ss;
    for (final group in groups) {
      final beamY = group.beamY;
      if (beamY == null || group.points.length < 2) continue;
      var left = double.infinity, right = double.negativeInfinity;
      var levels = 1;
      for (final p in group.points) {
        if (p.x < left) left = p.x;
        if (p.x + noteheadW > right) right = p.x + noteheadW;
        final count = _beamCountOf(p.note.duration.type);
        if (count > levels) levels = count;
      }
      final reach = ss * (0.25 + 0.75 * (levels - 1));
      final bandTop = beamY - reach, bandBottom = beamY + reach;
      for (var i = 0; i < layouts.length; i++) {
        final engine = layouts[i].engine;
        final baseline = baseline0 + _rowOffset(system, i);
        for (final pe in layouts[i].elements) {
          final rest = pe.element;
          if (rest is! Rest) continue;
          final x = pe.position.dx; // drawn centred on its origin
          if (x <= left || x >= right) continue;
          final box = metadata
              .getGlyphInfo(RestRenderer.glyphNameFor(rest.duration.type))
              ?.boundingBox;
          if (box == null) continue;
          var p = engine.restStaffPositionOf(rest, voiceNumber: pe.voiceNumber);
          double top(int p) => baseline - (p / 2 + box.bBoxNeY) * ss;
          double bottom(int p) => baseline - (p / 2 + box.bBoxSwY) * ss;
          bool hits(int p) =>
              top(p) < bandBottom + ss * 0.25 &&
              bottom(p) > bandTop - ss * 0.25;
          if (!hits(p)) continue;
          final up = (top(p) + bottom(p)) / 2 < beamY;
          var steps = 0;
          while (hits(p) && steps < 8) {
            p += up ? 2 : -2;
            steps++;
          }
          if (!hits(p)) engine.restStaffPositions[rest] = p;
        }
      }
    }
  }

  /// Number of beams a note of [type] carries (1 for an eighth).
  static int _beamCountOf(DurationType type) => switch (type) {
    DurationType.eighth => 1,
    DurationType.sixteenth => 2,
    DurationType.thirtySecond => 3,
    DurationType.sixtyFourth => 4,
    DurationType.oneHundredTwentyEighth => 5,
    _ => 0,
  };

  /// The centre line of the primary beam of a cross-staff group whose heads
  /// are [pts], or null for a group of one.
  ///
  /// * Heads on two staves: a kneed beam halfway between the LOWEST head of
  ///   the upper staff and the HIGHEST head of the lower staff, so every head
  ///   is on the far side of the beam from the other staff. It used to be
  ///   halfway between the extreme heads of the whole group, which put the
  ///   beam through the inner heads as soon as one staff's notes spread out.
  /// * Every head on one staff (all of the group moved to the other staff):
  ///   an ordinary beam, on the side the note farthest from that staff's
  ///   middle line sends it, a standard stem (3.5 spaces plus the stack of
  ///   secondary beams) from the head nearest it. The old midpoint drew the
  ///   beam straight through the heads.
  double? _crossStaffBeamY(
    List<({Note note, int staff, int measureIndex, double x, double y})> pts,
    int system,
  ) {
    if (pts.length < 2) return null;
    final ss = staffSpace;
    final beamThick = metadata.getEngravingDefault('beamThickness', 0.5) * ss;
    final beamGap = metadata.getEngravingDefault('beamSpacing', 0.25) * ss;
    var levels = 1;
    for (final p in pts) {
      final count = _beamCountOf(p.note.duration.type);
      if (count > levels) levels = count;
    }
    final stack = (levels - 1) * (beamThick + beamGap);

    var topStaff = pts.first.staff;
    var bottomStaff = pts.first.staff;
    for (final p in pts) {
      if (p.staff < topStaff) topStaff = p.staff;
      if (p.staff > bottomStaff) bottomStaff = p.staff;
    }

    if (topStaff == bottomStaff) {
      final middleY = _baseline0 + _rowOffset(system, topStaff);
      var farthest = pts.first;
      var minY = pts.first.y, maxY = pts.first.y;
      for (final p in pts) {
        if ((p.y - middleY).abs() > (farthest.y - middleY).abs()) farthest = p;
        if (p.y < minY) minY = p.y;
        if (p.y > maxY) maxY = p.y;
      }
      // The centre of the primary beam: the stem reaches its outer edge.
      final reach =
          SMuFLPositioningEngine.kStandardStemLengthSpaces * ss +
          stack -
          beamThick / 2;
      final stemUp = farthest.y > middleY;
      return stemUp ? minY - reach : maxY + reach;
    }

    var upperLowest = double.negativeInfinity;
    var lowerHighest = double.infinity;
    for (final p in pts) {
      if (p.staff == topStaff) {
        if (p.y > upperLowest) upperLowest = p.y;
      } else if (p.y < lowerHighest) {
        lowerHighest = p.y;
      }
    }
    return (upperLowest + lowerHighest) / 2;
  }

  @override
  bool shouldRepaint(covariant GrandStaffPainter oldDelegate) {
    // The CONTENT, not just the list: an element replaced inside a bar keeps
    // the same `groups` list and often the same geometry, and comparing the
    // list alone left the old raster on screen. A new theme repaints too.
    return !identical(oldDelegate.groups, groups) ||
        oldDelegate.contentSignature != contentSignature ||
        oldDelegate.staffSpace != staffSpace ||
        oldDelegate.staffGap != staffGap ||
        oldDelegate.verticalSpacing != verticalSpacing ||
        oldDelegate.availableWidth != availableWidth ||
        oldDelegate.hideEmptyStaves != hideEmptyStaves ||
        oldDelegate.showMeasureNumbers != showMeasureNumbers ||
        oldDelegate.theme != theme;
  }

  /// [staffGroupsSignature] of [groups] when this painter was built.
  late final int contentSignature;
}

/// The structure of [groups], by identity: their staves, the bars, and every
/// element in them (voices included). `Note` and `Pitch` are immutable, so
/// an edit replaces an object and changes this; adding or removing one
/// changes the counts. The model's mutable inputs are hashed by value: a
/// [Measure]'s beaming, numbering, implicit/irregular flags and inherited
/// meter; [Note.beam]; and the contents of every element's list fields
/// (articulations, ornaments, slurs, lyrics, …), walking into chords and
/// tuplets. See [_signElement].
/// A list field's contents: its length and the identity of each item. The
/// model's elements keep their lists in `final` fields, but the lists
/// themselves are mutable (an articulation added to a note in place), so the
/// field's identity alone misses the edit.
int _signList(int hash, List<Object?>? list) {
  if (list == null) return Object.hash(hash, null);
  hash = Object.hash(hash, list.length);
  for (final item in list) {
    hash = Object.hash(hash, identityHashCode(item));
  }
  return hash;
}

/// One element: its identity and every mutable input it carries — the
/// writable [Note.beam] hint and the contents of each list field — walking
/// into the elements chords and tuplets hold.
int _signElement(int hash, MusicalElement element) {
  hash = Object.hash(hash, identityHashCode(element));
  if (element is Note) {
    hash = Object.hash(hash, element.beam);
    hash = _signList(hash, element.articulations);
    hash = _signList(hash, element.slurs);
    hash = _signList(hash, element.ornaments);
    hash = _signList(hash, element.techniques);
    return _signList(hash, element.syllables);
  }
  if (element is Chord) {
    hash = _signList(hash, element.articulations);
    hash = _signList(hash, element.ornaments);
    hash = Object.hash(hash, element.notes.length);
    for (final note in element.notes) {
      hash = _signElement(hash, note);
    }
    return hash;
  }
  if (element is Tuplet) {
    hash = _signList(hash, element.notes);
    hash = Object.hash(hash, element.elements.length);
    for (final inner in element.elements) {
      hash = _signElement(hash, inner);
    }
    return hash;
  }
  if (element is Rest) return _signList(hash, element.ornaments);
  if (element is TimeSignature) return _signList(hash, element.additiveGroups);
  if (element is Verse) return _signList(hash, element.syllables);
  if (element is FiguredBass) return _signList(hash, element.figures);
  if (element is TabGrp) return _signList(hash, element.notes);
  if (element is Neume) return _signList(hash, element.components);
  if (element is Ligature) return _signList(hash, element.notes);
  if (element is Beam) return _signList(hash, element.notes);
  return hash;
}

int staffGroupsSignature(List<StaffGroup> groups) {
  var hash = groups.length;
  for (final group in groups) {
    // The group itself: a replacement group over the same staves can change
    // the bracket or the name.
    hash = Object.hash(
      hash,
      identityHashCode(group),
      group.bracket,
      group.name,
      group.abbreviation,
      group.connectBarlines,
      group.customSpacing,
      group.staves.length,
    );
    for (final staff in group.staves) {
      hash = Object.hash(
        hash,
        identityHashCode(staff),
        staff.lineCount,
        staff.measures.length,
      );
      for (final measure in staff.measures) {
        hash = Object.hash(
          hash,
          identityHashCode(measure),
          measure.autoBeaming,
          measure.beamingMode,
          Object.hashAll(measure.manualBeamGroups.map(Object.hashAll)),
          measure.number,
          measure.isImplicit,
          measure.isIrregular,
        );
        // By content, like a bar's own meter: an additive meter's groups are
        // a mutable list the beaming reads.
        final inherited = measure.inheritedTimeSignature;
        hash = inherited == null
            ? Object.hash(hash, null)
            : _signElement(hash, inherited);
        for (final element in measure.elements) {
          hash = _signElement(hash, element);
        }
        // Voice by voice, not `allElements`: that flattens the voices away,
        // and moving a note to another voice (which flips its stem) kept the
        // same flat order.
        if (measure is MultiVoiceMeasure) {
          for (final voice in measure.sortedVoices) {
            hash = Object.hash(
              hash,
              identityHashCode(voice),
              voice.number,
              voice.elements.length,
            );
            for (final element in voice.elements) {
              hash = _signElement(hash, element);
            }
          }
        }
      }
    }
  }
  return hash;
}
