// The shortest-relative spacing law (doc/engraving/horizontal-spacing.md):
// the law itself, how the layout applies it, and the line breaker's hooks
// for it. Runs on the plain Dart VM.

import 'dart:math' as math;

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

const _metadata = '''
{
  "engravingDefaults": {"stemThickness": 0.12, "beamThickness": 0.5, "beamSpacing": 0.25, "staffLineThickness": 0.13},
  "glyphAdvanceWidths": {"noteheadBlack": 1.18, "gClef": 2.684, "accidentalSharp": 0.996},
  "glyphBBoxes": {
    "noteheadBlack": {"bBoxNE": [1.18, 0.5], "bBoxSW": [0.0, -0.5]},
    "gClef": {"bBoxNE": [2.684, 4.392], "bBoxSW": [0.0, -2.632]},
    "accidentalSharp": {"bBoxNE": [0.996, 1.4], "bBoxSW": [0.0, -1.4]}
  },
  "glyphsWithAnchors": {
    "noteheadBlack": {"stemUpSE": [1.18, 0.168], "stemDownNW": [0.0, -0.168]}
  }
}
''';
const _glyphnames = '''
{
  "noteheadBlack": {"codepoint": "U+E0A4", "description": "Black notehead"},
  "gClef": {"codepoint": "U+E050", "description": "G clef"},
  "accidentalSharp": {"codepoint": "U+E262", "description": "Sharp"}
}
''';

void main() {
  final metrics = SmuflJsonGlyphMetrics.fromJson(_metadata, _glyphnames);
  const sp = 10.0;

  Note note(
    String step,
    DurationType type, {
    AccidentalType? accidental,
    List<Syllable>? lyrics,
  }) => Note(
    pitch: Pitch(
      step: step,
      octave: 4,
      alter: accidental == AccidentalType.sharp ? 1.0 : 0.0,
      accidentalType: accidental,
    ),
    duration: Duration(type),
    syllables: lyrics,
  );

  List<double> noteXs(
    List<MusicalElement> body, {
    SpacingPreferences? preferences,
    int beats = 4,
  }) {
    final engine = LayoutEngine(
      Staff(
        measures: [
          Measure()
            ..add(Clef(clefType: ClefType.treble))
            ..add(TimeSignature(numerator: beats, denominator: 4))
            ..elements.addAll(body),
        ],
      ),
      availableWidth: 4000,
      staffSpace: sp,
      metadata: metrics,
      spacingPreferences: preferences,
    );
    return [
      for (final pe in engine.layout())
        if (pe.element is Note) pe.position.dx,
    ];
  }

  List<double> steps(List<double> xs) => [
    for (var i = 1; i < xs.length; i++) (xs[i] - xs[i - 1]) / sp,
  ];

  group('IntelligentSpacingEngine.lawDistance', () {
    final engine = IntelligentSpacingEngine();
    const q = 0.25;

    test('the shortest value gets quarterSpace when it is a quarter', () {
      expect(
        engine.lawDistance(q, q),
        closeTo(SpacingPreferences.defaultQuarterSpace, 1e-9),
      );
    });

    test('each halving of the shortest value multiplies its space by the '
        'halving ratio', () {
      const r = SpacingPreferences.defaultShortestHalvingRatio;
      const quarter = SpacingPreferences.defaultQuarterSpace;
      expect(engine.lawDistance(q / 2, q / 2), closeTo(quarter * r, 1e-9));
      expect(engine.lawDistance(q / 4, q / 4), closeTo(quarter * r * r, 1e-9));
    });

    test('longer values grow by sqrt(2) per doubling within a system', () {
      for (final ref in [1 / 32, 1 / 16, 1 / 8, 1 / 4]) {
        for (var d = ref; d <= 1.0; d *= 2) {
          expect(
            engine.lawDistance(2 * d, ref) / engine.lawDistance(d, ref),
            closeTo(math.sqrt2, 1e-9),
          );
        }
      }
    });

    test('a semiquaver context gives the crotchet about 3.5 spaces', () {
      expect(engine.lawDistance(q, 1 / 16), inInclusiveRange(3.2, 3.6));
    });

    test('the reference is clamped to 1/32 .. 1/2', () {
      expect(
        engine.lawDistance(1 / 32, 1 / 2048),
        engine.lawDistance(1 / 32, 1 / 32),
      );
      expect(engine.lawDistance(1.0, 1.0), engine.lawDistance(1.0, 0.5));
    });

    test('referenceExponent predicts the distance at another reference', () {
      final g = engine.referenceExponent;
      expect(g, greaterThan(0));
      final at16 = engine.lawDistance(q, 1 / 16);
      final at8 = engine.lawDistance(q, 1 / 8);
      expect(at8 / at16, closeTo(math.pow(0.5, g), 1e-9));
    });
  });

  group('LayoutEngine with the shortest-relative law', () {
    test('equal durations get equal space', () {
      final xs = noteXs([
        for (final s in ['C', 'D', 'E', 'F']) note(s, DurationType.quarter),
      ]);
      final d = steps(xs);
      for (final step in d) {
        expect(step, closeTo(d.first, 1e-6));
      }
      // Quarters are the shortest value here: quarterSpace apart.
      expect(d.first, closeTo(SpacingPreferences.defaultQuarterSpace, 1e-6));
    });

    test('an accidental that fits in the space costs nothing', () {
      final plain = steps(
        noteXs([
          for (final s in ['C', 'D', 'E', 'F']) note(s, DurationType.quarter),
        ]),
      );
      final sharp = steps(
        noteXs([
          note('C', DurationType.quarter),
          note('D', DurationType.quarter, accidental: AccidentalType.sharp),
          note('E', DurationType.quarter),
          note('F', DurationType.quarter),
        ]),
      );
      for (var i = 0; i < plain.length; i++) {
        expect(sharp[i], closeTo(plain[i], 1e-6));
      }
    });

    test('an accidental that does not fit widens only its own step', () {
      final body = [
        for (var i = 0; i < 16; i++)
          note(
            i == 5 ? 'F' : 'C',
            DurationType.sixteenth,
            accidental: i == 5 ? AccidentalType.sharp : null,
          ),
      ];
      final d = steps(noteXs(body));
      final widened = d[4];
      for (var i = 0; i < d.length; i++) {
        if (i == 4) continue;
        expect(d[i], closeTo(d[0], 1e-6), reason: 'step $i');
      }
      expect(widened, greaterThan(d[0] + 0.5));
      // The sharp clears the previous notehead by the note clearance.
      expect(
        widened,
        closeTo(
          1.18 + 0.996 + 0.3 + SpacingPreferences.defaultNoteClearance,
          1e-6,
        ),
      );
    });

    test('a long syllable widens its step, not the bar', () {
      final d = steps(
        noteXs([
          note('C', DurationType.quarter, lyrics: [Syllable(text: 'a')]),
          note(
            'D',
            DurationType.quarter,
            lyrics: [Syllable(text: 'Extraordinarily')],
          ),
          note('E', DurationType.quarter, lyrics: [Syllable(text: 'a')]),
          note('F', DurationType.quarter, lyrics: [Syllable(text: 'b')]),
        ]),
      );
      expect(d[0], greaterThan(d[2] + 0.5));
      expect(d[1], greaterThan(d[2] + 0.5));
      expect(d[2], closeTo(SpacingPreferences.defaultQuarterSpace, 1e-6));
    });

    test('the legacy law keeps the 3.x gap of 3.5 * sqrt(d / quarter)', () {
      final d = steps(
        noteXs([
          for (final s in ['C', 'D', 'E', 'F']) note(s, DurationType.quarter),
        ], preferences: SpacingPreferences.legacy),
      );
      for (final step in d) {
        expect(step, closeTo(1.18 + 3.5, 1e-6));
      }
    });

    test('is tighter than the legacy law', () {
      List<MusicalElement> bar() => [
        for (var i = 0; i < 8; i++) note('C', DurationType.eighth),
      ];
      final relative = noteXs(bar());
      final legacy = noteXs(bar(), preferences: SpacingPreferences.legacy);
      expect(
        relative.last - relative.first,
        lessThan(0.75 * (legacy.last - legacy.first)),
      );
    });
  });

  group('SystemBreaker hooks for the shortest-relative law', () {
    test('a piece does not end with a lonely measure', () {
      // Five measures where four fill a line exactly: the cheapest plan
      // leaves the fifth alone on the last system.
      final spans = [
        for (var i = 0; i < 5; i++) const MeasureSpan(fixed: 5, elastic: 20),
      ];
      final plain = SystemBreaker.breakSystems(spans, 100);
      expect(plain.last.length, 1);
      final lines = SystemBreaker.breakSystems(
        spans,
        100,
        options: const SystemBreakerOptions(shortLastPenalty: 1e6),
      );
      expect(lines.last.length, greaterThan(1));
      expect(lines.first.start, 0);
      expect(lines.last.end, 4);
    });

    test('a single measure may still stand alone', () {
      final lines = SystemBreaker.breakSystems(
        const [MeasureSpan(fixed: 5, elastic: 20)],
        100,
        options: const SystemBreakerOptions(shortLastPenalty: 1e6),
      );
      expect(lines, hasLength(1));
    });

    test('elastic width follows the system shortest value', () {
      const g = 0.1;
      final spans = [
        const MeasureSpan(
          fixed: 5,
          elastic: 20,
          shortest: 1 / 4,
          reference: 1 / 16,
        ),
        const MeasureSpan(
          fixed: 5,
          elastic: 20,
          shortest: 1 / 16,
          reference: 1 / 16,
        ),
      ];
      const options = SystemBreakerOptions(referenceExponent: g);
      // Alone, the quarter measure is measured against a quarter.
      expect(
        SystemBreaker.elasticOf(spans, 0, 0, options),
        closeTo(20 * math.pow(1 / 4, g), 1e-9),
      );
      // With the semiquaver measure the system reference is the semiquaver.
      expect(SystemBreaker.elasticOf(spans, 0, 1, options), closeTo(40, 1e-9));
    });
  });
}
