// LayoutEngine runs on the plain Dart VM: font metrics from JSON, text from
// the approximate measurer, positions in Offset2D. The Flutter facade places
// the same score at the same positions when it reads the same metrics
// (test/layout/two_packages_import_test.dart in flutter_notemus).

import 'package:notemus_core/notemus_core.dart';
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

  Note quarter(String step, {List<Syllable>? lyrics}) => Note(
    pitch: Pitch(step: step, octave: 4),
    duration: const Duration(DurationType.quarter),
    syllables: lyrics,
  );

  test('lays out a staff without Flutter, left to right', () {
    final notes = [quarter('C'), quarter('D'), quarter('E'), quarter('F')];
    final engine = LayoutEngine(
      Staff(
        measures: [
          Measure()
            ..add(Clef(clefType: ClefType.treble))
            ..add(TimeSignature(numerator: 4, denominator: 4))
            ..elements.addAll(notes),
        ],
      ),
      availableWidth: 600,
      metadata: metrics,
    );
    final result = engine.layoutWithSignature();
    final placed = result.elements.where((e) => e.element is Note).toList();
    expect(placed, hasLength(4));
    for (var i = 1; i < placed.length; i++) {
      expect(placed[i].position.dx, greaterThan(placed[i - 1].position.dx));
    }
    expect(placed.first.position, isA<Offset2D>());
    expect(
      result.signature,
      PositionedElement.computeSignature(result.elements),
    );
    expect(engine.textMeasurer, isA<ApproximateTextMeasurer>());
  });

  test('lyrics are measured through the TextMeasurer it is given', () {
    final measured = <String>[];
    final engine = LayoutEngine(
      Staff(
        measures: [
          Measure()
            ..add(Clef(clefType: ClefType.treble))
            ..add(TimeSignature(numerator: 2, denominator: 4))
            ..add(quarter('C', lyrics: [Syllable(text: 'Lau')]))
            ..add(quarter('D', lyrics: [Syllable(text: 'date')])),
        ],
      ),
      availableWidth: 600,
      metadata: metrics,
      textMeasurer: _RecordingMeasurer(measured),
    );
    engine.layout();
    expect(measured, containsAll(<String>['Lau', 'date']));
  });

  // Review finding 2 (#77, Codex P2): the text-width caches were kept in a
  // static map keyed by measurer, so a host passing a new measurer to every
  // engine grew it without bound. The registry is now an LRU of a few
  // measurers: a measurer pushed out by many others is asked again.
  test('the per-measurer cache registry is bounded', () {
    Staff lyricStaff() => Staff(
      measures: [
        Measure()
          ..add(Clef(clefType: ClefType.treble))
          ..add(TimeSignature(numerator: 2, denominator: 4))
          ..add(quarter('C', lyrics: [Syllable(text: 'Lau')]))
          ..add(quarter('D', lyrics: [Syllable(text: 'date')])),
      ],
    );
    void layOut(TextMeasurer m) => LayoutEngine(
      lyricStaff(),
      availableWidth: 600,
      metadata: metrics,
      textMeasurer: m,
    ).layout();

    final first = <String>[];
    final firstMeasurer = _RecordingMeasurer(first);
    layOut(firstMeasurer);
    final afterFirst = first.length;
    expect(afterFirst, greaterThan(0));

    // Same measurer again: every width comes from its cache.
    layOut(firstMeasurer);
    expect(first.length, afterFirst);

    // A host that makes a new measurer for every layout.
    for (var i = 0; i < 100; i++) {
      layOut(_RecordingMeasurer(<String>[]));
    }

    // The first measurer's cache was evicted with the rest: it measures anew
    // instead of the registry holding 101 caches.
    layOut(firstMeasurer);
    expect(first.length, greaterThan(afterFirst));
  });
}

class _RecordingMeasurer implements TextMeasurer {
  final List<String> measured;
  _RecordingMeasurer(this.measured);

  @override
  double measureWidth(
    String text, {
    required double fontSize,
    bool italic = false,
    int? fontWeight,
    double? letterSpacing,
  }) {
    measured.add(text);
    return text.length * fontSize * 0.5;
  }
}
