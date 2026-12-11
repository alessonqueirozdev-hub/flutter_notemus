// lib/src/parsers/guitarpro/score_to_gp.dart
//
// The inverse of gp_to_score.dart: a notemus [Score] as a [GpSong], which
// gpif_writer.dart then writes as GPIF. Every choice here mirrors one in the
// importer, so a score the importer built comes back unchanged through
// model -> .gp -> model.
//
// Tracks. A staff group holding a tablature staff gives one track per
// tablature staff; its other staves are taken as the linked notation (the
// layout `withNotation` imports). A group without tablature gives one track
// per staff, placed on a tuning that reaches its lowest note.
//
// Master bars (meter, key, repeats, endings, sections, directions, tempo) are
// read from the first staff, where the importer puts them on every track.

import 'dart:math' as math;

import '../../../core/core.dart';
import 'gp_song.dart';
import 'gp_to_score.dart';

/// [score] as a song the GPIF writer can write.
GpSong scoreToGpSong(Score score, {List<String>? warnings}) =>
    _SongBuilder(score, warnings).build();

/// The Guitar Pro note value of [type] (1 whole ... 128).
int gpNoteValue(DurationType type, List<String>? warnings) {
  switch (type) {
    case DurationType.maxima:
    case DurationType.long:
    case DurationType.breve:
      warnings?.add(
        'Guitar Pro: ${type.name} written as a whole note (no longer value).',
      );
      return 1;
    case DurationType.whole:
      return 1;
    case DurationType.half:
      return 2;
    case DurationType.quarter:
      return 4;
    case DurationType.eighth:
      return 8;
    case DurationType.sixteenth:
      return 16;
    case DurationType.thirtySecond:
      return 32;
    case DurationType.sixtyFourth:
      return 64;
    case DurationType.oneHundredTwentyEighth:
      return 128;
    default:
      warnings?.add('Guitar Pro: ${type.name} written as a 128th note.');
      return 128;
  }
}

/// GP name of a repeat mark, the inverse of [gpDirectionTypes], or null.
String? gpDirectionName(RepeatMark mark) {
  final label = mark.label;
  if (label != null && gpDirectionTypes.containsKey(label)) return label;
  return switch (mark.type) {
    RepeatType.segno => 'Segno',
    RepeatType.segnoSquare => 'SegnoSegno',
    RepeatType.coda => 'Coda',
    RepeatType.codaSquare => 'DoubleCoda',
    RepeatType.fine => 'Fine',
    RepeatType.daCapo => 'DaCapo',
    RepeatType.daCapoAlCoda => 'DaCapoAlCoda',
    RepeatType.daCapoAlFine => 'DaCapoAlFine',
    RepeatType.dalSegno => 'DaSegno',
    RepeatType.dalSegnoAlCoda => 'DaSegnoAlCoda',
    RepeatType.dalSegnoAlFine => 'DaSegnoAlFine',
    RepeatType.toCoda => 'DaCoda',
    _ => null,
  };
}

const Set<String> _targets = {
  'Segno',
  'SegnoSegno',
  'Coda',
  'DoubleCoda',
  'Fine',
};

class _Track {
  _Track(this.staff, this.name, this.abbreviation, [this.notation]);
  final Staff staff;
  final String? name;
  final String? abbreviation;

  /// The notation staff linked to a tablature [staff], if its group has one.
  final Staff? notation;
}

class _SongBuilder {
  _SongBuilder(this.score, this.warnings);

  final Score score;
  final List<String>? warnings;

  GpSong build() {
    final song = GpSong()
      ..kind = GpFileKind.gp
      ..version = '7'
      ..title = score.title ?? ''
      ..subtitle = score.subtitle ?? ''
      ..music = score.composer ?? ''
      ..words = score.lyricist ?? ''
      ..copyright = score.copyright ?? '';
    final meta = score.metadata;
    String metaText(String key) =>
        meta[key] is String ? meta[key] as String : '';
    song
      ..artist = metaText('artist')
      ..album = metaText('album')
      ..tabber = metaText('tabber')
      ..instructions = metaText('instructions');
    final notices = meta['notices'];
    if (notices is List) {
      song.notices.addAll([for (final n in notices) '$n']);
    }

    final tracks = _tracks();
    if (tracks.isEmpty) {
      throw const FormatException(
        'A Guitar Pro file needs at least one staff.',
      );
    }
    final barCount = tracks
        .map((t) => t.staff.measures.length)
        .reduce(math.max);
    // The first staff of the score carries the master-bar marks (a linked
    // notation staff keeps the key signatures its tab staff drops).
    _masterBars(song, score.allStaves.first, barCount);
    for (final t in tracks) {
      song.tracks.add(_track(song, t, barCount));
    }
    return song;
  }

  List<_Track> _tracks() {
    final out = <_Track>[];
    for (final group in score.staffGroups) {
      final tabs = group.staves.where((s) => s.isTablature).toList();
      if (tabs.isNotEmpty) {
        final others = group.staves.where((s) => !s.isTablature).length;
        if (others > tabs.length) {
          warnings?.add(
            'Guitar Pro: ${others - tabs.length} notation staff(s) of a group '
            'with tablature were taken as linked notation and not written.',
          );
        }
        final notation = group.staves.where((s) => !s.isTablature).toList();
        for (var i = 0; i < tabs.length; i++) {
          final tab = tabs[i];
          final linked = i < notation.length ? notation[i] : null;
          out.add(
            _Track(
              tab,
              tab.name ?? linked?.name ?? group.name,
              tab.abbreviation ?? linked?.abbreviation,
              linked,
            ),
          );
        }
      } else {
        for (final staff in group.staves) {
          out.add(
            _Track(
              staff,
              staff.name ?? (group.staves.length == 1 ? group.name : null),
              staff.abbreviation,
            ),
          );
        }
      }
    }
    return out;
  }

  // -- master bars ---------------------------------------------------------------

  void _masterBars(GpSong song, Staff first, int barCount) {
    var numerator = 4;
    var denominator = 4;
    var keyFifths = 0;
    var keyMinor = false;
    var tempoSet = false;
    for (var b = 0; b < barCount; b++) {
      final master = GpMasterBar();
      final measure = b < first.measures.length ? first.measures[b] : null;
      if (b == 0 && measure != null && measure.isImplicit) {
        master.anacrusis = true;
      }
      final voices = measure == null
          ? const <_Positioned>[]
          : _flatVoices(measure);
      final lead = voices.where((p) => p.voice == 1).toList();
      for (final p in lead) {
        final e = p.element;
        if (e is TimeSignature && p.offset == 0) {
          if (e.numerator >= 1 &&
              e.numerator <= 128 &&
              const [1, 2, 4, 8, 16, 32, 64].contains(e.denominator)) {
            numerator = e.numerator;
            denominator = e.denominator;
          } else {
            warnings?.add(
              'Guitar Pro: meter ${e.numerator}/${e.denominator} in bar '
              '${b + 1} cannot be written; the previous meter is kept.',
            );
          }
        } else if (e is KeySignature && p.offset == 0) {
          keyFifths = e.count.clamp(-7, 7);
          keyMinor = e.mode == KeyMode.minor || e.mode == KeyMode.aeolian;
        } else if (e is Barline) {
          final start = !p.atEnd;
          switch (e.type) {
            case BarlineType.repeatForward:
              master.repeatStart = true;
            case BarlineType.repeatBackward:
              master.repeatCount = (e.repeatTimes ?? 2).clamp(2, 100);
            case BarlineType.repeatBoth:
              if (start) {
                master.repeatStart = true;
              } else {
                master.repeatCount = (e.repeatTimes ?? 2).clamp(2, 100);
              }
            case BarlineType.double:
            case BarlineType.lightLight:
              master.doubleBar = true;
            default:
              break;
          }
        } else if (e is VoltaBracket) {
          final numbers = RegExp(r'\d+')
              .allMatches(e.label ?? '')
              .map((m) => int.parse(m.group(0)!))
              .where((n) => n >= 1 && n <= 8)
              .toList();
          if (numbers.isEmpty && e.number >= 1 && e.number <= 8) {
            numbers.add(e.number);
          }
          for (final n in numbers) {
            master.alternateEndings |= 1 << (n - 1);
          }
        } else if (e is MusicText && e.type == TextType.rehearsal) {
          master.marker = e.text;
        } else if (e is RepeatMark) {
          final name = gpDirectionName(e);
          if (name == null) {
            warnings?.add(
              'Guitar Pro: repeat mark ${e.type.name} has no Guitar Pro form.',
            );
          } else if (_targets.contains(name)) {
            master.directionTargets.add(name);
          } else {
            master.directionJumps.add(name);
          }
        } else if (e is TempoMark && e.bpm != null && e.bpm! > 0) {
          final bpm = _quarterBpm(e);
          if (!tempoSet && b == 0 && p.offset == 0) {
            song.tempo = bpm;
            song.tempoName = e.text;
            tempoSet = true;
          } else {
            master.tempoChanges.add(GpTempoChange(p.offset, bpm, text: e.text));
          }
        }
      }
      master
        ..numerator = numerator
        ..denominator = denominator
        ..keyFifths = keyFifths
        ..keyMinor = keyMinor;
      song.masterBars.add(master);
    }
    if (!tempoSet) {
      // No tempo at the very start: Guitar Pro still needs one. The importer
      // shows it, so say what was assumed.
      warnings?.add('Guitar Pro: no starting tempo; 120 was written.');
    }
  }

  static int _quarterBpm(TempoMark t) {
    final unit = t.beatUnit.value / DurationType.quarter.value;
    return (t.bpm! * unit).round().clamp(1, 1000);
  }

  // -- tracks --------------------------------------------------------------------

  GpTrack _track(GpSong song, _Track source, int barCount) {
    final staff = source.staff;
    final track = GpTrack()
      ..name = source.name ?? ''
      ..shortName = source.abbreviation
      ..capo = staff.capo;
    final percussion =
        !staff.isTablature && _firstClef(staff) == ClefType.percussion;
    track.percussion = percussion;
    if (percussion) {
      track
        ..channel = 9
        ..program = 0
        ..tuning = const [];
    } else if (staff.isTablature) {
      final tuning = staff.effectiveTabTuning;
      track
        ..tuning = [
          for (var s = 1; s <= tuning.stringCount; s++)
            tuning.stringNumbered(s)?.midiNumber ?? 64,
        ]
        ..tuningName = staff.tabTuning?.name;
    } else {
      track.tuning = _tuningFor(staff);
    }
    final tuning = gpTuning(track.tuning);
    _dynamics.clear();
    final notation = source.notation;
    for (var b = 0; b < barCount; b++) {
      final measure = b < staff.measures.length ? staff.measures[b] : null;
      final bar = measure == null
          ? GpBar()
          : _bar(song.masterBars[b], measure, track, tuning, b);
      if (notation != null && b < notation.measures.length) {
        bar.clef = _clefName(notation.measures[b]) ?? bar.clef;
      }
      track.bars.add(bar);
    }
    return track;
  }

  static ClefType? _firstClef(Staff staff) {
    for (final m in staff.measures) {
      for (final e in m.allElements) {
        if (e is Clef) return e.clefType;
      }
    }
    return null;
  }

  /// A notation staff gets the guitar tuning, or a lower one when its notes
  /// go below the guitar.
  List<int> _tuningFor(Staff staff) {
    var low = 127;
    for (final m in staff.measures) {
      for (final p in _flatVoices(m)) {
        for (final n in _notesOf(p.element)) {
          low = math.min(low, n.pitch.midiNumber);
        }
      }
    }
    if (low >= 40) return const [64, 59, 55, 50, 45, 40];
    if (low >= 35) return const [64, 59, 55, 50, 45, 40, 35];
    if (low >= 28) return const [43, 38, 33, 28];
    return const [43, 38, 33, 28, 23];
  }

  static List<Note> _notesOf(MusicalElement e) =>
      e is Note ? [e] : (e is Chord ? e.notes : const []);

  GpBar _bar(
    GpMasterBar master,
    Measure measure,
    GpTrack track,
    TabTuning tuning,
    int index,
  ) {
    final bar = GpBar();
    final clef = _clefName(measure);
    if (clef != null) bar.clef = clef;
    final flat = _flatVoices(measure);
    final numbers = {for (final p in flat) p.voice}.toList()..sort();
    if (numbers.isEmpty) return bar;
    if (numbers.last > 4) {
      warnings?.add(
        'Guitar Pro: bar ${index + 1} has voice ${numbers.last}; Guitar Pro '
        'keeps four, voices above 4 were not written.',
      );
    }
    for (var v = 1; v <= math.min(4, numbers.last); v++) {
      bar.voices.add(
        _voice(
          [
            for (final p in flat)
              if (p.voice == v) p,
          ],
          track,
          tuning,
          index,
        ),
      );
    }
    return bar;
  }

  static String? _clefName(Measure measure) {
    for (final e in measure.allElements) {
      if (e is! Clef) continue;
      return switch (e.clefType) {
        ClefType.bass ||
        ClefType.bass8vb ||
        ClefType.bass8va ||
        ClefType.bass15ma ||
        ClefType.bass15mb ||
        ClefType.bassThirdLine => 'F4',
        ClefType.alto => 'C3',
        ClefType.tenor => 'C4',
        ClefType.percussion || ClefType.percussion2 => 'Neutral',
        ClefType.tab6 || ClefType.tab4 => null,
        _ => 'G2',
      };
    }
    return null;
  }

  // -- voices ----------------------------------------------------------------------

  GpVoice _voice(
    List<_Positioned> elements,
    GpTrack track,
    TabTuning tuning,
    int barIndex,
  ) {
    final voice = GpVoice();
    final number = elements.isEmpty ? 1 : elements.first.voice;
    var dynamic = _dynamics[number] ?? gpDefaultDynamic;
    String? text;
    GpChord? chord;
    for (final p in elements) {
      final e = p.element;
      if (e is Dynamic) {
        final level = _dynamicLevel(e);
        if (level != null) {
          dynamic = level;
        } else {
          warnings?.add(
            'Guitar Pro: dynamic ${e.type.name} has no Guitar Pro form.',
          );
        }
      } else if (e is MusicText) {
        if (e.type == TextType.chord) {
          // A ChordSymbol is chord text: its name is its canonical spelling
          // and its diagram the chordShape. Guitar Pro places a chord on a
          // beat, so an offset inside the beat is not kept.
          chord = _chord(e, track);
        } else if (e.type != TextType.rehearsal) {
          text = text == null ? e.text : '$text ${e.text}';
        }
      } else if (e is Note || e is Chord || e is Rest || e is Space) {
        final beat = _beat(p, track, tuning, dynamic);
        if (text != null) beat.text = text;
        if (chord != null) beat.chord = chord;
        text = null;
        chord = null;
        voice.beats.add(beat);
      }
    }
    _dynamics[number] = dynamic;
    return voice;
  }

  /// Dynamic in force per voice of the track being written, carried from bar
  /// to bar as the importer does.
  final Map<int, int> _dynamics = {};

  static int? _dynamicLevel(Dynamic d) {
    final name = switch (d.type) {
      DynamicType.ppp || DynamicType.pianississimo => 'PPP',
      DynamicType.pp || DynamicType.pianissimo => 'PP',
      DynamicType.p || DynamicType.piano => 'P',
      DynamicType.mp || DynamicType.mezzoPiano => 'MP',
      DynamicType.mf || DynamicType.mezzoForte => 'MF',
      DynamicType.f || DynamicType.forte => 'F',
      DynamicType.ff || DynamicType.fortissimo => 'FF',
      DynamicType.fff || DynamicType.fortississimo => 'FFF',
      _ => null,
    };
    if (name == null || d.isHairpin) return null;
    return gpDynamicNames.indexOf(name) + 1;
  }

  GpChord _chord(MusicText text, GpTrack track) {
    final shape = text.chordShape;
    if (shape == null) return GpChord(name: text.text);
    final strings = track.tuning.length;
    // ChordShape lists the lowest string first; GpChord string 1 first.
    final frets = <int?>[
      for (var s = 1; s <= strings; s++)
        strings - s < shape.frets.length ? shape.frets[strings - s] : null,
    ];
    return GpChord(name: text.text, frets: frets);
  }

  GpBeat _beat(_Positioned p, GpTrack track, TabTuning tuning, int dynamic) {
    final e = p.element;
    final duration = switch (e) {
      Note n => n.duration,
      Chord c => c.duration,
      Rest r => r.duration,
      Space s => s.duration,
      _ => const Duration(DurationType.quarter),
    };
    final beat = GpBeat()
      ..duration = gpNoteValue(duration.type, warnings)
      ..dots = duration.dots.clamp(0, 2)
      ..tupletNum = p.tupletNum
      ..tupletDen = p.tupletDen;
    if (duration.dots > 2) {
      warnings?.add('Guitar Pro: ${duration.dots} dots written as two.');
    }
    if (e is Space) {
      // GPIF has no invisible beat; it becomes a rest.
      return beat;
    }
    final notes = _notesOf(e);
    if (notes.isEmpty) return beat;
    beat
      ..grace = notes.every((n) => n.isGraceNote)
      ..dynamic = dynamic;
    final articulations = [
      ...notes.expand((n) => n.articulations),
      if (e is Chord) ...e.articulations,
    ];
    if (articulations.contains(ArticulationType.upBow)) beat.pickStroke = 1;
    if (articulations.contains(ArticulationType.downBow)) beat.pickStroke = 2;
    beat.tremoloPicking = notes
        .map((n) => n.tremoloStrokes.clamp(0, 3))
        .reduce(math.max);
    final syllables = notes.first.syllables;
    if (syllables != null && syllables.isNotEmpty) {
      beat.lyrics = [
        for (final s in syllables)
          s.text.isEmpty
              ? null
              : (s.type == SyllableType.initial || s.type == SyllableType.middle
                    ? '${s.text}-'
                    : s.text),
      ];
    }
    final placed = track.percussion
        ? null
        : TabFretting.placeChord(notes, tuning);
    final used = <int>{};
    for (final n in notes) {
      final gp = _note(n, track, tuning, placed?[n], used);
      if (gp == null) continue;
      final t = n.tabTechniques;
      if (t != null) {
        if (t.slap) beat.slap = true;
        if (t.pop) beat.pop = true;
      }
      beat.notes.add(gp);
    }
    return beat;
  }

  GpNote? _note(
    Note n,
    GpTrack track,
    TabTuning tuning,
    TabPlacement? placement,
    Set<int> used,
  ) {
    final note = GpNote();
    final midi = n.pitch.midiNumber.clamp(0, 127);
    note.spelling = GpSpelling(n.pitch.step, n.pitch.alter.round());
    if (track.percussion) {
      note
        ..midi = midi
        ..string = 1;
    } else {
      var string = n.tabString ?? placement?.string;
      int? fret = n.tabFret;
      if (string != null && fret == null) {
        final open = tuning.stringNumbered(string)?.midiNumber;
        if (open != null) fret = midi - open - track.capo;
      }
      fret ??= placement == null ? null : placement.fret - track.capo;
      if (string == null ||
          fret == null ||
          string < 1 ||
          string > track.tuning.length ||
          fret < 0 ||
          fret > 99 ||
          used.contains(string)) {
        // The lowest free string that reaches the note.
        string = null;
        for (var s = track.tuning.length; s >= 1; s--) {
          final f = midi - track.tuning[s - 1] - track.capo;
          if (!used.contains(s) && f >= 0 && f <= 99) {
            string = s;
            fret = f;
            break;
          }
        }
      }
      if (string == null || fret == null) {
        warnings?.add(
          'Guitar Pro: ${n.pitch.step}${n.pitch.octave} fits on no string of '
          'the track and was not written.',
        );
        return null;
      }
      used.add(string);
      note
        ..string = string
        ..fret = fret;
    }
    final tie = n.tie;
    note
      ..tieOrigin = tie == TieType.start || tie == TieType.inner
      ..tieDestination = tie == TieType.end || tie == TieType.inner;
    final arts = n.articulations;
    note
      ..accent = arts.contains(ArticulationType.accent)
      ..heavyAccent =
          arts.contains(ArticulationType.strongAccent) ||
          arts.contains(ArticulationType.marcato)
      ..staccato = arts.contains(ArticulationType.staccato)
      ..tenuto = arts.contains(ArticulationType.tenuto);
    for (final o in n.ornaments) {
      if (o.type == OrnamentType.trill ||
          o.type == OrnamentType.trillFlat ||
          o.type == OrnamentType.trillNatural ||
          o.type == OrnamentType.trillSharp) {
        if (track.percussion) continue;
        final alternate = o.alternatePitch?.midiNumber ?? midi + 2;
        final f = alternate - track.tuning[note.string - 1] - track.capo;
        note.trillFret = f.clamp(0, 99);
      }
    }
    final t = n.tabTechniques;
    if (t != null && !track.percussion) {
      note
        ..hammer = t.legato != null
        ..slide = switch (t.slide) {
          null => 0,
          TabSlide.shift => 0x01,
          TabSlide.legato => 0x02,
          TabSlide.outDownwards => 0x04,
          TabSlide.outUpwards => 0x08,
          TabSlide.inFromBelow => 0x10,
          TabSlide.inFromAbove => 0x20,
        }
        ..harmonic = switch (t.harmonic) {
          null => null,
          TabHarmonic.natural => GpHarmonic.natural,
          TabHarmonic.artificial => GpHarmonic.artificial,
          TabHarmonic.pinch => GpHarmonic.pinch,
        }
        ..vibrato = t.vibrato
        ..palmMute = t.palmMute
        ..letRing = t.letRing
        ..dead = t.deadNote
        ..ghost = t.ghostNote
        ..tap = t.tap;
      final bend = t.bend;
      if (bend != null) {
        note.bend = GpBend(
          semitones: bend.semitones,
          release: bend.release,
          preBend: bend.preBend,
        );
      }
    }
    return note;
  }

  // -- flattening --------------------------------------------------------------------

  /// The elements of [measure] by voice, in order, with their offset in whole
  /// notes and the tuplet they sit in. The measure's own elements (clef, key,
  /// meter, barlines...) belong to voice 1; a closing barline is marked
  /// [_Positioned.atEnd].
  List<_Positioned> _flatVoices(Measure measure) {
    final out = <_Positioned>[];
    void walk(
      Iterable<MusicalElement> elements,
      int voice,
      int num,
      int den,
      List<double> offset,
    ) {
      for (final e in elements) {
        if (e is Tuplet) {
          final n = e.actualNotes < 1 ? 1 : e.actualNotes;
          final d = e.normalNotes < 1 ? 1 : e.normalNotes;
          walk(e.elements, voice, num * n, den * d, offset);
          continue;
        }
        final value = e is Note && e.isGraceNote
            ? 0.0
            : Measure.musicalValueOf(e) * den / num;
        out.add(_Positioned(e, voice, offset[0], num, den));
        offset[0] += value;
      }
    }

    if (measure is MultiVoiceMeasure && measure.voices.isNotEmpty) {
      final voices = measure.sortedVoices;
      final firstNumber = voices.first.number;
      final offset1 = [0.0];
      walk(measure.elements, firstNumber, 1, 1, offset1);
      for (final v in voices) {
        walk(
          v.elements,
          v.number,
          1,
          1,
          v.number == firstNumber ? offset1 : [0.0],
        );
      }
      // Renumber so the first voice is voice 1.
      if (firstNumber != 1) {
        return [
          for (final p in out)
            _Positioned(
              p.element,
              p.voice - firstNumber + 1,
              p.offset,
              p.tupletNum,
              p.tupletDen,
            ),
        ];
      }
    } else {
      walk(measure.elements, 1, 1, 1, [0.0]);
    }
    // Barlines after the last rhythmic event close the bar.
    var lastRhythmic = -1;
    for (var i = 0; i < out.length; i++) {
      final e = out[i].element;
      if (out[i].voice == 1 &&
          (e is Note || e is Chord || e is Rest || e is Space)) {
        lastRhythmic = i;
      }
    }
    for (var i = 0; i < out.length; i++) {
      if (i > lastRhythmic && out[i].voice == 1) out[i].atEnd = true;
    }
    return out;
  }
}

class _Positioned {
  _Positioned(
    this.element,
    this.voice,
    this.offset,
    this.tupletNum,
    this.tupletDen,
  );
  final MusicalElement element;
  final int voice;
  final double offset;
  final int tupletNum;
  final int tupletDen;
  bool atEnd = false;
}
