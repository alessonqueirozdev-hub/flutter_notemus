// lib/src/parsers/guitarpro/gp_song.dart
//
// The format-neutral reading of a Guitar Pro file.
//
// The binary GP3/GP4/GP5 reader and the GPIF reader (GP6 `.gpx`, GP7/8 `.gp`)
// both fill these classes, and one mapper (gp_to_score.dart) turns them into
// the notemus model. Keeping the two readers on one intermediate shape is what
// makes "the same song saved as .gp5 and as .gp imports to the same Score" a
// property of one mapper instead of two that have to agree.
//
// Nothing here is exported from the package.

/// Which file the song was read from.
enum GpFileKind { gp3, gp4, gp5, gpx, gp }

/// A whole song: header, master bars (shared by every track) and tracks.
class GpSong {
  GpFileKind kind = GpFileKind.gp5;

  /// The version string of a binary file (`FICHIER GUITAR PRO v5.10`), or the
  /// GPIF `<GPVersion>`.
  String version = '';

  String title = '';
  String subtitle = '';
  String artist = '';
  String album = '';

  /// Lyricist (GP5 "words", GP3/GP4 "author" is the composer instead).
  String words = '';

  /// Composer (GP5 "music"; GP3/GP4 "author").
  String music = '';
  String copyright = '';
  String tabber = '';
  String instructions = '';
  final List<String> notices = [];

  /// Initial tempo in quarter notes per minute.
  int tempo = 120;

  /// Initial tempo text (GP5 "Moderate"), when the file shows one.
  String? tempoName;

  /// Index (0-based) of the track the [lyrics] belong to, or -1.
  int lyricsTrack = -1;

  /// Up to five lyric lines, each starting at a bar.
  final List<GpLyricLine> lyrics = [];

  final List<GpMasterBar> masterBars = [];
  final List<GpTrack> tracks = [];
}

/// One line of track lyrics: [text] dispatched over the beats from
/// [startBar] (0-based) on.
class GpLyricLine {
  GpLyricLine(this.startBar, this.text);
  final int startBar;
  final String text;
}

/// A tempo change inside a bar. [offset] is in whole notes from the start of
/// the bar (0.25 = the second quarter).
class GpTempoChange {
  GpTempoChange(this.offset, this.bpm, {this.text});
  final double offset;
  final int bpm;
  final String? text;
}

/// What every track shares at one bar: meter, key, repeats, markers.
class GpMasterBar {
  int numerator = 4;
  int denominator = 4;

  /// Key in fifths (-7..7) and mode, in force from this bar on.
  int keyFifths = 0;
  bool keyMinor = false;

  bool repeatStart = false;

  /// Times the repeated section is played, 0 when this bar does not close a
  /// repeat.
  int repeatCount = 0;

  /// Alternate endings this bar belongs to, bit 0 = ending 1.
  int alternateEndings = 0;

  /// Section / marker text.
  String? marker;

  /// GPIF section letter (`A`, `B`...).
  String? markerLetter;

  bool doubleBar = false;

  /// The first bar of an anacrusis (a pickup shorter than the meter).
  bool anacrusis = false;

  /// Musical directions placed at the start of the bar: `Segno`, `Coda`,
  /// `DoubleCoda`, `SegnoSegno`, `Fine` (GPIF `<Target>` names).
  final List<String> directionTargets = [];

  /// Jumps placed at the end of the bar: `DaCapo`, `DaSegnoAlCoda`...
  /// (GPIF `<Jump>` names).
  final List<String> directionJumps = [];

  final List<GpTempoChange> tempoChanges = [];
}

/// One instrument.
class GpTrack {
  String name = '';
  String? shortName;

  /// Open-string MIDI pitches, string 1 (the highest) first.
  List<int> tuning = const [64, 59, 55, 50, 45, 40];

  /// Name of the tuning (GPIF `<Name>` of the tuning property).
  String? tuningName;

  int capo = 0;
  int fretCount = 24;
  int port = 0;

  /// 0-based MIDI channel.
  int channel = 0;

  /// General MIDI program (0-based).
  int program = 25;

  /// RGB colour, 0xRRGGBB.
  int? color;

  bool percussion = false;

  /// One bar per master bar.
  final List<GpBar> bars = [];
}

/// One track at one master bar.
class GpBar {
  /// Up to four voices (two in GP5, one in GP3/GP4).
  final List<GpVoice> voices = [];

  /// GPIF clef name (`G2`, `F4`, `C3`, `C4`, `Neutral`), when the file has
  /// one.
  String? clef;
}

class GpVoice {
  final List<GpBeat> beats = [];
}

/// The dynamics Guitar Pro knows, softest first. Binary files store
/// 1 (ppp) .. 8 (fff); GPIF stores the names.
const List<String> gpDynamicNames = [
  'PPP',
  'PP',
  'P',
  'MP',
  'MF',
  'F',
  'FF',
  'FFF',
];

/// The default dynamic of a note that declares none: f.
const int gpDefaultDynamic = 6;

/// A beat: one rhythmic event of a voice, a rest or a set of notes.
class GpBeat {
  /// Note value: 1 whole, 2 half, 4 quarter ... 128.
  int duration = 4;
  int dots = 0;

  /// Tuplet ratio: [tupletNum] notes in the time of [tupletDen] (1:1 = none).
  int tupletNum = 1;
  int tupletDen = 1;

  /// An empty beat: occupies time, draws nothing (GP3-5 "empty" status).
  bool empty = false;

  final List<GpNote> notes = [];

  /// Free text above the beat.
  String? text;

  GpChord? chord;

  /// Grace beat (GPIF `<GraceNotes>`): played before (or on) the next beat.
  bool grace = false;
  bool graceOnBeat = false;

  /// Tremolo picking: 1 = eighth, 2 = sixteenth, 3 = thirty-second strokes.
  int tremoloPicking = 0;

  bool tap = false;
  bool slap = false;
  bool pop = false;

  /// Pick stroke: 1 = up, 2 = down.
  int pickStroke = 0;

  /// Beat dynamic (1..8), used by GPIF; binary files keep it per note.
  int? dynamic;

  /// GPIF beat lyrics, one entry per line (null or empty = none).
  List<String?> lyrics = const [];

  /// Tempo set by this beat (binary mix-table change).
  int? tempo;
  String? tempoText;

  bool get isRest => !empty && notes.isEmpty;
}

/// A chord diagram: name and frets, string 1 first.
class GpChord {
  GpChord({required this.name, List<int?>? frets, this.firstFret})
    : frets = frets ?? const [];

  final String name;

  /// Fret per string, string 1 (highest) first; null = not played, 0 = open.
  final List<int?> frets;

  final int? firstFret;
}

/// The harmonic kinds of Guitar Pro.
enum GpHarmonic { natural, artificial, tapped, pinch, semi, feedback }

/// A grace note attached to a note (binary GP3-5): played on the same string
/// just before it.
class GpGrace {
  GpGrace({
    required this.fret,
    required this.dynamic,
    required this.duration,
    required this.transition,
    this.dead = false,
    this.onBeat = false,
  });

  final int fret;
  final int dynamic;

  /// Note value of the grace: 16, 32 or 64.
  final int duration;

  /// 0 none, 1 slide, 2 bend, 3 hammer.
  final int transition;
  final bool dead;
  final bool onBeat;
}

/// A bend, reduced to what the model keeps.
class GpBend {
  GpBend({required this.semitones, this.release = false, this.preBend = false});
  final double semitones;
  final bool release;
  final bool preBend;
}

/// A spelled pitch as GPIF writes it (`<Step>`, `<Accidental>`).
class GpSpelling {
  GpSpelling(this.step, this.alter);
  final String step;
  final int alter;
}

class GpNote {
  /// String 1 = the highest.
  int string = 1;
  int fret = 0;

  /// Dynamic 1 (ppp) .. 8 (fff).
  int dynamic = gpDefaultDynamic;

  /// This note continues the previous note on its string.
  bool tieDestination = false;

  /// GPIF also marks the start of a tie.
  bool tieOrigin = false;

  bool dead = false;
  bool ghost = false;
  bool accent = false;
  bool heavyAccent = false;
  bool staccato = false;
  bool tenuto = false;
  bool letRing = false;
  bool palmMute = false;
  bool vibrato = false;

  /// Hammer-on / pull-off from this note to the next on the string.
  bool hammer = false;
  bool tap = false;

  /// Slide bit mask: 1 shift, 2 legato, 4 out downwards, 8 out upwards,
  /// 16 in from below, 32 in from above.
  int slide = 0;

  GpHarmonic? harmonic;
  GpBend? bend;

  /// Trill to this fret.
  int? trillFret;

  /// Tremolo picking (binary files keep it per note), as in [GpBeat].
  int tremoloPicking = 0;

  GpGrace? grace;

  /// Swap the spelling to the other enharmonic (GP5).
  bool swapAccidentals = false;

  /// Spelling the file gives (GPIF), used when it names the same pitch.
  GpSpelling? spelling;

  /// MIDI pitch the file gives (GPIF percussion / pitched notes without a
  /// string).
  int? midi;
}
