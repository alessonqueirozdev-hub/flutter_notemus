import 'dart:math' as math;

import 'package:notemus_core/core/note.dart';
import 'package:notemus_core/core/time_signature.dart';
import 'package:notemus_core/core/duration.dart';
import 'package:notemus_core/src/beaming/beam_group.dart';
import 'package:notemus_core/src/beaming/beam_segment.dart';
import 'package:notemus_core/src/beaming/beam_types.dart';
import 'package:notemus_core/src/beaming/beat_position_calculator.dart';
import 'package:notemus_core/src/rendering/smufl_positioning_engine.dart';

/// Analyzes note groups and determines beam geometry and structure.
class BeamAnalyzer {
  /// Horizontal correction, in pixels, applied to the stem anchor of an
  /// up-stem so the stem edge lands on the notehead anchor.
  static const double _stemUpXOffsetPixels = 0.7;

  /// Horizontal correction, in pixels, applied to the stem anchor of a
  /// down-stem so the stem edge lands on the notehead anchor.
  static const double _stemDownXOffsetPixels = -0.8;

  final double staffSpace;
  final double noteheadWidth;
  final SMuFLPositioningEngine positioningEngine;

  BeamAnalyzer({
    required this.staffSpace,
    required this.noteheadWidth,
    required this.positioningEngine,
  });

  AdvancedBeamGroup analyzeAdvancedBeamGroup(
    List<Note> notes,
    TimeSignature timeSignature, {
    Map<Note, double>? noteXPositions,
    Map<Note, int>? noteStaffPositions,
    Map<Note, double>? noteYPositions, // absolute Y in pixels
    StemDirection? stemDirection,
    List<BeamObstacle> obstacles = const [],
  }) {
    if (notes.isEmpty) {
      throw ArgumentError('Beam group cannot be empty');
    }

    final group = AdvancedBeamGroup(notes: notes);
    // A forced direction comes from the voice: in a bar with two voices on
    // one staff the upper voice stems up and the lower one down whatever the
    // pitch (Gould, *Behind Bars*, "Two parts on a stave").
    group.stemDirection =
        stemDirection ?? _calculateStemDirection(notes, noteStaffPositions);
    final stemXPositions = _calculateXPositions(group, noteXPositions);
    _calculatePrimaryBeamGeometry(
      group,
      noteStaffPositions,
      noteYPositions,
      stemXPositions,
      obstacles,
    );
    _analyzeSecondaryBeams(group, timeSignature);
    return group;
  }

  /// Minimum length, in staff spaces, required for every stem of a beamed
  /// group with [beamCount] beams.
  ///
  /// Exposed so callers and tests can assert the invariant enforced by
  /// [analyzeAdvancedBeamGroup]: for every note of the returned group,
  /// `(noteY - group.interpolateBeamY(stemX)).abs()` is at least
  /// `minimumStemLengthSpaces(beamCount: ...) * staffSpace`, and the notehead
  /// always stays on the far side of the beam line.
  ///
  /// Delegates to [SMuFLPositioningEngine.minimumStemLengthSpaces], which
  /// derives the secondary-beam allowance from the font `engravingDefaults`.
  double minimumStemLengthSpaces({required int beamCount}) =>
      positioningEngine.minimumStemLengthSpaces(beamCount: beamCount);

  /// Maximum length, in staff spaces, targeted for every stem of a beamed
  /// group with [beamCount] beams.
  ///
  /// Unlike [minimumStemLengthSpaces] this is a target and not an invariant:
  /// see [SMuFLPositioningEngine.maximumStemLengthSpaces]; [placeBeam]
  /// penalises a stem past it and steepens the slant where the width allows.
  double maximumStemLengthSpaces({required int beamCount}) =>
      positioningEngine.maximumStemLengthSpaces(beamCount: beamCount);

  StemDirection _calculateStemDirection(
    List<Note> notes,
    Map<Note, int>? noteStaffPositions,
  ) {
    if (noteStaffPositions == null || noteStaffPositions.isEmpty) {
      return StemDirection.up; // Default
    }

    // The center line is always staffPosition = 0.
    const int centerLine = 0;

    Note? farthest;
    int maxDistance = 0;
    for (final note in notes) {
      final pos = noteStaffPositions[note];
      if (pos != null) {
        final distance = (pos - centerLine).abs();
        if (distance > maxDistance) {
          maxDistance = distance;
          farthest = note;
        }
      }
    }

    if (farthest == null) {
      return StemDirection.up;
    }

    final farthestPos = noteStaffPositions[farthest]!;
    return farthestPos >= centerLine ? StemDirection.down : StemDirection.up;
  }

  /// Computes the stem X of every note of the group and stores the beam
  /// endpoints (`leftX`/`rightX`) on [group].
  ///
  /// Returns the stem X of each note, in the same order as `group.notes`.
  /// The inner notes are needed by the fit-and-shift pass, which measures the
  /// stem length of every note against the beam line, not just the endpoints.
  List<double> _calculateXPositions(
    AdvancedBeamGroup group,
    Map<Note, double>? noteXPositions,
  ) {
    if (noteXPositions == null || noteXPositions.isEmpty) {
      final stemXPositions = List<double>.generate(
        group.notes.length,
        (index) => index * staffSpace * 2,
      );
      group.leftX = 0;
      group.rightX = (group.notes.length - 1) * staffSpace * 2;
      return stemXPositions;
    }

    final stemXPositions = <double>[
      for (final note in group.notes)
        _stemXForNote(note, noteXPositions[note] ?? 0, group.stemDirection),
    ];

    group.leftX = stemXPositions.first;
    group.rightX = stemXPositions.last;
    return stemXPositions;
  }

  /// Returns the X of the stem of [note] whose notehead origin is at [noteX].
  double _stemXForNote(Note note, double noteX, StemDirection stemDirection) {
    final noteheadGlyph = note.duration.type.glyphName;
    final stemUp = stemDirection == StemDirection.up;

    final stemAnchor = stemUp
        ? positioningEngine.getStemUpAnchor(noteheadGlyph)
        : positioningEngine.getStemDownAnchor(noteheadGlyph);

    final xOffset = stemUp ? _stemUpXOffsetPixels : _stemDownXOffsetPixels;

    return noteX + (stemAnchor.dx * staffSpace - xOffset);
  }

  /// Places the primary beam line: slant, then height, then quantization.
  ///
  /// The rules are written out, with their sources, in
  /// `doc/engraving/beams.md`. In short, working in staff spaces with heights
  /// measured TOWARDS the beam (up for an up-stem group, down for a down-stem
  /// one, so both directions share one code path):
  ///
  /// 1. **Slant** ([idealSlantSpaces]): the interval from the first to the
  ///    last note, read from Gould's table, in the direction of the melody;
  ///    horizontal for a concave group (an inner note nearer the beam than
  ///    both ends), for equal end notes and for an alternating figure; never
  ///    steeper than [kMaximumBeamSlope] of the group's width.
  /// 2. **Height**: the shortest stem, which is the note nearest the beam,
  ///    gets the standard length ([SMuFLPositioningEngine.kStandardStemLengthSpaces]
  ///    plus the secondary beams); no stem is ever shorter than
  ///    [minimumStemLengthSpaces], so the beam clears every notehead of the
  ///    group; a group whose stems point into the staff from far outside it
  ///    reaches at least the middle line.
  /// 3. **Quantization**: wherever a beam lies on the staff, each of its ends
  ///    straddles, sits on or hangs from a staff line ([isQuantizedBeamCentre]),
  ///    so no beam leaves a thin wedge of white against a line.
  /// 4. **Choice**: every candidate on a quarter-space grid that satisfies the
  ///    hard rules (minimum stems, quantization) is scored by how far it is
  ///    from the ideal stem length and slant, and by how much any stem runs
  ///    past [maximumStemLengthSpaces]; the cheapest wins.
  void _calculatePrimaryBeamGeometry(
    AdvancedBeamGroup group,
    Map<Note, int>? noteStaffPositions,
    Map<Note, double>? noteYPositions, // absolute Y in pixels
    List<double> stemXPositions,
    List<BeamObstacle> obstacles,
  ) {
    if (noteStaffPositions == null || noteStaffPositions.isEmpty) {
      throw ArgumentError(
        'noteStaffPositions is required for beam geometry calculation',
      );
    }

    if (noteYPositions == null || noteYPositions.isEmpty) {
      throw ArgumentError(
        'noteYPositions is required for beam geometry calculation',
      );
    }

    final positions = <int>[];
    final ys = <double>[];
    for (final note in group.notes) {
      final position = noteStaffPositions[note];
      if (position == null) {
        throw ArgumentError(
          'Missing staff positions for one or more notes in the beam group',
        );
      }
      final y = noteYPositions[note];
      if (y == null) throw ArgumentError('Note Y positions not found');
      positions.add(position);
      ys.add(y);
    }

    var maxBeams = 0;
    for (final note in group.notes) {
      final beams = _getBeamCount(note.duration);
      if (beams > maxBeams) maxBeams = beams;
    }

    final stemUp = group.stemDirection == StemDirection.up;
    final placement = placeBeam(
      staffPositions: positions,
      stemXSpaces: [
        for (var i = 0; i < positions.length; i++)
          (i < stemXPositions.length
                  ? stemXPositions[i]
                  : stemXPositions.last) /
              staffSpace,
      ],
      stemUp: stemUp,
      beamCount: maxBeams,
      obstacles: [
        for (final o in obstacles)
          (x: o.x / staffSpace, reach: stemUp ? o.top : -o.bottom),
      ],
    );

    // Heights are measured from the middle line, which every notehead of the
    // group agrees on: y = middleY - position * staffSpace / 2.
    final middleY = ys.first + positions.first * staffSpace / 2;
    final sign = stemUp ? 1.0 : -1.0;
    group.leftY = middleY - sign * placement.leftEdge * staffSpace;
    group.rightY = middleY - sign * placement.rightEdge * staffSpace;

    // Safety net: the search above already guarantees the minimum, so this is
    // a no-op unless a caller handed noteheads whose Y disagrees with their
    // staff position.
    _enforceMinimumStemLengths(
      group,
      noteYPositions,
      stemXPositions,
      beamCount: maxBeams,
      stemUp: stemUp,
    );
  }

  /// Steepest slope a beam may take, in staff spaces of rise per staff space
  /// of width: a third of a space per space, about 18 degrees. Notes close
  /// together take less than their interval's slant (Gould, *Behind Bars*,
  /// "Beams": the slant reflects the contour, not the exact interval, and is
  /// reduced when the notes are close).
  static const double kMaximumBeamSlope = 1 / 3;

  /// Grid the beam ends are placed on, in staff spaces.
  static const double kBeamQuantum = 0.25;

  /// White space, in staff spaces, between a beam and a notehead or rest of
  /// another voice under it.
  static const double kObstacleClearance = 0.25;

  /// How far, in staff spaces, another voice may push a beam away from its
  /// own notes before the beam gives up clearing it.
  static const double kMaximumObstacleLift = 2.5;

  /// How far past the outer stems, in staff spaces, an obstacle still counts
  /// as under the beam (about a notehead).
  static const double kObstacleReachX = 1.0;

  /// The slant, in staff spaces of HEIGHT (positive = the beam rises from left
  /// to right), that a group with these staff positions and this width should
  /// take before quantization.
  ///
  /// [staffPositions] are 0 on the middle line and +1 per diatonic step up.
  /// [stemUp] decides which inner notes count as "nearer the beam" for the
  /// concave rule.
  static double idealSlantSpaces({
    required List<int> staffPositions,
    required bool stemUp,
    required double widthSpaces,
  }) {
    if (staffPositions.length < 2) return 0.0;
    final first = staffPositions.first;
    final last = staffPositions.last;
    if (first == last) return 0.0;

    // Concave group: an inner note reaches nearer the beam than BOTH ends, so
    // any slant would leave that note with a stub of a stem or push the whole
    // beam away from the others. Horizontal.
    if (staffPositions.length > 2) {
      final nearerEnd = stemUp ? math.max(first, last) : math.min(first, last);
      for (var i = 1; i < staffPositions.length - 1; i++) {
        final p = staffPositions[i];
        if (stemUp ? p > nearerEnd : p < nearerEnd) return 0.0;
      }
    }

    // An alternating figure (A B A B ...) is a repeated pattern, not a
    // contour: horizontal.
    if (staffPositions.length >= 4) {
      var alternating = true;
      for (var i = 2; i < staffPositions.length; i++) {
        if (staffPositions[i] != staffPositions[i - 2]) {
          alternating = false;
          break;
        }
      }
      if (alternating) return 0.0;
    }

    final steps = (last - first).abs();
    final table = SMuFLPositioningEngine.kBeamSlantByDiatonicStep;
    var slant = table[math.min(steps, table.length - 1)];
    // Never steeper than the width allows, but a group that moves keeps at
    // least the smallest visible slant.
    final widthLimit = widthSpaces * kMaximumBeamSlope;
    if (slant > widthLimit) slant = math.max(kBeamQuantum, widthLimit);
    // On the quarter-space grid, rounding DOWN: a slant is reduced to fit,
    // never exaggerated.
    slant = (slant / kBeamQuantum).floorToDouble() * kBeamQuantum;
    if (slant < kBeamQuantum) slant = kBeamQuantum;
    return last > first ? slant : -slant;
  }

  /// Whether a beam whose centre line is [centre] staff spaces from the middle
  /// line (either direction) is correctly placed against the staff lines.
  ///
  /// Staff lines lie at whole spaces from the middle line (-2 .. 2). A beam
  /// that touches the staff must either straddle a line (its centre on the
  /// line), sit on it or hang from it (its edge on the line, so its centre a
  /// quarter space off with the default half-space beam). A beam whose centre
  /// is in the middle of a space leaves a sliver of white between its edges
  /// and the lines, which reads as a printing fault (Gould, *Behind Bars*,
  /// "Beams", on beam positions within the stave; Ross, *The Art of Music
  /// Engraving*, on beam placement). Off the staff, any position is fine.
  bool isQuantizedBeamCentre(double centre) {
    final halfThickness = positioningEngine.beamThickness / 2;
    // Clear of the outer lines by at least a quarter space: nothing to align.
    if (centre.abs() - halfThickness >= 2.0 + kBeamQuantum - 1e-9) return true;
    final fraction = centre - centre.floorToDouble();
    bool near(double v) => (fraction - v).abs() < 1e-6;
    // Sitting on or hanging from a line puts the centre half a thickness
    // off it.
    return near(0) || near(1) || near(halfThickness) || near(1 - halfThickness);
  }

  /// Places a beam over notes at [staffPositions] whose stems stand at
  /// [stemXSpaces] (in staff spaces, left to right).
  ///
  /// Returns the height of the OUTER edge of the primary beam at the first and
  /// the last stem, in staff spaces from the middle line measured towards the
  /// beam (up for [stemUp], down otherwise), which is where the stems end. See
  /// [_calculatePrimaryBeamGeometry] for the rules.
  ({double leftEdge, double rightEdge}) placeBeam({
    required List<int> staffPositions,
    required List<double> stemXSpaces,
    required bool stemUp,
    required int beamCount,
    List<({double x, double reach})> obstacles = const [],
  }) {
    final n = staffPositions.length;
    final beams = math.max(1, beamCount);
    final sign = stemUp ? 1.0 : -1.0;
    final thickness = positioningEngine.beamThickness;
    final stack =
        positioningEngine.beamThickness + positioningEngine.beamSpacing;
    // Heights towards the beam.
    final u = [for (final p in staffPositions) sign * p / 2];
    final x0 = stemXSpaces.first;
    final width = stemXSpaces.last - x0;

    final minStem = minimumStemLengthSpaces(beamCount: beams);
    final maxStem = maximumStemLengthSpaces(beamCount: beams);
    final idealStem = math.max(
      minStem,
      SMuFLPositioningEngine.kStandardStemLengthSpaces + (beams - 1) * stack,
    );

    final ideal = idealSlantSpaces(
      staffPositions: staffPositions,
      stemUp: stemUp,
      widthSpaces: width,
    );
    // Slant towards the beam's side: u rises where height rises for up-stems
    // and falls for down-stems.
    final idealU = sign * ideal;

    // Candidate slants: from horizontal to the ideal one and, to relieve
    // over-long stems, steeper — up to a space and a half past the ideal, but
    // never past the width limit. Each keeps the melody's direction. They are
    // tried nearest the ideal first, so the search can stop as soon as the
    // slant alone costs more than the best beam found.
    final direction = idealU == 0 ? (u.last - u.first).sign : idealU.sign;
    final steepest = math.min(
      idealU.abs() + 1.5,
      math.max(idealU.abs(), width * kMaximumBeamSlope),
    );
    // Slants are whole quanta in the melody's direction, from 0 to
    // `maxQuanta`; the ideal one is `idealQuanta`. They are visited by
    // increasing distance from it.
    final maxQuanta = direction == 0
        ? 0
        : ((steepest + 1e-9) / kBeamQuantum).floor();
    final idealQuanta = (idealU.abs() / kBeamQuantum).round();

    double? bestCost;
    var bestLeft = 0.0;
    var bestRight = 0.0;

    // Middle-line rule: an outer edge this high puts the innermost beam's
    // centre on the middle line.
    final innermostOffset = thickness / 2 + (beams - 1) * stack;
    // From the outer edge to the inner edge of the whole stack.
    final innerDepth = thickness + (beams - 1) * stack;
    final half = thickness / 2;
    // A level whose centre is farther than this from the middle line is clear
    // of the staff and needs no quantization (see [isQuantizedBeamCentre]).
    final freeBeyond = 2.0 + kBeamQuantum + half;

    bool onLine(double centre) {
      final abs = centre.abs();
      if (abs >= freeBeyond - 1e-9) return true;
      final f = centre - centre.floorToDouble();
      return f < 1e-6 ||
          f > 1 - 1e-6 ||
          (f - half).abs() < 1e-6 ||
          (f - (1 - half)).abs() < 1e-6;
    }

    for (var d = 0; d <= maxQuanta + idealQuanta; d++) {
      // Every slant from here on costs at least this much.
      if (bestCost != null && 1.5 * d * kBeamQuantum >= bestCost) break;
      // Two slants at distance d from the ideal (one when d == 0).
      for (var side = 0; side < (d == 0 ? 1 : 2); side++) {
        final quanta = side == 0 ? idealQuanta + d : idealQuanta - d;
        if (quanta < 0 || quanta > maxQuanta) continue;
        final slant = direction * quanta * kBeamQuantum;
        final slantCost = 1.5 * (slant - idealU).abs();
        if (bestCost != null && slantCost >= bestCost) continue;
        final slope = width > 0 ? slant / width : 0.0;

        // Stem i is `base + slope * dx_i - u_i`, so the shortest stem is
        // `base - floorOffset` and the longest `base + longOffset`.
        var floorOffset = double.negativeInfinity;
        var longOffset = double.negativeInfinity;
        for (var i = 0; i < n; i++) {
          final rise = slope * (stemXSpaces[i] - x0);
          if (u[i] - rise > floorOffset) floorOffset = u[i] - rise;
          if (rise - u[i] > longOffset) longOffset = rise - u[i];
        }
        // Lowest base (outer edge at the first stem) that keeps every stem at
        // least the minimum, and the one that gives the nearest note the
        // standard length.
        var floor = floorOffset + minStem;
        // Another voice's noteheads and rests under the beam: the innermost
        // beam clears each by [kObstacleClearance], unless that would lift
        // the beam more than [kMaximumObstacleLift] (two parts crossing that
        // far are better served by a collision than by absurd stems).
        if (obstacles.isNotEmpty) {
          final noteFloor = floor;
          for (final o in obstacles) {
            if (o.x < x0 - kObstacleReachX ||
                o.x > x0 + width + kObstacleReachX) {
              continue;
            }
            final at = o.x.clamp(x0, x0 + width) - x0;
            final need = o.reach + kObstacleClearance + innerDepth - slope * at;
            if (need > floor && need - noteFloor <= kMaximumObstacleLift) {
              floor = need;
            }
          }
        }
        // The innermost beam reaches the middle line at the group's centre.
        final middleLineBase = innermostOffset - slope * width / 2;
        final idealBase = math.max(
          floor + (idealStem - minStem),
          middleLineBase,
        );

        // Snap the start of the search to the grid (on the beam CENTRE), at
        // or above the floor, so every candidate keeps the minimum stems.
        final start =
            ((floor - half - 1e-9) / kBeamQuantum).ceilToDouble() *
                kBeamQuantum +
            half;
        for (var k = 0; k <= 16; k++) {
          final base = start + k * kBeamQuantum;
          final baseCost = (base - idealBase).abs() + slantCost;
          // Past the ideal height every step only costs more.
          if (bestCost != null && base >= idealBase && baseCost >= bestCost) {
            break;
          }
          if (bestCost != null && baseCost >= bestCost) continue;
          final left = base;
          final right = base + slant;

          // Hard rule: every level of the stack, at both ends, quantized.
          var quantized = true;
          for (var level = 0; level < beams; level++) {
            final offset = half + level * stack;
            if (!onLine(left - offset) || !onLine(right - offset)) {
              quantized = false;
              break;
            }
          }
          if (!quantized) continue;

          var overLong = 0.0;
          if (base + longOffset > maxStem) {
            for (var i = 0; i < n; i++) {
              final stem = base + slope * (stemXSpaces[i] - x0) - u[i];
              if (stem > maxStem) overLong += stem - maxStem;
            }
          }

          final cost = baseCost + 3.0 * overLong;
          if (bestCost == null || cost < bestCost - 1e-9) {
            bestCost = cost;
            bestLeft = left;
            bestRight = right;
          }
          // At or past the ideal height a higher base only lengthens every
          // stem: further from the ideal, never less over-long.
          if (base >= idealBase - 1e-9) break;
        }
      }
    }

    if (bestCost == null) {
      // No quantized candidate in reach (a pathological font thickness):
      // fall back to the unquantized ideal line.
      final slope = width > 0 ? idealU / width : 0.0;
      var base = double.negativeInfinity;
      for (var i = 0; i < n; i++) {
        final need = u[i] + idealStem - slope * (stemXSpaces[i] - x0);
        if (need > base) base = need;
      }
      return (leftEdge: base, rightEdge: base + slope * width);
    }
    return (leftEdge: bestLeft, rightEdge: bestRight);
  }

  /// Rigidly shifts the already-sloped beam line of [group] until every stem
  /// is at least [minimumStemLengthSpaces] long.
  ///
  /// The shift preserves the slope (both endpoints move by the same amount),
  /// so the beam angle chosen by the fit step survives untouched. Because the
  /// stem length is measured as a SIGNED distance (positive when the notehead
  /// is on the correct side of the beam), a notehead that would end up on the
  /// wrong side of the beam produces a large deficit and is pushed back to the
  /// correct side by the same shift - this is the anti-crossing guarantee.
  void _enforceMinimumStemLengths(
    AdvancedBeamGroup group,
    Map<Note, double> noteYPositions,
    List<double> stemXPositions, {
    required int beamCount,
    required bool stemUp,
  }) {
    final minStemLengthPixels =
        minimumStemLengthSpaces(beamCount: beamCount) * staffSpace;

    var requiredShift = 0.0;
    for (var i = 0; i < group.notes.length; i++) {
      if (i >= stemXPositions.length) break;

      final noteY = noteYPositions[group.notes[i]];
      if (noteY == null) continue;

      final beamY = group.interpolateBeamY(stemXPositions[i]);

      // Positive when the notehead sits on the expected side of the beam:
      // below it for up-stems, above it for down-stems.
      final signedStemLength = stemUp ? (noteY - beamY) : (beamY - noteY);

      final deficit = minStemLengthPixels - signedStemLength;
      if (deficit > requiredShift) {
        requiredShift = deficit;
      }
    }

    if (requiredShift <= 0) return;

    // Move the beam AWAY from the noteheads: up (negative Y) for up-stems,
    // down (positive Y) for down-stems.
    final delta = stemUp ? -requiredShift : requiredShift;
    group.leftY += delta;
    group.rightY += delta;
  }

  void _analyzeSecondaryBeams(
    AdvancedBeamGroup group,
    TimeSignature timeSignature,
  ) {
    group.beamSegments.add(
      BeamSegment(
        level: 1,
        startNoteIndex: 0,
        endNoteIndex: group.notes.length - 1,
        isFractional: false,
      ),
    );

    var maxLevel = 1;
    for (final note in group.notes) {
      final beamCount = _getBeamCount(note.duration);
      if (beamCount > maxLevel) {
        maxLevel = beamCount;
      }
    }

    for (int level = 2; level <= maxLevel; level++) {
      _analyzeBeamLevel(group, level, timeSignature);
    }
  }

  void _analyzeBeamLevel(
    AdvancedBeamGroup group,
    int level,
    TimeSignature timeSignature,
  ) {
    int? segmentStart;

    for (int i = 0; i < group.notes.length; i++) {
      final note = group.notes[i];
      final noteBeams = _getBeamCount(note.duration);

      if (noteBeams >= level) {
        segmentStart ??= i;

        final shouldBreak = _shouldBreakSecondaryBeam(
          group,
          i,
          level,
          timeSignature,
        );

        if (shouldBreak && segmentStart != i) {
          group.beamSegments.add(
            BeamSegment(
              level: level,
              startNoteIndex: segmentStart,
              endNoteIndex: i - 1,
              isFractional: false,
            ),
          );
          segmentStart = i;
        }
      } else if (segmentStart != null) {
        if (segmentStart == i - 1) {
          group.beamSegments.add(
            _createFractionalBeam(group, segmentStart, i, level),
          );
        } else {
          group.beamSegments.add(
            BeamSegment(
              level: level,
              startNoteIndex: segmentStart,
              endNoteIndex: i - 1,
              isFractional: false,
            ),
          );
        }
        segmentStart = null;
      }
    }

    if (segmentStart != null) {
      if (segmentStart == group.notes.length - 1) {
        group.beamSegments.add(
          _createFractionalBeam(group, segmentStart, group.notes.length, level),
        );
      } else {
        group.beamSegments.add(
          BeamSegment(
            level: level,
            startNoteIndex: segmentStart,
            endNoteIndex: group.notes.length - 1,
            isFractional: false,
          ),
        );
      }
    }
  }

  bool _shouldBreakSecondaryBeam(
    AdvancedBeamGroup group,
    int noteIndex,
    int beamLevel,
    TimeSignature timeSignature,
  ) {
    if (noteIndex == 0) {
      return false;
    }

    int smallestBeams = 1;
    for (final note in group.notes) {
      final beams = _getBeamCount(note.duration);
      if (beams > smallestBeams) {
        smallestBeams = beams;
      }
    }

    final breakAtLevel = smallestBeams - 2;
    if (beamLevel < breakAtLevel) {
      return false;
    }

    final calculator = BeatPositionCalculator(timeSignature);
    double accumulatedPosition = 0.0;
    for (int i = 0; i < noteIndex; i++) {
      accumulatedPosition += group.notes[i].duration.realValue;
    }

    final noteEvent = NoteEvent(
      positionInBar: accumulatedPosition / calculator.barLengthInWholeNotes(),
      duration: group.notes[noteIndex].duration.realValue,
    );

    final shouldBreak = calculator.shouldBreakBeam(noteEvent);
    return shouldBreak && beamLevel >= breakAtLevel;
  }

  BeamSegment _createFractionalBeam(
    AdvancedBeamGroup group,
    int noteIndex,
    int nextNoteIndex,
    int level,
  ) {
    FractionalBeamSide side;

    if (noteIndex == 0) {
      side = FractionalBeamSide.right;
    } else if (nextNoteIndex >= group.notes.length) {
      side = FractionalBeamSide.left;
    } else {
      final note = group.notes[noteIndex];
      final prevNote = group.notes[noteIndex - 1];
      if (_getDurationValue(note.duration) <
          _getDurationValue(prevNote.duration)) {
        side = FractionalBeamSide.right;
      } else {
        side = FractionalBeamSide.left;
      }
    }

    return BeamSegment(
      level: level,
      startNoteIndex: noteIndex,
      endNoteIndex: noteIndex,
      isFractional: true,
      fractionalSide: side,
      fractionalLength: noteheadWidth,
    );
  }

  int _getBeamCount(Duration duration) {
    return switch (duration.type) {
      DurationType.eighth => 1,
      DurationType.sixteenth => 2,
      DurationType.thirtySecond => 3,
      DurationType.sixtyFourth => 4,
      DurationType.oneHundredTwentyEighth => 5,
      _ => 0,
    };
  }

  double _getDurationValue(Duration duration) {
    return switch (duration.type) {
      DurationType.maxima => 8.0,
      DurationType.long => 4.0,
      DurationType.breve => 2.0,
      DurationType.whole => 1.0,
      DurationType.half => 0.5,
      DurationType.quarter => 0.25,
      DurationType.eighth => 0.125,
      DurationType.sixteenth => 0.0625,
      DurationType.thirtySecond => 0.03125,
      DurationType.sixtyFourth => 0.015625,
      DurationType.oneHundredTwentyEighth => 0.0078125,
      DurationType.twoHundredFiftySixth => 0.00390625,
      DurationType.fiveHundredTwelfth => 0.001953125,
      DurationType.thousandTwentyFourth => 0.0009765625,
      DurationType.twoThousandFortyEighth => 0.00048828125,
    };
  }
}

/// Something of another voice that a beam has to clear: a notehead or a rest.
///
/// [x] is the horizontal centre, in the same pixel space as the note X
/// positions handed to [BeamAnalyzer.analyzeAdvancedBeamGroup]; [top] and
/// [bottom] are its vertical extent in staff spaces above the middle line
/// (up is positive).
typedef BeamObstacle = ({double x, double top, double bottom});
