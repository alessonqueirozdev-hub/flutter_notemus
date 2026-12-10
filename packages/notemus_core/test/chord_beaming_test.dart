// Chords take part in beam groups (doc/engraving/beams.md, section 1).
//
// The beam grouper used to see only single notes: a chord was left out of the
// bar's timeline, so every later note lost its beat position and the notes on
// either side of an eighth-note chord were beamed together straight over it,
// while the chord drew a flag of its own.

import 'package:notemus_core/notemus_core.dart' hide StemDirection;
import 'package:notemus_core/src/beaming/beam_types.dart';
import 'package:notemus_core/src/layout/beam_grouper.dart';
import 'package:test/test.dart';

const _metadata = '''
{
  "engravingDefaults": {"stemThickness": 0.12, "beamThickness": 0.5, "beamSpacing": 0.25, "staffLineThickness": 0.13},
  "glyphAdvanceWidths": {"noteheadBlack": 1.18, "gClef": 2.684},
  "glyphBBoxes": {
    "noteheadBlack": {"bBoxNE": [1.18, 0.5], "bBoxSW": [0.0, -0.5]},
    "gClef": {"bBoxNE": [2.684, 4.392], "bBoxSW": [0.0, -2.632]}
  },
  "glyphsWithAnchors": {
    "noteheadBlack": {"stemUpSE": [1.18, 0.168], "stemDownNW": [0.0, -0.168]}
  }
}
''';
const _glyphnames = '''
{
  "noteheadBlack": {"codepoint": "U+E0A4", "description": "Black notehead"},
  "gClef": {"codepoint": "U+E050", "description": "G clef"}
}
''';

void main() {
  final metrics = SmuflJsonGlyphMetrics.fromJson(_metadata, _glyphnames);
  const ss = 10.0;

  Note eighth(String step, int octave) => Note(
    pitch: Pitch(step: step, octave: octave),
    duration: const Duration(DurationType.eighth),
  );
  Chord chord(List<Note> notes) =>
      Chord(notes: notes, duration: const Duration(DurationType.eighth));

  LayoutEngine laidOut(List<MusicalElement> music) {
    final engine = LayoutEngine(
      Staff(
        measures: [
          Measure()
            ..add(Clef(clefType: ClefType.treble))
            ..add(TimeSignature(numerator: 2, denominator: 4))
            ..elements.addAll(music),
        ],
      ),
      availableWidth: 800,
      metadata: metrics,
      staffSpace: ss,
    );
    engine.layout();
    return engine;
  }

  test('an eighth-note chord is a beat of the group, not a gap in it', () {
    final c5 = eighth('C', 5), d5 = eighth('D', 5), e5 = eighth('E', 5);
    final ch = chord([eighth('E', 4), eighth('G', 4)]);
    final engine = laidOut([c5, ch, d5, e5]);
    final key = BeamGrouper.chordBeamKey(ch);
    expect(engine.beamOf(c5), BeamType.start);
    expect(engine.beamOf(key), BeamType.end);
    expect(engine.beamOf(d5), BeamType.start);
    expect(engine.beamOf(e5), BeamType.end);
    expect(engine.advancedBeamGroups, hasLength(2));
    expect(engine.advancedBeamGroups.first.notes, [c5, key]);
  });

  test('the beam clears every notehead of a chord; the stem starts at the '
      'far one', () {
    // C5 then the chord E4-G4-C5: the farthest head from the middle line is
    // E4 (four steps below), so the stems point up, and the beam must clear
    // the chord's TOP head while the stem starts from its BOTTOM one.
    final c5 = eighth('C', 5);
    final e4 = eighth('E', 4), g4 = eighth('G', 4), top = eighth('C', 5);
    final ch = chord([e4, g4, top]);
    final engine = laidOut([c5, ch]);
    final group = engine.advancedBeamGroups.single;
    expect(group.stemDirection, StemDirection.up);

    final key = BeamGrouper.chordBeamKey(ch);
    final ys = engine.noteYPositions;
    final xs = engine.noteXPositions;
    expect(group.stemStartY[key], ys[e4]);

    final stemX =
        xs[key]! + (group.stemNoteXOffset[key] ?? 0) + (group.leftX - xs[c5]!);
    final beamY = group.interpolateBeamY(stemX);
    // Every head of the chord is below the beam by at least the minimum stem.
    for (final head in ch.notes) {
      expect((ys[head]! - beamY) / ss, greaterThanOrEqualTo(3.5 - 1e-9));
    }
  });

  test('a group of single notes carries no chord offsets', () {
    final engine = laidOut([
      eighth('C', 5),
      eighth('D', 5),
      eighth('E', 5),
      eighth('F', 5),
    ]);
    for (final group in engine.advancedBeamGroups) {
      expect(group.stemStartY, isEmpty);
      expect(group.stemNoteXOffset, isEmpty);
    }
  });
}
