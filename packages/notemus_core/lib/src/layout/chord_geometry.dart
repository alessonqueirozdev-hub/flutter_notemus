// lib/src/layout/chord_geometry.dart
//
// The horizontal geometry of a chord (stem direction, cluster offsets,
// accidental columns, extents), shared by the layout and the renderer. Moved
// out of `ChordRenderer` (package:flutter_notemus) so the layout can resolve
// it without Flutter; `ChordRenderer`'s statics of the same names delegate
// here. The code is the same, line for line, except that it reads a
// [GlyphMetrics] where it read `SmuflMetadata`.

import 'dart:math' as math;

import '../../core/core.dart';
import '../rendering/accidental_resolver.dart';
import '../rendering/staff_position_calculator.dart';
import '../smufl/glyph_metrics.dart';

/// Everything about a chord's HORIZONTAL geometry, resolved once so the layout
/// engine and [ChordRenderer] cannot disagree about it.
///
/// This class exists because they did. Measured before it:
///
/// * a chord with 2, 3, 4 **or** 5 accidentals reported
///   `LayoutEngine.elementLeftExtent = 25.82 px` — one column's worth — while
///   [ChordRenderer] packed the accidentals into as many columns as they
///   needed and drew each one further left by the previous column's width, so
///   a five-accidental stack overran its reservation and collided with the
///   previous note;
/// * `C5-D5-E5` (two seconds, therefore a displaced notehead) and `C5-E5-G5`
///   (no seconds, no displacement) both reserved exactly 14.16 px and gave all
///   three notes the SAME `noteXPositions`, while the renderer offset the
///   second-cluster noteheads by a full notehead width at draw time.
///
/// Both numbers now come from [ChordRenderer.resolveGeometry], which is the
/// single implementation of the Behind Bars (Gould p.68-69 seconds, p.79-80
/// accidental columns) packing. Everything is expressed in pixels RELATIVE TO
/// THE CHORD'S ORIGIN — the X the layout gives the chord — so a caller only
/// ever adds `basePosition.dx`.
class ChordGeometry {
  /// The chord's notes sorted top -> bottom (descending staff position); every
  /// other list in this class is parallel to it.
  final List<Note> notesTopToBottom;

  /// Printed staff position of each note (0 = middle line), already including
  /// any 8va/8vb displacement.
  final List<int> staffPositions;

  /// Horizontal displacement of each notehead from the chord origin, in px:
  /// 0 for a note in the main column, `±` one notehead width for the members
  /// of a cluster of seconds.
  final List<double> clusterOffsets;

  /// Stem direction resolved for the whole chord.
  final bool stemUp;

  /// Left X of each accidental column, relative to the chord origin, indexed
  /// by column number (0 = closest to the noteheads). Empty when no accidental
  /// displays.
  final List<double> accidentalColumnLeftX;

  /// Column assigned to each accidental, keyed by the note's index in
  /// [notesTopToBottom]. Notes whose accidental is suppressed are absent.
  final Map<int, int> accidentalColumnOfNote;

  /// Total width of the accidental block, in px — every used column plus one
  /// gap each, the last of which separates column 0 from the leftmost
  /// notehead. 0 when nothing displays.
  final double accidentalBlockWidth;

  /// How far the chord reaches to the LEFT of its origin: the accidental block
  /// plus whatever a stem-down cluster pushed past the origin.
  final double leftExtent;

  /// How far the chord reaches to the RIGHT of its origin: the rightmost
  /// notehead's right edge plus its augmentation dots.
  final double rightExtent;

  const ChordGeometry({
    required this.notesTopToBottom,
    required this.staffPositions,
    required this.clusterOffsets,
    required this.stemUp,
    required this.accidentalColumnLeftX,
    required this.accidentalColumnOfNote,
    required this.accidentalBlockWidth,
    required this.leftExtent,
    required this.rightExtent,
  });

  /// Total horizontal advance of the chord, in px.
  double get width => leftExtent + rightExtent;

  /// X of [note]'s notehead relative to the chord origin, or 0.0 for a note
  /// that does not belong to this chord.
  double offsetOf(Note note) {
    for (var i = 0; i < notesTopToBottom.length; i++) {
      if (identical(notesTopToBottom[i], note)) return clusterOffsets[i];
    }
    return 0.0;
  }
}

/// Pure chord-layout rules (Behind Bars p.68-69 seconds, p.79-80 accidental
/// columns), used by the layout engine and by `ChordRenderer`.
abstract final class ChordLayout {
  static List<double> calculateClusterOffsets({
    required List<int> positions,
    required bool stemUp,
    required double clusterOffset,
  }) {
    final offsets = List<double>.filled(positions.length, 0.0);
    int runStart = 0;

    while (runStart < positions.length) {
      int runEnd = runStart;
      while (runEnd < positions.length - 1 &&
          (positions[runEnd] - positions[runEnd + 1]).abs() <= 1) {
        runEnd++;
      }

      if (runEnd > runStart) {
        // Per "Behind Bars" (Gould p.68-69):
        // Stem-UP:   upper note of each adjacent pair shifts RIGHT (+)
        // Stem-DOWN: lower note of each adjacent pair shifts LEFT  (-)
        // Positions list is sorted highest-first, so:
        //   index 0 = topmost note, index N-1 = bottommost note
        final shiftSign = stemUp ? 1.0 : -1.0;
        for (int index = runStart; index <= runEnd; index++) {
          final bool shouldShift = stemUp
              ? (runEnd - index) % 2 ==
                    1 // stem-up: shifts upper note right
              : (index - runStart) % 2 ==
                    1; // stem-down: shifts lower note left
          offsets[index] = shouldShift ? (shiftSign * clusterOffset) : 0.0;
        }
      }

      runStart = runEnd + 1;
    }

    return offsets;
  }

  /// Selects which note in a chord carries the lyric line (issue #12).
  ///
  /// A chord shows a single lyric line, so the first note that has non-empty
  /// syllables wins; returns null when no note in the chord has lyrics.
  static Note? lyricNoteFor(Chord chord) {
    for (final note in chord.notes) {
      if (note.syllables != null && note.syllables!.isNotEmpty) {
        return note;
      }
    }
    return null;
  }

  /// Whether [chord]'s stem points up.
  ///
  /// [stemDirection] is the layout's decision (`LayoutEngine.stemDirectionOf`)
  /// and wins when given: [StemDirection.up] and [StemDirection.down] force,
  /// [StemDirection.auto] takes the positional rule whatever the voice number
  /// says. Without it the older voice-parity rule applies.
  static bool resolveStemDirection({
    required Chord chord,
    required List<int> positions,
    int? voiceNumber,
    StemDirection? stemDirection,
  }) {
    if (stemDirection == StemDirection.up) return true;
    if (stemDirection == StemDirection.down) return false;
    if (stemDirection == null) {
      if (voiceNumber != null) {
        return voiceNumber.isOdd;
      }

      if (chord.voice != null) {
        return chord.voice!.isOdd;
      }
    }

    // Behind Bars: stem direction follows the note furthest from the middle
    // line — if it is below the middle (negative position) the stem points up,
    // otherwise down. This mirrors the single-note rule (staffPosition < 0) and
    // resolves the middle-line case to stem-down.
    final mostExtremePos = positions.reduce(
      (left, right) => left.abs() > right.abs() ? left : right,
    );
    return mostExtremePos < 0;
  }

  /// Horizontal gap, in staff spaces, between two accidental columns and
  /// between column 0 and the leftmost notehead.
  static const double defaultColumnGapSpaces = 0.22;

  /// Assigns chord accidentals to columns (0 = closest to the chord) by greedy
  /// top-to-bottom first-fit: each accidental is placed in the rightmost column
  /// where it clears every accidental already there by the required vertical
  /// clearance, following "Behind Bars" (Gould, p. 79-80) — the highest
  /// accidental takes column 0, and every following accidental that would
  /// collide moves one column further LEFT.
  ///
  /// [clearancesHalfSpaces] carries, per accidental, the vertical space its own
  /// glyph needs (glyph height + gap, in half staff spaces). Two accidentals
  /// sharing a column must be at least the AVERAGE of their two clearances
  /// apart: each contributes half its own height to the required centre-to-
  /// centre distance. For two equal glyphs — the overwhelmingly common case —
  /// the average is that same clearance, so uniform chords are unaffected;
  /// mixed heights (a double-flat above a sharp) are no longer judged by the
  /// second glyph's clearance alone.
  ///
  /// [staffPositionsTopToBottom] and [clearancesHalfSpaces] are parallel and
  /// must be ordered top -> bottom (descending staff position). Returns the
  /// column index per input accidental. Pure/static so it can be unit-tested.
  static List<int> assignAccidentalColumns(
    List<int> staffPositionsTopToBottom,
    List<double> clearancesHalfSpaces,
  ) {
    final columns = List<int>.filled(staffPositionsTopToBottom.length, 0);
    final members = <int, List<int>>{};
    for (var i = 0; i < staffPositionsTopToBottom.length; i++) {
      var column = 0;
      while (true) {
        final ms = members[column];
        var collides = false;
        if (ms != null) {
          for (final k in ms) {
            final required =
                (clearancesHalfSpaces[i] + clearancesHalfSpaces[k]) * 0.5;
            if ((staffPositionsTopToBottom[i] - staffPositionsTopToBottom[k])
                    .abs() <
                required) {
              collides = true;
              break;
            }
          }
        }
        if (!collides) break;
        column++;
      }
      columns[i] = column;
      (members[column] ??= <int>[]).add(i);
    }
    return columns;
  }

  /// Total horizontal space, in staff spaces, reserved by a chord's accidental
  /// block: every used column's width plus one [columnGapSpaces] gap per column
  /// (the last of which separates column 0 from the leftmost notehead).
  ///
  /// [columnWidthsSpaces] is indexed by column number, so its length is exactly
  /// the number of columns actually used — the reserved width therefore grows
  /// only with the columns the packing produced.
  static double accidentalBlockWidthSpaces(
    List<double> columnWidthsSpaces, {
    double columnGapSpaces = defaultColumnGapSpaces,
  }) {
    var total = 0.0;
    for (final width in columnWidthsSpaces) {
      total += width + columnGapSpaces;
    }
    return total;
  }

  /// Effective accidental glyph of [note] after within-measure resolution:
  /// null = suppress, the natural glyph on a revert, else the note's own.
  ///
  /// F-02: chord accidentals are chosen HERE and nowhere else, so the layout's
  /// reservation and the drawing always agree about which glyphs exist.
  static String? effectiveAccidentalGlyph(
    Note note,
    Map<Note, AccidentalDisplay>? decisions,
  ) {
    switch (decisions?[note] ?? AccidentalDisplay.show) {
      case AccidentalDisplay.hide:
        return null;
      case AccidentalDisplay.natural:
        return 'accidentalNatural';
      case AccidentalDisplay.show:
        return note.pitch.accidentalGlyph;
    }
  }

  /// Width of one accidental column entry, in staff spaces, INCLUDING any
  /// cautionary parentheses or editorial brackets around it (F-16).
  ///
  /// Same rule as `AccidentalGlyphs.decoratedWidthSpaces`, expressed as a
  /// pure function of the metadata so the layout engine — which has no
  /// renderer instance and no canvas — can ask for the identical number.
  /// Everything it is built from — the enclosing glyph names, the gap AND the
  /// single-glyph width lookup — comes from [AccidentalRenderer], so this is
  /// only the arithmetic that combines them.
  ///
  /// The glyph width used to be a private `widthOf` closure restating
  /// [AccidentalGlyphs.glyphWidthSpacesFor] line for line — the second copy
  /// wave 2 extracted the shared helper to remove, left behind. Verified
  /// before collapsing (`probe/W4G_widthof_test.dart`): over all 235
  /// `accidental*` glyph names in `assets/smufl/glyphnames.json` plus
  /// `noteheadBlack`, `gClef`, `restQuarter`, an unknown name and the empty
  /// string — 240 glyphs bare, and the same 240 times the 3
  /// [AccidentalParenthesis] values decorated, 960 comparisons — the closure
  /// and the shared helper returned bit-identical doubles in 960/960 cases,
  /// 0 disagreements. No pixel can move.
  static double decoratedAccidentalWidthSpaces(
    GlyphMetrics metadata,
    String glyphName,
    AccidentalParenthesis paren,
  ) {
    double widthOf(String glyph) =>
        AccidentalGlyphs.glyphWidthSpacesFor(metadata, glyph);

    final left = AccidentalGlyphs.leftSignGlyph(paren);
    final right = AccidentalGlyphs.rightSignGlyph(paren);
    if (left == null || right == null) return widthOf(glyphName);
    return widthOf(left) +
        widthOf(glyphName) +
        widthOf(right) +
        (2 * AccidentalGlyphs.parenthesisGapSpaces);
  }

  /// Vertical clearance, in staff positions (= half spaces), that two
  /// accidentals sharing a column need between their centres: the glyph's own
  /// height plus a small gap.
  static double accidentalClearanceHalfSpaces(
    GlyphMetrics metadata,
    String glyph,
  ) {
    final box = metadata.glyphBox(glyph);
    final heightSpaces = box?.height ?? 2.7;
    return (heightSpaces * 2.0) + 0.5;
  }

  /// Notehead width, in staff spaces, of the glyph a chord of this duration
  /// draws. Bravura's `noteheadBlack` is 1.18.
  static double noteheadWidthSpaces(
    GlyphMetrics metadata,
    DurationType durationType,
  ) => metadata.glyphBox(durationType.glyphName)?.width ?? 1.18;

  /// Extra width, in px, that [dots] augmentation dots add to the right of a
  /// notehead.
  ///
  /// `DotRenderer` puts the first dot at the notehead CENTRE + 1.0 staff space
  /// and each further dot 0.6 further right, so the block ends about 0.7 staff
  /// spaces past the notehead's right edge.
  static double dotExtentPx(int dots, double staffSpace) =>
      dots <= 0 ? 0.0 : (0.7 + (dots - 1) * 0.6) * staffSpace;

  /// Resolves the one horizontal geometry both the layout engine and [render]
  /// use. See [ChordGeometry] for what each field means and for the
  /// measurements that motivated extracting it.
  ///
  /// [extraOctaveShift] is the 8va/8vb displacement in force (ADR-003: it
  /// changes only WHERE the chord is printed), and it matters here because the
  /// staff positions drive the stem-direction vote, the cluster detection and
  /// the accidental column packing alike.
  static ChordGeometry resolveGeometry({
    required Chord chord,
    required Clef clef,
    required GlyphMetrics metadata,
    required double staffSpace,
    int extraOctaveShift = 0,
    int? voiceNumber,
    Map<Note, AccidentalDisplay>? accidentalDecisions,
    StemDirection? stemDirection,
  }) {
    int posOf(Note n) => StaffPositionCalculator.calculate(
      n.pitch,
      clef,
      extraOctaveShift: extraOctaveShift,
    );

    final sortedNotes = [...chord.notes]
      ..sort((a, b) => posOf(b).compareTo(posOf(a)));
    final positions = sortedNotes.map(posOf).toList();
    final dots = dotExtentPx(chord.duration.dots, staffSpace);

    if (sortedNotes.isEmpty) {
      return ChordGeometry(
        notesTopToBottom: const <Note>[],
        staffPositions: const <int>[],
        clusterOffsets: const <double>[],
        stemUp: true,
        accidentalColumnLeftX: const <double>[],
        accidentalColumnOfNote: const <int, int>{},
        accidentalBlockWidth: 0.0,
        leftExtent: 0.0,
        rightExtent: dots,
      );
    }

    final stemUp = resolveStemDirection(
      chord: chord,
      positions: positions,
      voiceNumber: voiceNumber,
      stemDirection: stemDirection,
    );

    final noteheadWidthPx =
        noteheadWidthSpaces(metadata, chord.duration.type) * staffSpace;
    final clusterOffsets = calculateClusterOffsets(
      positions: positions,
      stemUp: stemUp,
      clusterOffset: noteheadWidthPx * 1.04,
    );

    // Accidentals that actually display, top -> bottom.
    final accIdx = <int>[
      for (var i = 0; i < sortedNotes.length; i++)
        if (effectiveAccidentalGlyph(sortedNotes[i], accidentalDecisions) !=
            null)
          i,
    ];
    final assignedColumns = assignAccidentalColumns(
      [for (final i in accIdx) positions[i]],
      [
        for (final i in accIdx)
          accidentalClearanceHalfSpaces(
            metadata,
            effectiveAccidentalGlyph(sortedNotes[i], accidentalDecisions)!,
          ),
      ],
    );

    final columnOfNote = <int, int>{};
    final columnWidthSpaces = <int, double>{};
    for (var n = 0; n < accIdx.length; n++) {
      final i = accIdx[n];
      final column = assignedColumns[n];
      columnOfNote[i] = column;
      columnWidthSpaces[column] = math.max(
        columnWidthSpaces[column] ?? 0.0,
        decoratedAccidentalWidthSpaces(
          metadata,
          effectiveAccidentalGlyph(sortedNotes[i], accidentalDecisions)!,
          sortedNotes[i].accidentalParenthesis,
        ),
      );
    }

    final minOffset = clusterOffsets.reduce(math.min);
    final maxOffset = clusterOffsets.reduce(math.max);

    var blockWidth = 0.0;
    final columnLeftX = <double>[];
    if (columnOfNote.isNotEmpty) {
      final maxColumn = columnOfNote.values.reduce(math.max);
      // Greedy first-fit never skips a column, so 0..maxColumn are all in use
      // and this list's length IS the number of columns used.
      final columnWidths = <double>[
        for (var c = 0; c <= maxColumn; c++) (columnWidthSpaces[c] ?? 1.0),
      ];
      blockWidth = accidentalBlockWidthSpaces(columnWidths) * staffSpace;

      // Column 0 sits one gap to the LEFT of the leftmost notehead edge (which
      // may itself be cluster-shifted); each further column is offset left by
      // the previous column's own width plus a gap.
      const gapSpaces = defaultColumnGapSpaces;
      var cursorRightEdge = minOffset - gapSpaces * staffSpace;
      for (var c = 0; c <= maxColumn; c++) {
        final widthPx = columnWidths[c] * staffSpace;
        columnLeftX.add(cursorRightEdge - widthPx);
        cursorRightEdge = columnLeftX[c] - gapSpaces * staffSpace;
      }
    }

    return ChordGeometry(
      notesTopToBottom: sortedNotes,
      staffPositions: positions,
      clusterOffsets: clusterOffsets,
      stemUp: stemUp,
      accidentalColumnLeftX: columnLeftX,
      accidentalColumnOfNote: columnOfNote,
      accidentalBlockWidth: blockWidth,
      // A stem-down cluster pushes a notehead LEFT of the origin, so the space
      // the chord needs on its left is the accidental block plus that
      // displacement. `minOffset` is <= 0 by construction.
      leftExtent: blockWidth - minOffset,
      rightExtent: maxOffset + noteheadWidthPx + dots,
    );
  }
}

/// The parts of accidental drawing the layout needs without a renderer:
/// which glyphs enclose a parenthesised accidental and how wide a glyph is.
/// `AccidentalRenderer`'s statics of the same names delegate here.
abstract final class AccidentalGlyphs {
  /// Gap, in staff spaces, between an accidental and each enclosing sign.
  static const double parenthesisGapSpaces = 0.16;

  /// SMuFL glyph drawn to the LEFT of an accidental for [paren], or null when
  /// the accidental is not enclosed.
  static String? leftSignGlyph(AccidentalParenthesis paren) {
    return switch (paren) {
      AccidentalParenthesis.none => null,
      AccidentalParenthesis.parentheses => 'accidentalParensLeft',
      AccidentalParenthesis.brackets => 'accidentalBracketLeft',
    };
  }

  /// SMuFL glyph drawn to the RIGHT of an accidental for [paren], or null when
  /// the accidental is not enclosed.
  static String? rightSignGlyph(AccidentalParenthesis paren) {
    return switch (paren) {
      AccidentalParenthesis.none => null,
      AccidentalParenthesis.parentheses => 'accidentalParensRight',
      AccidentalParenthesis.brackets => 'accidentalBracketRight',
    };
  }

  /// Width of [glyphName] in staff spaces: the real bounding box when
  /// [metadata] carries one, the advance width otherwise, and 1.0 as the
  /// last-resort fallback for a name the font does not know.
  static double glyphWidthSpacesFor(GlyphMetrics metadata, String glyphName) {
    final box = metadata.glyphBox(glyphName);
    final width = box?.width ?? metadata.glyphAdvanceWidth(glyphName) ?? 0.0;
    return width > 0 ? width : 1.0;
  }
}

/// Which rest glyph a duration draws. `RestRenderer.glyphNameFor` delegates
/// here; the layout reserves this glyph's advance width.
abstract final class RestGlyphs {
  /// Staff position the rest glyph's SMuFL origin is drawn at (0 = middle
  /// line), per Behind Bars (Gould p.109-110): a whole rest hangs from the
  /// fourth line, a half rest sits on the middle line, shorter rests are
  /// centred on it; an even voice number puts the rest in the lower half of
  /// the staff instead. `RestRenderer.staffPositionFor` draws with this.
  static int staffPositionFor(DurationType durationType, {int? voiceNumber}) {
    final isVoiceDown = voiceNumber != null && voiceNumber.isEven;
    switch (durationType) {
      case DurationType.whole:
        return isVoiceDown ? -2 : 2;
      case DurationType.half:
        return isVoiceDown ? -4 : 0;
      default:
        return isVoiceDown ? -4 : 0;
    }
  }

  /// The SMuFL rest glyph for [durationType]; shorter than a 64th falls back
  /// to `restQuarter`, which is what the renderer has always drawn for them.
  static String glyphNameFor(DurationType durationType) {
    switch (durationType) {
      case DurationType.whole:
        return 'restWhole';
      case DurationType.half:
        return 'restHalf';
      case DurationType.quarter:
        return 'restQuarter';
      case DurationType.eighth:
        return 'rest8th';
      case DurationType.sixteenth:
        return 'rest16th';
      case DurationType.thirtySecond:
        return 'rest32nd';
      case DurationType.sixtyFourth:
        return 'rest64th';
      default:
        return 'restQuarter';
    }
  }
}
