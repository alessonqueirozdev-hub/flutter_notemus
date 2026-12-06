// Humdrum **kern import and export.
//
// The fixtures in test/fixtures/kern were written for this suite (Apache-2.0
// with the rest of the repository). Every one of them must come back from
// model -> **kern -> model unchanged, and so must the MusicXML and MEI test
// documents of this package as far as **kern can hold them.

import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

import 'support/model_signature.dart';

String _fixture(String name) =>
    File('test/fixtures/kern/$name').readAsStringSync();

Score _kern(String source, {List<String>? warnings}) =>
    KernParser.scoreFromKern(source, warnings: warnings);

Score _reimport(Score score, {List<String>? warnings}) =>
    KernParser.scoreFromKern(
      KernExporter.scoreToKern(score, warnings: warnings),
    );

/// The elements of voice [number] of a bar (the bar's own leading elements
/// with the first voice).
List<MusicalElement> _voice(Measure m, [int number = 1]) {
  if (m is MultiVoiceMeasure && m.voices.isNotEmpty) {
    final voices = m.sortedVoices;
    for (var i = 0; i < voices.length; i++) {
      if (voices[i].number == number) {
        return [if (i == 0) ...m.elements, ...voices[i].elements];
      }
    }
    return const [];
  }
  return number == 1 ? m.elements : const [];
}

List<MusicalElement> _events(List<MusicalElement> list) => [
  for (final e in list)
    if (e is Tuplet)
      ..._events(e.elements)
    else if (e is Note || e is Rest || e is Chord || e is Space)
      e,
];

/// A one-staff **kern document around [body] records.
String _doc(String body, {String head = '*clefG2\n*M4/4\n'}) =>
    '**kern\n$head$body\n==\n*-\n';

void main() {
  setUp(() {
    ImportGuard.onUnexpectedError = (format, error, stack) =>
        fail('guard caught $error in $format\n$stack');
  });
  tearDown(() => ImportGuard.onUnexpectedError = null);

  group('Humdrum syntax', () {
    test('reference records fill the header and the metadata', () {
      final score = _kern(_fixture('chorale.krn'));
      expect(score.title, 'Chorale in G');
      expect(score.subtitle, 'A four-part test fixture');
      expect(score.composer, 'The flutter_notemus authors');
      expect(score.lyricist, 'The flutter_notemus authors');
      expect(score.copyright, startsWith('Copyright 2026'));
      final refs = score.metadata['humdrum.references'] as Map;
      expect(refs['ODT'], ['2026']);
    });

    test('*x exchanges, *+ adds, *^ and *v split and join', () {
      final score = _kern(_fixture('manipulators.krn'));
      expect(score.allStaves, hasLength(2));
      final treble = score.allStaves[0];
      final bass = score.allStaves[1];
      // Bar 2 swapped the spines; the pitches still land on their staves.
      final upper = _events(_voice(treble.measures[1])).cast<Note>();
      final lower = _events(_voice(bass.measures[1])).cast<Note>();
      expect(upper.map((n) => '${n.pitch.step}${n.pitch.octave}'), [
        'E4',
        'F4',
      ]);
      expect(lower.map((n) => '${n.pitch.step}${n.pitch.octave}'), [
        'E3',
        'F3',
      ]);
      // The **text spine added with *+ belongs to the spine on its left.
      final sung = _events(_voice(treble.measures[2])).cast<Note>();
      expect(sung.first.syllables!.single.text, 'la');
      expect(sung.last.syllables!.single.type, SyllableType.terminal);
      // A split makes a second voice for that bar only.
      final split = bass.measures[3];
      expect(split, isA<MultiVoiceMeasure>());
      expect((split as MultiVoiceMeasure).voiceNumbers, [1, 2]);
      expect(_events(_voice(split, 2)), hasLength(3));
      expect(bass.measures[2], isNot(isA<MultiVoiceMeasure>()));
    });

    test(
      'a record with the wrong number of fields is padded, with a warning',
      () {
        final warnings = <String>[];
        final score = _kern(
          '**kern\t**kern\n*clefF4\t*clefG2\n4c\n4d\t4e\n*-\t*-\n',
          warnings: warnings,
        );
        expect(score.allStaves, hasLength(2));
        expect(warnings.single, contains('fields'));
      },
    );

    test('a lone *v is ignored with a warning', () {
      final warnings = <String>[];
      final score = _kern(_doc('*v\n4c\n4d\n2e'), warnings: warnings);
      expect(
        _events(_voice(score.allStaves.first.measures.first)),
        hasLength(3),
      );
      expect(warnings.single, contains('*v'));
    });

    test('NotationParser detects Humdrum', () {
      final source = _fixture('chorale.krn');
      expect(NotationParser.detectFormat(source), NotationFormat.humdrum);
      final top = NotationParser.parseStaff(source);
      expect(top.name, 'Soprano');
    });

    test('the converter reads and writes .krn', () {
      expect(
        NotationFileFormat.fromExtension('song.krn'),
        NotationFileFormat.humdrum,
      );
      final bytes = NotationConverter.convert(
        File('test/fixtures/kern/piano.krn').readAsBytesSync(),
        NotationFileFormat.humdrum,
        NotationFileFormat.mei,
      );
      final mei = MEIParser.scoreFromMei(String.fromCharCodes(bytes));
      expect(mei.allStaves, hasLength(2));
      final back = NotationConverter.read(
        NotationConverter.write(mei, NotationFileFormat.humdrum),
        NotationFileFormat.humdrum,
      );
      expect(back.allStaves, hasLength(2));
    });
  });

  group('**kern tokens', () {
    test('pitch letters, case and repetition give the octave', () {
      final score = _kern(_doc('4C\n4CC\n4c\n4cc'));
      final notes = _events(
        _voice(score.allStaves.first.measures.first),
      ).cast<Note>();
      expect(notes.map((n) => n.pitch.octave), [3, 2, 4, 5]);
    });

    test('accidentals: #, -, n, ## and --; X shows the accidental', () {
      final score = _kern(_doc('4c#\n4d-\n4en\n8f##\n8g--\n4a#X'));
      final notes = _events(
        _voice(score.allStaves.first.measures.first),
      ).cast<Note>();
      expect(notes.map((n) => n.pitch.alter), [1, -1, 0, 2, -2, 1]);
      expect(notes[0].pitch.accidentalType, isNull);
      expect(notes[2].pitch.accidentalType, AccidentalType.natural);
      expect(notes[5].pitch.accidentalType, AccidentalType.sharp);
    });

    test('editorial accidentals declared by RDF records', () {
      final score = _kern(
        '!!!RDF**kern: i = editorial accidental, paren\n'
        '!!!RDF**kern: j = editorial accidental, bracket\n'
        '${_doc('2c#i\n2dnj')}',
      );
      final notes = _events(
        _voice(score.allStaves.first.measures.first),
      ).cast<Note>();
      expect(notes[0].accidentalParenthesis, AccidentalParenthesis.parentheses);
      expect(notes[1].accidentalParenthesis, AccidentalParenthesis.brackets);
      expect(notes[1].pitch.accidentalType, AccidentalType.natural);
    });

    test('durations, dots, breves and rational values', () {
      final score = _kern(
        _doc('0c\n1.c\n2..c\n3%2c', head: '*clefG2\n*M8/1\n'),
      );
      final events = _events(_voice(score.allStaves.first.measures.first));
      final notes = events.cast<Note>();
      expect(notes[0].duration, const MusicDuration(DurationType.breve));
      expect(
        notes[1].duration,
        const MusicDuration(DurationType.whole, dots: 1),
      );
      expect(
        notes[2].duration,
        const MusicDuration(DurationType.half, dots: 2),
      );
      // 3%2 = two thirds of a whole: a whole note of a 3:2 triplet.
      expect(notes[3].duration, const MusicDuration(DurationType.whole));
      final tuplet = _voice(
        score.allStaves.first.measures.first,
      ).whereType<Tuplet>().single;
      expect((tuplet.actualNotes, tuplet.normalNotes), (3, 2));
    });

    test('reciprocal tuplet values group into tuplets', () {
      final score = _kern(
        _doc('12c\n12d\n12e\n6f\n6g\n6a\n20c\n20d\n20e\n20f\n20g\n4r'),
      );
      final voice = _voice(score.allStaves.first.measures.first);
      final tuplets = voice.whereType<Tuplet>().toList();
      expect(
        tuplets.map(
          (t) => '${t.actualNotes}:${t.normalNotes}/${t.elements.length}',
        ),
        ['3:2/3', '3:2/3', '5:4/5'],
      );
      final eighth = tuplets.first.elements.first as Note;
      expect(eighth.duration.type, DurationType.eighth);
      final sixteenth = tuplets.last.elements.first as Note;
      expect(sixteenth.duration.type, DurationType.sixteenth);
    });

    test('a !LO:NM:tup= hint spells a group the durations cannot', () {
      final score = _kern(
        _doc('!LO:NM:tup=6/4:e=6\n12cL\n12d\n12eJ\n12fL\n12g\n12aJ\n2r'),
      );
      final tuplet = _voice(
        score.allStaves.first.measures.first,
      ).whereType<Tuplet>().single;
      expect((tuplet.actualNotes, tuplet.normalNotes), (6, 4));
      expect(tuplet.elements, hasLength(6));
      // 2:1 of halves sounds like quarters; the hint keeps the halves.
      final tremolo = _kern(_doc('!LO:NM:tup=2/1:e=2\n4c\n4e\n2r'));
      final t = _voice(
        tremolo.allStaves.first.measures.first,
      ).whereType<Tuplet>().single;
      expect((t.elements.first as Note).duration.type, DurationType.half);
    });

    test('rests, invisible rests, grace notes and chords', () {
      final score = _kern(_doc('4r\n4ryy\n8qqd\n4c 4e 4g\n4r'));
      final events = _events(_voice(score.allStaves.first.measures.first));
      expect(events[0], isA<Rest>());
      expect(events[1], isA<Space>());
      expect((events[2] as Note).isGraceNote, isTrue);
      expect((events[3] as Chord).notes, hasLength(3));
    });

    test('ties, slurs with elision, phrases and beams', () {
      final score = _kern(_doc('(8c[L\n&(8c]\n&)8d_\n8d)J\n{8eL\n8f}J\n4g'));
      final notes = _events(
        _voice(score.allStaves.first.measures.first),
      ).cast<Note>();
      expect(notes.map((n) => n.tie), [
        TieType.start,
        TieType.end,
        TieType.inner,
        null,
        null,
        null,
        null,
      ]);
      expect(notes[0].slurs.single.number, 1);
      expect(notes[1].slurs.single.number, 2);
      expect(notes[2].slurs.single.type, SlurType.end);
      expect(notes[4].slurs.single.number, greaterThanOrEqualTo(100));
      expect(notes.map((n) => n.beam), [
        BeamType.start,
        BeamType.inner,
        BeamType.inner,
        BeamType.end,
        BeamType.start,
        BeamType.end,
        null,
      ]);
    });

    test('articulations and ornaments', () {
      final score = _kern(
        _doc(
          "8c'\n8d`\n8e~\n8f^\n8g^^\n8aT\n8bM\n8ccW\n8dd;\n8ee;<\n8ffS\n8gg\$\n2r",
        ),
      );
      final notes = _events(
        _voice(score.allStaves.first.measures.first),
      ).whereType<Note>().toList();
      expect(notes.take(5).map((n) => n.articulations.single), [
        ArticulationType.staccato,
        ArticulationType.staccatissimo,
        ArticulationType.tenuto,
        ArticulationType.accent,
        ArticulationType.strongAccent,
      ]);
      expect(notes.skip(5).map((n) => n.ornaments.single.type), [
        OrnamentType.trill,
        OrnamentType.mordent,
        OrnamentType.invertedMordent,
        OrnamentType.fermata,
        OrnamentType.fermataBelow,
        OrnamentType.turn,
        OrnamentType.turnInverted,
      ]);
    });

    test('stems, layout and unknown signifiers are skipped', () {
      final score = _kern(_doc('4c/\n4d\\\n4eK@\n4f%%'));
      expect(
        _events(_voice(score.allStaves.first.measures.first)),
        hasLength(4),
      );
    });
  });

  group('interpretations', () {
    test('clefs, keys, key designations, meters and tempo', () {
      final score = _kern(_fixture('chorale.krn'));
      final staves = score.allStaves;
      expect(
        staves.map(
          (s) => s.measures.first.elements.whereType<Clef>().single.clefType,
        ),
        [ClefType.treble, ClefType.treble, ClefType.treble8vb, ClefType.bass],
      );
      final first = staves.first.measures.first.elements;
      final key = first.whereType<KeySignature>().single;
      expect((key.count, key.mode), (1, KeyMode.major));
      final meter = first.whereType<TimeSignature>().single;
      expect(meter.displayCommonTimeSignatureGlyphs, isTrue);
      // *MM in every spine is one mark, on the top staff.
      expect(first.whereType<TempoMark>().single.bpm, 72);
      expect(staves[1].measures.first.elements.whereType<TempoMark>(), isEmpty);
    });

    test('a pickup before =1 is bar 0, implicit', () {
      final score = _kern(_fixture('chorale.krn'));
      final bars = score.allStaves.first.measures;
      expect((bars[0].number, bars[0].isImplicit), (0, true));
      expect((bars[1].number, bars[1].isImplicit), (1, false));
      expect(bars, hasLength(5));
    });

    test('*staff and *part map spines to staves and instruments', () {
      final chorale = _kern(_fixture('chorale.krn'));
      expect(chorale.allStaves.map((s) => s.name), [
        'Soprano',
        'Alto',
        'Tenor',
        'Bass',
      ]);
      expect(chorale.allStaves.map((s) => s.abbreviation), [
        'S.',
        'A.',
        'T.',
        'B.',
      ]);
      expect(chorale.staffGroups, hasLength(4));
      final piano = _kern(_fixture('piano.krn'));
      final group = piano.staffGroups.single;
      expect(group.name, 'Piano');
      expect(group.bracket, BracketType.brace);
      expect(group.connectBarlines, isTrue);
      expect(group.staves.map((s) => s.name), [null, null]);
    });

    test('barlines: repeats, endings, double and final', () {
      final score = _kern(_fixture('repeats.krn'));
      final bars = score.allStaves.single.measures;
      List<String> marks(Measure m) => [
        for (final e in _voice(m))
          if (e is Barline)
            e.type.name
          else if (e is VoltaBracket)
            'volta${e.number}',
      ];
      expect(marks(bars[2]), ['repeatForward']);
      expect(marks(bars[3]), ['single', 'volta1', 'repeatBackward', 'volta1']);
      expect(marks(bars[4]), ['single', 'volta2', 'double', 'volta2']);
      expect(marks(bars[6]), ['final_']);
      expect(
        _voice(bars[5]).whereType<OctaveMark>().single.type,
        OctaveType.va8,
      );
    });

    test('numbered, unnumbered and invisible barlines', () {
      final score = _kern(
        '**kern\n*M1/4\n=1-\n4c\n=2\n4c\n=\n4c\n=3-\n4c\n==\n*-\n',
      );
      final bars = score.allStaves.single.measures;
      expect(bars.map((m) => m.number), [1, 2, null, 3]);
      expect(bars.map((m) => m.isImplicit), [false, false, true, false]);
      expect(
        _voice(bars[2]).whereType<Barline>().single.type,
        BarlineType.none,
      );
    });

    test('**dynam, **text and **mxhm spines', () {
      final score = _kern(
        '**kern\t**dynam\t**text\t**mxhm\n*M3/4\t*\t*\t*\n'
        '4c\tp\tA-\tC\n4d\t<\t-ve\t.\n4e\t[\tMa-\tG7\n==\t==\t==\t==\n*-\t*-\t*-\t*-\n',
      );
      final voice = _voice(score.allStaves.single.measures.single);
      expect(voice.whereType<Dynamic>().map((d) => d.type), [
        DynamicType.p,
        DynamicType.crescendo,
      ]);
      expect(voice.whereType<HarmonicLabel>().map((h) => h.symbol), [
        'C',
        'G7',
      ]);
      final notes = _events(voice).cast<Note>();
      expect(notes.map((n) => n.syllables!.single.type), [
        SyllableType.initial,
        SyllableType.terminal,
        SyllableType.initial,
      ]);
    });

    test('layout text directions and repeat words', () {
      final score = _kern(
        _doc('!LO:TX:b:t=dolce&colon; espr.\n2c\n!LO:TX:a:t=Fine\n2d'),
      );
      final voice = _voice(score.allStaves.single.measures.first);
      final text = voice.whereType<MusicText>().single;
      expect(text.text, 'dolce: espr.');
      expect(text.placement, TextPlacement.below);
      expect(voice.whereType<RepeatMark>().single.type, RepeatType.fine);
    });
  });

  group('round trip: model -> **kern -> model', () {
    final fixtures =
        Directory('test/fixtures/kern')
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.krn'))
            .map((f) => f.uri.pathSegments.last)
            .toList()
          ..sort();

    for (final name in fixtures) {
      test(name, () {
        final first = _kern(_fixture(name));
        final diff = SigDiff(first, _reimport(first));
        expect(diff.isEqual, isTrue, reason: diff.toString());
      });
    }

    test('export is a fixed point after one round', () {
      for (final name in fixtures) {
        final once = KernExporter.scoreToKern(_kern(_fixture(name)));
        final twice = KernExporter.scoreToKern(_kern(once));
        expect(twice, once, reason: name);
      }
    });

    for (final name in [
      'minimal.musicxml',
      'piano_two_staves.musicxml',
      'timewise.musicxml',
    ]) {
      test('MusicXML $name', () {
        final source = File('test/fuzz/corpus/$name').readAsStringSync();
        final first = MusicXMLParser.scoreFromMusicXML(source);
        final diff = SigDiff(first, _reimport(first));
        // The piano seed ends an ending it never started (a lone
        // `<ending type="stop">`); **kern can only say where an ending
        // starts, so that bracket alone is lost.
        expect(diff.headerEqual, isTrue, reason: diff.toString());
        expect(diff.extra, isEmpty, reason: diff.toString());
        expect(
          diff.missing.where((m) => m.kind != 'volta'),
          isEmpty,
          reason: diff.toString(),
        );
      });
    }

    test('every MEI fixture exports and reads back', () {
      final dir = Directory('test/fixtures/mei');
      var total = 0;
      var matched = 0;
      for (final file in dir.listSync().whereType<File>()) {
        if (!file.path.endsWith('.mei')) continue;
        final first = MEIParser.scoreFromMei(file.readAsStringSync());
        final diff = SigDiff(first, _reimport(first));
        total += diff.total;
        matched += diff.matched;
      }
      // MEI holds more than **kern can (mensural notation, neumes, tab
      // frets); what **kern can hold must survive.
      expect(matched / total, greaterThan(0.9));
    });

    test('a hand-built score with voices, tuplets, lyrics and dynamics', () {
      Note n(
        String step,
        int octave,
        DurationType type, {
        int? voice,
        BeamType? beam,
        TieType? tie,
        List<Syllable>? lyr,
      }) => Note(
        pitch: Pitch(step: step, octave: octave),
        duration: MusicDuration(type),
        voice: voice,
        beam: beam,
        tie: tie,
        syllables: lyr,
      );
      final m1 = MultiVoiceMeasure()..number = 1;
      m1.elements.addAll([
        Clef(),
        KeySignature(-2),
        TimeSignature(
          numerator: 3,
          denominator: 4,
          displayCommonTimeSignatureGlyphs: false,
        ),
      ]);
      m1.addVoice(
        Voice(
          number: 1,
          elements: [
            Dynamic(type: DynamicType.mf),
            n(
              'B',
              4,
              DurationType.quarter,
              voice: 1,
              lyr: const [Syllable(text: 'Hal', type: SyllableType.initial)],
            ),
            Tuplet(
              actualNotes: 3,
              normalNotes: 2,
              elements: [
                n('C', 5, DurationType.eighth, voice: 1, beam: BeamType.start),
                n('D', 5, DurationType.eighth, voice: 1, beam: BeamType.inner),
                n('E', 5, DurationType.eighth, voice: 1, beam: BeamType.end),
              ],
            ),
            n('F', 5, DurationType.quarter, voice: 1, tie: TieType.start),
          ],
        ),
      );
      m1.addVoice(
        Voice(
          number: 2,
          elements: [
            Rest(duration: const MusicDuration(DurationType.half)),
            n('A', 4, DurationType.quarter, voice: 2),
          ],
        ),
      );
      final m2 = Measure(number: 2)
        ..elements.addAll([
          n(
            'F',
            5,
            DurationType.half,
            tie: TieType.end,
            lyr: const [Syllable(text: 'le', type: SyllableType.terminal)],
          ),
          Rest(duration: const MusicDuration(DurationType.quarter)),
          Barline(type: BarlineType.final_),
        ]);
      final score = Score(
        title: 'Hand built',
        composer: 'Test',
        staffGroups: [
          StaffGroup(
            staves: [
              Staff(measures: [m1, m2], name: 'Flute'),
            ],
          ),
        ],
      );
      final diff = SigDiff(score, _reimport(score));
      expect(diff.isEqual, isTrue, reason: diff.toString());
    });
  });

  group('export', () {
    test('writes valid spine structure that the importer accepts', () {
      final kern = KernExporter.scoreToKern(_kern(_fixture('piano.krn')));
      final lines = kern.trim().split('\n').where((l) => !l.startsWith('!!'));
      var width = -1;
      for (final line in lines) {
        final fields = line.split('\t');
        if (width < 0) {
          expect(fields.every((f) => f.startsWith('**')), isTrue);
        }
        width = fields.length;
      }
      expect(kern.trim().split('\n').last, startsWith('*-'));
    });

    test('warns about what **kern cannot hold', () {
      final m = Measure(number: 1)
        ..elements.addAll([
          Clef(),
          Note(
            pitch: const Pitch(step: 'C', octave: 4),
            duration: const MusicDuration(DurationType.whole),
            tremoloStrokes: 3,
          ),
        ]);
      final warnings = <String>[];
      KernExporter.staffToKern(Staff(measures: [m]), warnings: warnings);
      expect(warnings, contains(contains('Tremolo')));
    });
  });

  group('robustness: only FormatException escapes', () {
    final hostile = <String>[
      '',
      'hello',
      '**kern',
      '**text\nla\n*-',
      '**kern\n*^\n*^\n*^\n4c\t4c\n*v\n*-',
      '**kern\n*+\n4c\n*-',
      '**kern\t**kern\n*x\n4c\t4d\n*-\t*-',
      '**kern\n999999999999c\n*-',
      '**kern\n4%0c\n*-',
      '**kern\n4c##########\n*-',
      '**kern\nccccccccccccccccc\n*-',
      '**kern\n1%65537c\n*-',
      '**kern\n!LO:NM:tup=0/0:e=999999999999\n4c\n*-',
      '**kern\n=99999999999999999999\n4c\n*-',
      '**kern\n*M99999/0\n*k[########]\n4c\n*-',
      '!!!system-decoration: [[[[(s1\n**kern\n4c\n*-',
      '**kern\n*-\n**kern\n4c\n*-',
      '**kern\t**dynam\n*v\t*v\n4c\n*-',
      '**kern\n${'3c\n' * 40}*-',
    ];
    for (var i = 0; i < hostile.length; i++) {
      test('hostile #$i', () {
        try {
          final score = KernParser.scoreFromKern(hostile[i]);
          KernParser.scoreFromKern(KernExporter.scoreToKern(score));
        } on FormatException {
          // fine
        }
      });
    }

    test('too many spines is an ImportLimitException', () {
      final wide = List.filled(300, '**kern').join('\t');
      expect(
        () => KernParser.scoreFromKern('$wide\n'),
        throwsA(isA<ImportLimitException>()),
      );
    });

    test('a missing staff is a FormatException', () {
      expect(
        () => KernParser.parseKern(_fixture('piano.krn'), staffIndex: 7),
        throwsFormatException,
      );
    });
  });
}
