// The binary Guitar Pro 3/4/5 importer: real files (alphaTab's MPL-2.0
// feature files, see test/fixtures/guitarpro/alphatab/README.md), files built
// byte by byte for the cases those do not cover, and damaged files.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

import '../support/model_signature.dart';
import 'support/gp_binary_builder.dart';

const _fixtures = 'test/fixtures/guitarpro/alphatab';

Uint8List _file(String path) => File('$_fixtures/$path').readAsBytesSync();

Score _read(String path, {bool withNotation = false, List<String>? w}) =>
    GuitarProParser.scoreFromBytes(
      _file(path),
      withNotation: withNotation,
      warnings: w,
    );

/// Every note of [staff] in order, chord tones and tuplet members included.
List<Note> _notes(Staff staff) {
  final out = <Note>[];
  void walk(Iterable<MusicalElement> elements) {
    for (final e in elements) {
      if (e is Note) out.add(e);
      if (e is Chord) out.addAll(e.notes);
      if (e is Tuplet) walk(e.elements);
    }
  }

  for (final m in staff.measures) {
    walk(m.allElements);
  }
  return out;
}

List<T> _all<T>(Staff staff) {
  final out = <T>[];
  void walk(Iterable<MusicalElement> elements) {
    for (final e in elements) {
      if (e is T) out.add(e as T);
      if (e is Tuplet) walk(e.elements);
    }
  }

  for (final m in staff.measures) {
    walk(m.allElements);
  }
  return out;
}

void main() {
  late int unexpectedBefore;
  setUp(() => unexpectedBefore = ImportGuard.unexpectedErrors);
  tearDown(
    () => expect(
      ImportGuard.unexpectedErrors,
      unexpectedBefore,
      reason: 'the last-resort guard caught an internal error',
    ),
  );

  group('real files', () {
    final files = <File>[
      for (final v in ['gp3', 'gp4', 'gp5'])
        ...Directory('$_fixtures/$v').listSync().whereType<File>(),
    ]..sort((a, b) => a.path.compareTo(b.path));

    test('there are fixtures of every version', () {
      for (final v in ['gp3', 'gp4', 'gp5']) {
        expect(files.where((f) => f.path.endsWith('.$v')), isNotEmpty);
      }
    });

    for (final file in files) {
      final name = file.path.substring(_fixtures.length + 1);
      test('$name imports, aligned to the last byte, and plays', () {
        final warnings = <String>[];
        final bytes = file.readAsBytesSync();
        final score = GuitarProParser.scoreFromBytes(bytes, warnings: warnings);
        expect(score.allStaves, isNotEmpty);
        // A misread record shifts everything after it; the reader would end
        // anywhere but at the end of the file. GP3 files carry 4 padding
        // bytes.
        expect(
          warnings.where((w) => !w.contains('4 trailing byte(s)')),
          isEmpty,
        );
        final ext = name.split('.').last;
        expect(GuitarProParser.detectFormat(bytes)?.name, ext);
        for (final staff in score.allStaves) {
          expect(staff.measures, isNotEmpty);
          if (staff.isTablature) {
            for (final n in _notes(staff)) {
              expect(n.tabString, inInclusiveRange(1, staff.tabStringCount));
              final open = staff.effectiveTabTuning.stringNumbered(
                n.tabString!,
              );
              expect(
                n.pitch.midiNumber,
                open!.midiNumber + staff.capo + n.tabFret!,
                reason: 'pitch is the open string + capo + fret',
              );
            }
          }
        }
        expect(MidiMapper.fromScore(score).tracks, isNotEmpty);
      });
    }

    test('header: title, artist, words and music, lyrics', () {
      final score = _read('gp5/score-info.gp5');
      expect(score.title, 'Title');
      expect(score.subtitle, 'Subtitle');
      expect(score.composer, 'Music');
      expect(score.lyricist, 'Words');
      expect(score.metadata['artist'], 'Artist');
      expect(score.metadata['album'], 'Album');
      expect(score.metadata['guitarProVersion'], contains('5.'));
      // GP3/GP4 have a single author field, read as the composer.
      expect(_read('gp4/score-info.gp4').composer, 'Music');
      expect(_read('gp3/score-info.gp3').composer, 'Music');
    });

    test('tracks: name, tuning, string count', () {
      final score = _read('gp5/bass-tuning.gp5');
      final staves = score.allStaves;
      expect(staves.map((s) => s.name), [
        'Bass Program - Standard Tuning',
        'Bass 6 String',
        'Bass 4 Strings',
        'Lowest String Below B4',
      ]);
      expect(staves[0].tabTuning, TabTuning.guitarStandard);
      expect(staves[2].tabTuning, TabTuning.bassStandard);
      expect(staves[2].lineCount, 4);
      expect(staves[1].tabTuning!.strings.last.midiNumber, 23); // B0
      expect(staves[3].tabTuning!.strings.last.pitch.alter, -1); // Bb1
      for (final s in staves) {
        expect(s.isTablature, isTrue);
        expect(
          s.measures.first.elements.whereType<Clef>().single.clefType,
          s.tabStringCount <= 4 ? ClefType.tab4 : ClefType.tab6,
        );
      }
    });

    test('key signatures: every key, major and minor', () {
      final staff = _read('gp5/key-signatures.gp5').allStaves.single;
      final keys = _all<KeySignature>(staff);
      expect(keys.map((k) => k.count).toList(), [
        0, -1, -2, -3, -4, -5, -6, -7, 0, 1, 2, 3, 4, 5, 6, 7, //
        0, -1, -2, -3, -4, -5, -6, -7, 0, 1, 2, 3, 4, 5, 6, 7, 0,
      ]);
      expect(keys.first.mode, KeyMode.major);
      expect(keys.last.mode, KeyMode.minor);
    });

    test('time signatures change where the file changes them', () {
      final staff = _read('gp5/time-signatures.gp5').allStaves.single;
      expect(
        _all<TimeSignature>(
          staff,
        ).map((t) => '${t.numerator}/${t.denominator}'),
        ['4/4', '3/4', '2/4', '1/4', '20/32'],
      );
    });

    test('repeats and alternate endings', () {
      final staff = _read(
        'gp5/repeat-close-alternate-endings.gp5',
      ).allStaves.single;
      final m = staff.measures;
      expect(
        m[0].elements.whereType<Barline>().single.type,
        BarlineType.repeatForward,
      );
      expect(m[1].elements.whereType<VoltaBracket>().single.label, '1, 3.');
      expect(m[2].elements.whereType<VoltaBracket>().single.label, '2.');
      final close = m[3].elements.whereType<Barline>().single;
      expect(close.type, BarlineType.repeatBackward);
      expect(close.repeatTimes, 4);
    });

    test('directions become repeat marks', () {
      final staff = _read('gp5/directions.gp5').allStaves.single;
      final marks = _all<RepeatMark>(staff);
      expect(marks.map((r) => r.type), contains(RepeatType.segno));
      expect(marks.map((r) => r.type), contains(RepeatType.coda));
      expect(marks.map((r) => r.type), contains(RepeatType.daCapoAlFine));
      expect(marks.map((r) => r.label), contains('DaSegnoSegno'));
      expect(marks, hasLength(19));
    });

    test('tempo, and a tempo change from a mix table', () {
      final staff = _read('gp5/effects.gp5').allStaves.single;
      final tempos = _all<TempoMark>(staff);
      expect(tempos.first.bpm, 120);
      expect(tempos.first.text, 'Moderate');
      expect(tempos.length, greaterThan(1));
    });

    test('bends: amount, release, large bends', () {
      final bends = [
        for (final n in _notes(_read('gp5/bends.gp5').allStaves.single))
          n.tabTechniques!.bend!,
      ];
      expect(bends, [
        const TabBend(semitones: 2),
        const TabBend(semitones: 2, release: true),
        const TabBend(semitones: 6, release: true),
      ]);
      // GP3 and GP4 store the same curves.
      expect([
        for (final n in _notes(_read('gp4/bends.gp4').allStaves.single))
          n.tabTechniques!.bend,
      ], bends);
    });

    test('hammer-ons resolve against the next note on the string', () {
      final notes = _notes(_read('gp5/hammer.gp5').allStaves.single);
      final legato = notes.where((n) => n.tabTechniques?.legato != null);
      expect(legato, isNotEmpty);
      expect(
        legato.every((n) => n.tabTechniques!.legato == TabLegato.hammerOn),
        isTrue,
      );
    });

    test('slides of every kind', () {
      final slides = {
        for (final n in _notes(_read('gp5/slides.gp5').allStaves.single))
          if (n.tabTechniques?.slide != null) n.tabTechniques!.slide!,
      };
      expect(slides, containsAll(TabSlide.values));
    });

    test('harmonics, dead and ghost notes, vibrato', () {
      final harmonics = {
        for (final n in _notes(_read('gp5/harmonics.gp5').allStaves.single))
          if (n.tabTechniques?.harmonic != null) n.tabTechniques!.harmonic!,
      };
      expect(harmonics, containsAll(TabHarmonic.values));
      expect(
        _notes(
          _read('gp5/dead.gp5').allStaves.single,
        ).every((n) => n.tabTechniques!.deadNote),
        isTrue,
      );
      expect(
        _notes(
          _read('gp5/vibrato.gp5').allStaves.single,
        ).where((n) => n.tabTechniques?.vibrato ?? false),
        isNotEmpty,
      );
      final effects = _notes(_read('gp5/effects.gp5').allStaves.single);
      expect(
        effects.where((n) => n.tabTechniques?.ghostNote ?? false),
        isNotEmpty,
      );
      expect(
        effects.where((n) => n.tabTechniques?.letRing ?? false),
        isNotEmpty,
      );
    });

    test('palm mute, tap, slap and pop', () {
      final t = [
        for (final n in _notes(_read('gp5/other-effects.gp5').allStaves.single))
          n.tabTechniques,
      ];
      expect(t.where((x) => x?.palmMute ?? false), isNotEmpty);
      expect(t.where((x) => x?.tap ?? false), isNotEmpty);
      expect(t.where((x) => x?.slap ?? false), isNotEmpty);
      expect(t.where((x) => x?.pop ?? false), isNotEmpty);
    });

    test('trill and tremolo picking', () {
      final notes = _notes(_read('gp5/trills.gp5').allStaves.single);
      expect(notes.first.ornaments.single.type, OrnamentType.trill);
      expect(notes.skip(1).map((n) => n.tremoloStrokes), [3, 2, 1]);
    });

    test('accents, staccato, dynamics and pick strokes', () {
      final notes = _notes(_read('gp5/accentuations.gp5').allStaves.single);
      final arts = notes.expand((n) => n.articulations).toSet();
      expect(
        arts,
        containsAll([ArticulationType.accent, ArticulationType.strongAccent]),
      );
      final dynamics = _all<Dynamic>(
        _read('gp4/accentuations.gp4').allStaves.single,
      );
      expect(dynamics, isNotEmpty);
      final strokes = _notes(
        _read('gp5/strokes.gp5').allStaves.single,
      ).expand((n) => n.articulations).toSet();
      expect(
        strokes,
        containsAll([ArticulationType.upBow, ArticulationType.downBow]),
      );
    });

    test('grace notes come before their note, on its string', () {
      final staff = _read('gp5/grace.gp5').allStaves.single;
      final notes = _notes(staff);
      expect(notes.map((n) => n.isGraceNote), [true, false, true, false]);
      expect(notes[0].tabString, notes[1].tabString);
      expect(notes.map((n) => n.duration.type).toList()..removeAt(3), [
        DurationType.thirtySecond,
        DurationType.quarter,
        DurationType.sixteenth,
      ]);
      // The second grace note slides into its note.
      expect(notes[0].tabTechniques?.slide, isNull);
      expect(notes[2].tabTechniques?.slide, TabSlide.legato);
      // GP3 and GP4 store the same grace notes.
      for (final other in ['gp3/grace.gp3', 'gp4/grace.gp4']) {
        expect(SigDiff(_read(other), _read('gp4/grace.gp4')).isEqual, isTrue);
      }
      // A grace note takes no time in its bar: two quarters, half a bar.
      expect(staff.measures.first.currentMusicalValue, 0.5);
    });

    test('tuplets group their beats', () {
      final staff = _read('gp5/tuplets.gp5').allStaves.single;
      final tuplets = _all<Tuplet>(staff);
      expect(tuplets.map((t) => '${t.actualNotes}:${t.normalNotes}'), [
        '3:2',
        '5:4',
      ]);
      expect(tuplets.map((t) => t.elements.length), [3, 5]);
    });

    test('chord diagrams: name and frets', () {
      final staff = _read('gp5/chords.gp5').allStaves.single;
      final chords = _all<MusicText>(
        staff,
      ).where((t) => t.type == TextType.chord).toList();
      expect(chords.map((c) => c.text).take(4), ['C', 'Cm', 'C', 'Cm']);
      final shape = chords.first.chordShape;
      expect(shape, isNotNull);
      expect(shape!.frets, hasLength(6));
    });

    test('percussion tracks become percussion staves', () {
      final staff = _read('gp5/percussion-all.gp5').allStaves.single;
      expect(staff.isTablature, isFalse);
      expect(
        staff.measures.first.elements.whereType<Clef>().single.clefType,
        ClefType.percussion,
      );
      expect(_notes(staff).every((n) => n.tabFret == null), isTrue);
    });

    test('ties carry the fret of the note they continue', () {
      final notes = _notes(_read('gp5/beat-text-lyrics.gp5').allStaves.single);
      final ends = notes.where((n) => n.tie == TieType.end).toList();
      expect(ends, isNotEmpty);
      for (final end in ends) {
        final i = notes.indexOf(end);
        expect(notes[i - 1].tie, anyOf(TieType.start, TieType.inner));
        expect(end.tabFret, notes[i - 1].tabFret);
        expect(end.pitch.midiNumber, notes[i - 1].pitch.midiNumber);
      }
    });

    test('the same song saved by GP3, GP4 and GP5 reads the same', () {
      // alphaTab saved each feature file from each version. Features a
      // version lacks (GP3 has no accent kinds, GP5 adds a tempo name) are
      // left out; these files use none of them.
      for (final name in ['dead', 'grace', 'notes', 'time-signatures']) {
        final gp3 = _read('gp3/$name.gp3');
        final gp4 = _read('gp4/$name.gp4');
        expect(SigDiff(gp3, gp4).isEqual, isTrue, reason: '$name 3 vs 4');
      }
      for (final name in ['harmonics', 'vibrato', 'trills', 'hammer']) {
        final gp4 = _read('gp4/$name.gp4');
        final gp5 = _read('gp5/$name.gp5');
        final diff = SigDiff(gp4, gp5);
        // GP5 names the starting tempo ("Moderate"), GP4 cannot.
        expect(
          diff.missing.every((i) => i.token.startsWith('tempo')),
          isTrue,
          reason: '$name 4 vs 5\n$diff',
        );
        expect(
          diff.extra.every((i) => i.token.startsWith('tempo')),
          isTrue,
          reason: '$name 4 vs 5\n$diff',
        );
      }
    });

    test('withNotation: a notation staff and its linked tab staff', () {
      final score = _read('gp5/hammer.gp5', withNotation: true);
      final group = score.staffGroups.single;
      expect(group.staves, hasLength(2));
      final notation = group.staves[0];
      final tab = group.staves[1];
      expect(notation.isTablature, isFalse);
      expect(
        notation.measures.first.elements.whereType<Clef>().single.clefType,
        ClefType.treble8vb,
      );
      expect(tab.isTablature, isTrue);
      expect(tab.tabTuning, TabTuning.guitarStandard);
      // The tab staff draws the very same note objects.
      expect(identical(_notes(notation).first, _notes(tab).first), isTrue);
    });
  });

  group('built files', () {
    Score build(Uint8List bytes, [List<String>? w]) =>
        GuitarProParser.scoreFromBytes(bytes, warnings: w);

    for (final major in [3, 4, 5]) {
      test('GP$major: header, tempo, key and a quarter-note bar', () {
        final score = build(gpbSimple(major, title: 'Built'));
        expect(score.title, 'Built');
        final staff = score.allStaves.single;
        final notes = _notes(staff);
        expect(notes.map((n) => n.tabFret), [0, 1, 2, 3]);
        expect(notes.map((n) => n.pitch.midiNumber), [64, 65, 66, 67]);
        expect(_all<TempoMark>(staff).single.bpm, 120);
        expect(staff.measures.single.isValidlyFilled, isTrue);
      });

      test('GP$major: ties across a barline', () {
        final score = build(
          gpbSimple(
            major,
            bars: [
              [
                GpbBeat(duration: -2, notes: [GpbNote(3, 5)]),
              ],
              [
                GpbBeat(duration: -1, notes: [GpbNote(3, 0, tie: true)]),
                GpbBeat(duration: -1, rest: true),
              ],
            ],
          ),
        );
        final notes = _notes(score.allStaves.single);
        expect(notes.map((n) => n.tie), [TieType.start, TieType.end]);
        expect(notes[1].tabFret, 5, reason: 'a tied note keeps its fret');
        expect(_all<Rest>(score.allStaves.single), hasLength(1));
      });

      test('GP$major: chord, text and tempo change', () {
        final score = build(
          gpbSimple(
            major,
            bars: [
              [
                GpbBeat(
                  duration: -1,
                  text: 'intro',
                  chord: GpbChord('Am', [0, 1, 2, 2, 0, -1]),
                  notes: [GpbNote(5, 0), GpbNote(4, 2), GpbNote(3, 2)],
                ),
                GpbBeat(duration: -1, tempo: 90, notes: [GpbNote(2, 1)]),
              ],
            ],
          ),
        );
        final staff = score.allStaves.single;
        final chord = _all<Chord>(staff).single;
        // Chord tones from the lowest string up.
        expect(chord.notes.map((n) => n.tabString), [5, 4, 3]);
        final texts = _all<MusicText>(staff);
        expect(texts.map((t) => (t.type, t.text)), [
          (TextType.expression, 'intro'),
          (TextType.chord, 'Am'),
        ]);
        // Lowest string first: x 0 2 2 1 0.
        expect(texts.last.chordShape!.frets, [null, 0, 2, 2, 1, 0]);
        expect(_all<TempoMark>(staff).map((t) => t.bpm), [120, 90]);
      });

      test('GP$major: repeats, alternate endings, marker, key change', () {
        final score = build(
          gpbSimple(
            major,
            headers: [
              GpbHeader(numerator: 3, denominator: 4, repeatStart: true),
              GpbHeader(
                repeatClose: 3,
                alternate: major >= 5 ? 1 : 1,
                marker: 'Verse',
              ),
              GpbHeader(key: -3, minor: true, doubleBar: true),
            ],
            bars: [
              for (var i = 0; i < 3; i++)
                [
                  GpbBeat(duration: -1, dotted: true, notes: [GpbNote(1, 1)]),
                ],
            ],
          ),
        );
        final m = score.allStaves.single.measures;
        expect(
          m[0].elements.whereType<Barline>().single.type,
          BarlineType.repeatForward,
        );
        expect(m[1].elements.whereType<VoltaBracket>().single.number, 1);
        expect(
          m[1].elements.whereType<MusicText>().single.type,
          TextType.rehearsal,
        );
        expect(m[1].elements.whereType<Barline>().single.repeatTimes, 3);
        final key = m[2].elements.whereType<KeySignature>().single;
        expect((key.count, key.mode), (-3, KeyMode.minor));
        expect(
          m[2].elements.whereType<Barline>().single.type,
          BarlineType.double,
        );
        // In a flat key, black keys are spelled with flats.
        expect(_notes(score.allStaves.single).last.pitch.step, 'F');
      });

      test('GP$major: note effects', () {
        final full = GpbNote(
          2,
          5,
          bend: GpbBend(1, [(0, 0), (30, 100), (60, 100)]),
          hammer: true,
          letRing: true,
          staccato: major >= 4,
          palmMute: major >= 4,
          vibrato: major >= 4,
          slide: major == 3 ? 1 : (major == 4 ? 2 : 0x02),
          harmonic: major >= 4 ? 1 : 0,
          trill: major >= 4 ? 7 : null,
          tremolo: major >= 4 ? 2 : 0,
          grace: GpbGrace(fret: 3, transition: 3, duration: 3),
          dynamic: 8,
          accent: true,
          ghost: true,
          heavyAccent: major >= 5,
        );
        final score = build(
          gpbSimple(
            major,
            bars: [
              [
                GpbBeat(duration: -1, notes: [full]),
                GpbBeat(duration: -1, notes: [GpbNote(2, 7)]),
              ],
            ],
          ),
        );
        final staff = score.allStaves.single;
        final notes = _notes(staff);
        expect(notes.map((n) => n.isGraceNote), [true, false, false]);
        expect(notes[0].tabFret, 3);
        expect(notes[0].duration.type, DurationType.sixteenth);
        expect(notes[0].tabTechniques!.legato, TabLegato.hammerOn);
        final n = notes[1];
        final t = n.tabTechniques!;
        expect(t.bend, const TabBend(semitones: 2));
        expect(t.legato, TabLegato.hammerOn);
        expect(t.letRing, isTrue);
        expect(t.ghostNote, isTrue);
        expect(n.articulations, contains(ArticulationType.accent));
        // fff on the note, back to the default f after it.
        expect(_all<Dynamic>(staff).map((d) => d.type), [
          DynamicType.fff,
          DynamicType.f,
        ]);
        if (major == 3) {
          expect(t.slide, TabSlide.shift);
        } else {
          expect(t.slide, TabSlide.legato);
          expect(t.palmMute, isTrue);
          expect(t.vibrato, isTrue);
          expect(t.harmonic, TabHarmonic.natural);
          expect(n.articulations, contains(ArticulationType.staccato));
          expect(n.ornaments.single.type, OrnamentType.trill);
          expect(n.tremoloStrokes, 2);
        }
        if (major >= 5) {
          expect(n.articulations, contains(ArticulationType.strongAccent));
        }
      });

      test('GP$major: beat effects and tuplets', () {
        final score = build(
          gpbSimple(
            major,
            bars: [
              [
                for (var i = 0; i < 3; i++)
                  GpbBeat(
                    duration: 1,
                    tuplet: 3,
                    slap: i == 0 ? 2 : 0,
                    vibrato: i == 1,
                    pickStroke: major >= 4 && i == 2 ? 2 : 0,
                    notes: [GpbNote(4, i)],
                  ),
                GpbBeat(duration: 0, dotted: true, rest: true),
                GpbBeat(duration: -1, empty: true),
              ],
            ],
          ),
        );
        final staff = score.allStaves.single;
        final tuplet = _all<Tuplet>(staff).single;
        expect((tuplet.actualNotes, tuplet.normalNotes), (3, 2));
        final notes = _notes(staff);
        expect(notes[0].tabTechniques!.slap, isTrue);
        expect(notes[1].tabTechniques!.vibrato, isTrue);
        if (major >= 4) {
          expect(notes[2].articulations, [ArticulationType.downBow]);
        }
        expect(_all<Rest>(staff).single.duration.dots, 1);
        expect(_all<Space>(staff), hasLength(1));
      });

      if (major >= 4) {
        test('GP$major: lyrics are dispatched over the notes', () {
          final score = build(
            gpbSimple(
              major,
              lyrics: [(1, 'Hel-lo dear world')],
              bars: [
                [
                  GpbBeat(notes: [GpbNote(1, 0)]),
                  GpbBeat(rest: true),
                  GpbBeat(notes: [GpbNote(1, 2)]),
                  GpbBeat(notes: [GpbNote(1, 3)]),
                ],
                [
                  GpbBeat(duration: -1, notes: [GpbNote(1, 3, tie: true)]),
                  GpbBeat(duration: -1, notes: [GpbNote(1, 5)]),
                ],
              ],
            ),
          );
          final notes = _notes(score.allStaves.single);
          String lyric(Note n) => n.syllables == null
              ? '-'
              : '${n.syllables!.single.text}:${n.syllables!.single.type.name}';
          expect(notes.map(lyric), [
            'Hel:initial',
            'lo:terminal',
            'dear:single',
            '-', // a tied note takes no syllable
            'world:single',
          ]);
        });
      }
    }

    test('GP5: voice 2 makes a two-voice measure', () {
      final score = build(
        gpbSimple(
          5,
          bars: [
            [
              GpbBeat(duration: -2, notes: [GpbNote(1, 0)]),
            ],
          ],
          voice2: [
            [
              GpbBeat(duration: -1, notes: [GpbNote(6, 0)]),
              GpbBeat(duration: -1, rest: true),
            ],
          ],
        ),
      );
      final measure = score.allStaves.single.measures.single;
      expect(measure, isA<MultiVoiceMeasure>());
      final voices = (measure as MultiVoiceMeasure).sortedVoices;
      expect(voices.map((v) => v.number), [1, 2]);
      expect(voices[1].notes.single.voice, 2);
      expect(voices[1].notes.single.tabString, 6);
      expect(voices[1].elementsCarryVoiceNumber, isTrue);
      expect(measure.isValidlyFilled, isTrue);
    });

    test('GP5: an empty voice 2 is no voice', () {
      final score = build(
        gpbSimple(
          5,
          voice2: [
            [GpbBeat(duration: -2, empty: true)],
          ],
        ),
      );
      expect(
        score.allStaves.single.measures.single,
        isNot(isA<MultiVoiceMeasure>()),
      );
    });

    test('GP5.00 tracks and mix tables', () {
      final score = build(
        gpbSimple(
          5,
          minor: 0,
          bars: [
            [
              GpbBeat(duration: -1, notes: [GpbNote(1, 0)]),
              GpbBeat(duration: -1, tempo: 140, notes: [GpbNote(1, 0)]),
            ],
          ],
        ),
      );
      expect(_all<TempoMark>(score.allStaves.single).map((t) => t.bpm), [
        120,
        140,
      ]);
    });

    test('a tempo change on the first beat replaces the song tempo', () {
      final score = build(
        gpbSimple(
          5,
          bars: [
            [
              GpbBeat(duration: -2, tempo: 140, notes: [GpbNote(1, 0)]),
            ],
          ],
        ),
      );
      expect(_all<TempoMark>(score.allStaves.single).map((t) => t.bpm), [140]);
    });

    test('capo raises the pitch, not the fret', () {
      final score = build(
        gpbSimple(
          5,
          track: GpbTrack(capo: 2),
          bars: [
            [
              GpbBeat(duration: -2, notes: [GpbNote(6, 0)]),
            ],
          ],
        ),
      );
      final staff = score.allStaves.single;
      expect(staff.capo, 2);
      expect(_notes(staff).single.tabFret, 0);
      expect(_notes(staff).single.pitch.midiNumber, 42);
    });

    test('seven-string guitar', () {
      final score = build(
        gpbSimple(
          5,
          track: GpbTrack(tuning: [64, 59, 55, 50, 45, 40, 35]),
          bars: [
            [
              GpbBeat(duration: -2, notes: [GpbNote(7, 0)]),
            ],
          ],
        ),
      );
      final staff = score.allStaves.single;
      expect(staff.tabTuning, TabTuning.guitarSevenString);
      expect(_notes(staff).single.pitch.midiNumber, 35);
    });

    test('a note on a string the track lacks is dropped with a warning', () {
      final warnings = <String>[];
      final score = build(
        gpbSimple(
          5,
          track: GpbTrack(tuning: [43, 38, 33, 28]),
          bars: [
            [
              GpbBeat(duration: -2, notes: [GpbNote(6, 1), GpbNote(1, 0)]),
            ],
          ],
        ),
        warnings,
      );
      expect(_notes(score.allStaves.single), hasLength(1));
      expect(warnings.single, contains('string 6'));
    });
  });

  group('damaged files', () {
    final good = gpbSimple(
      5,
      bars: [
        [
          GpbBeat(
            duration: -1,
            chord: GpbChord('C', [0, 1, 0, 2, 3, -1]),
            notes: [
              GpbNote(1, 0, bend: GpbBend(1, [(0, 0), (60, 50)])),
            ],
          ),
          GpbBeat(duration: -1, tempo: 100, notes: [GpbNote(2, 1)]),
        ],
      ],
      lyrics: [(1, 'la la')],
    );

    test('every truncation is a FormatException', () {
      // The last byte, GP5's line break after the last bar, is optional.
      for (var end = 0; end < good.length - 1; end++) {
        expect(
          () => GuitarProParser.scoreFromBytes(
            Uint8List.sublistView(good, 0, end),
          ),
          throwsFormatException,
          reason: 'truncated at $end of ${good.length}',
        );
      }
    });

    test('every single-byte corruption is a result or a FormatException', () {
      for (var i = 0; i < good.length; i++) {
        for (final value in [0x00, 0x7F, 0x80, 0xFF]) {
          final bad = Uint8List.fromList(good)..[i] = value;
          try {
            GuitarProParser.scoreFromBytes(bad);
          } on FormatException {
            // fine
          }
        }
      }
    });

    test('a huge declared count is an ImportLimitException', () {
      // The measure count sits right after the 19 directions and the master
      // reverb; find it by building the same song with a marker value.
      final bytes = Uint8List.fromList(good);
      final view = ByteData.sublistView(bytes);
      var at = -1;
      for (var i = 0; i + 8 <= bytes.length; i++) {
        if (view.getInt32(i, Endian.little) == 1 &&
            view.getInt32(i + 4, Endian.little) == 1 &&
            i > 1000) {
          at = i;
          break;
        }
      }
      expect(at, isNot(-1));
      view.setInt32(at, 0x7FFFFFFF, Endian.little);
      expect(
        () => GuitarProParser.scoreFromBytes(bytes),
        throwsA(isA<ImportLimitException>()),
      );
    });

    test('not a Guitar Pro file', () {
      for (final input in [
        <int>[],
        utf8.encode('<score-partwise/>'),
        [
          0x18,
          ...latin1.encode('FICHIER GUITAR PRO v9.00'),
          ...List.filled(10, 0),
        ],
        [
          0x18,
          ...latin1.encode('FICHIER GUITAR PRO v2.00'),
          ...List.filled(10, 0),
        ],
      ]) {
        expect(
          () => GuitarProParser.scoreFromBytes(input),
          throwsFormatException,
        );
      }
    });
  });

  group('entry points', () {
    final bytes = gpbSimple(4);

    test('NotationParser reads bytes and Latin-1 text', () {
      final fromBytes = NotationParser.parseStaffBytes(bytes);
      expect(fromBytes.isTablature, isTrue);
      final text = latin1.decode(bytes);
      expect(NotationParser.detectFormat(text), NotationFormat.guitarPro);
      final fromText = NotationParser.parseStaff(text);
      expect(_notes(fromText).map((n) => n.tabFret), [0, 1, 2, 3]);
      expect(
        () => NotationParser.parseStaff('Ā', format: NotationFormat.guitarPro),
        throwsFormatException,
      );
      // Text formats still go through the bytes entry point.
      final mei = NotationParser.parseStaffBytes(
        utf8.encode(MeiExporter.scoreToMei(Score.singleStaff(fromBytes))),
      );
      expect(_notes(mei), hasLength(4));
    });

    test('NotationConverter reads Guitar Pro', () {
      expect(
        NotationFileFormat.fromExtension('riff.GP5'),
        NotationFileFormat.guitarPro,
      );
      expect(NotationFileFormat.guitarPro.canRead, isTrue);
      final score = NotationConverter.read(bytes, NotationFileFormat.guitarPro);
      expect(score.allStaves.single.isTablature, isTrue);
      final musicXml = NotationConverter.convert(
        bytes,
        NotationFileFormat.guitarPro,
        NotationFileFormat.musicXml,
      );
      final back = NotationConverter.read(
        musicXml,
        NotationFileFormat.musicXml,
      );
      expect(_notes(back.allStaves.single).map((n) => n.tabFret), [0, 1, 2, 3]);
    });

    test('parseStaff picks a track', () {
      final score = GpBinaryBuilder(5).build(
        GpbSong(
          headers: [GpbHeader(numerator: 4, denominator: 4)],
          tracks: [
            GpbTrack(name: 'A'),
            GpbTrack(name: 'B'),
          ],
          bars: [
            [
              [
                [
                  GpbBeat(duration: -2, notes: [GpbNote(1, 0)]),
                ],
              ],
              [
                [
                  GpbBeat(duration: -2, notes: [GpbNote(1, 5)]),
                ],
              ],
            ],
          ],
        ),
      );
      expect(GuitarProParser.parseStaff(score, trackIndex: 1).name, 'B');
      expect(
        _notes(GuitarProParser.parseStaff(score, trackIndex: 1)).single.tabFret,
        5,
      );
    });
  });
}
