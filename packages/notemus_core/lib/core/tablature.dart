// lib/core/tablature.dart

import 'musical_element.dart';
import 'duration.dart';
import 'note.dart';
import 'pitch.dart';
import 'clef.dart';
import 'key_signature.dart';
import 'measure.dart';
import 'staff.dart';
import 'voice.dart';

/// Representa a afinação de a corda in notação de tablatura.
///
/// Correspwhere às informações de afinação in `<staffDef>` no MEI v5.
class TabString {
  /// Number of the corda (1 = more aguda / primeira corda).
  final int number;

  /// Name of the note of the corda solta (e.g., 'And', 'A', 'D', 'G', 'B').
  final String pitchName;

  /// Oitava of the corda solta.
  final int octave;

  /// Chromatic alteration of the open string in semitones (-1 = flat,
  /// +1 = sharp), for tunings such as E-flat standard. MusicXML
  /// `<tuning-alter>`, MEI `<course @accid>`.
  final int alter;

  const TabString({
    required this.number,
    required this.pitchName,
    required this.octave,
    this.alter = 0,
  });

  /// The open string as a [Pitch].
  Pitch get pitch => Pitch(
    step: pitchName.trim().isEmpty ? 'C' : pitchName.trim()[0].toUpperCase(),
    octave: octave,
    alter: alter.toDouble(),
  );

  /// MIDI number of the open string (C4 = 60).
  int get midiNumber => pitch.midiNumber;

  @override
  bool operator ==(Object other) =>
      other is TabString &&
      other.number == number &&
      other.pitchName == pitchName &&
      other.octave == octave &&
      other.alter == alter;

  @override
  int get hashCode => Object.hash(number, pitchName, octave, alter);

  @override
  String toString() =>
      'TabString($number: $pitchName${alter > 0 ? '#' * alter : 'b' * -alter}$octave)';
}

/// Afinação de instrumento for tablatura.
///
/// Includes afinações pré-definidas for violão, bottom and other instrumentos.
class TabTuning {
  /// Name of the afinação (e.g., 'Standard', 'Drop D', 'Open G').
  final String name;

  /// Cordas of the afinação, ordenadas of the more aguda (1) for a more grave.
  final List<TabString> strings;

  const TabTuning({required this.name, required this.strings});

  /// A tuning built from open-string pitches listed from the HIGHEST string
  /// (string 1) to the lowest, e.g. `TabTuning.fromPitches('Open G',
  /// ['D4', 'B3', 'G3', 'D3', 'G2', 'D2'])`. Each entry is parsed by
  /// [Pitch.fromString].
  factory TabTuning.fromPitches(String name, List<String> pitches) {
    return TabTuning(
      name: name,
      strings: [
        for (var i = 0; i < pitches.length; i++)
          () {
            final pitch = Pitch.fromString(pitches[i]);
            return TabString(
              number: i + 1,
              pitchName: pitch.step,
              octave: pitch.octave,
              alter: pitch.alter.round(),
            );
          }(),
      ],
    );
  }

  /// Number of strings (courses).
  int get stringCount => strings.length;

  /// The open string numbered [string] (1 = highest), or null when the tuning
  /// has no such string.
  TabString? stringNumbered(int string) {
    for (final s in strings) {
      if (s.number == string) return s;
    }
    return null;
  }

  /// MIDI number sounded by [fret] on [string], or null when the tuning has no
  /// such string.
  int? midiAt({required int string, required int fret}) {
    final open = stringNumbered(string);
    return open == null ? null : open.midiNumber + fret;
  }

  /// The pitch sounded by [fret] on [string], spelled with sharps, or null
  /// when the tuning has no such string.
  Pitch? pitchAt({required int string, required int fret}) {
    final midi = midiAt(string: string, fret: fret);
    return midi == null ? null : PitchUtils.fromMidiNumber(midi);
  }

  /// The default tuning for a tablature staff of [stringCount] strings:
  /// standard guitar for 6, seven-string guitar for 7, bass for 4 and 5, and
  /// the top [stringCount] strings of the guitar otherwise.
  static TabTuning defaultFor(int stringCount) {
    switch (stringCount) {
      case 6:
        return guitarStandard;
      case 7:
        return guitarSevenString;
      case 4:
        return bassStandard;
      case 5:
        return bassFiveString;
    }
    final n = stringCount.clamp(1, 7);
    return TabTuning(
      name: 'Guitar ($n strings)',
      strings: guitarSevenString.strings.sublist(0, n),
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is! TabTuning || other.strings.length != strings.length) {
      return false;
    }
    for (var i = 0; i < strings.length; i++) {
      if (other.strings[i] != strings[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(strings);

  @override
  String toString() => 'TabTuning($name, $strings)';

  /// Seven-string guitar (B1-E2-A2-D3-G3-B3-E4).
  static const TabTuning guitarSevenString = TabTuning(
    name: 'Seven-string',
    strings: [
      TabString(number: 1, pitchName: 'E', octave: 4),
      TabString(number: 2, pitchName: 'B', octave: 3),
      TabString(number: 3, pitchName: 'G', octave: 3),
      TabString(number: 4, pitchName: 'D', octave: 3),
      TabString(number: 5, pitchName: 'A', octave: 2),
      TabString(number: 6, pitchName: 'E', octave: 2),
      TabString(number: 7, pitchName: 'B', octave: 1),
    ],
  );

  /// Five-string bass (B0-E1-A1-D2-G2).
  static const TabTuning bassFiveString = TabTuning(
    name: 'Bass (5 strings)',
    strings: [
      TabString(number: 1, pitchName: 'G', octave: 2),
      TabString(number: 2, pitchName: 'D', octave: 2),
      TabString(number: 3, pitchName: 'A', octave: 1),
      TabString(number: 4, pitchName: 'E', octave: 1),
      TabString(number: 5, pitchName: 'B', octave: 0),
    ],
  );

  /// Ukulele, re-entrant (G4-C4-E4-A4).
  static const TabTuning ukulele = TabTuning(
    name: 'Ukulele',
    strings: [
      TabString(number: 1, pitchName: 'A', octave: 4),
      TabString(number: 2, pitchName: 'E', octave: 4),
      TabString(number: 3, pitchName: 'C', octave: 4),
      TabString(number: 4, pitchName: 'G', octave: 4),
    ],
  );

  /// Guitar in E-flat (every string a semitone down).
  static const TabTuning guitarEFlat = TabTuning(
    name: 'E-flat',
    strings: [
      TabString(number: 1, pitchName: 'E', octave: 4, alter: -1),
      TabString(number: 2, pitchName: 'B', octave: 3, alter: -1),
      TabString(number: 3, pitchName: 'G', octave: 3, alter: -1),
      TabString(number: 4, pitchName: 'D', octave: 3, alter: -1),
      TabString(number: 5, pitchName: 'A', octave: 2, alter: -1),
      TabString(number: 6, pitchName: 'E', octave: 2, alter: -1),
    ],
  );

  /// Afinação default de violão (E2-A2-D3-G3-B3-E4).
  static const TabTuning guitarStandard = TabTuning(
    name: 'Standard',
    strings: [
      TabString(number: 1, pitchName: 'E', octave: 4),
      TabString(number: 2, pitchName: 'B', octave: 3),
      TabString(number: 3, pitchName: 'G', octave: 3),
      TabString(number: 4, pitchName: 'D', octave: 3),
      TabString(number: 5, pitchName: 'A', octave: 2),
      TabString(number: 6, pitchName: 'E', octave: 2),
    ],
  );

  /// Afinação Drop D de violão (D2-A2-D3-G3-B3-E4).
  static const TabTuning guitarDropD = TabTuning(
    name: 'Drop D',
    strings: [
      TabString(number: 1, pitchName: 'E', octave: 4),
      TabString(number: 2, pitchName: 'B', octave: 3),
      TabString(number: 3, pitchName: 'G', octave: 3),
      TabString(number: 4, pitchName: 'D', octave: 3),
      TabString(number: 5, pitchName: 'A', octave: 2),
      TabString(number: 6, pitchName: 'D', octave: 2),
    ],
  );

  /// Afinação default de bottom de 4 cordas (E1-A1-D2-G2).
  static const TabTuning bassStandard = TabTuning(
    name: 'Bass Standard',
    strings: [
      TabString(number: 1, pitchName: 'G', octave: 2),
      TabString(number: 2, pitchName: 'D', octave: 2),
      TabString(number: 3, pitchName: 'A', octave: 1),
      TabString(number: 4, pitchName: 'E', octave: 1),
    ],
  );

  /// Afinação default de alaúde renascentista in Sol (G2-C3-F3-A3-D4-G4).
  static const TabTuning luteStandard = TabTuning(
    name: 'Lute (Renaissance G)',
    strings: [
      TabString(number: 1, pitchName: 'G', octave: 4),
      TabString(number: 2, pitchName: 'D', octave: 4),
      TabString(number: 3, pitchName: 'A', octave: 3),
      TabString(number: 4, pitchName: 'F', octave: 3),
      TabString(number: 5, pitchName: 'C', octave: 3),
      TabString(number: 6, pitchName: 'G', octave: 2),
    ],
  );
}

/// Symbol de duração in tablatura (MEI `<tabDurSym>`).
///
/// in tablatura, a duração can be indicada by a symbol separate
/// above or below dos numbers de casa. Correspwhere to the elemento
/// `<tabDurSym>` of the MEI v5.
class TabDurSym extends MusicalElement {
  /// Duração representada by this symbol.
  final Duration duration;

  /// Indicates if o symbol is displayed above (default) or below das cordas.
  final bool above;

  TabDurSym({required this.duration, this.above = true});
}

/// Representa a note in tablatura, correspwherendo to the elemento `<note>`
/// with atributos `@tab.fret` and `@tab.string` no MEI v5.
///
/// ```dart
/// TabNote(string: 1, fret: 0)   // primeira corda solta
/// TabNote(string: 3, fret: 2)   // terceira corda, 2ª casa
/// TabNote(string: 6, fret: 5)   // sexta corda, 5ª casa
/// ```
class TabNote extends MusicalElement {
  /// Number of the corda (1 = more aguda). MEI `@tab.string`.
  final int string;

  /// Casa (fret). 0 = corda solta. MEI `@tab.fret`.
  final int fret;

  /// Duração of the note de tablatura.
  final Duration? duration;

  /// Indicates if this note is harmonics (toque levemente a corda).
  final bool isHarmonic;

  /// Indicates if há mudo (x) nesta corda.
  final bool isMuted;

  TabNote({
    required this.string,
    required this.fret,
    this.duration,
    this.isHarmonic = false,
    this.isMuted = false,
  });
}

/// Grupo de notes simultâneas in tablatura (MEI `<tabGrp>`).
///
/// Equivale a a chord in notação convencional, mas representado as
/// numbers de casa in múltiplas cordas simultaneamente.
///
/// ```dart
/// TabGrp(
///   notes: [
///     TabNote(string: 1, fret: 0),
///     TabNote(string: 2, fret: 1),
///     TabNote(string: 3, fret: 2),
///   ],
///   duration: Duration(DurationType.quarter),
/// )
/// ```
class TabGrp extends MusicalElement {
  /// Notes of the grupo (a by corda).
  final List<TabNote> notes;

  /// Duração of the grupo.
  final Duration duration;

  TabGrp({required this.notes, required this.duration});
}

// ---------------------------------------------------------------------------
// Fretted-string techniques, read by the tablature renderer and by the
// MusicXML importer and exporter.
// ---------------------------------------------------------------------------

/// A hammer-on or a pull-off STARTING at the note that carries it and ending
/// at the next note on the same string.
///
/// MusicXML `<hammer-on type="start">` / `<pull-off type="start">`. Only the
/// start is stored: the end is the next note on the string, which is where the
/// renderer draws the arc to and where the exporter writes `type="stop"`.
enum TabLegato {
  /// Hammer-on (H): the next note is higher.
  hammerOn,

  /// Pull-off (P): the next note is lower.
  pullOff,
}

/// A slide on a fretted string.
enum TabSlide {
  /// Shift slide to the next note on the string, which is picked again.
  /// MusicXML `<slide type="start">`.
  shift,

  /// Legato slide to the next note, which is not picked again (slide plus
  /// slur). MusicXML `<slide type="start">` together with a slur start.
  legato,

  /// Slide into the note from below (MusicXML `<scoop/>`).
  inFromBelow,

  /// Slide into the note from above (MusicXML `<plop/>`).
  inFromAbove,

  /// Slide out of the note downwards (MusicXML `<falloff/>`).
  outDownwards,

  /// Slide out of the note upwards (MusicXML `<doit/>`).
  outUpwards,
}

/// Whether a slide connects this note to the next one on its string.
extension TabSlideShape on TabSlide {
  /// True for [TabSlide.shift] and [TabSlide.legato].
  bool get connectsToNext => this == TabSlide.shift || this == TabSlide.legato;
}

/// The kind of harmonic a fretted note is played as.
enum TabHarmonic {
  /// Natural harmonic, printed `<12>`. MusicXML `<harmonic><natural/>`.
  natural,

  /// Artificial harmonic, printed `<5>` with `A.H.`. MusicXML
  /// `<harmonic><artificial/>`.
  artificial,

  /// Pinch harmonic, printed with `P.H.`.
  pinch,
}

/// A string bend. MusicXML `<bend><bend-alter>`.
class TabBend {
  /// How far the string is bent, in semitones: 1 is a half-step bend
  /// (printed ½), 2 a whole step (printed `full`), 3 is `1½`.
  final double semitones;

  /// The bend is released back to the fretted pitch (bend and release).
  /// MusicXML `<release/>`.
  final bool release;

  /// The string is bent before it is struck (pre-bend). MusicXML
  /// `<pre-bend/>`.
  final bool preBend;

  const TabBend({
    this.semitones = 2,
    this.release = false,
    this.preBend = false,
  }) : assert(semitones > 0, 'A bend must raise the pitch');

  /// The printed amount: `¼`, `½`, `full`, `1½`, `2`...
  String get label {
    final steps = semitones / 2;
    if (steps == 1) return 'full';
    final whole = steps.floor();
    final fraction = steps - whole;
    String part;
    if ((fraction - 0.25).abs() < 0.01) {
      part = '¼';
    } else if ((fraction - 0.5).abs() < 0.01) {
      part = '½';
    } else if ((fraction - 0.75).abs() < 0.01) {
      part = '¾';
    } else if (fraction.abs() < 0.01) {
      part = '';
    } else {
      return steps.toStringAsFixed(2);
    }
    if (whole == 0) return part;
    return '$whole$part';
  }

  @override
  bool operator ==(Object other) =>
      other is TabBend &&
      other.semitones == semitones &&
      other.release == release &&
      other.preBend == preBend;

  @override
  int get hashCode => Object.hash(semitones, release, preBend);

  @override
  String toString() =>
      'TabBend($semitones${release ? ', release' : ''}${preBend ? ', pre-bend' : ''})';
}

/// The fretted-string techniques of one [Note], drawn on a tablature staff.
///
/// Every field is independent; a note may combine several (a palm-muted
/// hammer-on, a bent note with vibrato). Spans (palm mute, let ring) are
/// stored per note: a run of consecutive notes carrying the flag is drawn as
/// one `P.M.` / `let ring` line.
class TabTechniques {
  /// Hammer-on or pull-off from this note to the next on the same string.
  final TabLegato? legato;

  /// Slide from, into or out of this note.
  final TabSlide? slide;

  /// Bend of this note.
  final TabBend? bend;

  /// The note is played as a harmonic.
  final TabHarmonic? harmonic;

  /// Left-hand vibrato (a wavy line above the staff).
  final bool vibrato;

  /// Palm mute (`P.M.` with a dashed line over the run).
  final bool palmMute;

  /// Let ring (`let ring` with a dashed line over the run).
  final bool letRing;

  /// Dead (muted) note, printed `x` instead of the fret.
  final bool deadNote;

  /// Ghost note, printed with the fret in parentheses: `(5)`.
  final bool ghostNote;

  /// Right-hand tapping, printed `T` above the staff. MusicXML `<tap/>`.
  final bool tap;

  /// Slap (bass), printed `S`. Guitar Pro "slap".
  final bool slap;

  /// Pop (bass), printed `P`. Guitar Pro "pop".
  final bool pop;

  const TabTechniques({
    this.legato,
    this.slide,
    this.bend,
    this.harmonic,
    this.vibrato = false,
    this.palmMute = false,
    this.letRing = false,
    this.deadNote = false,
    this.ghostNote = false,
    this.tap = false,
    this.slap = false,
    this.pop = false,
  });

  /// True when no technique is set.
  bool get isEmpty =>
      legato == null &&
      slide == null &&
      bend == null &&
      harmonic == null &&
      !vibrato &&
      !palmMute &&
      !letRing &&
      !deadNote &&
      !ghostNote &&
      !tap &&
      !slap &&
      !pop;

  /// A copy with the given fields replaced.
  TabTechniques copyWith({
    TabLegato? legato,
    TabSlide? slide,
    TabBend? bend,
    TabHarmonic? harmonic,
    bool? vibrato,
    bool? palmMute,
    bool? letRing,
    bool? deadNote,
    bool? ghostNote,
    bool? tap,
    bool? slap,
    bool? pop,
  }) => TabTechniques(
    legato: legato ?? this.legato,
    slide: slide ?? this.slide,
    bend: bend ?? this.bend,
    harmonic: harmonic ?? this.harmonic,
    vibrato: vibrato ?? this.vibrato,
    palmMute: palmMute ?? this.palmMute,
    letRing: letRing ?? this.letRing,
    deadNote: deadNote ?? this.deadNote,
    ghostNote: ghostNote ?? this.ghostNote,
    tap: tap ?? this.tap,
    slap: slap ?? this.slap,
    pop: pop ?? this.pop,
  );

  @override
  bool operator ==(Object other) =>
      other is TabTechniques &&
      other.legato == legato &&
      other.slide == slide &&
      other.bend == bend &&
      other.harmonic == harmonic &&
      other.vibrato == vibrato &&
      other.palmMute == palmMute &&
      other.letRing == letRing &&
      other.deadNote == deadNote &&
      other.ghostNote == ghostNote &&
      other.tap == tap &&
      other.slap == slap &&
      other.pop == pop;

  @override
  int get hashCode => Object.hash(
    legato,
    slide,
    bend,
    harmonic,
    vibrato,
    palmMute,
    letRing,
    deadNote,
    ghostNote,
    tap,
    slap,
    pop,
  );

  @override
  String toString() {
    final parts = <String>[
      if (legato != null) legato!.name,
      if (slide != null) 'slide ${slide!.name}',
      if (bend != null) bend.toString(),
      if (harmonic != null) 'harmonic ${harmonic!.name}',
      if (vibrato) 'vibrato',
      if (palmMute) 'palm mute',
      if (letRing) 'let ring',
      if (deadNote) 'dead',
      if (ghostNote) 'ghost',
      if (tap) 'tap',
      if (slap) 'slap',
      if (pop) 'pop',
    ];
    return 'TabTechniques(${parts.join(', ')})';
  }
}

/// A string and fret for one note on a tablature staff.
typedef TabPlacement = ({int string, int fret});

/// Places notes on strings when the source gives a pitch but no string/fret.
///
/// The rule is the one a player reaches for first: the lowest fret that
/// plays the pitch, i.e. the HIGHEST string whose open pitch is at or below
/// it, with chord tones on distinct strings. A note that already carries
/// [Note.tabString] and [Note.tabFret] keeps them.
class TabFretting {
  TabFretting._();

  /// Highest fret this helper will place a note on.
  static const int maxFret = 24;

  /// String and fret for [note] in [tuning], or null when no string of the
  /// tuning can play it (below the lowest open string or above [maxFret]).
  ///
  /// [occupied] lists strings already taken by other tones of the same chord.
  static TabPlacement? place(
    Note note,
    TabTuning tuning, {
    Set<int> occupied = const {},
  }) {
    final string = note.tabString;
    final fret = note.tabFret;
    if (string != null && fret != null) return (string: string, fret: fret);
    if (string != null) {
      final midi = tuning.stringNumbered(string)?.midiNumber;
      if (midi == null) return null;
      final f = note.pitch.midiNumber - midi;
      return f < 0 ? null : (string: string, fret: f);
    }
    final target = note.pitch.midiNumber;
    TabPlacement? best;
    for (final s in tuning.strings) {
      if (occupied.contains(s.number)) continue;
      final f = fret ?? (target - s.midiNumber);
      if (fret != null && s.midiNumber + fret != target) continue;
      if (f < 0 || f > maxFret) continue;
      if (best == null || f < best.fret) best = (string: s.number, fret: f);
    }
    return best;
  }

  /// Places every tone of a chord on its own string, highest tone first so
  /// the top voice gets the highest string. Tones that fit nowhere map to
  /// null.
  static Map<Note, TabPlacement?> placeChord(
    List<Note> notes,
    TabTuning tuning,
  ) {
    final result = Map<Note, TabPlacement?>.identity();
    final occupied = <int>{};
    // Explicit placements first, so automatic ones avoid their strings.
    for (final n in notes) {
      if (n.tabString != null && n.tabFret != null) {
        result[n] = (string: n.tabString!, fret: n.tabFret!);
        occupied.add(n.tabString!);
      }
    }
    final rest = [
      for (final n in notes)
        if (!result.containsKey(n)) n,
    ]..sort((a, b) => b.pitch.midiNumber.compareTo(a.pitch.midiNumber));
    for (final n in rest) {
      final p = place(n, tuning, occupied: occupied);
      result[n] = p;
      if (p != null) occupied.add(p.string);
    }
    return result;
  }
}

/// Builds the tablature staff that goes under a notation staff.
extension StaffTablature on Staff {
  /// A tablature staff playing the same notes as this one, for the common
  /// guitar layout of notation above a linked tab staff:
  ///
  /// ```dart
  /// final notation = Staff(measures: [...]);
  /// GrandStaff(group: StaffGroup(staves: [notation, notation.toTablature()]));
  /// ```
  ///
  /// The bars are new [Measure]s holding the SAME note, rest and chord
  /// objects, so a tap on a fret reports the very note of the notation staff
  /// and both staves share one onset grid. Clefs become the tablature clef
  /// and key signatures are dropped (tab has none). Notes without
  /// [Note.tabString]/[Note.tabFret] are placed by [TabFretting] when drawn.
  Staff toTablature({
    TabTuning tuning = TabTuning.guitarStandard,
    String? name,
    int capo = 0,
  }) {
    final clefType = tuning.stringCount <= 4 ? ClefType.tab4 : ClefType.tab6;
    List<MusicalElement> convert(Iterable<MusicalElement> elements) => [
      for (final e in elements)
        if (e is Clef) Clef(clefType: clefType) else if (e is! KeySignature) e,
    ];
    final out = Staff(
      lineCount: tuning.stringCount,
      name: name,
      tabTuning: tuning,
      capo: capo,
    );
    for (final m in measures) {
      if (m is MultiVoiceMeasure) {
        final copy = MultiVoiceMeasure()
          ..autoBeaming = m.autoBeaming
          ..beamingMode = m.beamingMode
          ..manualBeamGroups = m.manualBeamGroups
          ..number = m.number
          ..isImplicit = m.isImplicit
          ..isIrregular = m.isIrregular;
        copy.elements.addAll(convert(m.elements));
        for (final v in m.sortedVoices) {
          copy.addVoice(Voice(number: v.number, elements: convert(v.elements)));
        }
        out.add(copy);
      } else {
        final copy = Measure(
          autoBeaming: m.autoBeaming,
          beamingMode: m.beamingMode,
          manualBeamGroups: m.manualBeamGroups,
          number: m.number,
          isImplicit: m.isImplicit,
          isIrregular: m.isIrregular,
        );
        copy.elements.addAll(convert(m.elements));
        out.add(copy);
      }
    }
    return out;
  }
}

// ---------------------------------------------------------------------------
// Chord diagrams
// ---------------------------------------------------------------------------

/// A barre in a [ChordShape]: one finger across [firstString]..[lastString] at
/// [fret]. Strings are indexed as in [ChordShape.frets] (0 = lowest string).
class ChordBarre {
  final int fret;
  final int firstString;
  final int lastString;
  final int? finger;

  const ChordBarre({
    required this.fret,
    required this.firstString,
    required this.lastString,
    this.finger,
  });

  @override
  bool operator ==(Object other) =>
      other is ChordBarre &&
      other.fret == fret &&
      other.firstString == firstString &&
      other.lastString == lastString &&
      other.finger == finger;

  @override
  int get hashCode => Object.hash(fret, firstString, lastString, finger);
}

/// A fretted chord shape, as a chord diagram shows it.
///
/// [frets] lists one entry per string from the LOWEST string to the highest,
/// the order a chord chart reads left to right: null is a muted string (x),
/// 0 an open string (o), n a fretted string. MusicXML `<frame>`.
///
/// ```dart
/// ChordShape.parse('x32010', name: 'C', fingers: 'x32010');
/// ChordShape.parse('133211', name: 'F', barres: [ChordBarre(fret: 1, firstString: 0, lastString: 5, finger: 1)]);
/// ```
class ChordShape {
  final String? name;
  final List<int?> frets;

  /// Finger per string (1-4, 0 or null for none), same order as [frets].
  final List<int?> fingers;
  final List<ChordBarre> barres;

  /// Fret shown at the top of the diagram; null picks it from [frets]
  /// (1 when every fretted note fits in the first frets).
  final int? baseFret;

  const ChordShape({
    this.name,
    required this.frets,
    this.fingers = const [],
    this.barres = const [],
    this.baseFret,
  });

  /// Parses a compact shape such as `x32010` (one character per string,
  /// lowest first) or, for frets above 9, a list separated by spaces or
  /// dashes: `x-10-12-12-12-10`. [fingers] uses the same format.
  factory ChordShape.parse(
    String frets, {
    String? name,
    String? fingers,
    List<ChordBarre> barres = const [],
    int? baseFret,
  }) {
    List<int?> read(String s) {
      final trimmed = s.trim();
      final parts = trimmed.contains(RegExp(r'[\s,\-]'))
          ? trimmed.split(RegExp(r'[\s,\-]+'))
          : trimmed.split('');
      return [
        for (final p in parts)
          if (p.isNotEmpty) int.tryParse(p),
      ];
    }

    return ChordShape(
      name: name,
      frets: read(frets),
      fingers: fingers == null ? const [] : read(fingers),
      barres: barres,
      baseFret: baseFret,
    );
  }

  int get stringCount => frets.length;

  /// The fret drawn on the top row of a diagram [fretCount] frets tall.
  int resolvedBaseFret({int fretCount = 4}) {
    if (baseFret != null) return baseFret!;
    final fretted = [
      for (final f in frets)
        if (f != null && f > 0) f,
      for (final b in barres) b.fret,
    ];
    if (fretted.isEmpty) return 1;
    final high = fretted.reduce((a, b) => a > b ? a : b);
    if (high <= fretCount) return 1;
    return fretted.reduce((a, b) => a < b ? a : b);
  }

  @override
  bool operator ==(Object other) {
    if (other is! ChordShape ||
        other.name != name ||
        other.baseFret != baseFret ||
        other.frets.length != frets.length ||
        other.fingers.length != fingers.length ||
        other.barres.length != barres.length) {
      return false;
    }
    for (var i = 0; i < frets.length; i++) {
      if (other.frets[i] != frets[i]) return false;
    }
    for (var i = 0; i < fingers.length; i++) {
      if (other.fingers[i] != fingers[i]) return false;
    }
    for (var i = 0; i < barres.length; i++) {
      if (other.barres[i] != barres[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    name,
    baseFret,
    Object.hashAll(frets),
    Object.hashAll(fingers),
    Object.hashAll(barres),
  );
}
