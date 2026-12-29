// packages/notemus_core/lib/src/rendering/painting/tuplet_bracket_painter.dart
//
// The bracket and the numeral of a tuplet, in pure Dart: a line sloped with
// the notes (Gould p.205-207) and clear of them and of the beams drawn on
// the same side, hooked at both ends and interrupted for the numeral, which
// sits ON the line (Gould p.201) on a mask in the page colour, as SMuFL
// tuplet digits.

import 'dart:math' as math;

import '../../../core/core.dart';
import '../../geometry/geometry.dart';
import '../../vector/display_list.dart';
import '../../vector/notation_canvas.dart';
import 'glyph_painting.dart';
import 'music_font_face.dart';

/// The outer edge of a beam drawn for the notes of a tuplet, which the
/// bracket and the numeral keep clear of.
typedef TupletBeamLine = ({
  double x0,
  double y0,
  double x1,
  double y1,
  bool stemUp,
});

/// Paints the bracket and the numeral of a tuplet.
class TupletBracketPainter {
  /// The music font.
  final MusicFontFace face;

  /// Distance between two staff lines.
  final double staffSpace;

  /// The glyph size of the staff.
  final double glyphSize;

  /// The y of the middle staff line.
  final double staffMiddleY;

  /// Colour of the bracket and the numeral (ARGB).
  final int color;

  /// Colour of the mask behind the numeral (ARGB): the page colour, so
  /// the interruption in the bracket line matches the background the
  /// score is drawn on. White unless the caller says otherwise — a dark
  /// theme that left this white put a bright numeral on a white patch
  /// (issue #127).
  final int maskColor;

  /// Creates a painter.
  const TupletBracketPainter({
    required this.face,
    required this.staffSpace,
    required this.glyphSize,
    required this.staffMiddleY,
    required this.color,
    this.maskColor = 0xFFFFFFFF,
  });

  double _engravingDefault(String key, double fallback) =>
      face.metrics.engravingDefaultValue(key) ?? fallback;

  double get _beamThicknessPx =>
      _engravingDefault('beamThickness', 0.5) * staffSpace;

  double get _beamGapPx => _engravingDefault('beamSpacing', 0.25) * staffSpace;

  bool _stemUp(List<Offset2D> notePositions) {
    final averageY =
        notePositions.map((position) => position.dy).reduce((a, b) => a + b) /
        notePositions.length;
    return averageY >= staffMiddleY;
  }

  /// The bracket line's ends at [startX] and [endX]: sloped to parallel the
  /// note trend (Gould p.205-207), clamped to [TupletBracket.maxSlope], and
  /// clearing every note by the same offset the flat bracket would use, and
  /// every beam in [beams] drawn on the same side.
  ({double startY, double endY}) bracketLine(
    List<Offset2D> notePositions,
    double startX,
    double endX, {
    required int beamCount,
    List<TupletBeamLine> beams = const [],
  }) {
    final stemUp = _stemUp(notePositions);
    final stemLength = staffSpace * 3.5;
    final beamThickness = _beamThicknessPx;
    final beamGap = _beamGapPx;
    final beamStackDepth = beamCount <= 0
        ? 0.0
        : beamThickness + ((beamCount - 1) * (beamThickness + beamGap));
    final clearance = staffSpace * (beamCount > 0 ? 0.95 : 0.75);
    final off = stemLength + beamStackDepth + clearance;

    final firstX = notePositions.first.dx;
    final lastX = notePositions.last.dx;
    final span = endX - startX;
    double slope = (lastX - firstX).abs() < 1e-6
        ? 0.0
        : (notePositions.last.dy - notePositions.first.dy) / (lastX - firstX);
    // Clamp the total rise across the bracket to maxSlope.
    final maxRise = TupletBracket.maxSlope * staffSpace;
    if (span.abs() > 1e-6 && (slope * span).abs() > maxRise) {
      slope = (slope.isNegative ? -1 : 1) * (maxRise / span.abs());
    }

    // Fit the intercept so the sloped line clears every note by `off`.
    double? yStart;
    for (final p in notePositions) {
      final target = stemUp ? p.dy - off : p.dy + off;
      final candidate = target - slope * (p.dx - startX);
      if (yStart == null) {
        yStart = candidate;
      } else if (stemUp) {
        if (candidate < yStart) yStart = candidate; // highest (smallest y)
      } else {
        if (candidate > yStart) yStart = candidate; // lowest (largest y)
      }
    }
    yStart ??= stemUp ? -off : off;
    // And clear the beams drawn on the same side: a beam can stand farther
    // from the notes than the standard stem.
    for (final beam in beams) {
      if (beam.stemUp != stemUp) continue;
      for (final (bx, by) in [(beam.x0, beam.y0), (beam.x1, beam.y1)]) {
        final target = stemUp ? by - clearance : by + clearance;
        final candidate = target - slope * (bx - startX);
        if (stemUp ? candidate < yStart! : candidate > yStart!) {
          yStart = candidate;
        }
      }
    }
    return (startY: yStart!, endY: yStart + slope * span);
  }

  /// Font size the numeral is drawn at.
  double get numberSize => staffSpace * 2.2;

  /// The staff space the numeral's own metrics are expressed in: SMuFL
  /// boxes and advances are in staff spaces of a 4-staff-space em.
  double get numberSpace => numberSize / 4.0;

  static String _glyphFor(String ch) => ch == ':' ? 'tupletColon' : 'tuplet$ch';

  double _advanceOf(String glyph) =>
      (face.metrics.glyphAdvanceWidth(glyph) ?? 0.55) * numberSpace;

  /// Total advance of [numberText] at [numberSize].
  double numberTextWidth(String numberText) {
    var total = 0.0;
    for (final ch in numberText.split('')) {
      total += _advanceOf(_glyphFor(ch));
    }
    return total;
  }

  /// Paints the bracket from [startX] to [endX], interrupted for
  /// [numberText] and hooked toward the notes.
  void paintBracket(
    NotationCanvas canvas, {
    required double startX,
    required double endX,
    required List<Offset2D> anchorPositions,
    required List<Offset2D> notePositions,
    required String numberText,
    required int beamCount,
    List<TupletBeamLine> beams = const [],
  }) {
    if (anchorPositions.length < 2) return;

    final referenceNotes = notePositions.isNotEmpty
        ? notePositions
        : anchorPositions;
    final stemUp = _stemUp(referenceNotes);
    final line = bracketLine(
      referenceNotes,
      startX,
      endX,
      beamCount: beamCount,
      beams: beams,
    );
    final span = endX - startX;
    double yAt(double x) => span.abs() < 1e-6
        ? line.startY
        : line.startY + (line.endY - line.startY) * ((x - startX) / span);

    // `engravingDefaults.tupletBracketThickness` (Bravura: 0.16 staff
    // spaces), the weight of a thin barline (Gould p.201), not a stem's.
    final paint = DlPaint(
      color: color,
      stroke: true,
      strokeWidth:
          _engravingDefault('tupletBracketThickness', 0.16) * staffSpace,
      cap: DlStrokeCap.square,
    );

    final totalWidth = endX - startX;
    final centerX = (startX + endX) / 2;
    final minSegmentLength = staffSpace * 0.5;
    // The interruption is sized from the numeral's real advance, since the
    // numeral is drawn inside it.
    final requestedGap = numberTextWidth(numberText) * 1.1;
    final numberGap = math.min(totalWidth * 0.5, requestedGap);
    double leftEnd = centerX - (numberGap * 0.5);
    double rightStart = centerX + (numberGap * 0.5);
    if (leftEnd - startX < minSegmentLength) {
      leftEnd = startX + minSegmentLength;
    }
    if (endX - rightStart < minSegmentLength) {
      rightStart = endX - minSegmentLength;
    }

    final hookLength = staffSpace * 0.5;
    canvas
      ..drawLine(
        Offset2D(startX, yAt(startX)),
        Offset2D(leftEnd, yAt(leftEnd)),
        paint,
      )
      ..drawLine(
        Offset2D(rightStart, yAt(rightStart)),
        Offset2D(endX, yAt(endX)),
        paint,
      );
    final hookDirection = stemUp ? hookLength : -hookLength;
    canvas
      ..drawLine(
        Offset2D(startX, yAt(startX)),
        Offset2D(startX, yAt(startX) + hookDirection),
        paint,
      )
      ..drawLine(
        Offset2D(endX, yAt(endX)),
        Offset2D(endX, yAt(endX) + hookDirection),
        paint,
      );
  }

  /// Paints [numberText] ('3', '5:4', '11:8', ...) centred on the bracket
  /// line between [startX] and [endX], on a mask in [maskColor].
  void paintNumber(
    NotationCanvas canvas, {
    required double startX,
    required double endX,
    required List<Offset2D> anchorPositions,
    required List<Offset2D> notePositions,
    required String numberText,
    required int beamCount,
    List<TupletBeamLine> beams = const [],
  }) {
    if (anchorPositions.isEmpty || numberText.isEmpty) return;

    final referenceNotes = notePositions.isNotEmpty
        ? notePositions
        : anchorPositions;
    final line = bracketLine(
      referenceNotes,
      startX,
      endX,
      beamCount: beamCount,
      beams: beams,
    );
    final centerX = (startX + endX) / 2;
    // Centred on the bracket line, inside the interruption.
    final numberY = (line.startY + line.endY) / 2;
    final size = numberSize;

    final chars = numberText.split('');
    final advances = [for (final c in chars) _advanceOf(_glyphFor(c))];
    final totalWidth = advances.fold<double>(0.0, (a, b) => a + b);

    // The mask interrupts the bracket line and the staff lines under the
    // numeral; its height is a digit's box at the numeral's own staff
    // space. It is painted in the page colour, not white, so a dark
    // background stays dark behind the numeral (issue #127).
    final sample = face.metrics.glyphBox('tuplet${chars.first}');
    if (sample != null) {
      final width = totalWidth + (staffSpace * 0.3);
      final height =
          (sample.northEast.dy - sample.southWest.dy) * numberSpace +
          (staffSpace * 0.2);
      canvas.drawRoundRect(
        Rect2D.fromLTRB(
          centerX - width / 2,
          numberY - height / 2,
          centerX + width / 2,
          numberY + height / 2,
        ),
        staffSpace * 0.2,
        staffSpace * 0.2,
        DlPaint(color: maskColor),
      );
    }

    var x = centerX - (totalWidth / 2);
    for (var i = 0; i < chars.length; i++) {
      if (chars[i] == ':') {
        // The ratio colon as two dots: Bravura may lack `tupletColon`.
        final cx = x + advances[i] / 2;
        final r = size * 0.055;
        final dy = size * 0.16;
        final dot = DlPaint(color: color);
        canvas
          ..drawCircle(Offset2D(cx, numberY - dy), r, dot)
          ..drawCircle(Offset2D(cx, numberY + dy), r, dot);
      } else {
        // Horizontal centring by the box scaled by the STAFF's space
        // over-shoots for a glyph at the numeral's size; the difference is
        // added back. Vertically it lands on the line as it is.
        final box = face.metrics.glyphBox(_glyphFor(chars[i]));
        final dx = box == null
            ? 0.0
            : ((box.northEast.dx + box.southWest.dx) / 2) *
                  (staffSpace - numberSpace);
        drawSmuflGlyphWithBBox(
          canvas,
          face,
          glyphName: _glyphFor(chars[i]),
          position: Offset2D(x + advances[i] / 2 + dx, numberY),
          color: color,
          staffSpace: staffSpace,
          defaultSize: glyphSize,
          placement: GlyphPlacement(
            size: size,
            centerVertically: true,
            centerHorizontally: true,
          ),
        );
      }
      x += advances[i];
    }
  }
}
