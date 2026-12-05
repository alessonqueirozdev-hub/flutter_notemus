import 'package:notemus_core/notemus_core.dart';
import 'package:notemus_core/src/parsers/parser_support.dart'
    show warnOverfullMeasures;
import 'package:test/test.dart';

import 'editing_test_support.dart';

const _q = MusicDuration(DurationType.quarter);
const _h = MusicDuration(DurationType.half);

Note _n(String step, [MusicDuration d = _q, int octave = 4]) => Note(
  pitch: Pitch(step: step, octave: octave),
  duration: d,
);

/// A 4/4 staff whose bars hold exactly [bars] (no rests added).
Staff _staff(List<List<MusicalElement>> bars) {
  final staff = Staff();
  for (var i = 0; i < bars.length; i++) {
    final m = Measure();
    if (i == 0) {
      m.elements
        ..add(Clef(clefType: ClefType.treble))
        ..add(TimeSignature(numerator: 4, denominator: 4));
    }
    m.elements.addAll(bars[i]);
    staff.add(m);
  }
  return staff;
}

String _bar(Staff staff, int m, {int voice = 1}) =>
    describeVoice(EditSession.forStaff(staff), m, voice: voice);

void main() {
  group('rebar (#46)', () {
    test('five quarters in a 4/4 bar become 4 + 1', () {
      final input = _staff([
        [_n('C'), _n('D'), _n('E'), _n('F'), _n('G')],
      ]);
      final before = List.of(input.measures.first.elements);
      final result = rebar(input);
      expect(result.staff.measures, hasLength(2));
      expect(_bar(result.staff, 0), 'C4/4 D4/4 E4/4 F4/4');
      expect(_bar(result.staff, 1), 'G4/4');
      expect(result.measuresAdded, 1);
      expect(result.notesSplit, 0);
      expect(result.report, hasLength(1));
      expect(result.changed, isTrue);
      // The input is untouched.
      expect(input.measures, hasLength(1));
      expect(input.measures.first.elements, before);
      // With fillWithRests the last bar is completed.
      final filled = rebar(input, fillWithRests: true);
      expect(_bar(filled.staff, 1), 'G4/4 r/4 r/2');
    });

    test('a half note straddling the barline is tied and sounds once', () {
      final input = _staff([
        [_n('C'), _n('D'), _n('E'), _n('F', _h)],
        [_n('G'), _n('A'), _n('B'), _n('C', _q, 5)],
      ]);
      final result = rebar(input);
      expect(_bar(result.staff, 0), 'C4/4 D4/4 E4/4 F4/4~');
      expect(_bar(result.staff, 1), 'F4/4^ G4/4 A4/4 B4/4');
      expect(_bar(result.staff, 2), 'C5/4');
      expect(result.notesSplit, 1);
      final midi = MidiMapper.fromStaff(result.staff);
      final fOn = midi.tracks
          .expand((t) => t.events)
          .where(
            (e) =>
                e.type == MidiEventType.noteOn &&
                (e.velocity ?? 0) > 0 &&
                e.note == 65,
          )
          .toList();
      expect(fOn, hasLength(1));
      final fOff = midi.tracks
          .expand((t) => t.events)
          .where(
            (e) =>
                (e.type == MidiEventType.noteOff ||
                    (e.type == MidiEventType.noteOn && e.velocity == 0)) &&
                e.note == 65,
          )
          .toList();
      expect(fOff, hasLength(1));
      // A half note long: two quarters of ticks.
      expect(fOff.single.tick - fOn.single.tick, midi.ticksPerQuarter * 2);
    });

    test('without tieSplitNotes the halves are separate notes', () {
      final input = _staff([
        [_n('C'), _n('D'), _n('E'), _n('F', _h)],
      ]);
      final result = rebar(input, tieSplitNotes: false);
      expect(_bar(result.staff, 0), 'C4/4 D4/4 E4/4 F4/4');
      expect(_bar(result.staff, 1), 'F4/4');
    });

    test('a pickup bar is left alone', () {
      final input = _staff([
        [_n('G'), _n('A'), _n('B'), _n('C', _q, 5), _n('D', _q, 5)],
        [_n('C'), _n('D'), _n('E'), _n('F')],
      ]);
      input.measures.first.isImplicit = true;
      final result = rebar(input);
      expect(result.changed, isFalse);
      expect(result.staff.measures, hasLength(2));
      expect(_bar(result.staff, 0), 'G4/4 A4/4 B4/4 C5/4 D5/4');
    });

    test('an over-full voice 2 does not move voice 1', () {
      final m = MultiVoiceMeasure()
        ..elements.addAll([
          Clef(clefType: ClefType.treble),
          TimeSignature(numerator: 4, denominator: 4),
        ]);
      m.addVoice(
        Voice(number: 1, elements: [_n('C'), _n('D'), _n('E'), _n('F')]),
      );
      m.addVoice(
        Voice(
          number: 2,
          elements: [
            for (final s in ['A', 'B', 'C', 'D', 'E'])
              Note(
                pitch: Pitch(step: s, octave: 3),
                duration: _q,
                voice: 2,
              ),
          ],
        ),
      );
      final input = Staff(measures: [m]);
      final result = rebar(input);
      expect(_bar(result.staff, 0), 'C4/4 D4/4 E4/4 F4/4');
      expect(_bar(result.staff, 0, voice: 2), 'A3/4 B3/4 C3/4 D3/4');
      expect(_bar(result.staff, 1, voice: 2), 'E3/4');
      expect(_bar(result.staff, 1), '');
    });

    test('passes warnOverfullMeasures and round-trips through MusicXML', () {
      final input = _staff([
        [for (final s in 'C D E F G A B C D'.split(' ')) _n(s)],
        [_n('C', _h), _n('D', _h), _n('E')],
      ]);
      final warnings = <String>[];
      warnOverfullMeasures(input, warnings);
      expect(warnings, isNotEmpty);
      final result = rebar(input);
      final after = <String>[];
      warnOverfullMeasures(result.staff, after);
      expect(after, isEmpty);
      final xml = MusicXMLParser.staffToMusicXML(result.staff);
      final back = MusicXMLParser.parseMusicXML(xml);
      expect(back.measures, hasLength(result.staff.measures.length));
      for (var i = 0; i < back.measures.length; i++) {
        expect(_bar(back, i), _bar(result.staff, i), reason: 'bar $i');
      }
    });

    test('overflow cascades and a dynamic moves with its note', () {
      final input = _staff([
        [
          _n('C'),
          _n('D'),
          _n('E'),
          _n('F'),
          Dynamic(type: DynamicType.p),
          _n('G'),
        ],
        [_n('A'), _n('B'), _n('C', _q, 5), _n('D', _q, 5)],
      ]);
      final result = rebar(input);
      expect(_bar(result.staff, 1), 'G4/4 A4/4 B4/4 C5/4');
      expect(_bar(result.staff, 2), 'D5/4');
      expect(result.staff.measures[0].elements.whereType<Dynamic>(), isEmpty);
      final bar1 = result.staff.measures[1].elements;
      expect(bar1.first, isA<Dynamic>());
    });

    test('a tuplet straddling the barline moves whole', () {
      final input = _staff([
        [
          _n('C'),
          _n('D'),
          _n('E'),
          Tuplet(
            actualNotes: 3,
            normalNotes: 2,
            elements: [_n('F'), _n('G'), _n('A')],
          ),
        ],
      ]);
      final result = rebar(input);
      expect(result.tupletsMoved, 1);
      expect(_bar(result.staff, 0), 'C4/4 D4/4 E4/4 r/4');
      expect(_bar(result.staff, 1), '[3:2 F4/4 G4/4 A4/4]');
    });
  });

  group('insert mode', () {
    EditSession scale() {
      final s = restSession(measures: 2);
      s.enterInsertMode(at: const ScorePoint(0, 0));
      for (final l in 'C D E F G A B C'.split(' ')) {
        s.enterNote(l);
      }
      return s;
    }

    test('inserting pushes the music on and re-bars it', () {
      final s = scale();
      s.moveCursor(ScorePoint(0, 0, ScoreTime.quarter));
      s.enterNote('A', shift: true);
      expect(describeVoice(s, 0), 'C5/4 A4/4 D5/4 E5/4');
      expect(describeVoice(s, 1), 'F5/4 G5/4 A5/4 B5/4');
      expect(describeVoice(s, 2), 'C6/4 r/4 r/2');
      expect(s.input.cursor, ScorePoint(0, 0, ScoreTime.half));
      expect(barProblems(s), isEmpty);
      s.undo();
      expect(describeVoice(s, 0), 'C5/4 D5/4 E5/4 F5/4');
      expect(s.staves.first.measures, hasLength(2));
    });

    test('a pushed note that straddles a barline is tied', () {
      final s = scale();
      s.moveCursor(const ScorePoint(0, 0));
      s.durationKey(4);
      s.enterNote('B', shift: true);
      expect(describeVoice(s, 0), 'B4/8 C5/4 D5/4 E5/4 F5/8~');
      expect(describeVoice(s, 1), 'F5/8^ G5/4 A5/4 B5/4 C6/8~');
      expect(describeVoice(s, 2), 'C6/8^ r/8 r/4 r/2');
      expect(tieProblems(s), isEmpty);
      expect(barProblems(s), isEmpty);
    });

    test('inserting inside a note cuts it without a tie', () {
      final s = restSession(measures: 1);
      s.enterInsertMode();
      s.durationKey(6);
      s.enterNote('C');
      s.moveCursor(ScorePoint(0, 0, ScoreTime.quarter));
      s.durationKey(5);
      s.enterNote('E', shift: true);
      expect(describeVoice(s, 0), 'C5/4 E5/4 C5/4 r/4');
      expect(tieProblems(s), isEmpty);
    });

    test('only the entered voice moves', () {
      final s = scale();
      s.setVoice(2);
      s.moveCursor(const ScorePoint(0, 0));
      s.durationKey(6);
      s.enterNote('C');
      s.moveCursor(const ScorePoint(0, 0));
      s.enterNote('A', shift: true);
      expect(describeVoice(s, 0), 'C5/4 D5/4 E5/4 F5/4');
      expect(describeVoice(s, 0, voice: 2), startsWith('A'));
      expect(describeVoice(s, 1), 'G5/4 A5/4 B5/4 C6/4');
      expect(barProblems(s), isEmpty);
    });

    test('inside a tuplet it is refused', () {
      final s = restSession(measures: 1);
      s.enterInsertMode();
      s.makeTuplet(3, 2);
      s.durationKey(4);
      s.enterNote('C');
      expect(
        () => s.enterNote('D', shift: true),
        throwsA(isA<EditException>()),
      );
    });
  });

  group('meter changes', () {
    EditSession eightQuarters({int bars = 2}) {
      final s = restSession(measures: bars);
      s.enterInsertMode(at: const ScorePoint(0, 0));
      for (final l in 'C D E F G A B C'.split(' ')) {
        s.enterNote(l);
      }
      s.exitInsertMode();
      return s;
    }

    test('4/4 to 3/4 re-bars the music', () {
      final s = eightQuarters();
      s.setTimeSignature(3, 4, measure: 0);
      expect(s.staves.first.measures, hasLength(3));
      expect(describeVoice(s, 0), 'C5/4 D5/4 E5/4');
      expect(describeVoice(s, 1), 'F5/4 G5/4 A5/4');
      expect(describeVoice(s, 2), 'B5/4 C6/4 r/4');
      final ts = s.staves.first.measures.first.elements
          .whereType<TimeSignature>()
          .single;
      expect('${ts.numerator}/${ts.denominator}', '3/4');
      expect(barProblems(s), isEmpty);
      // The clef stays first.
      expect(s.staves.first.measures.first.elements.first, isA<Clef>());
    });

    test('a longer meter pulls the music back', () {
      final s = eightQuarters(bars: 3);
      s.setTimeSignature(6, 4, measure: 0);
      expect(s.staves.first.measures, hasLength(2));
      expect(describeVoice(s, 0), 'C5/4 D5/4 E5/4 F5/4 G5/4 A5/4');
      expect(describeVoice(s, 1), 'B5/4 C6/4 r/2 r/2');
      expect(barProblems(s), isEmpty);
    });

    test('notes across the new barlines are tied', () {
      final s = restSession(measures: 2);
      s.enterInsertMode();
      s.durationKey(6);
      for (final l in 'C D E F'.split(' ')) {
        s.enterNote(l);
      }
      s.exitInsertMode();
      s.setTimeSignature(3, 4, measure: 0);
      expect(describeVoice(s, 0), 'C5/2 D5/4~');
      expect(describeVoice(s, 1), 'D5/4^ E5/2');
      expect(describeVoice(s, 2), 'F5/2 r/4');
      expect(tieProblems(s), isEmpty);
    });

    test('a change mid-score stops at the next meter', () {
      final s = eightQuarters(bars: 4);
      s.setTimeSignature(2, 4, measure: 3);
      s.setTimeSignature(3, 4, measure: 1);
      // Bars 1–2 (G A B C, then rests) re-barred in 3/4 up to the 2/4 bar.
      expect(describeVoice(s, 0), 'C5/4 D5/4 E5/4 F5/4');
      expect(describeVoice(s, 1), 'G5/4 A5/4 B5/4');
      expect(describeVoice(s, 2), 'C6/4 r/4 r/4');
      expect(barProblems(s), isEmpty);
      final meters = [
        for (final m in s.staves.first.measures)
          m.elements.whereType<TimeSignature>().map(
            (t) => '${t.numerator}/${t.denominator}',
          ),
      ].expand((x) => x).toList();
      expect(meters, ['4/4', '3/4', '2/4']);
    });

    test('every staff gets the same bars, and undo restores everything', () {
      final s = EditSession(
        Score.grandStaff(
          restStaff(measures: 2),
          restStaff(measures: 2, clef: ClefType.bass),
        ),
      );
      final before = fingerprint(s.score);
      s.enterInsertMode();
      s.durationKey(7);
      s.enterNote('C');
      s.enterNote('D');
      s.exitInsertMode();
      s.setTimeSignature(3, 4, measure: 0);
      expect(s.staves.map((st) => st.measures.length), [3, 3]);
      expect(barProblems(s), isEmpty);
      while (s.undo()) {}
      expect(fingerprint(s.score), before);
    });

    test('a pickup keeps its length', () {
      final s = eightQuarters(bars: 3);
      s.staves.first.measures.first.isImplicit = true;
      s.setTimeSignature(2, 4, measure: 0);
      expect(describeVoice(s, 0), 'C5/4 D5/4 E5/4 F5/4');
      expect(describeVoice(s, 1), 'G5/4 A5/4');
      expect(barProblems(s), isEmpty);
    });

    test('a bad meter is refused', () {
      final s = eightQuarters();
      expect(() => s.setTimeSignature(3, 5), throwsArgumentError);
      expect(() => s.setTimeSignature(0, 4), throwsArgumentError);
    });
  });

  group('re-barring an imported score', () {
    test('rebarOverfullMeasures carries every staff, as one undo step', () {
      final staff = _staff([
        [for (final s in 'C D E F G'.split(' ')) _n(s)],
        [_n('C'), _n('D'), _n('E'), _n('F')],
      ]);
      final s = EditSession.forStaff(staff);
      final before = fingerprint(s.score);
      final report = s.rebarOverfullMeasures();
      expect(report, hasLength(greaterThanOrEqualTo(1)));
      expect(describeVoice(s, 0), 'C4/4 D4/4 E4/4 F4/4');
      expect(describeVoice(s, 1), 'G4/4 C4/4 D4/4 E4/4');
      expect(describeVoice(s, 2), 'F4/4 r/4 r/2');
      expect(barProblems(s), isEmpty);
      s.undo();
      expect(fingerprint(s.score), before);
    });
  });
}
