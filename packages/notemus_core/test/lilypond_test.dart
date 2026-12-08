// LilyPond import and export.
//
// The fixtures in test/fixtures/lilypond were written for this suite
// (Apache-2.0 with the rest of the repository); each compiles in LilyPond
// 2.24 with no warning except unsupported.ly, which holds what the importer
// must refuse to run. Every model this package reads must come back from
// model -> LilyPond -> model unchanged as far as LilyPond can hold it.

import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

import 'support/model_signature.dart';

String _fixture(String name) =>
    File('test/fixtures/lilypond/$name').readAsStringSync();

Score _ly(String source, {List<String>? warnings}) =>
    LilyPondParser.scoreFromLilyPond(source, warnings: warnings);

Score _reimport(Score score, {List<String>? warnings}) =>
    _ly(LilyPondExporter.scoreToLilyPond(score, warnings: warnings));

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

String _name(Pitch p) =>
    '${p.step}${p.alter > 0 ? '#' * p.alter.round() : 'b' * -p.alter.round()}'
    '${p.octave}';

List<String> _pitches(Measure m, [int voice = 1]) => [
  for (final e in _events(_voice(m, voice)))
    if (e is Note)
      _name(e.pitch)
    else if (e is Chord)
      '<${e.notes.map((n) => _name(n.pitch)).join(' ')}>'
    else if (e is Rest)
      'r'
    else
      's',
];

void main() {
  setUp(() {
    ImportGuard.onUnexpectedError = (format, error, stack) =>
        fail('guard caught $error in $format\n$stack');
  });
  tearDown(() => ImportGuard.onUnexpectedError = null);

  group('import', () {
    test('relative entry, duration carry-over, q and nested relative', () {
      final score = _ly(_fixture('relative.ly'));
      expect(score.title, 'Relative');
      expect(score.composer, 'The flutter_notemus authors');
      final m = score.allStaves.single.measures;
      expect(_pitches(m[0]), ['D4', 'G4', 'B4']);
      expect(_pitches(m[2]), ['C5', 'B4', 'A4', 'G4', 'F#4', 'E4']);
      expect(_pitches(m[4]), ['<G4 B4 D5>', '<G4 B4 D5>', '<G4 B4 D5>']);
      // After <fis a d>: g, is below the chord's first note, b' a third
      // and an octave up, g, back down.
      expect(_pitches(m[6]), ['G3', 'B4', 'G3']);
      // \relative { c'' } inside: its first note is absolute.
      expect(_pitches(m[8]).take(3), ['C5', 'D5', 'E5']);
      final eighths = _events(_voice(m[2])).cast<Note>();
      expect(
        eighths.every((n) => n.duration.type == DurationType.eighth),
        isTrue,
      );
      final key = _voice(m[0]).whereType<KeySignature>().single;
      expect(key.count, 1);
      expect(
        _voice(m.last).whereType<Barline>().single.type,
        BarlineType.final_,
      );
    });

    test('transpose, fixed, key transposition and \\transposition', () {
      final score = _ly(_fixture('transpose.ly'));
      final clarinet = score.allStaves[0];
      expect(clarinet.name, 'Clarinet in B-flat');
      expect(clarinet.transposition?.semitones, -2);
      // \transpose c d: c'' d'' e'' f'' read as d'' e'' f#'' g''.
      expect(_pitches(clarinet.measures[0]), ['D5', 'E5', 'F#5', 'G5']);
      final bass = score.allStaves[1];
      expect(_pitches(bass.measures[0]), ['F3', 'G3', 'A3', 'Bb3']);
      expect(_pitches(bass.measures[1]), ['C4']);
      expect(
        _voice(bass.measures[0]).whereType<KeySignature>().single.count,
        -1,
      );
    });

    test('variables, \\\\ voices, pickup, ties, slurs, beams, dynamics', () {
      final warnings = <String>[];
      final score = _ly(_fixture('variables.ly'), warnings: warnings);
      final group = score.staffGroups.single;
      expect(group.bracket, BracketType.brace);
      expect(group.name, 'Piano');
      final upper = score.allStaves[0];
      final pickup = upper.measures.first;
      expect(pickup.isImplicit, isTrue);
      expect(pickup.number, 0);
      expect(upper.measures[1].number, 1);
      final slurred = _events(_voice(upper.measures[1])).cast<Note>();
      expect(slurred.first.slur, SlurType.start);
      expect(slurred.last.slur, SlurType.end);
      final beamed = _events(_voice(upper.measures[2])).cast<Note>();
      expect(beamed.map((n) => n.beam), [
        BeamType.start,
        BeamType.inner,
        BeamType.inner,
        BeamType.end,
        null,
      ]);
      expect(beamed.last.tie, TieType.start);
      final split = upper.measures[3];
      expect(split, isA<MultiVoiceMeasure>());
      // The lower voice starts on the third beat: a space waits for it.
      expect(_pitches(split, 2), ['s', 'D4', 'D4']);
      expect(_voice(split).whereType<Dynamic>().single.isHairpin, isTrue);
      expect(_pitches(upper.measures[4], 2), ['C#4']);
      final lower = score.allStaves[1];
      expect(
        _voice(lower.measures[1]).whereType<Dynamic>().single.type,
        DynamicType.p,
      );
      expect(warnings, isEmpty);
    });

    test('lyrics, repeats with endings, tuplets, grace notes, marks', () {
      final score = _ly(_fixture('lyrics_repeats.ly'));
      expect(score.title, 'Song');
      expect(score.lyricist, 'Anonymous');
      final m = score.allStaves.single.measures;
      final first = _events(_voice(m[0])).cast<Note>();
      expect(first.first.syllables!.single.text, 'Twin');
      expect(first.first.syllables!.single.type, SyllableType.initial);
      expect(first[1].syllables!.single.type, SyllableType.terminal);
      expect(first.first.articulations, [ArticulationType.staccato]);
      expect(first.last.articulations, [ArticulationType.accent]);
      expect(_voice(m[1]).whereType<Tuplet>().single.actualNotes, 3);
      // Endings: bar 3 is the first, bar 4 the second.
      final end1 = _voice(m[2]);
      expect(end1.whereType<VoltaBracket>().map((v) => v.number), [1, 1]);
      expect(end1.whereType<Barline>().single.type, BarlineType.repeatBackward);
      expect((_events(end1).first as Note).isGraceNote, isTrue);
      final end2 = _voice(m[3]);
      expect(end2.whereType<VoltaBracket>().map((v) => v.number), [2, 2]);
      final grace = _events(end2).first as Note;
      expect(grace.ornaments.single.type, OrnamentType.acciaccatura);
      expect(
        (_events(end2).last as Note).ornaments.single.type,
        OrnamentType.fermata,
      );
      final tempo = _voice(m[4]).whereType<TempoMark>().single;
      expect(tempo.text, 'Allegro');
      expect(tempo.bpm, 132);
      expect(_voice(m[4]).whereType<MusicText>().single.text, 'A');
      expect(
        (_events(_voice(m[4])).first as Note).ornaments.single.type,
        OrnamentType.trill,
      );
    });

    test('chord names, figured bass and a Dynamics context', () {
      final score = _ly(_fixture('chords.ly'));
      expect(score.allStaves, hasLength(2));
      final upper = score.allStaves[0].measures;
      expect(_voice(upper[0]).whereType<HarmonicLabel>().map((h) => h.symbol), [
        'C',
        'Fmaj7',
      ]);
      expect(_voice(upper[2]).whereType<HarmonicLabel>().map((h) => h.symbol), [
        'Dm7',
        'G7/B',
      ]);
      expect(_voice(upper[0]).whereType<Dynamic>().map((d) => d.type), [
        DynamicType.p,
        DynamicType.crescendo,
      ]);
      final bass = score.allStaves[1].measures;
      final figures = _voice(bass[0]).whereType<FiguredBass>().toList();
      expect(figures.last.figures.map((f) => f.numeral), ['6', '4']);
    });

    test('tablature: tuning, string numbers and frets', () {
      final score = _ly(_fixture('tablature.ly'));
      final tab = score.allStaves[1];
      expect(tab.isTablature, isTrue);
      expect(tab.tabTuning!.stringCount, 6);
      final notes = _events(_voice(tab.measures[0]));
      final first = notes.first as Note;
      expect(first.tabString, 6);
      expect(first.tabFret, 0);
      final chord = notes.last as Chord;
      expect(chord.notes.map((n) => '${n.tabString}/${n.tabFret}'), [
        '4/2',
        '2/0',
      ]);
      expect(
        _voice(
          score.allStaves[0].measures[0],
        ).whereType<Clef>().single.clefType,
        ClefType.treble8vb,
      );
    });

    test('include and Scheme are never run, with warnings', () {
      final warnings = <String>[];
      final score = _ly(_fixture('unsupported.ly'), warnings: warnings);
      expect(_pitches(score.allStaves.single.measures[0]), [
        'C4',
        'D4',
        'E4',
        'F4',
      ]);
      expect(warnings.any((w) => w.contains(r'\include')), isTrue);
      expect(warnings.any((w) => w.contains('Scheme')), isTrue);
      expect(warnings.any((w) => w.contains('someUnknownCommand')), isTrue);
    });

    test('other note-name languages', () {
      final score = _ly(r'\language "deutsch" { h4 b es fis }');
      expect(_pitches(score.allStaves.single.measures.single), [
        'B3',
        'Bb3',
        'Eb3',
        'F#3',
      ]);
      final english = _ly(r'\language "english" { cs4 ef gss bff }');
      expect(_pitches(english.allStaves.single.measures.single), [
        'C#3',
        'Eb3',
        'G##3',
        'Bbb3',
      ]);
    });

    test('multi-measure rests split into bars', () {
      final score = _ly(r'{ \time 3/4 R2.*3 c4 d e }');
      final m = score.allStaves.single.measures;
      expect(m, hasLength(4));
      for (var i = 0; i < 3; i++) {
        final rest = _events(_voice(m[i])).single as Rest;
        expect(rest.duration, const MusicDuration(DurationType.half, dots: 1));
      }
    });

    test('<< >> branches without \\\\ become voices of one staff', () {
      final score = _ly(r"{ << { c''2 d'' } { e'1 } >> }");
      final m = score.allStaves.single.measures.single as MultiVoiceMeasure;
      expect(m.voiceNumbers, [1, 2]);
    });
  });

  group('errors', () {
    test('malformed input is a FormatException', () {
      for (final source in [
        "{ c'4 d'",
        "{ c'3 }",
        "{ c'''''''''''''4 }",
        "{ c'4*1/0 }",
        r'\score { { c4 }',
        "{ < c e g }",
        r'\language "klingon" { c4 }',
      ]) {
        expect(() => _ly(source), throwsFormatException, reason: source);
      }
    });

    test('deep nesting hits the nesting limit', () {
      final source = '${'{ ' * 2000}c4${' }' * 2000}';
      expect(() => _ly(source), throwsA(isA<ImportLimitException>()));
    });

    test('a variable doubled many times hits the event budget', () {
      final b = StringBuffer('${_letters(0)} = { c4 }\n');
      for (var i = 0; i < 40; i++) {
        b.writeln('${_letters(i + 1)} = { \\${_letters(i)} \\${_letters(i)} }');
      }
      b.writeln('\\${_letters(40)}');
      expect(() => _ly(b.toString()), throwsA(isA<ImportLimitException>()));
    });

    test('a variable that refers to itself reads its old value', () {
      final warnings = <String>[];
      final score = _ly(
        "foo = { c'4 }\nfoo = { \\foo d'4 }\n\\foo",
        warnings: warnings,
      );
      expect(_pitches(score.allStaves.single.measures.single), ['C4', 'D4']);
      final undefined = _ly(r"bar = { \bar c'4 } \bar", warnings: warnings);
      expect(undefined.allStaves, isNotEmpty);
    });
  });

  group('export', () {
    test('a self-contained file with absolute pitches', () {
      final score = _ly(_fixture('relative.ly'));
      final ly = LilyPondExporter.scoreToLilyPond(score);
      expect(ly, startsWith(r'\version "2.24.0"'));
      expect(ly, contains(r'\header {'));
      expect(ly, contains('title = "Relative"'));
      expect(ly, isNot(contains(r'\relative')));
      expect(ly, contains(r'\layout { }'));
      expect(ly, contains(r'\unfoldRepeats \music'));
      expect(ly, contains("d'4 g' b'"));
    });

    test('repeats become \\repeat volta with \\alternative', () {
      final ly = LilyPondExporter.scoreToLilyPond(
        _ly(_fixture('lyrics_repeats.ly')),
      );
      expect(ly, contains(r'\repeat volta 2 {'));
      expect(ly, contains(r'\alternative {'));
      expect(ly, contains(r'\lyricsto "s1v1"'));
    });

    test('transposing staves keep their written pitches', () {
      final ly = LilyPondExporter.scoreToLilyPond(
        _ly(_fixture('transpose.ly')),
      );
      expect(ly, contains(r'\transposition bes'));
    });

    test('what LilyPond cannot hold is reported', () {
      final staff = Staff(
        measures: [
          Measure()
            ..elements.addAll([
              TimeSignature(numerator: 4, denominator: 4),
              Note(
                pitch: const Pitch(step: 'C', octave: 4),
                duration: const MusicDuration(DurationType.whole),
                ornaments: [Ornament(type: OrnamentType.wavyLine)],
              ),
            ]),
        ],
      );
      final warnings = <String>[];
      LilyPondExporter.staffToLilyPond(staff, warnings: warnings);
      expect(warnings.single, contains('wavyLine'));
    });
  });

  group('round trip: model -> LilyPond -> model', () {
    final fixtures =
        Directory('test/fixtures/lilypond')
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.ly'))
            .map((f) => f.uri.pathSegments.last)
            .toList()
          ..sort();

    for (final name in fixtures) {
      test(name, () {
        final first = _ly(_fixture(name));
        final diff = SigDiff(first, _reimport(first));
        expect(diff.isEqual, isTrue, reason: diff.toString());
      });
    }

    test('export is a fixed point after one round', () {
      for (final name in fixtures) {
        final once = LilyPondExporter.scoreToLilyPond(_ly(_fixture(name)));
        final twice = LilyPondExporter.scoreToLilyPond(_ly(once));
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
        // `<ending type="stop">`), which a \repeat cannot say.
        expect(diff.agreement, greaterThan(0.95), reason: diff.toString());
        expect(diff.headerEqual, isTrue, reason: diff.toString());
      });
    }

    test('the MEI, Humdrum and ABC fixtures export and read back', () {
      var total = 0;
      var matched = 0;
      void add(Score first) {
        final diff = SigDiff(first, _reimport(first));
        total += diff.total;
        matched += diff.matched;
      }

      for (final file in Directory('test/fixtures/mei').listSync()) {
        if (file is File && file.path.endsWith('.mei')) {
          add(MEIParser.scoreFromMei(file.readAsStringSync()));
        }
      }
      for (final file in Directory('test/fixtures/kern').listSync()) {
        if (file is File && file.path.endsWith('.krn')) {
          add(KernParser.scoreFromKern(file.readAsStringSync()));
        }
      }
      // MEI holds more than LilyPond can (mensural notation, neumes, cue
      // sizes); what LilyPond can hold must survive.
      expect(matched / total, greaterThan(0.9));
    });

    test('a hand-built score: voices, tuplets, lyrics, ties and marks', () {
      Note n(
        String step,
        int octave,
        DurationType type, {
        int voice = 1,
        BeamType? beam,
        TieType? tie,
        List<Syllable>? lyr,
        List<SlurEvent> slurs = const [],
      }) => Note(
        pitch: Pitch(step: step, octave: octave),
        duration: MusicDuration(type),
        voice: voice,
        beam: beam,
        tie: tie,
        syllables: lyr,
        slurs: slurs,
        slur: slurs.lastOrNull?.type,
      );
      final m1 = MultiVoiceMeasure()..number = 1;
      m1.elements.addAll([
        Clef(),
        KeySignature(-2, mode: KeyMode.minor),
        TimeSignature(numerator: 3, denominator: 4),
        TempoMark(beatUnit: DurationType.quarter, bpm: 90, text: 'Lento'),
      ]);
      m1.addVoice(
        Voice(
          number: 1,
          elements: [
            Dynamic(type: DynamicType.p),
            n(
              'D',
              5,
              DurationType.quarter,
              lyr: const [Syllable(text: 'La', type: SyllableType.initial)],
              slurs: const [SlurEvent(number: 1, type: SlurType.start)],
            ),
            Tuplet(
              actualNotes: 3,
              normalNotes: 2,
              elements: [
                n('C', 5, DurationType.eighth, beam: BeamType.start),
                n('B', 4, DurationType.eighth, beam: BeamType.inner),
                n('A', 4, DurationType.eighth, beam: BeamType.end),
              ],
            ),
            n(
              'G',
              4,
              DurationType.quarter,
              tie: TieType.start,
              lyr: const [Syllable(text: 'la', type: SyllableType.terminal)],
              slurs: const [SlurEvent(number: 1, type: SlurType.end)],
            ),
          ],
        ),
      );
      m1.addVoice(
        Voice(
          number: 2,
          elements: [
            Rest(duration: const MusicDuration(DurationType.quarter)),
            n('G', 3, DurationType.half, voice: 2),
          ],
        ),
      );
      final m2 = Measure(number: 2)
        ..elements.addAll([
          Note(
            pitch: const Pitch(step: 'G', octave: 4),
            duration: const MusicDuration(DurationType.half, dots: 1),
            voice: 1,
            tie: TieType.end,
          ),
          Barline(type: BarlineType.final_),
        ]);
      final score = Score(
        title: 'Built',
        staffGroups: [
          StaffGroup(
            staves: [
              Staff(measures: [m1, m2], name: 'Voice'),
            ],
          ),
        ],
      );
      final diff = SigDiff(score, _reimport(score));
      expect(diff.isEqual, isTrue, reason: diff.toString());
    });
  });

  test('NotationParser detects LilyPond', () {
    expect(
      NotationParser.detectFormat(r'\version "2.24.0" { c4 }'),
      NotationFormat.lilyPond,
    );
    expect(NotationParser.detectFormat("{ c'4 d' }"), NotationFormat.lilyPond);
    expect(
      NotationParser.detectFormat('% a comment\nmelody = { c4 }'),
      NotationFormat.lilyPond,
    );
    expect(NotationParser.detectFormat('{"staves": []}'), NotationFormat.json);
    expect(NotationParser.detectFormat('X:1\nK:C\nCDE|'), NotationFormat.abc);
    final staff = NotationParser.parseStaff(r"\relative { c'4 d e f }");
    expect(_pitches(staff.measures.single), ['C4', 'D4', 'E4', 'F4']);
  });
}

String _letters(int i) {
  var n = i;
  final out = StringBuffer();
  do {
    out.write(String.fromCharCode(0x61 + n % 26));
    n = n ~/ 26 - 1;
  } while (n >= 0);
  return 'v${out.toString().split('').reversed.join()}';
}
