import '../../core/dynamic.dart';
import '../../core/note.dart';

enum MidiEventType {
  noteOn,
  noteOff,
  tempo,
  programChange,
  controlChange,
  timeSignature,
  marker,
}

class MidiEvent {
  final int tick;
  final MidiEventType type;
  final int channel;
  final int? note;
  final int? velocity;
  final int? program;
  final int? controller;
  final int? value;
  final int? bpm;
  final int? numerator;
  final int? denominator;
  final String? markerText;

  const MidiEvent._({
    required this.tick,
    required this.type,
    this.channel = 0,
    this.note,
    this.velocity,
    this.program,
    this.controller,
    this.value,
    this.bpm,
    this.numerator,
    this.denominator,
    this.markerText,
  });

  const MidiEvent.noteOn({
    required int tick,
    required int channel,
    required int note,
    required int velocity,
  }) : this._(
         tick: tick,
         type: MidiEventType.noteOn,
         channel: channel,
         note: note,
         velocity: velocity,
       );

  const MidiEvent.noteOff({
    required int tick,
    required int channel,
    required int note,
    int velocity = 0,
  }) : this._(
         tick: tick,
         type: MidiEventType.noteOff,
         channel: channel,
         note: note,
         velocity: velocity,
       );

  const MidiEvent.tempo({required int tick, required int bpm})
    : this._(tick: tick, type: MidiEventType.tempo, bpm: bpm);

  const MidiEvent.programChange({
    required int tick,
    required int channel,
    required int program,
  }) : this._(
         tick: tick,
         type: MidiEventType.programChange,
         channel: channel,
         program: program,
       );

  const MidiEvent.controlChange({
    required int tick,
    required int channel,
    required int controller,
    required int value,
  }) : this._(
         tick: tick,
         type: MidiEventType.controlChange,
         channel: channel,
         controller: controller,
         value: value,
       );

  const MidiEvent.timeSignature({
    required int tick,
    required int numerator,
    required int denominator,
  }) : this._(
         tick: tick,
         type: MidiEventType.timeSignature,
         numerator: numerator,
         denominator: denominator,
       );

  const MidiEvent.marker({required int tick, required String text})
    : this._(tick: tick, type: MidiEventType.marker, markerText: text);
}

class MidiTrack {
  final String name;
  final int channel;
  final List<MidiEvent> events;

  const MidiTrack({
    required this.name,
    required this.channel,
    required this.events,
  });

  MidiTrack copyWith({String? name, int? channel, List<MidiEvent>? events}) {
    return MidiTrack(
      name: name ?? this.name,
      channel: channel ?? this.channel,
      events: events ?? this.events,
    );
  }
}

/// One bar as it is PLAYED: a bar inside a repeat appears once per pass.
class MidiPlayedMeasure {
  /// Zero-based index of the bar in its [Staff].
  final int measureIndex;

  /// 1 on the first pass, 2 on a repeat's second, and so on.
  final int repeatPass;

  final int startTick;
  final int endTick;

  /// The meter in force for the bar (declared or inherited), or null before
  /// any meter. A metronome clicks [numerator] times across the bar.
  final int? numerator;
  final int? denominator;

  const MidiPlayedMeasure({
    required this.measureIndex,
    required this.repeatPass,
    required this.startTick,
    required this.endTick,
    this.numerator,
    this.denominator,
  });

  int get durationTicks => endTick - startTick;
}

/// When one written note plays: the link from a MIDI time back to the [Note]
/// in the caller's own score, which is what a playhead or a "highlight what is
/// sounding" view needs. One span per note per played pass; a chord gives one
/// per chord note.
///
/// The span is the note's WRITTEN length (staccato does not shorten it). A
/// muted or un-soloed note still has one, marked `audible: false`. Grace notes
/// take no time and have no span.
class MidiNoteSpan {
  /// The note itself, from the caller's [Staff] (identity preserved).
  final Note note;

  final int staffIndex;

  /// The note's voice: the one it declares (`Note.voice`, or its chord's),
  /// else the voice it was played in. A note of a plain [Measure] that
  /// declares voice 3 reports 3, as `Measure.voiceNumberOf` does.
  final int voiceNumber;

  final int measureIndex;
  final int repeatPass;
  final int startTick;
  final int endTick;

  /// False when [MidiGenerationOptions] mute the note's staff or voice (or
  /// solo another one), so the sequence carries no sound for it.
  final bool audible;

  const MidiNoteSpan({
    required this.note,
    required this.staffIndex,
    required this.voiceNumber,
    required this.measureIndex,
    required this.repeatPass,
    required this.startTick,
    required this.endTick,
    this.audible = true,
  });
}

class MidiSequence {
  final int ticksPerQuarter;
  final List<MidiTrack> tracks;
  final List<String> warnings;

  /// Bars in the order they play, repeats expanded, with their ticks — the
  /// timeline of the first staff (every staff of a score shares it).
  final List<MidiPlayedMeasure> playedMeasures;

  /// Every written note's span, in no particular order. See [MidiNoteSpan].
  final List<MidiNoteSpan> noteSpans;

  const MidiSequence({
    required this.ticksPerQuarter,
    required this.tracks,
    this.warnings = const <String>[],
    this.playedMeasures = const <MidiPlayedMeasure>[],
    this.noteSpans = const <MidiNoteSpan>[],
  });

  int get totalTicks {
    int maxTick = 0;
    for (final track in tracks) {
      for (final event in track.events) {
        if (event.tick > maxTick) {
          maxTick = event.tick;
        }
      }
    }
    return maxTick;
  }
}

class MidiInstrumentAssignment {
  final int channel;
  final int program;
  final int velocity;

  const MidiInstrumentAssignment({
    required this.channel,
    required this.program,
    this.velocity = 96,
  });
}

class MidiGenerationOptions {
  final int ticksPerQuarter;
  final int defaultBpm;
  final int repeatDefaultTimes;
  final int maxRepeatCycles;
  final bool includeMetronome;
  final int metronomeChannel;
  final int metronomeAccentNote;
  final int metronomeRegularNote;
  final int metronomeAccentVelocity;
  final int metronomeRegularVelocity;
  final int metronomeClickDurationTicks;
  final bool playGraceNotes;
  final double graceDurationScale;
  final MidiInstrumentAssignment defaultInstrument;
  final Map<int, MidiInstrumentAssignment> instrumentsByStaff;

  /// When true, every (staff, voice) pair becomes its own [MidiTrack] named
  /// `'Staff N - Voice M'` (1-based), each on its own MIDI channel, so a DAW
  /// can solo/mute an individual voice.
  ///
  /// Defaults to false, which keeps the historical behaviour: one track per
  /// staff carrying all of its voices on a single channel.
  final bool separateTracksPerVoice;

  /// Voice numbers (1-based, as in `Voice.number`) that must stay silent.
  ///
  /// Muted voices still consume musical time — only their note events are
  /// dropped, so every other voice keeps its original timing.
  final Set<int> mutedVoices;

  /// When non-null and non-empty, ONLY these voice numbers sound. Solo takes
  /// precedence over [mutedVoices].
  final Set<int>? soloVoices;

  /// Staff indices (0-based, matching `Score.allStaves`) that must stay silent.
  final Set<int> mutedStaves;

  /// When non-null and non-empty, ONLY these staff indices sound. Solo takes
  /// precedence over [mutedStaves].
  final Set<int>? soloStaves;

  /// When true, playback also follows D.C., D.S., Fine, To Coda and Coda
  /// (see `unfoldScore`), not only repeat barlines and endings. The score is
  /// unfolded into playing order before it is mapped, and
  /// [MidiSequence.playedMeasures] and [MidiSequence.noteSpans] still name the
  /// WRITTEN bars, with the pass through a repeat, so a playhead keeps working.
  ///
  /// The conventions are the usual ones: after a jump, repeats are not taken
  /// again and only the last ending plays; a plain D.C./D.S. stops at Fine
  /// when there is one, else takes the coda.
  ///
  /// Defaults to false, which keeps the historical behaviour.
  final bool followJumps;

  const MidiGenerationOptions({
    this.ticksPerQuarter = 960,
    this.defaultBpm = 120,
    this.repeatDefaultTimes = 2,
    this.maxRepeatCycles = 16,
    this.includeMetronome = false,
    this.metronomeChannel = 9,
    this.metronomeAccentNote = 76,
    this.metronomeRegularNote = 77,
    this.metronomeAccentVelocity = 120,
    this.metronomeRegularVelocity = 95,
    this.metronomeClickDurationTicks = 120,
    this.playGraceNotes = true,
    this.graceDurationScale = 0.25,
    this.defaultInstrument = const MidiInstrumentAssignment(
      channel: 0,
      program: 0,
      velocity: 96,
    ),
    this.instrumentsByStaff = const <int, MidiInstrumentAssignment>{},
    this.separateTracksPerVoice = false,
    this.mutedVoices = const <int>{},
    this.soloVoices,
    this.mutedStaves = const <int>{},
    this.soloStaves,
    this.followJumps = false,
  });

  /// Whether the voice numbered [voiceNumber] should sound.
  ///
  /// A non-empty [soloVoices] wins over [mutedVoices]; an empty (or null) solo
  /// set means "no solo active", so only muting applies.
  bool isVoiceAudible(int voiceNumber) {
    final solo = soloVoices;
    if (solo != null && solo.isNotEmpty) return solo.contains(voiceNumber);
    return !mutedVoices.contains(voiceNumber);
  }

  /// Whether the staff at [staffIndex] (0-based) should sound. Same solo/mute
  /// precedence as [isVoiceAudible].
  bool isStaffAudible(int staffIndex) {
    final solo = soloStaves;
    if (solo != null && solo.isNotEmpty) return solo.contains(staffIndex);
    return !mutedStaves.contains(staffIndex);
  }

  /// Returns a copy with the given fields replaced.
  ///
  /// Note: passing null keeps the current value, so [soloVoices]/[soloStaves]
  /// cannot be cleared through this method — build a new
  /// [MidiGenerationOptions] to drop a solo selection.
  MidiGenerationOptions copyWith({
    int? ticksPerQuarter,
    int? defaultBpm,
    int? repeatDefaultTimes,
    int? maxRepeatCycles,
    bool? includeMetronome,
    int? metronomeChannel,
    int? metronomeAccentNote,
    int? metronomeRegularNote,
    int? metronomeAccentVelocity,
    int? metronomeRegularVelocity,
    int? metronomeClickDurationTicks,
    bool? playGraceNotes,
    double? graceDurationScale,
    MidiInstrumentAssignment? defaultInstrument,
    Map<int, MidiInstrumentAssignment>? instrumentsByStaff,
    bool? separateTracksPerVoice,
    Set<int>? mutedVoices,
    Set<int>? soloVoices,
    Set<int>? mutedStaves,
    Set<int>? soloStaves,
    bool? followJumps,
  }) {
    return MidiGenerationOptions(
      ticksPerQuarter: ticksPerQuarter ?? this.ticksPerQuarter,
      defaultBpm: defaultBpm ?? this.defaultBpm,
      repeatDefaultTimes: repeatDefaultTimes ?? this.repeatDefaultTimes,
      maxRepeatCycles: maxRepeatCycles ?? this.maxRepeatCycles,
      includeMetronome: includeMetronome ?? this.includeMetronome,
      metronomeChannel: metronomeChannel ?? this.metronomeChannel,
      metronomeAccentNote: metronomeAccentNote ?? this.metronomeAccentNote,
      metronomeRegularNote: metronomeRegularNote ?? this.metronomeRegularNote,
      metronomeAccentVelocity:
          metronomeAccentVelocity ?? this.metronomeAccentVelocity,
      metronomeRegularVelocity:
          metronomeRegularVelocity ?? this.metronomeRegularVelocity,
      metronomeClickDurationTicks:
          metronomeClickDurationTicks ?? this.metronomeClickDurationTicks,
      playGraceNotes: playGraceNotes ?? this.playGraceNotes,
      graceDurationScale: graceDurationScale ?? this.graceDurationScale,
      defaultInstrument: defaultInstrument ?? this.defaultInstrument,
      instrumentsByStaff: instrumentsByStaff ?? this.instrumentsByStaff,
      separateTracksPerVoice:
          separateTracksPerVoice ?? this.separateTracksPerVoice,
      mutedVoices: mutedVoices ?? this.mutedVoices,
      soloVoices: soloVoices ?? this.soloVoices,
      mutedStaves: mutedStaves ?? this.mutedStaves,
      soloStaves: soloStaves ?? this.soloStaves,
      followJumps: followJumps ?? this.followJumps,
    );
  }
}

int velocityFromDynamic(DynamicType dynamicType) {
  return switch (dynamicType) {
    DynamicType.pppp => 18,
    DynamicType.ppp => 26,
    DynamicType.pp => 34,
    DynamicType.p => 42,
    DynamicType.mp => 56,
    DynamicType.mf => 74,
    DynamicType.f => 92,
    DynamicType.ff => 108,
    DynamicType.fff => 120,
    DynamicType.ffff => 126,
    DynamicType.pianissimo => 34,
    DynamicType.piano => 42,
    DynamicType.mezzoPiano => 56,
    DynamicType.mezzoForte => 74,
    DynamicType.forte => 92,
    DynamicType.fortissimo => 108,
    DynamicType.fortississimo => 120,
    DynamicType.sforzando => 112,
    DynamicType.sforzandoFF => 124,
    DynamicType.sforzandoPiano => 84,
    DynamicType.sforzandoPianissimo => 70,
    DynamicType.rinforzando => 108,
    DynamicType.fortePiano => 86,
    DynamicType.niente => 8,
    _ => 96,
  };
}
