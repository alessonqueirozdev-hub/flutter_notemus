// packages/notemus_core/lib/src/rendering/painting/barline_painter.dart
//
// Barlines, in pure Dart: one SMuFL glyph four staff spaces tall, its top on
// the top staff line, or the end and start repeat side by side when the font
// lacks the combined `repeatLeftRight`.

import '../../geometry/geometry.dart';
import '../../../core/core.dart';
import '../../vector/notation_canvas.dart';
import 'glyph_painting.dart';
import 'music_font_face.dart';

/// Paints barlines.
class BarlinePainter {
  /// Height of a barline glyph, in staff spaces (one em of the font).
  static const double barlineHeightMultiplier = 4.0;

  /// Offset of the glyph's top from the top staff line, in staff spaces.
  static const double barlineYOffset = -2.0;

  /// Horizontal offset of the glyph, in staff spaces.
  static const double barlineXOffset = 0.0;

  /// The music font.
  final MusicFontFace face;

  /// Distance between two staff lines.
  final double staffSpace;

  /// Colour of the barlines (ARGB).
  final int color;

  /// Creates a painter.
  const BarlinePainter({
    required this.face,
    required this.staffSpace,
    required this.color,
  });

  /// Paints [barline] at [x], on the staff whose top line is at [topLineY].
  void paint(
    NotationCanvas canvas,
    Barline barline,
    double x,
    double topLineY,
  ) {
    final topY = topLineY + (barlineYOffset * staffSpace);
    final gx = x + (barlineXOffset * staffSpace);
    final height = staffSpace * barlineHeightMultiplier;

    // repeatBoth (:||:) prefers the combined SMuFL glyph, but many fonts /
    // metadata tables omit it. Fall back to composing the end-repeat
    // (repeatRight) immediately followed by the start-repeat (repeatLeft) so
    // the barline always renders consistently.
    if (barline.type == BarlineType.repeatBoth &&
        !_isGlyphAvailable('repeatLeftRight')) {
      _paintRepeatBothComposite(canvas, gx, topY, height);
      return;
    }
    _glyph(canvas, glyphNameFor(barline.type), gx, topY, height);
  }

  void _glyph(
    NotationCanvas canvas,
    String name,
    double x,
    double y,
    double size,
  ) => drawSmuflGlyph(
    canvas,
    face,
    glyphName: name,
    position: Offset2D(x, y),
    size: size,
    color: color,
  );

  /// Whether [glyphName] is in the metadata and maps to a code point.
  bool _isGlyphAvailable(String glyphName) =>
      face.metrics.hasGlyph(glyphName) && face.codepointOf(glyphName) != null;

  /// Draws repeatBoth as `repeatRight` + `repeatLeft`. The horizontal gap is
  /// the end-repeat advance width plus the SMuFL `barlineSeparation` default,
  /// so the two halves do not collide.
  void _paintRepeatBothComposite(
    NotationCanvas canvas,
    double x,
    double topY,
    double height,
  ) {
    _glyph(canvas, 'repeatRight', x, topY, height);
    // Advance widths are in staff spaces; at this font size
    // (barlineHeightMultiplier staff spaces == 1 em) 1 SS == staffSpace.
    final endRepeatWidth = face.metrics.glyphAdvanceWidth('repeatRight') ?? 1.0;
    final separation = _engravingDefault('barlineSeparation', 0.4);
    final secondX = x + ((endRepeatWidth + separation) * staffSpace);
    _glyph(canvas, 'repeatLeft', secondX, topY, height);
  }

  double _engravingDefault(String key, double fallback) {
    final value = face.metrics.engravingDefaultValue(key);
    return (value != null && value > 0) ? value : fallback;
  }

  /// The SMuFL glyph of a barline [type].
  static String glyphNameFor(BarlineType type) => switch (type) {
    BarlineType.single => 'barlineSingle',
    BarlineType.double || BarlineType.lightLight => 'barlineDouble',
    BarlineType.final_ || BarlineType.lightHeavy => 'barlineFinal',
    BarlineType.repeatForward => 'repeatLeft',
    BarlineType.repeatBackward => 'repeatRight',
    BarlineType.repeatBoth => 'repeatLeftRight',
    BarlineType.dashed => 'barlineDashed',
    BarlineType.heavy => 'barlineHeavy',
    BarlineType.heavyHeavy => 'barlineHeavyHeavy',
    // Reverse-final (heavy then light), used at section starts.
    BarlineType.heavyLight => 'barlineReverseFinal',
    BarlineType.tick => 'barlineTick',
    BarlineType.short_ => 'barlineShort',
    BarlineType.none => 'barlineSingle',
  };
}
