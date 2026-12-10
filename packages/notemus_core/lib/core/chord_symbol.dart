// lib/core/chord_symbol.dart
//
// Chord symbols of lead sheets and songbooks ("Cmaj7", "F#m7b5/E", "N.C.").
//
// The vocabulary of chord qualities is the one MusicXML `<kind>` defines, so
// every format maps onto it: a chord symbol is a root, a kind, a list of
// added, altered or omitted degrees and an optional bass. The text a
// renderer prints is built from those parts in the house style of the theme
// (Gould, *Behind Bars*, "Chord symbols"), so a score can be read in one
// style and printed in another.

import 'tablature.dart';
import 'text.dart';

/// A spelled pitch class: a chord's root or bass (`F`, `B♭`, `C♯`).
class ChordStep {
  /// The letter, `A` to `G`.
  final String step;

  /// Semitones of alteration: -1 flat, 1 sharp, -2 / 2 double.
  final int alter;

  const ChordStep(this.step, [this.alter = 0]);

  static const List<String> _letters = ['C', 'D', 'E', 'F', 'G', 'A', 'B'];
  static const List<int> _semitones = [0, 2, 4, 5, 7, 9, 11];

  /// Pitch class, 0 (C) to 11 (B).
  int get pitchClass {
    final i = _letters.indexOf(step);
    return ((i < 0 ? 0 : _semitones[i]) + alter) % 12;
  }

  /// Reads a root or bass: a letter then `b`, `♭`, `#`, `♯`, `x` or `𝄪`
  /// (also `bb` / `##`). Returns null for anything else. [rest] receives
  /// the unread remainder.
  static ChordStep? read(String text, {void Function(String rest)? rest}) {
    if (text.isEmpty) return null;
    final letter = text[0].toUpperCase();
    if (!_letters.contains(letter) || text[0] != letter) return null;
    var alter = 0;
    var i = 1;
    while (i < text.length) {
      final c = text[i];
      if (c == 'b' || c == '♭') {
        // "Cb" is C flat, but "Cbass"? Never a chord: accept.
        alter--;
      } else if (c == '#' || c == '♯') {
        alter++;
      } else if (c == '𝄪') {
        alter += 2;
      } else if (c == '𝄫') {
        alter -= 2;
      } else {
        break;
      }
      i++;
      if (alter.abs() > 2) return null;
    }
    rest?.call(text.substring(i));
    return ChordStep(letter, alter);
  }

  /// Parses a whole string as a step, or null.
  static ChordStep? tryParse(String text) {
    String? left;
    final s = read(text.trim(), rest: (r) => left = r);
    return s != null && left!.isEmpty ? s : null;
  }

  /// The step moved by [diatonic] letters and [chromatic] semitones (a major
  /// third up is `transposed(2, 4)`), spelled with the letter the interval
  /// asks for.
  ChordStep transposed(int diatonic, int chromatic) {
    final i = _letters.indexOf(step);
    if (i < 0) return this;
    final j = i + diatonic;
    final letter = _letters[j % 7];
    final target = (pitchClass + chromatic) % 12;
    final natural = _semitones[j % 7];
    var a = (target - natural) % 12;
    if (a > 6) a -= 12;
    return ChordStep(letter, a);
  }

  /// `C`, `Bb`, `F#`: ASCII accidentals.
  @override
  String toString() =>
      step + (alter > 0 ? '#' * alter : (alter < 0 ? 'b' * -alter : ''));

  @override
  bool operator ==(Object other) =>
      other is ChordStep && other.step == step && other.alter == alter;

  @override
  int get hashCode => Object.hash(step, alter);
}

/// The quality of a chord symbol: the values of MusicXML `<kind>`.
enum ChordKind {
  major('major'),
  minor('minor'),
  augmented('augmented'),
  diminished('diminished'),
  dominant('dominant'),
  majorSeventh('major-seventh'),
  minorSeventh('minor-seventh'),
  diminishedSeventh('diminished-seventh'),
  augmentedSeventh('augmented-seventh'),
  halfDiminished('half-diminished'),
  majorMinor('major-minor'),
  majorSixth('major-sixth'),
  minorSixth('minor-sixth'),
  dominantNinth('dominant-ninth'),
  majorNinth('major-ninth'),
  minorNinth('minor-ninth'),
  dominant11th('dominant-11th'),
  major11th('major-11th'),
  minor11th('minor-11th'),
  dominant13th('dominant-13th'),
  major13th('major-13th'),
  minor13th('minor-13th'),
  suspendedSecond('suspended-second'),
  suspendedFourth('suspended-fourth'),
  neapolitan('Neapolitan'),
  italian('Italian'),
  french('French'),
  german('German'),
  pedal('pedal'),
  power('power'),
  tristan('Tristan'),
  other('other'),
  none('none');

  const ChordKind(this.musicXml);

  /// The MusicXML `<kind>` value.
  final String musicXml;

  /// The kind for a MusicXML `<kind>` value, or null.
  static ChordKind? fromMusicXml(String value) {
    final v = value.trim();
    for (final k in values) {
      if (k.musicXml == v) return k;
    }
    // MusicXML 1.0 spellings and common case slips.
    final lower = v.toLowerCase();
    for (final k in values) {
      if (k.musicXml.toLowerCase() == lower) return k;
    }
    return switch (lower) {
      '9th' || 'dominant-9th' => ChordKind.dominantNinth,
      'major-9th' => ChordKind.majorNinth,
      'minor-9th' => ChordKind.minorNinth,
      'min' => ChordKind.minor,
      'maj' => ChordKind.major,
      'dim' => ChordKind.diminished,
      'aug' => ChordKind.augmented,
      _ => null,
    };
  }

  /// Whether the chord has a minor third.
  bool get isMinor => const {
    ChordKind.minor,
    ChordKind.minorSeventh,
    ChordKind.majorMinor,
    ChordKind.minorSixth,
    ChordKind.minorNinth,
    ChordKind.minor11th,
    ChordKind.minor13th,
  }.contains(this);
}

/// What a [ChordDegree] does to the chord.
enum ChordDegreeType {
  /// An added note (`add9`).
  add,

  /// A chord note raised or lowered (`♭5`, `♯9` of a dominant ninth).
  alter,

  /// An omitted note (`no3`).
  subtract,
}

/// A degree added to, altered in or removed from a chord (MusicXML
/// `<degree>`). [alter] is counted from the major or perfect interval of the
/// degree over the root: `♭9` is `ChordDegree(9, -1)`, `♭7` is `(7, -1)`.
class ChordDegree {
  final int value;
  final int alter;
  final ChordDegreeType type;

  const ChordDegree(
    this.value, [
    this.alter = 0,
    this.type = ChordDegreeType.alter,
  ]);

  const ChordDegree.add(this.value, [this.alter = 0])
    : type = ChordDegreeType.add;

  const ChordDegree.subtract(this.value)
    : alter = 0,
      type = ChordDegreeType.subtract;

  /// `b9`, `#11`, `add9`, `no3`.
  @override
  String toString() {
    final acc = alter > 0 ? '#' * alter : (alter < 0 ? 'b' * -alter : '');
    return switch (type) {
      ChordDegreeType.add => 'add$acc$value',
      ChordDegreeType.alter => '$acc$value',
      ChordDegreeType.subtract => 'no$value',
    };
  }

  @override
  bool operator ==(Object other) =>
      other is ChordDegree &&
      other.value == value &&
      other.alter == alter &&
      other.type == type;

  @override
  int get hashCode => Object.hash(value, alter, type);
}

/// A chord symbol above the staff: "C", "Gm7", "B♭maj7(♯11)/D", "N.C.".
///
/// It is a [MusicText] of [TextType.chord], so code that reads chord symbols
/// as text keeps working: [text] is the symbol spelled in ASCII ([toText]),
/// or the literal text when the source wrote something that is not a chord
/// symbol ("Intro", "(break)"), in which case [root] is null.
///
/// Like every direction it is written in a measure before the note, chord
/// or rest it stands over. [offset] places it elsewhere in the bar: a chord
/// change in the middle of a long note.
///
/// ```dart
/// ChordSymbol(root: ChordStep('C'), kind: ChordKind.majorSeventh)
/// ChordSymbol.parse('F#m7b5/E')
/// ChordSymbol.noChord()
/// ```
class ChordSymbol extends MusicText {
  /// The root, or null for "no chord" and for literal text.
  final ChordStep? root;

  /// The quality.
  final ChordKind kind;

  /// Added, altered and omitted degrees, in the order they are written.
  final List<ChordDegree> degrees;

  /// The bass of a slash chord (`C/E`), or null.
  final ChordStep? bass;

  /// The text the source prints for the quality (MusicXML `kind@text`, a
  /// MuseScore name it could not reduce to a kind): when set, it is printed
  /// after the root instead of the theme's spelling of [kind].
  final String? kindText;

  /// Where the symbol stands, in whole notes from the start of the measure
  /// (beat 3 of a 4/4 bar is 0.5), when that is not the start of the note it
  /// is written before. Null: over that note.
  final double? offset;

  /// The source's own text, when it is not a chord symbol at all (a
  /// literal): printed as it is.
  final String? literal;

  ChordSymbol({
    this.root,
    this.kind = ChordKind.major,
    this.degrees = const [],
    this.bass,
    this.kindText,
    this.offset,
    this.literal,
    super.chordShape,
    super.placement,
    super.fontFamily,
    super.fontSize,
    super.visible,
  }) : super(
         text:
             literal ??
             _format(root, kind, degrees, bass, kindText, root == null),
         type: TextType.chord,
       );

  /// The "no chord" mark (N.C.).
  ChordSymbol.noChord({
    double? offset,
    TextPlacement placement = TextPlacement.above,
    bool visible = true,
  }) : this(
         kind: ChordKind.none,
         offset: offset,
         placement: placement,
         visible: visible,
       );

  /// Whether this is the "no chord" mark.
  bool get isNoChord => root == null && literal == null;

  /// Whether this is literal text, not a chord.
  bool get isLiteral => literal != null;

  /// A copy with the given fields replaced.
  ChordSymbol copyWith({
    ChordStep? root,
    ChordKind? kind,
    List<ChordDegree>? degrees,
    ChordStep? bass,
    bool clearBass = false,
    String? kindText,
    bool clearKindText = false,
    double? offset,
    bool clearOffset = false,
    ChordShape? chordShape,
    bool clearChordShape = false,
    TextPlacement? placement,
    bool? visible,
  }) => ChordSymbol(
    root: root ?? this.root,
    kind: kind ?? this.kind,
    degrees: degrees ?? this.degrees,
    bass: clearBass ? null : (bass ?? this.bass),
    kindText: clearKindText ? null : (kindText ?? this.kindText),
    offset: clearOffset ? null : (offset ?? this.offset),
    literal: literal,
    chordShape: clearChordShape ? null : (chordShape ?? this.chordShape),
    placement: placement ?? this.placement,
    fontFamily: fontFamily,
    fontSize: fontSize,
    visible: visible ?? this.visible,
  );

  /// The symbol transposed by [diatonic] letters and [chromatic] semitones:
  /// root and bass respelled, the quality kept. A fretted [chordShape] no
  /// longer fits and is dropped.
  ChordSymbol transposed(int diatonic, int chromatic) {
    if (root == null && bass == null) return this;
    return ChordSymbol(
      root: root?.transposed(diatonic, chromatic),
      kind: kind,
      degrees: degrees,
      bass: bass?.transposed(diatonic, chromatic),
      kindText: kindText,
      offset: offset,
      literal: literal,
      placement: placement,
      fontFamily: fontFamily,
      fontSize: fontSize,
      visible: visible,
    );
  }

  /// The ASCII spelling of the quality and degrees, after the root:
  /// `maj7`, `m7b5`, `7(b9,#11)`, `sus4`.
  String get suffix => _suffix(kind, degrees, kindText);

  /// The ASCII spelling of the whole symbol (what [text] holds).
  String toText() => text;

  static String _format(
    ChordStep? root,
    ChordKind kind,
    List<ChordDegree> degrees,
    ChordStep? bass,
    String? kindText,
    bool noRoot,
  ) {
    if (noRoot) return kindText ?? 'N.C.';
    final b = StringBuffer('$root')..write(_suffix(kind, degrees, kindText));
    if (bass != null) b.write('/$bass');
    return b.toString();
  }

  /// ASCII spelling of each kind (the format every text-based format reads).
  static const Map<ChordKind, String> asciiKinds = {
    ChordKind.major: '',
    ChordKind.minor: 'm',
    ChordKind.augmented: '+',
    ChordKind.diminished: 'dim',
    ChordKind.dominant: '7',
    ChordKind.majorSeventh: 'maj7',
    ChordKind.minorSeventh: 'm7',
    ChordKind.diminishedSeventh: 'dim7',
    ChordKind.augmentedSeventh: '+7',
    ChordKind.halfDiminished: 'm7b5',
    ChordKind.majorMinor: 'm(maj7)',
    ChordKind.majorSixth: '6',
    ChordKind.minorSixth: 'm6',
    ChordKind.dominantNinth: '9',
    ChordKind.majorNinth: 'maj9',
    ChordKind.minorNinth: 'm9',
    ChordKind.dominant11th: '11',
    ChordKind.major11th: 'maj11',
    ChordKind.minor11th: 'm11',
    ChordKind.dominant13th: '13',
    ChordKind.major13th: 'maj13',
    ChordKind.minor13th: 'm13',
    ChordKind.suspendedSecond: 'sus2',
    ChordKind.suspendedFourth: 'sus4',
    ChordKind.neapolitan: 'N6',
    ChordKind.italian: 'It+6',
    ChordKind.french: 'Fr+6',
    ChordKind.german: 'Ger+6',
    ChordKind.pedal: 'ped',
    ChordKind.power: '5',
    ChordKind.tristan: 'Tristan',
    ChordKind.other: '',
    ChordKind.none: '',
  };

  static String _suffix(
    ChordKind kind,
    List<ChordDegree> degrees,
    String? kindText,
  ) {
    var head = kindText ?? asciiKinds[kind] ?? '';
    final rest = [...degrees];
    if (kindText == null && _isSus(kind)) {
      final ext = susExtension(rest);
      if (ext != null) head = '$ext$head';
    }
    // "6/9" is a sixth chord with an added ninth.
    if (kindText == null &&
        (kind == ChordKind.majorSixth || kind == ChordKind.minorSixth) &&
        rest.isNotEmpty &&
        rest.first == const ChordDegree.add(9)) {
      head = '$head/9';
      rest.removeAt(0);
    }
    final alters = [
      for (final d in rest)
        if (d.type == ChordDegreeType.alter) d,
    ];
    final out = StringBuffer(head);
    if (alters.length == 1) {
      out.write(alters.single);
    } else if (alters.length > 1) {
      out.write('(${alters.join(',')})');
    }
    for (final d in rest) {
      if (d.type != ChordDegreeType.alter) out.write(d);
    }
    return out.toString();
  }

  static bool _isSus(ChordKind k) =>
      k == ChordKind.suspendedFourth || k == ChordKind.suspendedSecond;

  /// The extension a suspended chord is named by ("7sus4", "9sus4",
  /// "13sus4"): its added minor seventh with the ninth and thirteenth added
  /// over it. Removes those degrees from [degrees]; null when there is no
  /// added seventh.
  static int? susExtension(List<ChordDegree> degrees) {
    if (!degrees.remove(const ChordDegree.add(7, -1))) return null;
    if (degrees.contains(const ChordDegree.add(13)) &&
        degrees.contains(const ChordDegree.add(9))) {
      degrees
        ..remove(const ChordDegree.add(13))
        ..remove(const ChordDegree.add(9));
      return 13;
    }
    if (degrees.remove(const ChordDegree.add(9))) return 9;
    return 7;
  }

  /// Reads a chord symbol written as text: `C`, `Cm7`, `F#m7b5`, `Bbmaj7`,
  /// `CΔ7`, `C°7`, `Cø7`, `C7(b9,#11)`, `C7sus4`, `C/E`, `C6/9`, `Cadd9`,
  /// `Cm(maj7)`, `C+`, `C5`, `N.C.`. Text that does not start with a root
  /// is kept as a literal; a root followed by something unreadable keeps the
  /// root with that text as [kindText].
  static ChordSymbol parse(
    String source, {
    double? offset,
    ChordShape? chordShape,
    TextPlacement placement = TextPlacement.above,
    bool visible = true,
  }) {
    final text = source.trim();
    final nc = text.toUpperCase().replaceAll(' ', '');
    if (nc == 'N.C.' || nc == 'NC' || nc == 'N.C' || nc == 'N/C') {
      return ChordSymbol.noChord(
        offset: offset,
        placement: placement,
        visible: visible,
      );
    }
    String rest = '';
    final root = ChordStep.read(text, rest: (r) => rest = r);
    if (root == null) {
      return ChordSymbol(
        literal: text,
        offset: offset,
        chordShape: chordShape,
        placement: placement,
        visible: visible,
      );
    }
    // Bass: the last "/X" that names a note.
    ChordStep? bass;
    final slash = rest.lastIndexOf('/');
    if (slash >= 0) {
      final b = ChordStep.tryParse(rest.substring(slash + 1));
      if (b != null) {
        bass = b;
        rest = rest.substring(0, slash);
      }
    }
    final quality = _readQuality(rest);
    if (quality == null) {
      return ChordSymbol(
        root: root,
        kind: ChordKind.other,
        kindText: rest,
        bass: bass,
        offset: offset,
        chordShape: chordShape,
        placement: placement,
        visible: visible,
      );
    }
    return ChordSymbol(
      root: root,
      kind: quality.kind,
      degrees: quality.degrees,
      kindText: quality.kindText,
      bass: bass,
      offset: offset,
      chordShape: chordShape,
      placement: placement,
      visible: visible,
    );
  }

  /// Quality spellings, longest first so `maj7` wins over `m`.
  static final List<(String, ChordKind)> _qualities = () {
    final list = <(String, ChordKind)>[
      for (final m in ['m', 'mi', 'min', '-'])
        for (final j in ['maj7', 'Maj7', 'M7', 'Δ7', 'Δ', 'ma7', '(maj7)'])
          ('$m$j', ChordKind.majorMinor),
      ('m(M7)', ChordKind.majorMinor),
      ('mMaj7', ChordKind.majorMinor),
      for (final h in ['m7b5', 'm7(b5)', 'mi7b5', 'min7b5', '-7b5', 'ø7', 'ø'])
        (h, ChordKind.halfDiminished),
      for (final d in ['dim7', '°7', 'o7']) (d, ChordKind.diminishedSeventh),
      for (final d in ['dim', '°', 'o']) (d, ChordKind.diminished),
      // "7#5" is a dominant with a raised fifth, as written: a kind of its
      // own only when spelled as one.
      for (final a in ['aug7', '+7', '7+']) (a, ChordKind.augmentedSeventh),
      for (final a in ['aug', '+']) (a, ChordKind.augmented),
      for (final j in ['maj', 'Maj', 'ma', 'M', 'Δ', 'j'])
        for (final (n, k) in const [
          ('13', ChordKind.major13th),
          ('11', ChordKind.major11th),
          ('9', ChordKind.majorNinth),
          ('7', ChordKind.majorSeventh),
        ])
          ('$j$n', k),
      ('Δ', ChordKind.majorSeventh),
      for (final m in ['min', 'mi', 'm', '-'])
        for (final (n, k) in const [
          ('13', ChordKind.minor13th),
          ('11', ChordKind.minor11th),
          ('9', ChordKind.minorNinth),
          ('7', ChordKind.minorSeventh),
          ('6', ChordKind.minorSixth),
          ('', ChordKind.minor),
        ])
          ('$m$n', k),
      ('sus2', ChordKind.suspendedSecond),
      ('sus4', ChordKind.suspendedFourth),
      ('sus', ChordKind.suspendedFourth),
      ('13', ChordKind.dominant13th),
      ('11', ChordKind.dominant11th),
      ('9', ChordKind.dominantNinth),
      ('7', ChordKind.dominant),
      ('6', ChordKind.majorSixth),
      ('5', ChordKind.power),
      ('maj', ChordKind.major),
      ('M', ChordKind.major),
      ('', ChordKind.major),
    ];
    list.sort((a, b) => b.$1.length.compareTo(a.$1.length));
    return list;
  }();

  static ({ChordKind kind, List<ChordDegree> degrees, String? kindText})?
  _readQuality(String text) {
    var s = text.trim();
    if (s.toLowerCase() == 'alt' || s == '7alt') {
      return (kind: ChordKind.dominant, degrees: const [], kindText: '7alt');
    }
    for (final (spelling, kind) in _qualities) {
      if (!s.startsWith(spelling)) continue;
      var rest = s.substring(spelling.length);
      var k = kind;
      final degrees = <ChordDegree>[];
      // An extension before a sus: "7sus4", "9sus4", "13sus4".
      const susFrom = {
        ChordKind.dominant: <ChordDegree>[],
        ChordKind.dominantNinth: [ChordDegree.add(9)],
        ChordKind.dominant11th: [ChordDegree.add(9)],
        ChordKind.dominant13th: [ChordDegree.add(9), ChordDegree.add(13)],
      };
      if (susFrom.containsKey(k) && rest.startsWith('sus')) {
        final sus = rest.startsWith('sus2')
            ? ChordKind.suspendedSecond
            : ChordKind.suspendedFourth;
        rest = rest.substring(rest.startsWith(RegExp('sus[24]')) ? 4 : 3);
        degrees
          ..add(const ChordDegree.add(7, -1))
          ..addAll(susFrom[k]!);
        k = sus;
      }
      // Sixth-nine.
      if (k == ChordKind.majorSixth || k == ChordKind.minorSixth) {
        if (rest.startsWith('/9') || rest.startsWith('9')) {
          rest = rest.substring(rest.startsWith('/') ? 2 : 1);
          degrees.add(const ChordDegree.add(9));
        }
      }
      final more = _readDegrees(rest);
      if (more == null) continue;
      degrees.addAll(more);
      return (kind: k, degrees: degrees, kindText: null);
    }
    return null;
  }

  static final RegExp _degreeToken = RegExp(
    r'^(add|no|omit|sus)?([b#♭♯]{0,2})(2|4|5|6|7|9|11|13|3|1)',
  );

  static List<ChordDegree>? _readDegrees(String text) {
    final out = <ChordDegree>[];
    var s = text.replaceAll(RegExp(r'[()\s,]'), '');
    while (s.isNotEmpty) {
      final m = _degreeToken.firstMatch(s);
      if (m == null) return null;
      final word = m.group(1);
      final acc = m.group(2)!;
      final value = int.parse(m.group(3)!);
      var alter = 0;
      for (final c in acc.split('')) {
        alter += (c == 'b' || c == '♭') ? -1 : 1;
      }
      if (word == 'no' || word == 'omit') {
        out.add(ChordDegree.subtract(value));
      } else if (word == 'add' || word == 'sus') {
        out.add(ChordDegree.add(value, alter));
      } else if (acc.isEmpty) {
        // A bare number after a kind: "C7 9" is an added degree.
        out.add(ChordDegree.add(value));
      } else {
        out.add(ChordDegree(value, alter));
      }
      s = s.substring(m.end);
    }
    return out;
  }
}
