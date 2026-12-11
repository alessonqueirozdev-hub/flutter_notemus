// ABC 2.1 import: one test (or a few) per feature of the standard
// (abcnotation.com/wiki/abc:standard:v2.1), section numbers in the names.

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

Score _score(String abc, {List<String>? warnings}) =>
    AbcParser.scoreFromAbc(abc, warnings: warnings);

String _tune(String body, {String header = ''}) =>
    'X:1\nT:t\n${header}L:1/8\nK:C\n$body\n';

/// Every element of the first voice of [staff], tuplets opened up.
List<MusicalElement> _flat(Staff staff, {int voice = 1}) {
  final out = <MusicalElement>[];
  void walk(Iterable<MusicalElement> list) {
    for (final e in list) {
      if (e is Tuplet) {
        walk(e.elements);
      } else {
        out.add(e);
      }
    }
  }

  for (final m in staff.measures) {
    if (m is MultiVoiceMeasure) {
      final voices = m.sortedVoices;
      for (var i = 0; i < voices.length; i++) {
        if (voices[i].number != voice) continue;
        if (i == 0) walk(m.elements);
        walk(voices[i].elements);
      }
    } else if (voice == 1) {
      walk(m.elements);
    }
  }
  return out;
}

List<Note> _notes(Staff staff, {int voice = 1}) =>
    _flat(staff, voice: voice).whereType<Note>().toList();

Staff _staff(String body, {String header = ''}) =>
    _score(_tune(body, header: header)).allStaves.first;

void main() {
  group('3 file structure and header', () {
    test('title, subtitle, composer, other fields as metadata', () {
      final s = _score(
        'X:12\nT:Main\nT:Second\nC:Someone\nC:Else\nO:Ireland\n'
        'R:reel\nM:4/4\nL:1/8\nK:G\nGABc dedB|\n',
      );
      expect(s.title, 'Main');
      expect(s.subtitle, 'Second');
      expect(s.composer, 'Someone\nElse');
      expect(s.metadata['abc.O'], 'Ireland');
      expect(s.metadata['abc.R'], 'reel');
      expect(s.metadata['abc.X'], 12);
    });

    test('a file of several tunes; pick one by X', () {
      const file =
          '%abc-2.1\n%%some file header directive\n\n'
          'X:1\nT:One\nK:C\nCDEF|\n\n'
          'free text between tunes is ignored\n\n'
          'X:2\nT:Two\nK:G\nGABc|\n\n'
          'X:7\nT:Seven\nK:D\nDEFG|\n';
      expect(AbcParser.tuneNumbers(file), [1, 2, 7]);
      final tunes = AbcParser.parseTunes(file);
      expect(tunes.map((t) => t.title), ['One', 'Two', 'Seven']);
      expect(tunes.map((t) => t.referenceNumber), [1, 2, 7]);
      expect(AbcParser.scoreFromAbc(file).title, 'One');
      expect(AbcParser.scoreFromAbc(file, referenceNumber: 7).title, 'Seven');
      expect(
        () => AbcParser.scoreFromAbc(file, referenceNumber: 3),
        throwsFormatException,
      );
    });

    test('a fragment without X: is one tune', () {
      final s = _score('K:C\nCDEF GABc|\n');
      expect(_notes(s.allStaves.first), hasLength(8));
    });

    test('file header fields apply to every tune', () {
      const file = 'L:1/4\n\nX:1\nK:C\nC D|\n\nX:2\nK:C\nC D|\n';
      for (final t in AbcParser.parseTunes(file)) {
        expect(
          _notes(t.score.allStaves.first).first.duration.type,
          DurationType.quarter,
        );
      }
    });

    test('%abc-copyright, comments and unknown directives', () {
      final s = _score(
        'X:1\nT:t % a comment\n%%abc-copyright CC0\n%%unknown 1\nK:C\nC|\n',
      );
      expect(s.title, 't');
      expect(s.copyright, 'CC0');
    });

    test('text escapes and mnemonics', () {
      final s = _score(
        r'X:1'
        '\n'
        r'T:Fr\`ere Jacques é'
        '\nK:C\nC|\n',
      );
      expect(s.title, 'Frère Jacques é');
    });
  });

  group('3.1.6 M: meter', () {
    TimeSignature meter(String m) =>
        _flat(_staff('C8|', header: 'M:$m\n')).whereType<TimeSignature>().first;

    test('fractions, C and C|', () {
      expect(meter('6/8').numerator, 6);
      expect(meter('6/8').denominator, 8);
      final c = meter('C');
      expect(c.numerator, 4);
      expect(c.displayCommonTimeSignatureGlyphs, isTrue);
      final cut = meter('C|');
      expect((cut.numerator, cut.denominator), (2, 2));
      expect(cut.displayCommonTimeSignatureGlyphs, isTrue);
      expect(meter('4/4').displayCommonTimeSignatureGlyphs, isFalse);
    });

    test('compound (additive) meters', () {
      final t = meter('2+3+2/8');
      expect(t.numerator, 7);
      expect(t.additiveGroups!.map((g) => g.numerator), [2, 3, 2]);
      expect(meter('(3+2)/8').numerator, 5);
    });

    test('M:none is free time; no M: is no meter', () {
      expect(meter('none').isFreeTime, isTrue);
      expect(_flat(_staff('C8|')).whereType<TimeSignature>(), isEmpty);
    });
  });

  group('3.1.7 L: unit note length', () {
    test('explicit', () {
      final n = _notes(_staff('C', header: 'M:4/4\n'));
      expect(n.first.duration.type, DurationType.eighth);
      final q = _score('X:1\nL:1/4\nK:C\nC|\n').allStaves.first;
      expect(_notes(q).first.duration.type, DurationType.quarter);
    });

    test('default from the meter: below 3/4 a sixteenth, else an eighth', () {
      DurationType unit(String meter) => _notes(
        _score('X:1\nM:$meter\nK:C\nC|\n').allStaves.first,
      ).first.duration.type;
      expect(unit('2/4'), DurationType.sixteenth);
      expect(unit('3/4'), DurationType.eighth);
      expect(unit('6/8'), DurationType.eighth);
      expect(
        _notes(_score('X:1\nK:C\nC|\n').allStaves.first).first.duration.type,
        DurationType.eighth,
      );
    });
  });

  group('3.1.8 Q: tempo', () {
    TempoMark tempo(String q) =>
        _flat(_staff('C8|', header: 'Q:$q\n')).whereType<TempoMark>().first;

    test('beat and rate', () {
      final t = tempo('1/4=120');
      expect(t.beatUnit, DurationType.quarter);
      expect(t.bpm, 120);
      expect(tempo('1/2=60').beatUnit, DurationType.half);
    });

    test('text, with and without a rate', () {
      final t = tempo('"Allegro" 1/4=132');
      expect(t.text, 'Allegro');
      expect(t.bpm, 132);
      final only = tempo('"Andante"');
      expect(only.text, 'Andante');
      expect(only.bpm, isNull);
    });

    test('legacy Q:120 counts unit notes', () {
      final t = tempo('120');
      expect(t.bpm, 120);
      expect(t.beatUnit, DurationType.eighth);
    });
  });

  group('3.1.14 K: key', () {
    KeySignature key(String k) => _flat(
      _score('X:1\nK:$k\nC|\n').allStaves.first,
    ).whereType<KeySignature>().first;

    test('tonics and modes', () {
      expect(key('G').count, 1);
      expect(key('G').mode, isNull);
      expect(key('Gmaj').mode, KeyMode.major);
      expect(key('Bb').count, -2);
      expect(key('F#').count, 6);
      expect(key('Em').count, 1);
      expect(key('Em').mode, KeyMode.minor);
      expect(key('A minor').count, 0);
      expect(key('Ddor').count, 0);
      expect(key('Ddorian').mode, KeyMode.dorian);
      expect(key('E Phrygian').count, 0);
      expect(key('Flyd').count, 0);
      expect(key('Gmix').count, 0);
      expect(key('Aaeo').mode, KeyMode.aeolian);
      expect(key('Bloc').count, 0);
      expect(key('Bbmix').count, -3);
    });

    test('K:none has no key signature', () {
      expect(
        _flat(
          _score('X:1\nK:none\nC|\n').allStaves.first,
        ).whereType<KeySignature>(),
        isEmpty,
      );
    });

    test('the key spells the notes', () {
      final n = _notes(_score('X:1\nK:D\nFCG|\n').allStaves.first);
      expect(n.map((x) => x.pitch.alter), [1.0, 1.0, 0.0]);
      expect(n.first.pitch.accidentalType, isNull);
    });

    test('explicit accidentals modify the key', () {
      final n = _notes(_score('X:1\nK:D ^g\nFG|\n').allStaves.first);
      expect(n.map((x) => x.pitch.alter), [1.0, 1.0]);
      final exp = _notes(_score('X:1\nK:D exp _b\nFB|\n').allStaves.first);
      expect(exp.map((x) => x.pitch.alter), [0.0, -1.0]);
    });

    test('clef, middle, octave and transpose', () {
      final s = _score('X:1\nK:C clef=bass middle=d\nd|\n').allStaves.first;
      expect(_flat(s).whereType<Clef>().first.clefType, ClefType.bass);
      // middle=d puts d on the middle line of the bass staff: D3.
      expect(_notes(s).first.pitch.octave, 3);
      final o = _score('X:1\nK:C octave=-1\nc|\n').allStaves.first;
      expect(_notes(o).first.pitch.octave, 4);
      final t = _score('X:1\nK:C transpose=-2\nc|\n').allStaves.first;
      expect(t.transposition!.chromatic, -2);
      expect(t.transposition!.diatonic, -1);
    });

    test('clef names', () {
      ClefType clef(String name) => _flat(
        _score('X:1\nK:C clef=$name\nC|\n').allStaves.first,
      ).whereType<Clef>().first.clefType;
      expect(clef('treble'), ClefType.treble);
      expect(clef('treble-8'), ClefType.treble8vb);
      expect(clef('bass'), ClefType.bass);
      expect(clef('bass3'), ClefType.bassThirdLine);
      expect(clef('alto'), ClefType.alto);
      expect(clef('alto1'), ClefType.soprano);
      expect(clef('tenor'), ClefType.tenor);
      expect(clef('perc'), ClefType.percussion);
      expect(
        _flat(
          _score('X:1\nK:C clef=none\nC|\n').allStaves.first,
        ).whereType<Clef>(),
        isEmpty,
      );
    });
  });

  group('4.1-4.4 pitch, accidentals, lengths', () {
    test('octaves', () {
      final n = _notes(_staff("C, C c c' c''"));
      expect(n.map((x) => x.pitch.octave), [3, 4, 5, 6, 7]);
    });

    test('accidentals last to the bar line, in the same octave', () {
      final n = _notes(_staff('^F F f =F F | F'));
      expect(n.map((x) => x.pitch.alter), [1.0, 1.0, 0.0, 0.0, 0.0, 0.0]);
      expect(n.first.pitch.accidentalType, AccidentalType.sharp);
      expect(n[1].pitch.accidentalType, isNull);
      expect(n[3].pitch.accidentalType, AccidentalType.natural);
    });

    test('double accidentals and quarter tones', () {
      final n = _notes(_staff('^^C __D ^/E _/F ^3/2G'));
      expect(n.map((x) => x.pitch.alter), [2.0, -2.0, 0.5, -0.5, 1.5]);
      expect(n[2].pitch.accidentalType, AccidentalType.quarterToneSharp);
      expect(n[4].pitch.accidentalType, AccidentalType.threeQuarterToneSharp);
    });

    test('lengths', () {
      final n = _notes(_staff('C2 C/ C// C3/2 C3 C/4 C4'));
      expect(n.map((x) => '${x.duration.type.name}${x.duration.dots}'), [
        'quarter0',
        'sixteenth0',
        'thirtySecond0',
        'eighth1',
        'quarter1',
        'thirtySecond0',
        'half0',
      ]);
    });

    test('a length no single note has becomes tied notes', () {
      final n = _notes(_staff('C5'));
      expect(n.map((x) => x.duration.type), [
        DurationType.half,
        DurationType.eighth,
      ]);
      expect(n.map((x) => x.tie), [TieType.start, TieType.end]);
    });

    test('4.4 broken rhythm', () {
      final n = _notes(_staff('C>D E<F G>>A B<<c'));
      expect(n.map((x) => '${x.duration.type.name}${x.duration.dots}'), [
        'eighth1',
        'sixteenth0',
        'sixteenth0',
        'eighth1',
        'eighth2',
        'thirtySecond0',
        'thirtySecond0',
        'eighth2',
      ]);
    });
  });

  group('4.5-4.6 rests and spacers', () {
    test('z rest, x invisible rest, y spacer', () {
      final e = _flat(_staff('z2 x2 y C4|'));
      expect(e.whereType<Rest>().single.duration.type, DurationType.quarter);
      expect(e.whereType<Space>().single.duration.type, DurationType.quarter);
    });

    test('Z multi-bar rest fills bars', () {
      final s = _staff('Z4|CDEF GABc|', header: 'M:4/4\n');
      expect(s.measures, hasLength(5));
      for (final m in s.measures.take(4)) {
        expect(
          m.elements.whereType<Rest>().single.duration.type,
          DurationType.whole,
        );
      }
      final threeFour = _staff('Z|', header: 'M:3/4\n');
      final rest = threeFour.measures.first.elements.whereType<Rest>().single;
      expect(rest.duration.type, DurationType.half);
      expect(rest.duration.dots, 1);
    });

    test('X invisible multi-bar rest', () {
      final s = _staff('X2|C8|', header: 'M:4/4\n');
      expect(s.measures, hasLength(3));
    });
  });

  group('4.8 bar lines and 4.9 repeats and endings', () {
    test('bar line types', () {
      final s = _staff('C8||C8|]C8[|C8.|C8[|]C8|');
      final types = [
        for (final m in s.measures)
          ...m.elements.whereType<Barline>().map((b) => b.type),
      ];
      expect(types, [
        BarlineType.double,
        BarlineType.final_,
        BarlineType.heavyLight,
        BarlineType.dashed,
        BarlineType.none,
      ]);
    });

    test('repeats', () {
      final s = _staff('|:C8:|:D8::E8:|F8|');
      List<BarlineType> at(int m) => s.measures[m].elements
          .whereType<Barline>()
          .map((b) => b.type)
          .toList();
      expect(at(0), [BarlineType.repeatForward, BarlineType.repeatBackward]);
      expect(at(1), [BarlineType.repeatForward, BarlineType.repeatBoth]);
      expect(at(2), [BarlineType.repeatBackward]);
    });

    test('first and second endings', () {
      final s = _staff('|:C8|1D8:|2E8||[3F8|[1,3G8|');
      VoltaBracket? start(int m) {
        final elements = s.measures[m].elements;
        final first = elements.indexWhere((e) => e is Note);
        return elements.take(first).whereType<VoltaBracket>().firstOrNull;
      }

      expect(start(1)!.number, 1);
      expect(start(2)!.number, 2);
      expect(start(3)!.number, 3);
      expect(start(4)!.label, '1,3');
      // An ending closes at the repeat that ends it.
      expect(s.measures[1].elements.last, isA<VoltaBracket>());
    });

    test('a bar line at the start of a line opens the bar', () {
      final s = _staff('|:CDEF GABc|\n|:cBAG FEDC:|');
      expect(s.measures, hasLength(2));
      expect(s.measures[1].breakBefore, MeasureBreak.system);
    });
  });

  group('4.10 voices and %%score', () {
    test('every voice its own staff, names from V:', () {
      final s = _score(
        'X:1\nL:1/8\nV:1 name="Flute" snm="Fl." clef=treble\n'
        'V:2 name="Cello" clef=bass\nK:C\n'
        'V:1\nc8|\nV:2\nC,8|\n',
      );
      expect(s.allStaves, hasLength(2));
      expect(s.allStaves.first.name, 'Flute');
      expect(s.allStaves.first.abbreviation, 'Fl.');
      expect(
        s.allStaves[1].measures.first.elements
            .whereType<Clef>()
            .single
            .clefType,
        ClefType.bass,
      );
    });

    test('%%score groups voices on staves, braces and brackets', () {
      final s = _score(
        'X:1\nL:1/8\n%%score [S | A] {(RH1 RH2) | LH}\nK:C\n'
        'V:S\nc8|\nV:A\nA8|\nV:RH1\ne8|\nV:RH2\nc8|\nV:LH\nC,8|\n',
      );
      expect(s.staffGroups.map((g) => g.bracket), [
        BracketType.bracket,
        BracketType.brace,
      ]);
      expect(s.staffGroups.map((g) => g.connectBarlines), [true, true]);
      expect(s.allStaves, hasLength(4));
      final piano = s.allStaves[2].measures.first;
      expect(piano, isA<MultiVoiceMeasure>());
      expect((piano as MultiVoiceMeasure).voiceNumbers, [1, 2]);
      expect(_notes(s.allStaves[2], voice: 2).single.pitch.step, 'C');
    });

    test('4.10.1 voice overlay &', () {
      final s = _staff('c2 d2 e2 f2 & C8 | g8');
      final m = s.measures.first as MultiVoiceMeasure;
      expect(m.voiceNumbers, [1, 2]);
      expect(m.getVoice(2)!.elements.whereType<Note>().single.pitch.octave, 4);
      expect(s.measures[1], isNot(isA<MultiVoiceMeasure>()));
    });

    test('a voice that only waits (x) is absent from that bar', () {
      final s = _score(
        'X:1\nL:1/8\n%%score (A B)\nK:C\nV:A\nc8|c8|\nV:B\nx8|C8|\n',
      ).allStaves.single;
      expect(s.measures.first, isNot(isA<MultiVoiceMeasure>()));
      expect((s.measures[1] as MultiVoiceMeasure).voiceNumbers, [1, 2]);
    });
  });

  group('4.11 ties and slurs', () {
    test('ties, also across the bar line and in chords', () {
      final n = _notes(_staff('c2-c2 ^F-|F [CE]-[CE]'));
      expect(n.take(4).map((x) => x.tie), [
        TieType.start,
        TieType.end,
        TieType.start,
        TieType.end,
      ]);
      // A tie carries the accidental over the bar line.
      expect(n[3].pitch.alter, 1.0);
      final chords = _flat(_staff('[CE]-[CE] [C-E]C')).whereType<Chord>();
      expect(chords.first.notes.map((x) => x.tie), [
        TieType.start,
        TieType.start,
      ]);
      expect(chords.first.tie, TieType.start);
      expect(chords.last.notes.map((x) => x.tie), [TieType.start, null]);
    });

    test('slurs, nested and dotted', () {
      final n = _notes(_staff('(c d (e f) g) .(a b)'));
      expect(n.first.slur, SlurType.start);
      expect(n[2].slurs.single.number, 2);
      expect(n[3].slurs.single.type, SlurType.end);
      expect(n[4].slurs.single.number, 1);
      expect(n[5].slur, SlurType.start);
      expect(n[6].slur, SlurType.end);
    });

    test('a note that ends one slur and starts the next', () {
      final n = _notes(_staff('(a b (c) d e)'));
      expect(n[2].slurs.map((s) => '${s.type.name}${s.number}'), [
        'end1',
        'start1',
      ]);
      expect(n[4].slurs.single.type, SlurType.end);
    });
  });

  group('4.12 grace notes', () {
    test('appoggiatura and acciaccatura', () {
      final n = _notes(_staff('{g}a {/fg}a2'));
      expect(n.map((x) => x.isGraceNote), [true, false, true, true, false]);
      expect(n[2].ornaments.single.type, OrnamentType.acciaccatura);
      expect(n[2].beam, BeamType.start);
      // Grace notes take no time.
      expect(_staff('{g}a {/fg}a2', header: 'M:3/8\n').measures, hasLength(1));
    });
  });

  group('4.13 tuplets', () {
    Tuplet tuplet(String body, {String header = ''}) => _staff(
      body,
      header: header,
    ).measures.first.elements.whereType<Tuplet>().first;

    test('the table of defaults', () {
      expect(
        (tuplet('(3abc').actualNotes, tuplet('(3abc').normalNotes),
        (3, 2),
      );
      expect(tuplet('(2ab').normalNotes, 3);
      expect(tuplet('(4abcd').normalNotes, 3);
      expect(tuplet('(6abcdef').normalNotes, 2);
      expect(tuplet('(5abcde', header: 'M:4/4\n').normalNotes, 2);
      expect(tuplet('(5abcde', header: 'M:6/8\n').normalNotes, 3);
    });

    test('(p:q:r counts r notes, rests and chords included', () {
      final t = tuplet('(3:2:4 a z [ce] d e');
      expect(
        t.elements.where((e) => e is! Note || !e.isGraceNote),
        hasLength(4),
      );
      final s = tuplet('(3::2 a2 b');
      expect((s.actualNotes, s.normalNotes, s.elements.length), (3, 2, 2));
    });
  });

  group('4.14 decorations', () {
    test('shorthand symbols', () {
      final n = _notes(_staff('.a ~b Hc Ld Me Pf Tg ua vb'));
      expect(n[0].articulations, [ArticulationType.staccato]);
      expect(n[1].ornaments.single.type, OrnamentType.turn);
      expect(n[2].ornaments.single.type, OrnamentType.fermata);
      expect(n[3].articulations, [ArticulationType.accent]);
      expect(n[4].ornaments.single.type, OrnamentType.mordent);
      expect(n[5].ornaments.single.type, OrnamentType.invertedMordent);
      expect(n[6].ornaments.single.type, OrnamentType.trill);
      expect(n[7].articulations, [ArticulationType.upBow]);
      expect(n[8].articulations, [ArticulationType.downBow]);
      final e = _flat(_staff('Sa Ob'));
      expect(e.whereType<RepeatMark>().map((r) => r.type), [
        RepeatType.segno,
        RepeatType.coda,
      ]);
    });

    test('!name! decorations', () {
      final e = _flat(
        _staff(
          '!trill!a !wedge!b !tenuto!c !accent!d !>!e !fermata!z '
          '!invertedfermata!f !uppermordent!g !lowermordent!a !turn!b '
          '!arpeggio![ceg] !open!c !thumb!d !snap!e !+!f !upbow!g !downbow!a',
        ),
      );
      final n = e.whereType<Note>().toList();
      expect(n[0].ornaments.single.type, OrnamentType.trill);
      expect(n[1].articulations, [ArticulationType.staccatissimo]);
      expect(n[2].articulations, [ArticulationType.tenuto]);
      expect(n[3].articulations, [ArticulationType.accent]);
      expect(n[4].articulations, [ArticulationType.accent]);
      expect(
        e.whereType<Rest>().single.ornaments.single.type,
        OrnamentType.fermata,
      );
      expect(n[5].ornaments.single.type, OrnamentType.fermataBelow);
      expect(n[6].ornaments.single.type, OrnamentType.invertedMordent);
      expect(n[7].ornaments.single.type, OrnamentType.mordent);
      expect(n[8].ornaments.single.type, OrnamentType.turn);
      expect(
        e.whereType<Chord>().single.ornaments.single.type,
        OrnamentType.arpeggio,
      );
      expect(n[9].articulations, [ArticulationType.open]);
      expect(n[10].articulations, [ArticulationType.thumb]);
      expect(n[11].articulations, [ArticulationType.snap]);
      expect(n[12].articulations, [ArticulationType.stopped]);
      expect(n[13].articulations, [ArticulationType.upBow]);
      expect(n[14].articulations, [ArticulationType.downBow]);
    });

    test('dynamics, hairpins, jumps and breath marks are elements', () {
      final e = _flat(
        _staff(
          '!pp!a !mf!b !ffff!c !sfz!d !crescendo(!e !crescendo)!f '
          '!<(!g !<)!a !diminuendo(!b !>)!c !D.S.!d !D.C.!e !fine!f '
          '!dacoda!g !breath!a b',
        ),
      );
      expect(e.whereType<Dynamic>().map((d) => d.type), [
        DynamicType.pp,
        DynamicType.mf,
        DynamicType.ffff,
        DynamicType.sforzando,
        DynamicType.crescendo,
        DynamicType.crescendo,
        DynamicType.diminuendo,
      ]);
      expect(e.whereType<Dynamic>().where((d) => d.isHairpin), hasLength(3));
      expect(e.whereType<RepeatMark>().map((r) => r.type), [
        RepeatType.dalSegno,
        RepeatType.daCapo,
        RepeatType.fine,
        RepeatType.toCoda,
      ]);
      // The breath mark follows its note.
      final breath = e.indexWhere((x) => x is Breath);
      expect(e[breath - 1], isA<Note>());
    });

    test('U: redefines a symbol', () {
      final n = _notes(_staff('Wa', header: 'U:W=!fermata!\n'));
      expect(n.single.ornaments.single.type, OrnamentType.fermata);
    });

    test('an unknown decoration warns and is skipped', () {
      final warnings = <String>[];
      final n = _notes(
        _score(_tune('!nonsense!a'), warnings: warnings).allStaves.first,
      );
      expect(n, hasLength(1));
      expect(warnings.single, contains('nonsense'));
    });
  });

  group('4.15-4.17 chords, chord symbols, annotations', () {
    test('chords and their lengths', () {
      final c = _flat(_staff('[CEG]2 [C2E2G2] [C/E/]2')).whereType<Chord>();
      expect(c.map((x) => x.duration.type), [
        DurationType.quarter,
        DurationType.quarter,
        DurationType.eighth,
      ]);
      expect(c.first.notes.map((n) => n.pitch.step), ['C', 'E', 'G']);
    });

    test('chord symbols and annotations', () {
      final e = _flat(
        _staff('"Am7/G"a "^above"b "_below"c "<left"d "@3,4 free"e "^Fine"f'),
      );
      final chord = e.whereType<ChordSymbol>().single;
      expect(chord.text, 'Am7/G');
      expect(chord.kind, ChordKind.minorSeventh);
      expect(chord.bass, const ChordStep('G'));
      final texts = e
          .whereType<MusicText>()
          .where((t) => t is! ChordSymbol)
          .toList();
      expect(texts.map((t) => (t.text, t.placement)), [
        ('above', TextPlacement.above),
        ('below', TextPlacement.below),
        ('left', TextPlacement.above),
        ('free', TextPlacement.inside),
      ]);
      expect(e.whereType<RepeatMark>().single.type, RepeatType.fine);
    });
  });

  group('5 lyrics', () {
    test('w: aligns syllables, - _ * | ~ and \\-', () {
      final n = _notes(
        _staff(
          'C D E F | G A B c | C D E F |\n'
          r'w:hel-lo wor_ ld* | one~two \-x th-ree',
        ),
      );
      String s(int i) => n[i].syllables == null
          ? '-'
          : '${n[i].syllables!.first.text}:${n[i].syllables!.first.type.name}';
      expect(s(0), 'hel:initial');
      expect(s(1), 'lo:terminal');
      expect(s(2), 'wor:single');
      expect(s(3), '-'); // held by _
      expect(s(4), 'ld:single');
      expect(s(5), '-'); // skipped by *
      expect(s(6), '-'); // | jumps to the next bar
      expect(s(8), 'one two:single');
      expect(s(9), '-x:single');
      expect(s(10), 'th:initial');
      expect(s(11), 'ree:terminal');
    });

    test('several w: lines are verses; +: continues a line', () {
      final n = _notes(_staff('C D E F|\nw:a b\n+:c d\nw:e f g h'));
      expect(n.map((x) => x.syllables!.map((y) => y.text).join('/')), [
        'a/e',
        'b/f',
        'c/g',
        'd/h',
      ]);
    });

    test('W: words go to the metadata', () {
      final s = _score('X:1\nK:C\nC|\nW:Words after\nW:the tune\n');
      expect(s.metadata['abc.W'], 'Words after\nthe tune');
    });
  });

  group('6 line breaks and inline fields', () {
    test('a new line starts a system; \\ continues the line', () {
      final s = _staff('CDEF|GABc|\\\ncBAG|\nFEDC|');
      expect(s.measures.map((m) => m.breakBefore), [
        MeasureBreak.none,
        MeasureBreak.none,
        MeasureBreak.none,
        MeasureBreak.system,
      ]);
    });

    test(r'I:linebreak $ breaks only at $', () {
      final s = _staff('CDEF|\nGABc|\$\ncBAG|', header: 'I:linebreak \$\n');
      expect(s.measures.map((m) => m.breakBefore), [
        MeasureBreak.none,
        MeasureBreak.none,
        MeasureBreak.system,
      ]);
    });

    test('inline K:, M:, L:, Q:, P:', () {
      final e = _flat(
        _staff('C4 [K:D] F4 | [M:3/4][L:1/4][Q:1/4=90][P:B] F3 |'),
      );
      expect(e.whereType<KeySignature>().last.count, 2);
      final n = e.whereType<Note>().toList();
      expect(n[1].pitch.alter, 1.0);
      expect(n[2].duration.type, DurationType.half);
      expect(n[2].duration.dots, 1);
      expect(e.whereType<TimeSignature>().single.numerator, 3);
      expect(e.whereType<TempoMark>().single.bpm, 90);
      expect(e.whereType<MusicText>().single.type, TextType.rehearsal);
    });

    test('bar numbers; a short first bar is a pickup', () {
      final s = _staff('C2|CDEF GABc|cdef gabc|', header: 'M:4/4\n');
      expect(s.measures.map((m) => m.number), [0, 1, 2]);
      expect(s.measures.first.isImplicit, isTrue);
      final set = _staff(
        'CDEF GABc|[I:setbarnb 10]cdef gabc|',
        header: 'M:4/4\n',
      );
      expect(set.measures.map((m) => m.number), [1, 10]);
    });
  });

  group('robustness', () {
    test('format detection', () {
      expect(NotationParser.detectFormat('X:1\nK:C\nC|'), NotationFormat.abc);
      expect(
        NotationParser.detectFormat('%abc-2.1\nX:1\n'),
        NotationFormat.abc,
      );
      expect(NotationParser.detectFormat('T:t\nK:G\nGA|'), NotationFormat.abc);
      final staff = NotationParser.parseStaff('X:1\nK:C\nCDEF|');
      expect(_notes(staff), hasLength(4));
    });

    test('bad input throws FormatException only', () {
      final before = ImportGuard.unexpectedErrors;
      for (final bad in [
        '',
        '   ',
        'X:1\nK:C\n[[[[(((((',
        'X:1\nK:C\n${'(' * 100}a',
        'X:1\nM:0/0\nL:0/0\nK:Q\nZ99999999999|',
        'X:1\nK:C\nc'
                "'" *
            50,
        'X:1\nK:C\na99999999/99999999',
      ]) {
        try {
          AbcParser.parseTunes(bad);
        } on FormatException {
          // fine
        }
      }
      // ... and never through the last-resort guard.
      expect(ImportGuard.unexpectedErrors, before);
    });

    test('NotationConverter reads and writes .abc', () {
      expect(
        NotationFileFormat.fromExtension('tune.abc'),
        NotationFileFormat.abc,
      );
      const abc = 'X:1\nT:t\nL:1/8\nK:G\nGABc dedB|]\n';
      final bytes = NotationConverter.convert(
        abc.codeUnits,
        NotationFileFormat.abc,
        NotationFileFormat.musicXml,
      );
      final back = NotationConverter.read(bytes, NotationFileFormat.musicXml);
      expect(back.title, 't');
      final again = NotationConverter.write(back, NotationFileFormat.abc);
      expect(String.fromCharCodes(again), contains('GABc dedB'));
    });
  });
}
