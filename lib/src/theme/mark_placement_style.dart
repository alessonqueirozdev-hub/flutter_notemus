// lib/src/theme/mark_placement_style.dart

/// Where the marks that float outside the staff go: dynamics, hairpins,
/// expression and tempo text, rehearsal marks and lyrics.
///
/// Every mark is placed against the ink the staff really carries (noteheads,
/// ledger lines, stems, beams, slurs and ties, articulations, tuplet
/// brackets), never inside the staff, and moved away from it (closer only
/// when the neighbouring staff of a grand staff leaves no room). The
/// defaults follow Elaine Gould, *Behind Bars* (2011); the rules and their
/// sources are in `doc/engraving/placement.md`.
///
/// All distances are in staff spaces.
class MarkPlacementStyle {
  const MarkPlacementStyle({
    this.enabled = true,
    this.dynamicsAboveVocalStaves = true,
    this.lyricsBelowDynamics = true,
    this.alignDynamics = true,
    this.dynamicPadding = 0.6,
    this.textPadding = 0.5,
    this.lyricPadding = 0.5,
    this.horizontalPadding = 0.2,
    this.alignmentGap = 4.0,
    this.maxNudge = 0.6,
  });

  /// Places the marks against the staff's ink. When false every mark is drawn
  /// at its fixed nominal position, as before 3.1.
  final bool enabled;

  /// On a staff that carries lyrics, dynamics, hairpins and expression text
  /// go above the staff, leaving the space below to the words (Gould, "Vocal
  /// music"), even when the source placed them below. When false, the
  /// source's placement is followed and the words go below the dynamics (or
  /// above them, see [lyricsBelowDynamics]).
  final bool dynamicsAboveVocalStaves;

  /// When dynamics sit below a sung staff, the lyric lines go below them
  /// (true, the default) or directly under the staff with the dynamics below
  /// the words (false, a common house style in choral editions).
  final bool lyricsBelowDynamics;

  /// Neighbouring dynamics and hairpins share one line, so a run of them does
  /// not zigzag with the notes.
  final bool alignDynamics;

  /// Minimum clear space between a dynamic or hairpin and the ink it clears.
  final double dynamicPadding;

  /// Minimum clear space between tempo, expression or rehearsal text and the
  /// ink it clears.
  final double textPadding;

  /// Minimum clear space above a lyric line.
  final double lyricPadding;

  /// Width checked on either side of a mark beyond its own ink, so it does not
  /// end up grazing a stem just beside it.
  final double horizontalPadding;

  /// Dynamics and hairpins closer than this, edge to edge, share a line.
  final double alignmentGap;

  /// How far a dynamic or a word may slide sideways off its note when no
  /// height clears the ink around it (0 = never).
  final double maxNudge;

  MarkPlacementStyle copyWith({
    bool? enabled,
    bool? dynamicsAboveVocalStaves,
    bool? lyricsBelowDynamics,
    bool? alignDynamics,
    double? dynamicPadding,
    double? textPadding,
    double? lyricPadding,
    double? horizontalPadding,
    double? alignmentGap,
    double? maxNudge,
  }) => MarkPlacementStyle(
    enabled: enabled ?? this.enabled,
    dynamicsAboveVocalStaves:
        dynamicsAboveVocalStaves ?? this.dynamicsAboveVocalStaves,
    lyricsBelowDynamics: lyricsBelowDynamics ?? this.lyricsBelowDynamics,
    alignDynamics: alignDynamics ?? this.alignDynamics,
    dynamicPadding: dynamicPadding ?? this.dynamicPadding,
    textPadding: textPadding ?? this.textPadding,
    lyricPadding: lyricPadding ?? this.lyricPadding,
    horizontalPadding: horizontalPadding ?? this.horizontalPadding,
    alignmentGap: alignmentGap ?? this.alignmentGap,
    maxNudge: maxNudge ?? this.maxNudge,
  );
}
