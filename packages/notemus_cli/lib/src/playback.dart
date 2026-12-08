// The MIDI sequence a score plays, and the timeline of note events read off
// it: shared by `midi`, `timeline` and the duration line of `info`.

import 'package:notemus_core/notemus_core.dart';

import 'unfold.dart';

/// How MIDI channels are handed out.
enum ChannelMode {
  /// One channel per part: the staves of a piano share one (the default).
  part,

  /// One channel per staff, as `MidiMapper` does on its own.
  staff,
}

/// A score ready to play: the sequence, its timing plan, and how its bars
/// map back to the written score.
class Playback {
  Playback._({
    required this.written,
    required this.played,
    required this.sequence,
    required this.plan,
    required this.bars,
    required this.warnings,
  });

  /// The score as read.
  final Score written;

  /// The score that was mapped: [written], or its unfolded copy.
  final Score played;

  final MidiSequence sequence;
  final PlaybackPlan plan;

  /// For each bar of [played], the written bar it plays; null when the score
  /// was not unfolded (bar indices are then the written ones).
  final List<PlayedBar>? bars;

  /// What the unfolding and the MIDI mapper reported.
  final List<String> warnings;

  int get ticksPerQuarter => sequence.ticksPerQuarter;

  /// Seconds from the start at [tick], through every tempo change.
  double secondsAt(int tick) => plan.timeAtTick(tick).inMicroseconds / 1e6;

  /// Length of the piece in quarter notes.
  double get quarters => plan.totalTicks / ticksPerQuarter;

  /// Length of the piece in seconds.
  double get seconds => plan.duration.inMicroseconds / 1e6;
}

/// Maps [score] to MIDI.
///
/// [unfold] follows D.C./D.S./Coda/Fine as well as repeats and endings (see
/// [unfoldScore]); without it `MidiMapper` expands repeats and endings only.
/// [bpm], when set, replaces every tempo of the score with one constant tempo.
Playback buildPlayback(
  Score score, {
  bool unfold = true,
  int? bpm,
  ChannelMode channels = ChannelMode.part,
  bool metronome = false,
}) {
  final warnings = <String>[];
  var played = score;
  List<PlayedBar>? bars;
  if (unfold) {
    final unfolded = unfoldScore(score);
    played = unfolded.score;
    bars = unfolded.bars;
    warnings.addAll(unfolded.warnings);
  }
  final options = MidiGenerationOptions(
    defaultBpm: bpm ?? 120,
    includeMetronome: metronome,
    // Already unfolded: nothing is left to repeat.
    repeatDefaultTimes: unfold ? 1 : 2,
    instrumentsByStaff: channels == ChannelMode.part
        ? channelsPerPart(played)
        : const <int, MidiInstrumentAssignment>{},
  );
  var sequence = MidiMapper.fromScore(played, options: options);
  if (bpm != null) sequence = withConstantTempo(sequence, bpm);
  warnings.addAll(sequence.warnings);
  return Playback._(
    written: score,
    played: played,
    sequence: sequence,
    plan: PlaybackPlan.fromSequence(sequence, fallbackBpm: bpm ?? 120),
    bars: bars,
    warnings: warnings,
  );
}

/// One MIDI channel per part (staff group), skipping channel 10 (index 9),
/// which General MIDI keeps for percussion and the mapper for its metronome.
Map<int, MidiInstrumentAssignment> channelsPerPart(Score score) {
  const usable = [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15];
  final result = <int, MidiInstrumentAssignment>{};
  var staffIndex = 0;
  for (var part = 0; part < score.staffGroups.length; part++) {
    final channel = usable[part % usable.length];
    for (var s = 0; s < score.staffGroups[part].staves.length; s++) {
      result[staffIndex++] = MidiInstrumentAssignment(
        channel: channel,
        program: 0,
      );
    }
  }
  return result;
}

/// [sequence] with every tempo event replaced by one [bpm] at tick 0.
MidiSequence withConstantTempo(MidiSequence sequence, int bpm) {
  final tracks = <MidiTrack>[];
  for (var t = 0; t < sequence.tracks.length; t++) {
    final track = sequence.tracks[t];
    final events = [
      if (t == 0) MidiEvent.tempo(tick: 0, bpm: bpm),
      for (final e in track.events)
        if (e.type != MidiEventType.tempo) e,
    ];
    tracks.add(track.copyWith(events: events));
  }
  if (tracks.isEmpty) {
    tracks.add(
      MidiTrack(
        name: 'Conductor',
        channel: 0,
        events: [MidiEvent.tempo(tick: 0, bpm: bpm)],
      ),
    );
  }
  return MidiSequence(
    ticksPerQuarter: sequence.ticksPerQuarter,
    tracks: tracks,
    warnings: sequence.warnings,
    playedMeasures: sequence.playedMeasures,
    noteSpans: sequence.noteSpans,
  );
}

/// One sounding note of the timeline.
class TimelineEvent {
  TimelineEvent({
    required this.tick,
    required this.endTick,
    required this.time,
    required this.duration,
    required this.quarters,
    required this.measure,
    required this.measureIndex,
    required this.pass,
    required this.beat,
    required this.midi,
    required this.velocity,
    required this.channel,
    required this.staff,
    required this.voice,
  });

  final int tick;
  final int endTick;

  /// Seconds from the start.
  final double time;

  /// Seconds.
  final double duration;

  /// Length in quarter notes.
  final double quarters;

  /// The written bar's number, as printed (a pickup is 0).
  final int measure;

  /// Zero-based index of the written bar.
  final int measureIndex;

  /// Pass through a repeat, 1 the first time.
  final int pass;

  /// 1-based beat in the bar, in units of the meter's denominator.
  final double beat;

  /// MIDI key number of the sounding pitch.
  final int midi;
  final int velocity;
  final int channel;

  /// 1-based staff number (in `Score.allStaves` order).
  final int staff;
  final int voice;

  /// The sounding pitch, spelled with sharps (`C#4`; middle C is `C4`).
  String get pitch => pitchNameOf(midi);
}

const _sharpNames = [
  'C',
  'C#',
  'D',
  'D#',
  'E',
  'F',
  'F#',
  'G',
  'G#',
  'A',
  'A#',
  'B',
];

/// `C4` for 60, `A#3` for 58.
String pitchNameOf(int midi) => '${_sharpNames[midi % 12]}${midi ~/ 12 - 1}';

/// The printed bar numbers of [staff]: the bar's own number when it has one,
/// else the count so far, with a leading pickup numbered 0.
List<int> barNumbers(Staff staff) {
  final result = <int>[];
  var next = 1;
  for (var i = 0; i < staff.measures.length; i++) {
    final m = staff.measures[i];
    if (m.number != null) {
      result.add(m.number!);
      next = m.number! + 1;
    } else if (i == 0 && m.isImplicit) {
      result.add(0);
    } else {
      result.add(next++);
    }
  }
  return result;
}

/// Every note [playback] sounds, in time order.
List<TimelineEvent> buildTimeline(Playback playback) {
  final sequence = playback.sequence;
  final tpq = sequence.ticksPerQuarter;
  final staves = playback.played.allStaves;
  final writtenStaves = playback.written.allStaves;
  final numbers = writtenStaves.isEmpty
      ? const <int>[]
      : barNumbers(writtenStaves.first);
  final measures = sequence.playedMeasures;
  final spansByStart = <(int, int), List<MidiNoteSpan>>{};
  for (final span in sequence.noteSpans) {
    (spansByStart[(span.staffIndex, span.startTick)] ??= []).add(span);
  }

  final events = <TimelineEvent>[];
  for (final track in sequence.tracks) {
    final match = RegExp(r'^Staff (\d+)$').firstMatch(track.name);
    if (match == null) continue; // conductor, metronome
    final staffIndex = int.parse(match.group(1)!) - 1;
    final open = <(int, int), List<MidiEvent>>{};
    final notes = <(MidiEvent, int)>[];
    final sorted = [...track.events]..sort((a, b) => a.tick.compareTo(b.tick));
    for (final e in sorted) {
      final isOn = e.type == MidiEventType.noteOn && (e.velocity ?? 0) > 0;
      final isOff =
          e.type == MidiEventType.noteOff ||
          (e.type == MidiEventType.noteOn && (e.velocity ?? 0) == 0);
      if (isOn) {
        (open[(e.channel, e.note!)] ??= []).add(e);
      } else if (isOff) {
        final stack = open[(e.channel, e.note!)];
        if (stack != null && stack.isNotEmpty) {
          notes.add((stack.removeAt(0), e.tick));
        }
      }
    }
    for (final stack in open.values) {
      for (final on in stack) {
        notes.add((on, sequence.totalTicks));
      }
    }

    final staff = staffIndex < staves.length ? staves[staffIndex] : null;
    for (final (on, end) in notes) {
      final tick = on.tick;
      final measure = _measureAt(measures, tick);
      final playedIndex = measure?.measureIndex ?? 0;
      final bar = playback.bars;
      final writtenIndex = bar == null
          ? playedIndex
          : (playedIndex < bar.length ? bar[playedIndex].measureIndex : 0);
      final pass = bar == null
          ? (measure?.repeatPass ?? 1)
          : (playedIndex < bar.length ? bar[playedIndex].pass : 1);
      final denominator = measure?.denominator ?? 4;
      final beatTicks = tpq * 4 / denominator;
      final beat = measure == null
          ? 1.0
          : 1 + (tick - measure.startTick) / beatTicks;
      final start = playback.secondsAt(tick);
      events.add(
        TimelineEvent(
          tick: tick,
          endTick: end,
          time: start,
          duration: playback.secondsAt(end) - start,
          quarters: (end - tick) / tpq,
          measure: writtenIndex < numbers.length
              ? numbers[writtenIndex]
              : writtenIndex + 1,
          measureIndex: writtenIndex,
          pass: pass,
          beat: beat,
          midi: on.note!,
          velocity: on.velocity ?? 0,
          channel: on.channel,
          staff: staffIndex + 1,
          voice: _voiceOf(
            spansByStart,
            sequence.noteSpans,
            staffIndex,
            tick,
            on.note!,
            staff,
          ),
        ),
      );
    }
  }
  events.sort((a, b) {
    var c = a.tick.compareTo(b.tick);
    if (c != 0) return c;
    c = a.staff.compareTo(b.staff);
    if (c != 0) return c;
    c = a.voice.compareTo(b.voice);
    if (c != 0) return c;
    return a.midi.compareTo(b.midi);
  });
  return events;
}

MidiPlayedMeasure? _measureAt(List<MidiPlayedMeasure> measures, int tick) {
  if (measures.isEmpty) return null;
  var lo = 0;
  var hi = measures.length - 1;
  var found = 0;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (measures[mid].startTick <= tick) {
      found = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return measures[found];
}

/// The voice of the note that sounds [midi] at [tick] on [staffIndex]: the
/// written note starting there with that pitch, else any note starting there,
/// else the note sounding then (an ornament's later notes), else voice 1.
int _voiceOf(
  Map<(int, int), List<MidiNoteSpan>> byStart,
  List<MidiNoteSpan> all,
  int staffIndex,
  int tick,
  int midi,
  Staff? staff,
) {
  final candidates = byStart[(staffIndex, tick)];
  if (candidates != null && candidates.isNotEmpty) {
    final shift = staff?.transposition?.semitones ?? 0;
    for (final span in candidates) {
      final written = span.note.pitch.midiNumber;
      if (written + shift == midi || written == midi) return span.voiceNumber;
    }
    return candidates.first.voiceNumber;
  }
  for (final span in all) {
    if (span.staffIndex == staffIndex &&
        span.startTick <= tick &&
        tick < span.endTick) {
      return span.voiceNumber;
    }
  }
  return 1;
}
