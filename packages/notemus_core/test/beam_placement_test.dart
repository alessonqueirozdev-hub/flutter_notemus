// Beam placement rules (doc/engraving/beams.md): slant, quantization against
// the staff lines, and clearance of every notehead in the group. Geometric
// assertions on `BeamAnalyzer`, which runs on the plain Dart VM.

import 'dart:math' as math;

import 'package:notemus_core/notemus_core.dart' hide StemDirection;
import 'package:notemus_core/src/beaming/beam_analyzer.dart';
import 'package:notemus_core/src/beaming/beam_group.dart';
import 'package:notemus_core/src/beaming/beam_types.dart';
import 'package:notemus_core/src/rendering/smufl_positioning_engine.dart';
import 'package:test/test.dart';

const _metadata = '''
{
  "engravingDefaults": {"stemThickness": 0.12, "beamThickness": 0.5, "beamSpacing": 0.25},
  "glyphAdvanceWidths": {"noteheadBlack": 1.18},
  "glyphBBoxes": {
    "noteheadBlack": {"bBoxNE": [1.18, 0.5], "bBoxSW": [0.0, -0.5]}
  },
  "glyphsWithAnchors": {
    "noteheadBlack": {"stemUpSE": [1.18, 0.168], "stemDownNW": [0.0, -0.168]}
  }
}
''';
const _glyphnames = '''
{"noteheadBlack": {"codepoint": "U+E0A4", "description": "Black notehead"}}
''';

const double _ss = 10.0;

/// Treble-clef staff positions (0 = B4, the middle line).
const _treble = <String, int>{
  'C4': -6, 'D4': -5, 'E4': -4, 'F4': -3, 'G4': -2, 'A4': -1, 'B4': 0, //
  'C5': 1, 'D5': 2, 'E5': 3, 'F5': 4, 'G5': 5, 'A5': 6, 'B5': 7, 'C6': 8,
  'A3': -8, 'F3': -10, 'D6': 9, 'E6': 10,
};

void main() {
  final metrics = SmuflJsonGlyphMetrics.fromJson(_metadata, _glyphnames);
  final engine = SMuFLPositioningEngine(metadataLoader: metrics);
  final analyzer = BeamAnalyzer(
    staffSpace: _ss,
    noteheadWidth: 1.18 * _ss,
    positioningEngine: engine,
  );

  const middleY = 100.0;

  /// Lays out a group of [names] at [spacing] staff spaces apart and returns
  /// the group together with every note's stem X and notehead Y.
  ({AdvancedBeamGroup group, List<double> stemX, List<double> noteY}) beam(
    List<String> names, {
    DurationType duration = DurationType.eighth,
    double spacing = 3.0,
    StemDirection? stemDirection,
  }) {
    final notes = [
      for (final name in names)
        Note(
          pitch: Pitch(step: name[0], octave: int.parse(name.substring(1))),
          duration: Duration(duration),
        ),
    ];
    final xs = <Note, double>{};
    final ys = <Note, double>{};
    final positions = <Note, int>{};
    for (var i = 0; i < notes.length; i++) {
      final p = _treble[names[i]]!;
      positions[notes[i]] = p;
      xs[notes[i]] = 50 + i * spacing * _ss;
      ys[notes[i]] = middleY - p * _ss / 2;
    }
    final group = analyzer.analyzeAdvancedBeamGroup(
      notes,
      TimeSignature(numerator: 4, denominator: 4),
      noteXPositions: xs,
      noteStaffPositions: positions,
      noteYPositions: ys,
      stemDirection: stemDirection,
    );
    // Stem X is the notehead X plus the same anchor offset at both ends.
    final offset = group.leftX - xs[notes.first]!;
    return (
      group: group,
      stemX: [for (final n in notes) xs[n]! + offset],
      noteY: [for (final n in notes) ys[n]!],
    );
  }

  /// Signed stem lengths in staff spaces (positive: notehead on the far side
  /// of the beam, as it must be).
  List<double> stems(
    ({AdvancedBeamGroup group, List<double> stemX, List<double> noteY}) b,
  ) {
    final up = b.group.stemDirection == StemDirection.up;
    return [
      for (var i = 0; i < b.stemX.length; i++)
        (up
                ? b.noteY[i] - b.group.interpolateBeamY(b.stemX[i])
                : b.group.interpolateBeamY(b.stemX[i]) - b.noteY[i]) /
            _ss,
    ];
  }

  /// The slant in staff spaces of height, positive when the beam rises.
  double slant(AdvancedBeamGroup g) => (g.leftY - g.rightY) / _ss;

  /// Centre of beam [level] (1 = primary) at the end [y] of the outer edge,
  /// in staff spaces from the middle line.
  double centre(AdvancedBeamGroup g, double y, int level) {
    final up = g.stemDirection == StemDirection.up;
    final inward = 0.25 + (level - 1) * 0.75; // half thickness + stack
    final edgeHeight = (middleY - y) / _ss;
    return up ? edgeHeight - inward : edgeHeight + inward;
  }

  group('slant', () {
    test('follows the interval from the first to the last note', () {
      final second = beam(['E4', 'F4']);
      final third = beam(['E4', 'G4']);
      final octave = beam(['E4', 'E5'], spacing: 6);
      expect(slant(second.group), closeTo(0.25, 1e-9));
      expect(slant(third.group), closeTo(0.5, 1e-9));
      expect(slant(octave.group), closeTo(1.5, 1e-9));
    });

    test('a descending line slants down', () {
      expect(slant(beam(['G5', 'E5']).group), closeTo(-0.5, 1e-9));
    });

    test('equal end notes give a horizontal beam', () {
      expect(slant(beam(['E4', 'G4', 'E4']).group), 0.0);
    });

    test('a concave group (inner note nearer the beam) is horizontal', () {
      // Stems up, the inner C5 is higher than both ends.
      expect(slant(beam(['E4', 'C5', 'G4']).group), 0.0);
      // Stems down, the inner F4 is lower than both ends.
      expect(slant(beam(['E5', 'F4', 'C5']).group), 0.0);
    });

    test('an alternating figure is horizontal', () {
      expect(slant(beam(['E4', 'G4', 'E4', 'G4']).group), 0.0);
    });

    test('notes close together take less than their interval', () {
      final wide = beam(['E4', 'E5'], spacing: 6);
      final close = beam(['E4', 'E5'], spacing: 1.5);
      expect(slant(close.group), lessThan(slant(wide.group)));
      final width = (close.group.rightX - close.group.leftX) / _ss;
      expect(
        slant(close.group),
        lessThanOrEqualTo(
          math.max(
                BeamAnalyzer.kBeamQuantum,
                width * BeamAnalyzer.kMaximumBeamSlope,
              ) +
              1e-6,
        ),
      );
    });

    test('idealSlantSpaces is the documented table', () {
      double ideal(List<int> p, {double width = 10}) =>
          BeamAnalyzer.idealSlantSpaces(
            staffPositions: p,
            stemUp: true,
            widthSpaces: width,
          );
      expect(ideal([-4, -4]), 0.0);
      expect(ideal([-4, -3]), 0.25);
      expect(ideal([-4, -2]), 0.5);
      expect(ideal([-4, -1]), 1.0);
      expect(ideal([-4, 0]), 1.0);
      expect(ideal([-4, 1]), 1.25);
      expect(ideal([-4, 3]), 1.5);
      expect(ideal([-4, 8]), 1.5);
      expect(ideal([3, -4]), -1.5);
      // Width 3 spaces: at most one space of slant.
      expect(ideal([-4, 3], width: 3), 1.0);
    });
  });

  group('quantization', () {
    test('isQuantizedBeamCentre accepts straddle, sit and hang only', () {
      // Inside the staff.
      expect(analyzer.isQuantizedBeamCentre(1.0), isTrue); // straddle
      expect(analyzer.isQuantizedBeamCentre(1.25), isTrue); // sit
      expect(analyzer.isQuantizedBeamCentre(0.75), isTrue); // hang
      expect(analyzer.isQuantizedBeamCentre(0.5), isFalse); // mid-space
      expect(analyzer.isQuantizedBeamCentre(-1.5), isFalse);
      expect(analyzer.isQuantizedBeamCentre(0.9), isFalse);
      // Clear of the staff: anything goes.
      expect(analyzer.isQuantizedBeamCentre(2.6), isTrue);
      expect(analyzer.isQuantizedBeamCentre(-3.1), isTrue);
    });

    test('every beam on the staff straddles, sits on or hangs from a line', () {
      const melodies = [
        ['E4', 'F4'],
        ['E4', 'G4', 'A4', 'B4'],
        ['C5', 'B4', 'A4', 'G4'],
        ['F4', 'D5'],
        ['B4', 'C5', 'D5', 'E5'],
        ['G5', 'F5', 'E5', 'D5'],
        ['A4', 'A4'],
        ['D5', 'G4', 'B4'],
      ];
      for (final durations in [
        DurationType.eighth,
        DurationType.sixteenth,
        DurationType.thirtySecond,
      ]) {
        final levels = switch (durations) {
          DurationType.eighth => 1,
          DurationType.sixteenth => 2,
          _ => 3,
        };
        for (final m in melodies) {
          final g = beam(m, duration: durations).group;
          for (var level = 1; level <= levels; level++) {
            for (final y in [g.leftY, g.rightY]) {
              final c = centre(g, y, level);
              expect(
                analyzer.isQuantizedBeamCentre(c),
                isTrue,
                reason:
                    '$m $durations: level $level centre '
                    '${c.toStringAsFixed(3)} spaces is mid-space',
              );
            }
          }
        }
      }
    });
  });

  group('stems and clearance', () {
    test('every stem is at least the minimum, every head clears the beam', () {
      const melodies = [
        ['E4', 'F5'],
        ['E4', 'E5', 'F4', 'D5'],
        ['C4', 'G5', 'C4'],
        ['G5', 'C4', 'G5'],
        ['A3', 'B4', 'E6'],
        ['F3', 'C6'],
      ];
      for (final d in [DurationType.eighth, DurationType.sixteenth]) {
        final min = analyzer.minimumStemLengthSpaces(
          beamCount: d == DurationType.eighth ? 1 : 2,
        );
        for (final m in melodies) {
          for (final s in stems(beam(m, duration: d))) {
            expect(s, greaterThanOrEqualTo(min - 1e-9), reason: '$m $d');
          }
        }
      }
    });

    test('the note nearest the beam gets the standard length', () {
      // A gentle line inside the staff: no rule forces anything longer than
      // the standard 3.5 spaces, give or take the quarter-space quantum.
      final s = stems(beam(['E4', 'F4', 'G4', 'A4']));
      final shortest = s.reduce(math.min);
      expect(shortest, greaterThanOrEqualTo(3.5));
      expect(shortest, lessThanOrEqualTo(3.5 + BeamAnalyzer.kBeamQuantum));
    });

    test('notes far below the staff reach the middle line', () {
      // Stems up from A3 and F3 (ledger lines below the treble staff): the
      // beam comes up to the middle line, here straddling it.
      final b = beam(['A3', 'F3', 'A3']);
      expect(b.group.stemDirection, StemDirection.up);
      expect(centre(b.group, b.group.leftY, 1), greaterThanOrEqualTo(-1e-9));
      expect(centre(b.group, b.group.rightY, 1), greaterThanOrEqualTo(-1e-9));
    });

    test('a forced direction is honoured and still clears the heads', () {
      // A low second voice: stems down below notes that would stem up alone.
      final b = beam([
        'A4',
        'G4',
        'F4',
        'E4',
      ], stemDirection: StemDirection.down);
      expect(b.group.stemDirection, StemDirection.down);
      for (final s in stems(b)) {
        expect(s, greaterThanOrEqualTo(3.5 - 1e-9));
      }
    });

    test('an over-long stem steepens the beam, within the width limit', () {
      // E4 to G5 is a tenth: the table's 1.5 spaces would leave E4 a stem of
      // 6.5 spaces against a maximum of 5.5, so the slant goes steeper.
      final b = beam(['E4', 'G5'], spacing: 6);
      final width = (b.group.rightX - b.group.leftX) / _ss;
      expect(slant(b.group), greaterThan(1.5));
      expect(
        slant(b.group),
        lessThanOrEqualTo(width * BeamAnalyzer.kMaximumBeamSlope + 1e-9),
      );
      expect(stems(b).reduce(math.max), lessThan(6.5));
    });
  });
}
