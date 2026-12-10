// lib/src/beaming/beam_group.dart

import 'package:notemus_core/core/note.dart';
import 'package:notemus_core/src/beaming/beam_segment.dart';
import 'package:notemus_core/src/beaming/beam_types.dart';

/// Represents a group of notes connected by beams with calculated geometry.
/// (Advanced version with slope analysis and beam segments.)
class AdvancedBeamGroup {
  /// Notes in the group (must be consecutive).
  List<Note> notes;

  /// Stem direction for the entire group.
  StemDirection stemDirection = StemDirection.up;

  /// Beam segments (primary, secondary, fractional, etc.).
  final List<BeamSegment> beamSegments = [];

  /// X position at the start of the beam (first note).
  double leftX = 0;

  /// X position at the end of the beam (last note).
  double rightX = 0;

  /// Y position of the beam at the first note (top/base of stem).
  double leftY = 0;

  /// Y position of the beam at the last note (top/base of stem).
  double rightY = 0;

  /// Horizontal offset, per member note, from the note's registered X to the
  /// notehead its stem is drawn from.
  ///
  /// Empty for a group of single notes. A chord takes part in a group through
  /// one of its notes (`BeamGrouper.chordBeamKey`), and its stem stands on the
  /// notehead FARTHEST from the beam, which may sit in another column when
  /// the chord holds a second. Kept as an offset rather than an X so that
  /// moving the chord (the grand-staff aligner does) moves its stem with it.
  final Map<Note, double> stemNoteXOffset = Map<Note, double>.identity();

  /// Y, per member note, of the notehead the stem starts from, when it is not
  /// the member's own: the far notehead of a chord. Empty for single notes.
  final Map<Note, double> stemStartY = Map<Note, double>.identity();

  /// Beam slope.
  double get slope {
    if (rightX == leftX) return 0;
    return (rightY - leftY) / (rightX - leftX);
  }

  /// Whether the beam is horizontal (no slope).
  bool get isHorizontal => leftY == rightY;

  AdvancedBeamGroup({
    required this.notes,
    this.stemDirection = StemDirection.up,
  });

  /// Interpolates the beam Y position at a given X position.
  double interpolateBeamY(double x) {
    if (isHorizontal || rightX == leftX) {
      return leftY;
    }
    return leftY + (slope * (x - leftX));
  }

  @override
  String toString() {
    return 'AdvancedBeamGroup(notes: ${notes.length}, '
        'segments: ${beamSegments.length}, '
        'slope: ${slope.toStringAsFixed(3)}';
  }
}
