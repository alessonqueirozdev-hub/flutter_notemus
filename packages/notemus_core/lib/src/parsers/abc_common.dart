// lib/src/parsers/abc_common.dart
// Tables and arithmetic shared by the ABC importer and exporter.
//
// Written from the ABC 2.1 standard (abcnotation.com/wiki/abc:standard:v2.1).
// Nothing here is ported from an ABC implementation.

import '../../core/core.dart';

/// An exact non-negative rational number, always in lowest terms.
///
/// ABC lengths are fractions of the unit note length, and the model's
/// durations are powers of two with dots, so every length is kept exact until
/// it is matched against a [MusicDuration].
class AbcFraction implements Comparable<AbcFraction> {
  factory AbcFraction(int numerator, [int denominator = 1]) {
    if (denominator == 0) {
      throw const FormatException('ABC length with a zero denominator.');
    }
    if (denominator < 0) {
      numerator = -numerator;
      denominator = -denominator;
    }
    final g = _gcd(numerator.abs(), denominator);
    return AbcFraction._(numerator ~/ g, denominator ~/ g);
  }

  const AbcFraction._(this.numerator, this.denominator);

  static const AbcFraction zero = AbcFraction._(0, 1);
  static const AbcFraction one = AbcFraction._(1, 1);

  final int numerator;
  final int denominator;

  static int _gcd(int a, int b) {
    while (b != 0) {
      final t = a % b;
      a = b;
      b = t;
    }
    return a == 0 ? 1 : a;
  }

  AbcFraction operator +(AbcFraction o) => AbcFraction(
    numerator * o.denominator + o.numerator * denominator,
    denominator * o.denominator,
  );

  AbcFraction operator -(AbcFraction o) => AbcFraction(
    numerator * o.denominator - o.numerator * denominator,
    denominator * o.denominator,
  );

  AbcFraction operator *(AbcFraction o) =>
      AbcFraction(numerator * o.numerator, denominator * o.denominator);

  AbcFraction operator /(AbcFraction o) =>
      AbcFraction(numerator * o.denominator, denominator * o.numerator);

  bool get isZero => numerator == 0;
  bool get isNegative => numerator < 0;
  double toDouble() => numerator / denominator;

  @override
  int compareTo(AbcFraction o) =>
      (numerator * o.denominator).compareTo(o.numerator * denominator);

  bool operator <(AbcFraction o) => compareTo(o) < 0;
  bool operator >(AbcFraction o) => compareTo(o) > 0;
  bool operator <=(AbcFraction o) => compareTo(o) <= 0;
  bool operator >=(AbcFraction o) => compareTo(o) >= 0;

  @override
  bool operator ==(Object other) =>
      other is AbcFraction &&
      other.numerator == numerator &&
      other.denominator == denominator;

  @override
  int get hashCode => Object.hash(numerator, denominator);

  @override
  String toString() => '$numerator/$denominator';
}

/// Length of a plain (undotted) [DurationType], in whole notes.
AbcFraction abcTypeLength(DurationType type) => switch (type) {
  DurationType.maxima => AbcFraction(8),
  DurationType.long => AbcFraction(4),
  DurationType.breve => AbcFraction(2),
  DurationType.whole => AbcFraction(1),
  DurationType.half => AbcFraction(1, 2),
  DurationType.quarter => AbcFraction(1, 4),
  DurationType.eighth => AbcFraction(1, 8),
  DurationType.sixteenth => AbcFraction(1, 16),
  DurationType.thirtySecond => AbcFraction(1, 32),
  DurationType.sixtyFourth => AbcFraction(1, 64),
  DurationType.oneHundredTwentyEighth => AbcFraction(1, 128),
  DurationType.twoHundredFiftySixth => AbcFraction(1, 256),
  DurationType.fiveHundredTwelfth => AbcFraction(1, 512),
  DurationType.thousandTwentyFourth => AbcFraction(1, 1024),
  DurationType.twoThousandFortyEighth => AbcFraction(1, 2048),
};

/// Most augmentation dots an ABC length is matched against.
const int abcMaxDots = 4;

/// Length of [duration] (dots included), in whole notes.
AbcFraction abcDurationLength(MusicDuration duration) {
  final base = abcTypeLength(duration.type);
  final dots = duration.dots.clamp(0, 16);
  // value × (2 − 1/2^dots)
  final pow = 1 << dots;
  return base * AbcFraction(2 * pow - 1, pow);
}

/// The single [MusicDuration] that lasts exactly [length] whole notes, or
/// null when no type with up to [abcMaxDots] dots does.
MusicDuration? abcDurationFor(AbcFraction length) {
  if (length.numerator <= 0) return null;
  for (final type in DurationType.values) {
    for (var dots = 0; dots <= abcMaxDots; dots++) {
      final d = MusicDuration(type, dots: dots);
      if (abcDurationLength(d) == length) return d;
    }
  }
  return null;
}

/// Splits [length] into durations that are tied together, longest first.
///
/// ABC allows any length (`a5` with `L:1/8` is a half tied to an eighth);
/// the model needs one notated value per note. Lengths below 1/2048 are
/// dropped; at most [maxParts] parts are returned.
List<MusicDuration> abcSplitLength(AbcFraction length, {int maxParts = 8}) {
  final single = abcDurationFor(length);
  if (single != null) return [single];
  final parts = <MusicDuration>[];
  var rest = length;
  final smallest = abcTypeLength(DurationType.twoThousandFortyEighth);
  while (rest >= smallest && parts.length < maxParts) {
    MusicDuration? best;
    AbcFraction? bestLength;
    for (final type in DurationType.values) {
      for (var dots = 0; dots <= 1; dots++) {
        final d = MusicDuration(type, dots: dots);
        final l = abcDurationLength(d);
        if (l <= rest && (bestLength == null || l > bestLength)) {
          best = d;
          bestLength = l;
        }
      }
    }
    if (best == null) break;
    parts.add(best);
    rest = rest - bestLength!;
  }
  return parts;
}

// ---------------------------------------------------------------- keys

/// Position of a diatonic step on the circle of fifths, F = -1 ... B = 5.
const Map<String, int> abcFifthsOfStep = {
  'F': -1,
  'C': 0,
  'G': 1,
  'D': 2,
  'A': 3,
  'E': 4,
  'B': 5,
};

/// Order in which sharps enter a key signature.
const List<String> abcSharpOrder = ['F', 'C', 'G', 'D', 'A', 'E', 'B'];

/// Order in which flats enter a key signature.
const List<String> abcFlatOrder = ['B', 'E', 'A', 'D', 'G', 'C', 'F'];

/// Fifths between a mode's tonic and the major key with the same signature.
int abcModeOffset(KeyMode? mode) => switch (mode) {
  KeyMode.dorian => -2,
  KeyMode.phrygian => -4,
  KeyMode.lydian => 1,
  KeyMode.mixolydian => -1,
  KeyMode.minor || KeyMode.aeolian => -3,
  KeyMode.locrian => -5,
  _ => 0,
};

/// The alteration a key signature of [count] fifths gives to [step].
int abcKeyAlter(int count, String step) {
  if (count > 0) {
    final sharps = abcSharpOrder.indexOf(step);
    // Above seven sharps the order starts again as double sharps.
    var alter = 0;
    for (var i = sharps; i < count; i += 7) {
      alter++;
    }
    return alter;
  }
  if (count < 0) {
    final flats = abcFlatOrder.indexOf(step);
    var alter = 0;
    for (var i = flats; i < -count; i += 7) {
      alter--;
    }
    return alter;
  }
  return 0;
}

/// Every step's alteration in a key of [count] fifths.
Map<String, double> abcKeyAlters(int count) => {
  for (final step in Pitch.validSteps)
    step: abcKeyAlter(count, step).toDouble(),
};

/// The tonic (`'F#'`, `'Bb'`) of the key with [count] fifths in [mode].
String abcTonicFor(int count, KeyMode? mode) {
  final major = count - abcModeOffset(mode);
  // major key fifths -> tonic: index on F C G D A E B, then sharps/flats.
  final shifted = major + 1; // F = 0
  final index = shifted % 7;
  final accidentals = (shifted - index) ~/ 7;
  final step = abcSharpOrder[index];
  if (accidentals > 0) return step + '#' * accidentals;
  if (accidentals < 0) return step + 'b' * -accidentals;
  return step;
}

/// ABC spelling of a [KeyMode] after the tonic, `''` for a key without a
/// declared mode.
String abcModeSuffix(KeyMode? mode) => switch (mode) {
  null || KeyMode.none => '',
  KeyMode.major => 'maj',
  KeyMode.minor => 'm',
  KeyMode.dorian => 'dor',
  KeyMode.phrygian => 'phr',
  KeyMode.lydian => 'lyd',
  KeyMode.mixolydian => 'mix',
  KeyMode.aeolian => 'aeo',
  KeyMode.locrian => 'loc',
};

/// The mode an ABC mode word names (only its first three letters count), or
/// null when it is not one.
KeyMode? abcModeFromWord(String word) {
  final w = word.toLowerCase();
  if (w == 'm') return KeyMode.minor;
  if (w.length < 3) return null;
  return switch (w.substring(0, 3)) {
    'maj' || 'ion' => KeyMode.major,
    'min' => KeyMode.minor,
    'aeo' => KeyMode.aeolian,
    'mix' => KeyMode.mixolydian,
    'dor' => KeyMode.dorian,
    'phr' => KeyMode.phrygian,
    'lyd' => KeyMode.lydian,
    'loc' => KeyMode.locrian,
    _ => null,
  };
}

// ---------------------------------------------------------------- clefs

/// A clef as ABC spells it, with the pitch on its middle line.
class AbcClef {
  const AbcClef(this.type, this.name, this.middleStep, this.middleOctave);

  /// The model clef, or null for `clef=none`.
  final ClefType? type;

  /// The ABC name written by the exporter.
  final String name;

  /// Pitch on the middle line, used to read `middle=`.
  final String middleStep;
  final int middleOctave;

  /// Diatonic index of the middle-line pitch (C0 = 0).
  int get middleIndex =>
      middleOctave * 7 + Pitch.validSteps.indexOf(middleStep);
}

/// ABC clef for a model clef type.
AbcClef abcClefFor(ClefType type) => switch (type) {
  ClefType.treble => const AbcClef(ClefType.treble, 'treble', 'B', 4),
  ClefType.treble8va => const AbcClef(ClefType.treble8va, 'treble+8', 'B', 4),
  ClefType.treble8vb => const AbcClef(ClefType.treble8vb, 'treble-8', 'B', 4),
  ClefType.treble15ma => const AbcClef(
    ClefType.treble15ma,
    'treble+15',
    'B',
    4,
  ),
  ClefType.treble15mb => const AbcClef(
    ClefType.treble15mb,
    'treble-15',
    'B',
    4,
  ),
  ClefType.bass => const AbcClef(ClefType.bass, 'bass', 'D', 3),
  ClefType.bassThirdLine => const AbcClef(
    ClefType.bassThirdLine,
    'bass3',
    'F',
    3,
  ),
  ClefType.bass8va => const AbcClef(ClefType.bass8va, 'bass+8', 'D', 3),
  ClefType.bass8vb => const AbcClef(ClefType.bass8vb, 'bass-8', 'D', 3),
  ClefType.bass15ma => const AbcClef(ClefType.bass15ma, 'bass+15', 'D', 3),
  ClefType.bass15mb => const AbcClef(ClefType.bass15mb, 'bass-15', 'D', 3),
  ClefType.soprano => const AbcClef(ClefType.soprano, 'alto1', 'G', 4),
  ClefType.mezzoSoprano => const AbcClef(
    ClefType.mezzoSoprano,
    'alto2',
    'E',
    4,
  ),
  ClefType.alto => const AbcClef(ClefType.alto, 'alto', 'C', 4),
  ClefType.tenor => const AbcClef(ClefType.tenor, 'tenor', 'A', 3),
  ClefType.baritone => const AbcClef(ClefType.baritone, 'alto5', 'F', 3),
  ClefType.c8vb => const AbcClef(ClefType.c8vb, 'alto-8', 'C', 4),
  ClefType.percussion => const AbcClef(ClefType.percussion, 'perc', 'B', 4),
  ClefType.percussion2 => const AbcClef(ClefType.percussion2, 'perc', 'B', 4),
  ClefType.tab6 => const AbcClef(ClefType.tab6, 'tab', 'B', 4),
  ClefType.tab4 => const AbcClef(ClefType.tab4, 'tab', 'B', 4),
};

/// The clef an ABC clef name (`treble`, `bass3`, `alto-8`, `perc`, `none`)
/// stands for; `null` when the name is not a clef.
///
/// Returns an [AbcClef] whose [AbcClef.type] is null for `none`.
AbcClef? abcClefFromName(String raw) {
  var name = raw.trim().toLowerCase();
  if (name.isEmpty) return null;
  if (name == 'none') return const AbcClef(null, 'none', 'B', 4);
  var octave = 0;
  final suffix = RegExp(r'([+-])(8|15)$').firstMatch(name);
  if (suffix != null) {
    final amount = suffix.group(2) == '8' ? 1 : 2;
    octave = suffix.group(1) == '+' ? amount : -amount;
    name = name.substring(0, suffix.start);
  }
  // Letters and the long names, with an optional line number.
  final m = RegExp(r'^([a-z]+?)([1-5])?$').firstMatch(name);
  if (m == null) return null;
  final base = m.group(1)!;
  final line = m.group(2) == null ? null : int.parse(m.group(2)!);
  String family;
  int? defaultLine;
  switch (base) {
    case 'treble' || 'g':
      family = 'g';
      defaultLine = 2;
    case 'bass' || 'f':
      family = 'f';
      defaultLine = 4;
    case 'alto' || 'c':
      family = 'c';
      defaultLine = 3;
    case 'tenor':
      family = 'c';
      defaultLine = 4;
    case 'baritone':
      family = 'f';
      defaultLine = 3;
    case 'soprano':
      family = 'c';
      defaultLine = 1;
    case 'mezzo' || 'mezzosoprano':
      family = 'c';
      defaultLine = 2;
    case 'perc' || 'percussion' || 'drum':
      return const AbcClef(ClefType.percussion, 'perc', 'B', 4);
    case 'tab':
      return const AbcClef(ClefType.tab6, 'tab', 'B', 4);
    default:
      return null;
  }
  final onLine = line ?? defaultLine;
  ClefType? type;
  switch (family) {
    case 'g':
      type = switch (octave) {
        1 => ClefType.treble8va,
        -1 => ClefType.treble8vb,
        2 => ClefType.treble15ma,
        -2 => ClefType.treble15mb,
        _ => ClefType.treble,
      };
    case 'f':
      if (onLine == 3) {
        type = ClefType.bassThirdLine;
      } else {
        type = switch (octave) {
          1 => ClefType.bass8va,
          -1 => ClefType.bass8vb,
          2 => ClefType.bass15ma,
          -2 => ClefType.bass15mb,
          _ => ClefType.bass,
        };
      }
    case 'c':
      type = switch (onLine) {
        1 => ClefType.soprano,
        2 => ClefType.mezzoSoprano,
        4 => ClefType.tenor,
        5 => ClefType.baritone,
        _ => octave == -1 ? ClefType.c8vb : ClefType.alto,
      };
  }
  return abcClefFor(type!);
}

// ---------------------------------------------------------- decorations

/// What an ABC decoration (`!name!`) means in the model.
sealed class AbcDecoration {
  const AbcDecoration();
}

/// Attaches an articulation to the next note, rest or chord.
class AbcArticulationDecoration extends AbcDecoration {
  const AbcArticulationDecoration(this.type);
  final ArticulationType type;
}

/// Attaches an ornament to the next note, rest or chord.
class AbcOrnamentDecoration extends AbcDecoration {
  const AbcOrnamentDecoration(this.type);
  final OrnamentType type;
}

/// Puts an element in the music before the next event.
class AbcElementDecoration extends AbcDecoration {
  const AbcElementDecoration(this.build);
  final MusicalElement Function() build;
}

/// Puts an element in the music right after the next event (a breath mark).
class AbcAfterDecoration extends AbcDecoration {
  const AbcAfterDecoration(this.build);
  final MusicalElement Function() build;
}

/// Tremolo strokes on the next note.
class AbcTremoloDecoration extends AbcDecoration {
  const AbcTremoloDecoration(this.strokes);
  final int strokes;
}

/// Draws the next note on another staff (`!xstaff+1!`, `!xstaff-1!`); not in
/// ABC 2.1, written by the exporter for `Note.crossStaffMove`.
class AbcCrossStaffDecoration extends AbcDecoration {
  const AbcCrossStaffDecoration(this.move);
  final int move;
}

/// Read and dropped: the end of a spanner the model keeps only the start of,
/// fingerings, phrase marks, `!invisible!`, ...
class AbcIgnoredDecoration extends AbcDecoration {
  const AbcIgnoredDecoration();
}

const Map<String, ArticulationType> _articulationByName = {
  'staccato': ArticulationType.staccato,
  'wedge': ArticulationType.staccatissimo,
  'tenuto': ArticulationType.tenuto,
  'accent': ArticulationType.accent,
  'emphasis': ArticulationType.accent,
  '>': ArticulationType.accent,
  'marcato': ArticulationType.strongAccent,
  '^': ArticulationType.strongAccent,
  'upbow': ArticulationType.upBow,
  'downbow': ArticulationType.downBow,
  'open': ArticulationType.open,
  'thumb': ArticulationType.thumb,
  'snap': ArticulationType.snap,
  '+': ArticulationType.stopped,
  'plus': ArticulationType.stopped,
  // Not in ABC 2.1; written by AbcExporter for what ABC cannot say otherwise.
  'portato': ArticulationType.portato,
  'legato': ArticulationType.legato,
  'harmonic': ArticulationType.harmonics,
  'pizzicato': ArticulationType.pizzicato,
  'halfstopped': ArticulationType.halfStopped,
  'marcato-tenuto': ArticulationType.marcato,
};

const Map<String, OrnamentType> _ornamentByName = {
  'trill': OrnamentType.trill,
  'lowermordent': OrnamentType.mordent,
  'mordent': OrnamentType.mordent,
  'uppermordent': OrnamentType.invertedMordent,
  'pralltriller': OrnamentType.pralltriller,
  'roll': OrnamentType.turn,
  'turn': OrnamentType.turn,
  'turnx': OrnamentType.turnSlash,
  'invertedturn': OrnamentType.turnInverted,
  'invertedturnx': OrnamentType.invertedTurn,
  'arpeggio': OrnamentType.arpeggio,
  'fermata': OrnamentType.fermata,
  'invertedfermata': OrnamentType.fermataBelow,
  'slide': OrnamentType.slide,
  'trill(': OrnamentType.wavyLine,
  // Not in ABC 2.1; written by AbcExporter.
  'shorttrill': OrnamentType.shortTrill,
  'shake': OrnamentType.shake,
  'schleifer': OrnamentType.schleifer,
  'haydn': OrnamentType.haydn,
  'scoop': OrnamentType.scoop,
  'fall': OrnamentType.fall,
  'doit': OrnamentType.doit,
  'plop': OrnamentType.plop,
  'bend': OrnamentType.bend,
  'glissando': OrnamentType.glissando,
  'portamento': OrnamentType.portamento,
  'trillflat': OrnamentType.trillFlat,
  'trillsharp': OrnamentType.trillSharp,
  'trillnatural': OrnamentType.trillNatural,
  'fermatabelowinverted': OrnamentType.fermataBelowInverted,
  'mordentupperprefix': OrnamentType.mordentUpperPrefix,
  'mordentlowerprefix': OrnamentType.mordentLowerPrefix,
  'doubletongue': OrnamentType.doubleTongue,
  'tripletongue': OrnamentType.tripleTongue,
  'zigzag': OrnamentType.zigzagLine,
};

const Map<String, DynamicType> _dynamicByName = {
  'pppppp': DynamicType.pppppp,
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
  'ffffff': DynamicType.ffffff,
  'sfz': DynamicType.sforzando,
  // Not in ABC 2.1 (abcm2ps and abc2svg know several of them).
  'sffz': DynamicType.sforzandoFF,
  'sfp': DynamicType.sforzandoPiano,
  'sfpp': DynamicType.sforzandoPianissimo,
  'rfz': DynamicType.rinforzando,
  'fp': DynamicType.fortePiano,
  'cresc': DynamicType.crescendo,
  'dim': DynamicType.diminuendo,
  'niente': DynamicType.niente,
  'subito': DynamicType.subito,
};

const Map<String, RepeatType> _repeatByName = {
  'segno': RepeatType.segno,
  'coda': RepeatType.coda,
  'D.S.': RepeatType.dalSegno,
  'D.C.': RepeatType.daCapo,
  'dacoda': RepeatType.toCoda,
  'dacapo': RepeatType.daCapo,
  'fine': RepeatType.fine,
  // abcm2ps names; not in ABC 2.1.
  'D.C.alfine': RepeatType.daCapoAlFine,
  'D.C.alcoda': RepeatType.daCapoAlCoda,
  'D.S.alfine': RepeatType.dalSegnoAlFine,
  'D.S.alcoda': RepeatType.dalSegnoAlCoda,
};

const Map<String, OctaveType> _octaveByName = {
  '8va(': OctaveType.va8,
  '8vb(': OctaveType.vb8,
  '15ma(': OctaveType.va15,
  '15mb(': OctaveType.vb15,
  '22ma(': OctaveType.va22,
  '22mb(': OctaveType.vb22,
};

/// What `!name!` means, or null for a name ABC 2.1 does not define and the
/// exporter never writes.
AbcDecoration? abcDecoration(String name) {
  final articulation = _articulationByName[name];
  if (articulation != null) return AbcArticulationDecoration(articulation);
  final ornament = _ornamentByName[name];
  if (ornament != null) return AbcOrnamentDecoration(ornament);
  final dynamic = _dynamicByName[name];
  if (dynamic != null) {
    return AbcElementDecoration(() => Dynamic(type: dynamic));
  }
  final repeat = _repeatByName[name];
  if (repeat != null) {
    return AbcElementDecoration(() => RepeatMark(type: repeat));
  }
  final octave = _octaveByName[name];
  if (octave != null) {
    return AbcElementDecoration(
      () => OctaveMark(type: octave, startMeasure: 0, endMeasure: 0, length: 0),
    );
  }
  switch (name) {
    case 'crescendo(' || '<(':
      return AbcElementDecoration(
        () => Dynamic(type: DynamicType.crescendo, isHairpin: true),
      );
    case 'diminuendo(' || '>(' || 'decrescendo(':
      return AbcElementDecoration(
        () => Dynamic(type: DynamicType.diminuendo, isHairpin: true),
      );
    case 'breath':
      return AbcAfterDecoration(() => Breath(type: BreathType.comma));
    case 'caesura':
      return AbcAfterDecoration(() => Caesura());
    case '/' || 'trem1':
      return const AbcTremoloDecoration(1);
    case '//' || 'trem2':
      return const AbcTremoloDecoration(2);
    case '///' || 'trem3':
      return const AbcTremoloDecoration(3);
    case '////' || 'trem4':
      return const AbcTremoloDecoration(4);
  }
  if (RegExp(r'^[0-5]$').hasMatch(name)) return const AbcIgnoredDecoration();
  final xstaff = RegExp(r'^xstaff([+-][1-4])$').firstMatch(name);
  if (xstaff != null) {
    return AbcCrossStaffDecoration(int.parse(xstaff.group(1)!));
  }
  const ignored = {
    'crescendo)',
    '<)',
    'diminuendo)',
    '>)',
    'decrescendo)',
    'trill)',
    '8va)',
    '8vb)',
    '15ma)',
    '15mb)',
    '22ma)',
    '22mb)',
    'shortphrase',
    'mediumphrase',
    'longphrase',
    'invisible',
    'editorial',
    'courtesy',
    'nil',
    'none',
    'beambr1',
    'beambr2',
    'beamon',
    'xstem',
    'dot',
    'mark',
  };
  if (ignored.contains(name)) return const AbcIgnoredDecoration();
  return null;
}

/// `!name!` the exporter writes for an articulation.
String abcArticulationName(ArticulationType type) => switch (type) {
  ArticulationType.staccato => 'staccato',
  ArticulationType.staccatissimo => 'wedge',
  ArticulationType.tenuto => 'tenuto',
  ArticulationType.accent => 'accent',
  ArticulationType.strongAccent => 'marcato',
  ArticulationType.upBow => 'upbow',
  ArticulationType.downBow => 'downbow',
  ArticulationType.open => 'open',
  ArticulationType.thumb => 'thumb',
  ArticulationType.snap => 'snap',
  ArticulationType.stopped => '+',
  ArticulationType.portato => 'portato',
  ArticulationType.legato => 'legato',
  ArticulationType.harmonics => 'harmonic',
  ArticulationType.pizzicato => 'pizzicato',
  ArticulationType.halfStopped => 'halfstopped',
  ArticulationType.marcato => 'marcato-tenuto',
};

/// Articulations whose exporter spelling is part of ABC 2.1.
const Set<ArticulationType> abcStandardArticulations = {
  ArticulationType.staccato,
  ArticulationType.staccatissimo,
  ArticulationType.tenuto,
  ArticulationType.accent,
  ArticulationType.upBow,
  ArticulationType.downBow,
  ArticulationType.open,
  ArticulationType.thumb,
  ArticulationType.snap,
  ArticulationType.stopped,
};

/// `!name!` the exporter writes for an ornament, or null for an ornament it
/// writes another way (the acciaccatura slash) or not at all.
String? abcOrnamentName(OrnamentType type) {
  if (type == OrnamentType.trill) return 'trill';
  if (type == OrnamentType.mordent) return 'lowermordent';
  if (type == OrnamentType.invertedMordent) return 'uppermordent';
  if (type == OrnamentType.wavyLine) return 'trill(';
  for (final entry in _ornamentByName.entries) {
    if (entry.value == type) return entry.key;
  }
  return null;
}

/// `!name!` for a dynamic that is not a hairpin, or null.
String? abcDynamicName(DynamicType type) {
  final canonical = switch (type) {
    DynamicType.pianississimo => DynamicType.ppp,
    DynamicType.pianissimo => DynamicType.pp,
    DynamicType.piano => DynamicType.p,
    DynamicType.mezzoPiano => DynamicType.mp,
    DynamicType.mezzoForte => DynamicType.mf,
    DynamicType.forte => DynamicType.f,
    DynamicType.fortissimo => DynamicType.ff,
    DynamicType.fortississimo => DynamicType.fff,
    _ => type,
  };
  for (final entry in _dynamicByName.entries) {
    if (entry.value == canonical) return entry.key;
  }
  return null;
}

/// `!name!` for a repeat mark, or null.
String? abcRepeatName(RepeatType type) {
  if (type == RepeatType.daCapo) return 'D.C.';
  for (final entry in _repeatByName.entries) {
    if (entry.value == type) return entry.key;
  }
  return null;
}

/// `!name!` opening an octave line, or null.
String? abcOctaveName(OctaveType type) {
  for (final entry in _octaveByName.entries) {
    if (entry.value == type) return entry.key;
  }
  return null;
}

/// The default meaning of the single-character decorations of ABC 2.1
/// (`U:` can redefine them, and the letters H–W, h–w and `~`).
const Map<String, String> abcDefaultSymbols = {
  '.': 'staccato',
  '~': 'roll',
  'H': 'fermata',
  'L': 'emphasis',
  'M': 'lowermordent',
  'O': 'coda',
  'P': 'uppermordent',
  'S': 'segno',
  'T': 'trill',
  'u': 'upbow',
  'v': 'downbow',
};

/// Escapes text for an ABC quoted string or field.
String abcEscapeText(String text) => text
    .replaceAll('\\', '\\\\')
    .replaceAll('"', r'"')
    .replaceAll('%', '\\%')
    .replaceAll('\n', ' ');

/// Escapes text for a quoted `name="..."` parameter, keeping line breaks
/// as `\n`.
String abcEscapeParam(String text) => text
    .replaceAll('\\', '\\\\')
    .replaceAll('"', r'\u0022')
    .replaceAll('%', '\\%')
    .replaceAll('\n', r'\n');

/// Undoes [abcEscapeText] and the ABC 2.1 text escapes it understands.
String abcUnescapeText(String text, {bool newlines = false}) {
  if (!text.contains('\\')) return text;
  final out = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (c == '\\' && i + 1 < text.length) {
      final next = text[i + 1];
      // Mnemonics for accented letters: \'e, \`a, \^o, \"u, \~n, \cc, ...
      if (i + 2 < text.length) {
        final mnemonic = _abcMnemonic(next, text[i + 2]);
        if (mnemonic != null) {
          out.write(mnemonic);
          i += 2;
          continue;
        }
      }
      // \uXXXX
      if (next == 'u' && i + 5 < text.length) {
        final code = int.tryParse(text.substring(i + 2, i + 6), radix: 16);
        if (code != null) {
          out.writeCharCode(code);
          i += 5;
          continue;
        }
      }
      if (newlines && next == 'n') {
        out.write('\n');
        i++;
        continue;
      }
      if (next == '\\' || next == '"' || next == '%' || next == '&') {
        out.write(next);
        i++;
        continue;
      }
    }
    out.write(c);
  }
  return out.toString();
}

String? _abcMnemonic(String mark, String letter) {
  const table = <String, String>{
    "'a": 'á',
    "'e": 'é',
    "'i": 'í',
    "'o": 'ó',
    "'u": 'ú',
    "'y": 'ý',
    "'A": 'Á',
    "'E": 'É',
    "'I": 'Í',
    "'O": 'Ó',
    "'U": 'Ú',
    "'Y": 'Ý',
    '`a': 'à',
    '`e': 'è',
    '`i': 'ì',
    '`o': 'ò',
    '`u': 'ù',
    '`A': 'À',
    '`E': 'È',
    '`I': 'Ì',
    '`O': 'Ò',
    '`U': 'Ù',
    '^a': 'â',
    '^e': 'ê',
    '^i': 'î',
    '^o': 'ô',
    '^u': 'û',
    '^A': 'Â',
    '^E': 'Ê',
    '^I': 'Î',
    '^O': 'Ô',
    '^U': 'Û',
    '"a': 'ä',
    '"e': 'ë',
    '"i': 'ï',
    '"o': 'ö',
    '"u': 'ü',
    '"y': 'ÿ',
    '"A': 'Ä',
    '"E': 'Ë',
    '"I': 'Ï',
    '"O': 'Ö',
    '"U': 'Ü',
    '~a': 'ã',
    '~n': 'ñ',
    '~o': 'õ',
    '~A': 'Ã',
    '~N': 'Ñ',
    '~O': 'Õ',
    'cc': 'ç',
    'cC': 'Ç',
    'ss': 'ß',
    'oa': 'å',
    'oA': 'Å',
    'ae': 'æ',
    'AE': 'Æ',
    '/o': 'ø',
    '/O': 'Ø',
  };
  return table['$mark$letter'];
}
