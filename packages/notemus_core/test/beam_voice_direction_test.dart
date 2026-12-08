// Who decides a beam group (doc/engraving/beams.md, section 1): the voice
// sets the stem direction in a polyphonic bar, and a chord is a beat of the
// bar's timeline.

import 'package:notemus_core/notemus_core.dart' hide StemDirection;
import 'package:notemus_core/src/beaming/beam_types.dart';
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

  test('a chord is a beat of the timeline: no beam runs over it', () {
    // C5, an eighth-note chord, D5, E5 in 2/4. The grouper used to drop the
    // chord from the timeline, so C5 and D5 were beamed together straight
    // over it and E5 was left with a flag.
    final c5 = eighth('C', 5), d5 = eighth('D', 5), e5 = eighth('E', 5);
    final ch = chord([eighth('E', 4), eighth('G', 4)]);
    final engine = laidOut([c5, ch, d5, e5]);
    for (final group in engine.advancedBeamGroups) {
      expect(
        group.notes.contains(c5) && group.notes.contains(d5),
        isFalse,
        reason: 'C5 and D5 beamed together over the chord',
      );
    }
    expect(engine.beamOf(d5), BeamType.start);
    expect(engine.beamOf(e5), BeamType.end);
  });

  test('in a two-voice bar the beam follows the voice, not the pitch', () {
    // Voice 1 holds a high chord; voice 2 runs low eighths that, alone, would
    // stem up. As the lower voice they stem DOWN, with the beam under them.
    final low = [
      for (final step in ['A', 'B', 'A', 'B'])
        Note(
          pitch: Pitch(step: step, octave: 4),
          duration: const Duration(DurationType.eighth),
          voice: 2,
        ),
    ];
    final measure = MultiVoiceMeasure()
      ..elements.add(Clef(clefType: ClefType.treble))
      ..elements.add(TimeSignature(numerator: 2, denominator: 4))
      ..addVoice(
        Voice(
          number: 1,
          elements: [
            Chord(
              notes: [
                Note(
                  pitch: const Pitch(step: 'D', octave: 5),
                  duration: const Duration(DurationType.half),
                ),
                Note(
                  pitch: const Pitch(step: 'F', octave: 5),
                  duration: const Duration(DurationType.half),
                ),
              ],
              duration: const Duration(DurationType.half),
            ),
          ],
        ),
      )
      ..addVoice(Voice(number: 2, elements: low));
    final engine = LayoutEngine(
      Staff(measures: [measure]),
      availableWidth: 800,
      metadata: metrics,
      staffSpace: ss,
    );
    engine.layout();
    final groups = engine.advancedBeamGroups
        .where((g) => g.notes.any(low.contains))
        .toList();
    expect(groups, isNotEmpty);
    for (final group in groups) {
      expect(group.stemDirection, StemDirection.down);
      for (final note in group.notes) {
        final x =
            engine.noteXPositions[note]! +
            (group.leftX - engine.noteXPositions[group.notes.first]!);
        expect(
          group.interpolateBeamY(x),
          greaterThan(engine.noteYPositions[note]!),
        );
      }
    }
  });

  test("a beam clears the other voice's noteheads under it", () {
    // Voice 1 beams G4-A4 eighths with stems up; voice 2 holds a high chord
    // (E5-G5) right under where that beam would go. Clearing only its own
    // heads, the beam ran through the chord.
    final upper = [
      for (final step in ['G', 'A', 'G', 'A'])
        Note(
          pitch: Pitch(step: step, octave: 4),
          duration: const Duration(DurationType.eighth),
          voice: 1,
        ),
    ];
    final chordNotes = [
      Note(
        pitch: const Pitch(step: 'E', octave: 5),
        duration: const Duration(DurationType.half),
      ),
      Note(
        pitch: const Pitch(step: 'G', octave: 5),
        duration: const Duration(DurationType.half),
      ),
    ];
    final measure = MultiVoiceMeasure()
      ..elements.add(Clef(clefType: ClefType.treble))
      ..elements.add(TimeSignature(numerator: 2, denominator: 4))
      ..addVoice(Voice(number: 1, elements: upper))
      ..addVoice(
        Voice(
          number: 2,
          elements: [
            Chord(
              notes: chordNotes,
              duration: const Duration(DurationType.half),
            ),
          ],
        ),
      );
    final engine = LayoutEngine(
      Staff(measures: [measure]),
      availableWidth: 800,
      metadata: metrics,
      staffSpace: ss,
    );
    engine.layout();
    final group = engine.advancedBeamGroups.firstWhere(
      (g) => g.notes.contains(upper.first),
    );
    expect(group.stemDirection, StemDirection.up);
    final xs = engine.noteXPositions;
    final offset = group.leftX - xs[group.notes.first]!;
    // The chord's top head is G5; the beam's inner edge (half a space below
    // the outer edge for one beam) stays above it.
    final topHeadY = engine.noteYPositions[chordNotes.last]!;
    final chordX = xs[chordNotes.last]! + offset;
    final beamInnerEdge = group.interpolateBeamY(chordX) + 0.5 * ss;
    expect(beamInnerEdge, lessThanOrEqualTo(topHeadY - 0.5 * ss));
  });
}
