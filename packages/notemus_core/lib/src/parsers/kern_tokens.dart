// lib/src/parsers/kern_tokens.dart
// **kern tokens and interpretations, both ways.
//
// Written from the **kern representation reference (humdrum.org,
// "**kern: Designate Common Music Notation") and the Humdrum layout
// parameters (`!LO:`). Shared by KernParser and KernExporter so that every
// signifier is read and written from one table.

import '../../core/core.dart';
import 'humdrum_syntax.dart';

/// Largest reciprocal duration read (`4096` is a 4096th note). Anything
/// larger is not notation and would only feed the rational arithmetic.
const int kernMaxReciprocal = 1 << 16;

/// Most dots read on one duration.
const int kernMaxDots = 8;

/// One note or rest of a **kern token (a chord has several).
class KernNoteToken {
  /// Null for a rest.
  String? step;
  int octave = 4;

  /// Chromatic alteration from `#`, `-` (and `n`, which is 0).
  int alter = 0;

  /// The token spells its accidental explicitly: `n`, or `#`/`-` followed by
  /// `X` (shown even when the key implies it).
  bool explicitAccidental = false;

  /// The explicit accidental is editorial: `#XX`-style, or in brackets.
  AccidentalParenthesis parenthesis = AccidentalParenthesis.none;

  bool get isRest => step == null;

  /// `ryy`: a rest nobody sees, i.e. a [Space].
  bool invisible = false;

  /// Reciprocal duration (4 = quarter), 0 = breve, -1 = long, -2 = maxima;
  /// null when the token has none (a grace note, or a chord tone after the
  /// first).
  int? reciprocal;

  /// The `%` numerator of a rational duration (`3%2` = 2/3 of a whole).
  int ratio = 1;

  int dots = 0;
  bool grace = false;

  TieType? tie;
  final List<SlurEvent> slurs = [];
  int beamStarts = 0;
  int beamEnds = 0;
  final List<ArticulationType> articulations = [];
  final List<Ornament> ornaments = [];
  bool breath = false;
  bool sforzando = false;

  /// The duration the token spells, in whole notes, or null.
  HumRational? get duration {
    final r = reciprocal;
    if (r == null) return null;
    final HumRational base;
    if (r == 0) {
      base = HumRational(2 * ratio);
    } else if (r == -1) {
      base = HumRational(4 * ratio);
    } else if (r == -2) {
      base = HumRational(8 * ratio);
    } else {
      base = HumRational(ratio, r);
    }
    if (dots == 0) return base;
    // 1 + 1/2 + ... + 1/2^dots = 2 - 1/2^dots
    final factor = HumRational((1 << (dots + 1)) - 1, 1 << dots);
    return base * factor;
  }
}

/// Parses one space-free **kern subtoken. Unknown signifiers are skipped:
/// a layout or user-defined mark must not cost the note.
KernNoteToken parseKernSubtoken(String token) {
  final note = KernNoteToken();
  var i = 0;
  var slurDepth = 0; // pending `&` elision marks
  final n = token.length;
  int? pitchChar;
  var pitchCount = 0;
  var lastSignifier = '';
  var rest = false;
  while (i < n) {
    final ch = token[i];
    final code = token.codeUnitAt(i);
    // Digits: the reciprocal duration, then an optional `%` ratio.
    if (code >= 0x30 && code <= 0x39) {
      var j = i;
      while (j < n && token.codeUnitAt(j) >= 0x30 && token.codeUnitAt(j) <= 0x39) {
        j++;
      }
      final digits = token.substring(i, j);
      if (note.reciprocal == null) {
        if (RegExp(r'^0+$').hasMatch(digits)) {
          note.reciprocal = switch (digits.length) {
            1 => 0,
            2 => -1,
            _ => -2,
          };
        } else {
          final value = digits.length > 6 ? null : int.tryParse(digits);
          if (value == null || value > kernMaxReciprocal) {
            throw FormatException(
              '**kern duration "$digits" is out of range in "$token".',
            );
          }
          note.reciprocal = value;
        }
        if (j < n && token[j] == '%') {
          var k = j + 1;
          while (k < n &&
              token.codeUnitAt(k) >= 0x30 &&
              token.codeUnitAt(k) <= 0x39) {
            k++;
          }
          final ratio = k - j - 1 > 6
              ? null
              : int.tryParse(token.substring(j + 1, k));
          if (ratio == null || ratio == 0 || ratio > kernMaxReciprocal) {
            throw FormatException('**kern rational duration in "$token".');
          }
          note.ratio = ratio;
          j = k;
        }
      }
      i = j;
      lastSignifier = 'dur';
      continue;
    }
    switch (ch) {
      case '.':
        if (note.dots < kernMaxDots) note.dots++;
      case 'a' || 'b' || 'c' || 'd' || 'e' || 'f' || 'g':
      case 'A' || 'B' || 'C' || 'D' || 'E' || 'F' || 'G':
        if (pitchChar == null || pitchChar == code) {
          pitchChar = code;
          pitchCount++;
        }
        lastSignifier = 'pitch';
      case 'r':
        // `rr` (a whole-bar rest) is still a rest; letters before the `r`
        // only place it on the staff.
        rest = true;
        lastSignifier = 'rest';
      case '#':
        note.alter++;
        lastSignifier = 'acc';
      case '-':
        note.alter--;
        lastSignifier = 'acc';
      case 'n':
        note.explicitAccidental = true;
        lastSignifier = 'acc';
      case 'X':
        if (lastSignifier == 'acc') note.explicitAccidental = true;
      case 'y':
        if (i + 1 < n && token[i + 1] == 'y') {
          note.invisible = true;
          i++;
        } else if (lastSignifier == 'acc') {
          note.explicitAccidental = false;
        }
      case 'q':
      case 'Q':
        note.grace = true;
      case '[':
        note.tie = TieType.start;
      case '_':
        note.tie = TieType.inner;
      case ']':
        note.tie = TieType.end;
      case '&':
        slurDepth++;
        i++;
        continue;
      case '(':
        note.slurs.add(SlurEvent(number: 1 + slurDepth, type: SlurType.start));
      case ')':
        note.slurs.add(SlurEvent(number: 1 + slurDepth, type: SlurType.end));
      case '{':
        note.slurs.add(
          SlurEvent(number: kernPhraseSlurBase + slurDepth, type: SlurType.start),
        );
      case '}':
        note.slurs.add(
          SlurEvent(number: kernPhraseSlurBase + slurDepth, type: SlurType.end),
        );
      case 'L':
        note.beamStarts++;
      case 'J':
        note.beamEnds++;
      case '\'':
        if (i + 1 < n && token[i + 1] == '\'') {
          // `''`: staccatissimo in some encodings.
          note.articulations.add(ArticulationType.staccatissimo);
          i++;
        } else {
          note.articulations.add(ArticulationType.staccato);
        }
        lastSignifier = 'art';
      case '`':
        note.articulations.add(ArticulationType.staccatissimo);
        lastSignifier = 'art';
      case '~':
        note.articulations.add(ArticulationType.tenuto);
        lastSignifier = 'art';
      case '^':
        if (i + 1 < n && token[i + 1] == '^') {
          note.articulations.add(ArticulationType.strongAccent);
          i++;
        } else {
          note.articulations.add(ArticulationType.accent);
        }
        lastSignifier = 'art';
      case '"':
        note.articulations.add(ArticulationType.pizzicato);
        lastSignifier = 'art';
      case 'v':
        note.articulations.add(ArticulationType.upBow);
        lastSignifier = 'art';
      case 'u':
        note.articulations.add(ArticulationType.downBow);
        lastSignifier = 'art';
      case 'o':
        note.articulations.add(ArticulationType.harmonics);
        lastSignifier = 'art';
      case 'z':
        note.sforzando = true;
        if (i + 1 < n && token[i + 1] == 'z') i++;
      case ',':
        note.breath = true;
      case ';':
        note.ornaments.add(Ornament(type: OrnamentType.fermata));
        lastSignifier = 'fermata';
      case ':':
        note.ornaments.add(Ornament(type: OrnamentType.arpeggio));
      case 'T' || 't':
        if (!note.ornaments.any((o) => o.type == OrnamentType.trill)) {
          note.ornaments.add(Ornament(type: OrnamentType.trill));
        }
        lastSignifier = 'orn';
      case 'M' || 'm':
        note.ornaments.add(Ornament(type: OrnamentType.mordent));
        lastSignifier = 'orn';
      case 'W' || 'w':
        note.ornaments.add(Ornament(type: OrnamentType.invertedMordent));
        lastSignifier = 'orn';
      case 'S':
        note.ornaments.add(Ornament(type: OrnamentType.turn));
        lastSignifier = 'orn';
      case r'$':
        note.ornaments.add(Ornament(type: OrnamentType.turnInverted));
        lastSignifier = 'orn';
      case '<':
        // Placement below for the preceding articulation or fermata.
        if (lastSignifier == 'fermata' && note.ornaments.isNotEmpty) {
          note.ornaments
            ..removeLast()
            ..add(Ornament(type: OrnamentType.fermataBelow));
        }
      default:
        // Stems (`/`, `\`), partial beams (`K`, `k`), editorial marks
        // (`x`), user signifiers and layout marks: not modelled here.
        break;
    }
    i++;
  }
  if (!rest && pitchChar != null) {
    final lower = pitchChar >= 0x61;
    note.step = String.fromCharCode(lower ? pitchChar - 0x20 : pitchChar);
    note.octave = lower ? 3 + pitchCount : 4 - pitchCount;
    if (note.octave < -1 || note.octave > 10) {
      throw FormatException('**kern pitch out of range in "$token".');
    }
  }
  if (note.alter.abs() > 3) {
    throw FormatException('**kern accidental out of range in "$token".');
  }
  return note;
}

/// Slur numbers at or above this come from phrase marks (`{` `}`), so a
/// phrase never pairs with a slur.
const int kernPhraseSlurBase = 101;

/// The parsed pieces of one whole **kern data token.
class KernEventToken {
  KernEventToken(this.notes);

  /// One entry per subtoken; a chord has several, a rest one.
  final List<KernNoteToken> notes;

  bool get isRest => notes.every((n) => n.isRest);
  bool get isGrace => notes.any((n) => n.grace);

  /// The duration of the event: the first subtoken that spells one.
  HumRational? get duration {
    for (final n in notes) {
      final d = n.duration;
      if (d != null) return d;
    }
    return null;
  }

  KernNoteToken? get first => notes.isEmpty ? null : notes.first;
}

/// Splits a **kern data token into subtokens and parses each.
KernEventToken parseKernToken(String token) => KernEventToken([
  for (final part in token.split(' '))
    if (part.isNotEmpty) parseKernSubtoken(part),
]);

// ------------------------------------------------------------------ writing

/// The **kern spelling of [pitch]: letters for step and octave, then the
/// alteration. [explicit] appends `X` to a sharp/flat (or writes `n` for a
/// natural), which shows it whatever the key says.
String kernPitch(Pitch pitch, {required bool explicit}) {
  final step = pitch.step;
  final octave = pitch.octave;
  final StringBuffer out = StringBuffer();
  if (octave >= 4) {
    out.write(step.toLowerCase() * (octave - 3));
  } else {
    out.write(step.toUpperCase() * (4 - octave));
  }
  final alter = pitch.alter.round();
  if (alter > 0) {
    out.write('#' * alter);
  } else if (alter < 0) {
    out.write('-' * -alter);
  }
  if (explicit) out.write(alter == 0 ? 'n' : 'X');
  return out.toString();
}

/// The reciprocal spelling of a duration of [value] whole notes with [dots]
/// dots already applied: the undotted value is written (`12`, `3%2`, `0`).
String kernReciprocal(HumRational undotted) {
  final n = undotted.numerator;
  final d = undotted.denominator;
  if (d == 1 && n == 2) return '0';
  if (d == 1 && n == 4) return '00';
  if (d == 1 && n == 8) return '000';
  if (n == 1) return '$d';
  return '$d%$n';
}

/// Whole-note value of [type], exact.
HumRational durationTypeValue(DurationType type) => switch (type) {
  DurationType.maxima => HumRational(8),
  DurationType.long => HumRational(4),
  DurationType.breve => HumRational(2),
  DurationType.whole => HumRational(1),
  DurationType.half => HumRational(1, 2),
  DurationType.quarter => HumRational(1, 4),
  DurationType.eighth => HumRational(1, 8),
  DurationType.sixteenth => HumRational(1, 16),
  DurationType.thirtySecond => HumRational(1, 32),
  DurationType.sixtyFourth => HumRational(1, 64),
  DurationType.oneHundredTwentyEighth => HumRational(1, 128),
  DurationType.twoHundredFiftySixth => HumRational(1, 256),
  DurationType.fiveHundredTwelfth => HumRational(1, 512),
  DurationType.thousandTwentyFourth => HumRational(1, 1024),
  DurationType.twoThousandFortyEighth => HumRational(1, 2048),
};

/// The [DurationType] worth [value] whole notes, or null when no type is.
DurationType? durationTypeOf(HumRational value) {
  for (final type in DurationType.values) {
    if (durationTypeValue(type) == value) return type;
  }
  return null;
}

/// Dotted factor 2 - 1/2^dots.
HumRational dotFactor(int dots) =>
    HumRational((1 << (dots + 1)) - 1, 1 << dots);

/// Splits a sounding duration into a written type, dots and the tuplet
/// ratio (actual:normal, 1:1 for none) that spell it. Null when nothing up
/// to [kernMaxDots] dots does.
({DurationType type, int dots, int actual, int normal})? spellDuration(
  HumRational value,
) {
  if (!value.isPositive) return null;
  // Odd part of the denominator: the tuplet's actual count.
  var odd = value.denominator;
  while (odd.isEven) {
    odd ~/= 2;
  }
  var actual = 1;
  var normal = 1;
  var written = value;
  if (odd > 1) {
    actual = odd;
    normal = 1;
    while (normal * 2 < actual) {
      normal *= 2;
    }
    written = value * HumRational(actual, normal);
  }
  for (var dots = 0; dots <= 3; dots++) {
    final base = written / dotFactor(dots);
    final type = durationTypeOf(base);
    if (type != null) {
      return (type: type, dots: dots, actual: actual, normal: normal);
    }
  }
  return null;
}

// --------------------------------------------------------- signifier tables

/// **kern signifier of an articulation, or null when **kern has none.
String? kernArticulation(ArticulationType type) => switch (type) {
  ArticulationType.staccato => "'",
  ArticulationType.staccatissimo => '`',
  ArticulationType.accent => '^',
  ArticulationType.strongAccent => '^^',
  ArticulationType.marcato => '^^',
  ArticulationType.tenuto => '~',
  ArticulationType.portato => "~'",
  ArticulationType.pizzicato => '"',
  ArticulationType.upBow => 'v',
  ArticulationType.downBow => 'u',
  ArticulationType.harmonics => 'o',
  _ => null,
};

/// **kern signifier of an ornament, or null when **kern has none.
String? kernOrnament(OrnamentType type) => switch (type) {
  OrnamentType.trill ||
  OrnamentType.trillFlat ||
  OrnamentType.trillNatural ||
  OrnamentType.trillSharp ||
  OrnamentType.shortTrill => 'T',
  OrnamentType.mordent => 'M',
  OrnamentType.invertedMordent || OrnamentType.pralltriller => 'W',
  OrnamentType.turn => 'S',
  OrnamentType.turnInverted || OrnamentType.invertedTurn => r'$',
  OrnamentType.fermata => ';',
  OrnamentType.fermataBelow => ';<',
  OrnamentType.arpeggio => ':',
  _ => null,
};

/// The **kern clef interpretation (without `*clef`) of [clef].
String kernClef(Clef clef) => switch (clef.clefType) {
  ClefType.treble => 'G2',
  ClefType.treble8va => 'G^2',
  ClefType.treble8vb => 'Gv2',
  ClefType.treble15ma => 'G^^2',
  ClefType.treble15mb => 'Gvv2',
  ClefType.bass => 'F4',
  ClefType.bassThirdLine => 'F3',
  ClefType.bass8va => 'F^4',
  ClefType.bass8vb => 'Fv4',
  ClefType.bass15ma => 'F^^4',
  ClefType.bass15mb => 'Fvv4',
  ClefType.soprano => 'C1',
  ClefType.mezzoSoprano => 'C2',
  ClefType.alto => 'C3',
  ClefType.tenor => 'C4',
  ClefType.baritone => 'C5',
  ClefType.c8vb => 'Cv3',
  ClefType.percussion || ClefType.percussion2 => 'X',
  ClefType.tab6 || ClefType.tab4 => 'TAB',
};

/// The clef of a `*clef` interpretation body (`G2`, `Fv4`, `X`), or null.
Clef? clefFromKern(String body) {
  if (body == 'X' || body == 'perc') return Clef(clefType: ClefType.percussion);
  if (body == 'TAB' || body == 'Tab') return Clef(clefType: ClefType.tab6);
  final m = RegExp(r'^([GFC])((?:v|\^)*)([1-5])?$').firstMatch(body);
  if (m == null) return null;
  final shape = m.group(1)!;
  final octave = m.group(2)!;
  final line = int.tryParse(m.group(3) ?? '') ?? (shape == 'G' ? 2 : (shape == 'F' ? 4 : 3));
  final down = 'v'.allMatches(octave).length;
  final up = '^'.allMatches(octave).length;
  final shift = up - down;
  switch (shape) {
    case 'G':
      return Clef(
        clefType: switch (shift) {
          1 => ClefType.treble8va,
          -1 => ClefType.treble8vb,
          2 => ClefType.treble15ma,
          -2 => ClefType.treble15mb,
          _ => ClefType.treble,
        },
      );
    case 'F':
      if (line == 3) return Clef(clefType: ClefType.bassThirdLine);
      return Clef(
        clefType: switch (shift) {
          1 => ClefType.bass8va,
          -1 => ClefType.bass8vb,
          2 => ClefType.bass15ma,
          -2 => ClefType.bass15mb,
          _ => ClefType.bass,
        },
      );
    default:
      if (shift < 0) return Clef(clefType: ClefType.c8vb);
      return Clef(
        clefType: switch (line) {
          1 => ClefType.soprano,
          2 => ClefType.mezzoSoprano,
          4 => ClefType.tenor,
          5 => ClefType.baritone,
          _ => ClefType.alto,
        },
      );
  }
}

const _sharpOrder = ['f', 'c', 'g', 'd', 'a', 'e', 'b'];
const _flatOrder = ['b', 'e', 'a', 'd', 'g', 'c', 'f'];

/// `*k[...]` body for a key of [count] fifths.
String kernKeySignature(int count) {
  final c = count.clamp(-7, 7);
  if (c > 0) return [for (var i = 0; i < c; i++) '${_sharpOrder[i]}#'].join();
  return [for (var i = 0; i < -c; i++) '${_flatOrder[i]}-'].join();
}

/// Fifths of a `*k[...]` body: sharps minus flats.
int keySignatureFromKern(String body) {
  final sharps = '#'.allMatches(body).length;
  final flats = '-'.allMatches(body).length;
  return (sharps - flats).clamp(-7, 7);
}

/// **dynam token of a dynamic, or null.
String? kernDynamic(Dynamic d) {
  if (d.isHairpin) {
    return switch (d.type) {
      DynamicType.crescendo => '<',
      DynamicType.diminuendo => '>',
      _ => null,
    };
  }
  return switch (d.type) {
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
    _ => d.customText == null || d.customText!.isEmpty
        ? null
        : d.customText!.replaceAll(RegExp(r'\s'), '_'),
  };
}

/// The dynamic of a **dynam token, or null for a hairpin end or noise.
Dynamic? dynamicFromKern(String token) {
  switch (token) {
    case '<':
      return Dynamic(type: DynamicType.crescendo, isHairpin: true);
    case '>':
      return Dynamic(type: DynamicType.diminuendo, isHairpin: true);
    case '[' || ']' || '(' || ')' || '.':
      return null;
  }
  final type = switch (token) {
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
    'sfz' || 'sf' || 'fz' || 'z' => DynamicType.sforzando,
    'sffz' => DynamicType.sforzandoFF,
    'sfp' => DynamicType.sforzandoPiano,
    'sfpp' => DynamicType.sforzandoPianissimo,
    'rfz' || 'rf' => DynamicType.rinforzando,
    'fp' => DynamicType.fortePiano,
    'n' => DynamicType.niente,
    _ => null,
  };
  if (type != null) return Dynamic(type: type);
  final text = token.replaceAll('_', ' ').trim();
  if (text.isEmpty) return null;
  return Dynamic(type: DynamicType.custom, customText: text);
}

/// Escapes text for a layout parameter value (`!LO:TX:t=`): colons and
/// line breaks would end the parameter or the record.
String kernLayoutText(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll(':', '&colon;')
    .replaceAll('\t', ' ')
    .replaceAll('\r\n', '\n')
    .replaceAll('\n', r'\n');

/// The inverse of [kernLayoutText].
String kernLayoutTextDecode(String text) => text
    .replaceAll(r'\n', '\n')
    .replaceAll('&colon;', ':')
    .replaceAll('&amp;', '&');

/// Escapes a value written into an interpretation or reference record
/// (instrument names, titles): no tabs, line breaks as `\n`.
String kernRecordText(String text) => text
    .replaceAll('\t', ' ')
    .replaceAll('\r\n', '\n')
    .replaceAll('\n', r'\n');

/// The inverse of [kernRecordText].
String kernRecordTextDecode(String text) => text.replaceAll(r'\n', '\n');
