// Importing package:flutter_notemus and package:notemus_core in one library
// puts two LayoutEngine / PositionedElement / LayoutResult / LayoutCursor
// classes in sight: the Flutter facade (Offset, SmuflMetadata) and the core
// engine (Offset2D, GlyphMetrics). Prefixing one import resolves it, as the
// core README says. This file has to COMPILE with both imports, and it also
// shows that the two engines place the same score identically when they read
// the same font metrics (no text in the score, so no text measurer involved).

import 'dart:io';

import 'package:flutter_notemus/flutter_notemus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notemus_core/notemus_core.dart' as core;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('both packages imported, core prefixed: same positions', () async {
    Staff staff() => Staff(
      measures: [
        Measure()
          ..add(Clef(clefType: ClefType.treble))
          ..add(KeySignature(2))
          ..add(TimeSignature(numerator: 3, denominator: 4))
          ..add(
            Note(
              pitch: const Pitch(step: 'F', octave: 5, alter: 1),
              duration: const Duration(DurationType.quarter),
            ),
          )
          ..add(
            Chord(
              notes: [
                Note(
                  pitch: const Pitch(step: 'D', octave: 5),
                  duration: const Duration(DurationType.half),
                ),
                Note(
                  pitch: const Pitch(step: 'E', octave: 5),
                  duration: const Duration(DurationType.half),
                ),
              ],
              duration: const Duration(DurationType.half),
            ),
          ),
        Measure()
          ..add(Rest(duration: const Duration(DurationType.quarter)))
          ..add(
            Note(
              pitch: const Pitch(step: 'A', octave: 4),
              duration: const Duration(DurationType.half, dots: 1),
            ),
          ),
      ],
    );

    final metadata = SmuflMetadata();
    await metadata.load();
    final flutterElements = LayoutEngine(
      staff(),
      availableWidth: 700,
      metadata: metadata,
    ).layout();

    final coreElements = core.LayoutEngine(
      staff(),
      availableWidth: 700,
      metadata: core.SmuflJsonGlyphMetrics.fromJson(
        File('assets/smufl/bravura_metadata.json').readAsStringSync(),
        File('assets/smufl/glyphnames.json').readAsStringSync(),
      ),
      textMeasurer: const core.ApproximateTextMeasurer(),
    ).layout();

    expect(flutterElements.first.position, isA<Offset>());
    expect(coreElements.first.position, isA<core.Offset2D>());
    expect(coreElements.length, flutterElements.length);
    for (var i = 0; i < coreElements.length; i++) {
      expect(coreElements[i].position.dx, flutterElements[i].position.dx);
      expect(coreElements[i].position.dy, flutterElements[i].position.dy);
      expect(coreElements[i].system, flutterElements[i].system);
      expect(
        coreElements[i].element.runtimeType,
        flutterElements[i].element.runtimeType,
      );
    }
  });
}
