// lib/src/parsers/guitarpro/gp_to_score.dart
//
// Turns a [GpSong] (read from any Guitar Pro version) into a notemus [Score].
//
// Each track becomes a tablature staff carrying its tuning and capo, or, with
// `withNotation`, a notation staff plus a linked tablature staff built from it
// by `Staff.toTablature()`, so both draw the very same note objects.
//
// Pitch is the SOUNDING pitch, the one the tuning gives: open string + capo +
// fret. That is also what `TabFretting` and `TabTuning.pitchAt` assume, and
// what the notation staff shows under a treble-8vb (or bass-8vb) clef.

import 'dart:math' as math;

import '../../../core/core.dart';
import 'gp_song.dart';

/// Builds the notemus score of [song].
Score gpSongToScore(
  GpSong song, {
  bool withNotation = false,
  List<String>? warnings,
}) => _GpScoreBuilder(song, withNotation, warnings).build();

/// Duration type of a Guitar Pro note value (1 whole ... 128).
DurationType gpDurationType(int value) => switch (value) {
  1 => DurationType.whole,
  2 => DurationType.half,
  4 => DurationType.quarter,
  8 => DurationType.eighth,
  16 => DurationType.sixteenth,
  32 => DurationType.thirtySecond,
  64 => DurationType.sixtyFourth,
  _ => DurationType.oneHundredTwentyEighth,
};

/// Length of [beat] in whole notes.
double gpBeatLength(GpBeat beat) {
  if (beat.grace) return 0;
  var value = 1 / beat.duration;
  var add = value;
  for (var i = 0; i < beat.dots; i++) {
    add /= 2;
    value += add;
  }
  return value * beat.tupletDen / beat.tupletNum;
}

const List<String> _sharpSteps = [
  'C',
  'C',
  'D',
  'D',
  'E',
  'F',
  'F',
  'G',
  'G',
  'A',
  'A',
  'B',
];
const List<String> _flatSteps = [
  'C',
  'D',
  'D',
  'E',
  'E',
  'F',
  'G',
  'G',
  'A',
  'A',
  'B',
  'B',
];
const List<bool> _black = [
  false,
  true,
  false,
  true,
  false,
  false,
  true,
  false,
  true,
  false,
  true,
  false,
];

const Map<String, int> _stepSemitone = {
  'C': 0,
  'D': 2,
  'E': 4,
  'F': 5,
  'G': 7,
  'A': 9,
  'B': 11,
};

/// [midi] spelled with sharps or flats, without a forced accidental.
Pitch gpSpell(int midi, {bool flats = false, GpSpelling? spelling}) {
  // GP6 only hints sharp or flat, without a step.
  if (spelling != null && spelling.step.isEmpty) {
    flats = spelling.alter < 0;
    spelling = null;
  }
  if (spelling != null) {
    final base = _stepSemitone[spelling.step];
    if (base != null) {
      // The octave that makes step + alter land on [midi].
      final octave = ((midi - base - spelling.alter) / 12).round() - 1;
      if ((octave + 1) * 12 + base + spelling.alter == midi) {
        return Pitch(
          step: spelling.step,
          octave: octave,
          alter: spelling.alter.toDouble(),
        );
      }
    }
  }
  final pc = midi % 12;
  final octave = midi ~/ 12 - 1;
  if (!_black[pc]) return Pitch(step: _sharpSteps[pc], octave: octave);
  return flats
      ? Pitch(step: _flatSteps[pc], octave: octave, alter: -1)
      : Pitch(step: _sharpSteps[pc], octave: octave, alter: 1);
}

/// The open strings of a Guitar Pro track as a notemus tuning.
TabTuning gpTuning(List<int> midi, {String? name}) {
  final strings = <TabString>[
    for (var i = 0; i < midi.length; i++)
      () {
        final p = gpSpell(midi[i], flats: true);
        return TabString(
          number: i + 1,
          pitchName: p.step,
          octave: p.octave,
          alter: p.alter.round(),
        );
      }(),
  ];
  final tuning = TabTuning(name: name ?? 'Custom', strings: strings);
  if (name != null && name.isNotEmpty) return tuning;
  for (final known in const [
    TabTuning.guitarStandard,
    TabTuning.guitarDropD,
    TabTuning.guitarEFlat,
    TabTuning.guitarSevenString,
    TabTuning.bassStandard,
    TabTuning.bassFiveString,
    TabTuning.ukulele,
  ]) {
    if (known == tuning) return known;
  }
  return tuning;
}

/// The notemus dynamic for Guitar Pro dynamic [value] (1 ppp .. 8 fff).
DynamicType gpDynamicType(int value) => switch (value) {
  1 => DynamicType.ppp,
  2 => DynamicType.pp,
  3 => DynamicType.p,
  4 => DynamicType.mp,
  5 => DynamicType.mf,
  7 => DynamicType.ff,
  8 => DynamicType.fff,
  _ => DynamicType.f,
};

/// The GP5 / GPIF names of the directions and their notemus repeat marks.
/// Names with no notemus type of their own keep their name as the label.
const Map<String, RepeatType> gpDirectionTypes = {
  'Segno': RepeatType.segno,
  'SegnoSegno': RepeatType.segnoSquare,
  'Coda': RepeatType.coda,
  'DoubleCoda': RepeatType.codaSquare,
  'Fine': RepeatType.fine,
  'DaCapo': RepeatType.daCapo,
  'DaCapoAlCoda': RepeatType.daCapoAlCoda,
  'DaCapoAlDoubleCoda': RepeatType.daCapoAlCoda,
  'DaCapoAlFine': RepeatType.daCapoAlFine,
  'DaSegno': RepeatType.dalSegno,
  'DaSegnoAlCoda': RepeatType.dalSegnoAlCoda,
  'DaSegnoAlDoubleCoda': RepeatType.dalSegnoAlCoda,
  'DaSegnoAlFine': RepeatType.dalSegnoAlFine,
  'DaSegnoSegno': RepeatType.dalSegno,
  'DaSegnoSegnoAlCoda': RepeatType.dalSegnoAlCoda,
  'DaSegnoSegnoAlDoubleCoda': RepeatType.dalSegnoAlCoda,
  'DaSegnoSegnoAlFine': RepeatType.dalSegnoAlFine,
  'DaCoda': RepeatType.toCoda,
  'DaDoubleCoda': RepeatType.toCoda,
};

/// Names whose notemus type is shared with another name, so the name is kept
/// as the mark's label to tell them apart.
const Set<String> gpLabelledDirections = {
  'DaCapoAlDoubleCoda',
  'DaSegnoAlDoubleCoda',
  'DaSegnoSegno',
  'DaSegnoSegnoAlCoda',
  'DaSegnoSegnoAlDoubleCoda',
  'DaSegnoSegnoAlFine',
  'DaDoubleCoda',
};

/// Splits a lyric line into syllables: words at white space, syllables of a
/// word at `-`.
List<Syllable> gpSyllables(String text) {
  final out = <Syllable>[];
  for (final word in text.split(RegExp(r'\s+'))) {
    if (word.isEmpty) continue;
    final parts = [
      for (final p in word.split('-'))
        if (p.isNotEmpty) p,
    ];
    for (var i = 0; i < parts.length; i++) {
      final type = parts.length == 1
          ? SyllableType.single
          : i == 0
          ? SyllableType.initial
          : i == parts.length - 1
          ? SyllableType.terminal
          : SyllableType.middle;
      out.add(Syllable(text: parts[i], type: type));
    }
  }
  return out;
}

class _GpScoreBuilder {
  _GpScoreBuilder(this.song, this.withNotation, this.warnings);

  final GpSong song;
  final bool withNotation;
  final List<String>? warnings;

  /// Legato type resolved for each hammer-on/pull-off origin.
  final Map<GpNote, TabLegato> _legato = Map.identity();

  /// Lyric syllables per beat (one entry per line).
  final Map<GpBeat, List<Syllable?>> _lyrics = Map.identity();

  bool get _binary =>
      song.kind == GpFileKind.gp3 ||
      song.kind == GpFileKind.gp4 ||
      song.kind == GpFileKind.gp5;

  Score build() {
    _collectBeatTempos();
    final groups = <StaffGroup>[];
    for (var t = 0; t < song.tracks.length; t++) {
      final track = song.tracks[t];
      _resolveTiesAndLegato(track);
      _dispatchLyrics(track);
      final staff = _buildStaff(t, track);
      if (withNotation && !track.percussion) {
        final tab = staff.toTablature(
          tuning: gpTuning(track.tuning, name: track.tuningName),
          name: track.name.isEmpty ? null : track.name,
          capo: track.capo,
        );
        groups.add(StaffGroup(staves: [staff, tab], connectBarlines: true));
      } else {
        groups.add(StaffGroup(staves: [staff]));
      }
    }
    final metadata = <String, dynamic>{
      'guitarProVersion': song.version,
      if (song.artist.isNotEmpty) 'artist': song.artist,
      if (song.album.isNotEmpty) 'album': song.album,
      if (song.tabber.isNotEmpty) 'tabber': song.tabber,
      if (song.instructions.isNotEmpty) 'instructions': song.instructions,
      if (song.notices.any((n) => n.isNotEmpty))
        'notices': List<String>.of(song.notices),
    };
    return Score(
      title: _text(song.title),
      subtitle: _text(song.subtitle),
      composer: _text(song.music),
      lyricist: _text(song.words),
      copyright: _text(song.copyright),
      staffGroups: groups,
      metadata: metadata,
    );
  }

  static String? _text(String s) => s.trim().isEmpty ? null : s;

  /// Binary files set tempo changes on beats (mix table); they belong to the
  /// master bar at the beat's offset.
  void _collectBeatTempos() {
    for (final track in song.tracks) {
      for (var b = 0; b < track.bars.length; b++) {
        if (b >= song.masterBars.length) break;
        for (final voice in track.bars[b].voices) {
          var offset = 0.0;
          for (final beat in voice.beats) {
            final tempo = beat.tempo;
            if (tempo != null) {
              final changes = song.masterBars[b].tempoChanges;
              if (!changes.any((c) => (c.offset - offset).abs() < 1e-9)) {
                changes.add(GpTempoChange(offset, tempo, text: beat.tempoText));
              }
            }
            offset += gpBeatLength(beat);
          }
        }
      }
    }
    for (final bar in song.masterBars) {
      bar.tempoChanges.sort((a, b) => a.offset.compareTo(b.offset));
    }
  }

  void _resolveTiesAndLegato(GpTrack track) {
    final voiceCount = track.bars.fold<int>(
      0,
      (n, b) => math.max(n, b.voices.length),
    );
    for (var v = 0; v < voiceCount; v++) {
      final previous = <int, GpNote>{};
      final pendingHammer = <int, GpNote>{};
      for (final bar in track.bars) {
        if (v >= bar.voices.length) continue;
        for (final beat in bar.voices[v].beats) {
          if (beat.grace) {
            // A grace note hammers or pulls to the note it ornaments.
            for (final note in beat.notes) {
              final origin = pendingHammer.remove(note.string);
              if (origin != null) {
                _legato[origin] = note.fret >= origin.fret
                    ? TabLegato.hammerOn
                    : TabLegato.pullOff;
              }
              if (note.hammer) pendingHammer[note.string] = note;
            }
            continue;
          }
          for (final note in beat.notes) {
            final prev = previous[note.string];
            if (note.tieDestination && prev != null) {
              if (_binary) note.fret = prev.fret;
              prev.tieOrigin = true;
            } else if (note.tieDestination) {
              note.tieDestination = false;
            }
            final origin = pendingHammer.remove(note.string);
            if (origin != null) {
              _legato[origin] = note.fret >= origin.fret
                  ? TabLegato.hammerOn
                  : TabLegato.pullOff;
            }
            if (note.hammer) pendingHammer[note.string] = note;
            previous[note.string] = note;
          }
        }
      }
      // A hammer with no following note keeps its sign: a hammer-on.
      for (final origin in pendingHammer.values) {
        _legato[origin] = TabLegato.hammerOn;
      }
    }
  }

  void _dispatchLyrics(GpTrack track) {
    // GPIF beat lyrics. When a track has them, they are what Guitar Pro
    // shows, and its track lyrics are only their source text.
    var beatLyrics = false;
    for (final bar in track.bars) {
      for (final voice in bar.voices) {
        var hyphen = <int, bool>{};
        for (final beat in voice.beats) {
          if (beat.lyrics.isEmpty) continue;
          final row = <Syllable?>[];
          for (var line = 0; line < beat.lyrics.length; line++) {
            final raw = beat.lyrics[line]?.trim() ?? '';
            if (raw.isEmpty) {
              row.add(null);
              continue;
            }
            final continues = hyphen[line] ?? false;
            final opens = raw.endsWith('-') && raw.length > 1;
            final text = opens ? raw.substring(0, raw.length - 1) : raw;
            hyphen = {...hyphen, line: opens};
            row.add(
              Syllable(
                text: text,
                type: continues
                    ? (opens ? SyllableType.middle : SyllableType.terminal)
                    : (opens ? SyllableType.initial : SyllableType.single),
              ),
            );
          }
          if (row.any((s) => s != null)) {
            _lyrics[beat] = row;
            beatLyrics = true;
          }
        }
      }
    }
    // Track lyrics (binary files, GPIF `<Lyrics>`), dispatched over the beats
    // that carry notes, from each line's start bar on.
    if (beatLyrics) return;
    for (var line = 0; line < track.lyrics.length; line++) {
      final syllables = gpSyllables(track.lyrics[line].text);
      var next = 0;
      for (
        var b = track.lyrics[line].startBar;
        b < track.bars.length && next < syllables.length;
        b++
      ) {
        final voices = track.bars[b].voices;
        if (voices.isEmpty) continue;
        for (final beat in voices.first.beats) {
          if (next >= syllables.length) break;
          if (beat.grace || beat.notes.isEmpty) continue;
          if (beat.notes.every((n) => n.tieDestination)) continue;
          final row = _lyrics.putIfAbsent(beat, () => <Syllable?>[]);
          while (row.length <= line) {
            row.add(null);
          }
          row[line] = syllables[next++];
        }
      }
    }
  }

  // -- staff -------------------------------------------------------------------

  Staff _buildStaff(int index, GpTrack track) {
    _dynamicByVoice.clear();
    final notation = withNotation && !track.percussion;
    final tuning = gpTuning(track.tuning, name: track.tuningName);
    final staff = track.percussion
        ? Staff(name: _text(track.name), abbreviation: track.shortName)
        : notation
        ? Staff(name: _text(track.name), abbreviation: track.shortName)
        : Staff(
            lineCount: track.tuning.length,
            name: _text(track.name),
            abbreviation: track.shortName,
            tabTuning: tuning,
            capo: track.capo,
          );
    final low = track.tuning.isEmpty ? 40 : track.tuning.reduce(math.min);
    String? previousClef;
    for (var b = 0; b < song.masterBars.length; b++) {
      final master = song.masterBars[b];
      final previous = b == 0 ? null : song.masterBars[b - 1];
      final bar = b < track.bars.length ? track.bars[b] : GpBar();
      final lead = <MusicalElement>[];
      ClefType? clef;
      if (track.percussion) {
        if (b == 0) clef = ClefType.percussion;
      } else if (!notation) {
        if (b == 0) {
          clef = track.tuning.length <= 4 ? ClefType.tab4 : ClefType.tab6;
        }
      } else {
        final name = bar.clef ?? previousClef ?? (low < 36 ? 'F4' : 'G2');
        if (b == 0 || name != previousClef) clef = _clefOf(name);
        previousClef = name;
      }
      if (clef != null) lead.add(Clef(clefType: clef));
      if (!track.percussion &&
          (previous == null ||
              previous.keyFifths != master.keyFifths ||
              previous.keyMinor != master.keyMinor)) {
        lead.add(
          KeySignature(
            master.keyFifths,
            mode: master.keyMinor ? KeyMode.minor : KeyMode.major,
          ),
        );
      }
      if (previous == null ||
          previous.numerator != master.numerator ||
          previous.denominator != master.denominator) {
        lead.add(
          TimeSignature(
            numerator: master.numerator,
            denominator: master.denominator,
            displayCommonTimeSignatureGlyphs: false,
          ),
        );
      }
      staff.add(_buildMeasure(index, b, track, bar, lead));
    }
    return staff;
  }

  static ClefType _clefOf(String gp) => switch (gp) {
    'F4' => ClefType.bass8vb,
    'C3' => ClefType.alto,
    'C4' => ClefType.tenor,
    'Neutral' => ClefType.percussion,
    _ => ClefType.treble8vb,
  };

  Measure _buildMeasure(
    int trackIndex,
    int b,
    GpTrack track,
    GpBar bar,
    List<MusicalElement> lead,
  ) {
    final master = song.masterBars[b];
    final first = <MusicalElement>[...lead];
    if (trackIndex == 0 && b == 0) {
      final initialAtZero = master.tempoChanges.any((c) => c.offset == 0);
      if (!initialAtZero) {
        first.add(
          TempoMark(
            beatUnit: DurationType.quarter,
            bpm: song.tempo,
            text: song.tempoName,
          ),
        );
      }
    }
    // Opening marks of the bar.
    final opening = <MusicalElement>[
      if (master.repeatStart) Barline(type: BarlineType.repeatForward),
      if (master.alternateEndings != 0) _volta(master.alternateEndings),
      if (master.marker != null && master.marker!.trim().isNotEmpty)
        MusicText(text: master.marker!, type: TextType.rehearsal),
      for (final name in master.directionTargets) _direction(name),
    ];
    final closing = <MusicalElement>[
      for (final name in master.directionJumps) _direction(name),
      if (master.repeatCount > 0)
        Barline(
          type: BarlineType.repeatBackward,
          repeatTimes: master.repeatCount == 2 ? null : master.repeatCount,
        )
      else if (master.doubleBar)
        Barline(type: BarlineType.double),
    ];

    final contentVoices = <int>[
      for (var v = 0; v < bar.voices.length; v++)
        if (v == 0 || bar.voices[v].beats.any((beat) => !beat.empty)) v,
    ];
    final tempos = trackIndex == 0
        ? master.tempoChanges
        : const <GpTempoChange>[];
    final pickup = song.masterBars.first.anacrusis;
    final number = pickup ? b : b + 1;
    if (contentVoices.length <= 1) {
      final measure = Measure(number: number, isImplicit: pickup && b == 0);
      measure.elements
        ..addAll(first)
        ..addAll(opening);
      if (bar.voices.isNotEmpty) {
        measure.elements.addAll(
          _voiceElements(bar.voices[0], null, master, track, tempos),
        );
      } else {
        for (final t in tempos) {
          measure.elements.add(_tempo(t));
        }
      }
      measure.elements.addAll(closing);
      return measure;
    }
    final measure = MultiVoiceMeasure()
      ..number = number
      ..isImplicit = pickup && b == 0;
    measure.elements.addAll(first);
    for (var i = 0; i < contentVoices.length; i++) {
      final v = contentVoices[i];
      final elements = <MusicalElement>[
        if (i == 0) ...opening,
        ..._voiceElements(
          bar.voices[v],
          v + 1,
          master,
          track,
          i == 0 ? tempos : const [],
        ),
        if (i == 0) ...closing,
      ];
      measure.addVoice(Voice(number: v + 1, elements: elements));
    }
    return measure;
  }

  VoltaBracket _volta(int mask) {
    final numbers = [
      for (var i = 0; i < 8; i++)
        if (mask & (1 << i) != 0) i + 1,
    ];
    return VoltaBracket(
      number: numbers.first,
      length: 0,
      label: '${numbers.join(', ')}.',
    );
  }

  RepeatMark _direction(String name) => RepeatMark(
    type: gpDirectionTypes[name] ?? RepeatType.segno,
    label: gpLabelledDirections.contains(name) ? name : null,
  );

  TempoMark _tempo(GpTempoChange t) =>
      TempoMark(beatUnit: DurationType.quarter, bpm: t.bpm, text: t.text);

  // -- voice -----------------------------------------------------------------

  List<MusicalElement> _voiceElements(
    GpVoice voice,
    int? voiceNumber,
    GpMasterBar master,
    GpTrack track,
    List<GpTempoChange> tempos,
  ) {
    final out = <MusicalElement>[];
    final flats = master.keyFifths < 0;
    var offset = 0.0;
    var nextTempo = 0;
    _Tuplet? open;

    void emit(MusicalElement e) {
      if (open != null) {
        open!.elements.add(e);
      } else {
        out.add(e);
      }
    }

    void closeTuplet() {
      final t = open;
      if (t == null) return;
      out.add(
        Tuplet(actualNotes: t.num, normalNotes: t.den, elements: t.elements),
      );
      open = null;
    }

    for (final beat in voice.beats) {
      // Tuplets: consecutive beats of one ratio, closed when full.
      final isTuplet = beat.tupletNum != beat.tupletDen && !beat.grace;
      if (open != null &&
          (!isTuplet ||
              open!.num != beat.tupletNum ||
              open!.den != beat.tupletDen)) {
        if (!beat.grace) closeTuplet();
      }
      while (nextTempo < tempos.length &&
          tempos[nextTempo].offset <= offset + 1e-6) {
        emit(_tempo(tempos[nextTempo++]));
      }
      if (isTuplet && open == null) {
        open = _Tuplet(beat.tupletNum, beat.tupletDen);
      }
      _emitBeat(beat, voiceNumber, flats, track, emit);
      offset += gpBeatLength(beat);
      final t = open;
      if (t != null && isTuplet) {
        t.written += _written(beat);
        t.smallest = math.min(t.smallest, _written(beat));
        if (_tupletFull(t)) closeTuplet();
      }
    }
    closeTuplet();
    while (nextTempo < tempos.length) {
      out.add(_tempo(tempos[nextTempo++]));
    }
    return out;
  }

  static double _written(GpBeat beat) {
    var value = 1 / beat.duration;
    var add = value;
    for (var i = 0; i < beat.dots; i++) {
      add /= 2;
      value += add;
    }
    return value;
  }

  /// A tuplet group is full when its written length is [_Tuplet.num] of its
  /// smallest value (three eighths of a triplet, or a quarter and an eighth).
  static bool _tupletFull(_Tuplet t) =>
      (t.written - t.num * t.smallest).abs() < 1e-9 ||
      t.written > t.num * t.smallest + 1e-9 &&
          _isPowerOfTwoFraction(t.written / t.num);

  static bool _isPowerOfTwoFraction(double v) {
    for (var d = 1; d <= 256; d *= 2) {
      if ((v - 1 / d).abs() < 1e-9) return true;
    }
    return false;
  }

  /// Dynamic in force per voice of the track being built.
  final Map<int, int> _dynamicByVoice = {};

  void _emitBeat(
    GpBeat beat,
    int? voiceNumber,
    bool flats,
    GpTrack track,
    void Function(MusicalElement) emit,
  ) {
    final duration = Duration(gpDurationType(beat.duration), dots: beat.dots);
    if (beat.empty) {
      emit(Space(duration: duration));
      return;
    }
    if (beat.text != null) {
      emit(MusicText(text: beat.text!, type: TextType.expression));
    }
    if (beat.chord != null) emit(_chordText(beat.chord!, track));
    if (beat.notes.isEmpty) {
      if (!beat.grace) emit(Rest(duration: duration));
      return;
    }
    if (beat.grace) {
      // A GPIF grace beat: its notes are grace notes of the next beat.
      for (final n in _ordered(beat.notes)) {
        final note = _note(n, beat, duration, voiceNumber, flats, track);
        emit(_copyNote(note, grace: true));
      }
      return;
    }
    // Grace notes of binary files hang on the notes; they come first, as
    // the grace beats of GPIF do.
    for (final note in _ordered(beat.notes)) {
      final grace = note.grace;
      if (grace == null) continue;
      emit(_graceNote(note, grace, voiceNumber, flats, track));
    }

    // Dynamics: shown where they change, f being the starting level.
    final dynamic =
        beat.dynamic ?? beat.notes.map((n) => n.dynamic).reduce(math.max);
    final key = voiceNumber ?? 1;
    if (dynamic != (_dynamicByVoice[key] ?? gpDefaultDynamic)) {
      emit(Dynamic(type: gpDynamicType(dynamic)));
    }
    _dynamicByVoice[key] = dynamic;

    final syllables = _syllablesOf(beat);
    final notes = <Note>[
      for (final n in _ordered(beat.notes))
        _note(n, beat, duration, voiceNumber, flats, track),
    ];
    if (syllables != null && notes.isNotEmpty) {
      notes[0] = _withSyllables(notes[0], syllables);
    }
    final articulations = _beatArticulations(beat);
    if (notes.length == 1) {
      final n = notes.single;
      emit(
        articulations.isEmpty
            ? n
            : _copyNote(
                n,
                articulations: [...n.articulations, ...articulations],
              ),
      );
    } else {
      emit(
        Chord(
          notes: notes,
          duration: duration,
          voice: voiceNumber,
          articulations: articulations,
        ),
      );
    }
  }

  /// Notes of a beat from the lowest string up, as a chord lists them.
  static List<GpNote> _ordered(List<GpNote> notes) =>
      [...notes]..sort((a, b) => b.string.compareTo(a.string));

  List<Syllable>? _syllablesOf(GpBeat beat) {
    final row = _lyrics[beat];
    if (row == null) return null;
    var last = row.length - 1;
    while (last >= 0 && row[last] == null) {
      last--;
    }
    if (last < 0) return null;
    return [for (var i = 0; i <= last; i++) row[i] ?? const Syllable(text: '')];
  }

  static List<ArticulationType> _beatArticulations(GpBeat beat) => [
    if (beat.pickStroke == 1) ArticulationType.upBow,
    if (beat.pickStroke == 2) ArticulationType.downBow,
  ];

  /// A beat's chord as a [ChordSymbol]. Guitar Pro keeps the chord's name
  /// as text (its root, type and extension fields are only the chord
  /// dialog's settings, and this reader does not keep them), so the
  /// structure is read from the name; a name that is not a chord symbol
  /// stays as literal text.
  ChordSymbol _chordText(GpChord chord, GpTrack track) {
    final strings = track.tuning.length;
    ChordShape? shape;
    if (chord.frets.isNotEmpty && chord.frets.any((f) => f != null)) {
      // Diagram frets run from the lowest string to the highest.
      final frets = <int?>[
        for (var s = strings - 1; s >= 0; s--)
          s < chord.frets.length ? chord.frets[s] : null,
      ];
      shape = ChordShape(name: _text(chord.name), frets: frets);
    }
    return ChordSymbol.parse(chord.name, chordShape: shape);
  }

  Note _graceNote(
    GpNote main,
    GpGrace grace,
    int? voiceNumber,
    bool flats,
    GpTrack track,
  ) {
    final midi = _midiOf(track, main.string, grace.fret);
    final techniques = TabTechniques(
      deadNote: grace.dead,
      legato: grace.transition == 3
          ? (main.fret >= grace.fret ? TabLegato.hammerOn : TabLegato.pullOff)
          : null,
      // Guitar Pro 6+ saves this transition as a legato slide.
      slide: grace.transition == 1 ? TabSlide.legato : null,
    );
    return Note(
      pitch: gpSpell(midi, flats: flats),
      duration: Duration(gpDurationType(grace.duration)),
      isGraceNote: true,
      voice: voiceNumber,
      tabString: main.string,
      tabFret: grace.fret,
      tabTechniques: techniques.isEmpty ? null : techniques,
    );
  }

  int _midiOf(GpTrack track, int string, int fret) {
    if (string < 1 || string > track.tuning.length) return 60;
    return (track.tuning[string - 1] + track.capo + fret).clamp(0, 127);
  }

  Note _note(
    GpNote n,
    GpBeat beat,
    Duration duration,
    int? voiceNumber,
    bool flats,
    GpTrack track,
  ) {
    final percussion = track.percussion;
    final midi = percussion
        ? (n.midi ?? n.fret).clamp(0, 127)
        : _midiOf(track, n.string, n.fret);
    final pitch = gpSpell(
      midi,
      flats: n.swapAccidentals ? !flats : flats,
      spelling: n.spelling,
    );
    final articulations = <ArticulationType>[
      if (n.accent) ArticulationType.accent,
      if (n.heavyAccent) ArticulationType.strongAccent,
      if (n.staccato) ArticulationType.staccato,
      if (n.tenuto) ArticulationType.tenuto,
    ];
    TieType? tie;
    if (n.tieDestination && n.tieOrigin) {
      tie = TieType.inner;
    } else if (n.tieDestination) {
      tie = TieType.end;
    } else if (n.tieOrigin) {
      tie = TieType.start;
    }
    final techniques = percussion
        ? null
        : TabTechniques(
            legato: n.hammer ? _legato[n] ?? TabLegato.hammerOn : null,
            slide: _slideOf(n.slide),
            bend: n.bend == null
                ? null
                : TabBend(
                    semitones: n.bend!.semitones,
                    release: n.bend!.release,
                    preBend: n.bend!.preBend,
                  ),
            harmonic: switch (n.harmonic) {
              null => null,
              GpHarmonic.natural => TabHarmonic.natural,
              GpHarmonic.pinch || GpHarmonic.semi => TabHarmonic.pinch,
              _ => TabHarmonic.artificial,
            },
            vibrato: n.vibrato,
            palmMute: n.palmMute,
            letRing: n.letRing,
            deadNote: n.dead,
            ghostNote: n.ghost,
            tap: n.tap || beat.tap,
            slap: beat.slap,
            pop: beat.pop,
          );
    final trill = n.trillFret;
    return Note(
      pitch: pitch,
      duration: duration,
      voice: voiceNumber,
      tie: tie,
      articulations: articulations,
      ornaments: [
        if (trill != null)
          Ornament(
            type: OrnamentType.trill,
            alternatePitch: gpSpell(
              _midiOf(track, n.string, trill),
              flats: flats,
            ),
          ),
      ],
      tremoloStrokes: math.max(n.tremoloPicking, beat.tremoloPicking),
      tabString: percussion ? null : n.string,
      tabFret: percussion ? null : n.fret,
      tabTechniques: techniques == null || techniques.isEmpty
          ? null
          : techniques,
    );
  }

  /// The model keeps one slide per note: a slide to the next note wins over
  /// a slide in, which wins over a slide out.
  static TabSlide? _slideOf(int mask) {
    if (mask & 0x01 != 0) return TabSlide.shift;
    if (mask & 0x02 != 0) return TabSlide.legato;
    if (mask & 0x10 != 0) return TabSlide.inFromBelow;
    if (mask & 0x20 != 0) return TabSlide.inFromAbove;
    if (mask & 0x04 != 0) return TabSlide.outDownwards;
    if (mask & 0x08 != 0) return TabSlide.outUpwards;
    return null;
  }

  static Note _withSyllables(Note n, List<Syllable> syllables) =>
      _copyNote(n, syllables: syllables);

  static Note _copyNote(
    Note n, {
    List<ArticulationType>? articulations,
    List<Syllable>? syllables,
    bool? grace,
  }) => Note(
    pitch: n.pitch,
    duration: n.duration,
    articulations: articulations ?? n.articulations,
    tie: n.tie,
    ornaments: n.ornaments,
    voice: n.voice,
    tremoloStrokes: n.tremoloStrokes,
    isGraceNote: grace ?? n.isGraceNote,
    tabFret: n.tabFret,
    tabString: n.tabString,
    tabTechniques: n.tabTechniques,
    syllables: syllables ?? n.syllables,
  );
}

class _Tuplet {
  _Tuplet(this.num, this.den);
  final int num;
  final int den;
  final List<MusicalElement> elements = [];
  double written = 0;
  double smallest = double.infinity;
}
