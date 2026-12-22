// lib/src/rendering/lyric_layout.dart
//
// Where the lyric line goes.
//
// This lived as the same three-line formula copy-pasted into THREE places —
// `NoteRenderer._renderSyllables`, `StaffRenderer._renderLyricHyphens` and
// `StaffRenderer._renderMelismaLines` — which is one decision with three
// chances to drift. It is one function now, and it stopped being a constant.

import 'package:notemus_core/notemus_core.dart' as core;

import '../layout/layout_engine.dart';

/// Vertical placement of sung text under a staff: the core's
/// [core.LyricPlacement], on this package's [PositionedElement].
class LyricLayout {
  /// The old, fixed answer: 1.5 staff spaces below the bottom staff line,
  /// whatever the music does. Kept as the fallback for callers that have no
  /// system to measure, and as the FLOOR for the measured answer so ordinary
  /// scores do not move.
  static double fallbackFirstLineY({
    required double staffBaselineY,
    required double staffSpace,
  }) => core.LyricPlacement.fallbackFirstLineY(
    staffBaselineY: staffBaselineY,
    staffSpace: staffSpace,
  );

  /// The first lyric line for [system], measured against what is actually in
  /// it: below the lowest notehead of the system, at one height across it,
  /// never above [fallbackFirstLineY] (see [core.LyricPlacement.firstLineY]).
  /// A C4 in treble clef used to have its first syllable printed through its
  /// own notehead and ledger line with the fixed offset.
  static double firstLineY({
    required List<PositionedElement> elements,
    required int system,
    required double staffBaselineY,
    required double staffSpace,
  }) => core.LyricPlacement.firstLineY(
    elements: [
      for (final e in elements)
        (element: e.element, system: e.system, y: e.position.dy),
    ],
    system: system,
    staffBaselineY: staffBaselineY,
    staffSpace: staffSpace,
  );
}
