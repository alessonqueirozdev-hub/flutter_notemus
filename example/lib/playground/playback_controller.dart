// Transport for the playground: a clock, the playhead position the score
// views follow, and the notes handed to the platform synthesiser.
//
// What plays where, honestly:
// - the playhead runs everywhere, from `PlaybackPlan` (the same MIDI
//   timeline `MidiMapper` writes to a .mid file);
// - sound comes from `PlaygroundSynth`, which only the web host provides
//   (a Web Audio triangle-wave voice per note). The package's own web audio
//   backend is still a no-op (issue #15), so this is the playground's sound,
//   not the library's.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;

import 'host/playground_host.dart';

/// One note of the sequence, in seconds at the written tempo.
class _SoundingNote {
  const _SoundingNote(this.start, this.end, this.midi, this.velocity);

  final double start;
  final double end;
  final int midi;
  final double velocity;
}

class PlaybackController extends ChangeNotifier {
  PlaybackController({PlaygroundSynth? synth}) : _synth = synth;

  final PlaygroundSynth? _synth;

  /// Whether notes are heard, not only seen.
  bool get hasAudio => _synth != null;

  PlaybackPlan? _plan;
  List<_SoundingNote> _notes = const [];

  /// Where the playhead is; null when stopped. The score views listen.
  final ValueNotifier<PlaybackPosition?> position = ValueNotifier(null);

  /// Seconds into the piece at the written tempo.
  final ValueNotifier<double> elapsed = ValueNotifier(0);

  Ticker? _ticker;
  Timer? _scheduler;
  bool _playing = false;
  double _speed = 1.0;

  // The clock: at audio time [_anchorClock] the piece was at [_anchorPiece].
  double _anchorPiece = 0;
  double _anchorClock = 0;
  final Stopwatch _stopwatch = Stopwatch();
  int _nextNote = 0;

  bool get isPlaying => _playing;
  bool get isLoaded => _plan != null;

  /// Tempo as a fraction of the written one.
  double get speed => _speed;

  /// Length of the piece at the written tempo, in seconds.
  double get duration =>
      (_plan?.duration.inMicroseconds ?? 0) / Duration.microsecondsPerSecond;

  /// Loads [sequence], stopping whatever played.
  void load(MidiSequence? sequence) {
    stop();
    if (sequence == null) {
      _plan = null;
      _notes = const [];
      notifyListeners();
      return;
    }
    final plan = PlaybackPlan.fromSequence(sequence);
    _plan = plan;
    _notes = _collectNotes(plan);
    notifyListeners();
  }

  static List<_SoundingNote> _collectNotes(PlaybackPlan plan) {
    double seconds(int tick) =>
        plan.timeAtTick(tick).inMicroseconds / Duration.microsecondsPerSecond;
    final notes = <_SoundingNote>[];
    for (final track in plan.sequence.tracks) {
      final open = <int, List<({int tick, int velocity})>>{};
      for (final event in track.events) {
        final note = event.note;
        if (note == null) continue;
        if (event.channel == 9) continue; // percussion: no pitched voice
        final key = event.channel * 128 + note;
        final on =
            event.type == MidiEventType.noteOn && (event.velocity ?? 0) > 0;
        final off = event.type == MidiEventType.noteOff ||
            (event.type == MidiEventType.noteOn && (event.velocity ?? 0) == 0);
        if (on) {
          open
              .putIfAbsent(key, () => [])
              .add((tick: event.tick, velocity: event.velocity ?? 80));
        } else if (off) {
          final pending = open[key];
          if (pending == null || pending.isEmpty) continue;
          final start = pending.removeAt(0);
          notes.add(_SoundingNote(
            seconds(start.tick),
            seconds(event.tick),
            note,
            start.velocity / 127.0,
          ));
        }
      }
    }
    notes.sort((a, b) => a.start.compareTo(b.start));
    return notes;
  }

  double get _clock =>
      _synth?.currentTime ?? _stopwatch.elapsedMicroseconds / 1e6;

  double get _now => _playing
      ? _anchorPiece + (_clock - _anchorClock) * _speed
      : elapsed.value;

  Future<void> play() async {
    if (_plan == null || _playing) return;
    if (elapsed.value >= duration) elapsed.value = 0;
    final synth = _synth;
    if (synth != null) {
      try {
        await synth.resume();
      } catch (_) {
        // A browser that refuses audio still gets the playhead.
      }
    }
    _stopwatch
      ..reset()
      ..start();
    _anchorPiece = elapsed.value;
    _anchorClock = _clock + (synth == null ? 0 : 0.06);
    _nextNote = _firstNoteFrom(_anchorPiece);
    _playing = true;
    _ticker ??= Ticker(_onTick);
    _ticker!.start();
    _scheduleAhead();
    _scheduler = Timer.periodic(
      const Duration(milliseconds: 60),
      (_) => _scheduleAhead(),
    );
    notifyListeners();
  }

  int _firstNoteFrom(double piece) {
    var i = 0;
    while (i < _notes.length && _notes[i].start < piece - 1e-6) {
      i++;
    }
    return i;
  }

  /// Hands the synthesiser the notes of the next 400 ms.
  void _scheduleAhead() {
    final synth = _synth;
    if (synth == null || !_playing) return;
    final horizon = _now + 0.4 * _speed;
    while (_nextNote < _notes.length && _notes[_nextNote].start <= horizon) {
      final note = _notes[_nextNote++];
      final at = _anchorClock + (note.start - _anchorPiece) / _speed;
      final length = (note.end - note.start) / _speed;
      synth.schedule(note.midi, at, length, note.velocity);
    }
  }

  void _onTick(Duration _) {
    final now = _now;
    if (now >= duration) {
      stop();
      return;
    }
    elapsed.value = math.max(0, now);
    position.value = _plan?.positionAt(
      Duration(microseconds: (elapsed.value * 1e6).round()),
    );
  }

  void pause() {
    if (!_playing) return;
    elapsed.value = math.max(0, _now);
    _halt();
    notifyListeners();
  }

  void stop() {
    final wasActive = _playing || position.value != null || elapsed.value != 0;
    _halt();
    elapsed.value = 0;
    position.value = null;
    if (wasActive) notifyListeners();
  }

  void _halt() {
    _playing = false;
    _ticker?.stop();
    _scheduler?.cancel();
    _scheduler = null;
    _stopwatch.stop();
    _synth?.stopAll();
  }

  /// Jumps to [seconds] (at the written tempo).
  void seek(double seconds) {
    final target = seconds.clamp(0.0, duration);
    final resume = _playing;
    if (resume) _halt();
    elapsed.value = target;
    position.value = _plan?.positionAt(
      Duration(microseconds: (target * 1e6).round()),
    );
    if (resume) {
      play();
    } else {
      notifyListeners();
    }
  }

  /// Sets the tempo to [value] times the written one.
  void setSpeed(double value) {
    final next = value.clamp(0.25, 2.0);
    if (next == _speed) return;
    if (_playing) {
      final piece = _now;
      _synth?.stopAll();
      _anchorPiece = piece;
      _anchorClock = _clock;
      _speed = next;
      _nextNote = _firstNoteFrom(piece);
      _scheduleAhead();
    } else {
      _speed = next;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _halt();
    _ticker?.dispose();
    _synth?.dispose();
    position.dispose();
    elapsed.dispose();
    super.dispose();
  }
}
