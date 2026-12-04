// The SMuFL engines run on the plain Dart VM against font metrics parsed from
// JSON, with no asset bundle. Parity with the Flutter adapter, for every
// Bravura glyph, is proven on the Flutter side
// (test/smufl/glyph_metrics_parity_test.dart).

import 'package:notemus_core/notemus_core.dart';
import 'package:notemus_core/src/beaming/beam_analyzer.dart';
import 'package:notemus_core/src/geometry/geometry.dart';
import 'package:notemus_core/src/rendering/smufl_positioning_engine.dart';
import 'package:notemus_core/src/smufl/glyph_metrics.dart';
import 'package:test/test.dart';

// The relevant slice of bravura_metadata.json and glyphnames.json.
const _metadata = '''
{
  "engravingDefaults": {"stemThickness": 0.12, "beamThickness": 0.5, "beamSpacing": 0.25},
  "glyphAdvanceWidths": {"noteheadBlack": 1.18},
  "glyphBBoxes": {
    "noteheadBlack": {"bBoxNE": [1.18, 0.5], "bBoxSW": [0.0, -0.5]},
    "accidentalSharp": {"bBoxNE": [0.996, 1.4], "bBoxSW": [0.0, -1.392]},
    "unnamedGlyph": {"bBoxNE": [1.0, 1.0], "bBoxSW": [0.0, 0.0]}
  },
  "glyphsWithAnchors": {
    "noteheadBlack": {"stemUpSE": [1.18, 0.168], "stemDownNW": [0.0, -0.168], "cutOutNW": [0.2, 0.3]}
  }
}
''';
const _glyphnames = '''
{
  "noteheadBlack": {"codepoint": "U+E0A4", "description": "Black notehead"},
  "accidentalSharp": {"codepoint": "U+E262", "description": "Sharp"}
}
''';

void main() {
  final metrics = SmuflJsonGlyphMetrics.fromJson(_metadata, _glyphnames);

  group('SmuflJsonGlyphMetrics', () {
    test('reads anchors, boxes, widths and engraving defaults', () {
      expect(
        metrics.glyphAnchor('noteheadBlack', 'stemUpSE'),
        const Offset2D(1.18, 0.168),
      );
      expect(metrics.glyphAnchor('noteheadBlack', 'nope'), isNull);
      expect(metrics.glyphWidth('noteheadBlack'), 1.18); // advance width
      expect(metrics.glyphWidth('accidentalSharp'), 0.996); // box width
      expect(metrics.glyphHeight('accidentalSharp'), closeTo(2.792, 1e-12));
      expect(metrics.engravingDefaultValue('stemThickness'), 0.12);
      expect(metrics.engravingDefaultValue('nope'), isNull);
    });

    test('like SmuflMetadata, a box without a glyphnames entry is ignored', () {
      expect(metrics.hasGlyph('unnamedGlyph'), isFalse);
      expect(metrics.glyphBox('unnamedGlyph'), isNull);
      expect(metrics.glyphWidth('unnamedGlyph'), 0.0);
    });
  });

  group('engines on JSON metrics', () {
    final engine = SMuFLPositioningEngine(metadataLoader: metrics);

    test('the positioning engine reads stem anchors from the metrics', () {
      expect(
        engine.getStemUpAnchor('noteheadBlack'),
        const Offset2D(1.18, 0.168),
      );
      expect(
        engine.getStemDownAnchor('noteheadBlack'),
        const Offset2D(0.0, -0.168),
      );
    });

    test('the beam analyzer beams two eighths without Flutter', () {
      final analyzer = BeamAnalyzer(
        staffSpace: 12,
        noteheadWidth: 1.18 * 12,
        positioningEngine: engine,
      );
      Note eighth(String step) => Note(
        pitch: Pitch(step: step, octave: 4),
        duration: const Duration(DurationType.eighth),
      );
      final notes = [eighth('G'), eighth('B')];
      final group = analyzer.analyzeAdvancedBeamGroup(
        notes,
        TimeSignature(numerator: 2, denominator: 4),
        noteXPositions: {notes[0]: 100, notes[1]: 130},
        noteStaffPositions: {notes[0]: -2, notes[1]: 0},
        noteYPositions: {notes[0]: 60, notes[1]: 48},
      );
      // Both below the middle line: stems up, beam above both noteheads.
      for (final note in notes) {
        final stemX = note == notes[0] ? 100.0 : 130.0;
        expect(group.interpolateBeamY(stemX), lessThan(48));
      }
    });
  });
}
