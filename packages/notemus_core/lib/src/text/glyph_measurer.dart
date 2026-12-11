// packages/notemus_core/lib/src/text/glyph_measurer.dart
//
// What a painter learns from a one-character `TextPainter` holding a SMuFL
// glyph (its width, its height, where its baseline falls) and the glyph's
// exact ink box, read from the font file in pure Dart.

import 'dart:math' as math;

import '../geometry/geometry.dart';
import '../vector/display_list.dart';
import '../vector/font/sfnt_font.dart';
import 'text_shaper.dart';

/// A glyph laid out the way the painters lay it out, in logical pixels.
class GlyphMeasure {
  /// The advance width: what `TextPainter.width` reports.
  final double width;

  /// The line height: what `TextPainter.height` reports.
  final double height;

  /// Distance from the top of the line to the baseline: what
  /// `TextPainter.computeDistanceToActualBaseline(TextBaseline.alphabetic)`
  /// reports. A painter that paints the glyph at `offset` puts its baseline
  /// origin at `offset + (0, alphabeticBaseline)`.
  final double alphabeticBaseline;

  /// The ink box relative to the baseline origin, y down, or null for a blank
  /// glyph.
  final Rect2D? inkBounds;

  /// Creates a measure.
  const GlyphMeasure({
    required this.width,
    required this.height,
    required this.alphabeticBaseline,
    this.inkBounds,
  });
}

/// Measures the glyphs of one font, in pure Dart.
class SfntGlyphMeasurer {
  /// The font measured.
  final SfntFont font;

  final Map<int, Rect2D?> _unitBounds = {};

  /// Creates a measurer for [font].
  SfntGlyphMeasurer(this.font);

  /// Measures [codepoint] at [fontSize] with a line height of [height] times
  /// the size (the painters draw glyphs at `height: 1.0`; null takes the
  /// face's own ascent and descent). [advanceScaling] is as in
  /// [TextLayoutStyle].
  GlyphMeasure measure(
    int codepoint,
    double fontSize, {
    double? height = 1.0,
    AdvanceScaling advanceScaling = AdvanceScaling.exact,
  }) {
    final line = TextShaper.shape(
      String.fromCharCode(codepoint),
      [font],
      TextLayoutStyle(
        fontSize: fontSize,
        height: height,
        advanceScaling: advanceScaling,
      ),
    );
    final scale = fontSize / font.unitsPerEm;
    final b = unitInkBounds(font.glyphIdFor(codepoint));
    return GlyphMeasure(
      width: line.width,
      height: line.height,
      alphabeticBaseline: line.alphabeticBaseline,
      inkBounds: b == null
          ? null
          : Rect2D.fromLTRB(
              b.left * scale,
              -b.bottom * scale,
              b.right * scale,
              -b.top * scale,
            ),
    );
  }

  /// The exact ink box of [glyphId] in font units, y up (`top` is the
  /// smaller y), from the curve extrema, or null for a blank glyph.
  Rect2D? unitInkBounds(int glyphId) =>
      _unitBounds.putIfAbsent(glyphId, () => _bounds(font.outline(glyphId)));

  static Rect2D? _bounds(GlyphOutline outline) {
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    void add(double x, double y) {
      minX = math.min(minX, x);
      maxX = math.max(maxX, x);
      minY = math.min(minY, y);
      maxY = math.max(maxY, y);
    }

    var cx = 0.0, cy = 0.0;
    for (final s in outline.segments) {
      switch (s) {
        case DlMoveTo():
          cx = s.x;
          cy = s.y;
        case DlLineTo():
          add(cx, cy);
          add(s.x, s.y);
          cx = s.x;
          cy = s.y;
        case DlQuadTo():
          add(cx, cy);
          add(s.x, s.y);
          for (final t in _quadExtrema(cx, s.x1, s.x)) {
            add(_quad(cx, s.x1, s.x, t), _quad(cy, s.y1, s.y, t));
          }
          for (final t in _quadExtrema(cy, s.y1, s.y)) {
            add(_quad(cx, s.x1, s.x, t), _quad(cy, s.y1, s.y, t));
          }
          cx = s.x;
          cy = s.y;
        case DlCubicTo():
          add(cx, cy);
          add(s.x, s.y);
          for (final t in [
            ..._cubicExtrema(cx, s.x1, s.x2, s.x),
            ..._cubicExtrema(cy, s.y1, s.y2, s.y),
          ]) {
            add(_cubic(cx, s.x1, s.x2, s.x, t), _cubic(cy, s.y1, s.y2, s.y, t));
          }
          cx = s.x;
          cy = s.y;
        case DlClose():
          break;
      }
    }
    if (minX == double.infinity) return null;
    return Rect2D.fromLTRB(minX, minY, maxX, maxY);
  }

  static double _quad(double a, double b, double c, double t) {
    final u = 1 - t;
    return u * u * a + 2 * u * t * b + t * t * c;
  }

  static Iterable<double> _quadExtrema(double a, double b, double c) sync* {
    final den = a - 2 * b + c;
    if (den == 0) return;
    final t = (a - b) / den;
    if (t > 0 && t < 1) yield t;
  }

  static double _cubic(double a, double b, double c, double d, double t) {
    final u = 1 - t;
    return u * u * u * a +
        3 * u * u * t * b +
        3 * u * t * t * c +
        t * t * t * d;
  }

  static Iterable<double> _cubicExtrema(
    double a,
    double b,
    double c,
    double d,
  ) sync* {
    // Derivative / 3: (b-a)(1-t)^2 + 2(c-b)(1-t)t + (d-c)t^2 = A t^2 + B t + C.
    final qa = -a + 3 * b - 3 * c + d;
    final qb = 2 * (a - 2 * b + c);
    final qc = b - a;
    if (qa.abs() < 1e-12) {
      if (qb.abs() < 1e-12) return;
      final t = -qc / qb;
      if (t > 0 && t < 1) yield t;
      return;
    }
    final disc = qb * qb - 4 * qa * qc;
    if (disc < 0) return;
    final r = math.sqrt(disc);
    for (final t in [(-qb + r) / (2 * qa), (-qb - r) / (2 * qa)]) {
      if (t > 0 && t < 1) yield t;
    }
  }
}
