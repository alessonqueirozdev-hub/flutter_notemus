// packages/notemus_core/lib/src/rendering/painting/music_font_face.dart
//
// What a score painter in the core needs to draw SMuFL glyphs (ADR-006, the
// painters' move): the family a canvas draws them with, glyph names to code
// points, and the line a one-glyph run lays out to (its width, height and
// baseline), which places the glyph exactly where a `TextPainter` would.

import '../../smufl/glyph_metrics.dart';
import '../../text/glyph_measurer.dart';
import '../../text/text_shaper.dart';
import '../../vector/font/sfnt_font.dart';

/// The music font as a painter draws with it.
abstract interface class MusicFontFace {
  /// The family a canvas draws the glyphs with (in Flutter, the
  /// package-qualified family, `packages/flutter_notemus/Bravura`).
  String get fontFamily;

  /// The SMuFL metadata of the font.
  GlyphMetrics get metrics;

  /// The code point of [glyphName], or null when the font lacks it.
  int? codepointOf(String glyphName);

  /// The line a one-glyph run of [codepoint] at [fontSize] lays out to, at a
  /// line height of 1.0 (how the painters lay glyphs out).
  GlyphMeasure measure(int codepoint, double fontSize);
}

/// A [MusicFontFace] read from the font file, in pure Dart.
class SfntMusicFontFace implements MusicFontFace {
  @override
  final String fontFamily;

  @override
  final GlyphMetrics metrics;

  final Map<String, dynamic> _glyphnames;
  final SfntGlyphMeasurer _measurer;
  final AdvanceScaling _scaling;
  final Map<(int, double), GlyphMeasure> _cache = {};

  /// Creates a face named [fontFamily] for [font], described by [metrics],
  /// with SMuFL's `glyphnames.json` ([glyphnames], decoded) for the code
  /// points. [advanceScaling] is as in [TextLayoutStyle].
  SfntMusicFontFace({
    required this.fontFamily,
    required SfntFont font,
    required this.metrics,
    required Map<String, dynamic> glyphnames,
    AdvanceScaling advanceScaling = AdvanceScaling.exact,
  }) : _glyphnames = glyphnames,
       _measurer = SfntGlyphMeasurer(font),
       _scaling = advanceScaling;

  @override
  int? codepointOf(String glyphName) {
    final entry = _glyphnames[glyphName];
    if (entry is! Map) return null;
    final code = entry['codepoint'];
    if (code is! String || !code.startsWith('U+')) return null;
    return int.tryParse(code.substring(2), radix: 16);
  }

  @override
  GlyphMeasure measure(int codepoint, double fontSize) => _cache.putIfAbsent((
    codepoint,
    fontSize,
  ), () => _measurer.measure(codepoint, fontSize, advanceScaling: _scaling));
}
