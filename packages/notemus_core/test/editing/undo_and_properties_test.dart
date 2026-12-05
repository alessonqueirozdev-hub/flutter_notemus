import 'dart:io' show Platform;
import 'dart:math';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

import 'editing_test_support.dart';

class _Transpose extends ScoreCommand {
  @override
  String get label => 'Custom';

  @override
  void apply(EditContext context) {
    context.write(
      const ScorePoint(0, 0),
      1,
      Note(
        pitch: const Pitch(step: 'A', octave: 4),
        duration: const MusicDuration(DurationType.half),
      ),
      ScoreTime.half,
    );
  }
}

/// One random command. Commands that refuse their input throw
/// [EditException] (or [ArgumentError]); those are part of the test too.
/// The case [_randomCommand] last ran, for failure messages.
int lastCase = -1;

void randomCommandForDebug(EditSession s, Random r) => _randomCommand(s, r);

void _randomCommand(EditSession s, Random r) {
  final staves = s.staves.length;
  final bars = s.staves.first.measures.length;
  ScorePoint randomPoint() {
    final m = r.nextInt(bars);
    final st = r.nextInt(staves);
    final events = s.eventsIn(st, m);
    if (events.isEmpty) return ScorePoint(st, m);
    return events[r.nextInt(events.length)].point;
  }

  void selectRandom() {
    final p = randomPoint();
    final voice = r.nextInt(4) == 0 ? 2 : 1;
    final e = s.elementAt(p, voice: voice) ?? s.elementAt(p);
    if (e != null) s.select(e);
  }

  final pick = r.nextInt(27);
  lastCase = pick;
  switch (pick) {
    case 0 || 1 || 2 || 3:
      s.enterInsertMode(at: randomPoint());
      s.setVoice(r.nextInt(5) == 0 ? 2 : 1);
      s.durationKey(2 + r.nextInt(6));
      if (r.nextInt(4) == 0) s.toggleDot();
      for (var i = 0; i < 1 + r.nextInt(4); i++) {
        if (r.nextInt(6) == 0) {
          s.enterRest();
        } else {
          s.enterNote('ABCDEFG'[r.nextInt(7)]);
        }
      }
      if (r.nextBool()) s.toggleTie();
      if (r.nextInt(3) == 0) s.addInterval([3, 5, -3, 6][r.nextInt(4)]);
      s.exitInsertMode();
    case 4:
      selectRandom();
      s.deleteSelection();
    case 5:
      selectRandom();
      s.durationKey(3 + r.nextInt(5));
    case 6:
      selectRandom();
      s.toggleDot();
    case 7:
      selectRandom();
      s.transposeChromatic(r.nextBool() ? 1 : -1);
    case 8:
      selectRandom();
      s.toggleArticulation(ArticulationType.values[r.nextInt(5)]);
    case 9:
      selectRandom();
      s.addDynamic(
        [DynamicType.p, DynamicType.f, DynamicType.mf][r.nextInt(3)],
      );
    case 10:
      selectRandom();
      s.toggleTie();
    case 11:
      selectRandom();
      s.addSlur();
    case 12:
      selectRandom();
      s.makeTuplet(3, 2);
    case 13:
      final a = r.nextInt(bars);
      s.selectRange(
        ScorePoint(0, a, ScoreTime.quarter * r.nextInt(4)),
        ScorePoint(
          0,
          min(a + r.nextInt(2), bars - 1),
          ScoreTime.quarter * r.nextInt(4),
        ),
        lastStaff: staves - 1,
      );
      s.deleteSelection();
    case 14:
      final a = r.nextInt(bars);
      s.selectMeasures(a, a);
      final clip = s.copy();
      if (clip != null) s.paste(clip, at: randomPoint());
    case 15:
      s.insertMeasures(1, before: r.nextInt(bars + 1));
    case 16:
      if (bars > 2) s.deleteMeasures(first: r.nextInt(bars), last: null);
    case 17:
      selectRandom();
      s.addGraceNote(const Pitch(step: 'D', octave: 5));
    case 18:
      selectRandom();
      s.enterLyric('la', next: LyricBreak.values[r.nextInt(3)]);
    case 19:
      s.setKeySignature(r.nextInt(5) - 2, measure: r.nextInt(bars));
    case 20:
      selectRandom();
      s.setClef(Clef(clefType: r.nextBool() ? ClefType.bass : ClefType.treble));
    case 21:
      selectRandom();
      s.transposeOctave(r.nextBool() ? 1 : -1);
    case 22:
      selectRandom();
      final clip = s.cut();
      if (clip != null) s.paste(clip, at: randomPoint());
    case 23:
      selectRandom();
      s.addHairpin(crescendo: r.nextBool());
    case 24:
      s.enterInsertMode(at: randomPoint());
      s.durationKey(3 + r.nextInt(5));
      s.enterNote('ABCDEFG'[r.nextInt(7)], shift: true);
      s.exitInsertMode();
    case 25:
      s.setTimeSignature(
        [2, 3, 4, 5, 6][r.nextInt(5)],
        [4, 8][r.nextInt(2)],
        measure: r.nextInt(bars),
      );
    case 26:
      s.rebarOverfullMeasures();
  }
}

/// How many random sequences to try; `EDIT_SEEDS=400 dart test` for more.
final int _seeds = int.tryParse(Platform.environment['EDIT_SEEDS'] ?? '') ?? 40;

void main() {
  group('undo and redo', () {
    test('restore the very same objects', () {
      final s = restSession();
      final initial = fingerprint(s.score);
      s.enterInsertMode();
      s.enterNote('C');
      final afterC = fingerprint(s.score);
      s.enterNote('D');
      expect(s.undo(), isTrue);
      expect(fingerprint(s.score), afterC);
      expect(s.undo(), isTrue);
      expect(fingerprint(s.score), initial);
      expect(s.undo(), isFalse);
      expect(s.redo(), isTrue);
      expect(fingerprint(s.score), afterC);
      expect(s.redo(), isTrue);
      expect(s.redo(), isFalse);
    });

    test('restore the cursor and selection too', () {
      final s = restSession();
      s.enterInsertMode();
      s.enterNote('C');
      s.enterNote('D');
      final cursor = s.input.cursor;
      s.undo();
      expect(s.input.cursor, ScorePoint(0, 0, ScoreTime.quarter));
      s.redo();
      expect(s.input.cursor, cursor);
    });

    test('a new edit clears the redo history', () {
      final s = restSession();
      s.enterInsertMode();
      s.enterNote('C');
      s.undo();
      expect(s.canRedo, isTrue);
      s.enterNote('E');
      expect(s.canRedo, isFalse);
    });

    test('a group is one step', () {
      final s = restSession();
      final initial = fingerprint(s.score);
      s.enterInsertMode();
      s.group('Phrase', () {
        s.enterNote('C');
        s.enterNote('D');
        s.enterNote('E');
      });
      expect(s.undoHistory, ['Phrase']);
      s.undo();
      expect(fingerprint(s.score), initial);
    });

    test('a failing command changes nothing', () {
      final s = restSession();
      s.enterInsertMode();
      s.enterNote('C');
      final before = fingerprint(s.score);
      final history = s.undoHistory;
      expect(
        () => s.group('Broken', () {
          s.enterNote('D');
          throw StateError('boom');
        }),
        throwsStateError,
      );
      expect(fingerprint(s.score), before);
      expect(s.undoHistory, history);
      expect(s.input.cursor, ScorePoint(0, 0, ScoreTime.quarter));
    });

    test('the history is bounded', () {
      final s = EditSession.forStaff(restStaff(), maxUndoSteps: 3);
      s.enterInsertMode();
      for (var i = 0; i < 6; i++) {
        s.enterNote('C');
      }
      expect(s.undoHistory, hasLength(3));
    });

    test('undo inside a command is refused', () {
      final s = restSession();
      expect(() => s.group('x', s.undo), throwsStateError);
    });

    test('custom commands', () {
      final s = restSession();
      s.execute(_Transpose());
      expect(describeVoice(s, 0), 'A4/2 r/2');
      expect(s.undoLabel, 'Custom');
      s.undo();
      expect(describeVoice(s, 0), 'r/1');
    });
  });

  group('change notifications', () {
    test('name the measures each change touched', () {
      final s = restSession();
      final changes = <ScoreChange>[];
      s.addListener(changes.add);
      s.enterInsertMode();
      expect(changes.single.kind, ScoreChangeKind.state);
      changes.clear();
      s.moveCursor(ScorePoint(0, 0, ScoreTime(3, 4)));
      s.durationKey(6);
      changes.clear();
      s.enterNote('C');
      expect(changes.single.kind, ScoreChangeKind.edit);
      expect(changes.single.measures, {
        const MeasureLocation(0, 0),
        const MeasureLocation(0, 1),
      });
      expect(changes.single.structural, isFalse);
      expect(changes.single.firstMeasure, 0);
      changes.clear();
      s.undo();
      expect(changes.single.kind, ScoreChangeKind.undo);
      expect(changes.single.measures, hasLength(2));
      changes.clear();
      s.appendMeasures(1);
      expect(changes.single.structural, isTrue);
    });

    test('the stream sees the same events', () async {
      final s = restSession();
      final seen = <ScoreChangeKind>[];
      final sub = s.changes.listen((c) => seen.add(c.kind));
      s.enterInsertMode();
      s.enterNote('C');
      s.undo();
      s.redo();
      await sub.cancel();
      expect(seen, [
        ScoreChangeKind.state,
        ScoreChangeKind.edit,
        ScoreChangeKind.undo,
        ScoreChangeKind.redo,
      ]);
      s.dispose();
    });

    test('a command that changes nothing records no step', () {
      final s = restSession();
      s.select(s.eventsIn(0, 0).first);
      s.toggleTie(); // a rest: nothing to tie
      expect(s.canUndo, isFalse);
    });
  });

  group('properties over random edits', () {
    for (var seed = 1; seed <= _seeds; seed++) {
      test('seed $seed: bars stay valid, ties stay sound, undo is exact', () {
        final r = Random(seed);
        final score = seed.isEven
            ? Score.singleStaff(restStaff(measures: 3))
            : Score.grandStaff(
                restStaff(measures: 3),
                restStaff(measures: 3, clef: ClefType.bass, numerator: 4),
              );
        final s = EditSession(score);
        final prints = <String>[fingerprint(s.score)];
        s.addListener((c) {
          if (c.kind != ScoreChangeKind.edit) return;
          final n = s.undoHistory.length;
          while (prints.length <= n) {
            prints.add('');
          }
          prints[n] = fingerprint(s.score);
        });
        for (var i = 0; i < 40; i++) {
          final before = fingerprint(s.score);
          final steps = s.undoHistory.length;
          try {
            _randomCommand(s, r);
          } on EditException {
            // Refused: must have changed nothing.
            if (s.undoHistory.length == steps) {
              expect(
                fingerprint(s.score),
                before,
                reason: 'refused command changed the score',
              );
            }
          } on ArgumentError {
            // Same.
          }
          expect(
            barProblems(s),
            isEmpty,
            reason: 'after command $i (case $lastCase)',
          );
          expect(
            tieProblems(s),
            isEmpty,
            reason: 'after command $i (case $lastCase)',
          );
        }
        final last = fingerprint(s.score);
        final steps = s.undoHistory.length;
        for (var i = steps; i > 0; i--) {
          expect(
            fingerprint(s.score),
            prints[i],
            reason: 'before undoing step $i',
          );
          s.undo();
          expect(barProblems(s), isEmpty);
        }
        expect(fingerprint(s.score), prints.first, reason: 'undo all');
        while (s.redo()) {}
        expect(fingerprint(s.score), last, reason: 'redo all');
        while (s.undo()) {}
        expect(fingerprint(s.score), prints.first, reason: 'undo all again');
      });
    }
  });

  group('the edited score is ordinary model', () {
    test('exports to MusicXML and reads back the same notes', () {
      final s = restSession(measures: 2);
      s.enterInsertMode();
      for (final l in 'C D E'.split(' ')) {
        s.enterNote(l);
      }
      s.durationKey(6);
      s.enterNote('F');
      s.exitInsertMode();
      final xml = MusicXMLParser.staffToMusicXML(s.staves.first);
      final back = MusicXMLParser.parseMusicXML(xml);
      final s2 = EditSession.forStaff(back);
      expect(describeVoice(s2, 0), describeVoice(s, 0));
      expect(describeVoice(s2, 1), describeVoice(s, 1));
    });

    test('a tie across the barline sounds as one note', () {
      final s = restSession(measures: 2);
      s.enterInsertMode(at: ScorePoint(0, 0, ScoreTime(3, 4)));
      s.durationKey(6);
      s.enterNote('C');
      final midi = MidiMapper.fromStaff(s.staves.first);
      final ons = midi.tracks
          .expand((t) => t.events)
          .where((e) => e.type == MidiEventType.noteOn && (e.velocity ?? 0) > 0)
          .toList();
      expect(ons, hasLength(1));
    });
  });
}
