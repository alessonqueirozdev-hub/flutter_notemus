// Exact lengths of model elements and the note values a length decomposes to.

import '../../core/chord.dart';
import '../../core/duration.dart';
import '../../core/musical_element.dart';
import '../../core/note.dart';
import '../../core/rest.dart';
import '../../core/space.dart';
import '../../core/tuplet.dart';
import 'score_time.dart';

/// Exact lengths of model elements, and the note values a length is written
/// with.
abstract final class DurationMath {
  /// The plain values the editor writes, longest first: breve to 1/128.
  static const List<DurationType> writableTypes = [
    DurationType.breve,
    DurationType.whole,
    DurationType.half,
    DurationType.quarter,
    DurationType.eighth,
    DurationType.sixteenth,
    DurationType.thirtySecond,
    DurationType.sixtyFourth,
    DurationType.oneHundredTwentyEighth,
  ];

  /// The exact length of [type], undotted.
  static ScoreTime ofType(DurationType type) =>
      ScoreTime((type.value * 8192).round(), 8192);

  /// The exact length of [duration], dots included.
  static ScoreTime of(MusicDuration duration) {
    final base = ofType(duration.type);
    var total = base;
    var dot = base;
    for (var i = 0; i < duration.dots; i++) {
      dot = dot.times(ScoreTime(1, 2));
      total += dot;
    }
    return total;
  }

  /// How much time [element] takes in its voice, exactly. Grace notes and
  /// untimed elements (clefs, dynamics, …) take none.
  static ScoreTime ofElement(MusicalElement element) {
    if (element is Note) {
      return element.isGraceNote ? ScoreTime.zero : of(element.duration);
    }
    if (element is Rest) return of(element.duration);
    if (element is Chord) return of(element.duration);
    if (element is Space) return of(element.duration);
    if (element is Tuplet) {
      var written = ScoreTime.zero;
      for (final child in element.elements) {
        written += ofElement(child);
      }
      if (element.actualNotes <= 0) return written;
      return written.times(ScoreTime(element.normalNotes, element.actualNotes));
    }
    return ScoreTime.zero;
  }

  /// The single note value (with up to [maxDots] dots) that is exactly
  /// [length] long, or null.
  static MusicDuration? exact(ScoreTime length, {int maxDots = 2}) {
    for (final type in writableTypes) {
      for (var dots = 0; dots <= maxDots; dots++) {
        final d = MusicDuration(type, dots: dots);
        if (of(d) == length) return d;
      }
    }
    return null;
  }

  /// The note values that write [length] starting [onset] into a bar.
  ///
  /// Each value starts on a multiple of its own undotted length when one
  /// fits, so rests and tied notes fall on the beat: 3/4 starting on beat 2
  /// of a 4/4 bar is a quarter then a half, not a half then a quarter. With
  /// [allowDots] a dotted value is used where it fits on its beat (a dotted
  /// half at the start of the bar), which is how tied notes are written;
  /// rests are written without dots.
  ///
  /// [length] must be dyadic (no tuplet fractions) and positive; a length
  /// shorter than 1/128 is not writable and yields an empty list.
  static List<MusicDuration> decompose(
    ScoreTime length, {
    ScoreTime onset = ScoreTime.zero,
    bool allowDots = false,
  }) {
    final result = <MusicDuration>[];
    var remaining = length;
    var position = onset;
    while (remaining.isPositive) {
      MusicDuration? pick;
      MusicDuration? fallback;
      for (final type in writableTypes) {
        final base = ofType(type);
        for (final dots in allowDots ? const [1, 0] : const [0]) {
          final d = MusicDuration(type, dots: dots);
          final value = of(d);
          if (value > remaining) continue;
          fallback ??= d;
          // A dotted value starts on a beat of the next longer value (a
          // dotted quarter on an eighth-note beat would hide the beat).
          final grid = dots == 0 ? base : base * 2;
          if (position.isMultipleOf(grid)) {
            pick = d;
            break;
          }
        }
        if (pick != null) break;
      }
      pick ??= fallback;
      if (pick == null) break;
      result.add(pick);
      final value = of(pick);
      remaining -= value;
      position += value;
    }
    return result;
  }
}
