// lib/src/layout/chord_symbol_typesetter.dart
//
// How a chord symbol is printed: which characters, which SMuFL `csym*`
// glyphs, what is set smaller and raised. Pure Dart; the Flutter renderer
// measures and paints the runs this returns.
//
// The conventions (Gould, *Behind Bars*, "Chord symbols"; the SMuFL 1.4
// chord-symbol range U+E870–U+E87F and U+ED60–U+ED6F):
//
// * the root is a capital letter at full size; its accidental is a sign,
//   never a letter "b", set a little smaller beside the letter;
// * the quality (minor, diminished, half-diminished, augmented) follows the
//   root at full size;
// * the extension and everything after it (7, maj7, 9, sus4, added and
//   altered degrees) is set smaller and raised, so the root stays the
//   dominant shape; alterations are bracketed when there are several;
// * a slash chord prints its bass after a slash at full size.

import '../../core/chord_symbol.dart';

/// How the minor quality is printed.
enum ChordMinorSymbol {
  /// `Cm7`
  m,

  /// `Cmin7`
  min,

  /// `Cmi7`
  mi,

  /// `C–7` (SMuFL `csymMinor`), the jazz spelling.
  minus,
}

/// How the major seventh is printed.
enum ChordMajorSeventhSymbol {
  /// `Cmaj7`
  maj,

  /// `Cma7`
  ma,

  /// `CM7`
  capitalM,

  /// `CΔ7` (SMuFL `csymMajorSeventh`).
  triangle,
}

/// One printed piece of a chord symbol.
class ChordRun {
  /// The characters, in the text font. Empty when [glyph] is set.
  final String text;

  /// A SMuFL glyph (`csymAccidentalFlat`, `csymDiminished`...) drawn in the
  /// music font instead of [text].
  final String? glyph;

  /// Smaller and raised (extensions, alterations).
  final bool superscript;

  /// The root's or the bass's accidental: set beside the letter.
  final bool rootAccidental;

  const ChordRun.text(this.text, {this.superscript = false})
    : glyph = null,
      rootAccidental = false;

  const ChordRun.glyph(
    String this.glyph, {
    this.superscript = false,
    this.rootAccidental = false,
  }) : text = '';

  @override
  String toString() => glyph == null ? text : '<$glyph>';
}

/// The house style of the chord symbols. The default is the common
/// "standard" style; [ChordSymbolStyle.jazz] uses the jazz signs.
class ChordSymbolStyle {
  const ChordSymbolStyle({
    this.minor = ChordMinorSymbol.m,
    this.majorSeventh = ChordMajorSeventhSymbol.maj,
    this.diminishedCircle = false,
    this.halfDiminishedCircle = false,
    this.augmentedPlus = true,
    this.superscriptExtensions = true,
    this.parenthesizeAlterations = true,
    this.smuflGlyphs = true,
    this.fontSize = 1.6,
    this.fontFamily,
    this.showDiagrams = true,
    this.diagramWidth = 3.6,
    this.alignOnOneLine = true,
  });

  /// Jazz signs: `C–7`, `CΔ7`, `C°7`, `Cø7`, `C+`.
  const ChordSymbolStyle.jazz({
    this.superscriptExtensions = true,
    this.parenthesizeAlterations = true,
    this.smuflGlyphs = true,
    this.fontSize = 1.6,
    this.fontFamily,
    this.showDiagrams = true,
    this.diagramWidth = 3.6,
    this.alignOnOneLine = true,
  }) : minor = ChordMinorSymbol.minus,
       majorSeventh = ChordMajorSeventhSymbol.triangle,
       diminishedCircle = true,
       halfDiminishedCircle = true,
       augmentedPlus = true;

  /// Spelled-out "classic" style: `Cmin7`, `Cmaj7`, `Cdim7`, `Cmin7(♭5)`,
  /// `Caug`.
  const ChordSymbolStyle.classic({
    this.superscriptExtensions = false,
    this.parenthesizeAlterations = true,
    this.smuflGlyphs = true,
    this.fontSize = 1.6,
    this.fontFamily,
    this.showDiagrams = true,
    this.diagramWidth = 3.6,
    this.alignOnOneLine = true,
  }) : minor = ChordMinorSymbol.min,
       majorSeventh = ChordMajorSeventhSymbol.maj,
       diminishedCircle = false,
       halfDiminishedCircle = false,
       augmentedPlus = false;

  final ChordMinorSymbol minor;
  final ChordMajorSeventhSymbol majorSeventh;

  /// `C°` (true) or `Cdim` (false).
  final bool diminishedCircle;

  /// `Cø7` (true) or `Cm7♭5` (false).
  final bool halfDiminishedCircle;

  /// `C+` (true) or `Caug` (false).
  final bool augmentedPlus;

  /// Extensions and alterations smaller and raised.
  final bool superscriptExtensions;

  /// Two or more alterations in brackets: `C7(♭9♯11)`.
  final bool parenthesizeAlterations;

  /// Accidentals and quality signs from the music font's `csym*` glyphs
  /// (true) or as Unicode characters of the text font.
  final bool smuflGlyphs;

  /// Font size of the root letter, in staff spaces.
  final double fontSize;

  /// Text font of the symbols; null uses the theme's chord or text style.
  final String? fontFamily;

  /// Draw the chord diagram above a symbol that carries a [ChordSymbol.chordShape].
  final bool showDiagrams;

  /// Width of a chord diagram, in staff spaces.
  final double diagramWidth;

  /// The symbols of a system share one baseline where the room allows.
  final bool alignOnOneLine;

  ChordSymbolStyle copyWith({
    ChordMinorSymbol? minor,
    ChordMajorSeventhSymbol? majorSeventh,
    bool? diminishedCircle,
    bool? halfDiminishedCircle,
    bool? augmentedPlus,
    bool? superscriptExtensions,
    bool? parenthesizeAlterations,
    bool? smuflGlyphs,
    double? fontSize,
    String? fontFamily,
    bool? showDiagrams,
    double? diagramWidth,
    bool? alignOnOneLine,
  }) => ChordSymbolStyle(
    minor: minor ?? this.minor,
    majorSeventh: majorSeventh ?? this.majorSeventh,
    diminishedCircle: diminishedCircle ?? this.diminishedCircle,
    halfDiminishedCircle: halfDiminishedCircle ?? this.halfDiminishedCircle,
    augmentedPlus: augmentedPlus ?? this.augmentedPlus,
    superscriptExtensions: superscriptExtensions ?? this.superscriptExtensions,
    parenthesizeAlterations:
        parenthesizeAlterations ?? this.parenthesizeAlterations,
    smuflGlyphs: smuflGlyphs ?? this.smuflGlyphs,
    fontSize: fontSize ?? this.fontSize,
    fontFamily: fontFamily ?? this.fontFamily,
    showDiagrams: showDiagrams ?? this.showDiagrams,
    diagramWidth: diagramWidth ?? this.diagramWidth,
    alignOnOneLine: alignOnOneLine ?? this.alignOnOneLine,
  );
}

/// Turns a [ChordSymbol] into [ChordRun]s in a [ChordSymbolStyle].
abstract final class ChordSymbolTypesetter {
  /// The runs of [symbol], left to right.
  static List<ChordRun> runs(
    ChordSymbol symbol, [
    ChordSymbolStyle style = const ChordSymbolStyle(),
  ]) {
    if (symbol.isLiteral) return [ChordRun.text(symbol.literal!)];
    if (symbol.isNoChord) {
      return [ChordRun.text(symbol.kindText ?? 'N.C.')];
    }
    final out = <ChordRun>[];
    final root = symbol.root;
    if (root != null) _step(out, root, style);

    final sup = style.superscriptExtensions;
    final ext = <ChordRun>[];
    void e(String s) => ext.add(ChordRun.text(s, superscript: sup));
    void q(String s) => out.add(ChordRun.text(s));

    final kindText = symbol.kindText;
    final degrees = [...symbol.degrees];
    if (kindText != null) {
      q(kindText);
    } else {
      _kind(symbol.kind, style, out, ext, degrees);
    }

    // Degrees: a "7" before a sus has been taken by [_kind]; sixth-nine too.
    final alters = [
      for (final d in degrees)
        if (d.type == ChordDegreeType.alter) d,
    ];
    final others = [
      for (final d in degrees)
        if (d.type != ChordDegreeType.alter) d,
    ];
    final bracket = style.parenthesizeAlterations && alters.length > 1;
    if (bracket) e('(');
    for (var i = 0; i < alters.length; i++) {
      final d = alters[i];
      if (i > 0 && !bracket) e(' ');
      _accidental(ext, d.alter, style, superscript: sup);
      e('${d.value}');
    }
    if (bracket) e(')');
    for (final d in others) {
      if (d.type == ChordDegreeType.add) {
        e('add');
        _accidental(ext, d.alter, style, superscript: sup);
        e('${d.value}');
      } else {
        e('no${d.value}');
      }
    }
    out.addAll(_merge(ext));

    final bass = symbol.bass;
    if (bass != null) {
      out.add(const ChordRun.text('/'));
      _step(out, bass, style);
    }
    return _merge(out);
  }

  /// The plain-text reading of [runs] (accidentals as Unicode signs).
  static String plainText(List<ChordRun> runs) => [
    for (final r in runs) r.glyph == null ? r.text : (_unicode[r.glyph] ?? ''),
  ].join();

  static const Map<String, String> _unicode = {
    'csymAccidentalFlat': '♭',
    'csymAccidentalSharp': '♯',
    'csymAccidentalNatural': '♮',
    'csymAccidentalDoubleFlat': '𝄫',
    'csymAccidentalDoubleSharp': '𝄪',
    'csymDiminished': '°',
    'csymHalfDiminished': 'ø',
    'csymAugmented': '+',
    'csymMajorSeventh': 'Δ',
    'csymMinor': '–',
  };

  static void _glyphOrText(
    List<ChordRun> out,
    String glyph,
    ChordSymbolStyle style, {
    bool superscript = false,
    bool rootAccidental = false,
  }) {
    if (style.smuflGlyphs) {
      out.add(
        ChordRun.glyph(
          glyph,
          superscript: superscript,
          rootAccidental: rootAccidental,
        ),
      );
    } else {
      out.add(ChordRun.text(_unicode[glyph]!, superscript: superscript));
    }
  }

  static void _step(List<ChordRun> out, ChordStep s, ChordSymbolStyle style) {
    out.add(ChordRun.text(s.step));
    _accidental(out, s.alter, style, rootAccidental: true);
  }

  static void _accidental(
    List<ChordRun> out,
    int alter,
    ChordSymbolStyle style, {
    bool superscript = false,
    bool rootAccidental = false,
  }) {
    final glyph = switch (alter) {
      -1 => 'csymAccidentalFlat',
      1 => 'csymAccidentalSharp',
      -2 => 'csymAccidentalDoubleFlat',
      2 => 'csymAccidentalDoubleSharp',
      _ => null,
    };
    if (glyph == null) return;
    _glyphOrText(
      out,
      glyph,
      style,
      superscript: superscript,
      rootAccidental: rootAccidental,
    );
  }

  /// The quality at full size into [out], the extension into [ext]; takes
  /// the degrees it prints itself out of [degrees].
  static void _kind(
    ChordKind kind,
    ChordSymbolStyle style,
    List<ChordRun> out,
    List<ChordRun> ext,
    List<ChordDegree> degrees,
  ) {
    final sup = style.superscriptExtensions;
    void e(String s) => ext.add(ChordRun.text(s, superscript: sup));
    void minor() {
      switch (style.minor) {
        case ChordMinorSymbol.m:
          out.add(const ChordRun.text('m'));
        case ChordMinorSymbol.min:
          out.add(const ChordRun.text('min'));
        case ChordMinorSymbol.mi:
          out.add(const ChordRun.text('mi'));
        case ChordMinorSymbol.minus:
          _glyphOrText(out, 'csymMinor', style);
      }
    }

    void maj(String number) {
      switch (style.majorSeventh) {
        case ChordMajorSeventhSymbol.maj:
          e('maj$number');
        case ChordMajorSeventhSymbol.ma:
          e('ma$number');
        case ChordMajorSeventhSymbol.capitalM:
          e('M$number');
        case ChordMajorSeventhSymbol.triangle:
          _glyphOrText(ext, 'csymMajorSeventh', style, superscript: sup);
          e(number);
      }
    }

    void dim() => style.diminishedCircle
        ? _glyphOrText(out, 'csymDiminished', style, superscript: true)
        : out.add(const ChordRun.text('dim'));
    void aug() => style.augmentedPlus
        ? _glyphOrText(out, 'csymAugmented', style)
        : out.add(const ChordRun.text('aug'));

    // "7sus4": the added minor seventh is printed as the extension.
    final seventh = degrees.indexOf(const ChordDegree.add(7, -1));
    switch (kind) {
      case ChordKind.major:
      case ChordKind.other:
      case ChordKind.none:
        break;
      case ChordKind.minor:
        minor();
      case ChordKind.augmented:
        aug();
      case ChordKind.diminished:
        dim();
      case ChordKind.dominant:
        e('7');
      case ChordKind.majorSeventh:
        maj('7');
      case ChordKind.minorSeventh:
        minor();
        e('7');
      case ChordKind.diminishedSeventh:
        dim();
        e('7');
      case ChordKind.augmentedSeventh:
        aug();
        e('7');
      case ChordKind.halfDiminished:
        if (style.halfDiminishedCircle) {
          _glyphOrText(out, 'csymHalfDiminished', style, superscript: true);
          e('7');
        } else {
          minor();
          e('7');
          final b5 = <ChordRun>[];
          _accidental(b5, -1, style, superscript: sup);
          ext
            ..addAll(b5)
            ..add(ChordRun.text('5', superscript: sup));
        }
      case ChordKind.majorMinor:
        minor();
        e('(');
        maj('7');
        e(')');
      case ChordKind.majorSixth:
      case ChordKind.minorSixth:
        if (kind == ChordKind.minorSixth) minor();
        final nine = degrees.indexOf(const ChordDegree.add(9));
        if (nine >= 0) {
          degrees.removeAt(nine);
          e('6/9');
        } else {
          e('6');
        }
      case ChordKind.dominantNinth:
        e('9');
      case ChordKind.majorNinth:
        maj('9');
      case ChordKind.minorNinth:
        minor();
        e('9');
      case ChordKind.dominant11th:
        e('11');
      case ChordKind.major11th:
        maj('11');
      case ChordKind.minor11th:
        minor();
        e('11');
      case ChordKind.dominant13th:
        e('13');
      case ChordKind.major13th:
        maj('13');
      case ChordKind.minor13th:
        minor();
        e('13');
      case ChordKind.suspendedSecond:
      case ChordKind.suspendedFourth:
        if (seventh >= 0) {
          degrees.removeAt(seventh);
          e('7');
        }
        e(kind == ChordKind.suspendedSecond ? 'sus2' : 'sus4');
      case ChordKind.power:
        e('5');
      case ChordKind.pedal:
        e('ped');
      case ChordKind.neapolitan:
        out.add(const ChordRun.text('N'));
        e('6');
      case ChordKind.italian:
        out.add(const ChordRun.text('It'));
        e('+6');
      case ChordKind.french:
        out.add(const ChordRun.text('Fr'));
        e('+6');
      case ChordKind.german:
        out.add(const ChordRun.text('Ger'));
        e('+6');
      case ChordKind.tristan:
        out.add(const ChordRun.text('Tristan'));
    }
  }

  /// Joins neighbouring text runs of the same size.
  static List<ChordRun> _merge(List<ChordRun> runs) {
    final out = <ChordRun>[];
    for (final r in runs) {
      if (out.isNotEmpty &&
          r.glyph == null &&
          out.last.glyph == null &&
          out.last.superscript == r.superscript) {
        out[out.length - 1] = ChordRun.text(
          out.last.text + r.text,
          superscript: r.superscript,
        );
      } else {
        out.add(r);
      }
    }
    return out;
  }
}
