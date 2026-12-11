// Several voices on one staff (doc/engraving/voices.md): which way the stems
// point, where the rests of each voice go, and how simultaneous events of
// different voices share a column.

import 'package:notemus_core/notemus_core.dart' hide StemDirection;
import 'package:notemus_core/notemus_core.dart' as core show StemDirection;
import 'package:notemus_core/src/beaming/beam_types.dart';
import 'package:notemus_core/src/layout/chord_geometry.dart' show RestGlyphs;
import 'package:test/test.dart';

// The relevant slice of Bravura's metadata.
const _metadata = '''
{
  "engravingDefaults": {"stemThickness": 0.12, "beamThickness": 0.5, "beamSpacing": 0.25, "staffLineThickness": 0.13},
  "glyphAdvanceWidths": {
    "noteheadBlack": 1.18, "noteheadHalf": 1.18, "noteheadWhole": 1.688,
    "gClef": 2.684, "fClef": 2.736,
    "restWhole": 1.132, "restHalf": 1.132, "restQuarter": 1.08,
    "rest8th": 1.0, "augmentationDot": 0.4
  },
  "glyphBBoxes": {
    "noteheadBlack": {"bBoxNE": [1.18, 0.5], "bBoxSW": [0.0, -0.5]},
    "noteheadHalf": {"bBoxNE": [1.18, 0.5], "bBoxSW": [0.0, -0.5]},
    "noteheadWhole": {"bBoxNE": [1.688, 0.5], "bBoxSW": [0.0, -0.5]},
    "gClef": {"bBoxNE": [2.684, 4.392], "bBoxSW": [0.0, -2.632]},
    "fClef": {"bBoxNE": [2.736, 1.048], "bBoxSW": [-0.02, -2.54]},
    "restWhole": {"bBoxNE": [1.128, 0.036], "bBoxSW": [0.0, -0.54]},
    "restHalf": {"bBoxNE": [1.128, 0.568], "bBoxSW": [0.0, -0.008]},
    "restQuarter": {"bBoxNE": [1.08, 1.492], "bBoxSW": [0.004, -1.5]},
    "rest8th": {"bBoxNE": [0.988, 0.696], "bBoxSW": [0.0, -1.004]},
    "augmentationDot": {"bBoxNE": [0.4, 0.2], "bBoxSW": [0.0, -0.2]}
  },
  "glyphsWithAnchors": {
    "noteheadBlack": {"stemUpSE": [1.18, 0.168], "stemDownNW": [0.0, -0.168]},
    "noteheadHalf": {"stemUpSE": [1.18, 0.168], "stemDownNW": [0.0, -0.168]}
  }
}
''';
const _glyphnames = '''
{
  "noteheadBlack": {"codepoint": "U+E0A4", "description": "Black notehead"},
  "noteheadHalf": {"codepoint": "U+E0A3", "description": "Half notehead"},
  "noteheadWhole": {"codepoint": "U+E0A2", "description": "Whole notehead"},
  "gClef": {"codepoint": "U+E050", "description": "G clef"},
  "fClef": {"codepoint": "U+E062", "description": "F clef"},
  "restWhole": {"codepoint": "U+E4E3", "description": "Whole rest"},
  "restHalf": {"codepoint": "U+E4E4", "description": "Half rest"},
  "restQuarter": {"codepoint": "U+E4E5", "description": "Quarter rest"},
  "rest8th": {"codepoint": "U+E4E6", "description": "Eighth rest"},
  "augmentationDot": {"codepoint": "U+E1E7", "description": "Augmentation dot"}
}
''';

void main() {
  final metrics = SmuflJsonGlyphMetrics.fromJson(_metadata, _glyphnames);
  const ss = 10.0;
  const head = 1.18 * ss;

  Note n(
    String step,
    int octave,
    DurationType type, {
    int? voice,
    int dots = 0,
  }) => Note(
    pitch: Pitch(step: step, octave: octave),
    duration: Duration(type, dots: dots),
    voice: voice,
  );

  MultiVoiceMeasure twoVoices(
    List<MusicalElement> upper,
    List<MusicalElement> lower, {
    int beats = 4,
    core.StemDirection? upperForced,
  }) => MultiVoiceMeasure()
    ..elements.add(Clef(clefType: ClefType.treble))
    ..elements.add(TimeSignature(numerator: beats, denominator: 4))
    ..addVoice(
      Voice(number: 1, elements: upper, forcedStemDirection: upperForced),
    )
    ..addVoice(Voice(number: 2, elements: lower));

  LayoutEngine laidOut(List<Measure> measures) {
    final engine = LayoutEngine(
      Staff(measures: measures),
      availableWidth: 2000,
      metadata: metrics,
      staffSpace: ss,
    );
    engine.layout();
    return engine;
  }

  /// Staff position of the rest glyph's bottom and top edges.
  ({double bottom, double top}) restEdges(Rest rest, int position) {
    final box = metrics.glyphBox(RestGlyphs.glyphNameFor(rest.duration.type))!;
    return (
      bottom: position + 2 * box.southWest.dy,
      top: position + 2 * box.northEast.dy,
    );
  }

  group('rule 1: stem direction by passage', () {
    test('a single imported voice 1 takes the positional rule', () {
      // What the MusicXML importer produces for a melody: a plain measure
      // whose notes carry voice 1. A note above the middle line stems down.
      final high = n('A', 5, DurationType.quarter, voice: 1);
      final low = n('E', 4, DurationType.quarter, voice: 1);
      final engine = laidOut([
        Measure()
          ..add(Clef(clefType: ClefType.treble))
          ..add(TimeSignature(numerator: 2, denominator: 4))
          ..add(high)
          ..add(low),
      ]);
      expect(engine.stemDirectionOf(high), core.StemDirection.auto);
      expect(engine.stemDirectionOf(low), core.StemDirection.auto);
    });

    test('a voice 2 alone in its bar beams by position, not down', () {
      // Low eighths in voice 2 with nothing in voice 1: the beam goes ABOVE
      // them, as for any single line, instead of under the staff.
      final run = [
        for (final step in ['E', 'F', 'G', 'F'])
          n(step, 4, DurationType.eighth, voice: 2),
      ];
      final measure = MultiVoiceMeasure()
        ..elements.add(Clef(clefType: ClefType.treble))
        ..elements.add(TimeSignature(numerator: 2, denominator: 4))
        ..addVoice(Voice(number: 2, elements: run));
      final engine = laidOut([measure]);
      final group = engine.advancedBeamGroups.firstWhere(
        (g) => g.notes.contains(run.first),
      );
      expect(group.stemDirection, StemDirection.up);
      for (final note in group.notes) {
        final x = engine.noteXPositions[note]!;
        expect(
          group.interpolateBeamY(x),
          lessThan(engine.noteYPositions[note]! - 2 * ss),
          reason: 'beam above the notehead',
        );
      }
    });

    test('two simultaneous voices: odd up, even down', () {
      final upper = [
        n('C', 5, DurationType.quarter, voice: 1),
        n('D', 5, DurationType.quarter, voice: 1),
      ];
      final lower = [
        n('A', 4, DurationType.quarter, voice: 2),
        n('B', 4, DurationType.quarter, voice: 2),
      ];
      final engine = laidOut([twoVoices(upper, lower, beats: 2)]);
      for (final note in upper) {
        expect(engine.stemDirectionOf(note), core.StemDirection.up);
      }
      for (final note in lower) {
        expect(engine.stemDirectionOf(note), core.StemDirection.down);
      }
    });

    test('the rule is decided per passage, not per bar or per file', () {
      // Voice 2 sounds only in the first half of the bar; after that, voice 1
      // is alone and its stems follow the staff position again.
      final upper = [
        n('C', 5, DurationType.quarter, voice: 1),
        n('A', 5, DurationType.quarter, voice: 1),
        n('B', 5, DurationType.quarter, voice: 1),
      ];
      final lower = <MusicalElement>[
        n('E', 4, DurationType.quarter, voice: 2),
        Space(duration: const Duration(DurationType.half)),
      ];
      final engine = laidOut([twoVoices(upper, lower, beats: 3)]);
      expect(engine.stemDirectionOf(upper[0]), core.StemDirection.up);
      expect(engine.stemDirectionOf(upper[1]), core.StemDirection.auto);
      expect(engine.stemDirectionOf(upper[2]), core.StemDirection.auto);
      expect(engine.stemDirectionOf(lower[0]), core.StemDirection.down);
    });

    test('a printed rest of the other voice keeps the voices apart', () {
      // A visible rest says the second part is still there (it is silent,
      // not absent), so voice 1 keeps its stems up over it.
      final upper = [n('A', 5, DurationType.half, voice: 1)];
      final lower = [Rest(duration: const Duration(DurationType.half))];
      final engine = laidOut([twoVoices(upper, lower, beats: 2)]);
      expect(engine.stemDirectionOf(upper.first), core.StemDirection.up);
    });

    test('an explicit direction against the parity rule is honoured', () {
      final upper = [n('C', 4, DurationType.half, voice: 1)];
      final engine = laidOut([
        twoVoices(
          upper,
          [Space(duration: const Duration(DurationType.half))],
          beats: 2,
          upperForced: core.StemDirection.down,
        ),
      ]);
      expect(engine.stemDirectionOf(upper.first), core.StemDirection.down);
    });
  });

  group('rule 2: rests in polyphony', () {
    test("a voice-2 rest moves below voice 1's notes, by whole spaces", () {
      // Voice 1 holds a chord down to G4 (staff position -3) over beat 1;
      // a voice-2 quarter rest at its standard place (-4) would sit on it.
      final chord = Chord(
        notes: [
          n('G', 4, DurationType.quarter),
          n('B', 4, DurationType.quarter),
        ],
        duration: const Duration(DurationType.quarter),
        voice: 1,
      );
      final rest = Rest(duration: const Duration(DurationType.quarter));
      final engine = laidOut([
        twoVoices(
          [chord, n('C', 5, DurationType.quarter, voice: 1)],
          [rest, n('E', 4, DurationType.quarter, voice: 2)],
          beats: 2,
        ),
      ]);
      final p = engine.restStaffPositionOf(rest);
      final standard = RestGlyphs.staffPositionFor(
        DurationType.quarter,
        voiceNumber: 2,
      );
      expect((p - standard) % 2, 0, reason: 'moved by whole staff spaces');
      // Its top clears the lowest voice-1 notehead (G4, bottom edge -4).
      expect(restEdges(rest, p).top, lessThanOrEqualTo(-4 - 1));
    });

    test("a voice-1 rest moves above voice 2's notes", () {
      final rest = Rest(duration: const Duration(DurationType.quarter));
      final engine = laidOut([
        twoVoices(
          [rest, n('E', 5, DurationType.quarter, voice: 1)],
          [
            n('D', 5, DurationType.quarter, voice: 2),
            n('A', 4, DurationType.quarter, voice: 2),
          ],
          beats: 2,
        ),
      ]);
      final p = engine.restStaffPositionOf(rest);
      // D5 is staff position 3: its notehead reaches 4.
      expect(restEdges(rest, p).bottom, greaterThanOrEqualTo(4 + 1));
      expect(p.isEven, isTrue);
    });

    test('a rest in a single-line passage stays at the standard place', () {
      // Voice 2 rests while voice 1 is absent (an invisible space): there is
      // nothing to keep apart, so the rest is centred like any rest.
      final rest = Rest(duration: const Duration(DurationType.quarter));
      final engine = laidOut([
        twoVoices(
          [
            Space(duration: const Duration(DurationType.quarter)),
            n('C', 5, DurationType.quarter, voice: 1),
          ],
          [rest, n('E', 4, DurationType.quarter, voice: 2)],
          beats: 2,
        ),
      ]);
      expect(
        engine.restStaffPositionOf(rest),
        RestGlyphs.staffPositionFor(DurationType.quarter),
      );
    });

    test('a rest under its own beam steps out of it, towards the notes', () {
      // Low notes stem up, so their beam runs through the middle of the
      // staff, where a centred rest sits. The beam spans the rest.
      final c4 = n('C', 4, DurationType.eighth);
      final d4 = n('D', 4, DurationType.eighth);
      final rest = Rest(duration: const Duration(DurationType.eighth));
      final engine = laidOut([
        Measure(
            beamingMode: BeamingMode.manual,
            manualBeamGroups: const [
              [0, 1],
            ],
          )
          ..add(Clef(clefType: ClefType.treble))
          ..add(TimeSignature(numerator: 3, denominator: 8))
          ..add(c4)
          ..add(rest)
          ..add(d4),
      ]);
      final group = engine.advancedBeamGroups.firstWhere(
        (g) => g.notes.contains(c4),
      );
      expect(group.stemDirection, StemDirection.up);
      final p = engine.restStaffPositionOf(rest);
      expect(p, lessThan(RestGlyphs.staffPositionFor(DurationType.eighth)));
      expect(p.isEven, isTrue);
      // The rest's top stays under the beam's lower edge.
      final elements = engine.layout();
      final restX = elements
          .firstWhere((e) => identical(e.element, rest))
          .position
          .dx;
      final baseline = elements.first.staffBaselineY;
      final beamInnerY = group.interpolateBeamY(restX) + 0.5 * ss;
      final restTopY = baseline - (p / 2 + 0.696) * ss;
      expect(restTopY, greaterThanOrEqualTo(beamInnerY));
    });

    test('a whole-bar rest of one voice is centred in the bar', () {
      final rest = Rest(duration: const Duration(DurationType.whole));
      final upper = [
        for (final step in ['C', 'D', 'E', 'F'])
          n(step, 5, DurationType.quarter, voice: 1),
      ];
      final elements = laidOut([
        twoVoices(upper, [rest]),
      ]).layout();
      final restX = elements.firstWhere((e) => identical(e.element, rest));
      final xs = [
        for (final e in elements)
          if (e.element is Note) e.position.dx,
      ];
      final barline = elements.lastWhere((e) => e.element is Barline);
      final first = xs.reduce((a, b) => a < b ? a : b);
      // Between the first event and the closing barline, not on beat 1.
      expect(restX.position.dx, greaterThan(first + head));
      expect(restX.position.dx, lessThan(barline.position.dx));
    });
  });

  group('rule 3: shared columns', () {
    test('a second between voices: the lower head moves right', () {
      final e5 = n('E', 5, DurationType.quarter, voice: 1);
      final d5 = n('D', 5, DurationType.quarter, voice: 2);
      final engine = laidOut([
        twoVoices(
          [e5, n('C', 5, DurationType.quarter, voice: 1)],
          [d5, n('A', 4, DurationType.quarter, voice: 2)],
          beats: 2,
        ),
      ]);
      final xs = engine.noteXPositions;
      expect(xs[d5]! - xs[e5]!, closeTo(head, 0.01));
    });

    test('a unison of equal values shares one notehead', () {
      final a = n('C', 5, DurationType.quarter, voice: 1);
      final b = n('C', 5, DurationType.quarter, voice: 2);
      final engine = laidOut([
        twoVoices(
          [a, n('D', 5, DurationType.quarter, voice: 1)],
          [b, n('A', 4, DurationType.quarter, voice: 2)],
          beats: 2,
        ),
      ]);
      expect(engine.noteXPositions[a], engine.noteXPositions[b]);
    });

    test('a unison of different values is split', () {
      final half = n('C', 5, DurationType.half, voice: 1);
      final quarter = n('C', 5, DurationType.quarter, voice: 2);
      final engine = laidOut([
        twoVoices(
          [half],
          [quarter, n('A', 4, DurationType.quarter, voice: 2)],
          beats: 2,
        ),
      ]);
      final xs = engine.noteXPositions;
      expect((xs[quarter]! - xs[half]!).abs(), closeTo(head, 0.01));
    });

    test('a dotted upper note moves instead, so its dot stays clear', () {
      final dotted = n('E', 5, DurationType.quarter, voice: 1, dots: 1);
      final plain = n('D', 5, DurationType.quarter, voice: 2);
      final engine = laidOut([
        twoVoices(
          [dotted, n('C', 5, DurationType.eighth, voice: 1)],
          [plain, n('A', 4, DurationType.quarter, voice: 2)],
          beats: 2,
        ),
      ]);
      final xs = engine.noteXPositions;
      expect(xs[dotted]! - xs[plain]!, closeTo(head, 0.01));
    });

    test('the note without an accidental is the one that moves', () {
      // A second where only the LOWER note carries a sharp: moving it would
      // carry its sharp onto the upper head, so the upper note moves.
      final upper = n('E', 5, DurationType.quarter, voice: 1);
      final lower = Note(
        pitch: const Pitch(step: 'D', octave: 5, alter: 1),
        duration: const Duration(DurationType.quarter),
        voice: 2,
      );
      final engine = laidOut([
        twoVoices(
          [upper, n('C', 5, DurationType.quarter, voice: 1)],
          [lower, n('A', 4, DurationType.quarter, voice: 2)],
          beats: 2,
        ),
      ]);
      final xs = engine.noteXPositions;
      expect(xs[upper]!, greaterThan(xs[lower]!));
    });

    test('events at the same onset share the column', () {
      final upper = [
        n('C', 5, DurationType.quarter, voice: 1),
        n('D', 5, DurationType.quarter, voice: 1),
      ];
      final lower = [
        n('E', 4, DurationType.eighth, voice: 2),
        n('F', 4, DurationType.eighth, voice: 2),
        n('E', 4, DurationType.quarter, voice: 2),
      ];
      final xs = laidOut([twoVoices(upper, lower, beats: 2)]).noteXPositions;
      expect(xs[upper[0]], xs[lower[0]]);
      expect(xs[upper[1]], xs[lower[2]]);
      expect(xs[lower[1]]!, greaterThan(xs[lower[0]]!));
      expect(xs[lower[1]]!, lessThan(xs[upper[1]]!));
    });
  });

  group('rule 4: the union of all voices spaces the bar', () {
    test('a run under a long note gets the room it would have alone', () {
      final run = [
        for (var i = 0; i < 8; i++)
          n(i.isEven ? 'A' : 'B', 3, DurationType.sixteenth, voice: 2),
      ];
      final long = n('D', 5, DurationType.half, voice: 1);
      final together = laidOut([
        twoVoices([long], run, beats: 2),
      ]).noteXPositions;
      final aloneRun = [
        for (var i = 0; i < 8; i++)
          n(i.isEven ? 'A' : 'B', 3, DurationType.sixteenth),
      ];
      final alone = laidOut([
        Measure()
          ..add(Clef(clefType: ClefType.treble))
          ..add(TimeSignature(numerator: 2, denominator: 4))
          ..elements.addAll(aloneRun),
      ]).noteXPositions;
      final gapTogether = together[run[4]]! - together[run[3]]!;
      final gapAlone = alone[aloneRun[4]]! - alone[aloneRun[3]]!;
      expect(gapTogether, closeTo(gapAlone, 0.5));
    });
  });

  group('the spacing law across voices', () {
    test('an event after an invisible gap is spaced by the gap\'s length', () {
      // Voice 2 enters a sixteenth late (a <forward>): its first note is a
      // sixteenth's law distance after the downbeat, as in a bar of
      // sixteenths, not a notehead plus that distance.
      final run = [
        for (var i = 0; i < 3; i++) n('A', 4, DurationType.sixteenth, voice: 2),
      ];
      final quarter = n('D', 5, DurationType.quarter, voice: 1);
      final elements = laidOut([
        twoVoices(
          [quarter, n('E', 5, DurationType.quarter, voice: 1)],
          [
            Space(duration: const Duration(DurationType.sixteenth)),
            ...run,
            n('A', 4, DurationType.quarter, voice: 2),
          ],
          beats: 2,
        ),
      ]).layout();
      double x(MusicalElement e) =>
          elements.firstWhere((p) => identical(p.element, e)).position.dx;
      final entry = x(run[0]) - x(quarter);
      final step = x(run[1]) - x(run[0]);
      expect(entry, closeTo(step, 0.5));
    });

    test('a rest shares its column by its left edge, as it is read', () {
      final rest = Rest(duration: const Duration(DurationType.quarter));
      final note = n('C', 5, DurationType.quarter, voice: 1);
      final elements = laidOut([
        twoVoices(
          [n('D', 5, DurationType.quarter, voice: 1), note],
          [n('G', 4, DurationType.quarter, voice: 2), rest],
          beats: 2,
        ),
      ]).layout();
      double x(MusicalElement e) =>
          elements.firstWhere((p) => identical(p.element, e)).position.dx;
      // The rest is drawn centred on its origin: its left edge is the
      // column's X, where the notehead starts.
      expect(x(rest) - 1.08 * ss / 2, closeTo(x(note), 0.01));
    });

    test("an accidental clears the other voice's previous note", () {
      // Voice 1's previous note is a whole beat back; voice 2 has a
      // thirty-second right before the beat. The double flat of voice 1's
      // next note must clear that thirty-second, not only voice 1's own note.
      final flat = Note(
        pitch: const Pitch(step: 'B', octave: 4, alter: -2),
        duration: const Duration(DurationType.quarter),
        voice: 1,
      );
      final last = n('A', 4, DurationType.thirtySecond, voice: 2);
      final elements = laidOut([
        twoVoices(
          [n('D', 5, DurationType.quarter, voice: 1), flat],
          [
            n('G', 4, DurationType.eighth, voice: 2, dots: 1),
            n('G', 4, DurationType.thirtySecond, voice: 2),
            last,
            n('G', 4, DurationType.quarter, voice: 2),
          ],
          beats: 2,
        ),
      ]).layout();
      double x(MusicalElement e) =>
          elements.firstWhere((p) => identical(p.element, e)).position.dx;
      // A double flat is about 1.65 spaces wide and stands 0.3 spaces off its
      // head: its left edge must be past the thirty-second's head.
      expect(x(flat) - 1.95 * ss, greaterThanOrEqualTo(x(last) + head));
    });
  });

  group('rule 5: a mid-measure clef gets its own column', () {
    test('a clef and meter a voice opens with are the opening block', () {
      // A hand-built voice that starts with its clef and meter: they are the
      // bar's opening, drawn one after the other at full size.
      final clef = Clef(clefType: ClefType.treble);
      final time = TimeSignature(numerator: 2, denominator: 4);
      final measure = MultiVoiceMeasure()
        ..addVoice(
          Voice(
            number: 1,
            elements: [clef, time, n('C', 5, DurationType.half, voice: 1)],
          ),
        )
        ..addVoice(
          Voice(number: 2, elements: [n('A', 4, DurationType.half, voice: 2)]),
        );
      final elements = laidOut([measure]).layout();
      final clefX = elements
          .firstWhere((e) => identical(e.element, clef))
          .position
          .dx;
      final timeX = elements
          .firstWhere((e) => identical(e.element, time))
          .position
          .dx;
      expect(timeX, greaterThanOrEqualTo(clefX + 2.684 * ss));
    });

    test('no voice runs into the clef', () {
      final clef = Clef(clefType: ClefType.bass);
      final upper = <MusicalElement>[
        n('C', 4, DurationType.quarter, voice: 1),
        clef,
        n('C', 3, DurationType.quarter, voice: 1),
      ];
      final lower = [
        n('A', 3, DurationType.eighth, voice: 2),
        n('G', 3, DurationType.eighth, voice: 2),
        n('C', 3, DurationType.quarter, voice: 2),
      ];
      final engine = laidOut([twoVoices(upper, lower, beats: 2)]);
      final elements = engine.layout();
      final clefX = elements
          .firstWhere((e) => identical(e.element, clef))
          .position
          .dx;
      final xs = engine.noteXPositions;
      // Everything before the change is left of the clef, with room for its
      // ink; everything after it is right of the clef's own width.
      expect(xs[lower[1]]! + head, lessThan(clefX));
      expect(xs[upper[2]]!, greaterThan(clefX + 2.684 * ss * 0.72));
      expect(xs[upper[2]], xs[lower[2]]);
    });
  });
}
