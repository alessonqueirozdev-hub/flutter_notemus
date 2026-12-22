// packages/notemus_core/lib/src/text/text_shaper.dart
//
// Lays out one line of text in pure Dart, the way Flutter's engine does for
// the single-line, left-to-right strings a score draws (titles, lyrics, tempo
// and expression marks, measure numbers, and every SMuFL glyph, which the
// painters draw as one-character text):
//
// * itemization: each character goes to the first face of the fallback chain
//   that maps it (spaces and joiners stay with the run they are in);
// * shaping: `cmap`, then GSUB ligatures and GPOS/`kern` pair kerning
//   ([OpenTypeLayout]);
// * letter spacing after every character, the last one included;
// * line metrics: each face's ascent, descent and line gap at the font size;
//   with a height multiplier, half the gap joins the ascent and half the
//   descent and the two are scaled to `fontSize * height` (the default
//   proportional leading distribution); the line takes the largest of each.
//
// What it does not do: bidirectional text, line breaking, complex scripts
// (contextual lookups, mark positioning) and hinting. None of those occur in
// what the painters draw; the parity test in package:flutter_notemus measures
// how far the result is from `TextPainter` on the corpus.

import 'dart:math' as math;

import '../vector/font/sfnt_font.dart';
import 'opentype_layout.dart';

/// How glyph advances scale from font units to logical pixels.
enum AdvanceScaling {
  /// Exactly `fontSize / unitsPerEm`: the font's own design, the same on
  /// every platform. Flutter's engine measures this way where its fonts go
  /// through DirectWrite or Core Text.
  exact,

  /// As FreeType scales them (Flutter on Linux and Android): the size is
  /// truncated to 1/64 of a pixel (26.6 fixed point) and `hmtx` advances are
  /// scaled in 16.16 fixed point, while kerning and the vertical metrics keep
  /// the exact size.
  freeType,
}

/// The style of a line of text: what a Flutter `TextStyle` sets that changes
/// the layout of one line.
class TextLayoutStyle {
  /// The font size in logical pixels.
  final double fontSize;

  /// The line height as a multiple of [fontSize], or null for the face's own
  /// ascent plus descent.
  final double? height;

  /// Extra space after every character, in logical pixels.
  final double letterSpacing;

  /// Extra space after every space character, in logical pixels.
  final double wordSpacing;

  /// Creates a style.
  const TextLayoutStyle({
    required this.fontSize,
    this.height,
    this.letterSpacing = 0,
    this.wordSpacing = 0,
    this.advanceScaling = AdvanceScaling.exact,
  });

  /// How glyph advances scale; see [AdvanceScaling].
  final AdvanceScaling advanceScaling;
}

/// One shaped glyph of a [ShapedText], in logical pixels.
class ShapedTextGlyph {
  /// The face that draws it.
  final SfntFont font;

  /// The glyph id in [font].
  final int glyph;

  /// Index of the first UTF-16 code unit the glyph draws.
  final int cluster;

  /// Number of code points the glyph stands for (more than one for a
  /// ligature).
  final int components;

  /// Pen position of the glyph, from the start of the line.
  final double x;

  /// Horizontal offset of the outline from [x] (GPOS placement).
  final double xOffset;

  /// Advance, kerning and letter spacing included.
  final double advance;

  const ShapedTextGlyph({
    required this.font,
    required this.glyph,
    required this.cluster,
    required this.components,
    required this.x,
    required this.xOffset,
    required this.advance,
  });
}

/// One laid-out line of text.
class ShapedText {
  /// The text laid out.
  final String text;

  /// The glyphs in visual (and logical) order.
  final List<ShapedTextGlyph> glyphs;

  /// The advance width of the line, trailing spaces and letter spacing
  /// included: what `TextPainter.width` reports.
  final double width;

  /// Distance from the top of the line's ascent to the alphabetic baseline.
  final double ascent;

  /// Distance from the alphabetic baseline to the bottom of the line.
  final double descent;

  /// Line gap of the face, laid half above the ascent and half below the
  /// descent (zero when a height multiplier is given).
  final double leading;

  /// Letter spacing of the line: each character is drawn half of it after its
  /// pen position.
  final double letterSpacing;

  const ShapedText({
    required this.text,
    required this.glyphs,
    required this.width,
    required this.ascent,
    required this.descent,
    this.leading = 0,
    this.letterSpacing = 0,
  });

  /// Height of the line: what `TextPainter.height` reports. Flutter's engine
  /// rounds a line's height to the nearest whole logical pixel.
  double get height => (ascent + descent + leading).roundToDouble();

  /// Distance from the top of the line to the alphabetic baseline: what
  /// `TextPainter.computeDistanceToActualBaseline(TextBaseline.alphabetic)`
  /// reports.
  double get alphabeticBaseline => ascent + leading / 2;

  /// The left edge of every UTF-16 code unit of [text], as
  /// `TextPainter.getBoxesForSelection` reports it: the pen position plus
  /// half the letter spacing; a ligature's components share its advance
  /// evenly; the low half of a surrogate pair repeats the high half.
  List<double> get charX {
    final xs = List<double>.filled(text.length, width);
    final half = letterSpacing / 2;
    for (final g in glyphs) {
      // Code units this glyph covers.
      final units = <int>[];
      var i = g.cluster;
      for (var c = 0; c < g.components && i < text.length; c++) {
        units.add(i);
        final u = text.codeUnitAt(i);
        i += (u >= 0xD800 && u <= 0xDBFF && i + 1 < text.length) ? 2 : 1;
      }
      final share = units.isEmpty
          ? 0.0
          : (g.advance - letterSpacing * g.components) / units.length +
                letterSpacing;
      for (var k = 0; k < units.length; k++) {
        final x = g.x + share * k + half;
        xs[units[k]] = x;
        final u = text.codeUnitAt(units[k]);
        if (u >= 0xD800 && u <= 0xDBFF && units[k] + 1 < text.length) {
          xs[units[k] + 1] = x;
        }
      }
    }
    return xs;
  }
}

/// Vertical metrics of a face in font units: ascent (positive, up), descent
/// (positive, down) and line gap, as Flutter's engine reads them.
///
/// The engine (Skia over FreeType) takes `hhea` ascender and descender, or
/// the `OS/2` typographic ones when `fsSelection` bit 7 (`USE_TYPO_METRICS`)
/// is set; when `hhea` gives zero for both it falls back to `OS/2`
/// typographic, then to `OS/2` Windows metrics.
({int ascent, int descent, int lineGap}) faceVerticalMetrics(SfntFont font) {
  final os2 = font.table('OS/2');
  int? typoAsc, typoDesc, typoGap, winAsc, winDesc;
  var useTypo = false;
  if (os2 != null && os2.length >= 78) {
    int u16(int p) => (os2[p] << 8) | os2[p + 1];
    int s16(int p) {
      final v = u16(p);
      return v >= 0x8000 ? v - 0x10000 : v;
    }

    useTypo = u16(62) & 0x80 != 0;
    typoAsc = s16(68);
    typoDesc = s16(70);
    typoGap = s16(72);
    winAsc = u16(74);
    winDesc = u16(76);
  }
  if (useTypo && typoAsc != null) {
    return (ascent: typoAsc, descent: -typoDesc!, lineGap: typoGap!);
  }
  if (font.ascender != 0 || font.descender != 0) {
    return (
      ascent: font.ascender,
      descent: -font.descender,
      lineGap: font.lineGap,
    );
  }
  if (typoAsc != null && (typoAsc != 0 || typoDesc != 0)) {
    return (ascent: typoAsc, descent: -typoDesc!, lineGap: typoGap!);
  }
  if (winAsc != null) return (ascent: winAsc, descent: winDesc!, lineGap: 0);
  return (ascent: font.unitsPerEm, descent: 0, lineGap: 0);
}

/// Lays out single lines of text in pure Dart.
class TextShaper {
  const TextShaper._();

  /// Lays out [text] on one line in [fonts] (a primary face and its
  /// fallbacks, in order) with [style].
  ///
  /// Throws [ArgumentError] when [fonts] is empty.
  static ShapedText shape(
    String text,
    List<SfntFont> fonts,
    TextLayoutStyle style,
  ) {
    if (fonts.isEmpty) {
      throw ArgumentError.value(fonts, 'fonts', 'needs at least one face');
    }
    final runs = _itemize(text, fonts);
    final glyphs = <ShapedTextGlyph>[];
    var x = 0.0;
    final used = <SfntFont>{};
    for (final run in runs) {
      used.add(run.font);
      final layout = OpenTypeLayout.of(run.font);
      final buffer = <ShapedGlyph>[];
      var i = run.start;
      while (i < run.end) {
        final u = text.codeUnitAt(i);
        var cp = u;
        var width = 1;
        if (u >= 0xD800 && u <= 0xDBFF && i + 1 < run.end) {
          final lo = text.codeUnitAt(i + 1);
          if (lo >= 0xDC00 && lo <= 0xDFFF) {
            cp = 0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00);
            width = 2;
          }
        }
        final g = run.font.glyphIdFor(cp);
        buffer.add(ShapedGlyph(g, i, advance: run.font.advanceOf(g)));
        i += width;
      }
      final script = _scriptOf(text, run.start, run.end);
      // Letter spacing turns the optional ligatures off, as CSS asks and
      // Flutter's engine does ("fi" stays two spaced letters).
      layout.substitute(
        buffer,
        script: script,
        features: style.letterSpacing == 0
            ? kDefaultGsubFeatures
            : kSpacedGsubFeatures,
      );
      layout.position(buffer, script: script);
      final scale = style.fontSize / run.font.unitsPerEm;
      final freeType = style.advanceScaling == AdvanceScaling.freeType;
      // FreeType: the 16.16 scale of a 26.6 size, rounded (FT_DivFix).
      final xScale = freeType
          ? ((style.fontSize * 64).truncate() * 65536 +
                    run.font.unitsPerEm ~/ 2) ~/
                run.font.unitsPerEm
          : 0;
      for (final g in buffer) {
        // FreeType's linearHoriAdvance: FT_MulDiv(advance, x_scale, 64), in
        // 16.16 pixels.
        final hmtx = freeType
            ? ((g.advance * xScale + 32) ~/ 64) / 65536
            : g.advance * scale;
        var advance =
            hmtx + g.kerning * scale + style.letterSpacing * g.components;
        if (style.wordSpacing != 0 && _isSpace(text.codeUnitAt(g.cluster))) {
          advance += style.wordSpacing;
        }
        glyphs.add(
          ShapedTextGlyph(
            font: run.font,
            glyph: g.glyph,
            cluster: g.cluster,
            components: g.components,
            x: x,
            xOffset: g.xOffset * scale,
            advance: advance,
          ),
        );
        x += advance;
      }
    }
    if (used.isEmpty) used.add(fonts.first);

    var ascent = 0.0, descent = 0.0, leading = 0.0;
    for (final font in used) {
      final m = faceVerticalMetrics(font);
      final scale = style.fontSize / font.unitsPerEm;
      var a = m.ascent * scale;
      var d = m.descent * scale;
      var g = m.lineGap * scale;
      final h = style.height;
      if (h != null && a + d + g > 0) {
        // Like SkParagraph: half the line gap joins each side, then the
        // whole is scaled to the requested height.
        final k = style.fontSize * h / (a + d + g);
        a = (a + g / 2) * k;
        d = (d + g / 2) * k;
        g = 0;
      }
      ascent = math.max(ascent, a);
      descent = math.max(descent, d);
      leading = math.max(leading, g);
    }
    return ShapedText(
      text: text,
      glyphs: glyphs,
      width: x,
      ascent: ascent,
      descent: descent,
      leading: leading,
      letterSpacing: style.letterSpacing,
    );
  }

  static bool _isSpace(int u) => u == 0x20 || u == 0xA0 || u == 0x3000;

  /// Characters that stay with the run they are in instead of choosing a face
  /// of their own: spaces, joiners and combining marks.
  static bool _isNeutral(int cp) =>
      cp == 0x20 ||
      cp == 0xA0 ||
      cp == 0x200B ||
      cp == 0x200C ||
      cp == 0x200D ||
      cp == 0x2060 ||
      cp == 0xFEFF ||
      (cp >= 0x0300 && cp <= 0x036F);

  static List<({SfntFont font, int start, int end})> _itemize(
    String text,
    List<SfntFont> fonts,
  ) {
    final runs = <({SfntFont font, int start, int end})>[];
    SfntFont? current;
    var start = 0;
    var i = 0;
    while (i < text.length) {
      final u = text.codeUnitAt(i);
      var cp = u;
      var width = 1;
      if (u >= 0xD800 && u <= 0xDBFF && i + 1 < text.length) {
        final lo = text.codeUnitAt(i + 1);
        if (lo >= 0xDC00 && lo <= 0xDFFF) {
          cp = 0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00);
          width = 2;
        }
      }
      SfntFont face;
      if (current != null && _isNeutral(cp) && current.glyphIdFor(cp) != 0) {
        face = current;
      } else {
        face = fonts.firstWhere(
          (f) => f.glyphIdFor(cp) != 0,
          orElse: () => current ?? fonts.first,
        );
      }
      if (face != current) {
        if (current != null && i > start) {
          runs.add((font: current, start: start, end: i));
        }
        current = face;
        start = i;
      }
      i += width;
    }
    if (current != null && text.length > start) {
      runs.add((font: current, start: start, end: text.length));
    }
    return runs;
  }

  /// The OpenType script tag of the first letter in `text[start, end)`.
  static String _scriptOf(String text, int start, int end) {
    for (var i = start; i < end; i++) {
      final c = text.codeUnitAt(i);
      if (c >= 0x0370 && c <= 0x03FF || c >= 0x1F00 && c <= 0x1FFF) {
        return 'grek';
      }
      if (c >= 0x0400 && c <= 0x052F) return 'cyrl';
      if (c >= 0x0041 && c <= 0x024F && _isLetter(c)) return 'latn';
    }
    return 'latn';
  }

  static bool _isLetter(int c) =>
      (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c >= 0xC0;
}
