// lib/src/parsers/lilypond_syntax.dart
// Spellings shared by the LilyPond exporter and importer.
//
// Written from the LilyPond Notation Reference (the documented input
// language, lilypond.org/doc/v2.24/Documentation/notation) and from files
// LilyPond reads. No LilyPond source code was read, translated or ported.

import '../../core/core.dart';

/// The `\version` the exporter writes and the importer is written against.
const String lilyPondVersion = '2.24.0';

/// Exact rational arithmetic for durations and onsets, in whole notes.
///
/// Numerators and denominators stay below 2^40; past that the rhythm is
/// rejected with a [FormatException] rather than overflowing.
class LyFraction implements Comparable<LyFraction> {
  factory LyFraction(int numerator, [int denominator = 1]) {
    if (denominator == 0) {
      throw const FormatException('LilyPond: division by zero in a duration');
    }
    if (denominator < 0) {
      numerator = -numerator;
      denominator = -denominator;
    }
    final g = _gcd(numerator.abs(), denominator);
    final n = g == 0 ? 0 : numerator ~/ g;
    final d = g == 0 ? 1 : denominator ~/ g;
    if (n.abs() > _limit || d > _limit) {
      throw const FormatException(
        'LilyPond: a duration is too finely divided to compute exactly',
      );
    }
    return LyFraction._(n, d);
  }

  const LyFraction._(this.numerator, this.denominator);

  static const LyFraction zero = LyFraction._(0, 1);
  static const LyFraction one = LyFraction._(1, 1);
  static const int _limit = 1 << 40;

  final int numerator;
  final int denominator;

  static int _gcd(int a, int b) {
    while (b != 0) {
      final t = a % b;
      a = b;
      b = t;
    }
    return a;
  }

  LyFraction operator +(LyFraction o) => LyFraction(
    numerator * o.denominator + o.numerator * denominator,
    denominator * o.denominator,
  );
  LyFraction operator -(LyFraction o) => LyFraction(
    numerator * o.denominator - o.numerator * denominator,
    denominator * o.denominator,
  );
  LyFraction operator *(LyFraction o) =>
      LyFraction(numerator * o.numerator, denominator * o.denominator);
  LyFraction operator /(LyFraction o) =>
      LyFraction(numerator * o.denominator, denominator * o.numerator);

  bool operator <(LyFraction o) => compareTo(o) < 0;
  bool operator <=(LyFraction o) => compareTo(o) <= 0;
  bool operator >(LyFraction o) => compareTo(o) > 0;
  bool operator >=(LyFraction o) => compareTo(o) >= 0;

  bool get isZero => numerator == 0;
  bool get isNegative => numerator < 0;
  bool get isPositive => numerator > 0;

  /// Whether the denominator is a power of two.
  bool get isDyadic => denominator & (denominator - 1) == 0;

  double toDouble() => numerator / denominator;

  LyFraction min(LyFraction o) => this <= o ? this : o;
  LyFraction max(LyFraction o) => this >= o ? this : o;

  @override
  int compareTo(LyFraction o) =>
      (numerator * o.denominator).compareTo(o.numerator * denominator);

  @override
  bool operator ==(Object other) =>
      other is LyFraction &&
      other.numerator == numerator &&
      other.denominator == denominator;

  @override
  int get hashCode => Object.hash(numerator, denominator);

  @override
  String toString() =>
      denominator == 1 ? '$numerator' : '$numerator/$denominator';
}

// ------------------------------------------------------------- durations

/// The undotted length of [type] in whole notes.
LyFraction lyTypeValue(DurationType type) => switch (type) {
  DurationType.maxima => LyFraction(8),
  DurationType.long => LyFraction(4),
  DurationType.breve => LyFraction(2),
  DurationType.whole => LyFraction.one,
  DurationType.half => LyFraction(1, 2),
  DurationType.quarter => LyFraction(1, 4),
  DurationType.eighth => LyFraction(1, 8),
  DurationType.sixteenth => LyFraction(1, 16),
  DurationType.thirtySecond => LyFraction(1, 32),
  DurationType.sixtyFourth => LyFraction(1, 64),
  DurationType.oneHundredTwentyEighth => LyFraction(1, 128),
  DurationType.twoHundredFiftySixth => LyFraction(1, 256),
  DurationType.fiveHundredTwelfth => LyFraction(1, 512),
  DurationType.thousandTwentyFourth => LyFraction(1, 1024),
  DurationType.twoThousandFortyEighth => LyFraction(1, 2048),
};

/// Most augmentation dots read or written.
const int lyMaxDots = 8;

/// `2 - 1/2^dots`: the factor [dots] augmentation dots apply.
LyFraction lyDotFactor(int dots) {
  final d = dots.clamp(0, lyMaxDots);
  return LyFraction((1 << (d + 1)) - 1, 1 << d);
}

/// The length of [d] in whole notes, dots included.
LyFraction lyDurationValue(MusicDuration d) =>
    lyTypeValue(d.type) * lyDotFactor(d.dots);

/// The LilyPond spelling of [type]: `\breve`, `4`, ...
String lyTypeToken(DurationType type) => switch (type) {
  DurationType.maxima => '\\maxima',
  DurationType.long => '\\longa',
  DurationType.breve => '\\breve',
  _ => type.meiDurValue,
};

/// The LilyPond spelling of [d]: `4.`, `\breve`, ...
String lyDurationToken(MusicDuration d) =>
    '${lyTypeToken(d.type)}${'.' * d.dots.clamp(0, lyMaxDots)}';

/// The note value whose LilyPond number is [number] (1, 2, 4, ... 2048).
DurationType? lyTypeForNumber(int number) => switch (number) {
  1 => DurationType.whole,
  2 => DurationType.half,
  4 => DurationType.quarter,
  8 => DurationType.eighth,
  16 => DurationType.sixteenth,
  32 => DurationType.thirtySecond,
  64 => DurationType.sixtyFourth,
  128 => DurationType.oneHundredTwentyEighth,
  256 => DurationType.twoHundredFiftySixth,
  512 => DurationType.fiveHundredTwelfth,
  1024 => DurationType.thousandTwentyFourth,
  2048 => DurationType.twoThousandFortyEighth,
  _ => null,
};

/// The single note value, with up to four dots, that lasts [length], or
/// null when none does.
MusicDuration? lyDurationFor(LyFraction length) {
  for (final type in DurationType.values) {
    for (var dots = 0; dots <= 4; dots++) {
      if (lyTypeValue(type) * lyDotFactor(dots) == length) {
        return MusicDuration(type, dots: dots);
      }
    }
  }
  return null;
}

/// A LilyPond duration that lasts [length]: a single value when one does,
/// else `1*n/d`.
String lyLengthToken(LyFraction length) {
  final single = lyDurationFor(length);
  if (single != null) return lyDurationToken(single);
  return '1*${length.numerator}/${length.denominator}';
}

// --------------------------------------------------------------- pitches

const List<String> lySteps = ['C', 'D', 'E', 'F', 'G', 'A', 'B'];

/// The Dutch (default) note name of [step] altered by [alter] semitones, or
/// null for an alteration LilyPond has no name for.
String? lyPitchName(String step, double alter) {
  final s = step.toLowerCase();
  final suffix = switch (alter) {
    0 => '',
    1 => 'is',
    -1 => 'es',
    2 => 'isis',
    -2 => 'eses',
    0.5 => 'ih',
    -0.5 => 'eh',
    1.5 => 'isih',
    -1.5 => 'eseh',
    _ => null,
  };
  if (suffix == null) return null;
  // `es`, `as` are the short forms; the long `ees`, `aes` are equally valid
  // and keep every name regular.
  return '$s$suffix';
}

/// Octave marks after a note name: c is C3, c' is C4, c, is C2.
String lyOctaveMarks(int octave) {
  final shift = octave - 3;
  if (shift > 0) return "'" * shift;
  if (shift < 0) return ',' * -shift;
  return '';
}

/// The absolute LilyPond pitch of [p] (`cis''`), or null when its
/// alteration has no LilyPond name.
String? lyPitch(Pitch p) {
  final name = lyPitchName(p.step, p.alter);
  if (name == null) return null;
  return '$name${lyOctaveMarks(p.octave)}';
}

/// A parsed note name: diatonic step (0 = C) and alteration in semitones.
typedef LyNoteName = ({int step, double alter});

/// Note names for the languages `\language` selects, by name.
final Map<String, Map<String, LyNoteName>> lyNoteNameTables = {
  'nederlands': _nederlands(),
  'english': _english(),
  'deutsch': _deutsch(),
  'italiano': _italiano(),
  'francais': _italiano(french: true),
  'espanol': _espanol(),
  'español': _espanol(),
};

Map<String, LyNoteName> _nederlands() {
  final t = <String, LyNoteName>{};
  const suffixes = {
    '': 0.0,
    'is': 1.0,
    'es': -1.0,
    'isis': 2.0,
    'eses': -2.0,
    'ih': 0.5,
    'eh': -0.5,
    'isih': 1.5,
    'eseh': -1.5,
  };
  const letters = 'cdefgab';
  for (var i = 0; i < 7; i++) {
    final l = letters[i];
    suffixes.forEach((suffix, alter) {
      t['$l$suffix'] = (step: i, alter: alter);
    });
  }
  // Vowel contractions: es, as, eses, ases, eh, aeh...
  t['es'] = (step: 2, alter: -1);
  t['eses'] = (step: 2, alter: -2);
  t['as'] = (step: 5, alter: -1);
  t['ases'] = (step: 5, alter: -2);
  t['aeh'] = (step: 5, alter: -0.5);
  t['eeh'] = (step: 2, alter: -0.5);
  t['aeseh'] = (step: 5, alter: -1.5);
  t['eeseh'] = (step: 2, alter: -1.5);
  return t;
}

Map<String, LyNoteName> _english() {
  final t = <String, LyNoteName>{};
  const suffixes = {
    '': 0.0,
    's': 1.0,
    'f': -1.0,
    'ss': 2.0,
    'x': 2.0,
    'ff': -2.0,
    'qs': 0.5,
    'qf': -0.5,
    'tqs': 1.5,
    'tqf': -1.5,
    '-sharp': 1.0,
    '-flat': -1.0,
    '-sharpsharp': 2.0,
    '-flatflat': -2.0,
  };
  const letters = 'cdefgab';
  for (var i = 0; i < 7; i++) {
    final l = letters[i];
    suffixes.forEach((suffix, alter) {
      t['$l$suffix'] = (step: i, alter: alter);
    });
  }
  return t;
}

Map<String, LyNoteName> _deutsch() {
  final t = _nederlands();
  // H is B natural; b is B flat; heses the double flat.
  t.remove('bis');
  t.remove('bisis');
  t.remove('bes');
  t.remove('beses');
  t.remove('bih');
  t.remove('beh');
  t.remove('bisih');
  t.remove('beseh');
  t['b'] = (step: 6, alter: -1);
  t['h'] = (step: 6, alter: 0);
  t['his'] = (step: 6, alter: 1);
  t['hisis'] = (step: 6, alter: 2);
  t['hes'] = (step: 6, alter: -1);
  t['heses'] = (step: 6, alter: -2);
  t['hih'] = (step: 6, alter: 0.5);
  t['heh'] = (step: 6, alter: -0.5);
  return t;
}

Map<String, LyNoteName> _italiano({bool french = false}) {
  final t = <String, LyNoteName>{};
  final names = french
      ? ['do', 're', 'mi', 'fa', 'sol', 'la', 'si']
      : ['do', 're', 'mi', 'fa', 'sol', 'la', 'si'];
  final suffixes = french
      ? {
          '': 0.0,
          'd': 1.0,
          'b': -1.0,
          'dd': 2.0,
          'x': 2.0,
          'bb': -2.0,
          'sd': 0.5,
          'sb': -0.5,
          'dsd': 1.5,
          'bsb': -1.5,
        }
      : {
          '': 0.0,
          'd': 1.0,
          'b': -1.0,
          'dd': 2.0,
          'bb': -2.0,
          'sd': 0.5,
          'sb': -0.5,
          'dsd': 1.5,
          'bsb': -1.5,
        };
  for (var i = 0; i < 7; i++) {
    suffixes.forEach((suffix, alter) {
      t['${names[i]}$suffix'] = (step: i, alter: alter);
    });
  }
  if (french) t['ré'] = (step: 1, alter: 0);
  return t;
}

Map<String, LyNoteName> _espanol() {
  final t = <String, LyNoteName>{};
  const names = ['do', 're', 'mi', 'fa', 'sol', 'la', 'si'];
  const suffixes = {
    '': 0.0,
    's': 1.0,
    'b': -1.0,
    'ss': 2.0,
    'x': 2.0,
    'bb': -2.0,
    'cs': 0.5,
    'cb': -0.5,
    'tcs': 1.5,
    'tcb': -1.5,
  };
  for (var i = 0; i < 7; i++) {
    suffixes.forEach((suffix, alter) {
      t['${names[i]}$suffix'] = (step: i, alter: alter);
    });
  }
  return t;
}

/// The model accidental for an alteration written with `!` (forced).
AccidentalType? lyAccidentalFor(double alter) => switch (alter) {
  0 => AccidentalType.natural,
  1 => AccidentalType.sharp,
  -1 => AccidentalType.flat,
  2 => AccidentalType.doubleSharp,
  -2 => AccidentalType.doubleFlat,
  0.5 => AccidentalType.quarterToneSharp,
  -0.5 => AccidentalType.quarterToneFlat,
  1.5 => AccidentalType.threeQuarterToneSharp,
  -1.5 => AccidentalType.threeQuarterToneFlat,
  _ => null,
};

// ------------------------------------------------------------------ clefs

/// The `\clef` name for [type].
String lyClefName(ClefType type) => switch (type) {
  ClefType.treble => 'treble',
  ClefType.treble8va => 'treble^8',
  ClefType.treble8vb => 'treble_8',
  ClefType.treble15ma => 'treble^15',
  ClefType.treble15mb => 'treble_15',
  ClefType.bass => 'bass',
  ClefType.bassThirdLine => 'varbaritone',
  ClefType.bass8va => 'bass^8',
  ClefType.bass8vb => 'bass_8',
  ClefType.bass15ma => 'bass^15',
  ClefType.bass15mb => 'bass_15',
  ClefType.soprano => 'soprano',
  ClefType.mezzoSoprano => 'mezzosoprano',
  ClefType.alto => 'alto',
  ClefType.tenor => 'tenor',
  ClefType.baritone => 'baritone',
  ClefType.c8vb => 'alto_8',
  ClefType.percussion => 'percussion',
  ClefType.percussion2 => 'percussion',
  ClefType.tab6 => 'moderntab',
  ClefType.tab4 => 'moderntab',
};

/// The clef a `\clef` name stands for, or null for one the model has no
/// type for. [strings] picks the tablature clef.
ClefType? lyClefType(String name, {int strings = 6}) {
  var base = name.trim();
  var shift = '';
  final m = RegExp(r'^(.*?)([_^])\(?(8|15)\)?$').firstMatch(base);
  if (m != null) {
    base = m.group(1)!;
    shift = '${m.group(2)}${m.group(3)}';
  }
  final kind = switch (base) {
    'treble' || 'violin' || 'G' || 'G2' || 'french' => 'treble',
    'bass' || 'F' || 'F4' => 'bass',
    'varbaritone' || 'F3' => 'varbaritone',
    'alto' || 'C' || 'C3' => 'alto',
    'tenor' || 'C4' => 'tenor',
    'soprano' || 'C1' => 'soprano',
    'mezzosoprano' || 'C2' => 'mezzosoprano',
    'baritone' || 'C5' => 'baritone',
    'percussion' || 'varpercussion' => 'percussion',
    'tab' || 'moderntab' => 'tab',
    // Only in %{notemus:...%} comments: the string count of the model.
    'tab6' => 'tab6',
    'tab4' => 'tab4',
    'subbass' => 'bass',
    'GG' => 'treble',
    'tenorG' => 'treble',
    _ => null,
  };
  if (base == 'GG' || base == 'tenorG') shift = '_8';
  if (kind == null) return null;
  switch (kind) {
    case 'treble':
      return switch (shift) {
        '^8' => ClefType.treble8va,
        '_8' => ClefType.treble8vb,
        '^15' => ClefType.treble15ma,
        '_15' => ClefType.treble15mb,
        _ => ClefType.treble,
      };
    case 'bass':
      return switch (shift) {
        '^8' => ClefType.bass8va,
        '_8' => ClefType.bass8vb,
        '^15' => ClefType.bass15ma,
        '_15' => ClefType.bass15mb,
        _ => ClefType.bass,
      };
    case 'alto':
      return shift == '_8' ? ClefType.c8vb : ClefType.alto;
    case 'varbaritone':
      return ClefType.bassThirdLine;
    case 'tenor':
      return ClefType.tenor;
    case 'soprano':
      return ClefType.soprano;
    case 'mezzosoprano':
      return ClefType.mezzoSoprano;
    case 'baritone':
      return ClefType.baritone;
    case 'percussion':
      return ClefType.percussion;
    case 'tab':
      return strings <= 4 ? ClefType.tab4 : ClefType.tab6;
    case 'tab6':
      return ClefType.tab6;
    case 'tab4':
      return ClefType.tab4;
  }
  return null;
}

// ---------------------------------------------------------------- scripts

/// Articulations and their LilyPond scripts. The shorthand is written
/// where LilyPond has one.
const Map<ArticulationType, String> lyArticulationScripts = {
  ArticulationType.staccato: '-.',
  ArticulationType.staccatissimo: '-!',
  ArticulationType.accent: '->',
  ArticulationType.strongAccent: '-^',
  ArticulationType.tenuto: '--',
  ArticulationType.marcato: '\\marcato',
  ArticulationType.portato: '-_',
  ArticulationType.upBow: '\\upbow',
  ArticulationType.downBow: '\\downbow',
  ArticulationType.harmonics: '\\flageolet',
  ArticulationType.snap: '\\snappizzicato',
  ArticulationType.thumb: '\\thumb',
  ArticulationType.stopped: '-+',
  ArticulationType.open: '\\open',
  ArticulationType.halfStopped: '\\halfopen',
};

/// Script names (`\staccato`, or the shorthand's name) to articulations.
const Map<String, ArticulationType> lyArticulationNames = {
  'staccato': ArticulationType.staccato,
  'staccatissimo': ArticulationType.staccatissimo,
  'accent': ArticulationType.accent,
  'marcato': ArticulationType.marcato,
  'tenuto': ArticulationType.tenuto,
  'portato': ArticulationType.portato,
  'upbow': ArticulationType.upBow,
  'downbow': ArticulationType.downBow,
  'flageolet': ArticulationType.harmonics,
  'snappizzicato': ArticulationType.snap,
  'thumb': ArticulationType.thumb,
  'stopped': ArticulationType.stopped,
  'open': ArticulationType.open,
  'halfopen': ArticulationType.halfStopped,
};

/// The articulation a shorthand script character stands for (`-.`).
ArticulationType? lyShorthandArticulation(String c) => switch (c) {
  '.' => ArticulationType.staccato,
  '!' => ArticulationType.staccatissimo,
  '>' => ArticulationType.accent,
  '^' => ArticulationType.strongAccent,
  '-' => ArticulationType.tenuto,
  '_' => ArticulationType.portato,
  '+' => ArticulationType.stopped,
  _ => null,
};

/// Ornaments and their LilyPond scripts.
const Map<OrnamentType, String> lyOrnamentScripts = {
  OrnamentType.trill: 'trill',
  OrnamentType.mordent: 'mordent',
  OrnamentType.invertedMordent: 'prall',
  OrnamentType.shortTrill: 'prallprall',
  OrnamentType.pralltriller: 'prallmordent',
  OrnamentType.turn: 'turn',
  OrnamentType.turnInverted: 'reverseturn',
  OrnamentType.invertedTurn: 'reverseturn',
  OrnamentType.turnSlash: 'slashturn',
  OrnamentType.haydn: 'haydnturn',
  OrnamentType.mordentUpperPrefix: 'upmordent',
  OrnamentType.mordentLowerPrefix: 'downmordent',
  OrnamentType.mordentWithUpperPrefix: 'upprall',
  OrnamentType.fermata: 'fermata',
  OrnamentType.fermataBelow: 'fermata',
  OrnamentType.fermataBelowInverted: 'fermata',
  OrnamentType.arpeggio: 'arpeggio',
  OrnamentType.glissando: 'glissando',
};

/// Script names to ornaments.
const Map<String, OrnamentType> lyOrnamentNames = {
  'trill': OrnamentType.trill,
  'mordent': OrnamentType.mordent,
  'prall': OrnamentType.invertedMordent,
  'prallprall': OrnamentType.shortTrill,
  'prallmordent': OrnamentType.pralltriller,
  'turn': OrnamentType.turn,
  'reverseturn': OrnamentType.turnInverted,
  'slashturn': OrnamentType.turnSlash,
  'haydnturn': OrnamentType.haydn,
  'upmordent': OrnamentType.mordentUpperPrefix,
  'downmordent': OrnamentType.mordentLowerPrefix,
  'upprall': OrnamentType.mordentWithUpperPrefix,
  'fermata': OrnamentType.fermata,
  'shortfermata': OrnamentType.fermata,
  'longfermata': OrnamentType.fermata,
  'verylongfermata': OrnamentType.fermata,
  'arpeggio': OrnamentType.arpeggio,
  'glissando': OrnamentType.glissando,
};

// --------------------------------------------------------------- dynamics

/// Absolute dynamics and their LilyPond commands (without the backslash).
const Map<DynamicType, String> lyDynamicNames = {
  DynamicType.pianississimo: 'ppp',
  DynamicType.pianissimo: 'pp',
  DynamicType.piano: 'p',
  DynamicType.mezzoPiano: 'mp',
  DynamicType.mezzoForte: 'mf',
  DynamicType.forte: 'f',
  DynamicType.fortissimo: 'ff',
  DynamicType.fortississimo: 'fff',
  DynamicType.ppp: 'ppp',
  DynamicType.pp: 'pp',
  DynamicType.p: 'p',
  DynamicType.mp: 'mp',
  DynamicType.mf: 'mf',
  DynamicType.f: 'f',
  DynamicType.ff: 'ff',
  DynamicType.fff: 'fff',
  DynamicType.pppp: 'pppp',
  DynamicType.ppppp: 'ppppp',
  DynamicType.ffff: 'ffff',
  DynamicType.fffff: 'fffff',
  DynamicType.sforzando: 'sf',
  DynamicType.sforzandoFF: 'sff',
  DynamicType.sforzandoPiano: 'sfp',
  DynamicType.rinforzando: 'rfz',
  DynamicType.fortePiano: 'fp',
  DynamicType.niente: 'n',
};

/// LilyPond dynamic commands to the model. The importer reads the plain
/// names (`p`, `ff`), which is what the MusicXML importer makes too.
const Map<String, DynamicType> lyDynamicTypes = {
  'ppppp': DynamicType.ppppp,
  'pppp': DynamicType.pppp,
  'ppp': DynamicType.ppp,
  'pp': DynamicType.pp,
  'p': DynamicType.p,
  'mp': DynamicType.mp,
  'mf': DynamicType.mf,
  'f': DynamicType.f,
  'ff': DynamicType.ff,
  'fff': DynamicType.fff,
  'ffff': DynamicType.ffff,
  'fffff': DynamicType.fffff,
  'sf': DynamicType.sforzando,
  'sff': DynamicType.sforzandoFF,
  'sfp': DynamicType.sforzandoPiano,
  'sfpp': DynamicType.sforzandoPianissimo,
  'rfz': DynamicType.rinforzando,
  'fp': DynamicType.fortePiano,
  'n': DynamicType.niente,
};

/// Dynamic texts LilyPond has a command for but the model has no type:
/// they come back as custom dynamics with this text.
const Set<String> lyCustomDynamicCommands = {'sfz', 'rf', 'spp', 'sp', 'fz'};

// --------------------------------------------------------------- barlines

/// The `\bar` string for [type].
String lyBarString(BarlineType type) => switch (type) {
  BarlineType.single => '|',
  BarlineType.double || BarlineType.lightLight => '||',
  BarlineType.final_ || BarlineType.lightHeavy => '|.',
  BarlineType.heavyLight => '.|',
  BarlineType.heavy => '.',
  BarlineType.heavyHeavy => '..',
  BarlineType.dashed => '!',
  BarlineType.tick => "'",
  BarlineType.short_ => ',',
  BarlineType.none => '',
  BarlineType.repeatForward => '.|:',
  BarlineType.repeatBackward => ':|.',
  BarlineType.repeatBoth => ':..:',
};

/// The barline a `\bar` string stands for. Strings the model has no type
/// for read as the nearest one.
BarlineType? lyBarlineType(String bar) => switch (bar) {
  '|' => BarlineType.single,
  '||' => BarlineType.double,
  '|.' => BarlineType.final_,
  '.|' => BarlineType.heavyLight,
  '.' => BarlineType.heavy,
  '..' => BarlineType.heavyHeavy,
  '!' => BarlineType.dashed,
  ';' => BarlineType.dashed,
  "'" => BarlineType.tick,
  ',' => BarlineType.short_,
  '' => BarlineType.none,
  '.|:' || '[|:' || '.|:-||' || '.|:-|' || '|:' => BarlineType.repeatForward,
  ':|.' || ':|]' || ':|' => BarlineType.repeatBackward,
  ':..:' ||
  ':|.|:' ||
  ':|.:' ||
  ':.|.:' ||
  ':|][|:' ||
  '[|:|]' => BarlineType.repeatBoth,
  '|.|' => BarlineType.double,
  _ => null,
};

// ------------------------------------------------------------------- keys

const List<String> _majorTonics = [
  'C',
  'G',
  'D',
  'A',
  'E',
  'B',
  'F#',
  'C#',
  'G#',
  'D#',
  'A#',
  'E#',
  'B#',
  'F##',
  'C##',
];
const List<String> _flatTonics = [
  'C',
  'F',
  'Bb',
  'Eb',
  'Ab',
  'Db',
  'Gb',
  'Cb',
  'Fb',
  'Bbb',
  'Ebb',
  'Abb',
  'Dbb',
  'Gbb',
  'Cbb',
];

/// Major key tonic for [fifths] (negative: flats), as step and alter.
({String step, double alter}) lyMajorTonic(int fifths) {
  final f = fifths.clamp(-14, 14);
  final name = f >= 0 ? _majorTonics[f] : _flatTonics[-f];
  final alter = name
      .substring(1)
      .split('')
      .fold<double>(0, (a, c) => a + (c == '#' ? 1 : -1));
  return (step: name[0], alter: alter);
}

/// How far each mode's tonic sits from the major tonic of its signature,
/// in fifths.
const Map<KeyMode, int> lyModeFifths = {
  KeyMode.major: 0,
  KeyMode.minor: 3,
  KeyMode.aeolian: 3,
  KeyMode.dorian: 2,
  KeyMode.phrygian: 4,
  KeyMode.lydian: -1,
  KeyMode.mixolydian: 1,
  KeyMode.locrian: 5,
};

/// The `\key` mode command for [mode]. A key with no mode is written
/// `\major`; an explicit major key `\ionian`, so the two read back apart.
String lyModeCommand(KeyMode? mode) => switch (mode) {
  KeyMode.major => 'ionian',
  KeyMode.minor => 'minor',
  KeyMode.aeolian => 'aeolian',
  KeyMode.dorian => 'dorian',
  KeyMode.phrygian => 'phrygian',
  KeyMode.lydian => 'lydian',
  KeyMode.mixolydian => 'mixolydian',
  KeyMode.locrian => 'locrian',
  _ => 'major',
};

/// The mode a `\key` mode command stands for. `\major` reads as no mode, as
/// a MusicXML key without `<mode>` does.
KeyMode? lyModeFor(String command) => switch (command) {
  'major' => null,
  'ionian' => KeyMode.major,
  'minor' => KeyMode.minor,
  'aeolian' => KeyMode.aeolian,
  'dorian' => KeyMode.dorian,
  'phrygian' => KeyMode.phrygian,
  'lydian' => KeyMode.lydian,
  'mixolydian' => KeyMode.mixolydian,
  'locrian' => KeyMode.locrian,
  _ => null,
};

/// Fifths of the major key whose tonic is [step] altered by [alter].
int lyFifthsOfMajor(int step, double alter) {
  // C G D A E B F#: the fifths of the natural steps.
  const naturalFifths = [0, 2, 4, -1, 1, 3, 5];
  return naturalFifths[step] + 7 * alter.round();
}

// ---------------------------------------------------------------- strings

/// A LilyPond string literal for [text].
String lyString(String text) {
  final out = StringBuffer('"');
  for (final rune in text.runes) {
    switch (rune) {
      case 0x22:
        out.write(r'\"');
      case 0x5C:
        out.write(r'\\');
      case 0x0A:
      case 0x0D:
      case 0x09:
        out.write(' ');
      default:
        if (rune < 0x20) continue;
        out.writeCharCode(rune);
    }
  }
  out.write('"');
  return out.toString();
}

/// Letters for a 0-based index, for identifiers (LilyPond variable names
/// hold letters only): A, B, ... Z, AA, AB, ...
String lyLetters(int index) {
  var n = index;
  final out = StringBuffer();
  do {
    out.write(String.fromCharCode(0x41 + n % 26));
    n = n ~/ 26 - 1;
  } while (n >= 0);
  return out.toString().split('').reversed.join();
}

/// The opening of the comments that carry what LilyPond has no syntax for
/// (`%{notemus:implicit%}`). LilyPond reads them as comments.
const String lyMagicPrefix = '%{notemus:';
const String lyMagicSuffix = '%}';

/// The tremolo subdivision for [strokes] strokes on a note of [type].
int lyTremoloNumber(int strokes, DurationType type) {
  final flags = switch (type) {
    DurationType.eighth => 1,
    DurationType.sixteenth => 2,
    DurationType.thirtySecond => 3,
    DurationType.sixtyFourth => 4,
    DurationType.oneHundredTwentyEighth => 5,
    _ => 0,
  };
  return 1 << (strokes + 2 + flags).clamp(3, 11);
}

/// Strokes drawn for a `:n` tremolo on a note of [type].
int lyTremoloStrokes(int number, DurationType type) {
  var log = 0;
  while ((1 << (log + 1)) <= number && log < 12) {
    log++;
  }
  final flags = switch (type) {
    DurationType.eighth => 1,
    DurationType.sixteenth => 2,
    DurationType.thirtySecond => 3,
    DurationType.sixtyFourth => 4,
    DurationType.oneHundredTwentyEighth => 5,
    _ => 0,
  };
  final strokes = log - 2 - flags;
  return strokes < 1 ? 1 : strokes;
}

// ------------------------------------------------------------ chord names

/// A chord symbol as `\chordmode` writes it: root (`fis`), modifiers after
/// the colon (`m7.5-`), bass after the slash.
typedef LyChordSpec = ({String root, String modifiers, String? bass});

const Map<String, String> _chordSuffixes = {
  '': '',
  'm': 'm',
  'min': 'm',
  '-': 'm',
  '7': '7',
  'maj7': 'maj7',
  'M7': 'maj7',
  'Δ': 'maj7',
  'm7': 'm7',
  'min7': 'm7',
  'dim': 'dim',
  '°': 'dim',
  'dim7': 'dim7',
  '°7': 'dim7',
  'aug': 'aug',
  '+': 'aug',
  'sus4': 'sus4',
  'sus': 'sus4',
  'sus2': 'sus2',
  '6': '6',
  'm6': 'm6',
  '9': '9',
  'maj9': 'maj9',
  'm9': 'm9',
  '11': '11',
  'm11': 'm11',
  '13': '13',
  'm7b5': 'm7.5-',
  'ø': 'm7.5-',
  'ø7': 'm7.5-',
  '7b9': '7.9-',
  '7#9': '7.9+',
  '7b5': '7.5-',
  '7#5': '7.5+',
  'aug7': 'aug7',
  '7sus4': '7sus4',
  'add9': '5.9',
  'mmaj7': 'm7+',
  '5': '1.5',
};

/// The `\chordmode` spelling of each modifier the exporter writes, and the
/// symbol suffix it reads back as.
const Map<String, String> _modifierSymbols = {
  '': '',
  'm': 'm',
  '7': '7',
  'maj7': 'maj7',
  'm7': 'm7',
  'dim': 'dim',
  'dim7': 'dim7',
  'aug': 'aug',
  'sus4': 'sus4',
  'sus2': 'sus2',
  '6': '6',
  'm6': 'm6',
  '9': '9',
  'maj9': 'maj9',
  'm9': 'm9',
  '11': '11',
  'm11': 'm11',
  '13': '13',
  'm7.5-': 'm7b5',
  '7.9-': '7b9',
  '7.9+': '7#9',
  '7.5-': '7b5',
  '7.5+': '7#5',
  'aug7': 'aug7',
  '7sus4': '7sus4',
  '5.9': 'add9',
  'm7+': 'mmaj7',
  '1.5': '5',
};

/// Parses a chord symbol (`F#m7/C#`) into `\chordmode` parts, or null.
LyChordSpec? lyChordFromSymbol(String symbol) {
  final m = RegExp(
    r'^([A-G])(##|bb|#|b|♯|♭)?(.*?)(?:/([A-G])(#|b|♯|♭)?)?$',
  ).firstMatch(symbol.trim());
  if (m == null) return null;
  final suffix = _chordSuffixes[m.group(3)!];
  if (suffix == null) return null;
  String name(String letter, String? acc) {
    final alter = switch (acc) {
      '#' || '♯' => 1.0,
      '##' => 2.0,
      'b' || '♭' => -1.0,
      'bb' => -2.0,
      _ => 0.0,
    };
    return lyPitchName(letter, alter)!;
  }

  return (
    root: name(m.group(1)!, m.group(2)),
    modifiers: suffix,
    bass: m.group(4) == null ? null : name(m.group(4)!, m.group(5)),
  );
}

/// The chord symbol the importer makes of `\chordmode` parts.
String lySymbolFromChord(String root, String modifiers, String? bass) {
  String letter(String pitch) {
    final step = pitch[0].toUpperCase();
    final rest = pitch.substring(1);
    final acc = switch (rest) {
      'is' => '#',
      'isis' => '##',
      'es' || 's' => 'b',
      'eses' || 'ses' => 'bb',
      _ => '',
    };
    return '$step$acc';
  }

  final suffix = _modifierSymbols[modifiers] ?? modifiers;
  return '${letter(root)}$suffix${bass == null ? '' : '/${letter(bass)}'}';
}
