// packages/notemus_core/lib/src/rendering/painting/lyric_painter.dart
//
// Sung text, in pure Dart: where the lyric line goes under a staff, and a
// syllable centred under its note.

import '../../../core/core.dart';
import '../../geometry/geometry.dart';
import '../../text/text_face.dart';
import '../../vector/notation_canvas.dart';

/// Vertical placement of sung text under a staff.
abstract final class LyricPlacement {
  /// The fixed answer: 1.5 staff spaces below the bottom staff line,
  /// whatever the music does. The fallback for callers with no system to
  /// measure, and the floor of the measured answer.
  static double fallbackFirstLineY({
    required double staffBaselineY,
    required double staffSpace,
  }) => staffBaselineY + 2 * staffSpace + staffSpace * 1.5;

  /// The first lyric line for [system]: below the lowest notehead of the
  /// system (its bottom edge cleared by a staff space), never above
  /// [fallbackFirstLineY]. Lyrics sit below everything, at ONE height
  /// across a system (Gould). [elements] are the system's laid-out elements
  /// as (element, system, y of the element's position).
  static double firstLineY({
    required Iterable<({MusicalElement element, int system, double y})>
    elements,
    required int system,
    required double staffBaselineY,
    required double staffSpace,
  }) {
    final floor = fallbackFirstLineY(
      staffBaselineY: staffBaselineY,
      staffSpace: staffSpace,
    );
    var lowestInk = double.negativeInfinity;
    for (final positioned in elements) {
      if (positioned.system != system) continue;
      final element = positioned.element;
      if (element is! Note && element is! Chord && element is! Rest) continue;
      // The notehead's bottom edge: `noteheadBlack` is about 0.5 staff spaces
      // tall, so half of it plus a ledger line is inside 0.6.
      final bottom = positioned.y + staffSpace * 0.6;
      if (bottom > lowestInk) lowestInk = bottom;
    }
    if (lowestInk == double.negativeInfinity) return floor;
    final measured = lowestInk + staffSpace * 1.0;
    return measured > floor ? measured : floor;
  }
}

/// Paints lyric syllables.
class LyricPainter {
  /// The face the text is laid out with.
  final TextFace face;

  /// Creates a painter.
  const LyricPainter(this.face);

  /// What [syllable] prints: its text, or `-` for a hyphen syllable (the
  /// connecting hyphen between syllables of a word is drawn between them by
  /// the staff, not glued to the text).
  static String displayText(Syllable syllable) => switch (syllable.type) {
    SyllableType.hyphen => '-',
    _ => syllable.text,
  };

  /// Paints [text] in [style] centred on [noteX] and on the line at [y].
  void paint(
    NotationCanvas canvas,
    String text,
    double noteX,
    double y,
    TextRunStyle style,
  ) {
    final run = face.layout(text, style);
    canvas.drawTextRun(
      run,
      Offset2D(noteX - run.width * 0.5, y - run.height * 0.5),
    );
  }
}
