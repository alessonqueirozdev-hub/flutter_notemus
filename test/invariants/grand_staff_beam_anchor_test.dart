// A beam stays attached to its own stems after the grand-staff alignment.
//
// `GrandStaffPainter` lays every staff out on its own and then moves the
// noteheads onto a shared onset grid (and justifies the system). It moved each
// note through `LayoutEngine.overrideNoteX`, but the beam groups keep the X of
// their first and last stem (`leftX`/`rightX`) and nothing moved those, so
// `AdvancedBeamGroup.interpolateBeamY` EXTRAPOLATED the beam line to the new
// stem positions. A flat beam survives that; a sloped one does not. In Für
// Elise bar 3 the left hand's E2-E3-G#3 (an ascending tenth, a steep beam) had
// its beam drawn far above its own stems, up towards the treble staff.

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_notemus/flutter_notemus.dart';

/// The opening of Für Elise, from `example/assets/samples/fur_elise.krn`
/// (CC0-1.0, encoded for the playground).
const _furElise = '''
**kern	**kern
*staff2	*staff1
*clefF4	*clefG2
*k[]	*k[]
*M3/8	*M3/8
=0-	=0-
8r	16eeL
.	16dd#J
=1	=1
4.r	16eeL
.	16dd#
.	16ee
.	16b
.	16dd
.	16ccJ
=2	=2
16AAL	8a
16E	.
16AJ	16r
16r	16cL
8r	16e
.	16aJ
=3	=3
16EEL	8b
16E	.
16G#J	16r
16r	16eL
8r	16g#
.	16bJ
=4	=4
16AAL	8cc
16E	.
16AJ	16r
16r	16eL
8r	16ee
.	16dd#J
*-	*-
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SmuflMetadata metadata;
  setUpAll(() async {
    metadata = SmuflMetadata();
    await metadata.load();
  });

  const staffSpace = 12.0;

  GrandStaffPainter painterFor(Score score, {double width = 900}) {
    final staves = [for (final g in score.staffGroups) ...g.staves];
    return GrandStaffPainter(
      staffGroup: StaffGroup(staves: staves, bracket: BracketType.brace),
      staffSpace: staffSpace,
      metadata: metadata,
      theme: const MusicScoreTheme(),
      availableWidth: width,
    );
  }

  /// Checks every beam group of every aligned system; returns how many.
  int checkBeams(GrandStaffPainter painter) {
    var checked = 0;
    for (var system = 0; system < painter.systemCount; system++) {
      for (final engine in painter.alignedEngines(system)) {
        final xs = engine.noteXPositions;
        final ys = engine.noteYPositions;
        for (final group in engine.advancedBeamGroups) {
          final first = group.notes.first;
          final last = group.notes.last;
          // Both ends sit the same distance from their notehead: every beamed
          // note has a black head, so the stem anchor is the same.
          final leftOffset = group.leftX - xs[first]!;
          final rightOffset = group.rightX - xs[last]!;
          expect(
            (leftOffset - rightOffset).abs(),
            lessThan(0.01),
            reason:
                'system $system: the beam ends are not on their stems '
                '(left ${leftOffset.toStringAsFixed(2)} px from its head, '
                'right ${rightOffset.toStringAsFixed(2)} px)',
          );

          // And every stem reaches the beam from the right side with a sane
          // length: at least the beamed minimum, never several octaves.
          final up = group.stemDirection.name == 'up';
          for (final note in group.notes) {
            final stemX = xs[note]! + leftOffset;
            final beamY = group.interpolateBeamY(stemX);
            final noteY = ys[note]!;
            final length = (up ? noteY - beamY : beamY - noteY) / staffSpace;
            expect(
              length,
              inInclusiveRange(2.4, 9.0),
              reason:
                  'system $system, ${note.pitch}: stem of '
                  '${length.toStringAsFixed(2)} spaces',
            );
          }
          checked++;
        }
      }
    }
    return checked;
  }

  test('Für Elise: every beam stays on its stems after alignment', () {
    final score = KernParser.scoreFromKern(_furElise);
    final painter = painterFor(score);
    expect(checkBeams(painter), greaterThanOrEqualTo(8));
  });

  test('a justified narrow system keeps its beams on their stems', () {
    // Narrow enough to break into several systems, so every system but the
    // last is stretched by the justification pass too.
    final score = KernParser.scoreFromKern(_furElise);
    final painter = painterFor(score, width: 420);
    expect(painter.systemCount, greaterThan(1));
    expect(checkBeams(painter), greaterThanOrEqualTo(8));
  });

  test('a steep beam against a sparse staff keeps its slope anchored', () {
    // Treble: one dotted quarter. Bass: a rising arpeggio in sixteenths. The
    // shared grid takes its steps from the bass, and the treble's long note
    // drags the bass group right of where its own layout put it.
    Note n(String step, int octave, DurationType d, {String? acc}) => Note(
      pitch: Pitch(step: step, octave: octave, alter: acc == '#' ? 1 : 0),
      duration: Duration(d),
    );
    final treble = Staff()
      ..add(
        Measure()
          ..add(Clef(clefType: ClefType.treble))
          ..add(TimeSignature(numerator: 3, denominator: 8))
          ..add(
            Note(
              pitch: const Pitch(step: 'B', octave: 4),
              duration: const Duration(DurationType.quarter, dots: 1),
            ),
          ),
      );
    final bass = Staff()
      ..add(
        Measure()
          ..add(Clef(clefType: ClefType.bass))
          ..add(TimeSignature(numerator: 3, denominator: 8))
          ..add(n('E', 2, DurationType.sixteenth))
          ..add(n('E', 3, DurationType.sixteenth))
          ..add(n('G', 3, DurationType.sixteenth, acc: '#'))
          ..add(n('B', 3, DurationType.sixteenth))
          ..add(n('E', 4, DurationType.sixteenth))
          ..add(n('G', 4, DurationType.sixteenth, acc: '#')),
      );
    final painter = GrandStaffPainter(
      staffGroup: StaffGroup(
        staves: [treble, bass],
        bracket: BracketType.brace,
      ),
      staffSpace: staffSpace,
      metadata: metadata,
      theme: const MusicScoreTheme(),
      availableWidth: 600,
    );
    expect(checkBeams(painter), greaterThanOrEqualTo(1));
  });
}
