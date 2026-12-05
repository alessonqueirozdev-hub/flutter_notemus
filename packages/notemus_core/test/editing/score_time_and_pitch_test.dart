import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

void main() {
  group('ScoreTime', () {
    test('reduces and compares exactly, triplets included', () {
      expect(ScoreTime(2, 8), ScoreTime.quarter);
      expect(ScoreTime(1, 12) * 3, ScoreTime.quarter);
      expect(ScoreTime(1, -2), -ScoreTime.half);
      expect(ScoreTime.quarter + ScoreTime.eighth, ScoreTime(3, 8));
      expect(ScoreTime.half - ScoreTime.quarter, ScoreTime.quarter);
      expect(ScoreTime.quarter.times(ScoreTime(2, 3)), ScoreTime(1, 6));
      expect(ScoreTime.half.dividedBy(ScoreTime.eighth), ScoreTime(4));
      expect(ScoreTime(3, 8) > ScoreTime.quarter, isTrue);
      expect(ScoreTime(1, 12).isDyadic, isFalse);
      expect(ScoreTime(3, 16).isDyadic, isTrue);
      expect(ScoreTime(3, 4).isMultipleOf(ScoreTime.quarter), isTrue);
      expect(ScoreTime(3, 8).isMultipleOf(ScoreTime.quarter), isFalse);
      expect(ScoreTime.fromDouble(0.375), ScoreTime(3, 8));
      expect(ScoreTime(1, 3).toString(), '1/3');
      expect(() => ScoreTime(1, 0), throwsArgumentError);
    });
  });

  group('DurationMath', () {
    test('lengths of elements', () {
      expect(
        DurationMath.of(const MusicDuration(DurationType.quarter, dots: 2)),
        ScoreTime(7, 16),
      );
      expect(
        DurationMath.ofElement(
          Note(
            pitch: const Pitch(step: 'C', octave: 4),
            duration: const MusicDuration(DurationType.half),
            isGraceNote: true,
          ),
        ),
        ScoreTime.zero,
      );
      final triplet = Tuplet(
        actualNotes: 3,
        normalNotes: 2,
        elements: [
          for (var i = 0; i < 3; i++)
            Rest(duration: const MusicDuration(DurationType.eighth)),
        ],
      );
      expect(DurationMath.ofElement(triplet), ScoreTime.quarter);
    });

    test('exact finds a single value', () {
      expect(
        DurationMath.exact(ScoreTime(3, 8)),
        const MusicDuration(DurationType.quarter, dots: 1),
      );
      expect(DurationMath.exact(ScoreTime(5, 8)), isNull);
    });

    test('decompose writes rests on the beat', () {
      String names(List<MusicDuration> ds) =>
          ds.map((d) => '${d.type.name}${'.' * d.dots}').join(' ');
      expect(
        names(
          DurationMath.decompose(ScoreTime(3, 4), onset: ScoreTime.quarter),
        ),
        'quarter half',
      );
      expect(names(DurationMath.decompose(ScoreTime(3, 4))), 'half quarter');
      expect(
        names(DurationMath.decompose(ScoreTime(3, 4), allowDots: true)),
        'half.',
      );
      expect(
        names(
          DurationMath.decompose(
            ScoreTime(3, 8),
            onset: ScoreTime(5, 8),
            allowDots: true,
          ),
        ),
        'eighth quarter',
      );
      expect(names(DurationMath.decompose(ScoreTime(5, 4))), 'whole quarter');
    });
  });

  group('PitchMath', () {
    const c4 = Pitch(step: 'C', octave: 4);

    test('a typed letter lands within a fourth of the reference', () {
      expect(
        PitchMath.nearestPitch('D', c4),
        const Pitch(step: 'D', octave: 4),
      );
      expect(
        PitchMath.nearestPitch('B', c4),
        const Pitch(step: 'B', octave: 3),
      );
      expect(
        PitchMath.nearestPitch('G', c4),
        const Pitch(step: 'G', octave: 3),
      );
      expect(
        PitchMath.nearestPitch('F', c4),
        const Pitch(step: 'F', octave: 4),
      );
      expect(
        PitchMath.nearestPitch('c', const Pitch(step: 'B', octave: 4)),
        const Pitch(step: 'C', octave: 5),
      );
      expect(() => PitchMath.nearestPitch('H', c4), throwsArgumentError);
    });

    test('the key supplies the alteration', () {
      expect(
        PitchMath.nearestPitch('F', c4, keyCount: 1),
        const Pitch(step: 'F', octave: 4, alter: 1),
      );
      expect(
        PitchMath.nearestPitch('B', c4, keyCount: -2),
        const Pitch(step: 'B', octave: 3, alter: -1),
      );
    });

    test('the first note follows the clef, octave clefs included', () {
      expect(
        PitchMath.middleLinePitch(Clef(clefType: ClefType.treble)),
        const Pitch(step: 'B', octave: 4),
      );
      expect(
        PitchMath.middleLinePitch(Clef(clefType: ClefType.treble8vb)),
        const Pitch(step: 'B', octave: 3),
      );
      expect(
        PitchMath.middleLinePitch(Clef(clefType: ClefType.bass)),
        const Pitch(step: 'D', octave: 3),
      );
      expect(PitchMath.middleLinePitch(Clef(clefType: ClefType.alto)), c4);
      expect(
        PitchMath.middleLinePitch(null),
        const Pitch(step: 'B', octave: 4),
      );
    });

    test('spelling: key first, then the direction of the move', () {
      expect(PitchMath.spell(61), const Pitch(step: 'C', octave: 4, alter: 1));
      expect(
        PitchMath.spell(61, preferSharps: false),
        const Pitch(step: 'D', octave: 4, alter: -1),
      );
      expect(
        PitchMath.spell(70, keyCount: -1),
        const Pitch(step: 'B', octave: 4, alter: -1),
      );
      // B sharp in C sharp major is written in the octave below.
      expect(
        PitchMath.spell(72, keyCount: 7),
        const Pitch(step: 'B', octave: 4, alter: 1),
      );
    });

    test('transposition', () {
      expect(
        PitchMath.transposeChromatic(c4, 1),
        const Pitch(step: 'C', octave: 4, alter: 1),
      );
      expect(
        PitchMath.transposeChromatic(c4, -1),
        const Pitch(step: 'B', octave: 3),
      );
      expect(
        PitchMath.transposeDiatonic(
          const Pitch(step: 'E', octave: 4),
          1,
          keyCount: 1,
        ),
        const Pitch(step: 'F', octave: 4, alter: 1),
      );
      expect(
        PitchMath.transposeOctave(c4, -1),
        const Pitch(step: 'C', octave: 3),
      );
      expect(PitchMath.intervalFrom(c4, 3), const Pitch(step: 'E', octave: 4));
      expect(PitchMath.intervalFrom(c4, -3), const Pitch(step: 'A', octave: 3));
      expect(PitchMath.intervalFrom(c4, 8), const Pitch(step: 'C', octave: 5));
    });

    test('enharmonics keep the sound', () {
      final gSharp = const Pitch(step: 'G', octave: 4, alter: 1);
      final options = PitchMath.enharmonics(gSharp);
      expect(options.first, gSharp);
      expect(options[1], const Pitch(step: 'A', octave: 4, alter: -1));
      for (final p in options) {
        expect(PitchMath.midiOf(p), 68);
      }
    });
  });

  group('NoteInputState', () {
    test('number keys grow with the duration', () {
      expect(NoteInputState.durationForKey(7), DurationType.whole);
      expect(NoteInputState.durationForKey(6), DurationType.half);
      expect(NoteInputState.durationForKey(5), DurationType.quarter);
      expect(NoteInputState.durationForKey(4), DurationType.eighth);
      expect(NoteInputState.durationForKey(3), DurationType.sixteenth);
      expect(NoteInputState.durationForKey(2), DurationType.thirtySecond);
      expect(NoteInputState.durationForKey(1), DurationType.sixtyFourth);
      expect(NoteInputState.durationForKey(0), isNull);
      expect(NoteInputState.keyForDuration(DurationType.half), 6);
    });
  });
}
