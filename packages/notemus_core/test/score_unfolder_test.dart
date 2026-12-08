import 'package:notemus_core/src/playback/score_unfolder.dart';
import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

/// The written bar numbers (1-based) [marks] play, a pass > 1 shown as `n/p`.
List<String> order(List<BarMarks> marks, {List<String>? warnings}) => [
  for (final bar in playOrder(marks, warnings: warnings))
    bar.pass == 1
        ? '${bar.measureIndex + 1}'
        : '${bar.measureIndex + 1}/${bar.pass}',
];

List<BarMarks> bars(int count) => [for (var i = 0; i < count; i++) BarMarks()];

void main() {
  test('no marks: every bar once', () {
    expect(order(bars(3)), ['1', '2', '3']);
  });

  test('an end repeat with no start goes back to the beginning', () {
    final m = bars(3)..[1].repeatEnd = true;
    expect(order(m), ['1', '2', '1/2', '2/2', '3']);
  });

  test('a start and an end repeat, played the given number of times', () {
    final m = bars(4)
      ..[1].repeatStart = true
      ..[2].repeatEnd = true
      ..[2].repeatTimes = 3;
    expect(order(m), ['1', '2', '3', '2/2', '3/2', '2/3', '3/3', '4']);
  });

  test('first and second endings', () {
    final m = bars(4)
      ..[0].repeatStart = true
      ..[1].voltas.add(1)
      ..[1].repeatEnd = true
      ..[2].voltas.add(2)
      ..[3];
    expect(order(m), ['1', '2', '1/2', '3/2', '4']);
  });

  test('three endings make three passes', () {
    final m = bars(5)
      ..[1].voltas.add(1)
      ..[1].repeatEnd = true
      ..[2].voltas.add(2)
      ..[2].repeatEnd = true
      ..[3].voltas.add(3);
    expect(order(m), ['1', '2', '1/2', '3/2', '1/3', '4/3', '5']);
  });

  test('a shared ending (1.-2.) plays on both passes', () {
    final m = bars(3)
      ..[1].voltas.addAll({1, 2})
      ..[1].repeatEnd = true
      ..[1].repeatTimes = 3
      ..[2].voltas.add(3);
    expect(order(m), ['1', '2', '1/2', '2/2', '1/3', '3/3']);
  });

  test('two repeated sections in a row', () {
    final m = bars(4)
      ..[1].repeatEnd = true
      ..[3].repeatEnd = true;
    expect(order(m), ['1', '2', '1/2', '2/2', '3', '4', '3/2', '4/2']);
  });

  test('a section after endings starts after them', () {
    final m = bars(5)
      ..[0].voltas.clear()
      ..[1].voltas.add(1)
      ..[1].repeatEnd = true
      ..[2].voltas.add(2)
      ..[4].repeatEnd = true;
    expect(order(m), ['1', '2', '1/2', '3/2', '4', '5', '4/2', '5/2']);
  });

  test('D.C. al Fine', () {
    final m = bars(4)
      ..[1].fine = true
      ..[3].jumpType = RepeatType.daCapoAlFine;
    expect(order(m), ['1', '2', '3', '4', '1', '2']);
  });

  test('a plain D.C. stops at Fine when there is one', () {
    final m = bars(3)
      ..[0].fine = true
      ..[2].jumpType = RepeatType.daCapo;
    expect(order(m), ['1', '2', '3', '1']);
  });

  test('a plain D.C. with no Fine plays to the end', () {
    final m = bars(3)..[1].jumpType = RepeatType.daCapo;
    expect(order(m), ['1', '2', '1', '2', '3']);
  });

  test('D.S. al Coda with To Coda', () {
    final m = bars(6)
      ..[1].segno = true
      ..[2].toCoda = true
      ..[3].jumpType = RepeatType.dalSegnoAlCoda
      ..[4].coda = true;
    expect(order(m), ['1', '2', '3', '4', '2', '3', '5', '6']);
  });

  test('D.S. al Coda with two coda signs and no To Coda text', () {
    final m = bars(5)
      ..[0].segno = true
      ..[1].coda = true
      ..[2].jumpType = RepeatType.dalSegnoAlCoda
      ..[4].coda = true;
    expect(order(m), ['1', '2', '3', '1', '2', '5']);
  });

  test('after a jump, repeats are not taken and the last ending plays', () {
    final m = bars(5)
      ..[1].voltas.add(1)
      ..[1].repeatEnd = true
      ..[2].voltas.add(2)
      ..[3].fine = true
      ..[4].jumpType = RepeatType.daCapoAlFine;
    expect(order(m), ['1', '2', '1/2', '3/2', '4', '5', '1', '3', '4']);
  });

  test('a repeat and a D.C. in the same bar: the repeat first', () {
    final m = bars(2)
      ..[1].repeatEnd = true
      ..[1].jumpType = RepeatType.daCapo;
    expect(order(m), ['1', '2', '1/2', '2/2', '1', '2']);
  });

  test('a D.S. without a segno plays as D.C. and warns', () {
    final warnings = <String>[];
    final m = bars(2)..[1].jumpType = RepeatType.dalSegno;
    expect(order(m, warnings: warnings), ['1', '2', '1', '2']);
    expect(warnings.single, contains('no segno'));
  });

  test('a To Coda with no coda after it stops and warns', () {
    final warnings = <String>[];
    final m = bars(3)
      ..[0].toCoda = true
      ..[2].jumpType = RepeatType.daCapoAlCoda;
    expect(order(m, warnings: warnings), ['1', '2', '3', '1']);
    expect(warnings.single, contains('no coda'));
  });

  test('an absurd repeat count is capped and reported', () {
    final warnings = <String>[];
    final m = bars(1)
      ..[0].repeatEnd = true
      ..[0].repeatTimes = 1000;
    expect(order(m, warnings: warnings), hasLength(16));
    expect(warnings.single, contains('capped'));
  });

  test('voltaNumbers reads numbers and ranges from the label', () {
    expect(voltaNumbers(VoltaBracket(number: 1, length: 1, label: '1.')), {1});
    expect(voltaNumbers(VoltaBracket(number: 1, length: 1, label: '1, 2.')), {
      1,
      2,
    });
    expect(voltaNumbers(VoltaBracket(number: 1, length: 1, label: '1.-3.')), {
      1,
      2,
      3,
    });
  });

  test('unfoldScore drops repeat barlines, endings and jumps', () {
    Measure bar(List<MusicalElement> extra) => Measure()
      ..elements.addAll([
        Note(
          pitch: const Pitch(step: 'C', octave: 4),
          duration: const Duration(DurationType.whole),
        ),
        ...extra,
      ]);
    final staff = Staff(
      measures: [
        bar([TimeSignature(numerator: 4, denominator: 4)]),
        bar([
          VoltaBracket(number: 1, length: 1),
          Barline(type: BarlineType.repeatBackward),
        ]),
        bar([VoltaBracket(number: 2, length: 1)]),
        bar([RepeatMark(type: RepeatType.daCapoAlFine)]),
      ],
    )..measures[0].elements.add(RepeatMark(type: RepeatType.fine));
    final score = Score(
      staffGroups: [
        StaffGroup(staves: [staff]),
      ],
    );
    final unfolded = unfoldScore(score);
    expect(unfolded.bars.map((b) => b.measureIndex), [0, 1, 0, 2, 3, 0]);
    final played = unfolded.score.allStaves.single;
    expect(played.measures, hasLength(6));
    for (final measure in played.measures) {
      expect(
        measure.elements.where(
          (e) => e is VoltaBracket || e is Barline || e is RepeatMark,
        ),
        isEmpty,
      );
    }
    // The written score is untouched.
    expect(staff.measures[1].elements.whereType<Barline>(), hasLength(1));
  });

  group('MidiGenerationOptions.followJumps', () {
    // |: A | B :| C (D.C. al Fine; Fine in A), one whole note per bar.
    Staff staff() {
      Measure bar(List<MusicalElement> extra) => Measure()
        ..elements.addAll([
          Note(
            pitch: const Pitch(step: 'C', octave: 4),
            duration: const Duration(DurationType.whole),
          ),
          ...extra,
        ]);
      return Staff(
        measures: [
          bar([
            TimeSignature(numerator: 4, denominator: 4),
            RepeatMark(type: RepeatType.fine),
          ]),
          bar([Barline(type: BarlineType.repeatBackward)]),
          bar([RepeatMark(type: RepeatType.daCapoAlFine)]),
        ],
      );
    }

    List<String> bars(MidiSequence sequence) => [
      for (final m in sequence.playedMeasures)
        '${m.measureIndex}/${m.repeatPass}',
    ];

    test('off by default: repeats only, as before', () {
      final sequence = MidiMapper.fromStaff(staff());
      expect(bars(sequence), ['0/1', '1/1', '0/2', '1/2', '2/1']);
    });

    test('fromScore follows the D.C. and names the written bars', () {
      final sequence = MidiMapper.fromScore(
        Score(
          staffGroups: [
            StaffGroup(staves: [staff()]),
          ],
        ),
        options: const MidiGenerationOptions(followJumps: true),
      );
      expect(bars(sequence), ['0/1', '1/1', '0/2', '1/2', '2/1', '0/1']);
      expect(sequence.noteSpans.map((n) => n.measureIndex).toList()..sort(), [
        0,
        0,
        0,
        1,
        1,
        2,
      ]);
    });

    test('fromStaff and PlaybackPlan follow it too', () {
      final written = staff();
      final plan = PlaybackPlan.fromStaff(
        written,
        options: const MidiGenerationOptions(followJumps: true),
      );
      expect(plan.measures.map((m) => m.measureIndex), [0, 1, 0, 1, 2, 0]);
      // Six whole notes at 120 BPM.
      expect(plan.duration.inMilliseconds, 12000);
      // The spans point at the caller's own notes.
      final first = written.measures.first.elements.whereType<Note>().single;
      expect(
        plan.sequence.noteSpans.where((n) => n.note == first),
        hasLength(3),
      );
    });

    test('copyWith keeps and sets it', () {
      const on = MidiGenerationOptions(followJumps: true);
      expect(on.copyWith(defaultBpm: 90).followJumps, isTrue);
      expect(on.copyWith(followJumps: false).followJumps, isFalse);
    });
  });
}
