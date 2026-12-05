// The note-input state: mode, cursor, current duration and voice.

import '../../core/duration.dart';
import '../../core/pitch.dart';
import 'durations.dart';
import 'score_time.dart';
import 'selection.dart';

/// The two states of a notation editor.
///
/// In [selection] (the default), clicking selects, letters and numbers are
/// commands on the selection, and nothing typed creates music. In
/// [insertion] (key `N`), a cursor shows where the next note goes, the letters
/// A–G write pitches and each note advances the cursor. The same letter is a
/// pitch in one state and a command in the other, which is how `F` can be
/// both "F" and "fermata" without ambiguity.
enum EditorMode { selection, insertion }

/// Where and what the next entered note will be.
class NoteInputState {
  /// The editor's state.
  final EditorMode mode;

  /// Where the next note or rest is written. Meaningful in insertion mode.
  final ScorePoint cursor;

  /// The value the next note or rest gets. Changing it does not move the
  /// cursor: it only says what the next note is worth.
  final MusicDuration duration;

  /// The voice notes are entered in, 1 to 4.
  final int voice;

  /// The last pitch entered, which the next typed letter stays close to.
  final Pitch? lastPitch;

  /// Where the last entered note or rest started, so a chord tone, a tie or
  /// an accidental can be added to it.
  final ScorePoint? lastEntry;

  const NoteInputState({
    this.mode = EditorMode.selection,
    this.cursor = const ScorePoint(0, 0),
    this.duration = const MusicDuration(DurationType.quarter),
    this.voice = 1,
    this.lastPitch,
    this.lastEntry,
  });

  /// Whether the editor is entering notes.
  bool get isInserting => mode == EditorMode.insertion;

  /// The exact length of [duration].
  ScoreTime get length => DurationMath.of(duration);

  NoteInputState copyWith({
    EditorMode? mode,
    ScorePoint? cursor,
    MusicDuration? duration,
    int? voice,
    Pitch? lastPitch,
    bool clearLastPitch = false,
    ScorePoint? lastEntry,
    bool clearLastEntry = false,
  }) => NoteInputState(
    mode: mode ?? this.mode,
    cursor: cursor ?? this.cursor,
    duration: duration ?? this.duration,
    voice: voice ?? this.voice,
    lastPitch: clearLastPitch ? null : (lastPitch ?? this.lastPitch),
    lastEntry: clearLastEntry ? null : (lastEntry ?? this.lastEntry),
  );

  /// The value for a number key, numbered as every notation editor does:
  /// numbers grow with the duration.
  ///
  /// | key | value |
  /// |---|---|
  /// | 1 | 64th |
  /// | 2 | 32nd |
  /// | 3 | 16th |
  /// | 4 | eighth |
  /// | 5 | quarter |
  /// | 6 | half |
  /// | 7 | whole |
  /// | 8 | breve |
  ///
  /// Returns null for any other key.
  static DurationType? durationForKey(int key) => switch (key) {
    1 => DurationType.sixtyFourth,
    2 => DurationType.thirtySecond,
    3 => DurationType.sixteenth,
    4 => DurationType.eighth,
    5 => DurationType.quarter,
    6 => DurationType.half,
    7 => DurationType.whole,
    8 => DurationType.breve,
    _ => null,
  };

  /// The number key for [type], the inverse of [durationForKey].
  static int? keyForDuration(DurationType type) {
    for (var k = 1; k <= 8; k++) {
      if (durationForKey(k) == type) return k;
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is NoteInputState &&
      other.mode == mode &&
      other.cursor == cursor &&
      other.duration == duration &&
      other.voice == voice &&
      other.lastPitch == lastPitch &&
      other.lastEntry == lastEntry;

  @override
  int get hashCode =>
      Object.hash(mode, cursor, duration, voice, lastPitch, lastEntry);

  @override
  String toString() =>
      'NoteInputState(${mode.name}, $cursor, $duration, voice $voice)';
}
