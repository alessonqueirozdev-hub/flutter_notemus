import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

import 'editing_test_support.dart';

/// Bar 0: C D E F, bar 1: G A B C, selection mode, nothing selected.
EditSession _scale() {
  final s = restSession(measures: 2);
  s.enterInsertMode(at: const ScorePoint(0, 0));
  for (final l in 'C D E F G A B C'.split(' ')) {
    s.enterNote(l);
  }
  s.exitInsertMode();
  s.clearSelection();
  return s;
}

Note _note(EditSession s, int measure, int index) {
  final e = s.eventsIn(0, measure)[index].element;
  return e is Chord ? e.notes.first : e as Note;
}

List<MusicalElement> _untimed(EditSession s, int measure) => [
  for (final e in s.staves.first.measures[measure].elements)
    if (e is! Note && e is! Rest && e is! Chord && e is! Tuplet) e,
];

void main() {
  group('articulations and ornaments', () {
    test('toggle on every selected note', () {
      final s = _scale();
      final events = s.eventsIn(0, 0);
      s.select(events[0]);
      s.toggleInSelection(events[2]);
      s.toggleArticulation(ArticulationType.staccato);
      expect(_note(s, 0, 0).articulations, [ArticulationType.staccato]);
      expect(_note(s, 0, 1).articulations, isEmpty);
      expect(_note(s, 0, 2).articulations, [ArticulationType.staccato]);
      // The selection follows the replaced notes.
      expect((s.selection as ElementSelection).elements, hasLength(2));
      s.toggleArticulation(ArticulationType.staccato);
      expect(_note(s, 0, 0).articulations, isEmpty);
      expect(_note(s, 0, 2).articulations, isEmpty);
    });

    test('on a chord the chord carries it', () {
      final s = restSession();
      s.enterInsertMode();
      s.enterNote('C');
      s.addNoteToChord('E');
      s.exitInsertMode();
      s.toggleArticulation(ArticulationType.accent);
      final chord = s.eventsIn(0, 0).first.element as Chord;
      expect(chord.articulations, [ArticulationType.accent]);
    });

    test('a fermata on a rest', () {
      final s = restSession();
      s.select(s.eventsIn(0, 0).first);
      s.toggleOrnament(OrnamentType.fermata);
      final rest = s.eventsIn(0, 0).first.element as Rest;
      expect(rest.ornaments.single.type, OrnamentType.fermata);
    });
  });

  group('dynamics and hairpins', () {
    test('a dynamic stands before its note and replaces an earlier one', () {
      final s = _scale();
      s.select(s.eventsIn(0, 0)[2]);
      s.addDynamic(DynamicType.piano);
      final m = s.staves.first.measures.first;
      final i = m.elements.indexWhere((e) => e is Dynamic);
      expect((m.elements[i + 1] as Note).pitch.step, 'E');
      s.addDynamic(DynamicType.forte);
      final dynamics = _untimed(s, 0).whereType<Dynamic>().toList();
      expect(dynamics.single.type, DynamicType.forte);
    });

    test('a hairpin at the start of the selection', () {
      final s = _scale();
      s.selectRange(
        ScorePoint(0, 0, ScoreTime.quarter),
        const ScorePoint(0, 1),
      );
      s.addHairpin();
      final hairpin = _untimed(s, 0).whereType<Dynamic>().single;
      expect(hairpin.isHairpin, isTrue);
      expect(hairpin.type, DynamicType.crescendo);
      s.addHairpin(crescendo: false);
      expect(
        _untimed(s, 0).whereType<Dynamic>().single.type,
        DynamicType.diminuendo,
      );
    });

    test('removing a mark', () {
      final s = _scale();
      s.select(s.eventsIn(0, 0)[1]);
      s.addDynamic(DynamicType.mf);
      final d = _untimed(s, 0).whereType<Dynamic>().single;
      expect(s.removeMark(0, 0, d), isTrue);
      expect(_untimed(s, 0).whereType<Dynamic>(), isEmpty);
    });
  });

  group('breath marks', () {
    test('a breath mark stands after the selected note', () {
      final s = _scale();
      s.select(s.eventsIn(0, 0)[1]);
      s.addBreathMark();
      final m = s.staves.first.measures.first.elements;
      final i = m.indexWhere((e) => e is Breath);
      expect((m[i - 1] as Note).pitch.step, 'D');
      expect((m[i + 1] as Note).pitch.step, 'E');
      s.addBreathMark();
      expect(m.whereType<Breath>(), hasLength(1));
    });
  });

  group('slurs', () {
    test('from the first to the last selected note', () {
      final s = _scale();
      s.selectRange(const ScorePoint(0, 0), const ScorePoint(0, 1));
      s.addSlur();
      expect(_note(s, 0, 0).slur, SlurType.start);
      expect(_note(s, 0, 3).slur, SlurType.end);
      expect(_note(s, 0, 1).slur, isNull);
    });

    test('one note slurs to the next, across the barline', () {
      final s = _scale();
      s.select(s.eventsIn(0, 0)[3]);
      s.addSlur();
      expect(_note(s, 0, 3).slur, SlurType.start);
      expect(_note(s, 1, 0).slur, SlurType.end);
    });

    test('a second slur on the same note is numbered', () {
      final s = _scale();
      s.selectRange(const ScorePoint(0, 0), ScorePoint(0, 0, ScoreTime.half));
      s.addSlur();
      s.selectRange(
        ScorePoint(0, 0, ScoreTime.quarter),
        ScorePoint(0, 0, ScoreTime(3, 4)),
      );
      s.addSlur();
      final d = _note(s, 0, 1);
      expect(
        d.slurs.map((e) => e.type),
        containsAll([SlurType.end, SlurType.start]),
      );
      expect(d.slurs.map((e) => e.number).toSet(), hasLength(2));
      s.select(s.eventsIn(0, 0)[1]);
      s.removeSlurs();
      expect(_note(s, 0, 1).slurs, isEmpty);
    });
  });

  group('grace notes', () {
    test('a grace note before the selected note, in no time', () {
      final s = _scale();
      s.select(s.eventsIn(0, 0)[1]);
      s.addGraceNote(const Pitch(step: 'E', octave: 5));
      expect(describeVoice(s, 0), 'C5/4 gE5/8 D5/4 E5/4 F5/4');
      expect(barProblems(s), isEmpty);
      // Deleting it.
      s.deleteSelection();
      expect(describeVoice(s, 0), 'C5/4 D5/4 E5/4 F5/4');
    });

    test('graces stay when their note is overwritten in place', () {
      final s = _scale();
      s.select(s.eventsIn(0, 0)[1]);
      s.addGraceNote(const Pitch(step: 'E', octave: 5));
      s.enterInsertMode(at: ScorePoint(0, 0, ScoreTime.quarter));
      s.enterNote('A');
      expect(describeVoice(s, 0), 'C5/4 gE5/8 A4/4 E5/4 F5/4');
    });
  });

  group('lyrics', () {
    test('syllables, hyphens and word ends', () {
      final s = _scale();
      s.select(s.eventsIn(0, 0)[0]);
      s.enterLyric('A', next: LyricBreak.hyphen);
      s.enterLyric('ve', next: LyricBreak.word);
      s.enterLyric('Ma', next: LyricBreak.hyphen);
      s.enterLyric('ri', next: LyricBreak.hyphen);
      s.enterLyric('a');
      Syllable? syl(int m, int i) =>
          MarkCommands.lyricOf(s.eventsIn(0, m)[i].element);
      expect(syl(0, 0)!.type, SyllableType.initial);
      expect(syl(0, 1)!.type, SyllableType.terminal);
      expect(syl(0, 2)!.type, SyllableType.initial);
      expect(syl(0, 3)!.type, SyllableType.middle);
      expect(syl(1, 0)!.text, 'a');
      expect(syl(1, 0)!.type, SyllableType.terminal);
      // The selection moved on to the next note.
      expect(
        (s.selection as ElementSelection).primary.offset,
        ScoreTime.quarter,
      );
    });

    test('a melisma skips notes, and tied continuations are not sung', () {
      final s = _scale();
      s.select(s.eventsIn(0, 0)[0]);
      s.enterLyric('Ah', next: LyricBreak.melisma);
      s.extendMelisma();
      s.enterLyric('men');
      expect(MarkCommands.lyricOf(s.eventsIn(0, 0)[1].element), isNull);
      expect(MarkCommands.lyricOf(s.eventsIn(0, 0)[2].element), isNull);
      expect(MarkCommands.lyricOf(s.eventsIn(0, 0)[3].element)!.text, 'men');
    });

    test('verses and removal', () {
      final s = _scale();
      final c = s.eventsIn(0, 0)[0];
      s.setLyric(c, 'one', verse: 2);
      final note = s.eventsIn(0, 0)[0].element as Note;
      expect(note.syllables, hasLength(2));
      expect(note.syllables![0].text, '');
      s.setLyric(s.eventsIn(0, 0)[0], '', verse: 2);
      expect((s.eventsIn(0, 0)[0].element as Note).syllables, isNull);
    });
  });
}
