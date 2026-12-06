// lib/src/parsers/musescore_format.dart
//
// The vocabulary of the MuseScore file format (`.mscx`), shared by the
// importer (`musescore_import_support.dart`) and the exporter
// (`musescore_exporter.dart`).
//
// Everything here was taken from MuseScore files as they are written: the XML
// is self-describing, and the tables below list the element and subtype names
// that MuseScore 2, 3 and 4 put in the files they save (observed on the
// OpenScore Lieder corpus, which ships every song as a 2.x/3.x `.mscx` and a
// 4.x `.mscz`). No MuseScore source code was read, translated or ported.

import '../../core/core.dart';

/// MuseScore's `<durationType>` names, by [DurationType].
///
/// MuseScore has no maxima and nothing shorter than a 1024th.
const Map<DurationType, String> museScoreDurationNames = {
  DurationType.long: 'long',
  DurationType.breve: 'breve',
  DurationType.whole: 'whole',
  DurationType.half: 'half',
  DurationType.quarter: 'quarter',
  DurationType.eighth: 'eighth',
  DurationType.sixteenth: '16th',
  DurationType.thirtySecond: '32nd',
  DurationType.sixtyFourth: '64th',
  DurationType.oneHundredTwentyEighth: '128th',
  DurationType.twoHundredFiftySixth: '256th',
  DurationType.fiveHundredTwelfth: '512th',
  DurationType.thousandTwentyFourth: '1024th',
};

/// The [DurationType] of a MuseScore `<durationType>` (or `<baseNote>`)
/// name, or null for `measure` and unknown names.
DurationType? museScoreDurationType(String? name) {
  final token = name?.trim();
  if (token == null) return null;
  for (final entry in museScoreDurationNames.entries) {
    if (entry.value == token) return entry.key;
  }
  return null;
}

/// MuseScore clef names (`<concertClefType>`, `<defaultClef>`,
/// `<Instrument><clef>`), by [ClefType].
const Map<ClefType, String> museScoreClefNames = {
  ClefType.treble: 'G',
  ClefType.treble8va: 'G8va',
  ClefType.treble8vb: 'G8vb',
  ClefType.treble15ma: 'G15ma',
  ClefType.treble15mb: 'G15mb',
  ClefType.bass: 'F',
  ClefType.bassThirdLine: 'F_B',
  ClefType.bass8va: 'F8va',
  ClefType.bass8vb: 'F8vb',
  ClefType.bass15ma: 'F15ma',
  ClefType.bass15mb: 'F15mb',
  ClefType.soprano: 'C1',
  ClefType.mezzoSoprano: 'C2',
  ClefType.alto: 'C3',
  ClefType.tenor: 'C4',
  ClefType.baritone: 'C5',
  ClefType.c8vb: 'C4_8vb',
  ClefType.percussion: 'PERC',
  ClefType.percussion2: 'PERC2',
  ClefType.tab6: 'TAB',
  ClefType.tab4: 'TAB4',
};

/// The [ClefType] of a MuseScore clef name, or null when there is none.
///
/// Variants the model draws the same way fold onto it: the bracketed and
/// "o" forms of the tenor G clef, the serif tablature clefs, the 19th-century
/// C clef. MuseScore 2 also wrote the clef as a number; those numbers are not
/// read.
ClefType? museScoreClefType(String? name) {
  final token = name?.trim();
  if (token == null || token.isEmpty) return null;
  for (final entry in museScoreClefNames.entries) {
    if (entry.value == token) return entry.key;
  }
  return switch (token) {
    'G8vb_o' || 'G8vb_bracket' || 'G8vb_tab' => ClefType.treble8vb,
    // G on the first line (the French violin clef) has no type of its own.
    'G_1' || 'G1' => ClefType.treble,
    'F3' => ClefType.bassThirdLine,
    'C_19C' => ClefType.alto,
    'F_19C' || 'F_F18C' => ClefType.bass,
    'F_C' => ClefType.bass,
    'TAB_SERIF' || 'TAB2' => ClefType.tab6,
    'TAB4_SERIF' => ClefType.tab4,
    _ => null,
  };
}

/// Line-of-fifths order of the seven steps, from F (MuseScore's tonal pitch
/// class `tpc` 13) to B (19).
const String _fifthsOrder = 'FCGDAEB';

/// Semitones of each step above C.
const Map<String, int> museScoreStepSemitones = {
  'C': 0,
  'D': 2,
  'E': 4,
  'F': 5,
  'G': 7,
  'A': 9,
  'B': 11,
};

/// Step and alteration of a MuseScore tonal pitch class.
///
/// `tpc` counts on the line of fifths with C = 14: F = 13, G = 15, B-flat =
/// 12, F-sharp = 20; the valid range is -1 (F double flat) to 33 (B double
/// sharp).
({String step, int alter}) museScoreTpcSpelling(int tpc) {
  final fifths = tpc - 14;
  final index = (fifths + 1) % 7;
  final alter = ((fifths + 1) - index) ~/ 7;
  return (step: _fifthsOrder[index], alter: alter);
}

/// MuseScore tonal pitch class of a step and alteration, or null outside
/// -1..33 (beyond double sharps and flats).
int? museScoreTpc(String step, int alter) {
  final index = _fifthsOrder.indexOf(step);
  if (index < 0) return null;
  final tpc = 13 + index + 7 * alter;
  return tpc < -1 || tpc > 33 ? null : tpc;
}

/// The interval of a transposition (`<transposeDiatonic>` /
/// `<transposeChromatic>`), as a move on the line of fifths: B-flat
/// clarinet (-1 / -2) is -2, because C sounds B-flat.
int museScoreTranspositionFifths(int diatonic, int chromatic) {
  final steps = diatonic % 7;
  final octaves = (diatonic - steps) ~/ 7;
  const naturalSemitones = [0, 2, 4, 5, 7, 9, 11];
  final natural = naturalSemitones[steps] + 12 * octaves;
  final alter = chromatic - natural;
  // C moved by [steps] steps, altered by [alter].
  final target = 'CDEFGAB'[steps];
  return 13 + _fifthsOrder.indexOf(target) + 7 * alter - 14;
}

/// Accidental subtypes MuseScore 3 and 4 write, by [AccidentalType].
const Map<AccidentalType, String> museScoreAccidentalNames = {
  AccidentalType.natural: 'accidentalNatural',
  AccidentalType.sharp: 'accidentalSharp',
  AccidentalType.flat: 'accidentalFlat',
  AccidentalType.doubleSharp: 'accidentalDoubleSharp',
  AccidentalType.doubleFlat: 'accidentalDoubleFlat',
  AccidentalType.tripleSharp: 'accidentalTripleSharp',
  AccidentalType.tripleFlat: 'accidentalTripleFlat',
  AccidentalType.quarterToneSharp: 'accidentalQuarterToneSharpStein',
  AccidentalType.quarterToneFlat: 'accidentalQuarterToneFlatStein',
  AccidentalType.threeQuarterToneSharp: 'accidentalThreeQuarterTonesSharpStein',
  AccidentalType.threeQuarterToneFlat:
      'accidentalThreeQuarterTonesFlatZimmermann',
};

/// The [AccidentalType] of an `<Accidental><subtype>`, in the SMuFL-style
/// names of MuseScore 3/4 or the plain names of MuseScore 2.
AccidentalType? museScoreAccidentalType(String? name) {
  final token = name?.trim();
  if (token == null || token.isEmpty) return null;
  for (final entry in museScoreAccidentalNames.entries) {
    if (entry.value == token) return entry.key;
  }
  return switch (token) {
    'natural' => AccidentalType.natural,
    'sharp' || 'accidentalNaturalSharp' => AccidentalType.sharp,
    'flat' || 'accidentalNaturalFlat' => AccidentalType.flat,
    'double sharp' ||
    'sharp sharp' ||
    'accidentalSharpSharp' => AccidentalType.doubleSharp,
    'double flat' => AccidentalType.doubleFlat,
    'sharp slash' ||
    'accidentalQuarterToneSharpArrowDown' => AccidentalType.quarterToneSharp,
    'mirrored-flat' ||
    'accidentalQuarterToneFlatArrowUp' => AccidentalType.quarterToneFlat,
    _ => null,
  };
}

/// Barline subtypes (`<BarLine><subtype>`), by [BarlineType].
const Map<BarlineType, String> museScoreBarlineNames = {
  BarlineType.single: 'normal',
  BarlineType.double: 'double',
  BarlineType.lightLight: 'double',
  BarlineType.final_: 'end',
  BarlineType.lightHeavy: 'end',
  BarlineType.repeatForward: 'start-repeat',
  BarlineType.repeatBackward: 'end-repeat',
  BarlineType.repeatBoth: 'end-start-repeat',
  BarlineType.dashed: 'dashed',
  BarlineType.heavy: 'heavy',
  BarlineType.heavyLight: 'reverse-end',
  BarlineType.heavyHeavy: 'double-heavy',
};

/// The [BarlineType] of a `<BarLine><subtype>`; MuseScore 2 also wrote a
/// number (0 normal, 1 double, 2 start repeat, 3 end repeat, 4 dashed,
/// 5 end, 6 end-start repeat, 7 dotted).
BarlineType? museScoreBarlineType(String? name) {
  final token = name?.trim();
  if (token == null || token.isEmpty) return null;
  return switch (token) {
    'normal' || '0' => BarlineType.single,
    'double' || '1' => BarlineType.double,
    'start-repeat' || '2' => BarlineType.repeatForward,
    'end-repeat' || '3' => BarlineType.repeatBackward,
    'dashed' || '4' || 'dotted' || '7' => BarlineType.dashed,
    'end' || '5' => BarlineType.final_,
    'end-start-repeat' || '6' => BarlineType.repeatBoth,
    'reverse-end' => BarlineType.heavyLight,
    'heavy' => BarlineType.heavy,
    'double-heavy' => BarlineType.heavyHeavy,
    _ => null,
  };
}

/// Dynamic subtypes MuseScore writes (`<Dynamic><subtype>`), by
/// [DynamicType]; the spellings the model keeps twice (pianissimo / pp) both
/// map to the short name.
String? museScoreDynamicName(DynamicType type) => switch (type) {
  DynamicType.pianississimo || DynamicType.ppp => 'ppp',
  DynamicType.pianissimo || DynamicType.pp => 'pp',
  DynamicType.piano || DynamicType.p => 'p',
  DynamicType.mezzoPiano || DynamicType.mp => 'mp',
  DynamicType.mezzoForte || DynamicType.mf => 'mf',
  DynamicType.forte || DynamicType.f => 'f',
  DynamicType.fortissimo || DynamicType.ff => 'ff',
  DynamicType.fortississimo || DynamicType.fff => 'fff',
  DynamicType.pppp => 'pppp',
  DynamicType.ppppp => 'ppppp',
  DynamicType.pppppp => 'pppppp',
  DynamicType.ffff => 'ffff',
  DynamicType.fffff => 'fffff',
  DynamicType.ffffff => 'ffffff',
  DynamicType.sforzando => 'sfz',
  DynamicType.sforzandoFF => 'sffz',
  DynamicType.sforzandoPiano => 'sfp',
  DynamicType.sforzandoPianissimo => 'sfpp',
  DynamicType.rinforzando => 'rfz',
  DynamicType.fortePiano => 'fp',
  DynamicType.niente => 'n',
  _ => null,
};

/// The [DynamicType] of a `<Dynamic><subtype>`, or null for
/// `other-dynamics` and names the model has no type for.
DynamicType? museScoreDynamicType(String? name) => switch (name?.trim()) {
  'ppp' => DynamicType.ppp,
  'pp' => DynamicType.pp,
  'p' => DynamicType.p,
  'mp' => DynamicType.mp,
  'mf' => DynamicType.mf,
  'f' => DynamicType.f,
  'ff' => DynamicType.ff,
  'fff' => DynamicType.fff,
  'pppp' => DynamicType.pppp,
  'ppppp' => DynamicType.ppppp,
  'pppppp' => DynamicType.pppppp,
  'ffff' => DynamicType.ffff,
  'fffff' => DynamicType.fffff,
  'ffffff' => DynamicType.ffffff,
  'sf' || 'sfz' || 'fz' => DynamicType.sforzando,
  'sffz' || 'sff' => DynamicType.sforzandoFF,
  'sfp' => DynamicType.sforzandoPiano,
  'sfpp' => DynamicType.sforzandoPianissimo,
  'rfz' || 'rf' => DynamicType.rinforzando,
  'fp' => DynamicType.fortePiano,
  'n' => DynamicType.niente,
  _ => null,
};

/// Articulations a MuseScore `<Articulation><subtype>` stands for.
///
/// MuseScore 3 and 4 name the SMuFL symbol, with its side
/// (`articStaccatoAbove`); MuseScore 2 wrote a plain word (`staccato`,
/// `sforzato`). Combined symbols give two articulations.
List<ArticulationType>? museScoreArticulationTypes(String? name) {
  var token = name?.trim() ?? '';
  if (token.endsWith('Above')) {
    token = token.substring(0, token.length - 5);
  } else if (token.endsWith('Below')) {
    token = token.substring(0, token.length - 5);
  }
  return switch (token) {
    'articStaccato' || 'staccato' => [ArticulationType.staccato],
    'articStaccatissimo' ||
    'articStaccatissimoStroke' ||
    'articStaccatissimoWedge' ||
    'staccatissimo' => [ArticulationType.staccatissimo],
    'articAccent' || 'sforzato' => [ArticulationType.accent],
    'articMarcato' || 'marcato' => [ArticulationType.strongAccent],
    'articTenuto' || 'tenuto' => [ArticulationType.tenuto],
    'articTenutoStaccato' || 'portato' => [ArticulationType.portato],
    'articAccentStaccato' ||
    'sforzatoStaccato' => [ArticulationType.accent, ArticulationType.staccato],
    'articMarcatoStaccato' || 'marcatoStaccato' => [
      ArticulationType.strongAccent,
      ArticulationType.staccato,
    ],
    'articMarcatoTenuto' ||
    'marcatoTenuto' => [ArticulationType.strongAccent, ArticulationType.tenuto],
    'articTenutoAccent' => [ArticulationType.tenuto, ArticulationType.accent],
    'stringsUpBow' || 'upbow' => [ArticulationType.upBow],
    'stringsDownBow' || 'downbow' => [ArticulationType.downBow],
    'stringsHarmonic' || 'harmonic' => [ArticulationType.harmonics],
    'pluckedSnapPizzicato' || 'snappizzicato' => [ArticulationType.snap],
    'pluckedLeftHandPizzicato' || 'plusstop' => [ArticulationType.pizzicato],
    'brassMuteClosed' => [ArticulationType.stopped],
    'brassMuteOpen' || 'ouvert' => [ArticulationType.open],
    'brassMuteHalfClosed' => [ArticulationType.halfStopped],
    'stringsThumbPosition' || 'thumb' => [ArticulationType.thumb],
    _ => null,
  };
}

/// The `<Articulation><subtype>` MuseScore 4 writes for an articulation.
String? museScoreArticulationName(ArticulationType type) => switch (type) {
  ArticulationType.staccato => 'articStaccatoAbove',
  ArticulationType.staccatissimo => 'articStaccatissimoAbove',
  ArticulationType.accent => 'articAccentAbove',
  ArticulationType.strongAccent ||
  ArticulationType.marcato => 'articMarcatoAbove',
  ArticulationType.tenuto => 'articTenutoAbove',
  ArticulationType.portato => 'articTenutoStaccatoAbove',
  ArticulationType.upBow => 'stringsUpBow',
  ArticulationType.downBow => 'stringsDownBow',
  ArticulationType.harmonics => 'stringsHarmonic',
  ArticulationType.snap => 'pluckedSnapPizzicato',
  ArticulationType.pizzicato => 'pluckedLeftHandPizzicato',
  ArticulationType.stopped => 'brassMuteClosed',
  ArticulationType.open => 'brassMuteOpen',
  ArticulationType.halfStopped => 'brassMuteHalfClosed',
  ArticulationType.thumb => 'stringsThumbPosition',
  ArticulationType.legato => null,
};

/// The [OrnamentType] of a MuseScore ornament symbol (`<Ornament>` in
/// MuseScore 4, an `<Articulation>` before that).
OrnamentType? museScoreOrnamentType(String? name) => switch (name?.trim()) {
  'ornamentTrill' || 'trill' => OrnamentType.trill,
  'ornamentShortTrill' ||
  'ornamentPrecompMordentUpperPrefix' ||
  'prall' ||
  'shortTrill' => OrnamentType.invertedMordent,
  'ornamentMordent' || 'mordent' => OrnamentType.mordent,
  'ornamentTurn' || 'turn' => OrnamentType.turn,
  'ornamentTurnInverted' || 'reverseturn' => OrnamentType.turnInverted,
  'ornamentTurnSlash' => OrnamentType.turnSlash,
  'ornamentHaydn' => OrnamentType.haydn,
  'ornamentShake3' || 'ornamentShakeMuffat1' => OrnamentType.shake,
  'ornamentPrallMordent' => OrnamentType.pralltriller,
  'ornamentUpPrall' => OrnamentType.mordentLowerPrefix,
  'ornamentPrallUp' => OrnamentType.mordentUpperPrefix,
  'ornamentTremblement' => OrnamentType.trillLigature,
  'schleifer' || 'ornamentSchleifer' => OrnamentType.schleifer,
  _ => null,
};

/// The MuseScore 4 `<Ornament><subtype>` of an [OrnamentType], or null when
/// it is not one MuseScore writes as an ornament on the chord.
String? museScoreOrnamentName(OrnamentType type) => switch (type) {
  OrnamentType.trill ||
  OrnamentType.trillFlat ||
  OrnamentType.trillNatural ||
  OrnamentType.trillSharp => 'ornamentTrill',
  OrnamentType.invertedMordent ||
  OrnamentType.shortTrill => 'ornamentShortTrill',
  OrnamentType.mordent => 'ornamentMordent',
  OrnamentType.turn => 'ornamentTurn',
  OrnamentType.turnInverted ||
  OrnamentType.invertedTurn => 'ornamentTurnInverted',
  OrnamentType.turnSlash => 'ornamentTurnSlash',
  OrnamentType.haydn => 'ornamentHaydn',
  OrnamentType.shake => 'ornamentShake3',
  OrnamentType.pralltriller => 'ornamentPrallMordent',
  OrnamentType.mordentLowerPrefix => 'ornamentUpPrall',
  OrnamentType.mordentUpperPrefix => 'ornamentPrallUp',
  OrnamentType.trillLigature => 'ornamentTremblement',
  OrnamentType.schleifer => 'ornamentSchleifer',
  _ => null,
};

/// Ottava subtypes (`<Ottava><subtype>`), by [OctaveType]. MuseScore 2
/// wrote a number: 0 8va, 1 8vb, 2 15ma, 3 15mb, 4 22ma, 5 22mb.
const Map<OctaveType, String> museScoreOttavaNames = {
  OctaveType.va8: '8va',
  OctaveType.vb8: '8vb',
  OctaveType.va15: '15ma',
  OctaveType.vb15: '15mb',
  OctaveType.va22: '22ma',
  OctaveType.vb22: '22mb',
};

/// The [OctaveType] of an `<Ottava><subtype>`.
OctaveType? museScoreOttavaType(String? name) {
  final token = name?.trim();
  for (final entry in museScoreOttavaNames.entries) {
    if (entry.value == token) return entry.key;
  }
  return switch (token) {
    '0' || '8va alta' => OctaveType.va8,
    '1' || '8va bassa' => OctaveType.vb8,
    '2' || '15ma alta' => OctaveType.va15,
    '3' || '15ma bassa' => OctaveType.vb15,
    '4' || '22ma alta' => OctaveType.va22,
    '5' || '22ma bassa' => OctaveType.vb22,
    _ => null,
  };
}

/// Bracket types of `<Staff><bracket type=>`: 0 a square bracket, 1 a brace,
/// 2 a thin square bracket, 3 a line; -1 none.
BracketType museScoreBracketType(int? type) => switch (type) {
  0 || 2 => BracketType.bracket,
  1 => BracketType.brace,
  3 => BracketType.line,
  _ => BracketType.none,
};

/// The `<bracket type=>` of a [BracketType], or null for none.
int? museScoreBracketNumber(BracketType type) => switch (type) {
  BracketType.bracket => 0,
  BracketType.brace => 1,
  BracketType.line => 3,
  BracketType.none => null,
};

/// MuseScore's tempo symbol for a beat unit (`<sym>metNoteQuarterUp</sym>`).
const Map<DurationType, String> museScoreMetronomeSymbols = {
  DurationType.breve: 'metNoteDoubleWhole',
  DurationType.whole: 'metNoteWhole',
  DurationType.half: 'metNoteHalfUp',
  DurationType.quarter: 'metNoteQuarterUp',
  DurationType.eighth: 'metNote8thUp',
  DurationType.sixteenth: 'metNote16thUp',
  DurationType.thirtySecond: 'metNote32ndUp',
  DurationType.sixtyFourth: 'metNote64thUp',
};

/// Largest denominator or numerator accepted in a fraction read from a file:
/// real files stay far below (a 1024th in a septuplet is 1/7168).
const int museScoreMaxFractionTerm = 1 << 20;

/// An exact time or duration in whole notes.
///
/// MuseScore states positions as fractions of a whole note (`<fractions>`,
/// `len`, `<duration>`) and as ticks; tuplets make thirds and fifths, so
/// floating point would drift and misplace annotations at a shared onset.
class MsTime implements Comparable<MsTime> {
  const MsTime._(this.n, this.d);

  /// [n]/[d] in lowest terms. Throws a [FormatException] for `d == 0`.
  factory MsTime(int n, int d) {
    if (d == 0) throw const FormatException('MuseScore: zero denominator.');
    if (d < 0) {
      n = -n;
      d = -d;
    }
    final g = _gcd(n.abs(), d);
    return MsTime._(n ~/ g, d ~/ g);
  }

  static const MsTime zero = MsTime._(0, 1);

  final int n;
  final int d;

  static int _gcd(int a, int b) {
    while (b != 0) {
      final t = a % b;
      a = b;
      b = t;
    }
    return a == 0 ? 1 : a;
  }

  MsTime operator +(MsTime o) => MsTime(n * o.d + o.n * d, d * o.d);
  MsTime operator -(MsTime o) => MsTime(n * o.d - o.n * d, d * o.d);
  MsTime operator *(MsTime o) => MsTime(n * o.n, d * o.d);

  bool get isZero => n == 0;
  bool get isNegative => n < 0;
  double get value => n / d;

  @override
  int compareTo(MsTime o) => (n * o.d).compareTo(o.n * d);

  bool operator <(MsTime o) => compareTo(o) < 0;
  bool operator <=(MsTime o) => compareTo(o) <= 0;
  bool operator >(MsTime o) => compareTo(o) > 0;
  bool operator >=(MsTime o) => compareTo(o) >= 0;

  @override
  bool operator ==(Object other) =>
      other is MsTime && other.n == n && other.d == d;

  @override
  int get hashCode => Object.hash(n, d);

  /// As MuseScore writes a fraction: `3/8`, `-1/4`, `0/1`.
  @override
  String toString() => '$n/$d';
}

/// A `a/b` whole-note fraction, or null when it is unreadable or absurd.
MsTime? museScoreParseFraction(String? raw) {
  final text = raw?.trim();
  if (text == null || text.isEmpty) return null;
  final slash = text.indexOf('/');
  final n = int.tryParse(slash < 0 ? text : text.substring(0, slash).trim());
  final d = slash < 0 ? 1 : int.tryParse(text.substring(slash + 1).trim());
  if (n == null || d == null || d <= 0) return null;
  if (n.abs() > museScoreMaxFractionTerm || d > museScoreMaxFractionTerm) {
    return null;
  }
  return MsTime(n, d);
}

MsTime _typeLength(DurationType type) {
  final v = type.value;
  return v >= 1 ? MsTime(v.round(), 1) : MsTime(1, (1 / v).round());
}

/// Length of a written duration, in whole notes.
MsTime museScoreDurationLength(Duration duration) {
  final base = _typeLength(duration.type);
  final dots = duration.dots.clamp(0, 6);
  return base * MsTime((1 << (dots + 1)) - 1, 1 << dots);
}

/// The single notated duration (up to three dots) MuseScore can write for
/// [length], or null.
Duration? museScoreDurationOf(MsTime length) {
  for (final type in museScoreDurationNames.keys) {
    for (var dots = 0; dots <= 3; dots++) {
      final candidate = Duration(type, dots: dots);
      if (museScoreDurationLength(candidate) == length) return candidate;
    }
  }
  return null;
}

/// Dynamic letters and precomposed dynamics of the SMuFL font, which
/// MuseScore 3 writes as characters in a dynamic's text.
const Map<int, String> museScoreDynamicCharacters = {
  0xE520: 'p',
  0xE521: 'm',
  0xE522: 'f',
  0xE523: 'r',
  0xE524: 's',
  0xE525: 'z',
  0xE526: 'n',
  0xE527: 'pppppp',
  0xE528: 'ppppp',
  0xE529: 'pppp',
  0xE52A: 'ppp',
  0xE52B: 'pp',
  0xE52C: 'mp',
  0xE52D: 'mf',
  0xE52E: 'pf',
  0xE52F: 'ff',
  0xE530: 'fff',
  0xE531: 'ffff',
  0xE532: 'fffff',
  0xE533: 'ffffff',
  0xE534: 'fp',
  0xE535: 'fz',
  0xE536: 'sf',
  0xE537: 'sfp',
  0xE538: 'sfpp',
  0xE539: 'sfz',
  0xE53A: 'sfzp',
  0xE53B: 'sffz',
  0xE53C: 'rf',
  0xE53D: 'rfz',
};

/// SMuFL dynamic symbol names (`<sym>dynamicPiano</sym>`), as letters.
const Map<String, String> museScoreDynamicSymbols = {
  'dynamicPiano': 'p',
  'dynamicMezzo': 'm',
  'dynamicForte': 'f',
  'dynamicRinforzando': 'r',
  'dynamicSforzando': 's',
  'dynamicZ': 'z',
  'dynamicNiente': 'n',
};

/// Metronome note characters, as MuseScore 3 writes them in tempo text (the
/// SMuFL `metNote...` range, and the plain Unicode notes older files use).
const Map<int, DurationType> museScoreMetronomeCharacters = {
  0xECA0: DurationType.breve,
  0xECA1: DurationType.breve,
  0xECA2: DurationType.whole,
  0xECA3: DurationType.half,
  0xECA4: DurationType.half,
  0xECA5: DurationType.quarter,
  0xECA6: DurationType.quarter,
  0xECA7: DurationType.eighth,
  0xECA8: DurationType.eighth,
  0xECA9: DurationType.sixteenth,
  0xECAA: DurationType.sixteenth,
  0xECAB: DurationType.thirtySecond,
  0xECAC: DurationType.thirtySecond,
  0xECAD: DurationType.sixtyFourth,
  0xECAE: DurationType.sixtyFourth,
  0x2669: DurationType.quarter,
  0x266A: DurationType.eighth,
  0x1D15E: DurationType.half,
  0x1D15F: DurationType.quarter,
  0x1D160: DurationType.eighth,
};

/// The SMuFL augmentation dot of a dotted metronome note.
const int museScoreMetronomeDot = 0xECB7;

/// Whether [rune] is in the Unicode private use area, where SMuFL symbols
/// live: they are glyphs, not text.
bool museScoreIsSymbolCharacter(int rune) =>
    (rune >= 0xE000 && rune <= 0xF8FF) || (rune >= 0xF0000 && rune <= 0x10FFFF);
