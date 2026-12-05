// Tablature in the core: tunings, string/fret placement, the techniques
// model, and MusicXML tablature in and out, on the plain Dart VM.

import 'package:notemus_core/notemus_core.dart';
import 'package:notemus_core/src/editing/element_copy.dart';
import 'package:test/test.dart';

Note _fretted(int string, int fret, {TabTechniques? tech}) => Note(
  pitch: TabTuning.guitarStandard.pitchAt(string: string, fret: fret)!,
  duration: const Duration(DurationType.quarter),
  tabString: string,
  tabFret: fret,
  tabTechniques: tech,
);

Staff _tabStaff(List<MusicalElement> elements, {TabTuning? tuning}) {
  final m = Measure()
    ..add(Clef(clefType: ClefType.tab6))
    ..add(TimeSignature(numerator: 4, denominator: 4));
  for (final e in elements) {
    m.add(e);
  }
  return Staff(
    lineCount: 6,
    tabTuning: tuning ?? TabTuning.guitarStandard,
    measures: [m],
  );
}

List<Note> _notes(Staff staff) => [
  for (final m in staff.measures)
    for (final e in m.allElements)
      if (e is Note) e else if (e is Chord) ...e.notes,
];

void main() {
  group('TabTuning', () {
    test('standard guitar: string 6 fret 5 is A2, string 1 open is E4', () {
      const t = TabTuning.guitarStandard;
      expect(t.midiAt(string: 6, fret: 5), 45);
      expect(t.pitchAt(string: 1, fret: 0)!.midiNumber, 64);
      expect(t.stringCount, 6);
      expect(t.midiAt(string: 9, fret: 0), isNull);
    });

    test('fromPitches lists the highest string first, with accidentals', () {
      final t = TabTuning.fromPitches('Eb', [
        'Eb4',
        'Bb3',
        'Gb3',
        'Db3',
        'Ab2',
        'Eb2',
      ]);
      expect(t, TabTuning.guitarEFlat);
      expect(t.stringNumbered(6)!.midiNumber, 39);
    });

    test('defaultFor picks the instrument by string count', () {
      expect(TabTuning.defaultFor(6), TabTuning.guitarStandard);
      expect(TabTuning.defaultFor(4), TabTuning.bassStandard);
      expect(TabTuning.defaultFor(7).stringCount, 7);
      expect(TabTuning.defaultFor(3).stringCount, 3);
    });
  });

  group('TabBend.label', () {
    test('prints ¼, ½, full, 1½ and 2', () {
      expect(const TabBend(semitones: 0.5).label, '¼');
      expect(const TabBend(semitones: 1).label, '½');
      expect(const TabBend(semitones: 2).label, 'full');
      expect(const TabBend(semitones: 3).label, '1½');
      expect(const TabBend(semitones: 4).label, '2');
    });
  });

  group('TabFretting', () {
    test('keeps an explicit string and fret', () {
      final n = _fretted(5, 7);
      expect(TabFretting.place(n, TabTuning.guitarStandard), (
        string: 5,
        fret: 7,
      ));
    });

    test('places a bare pitch on the lowest fret', () {
      final n = Note(
        pitch: const Pitch(step: 'A', octave: 3),
        duration: const Duration(DurationType.quarter),
      );
      // A3 = string 3 fret 2 (G3 + 2); string 4 would need fret 7.
      expect(TabFretting.place(n, TabTuning.guitarStandard), (
        string: 3,
        fret: 2,
      ));
    });

    test('a pitch below the lowest string has no place', () {
      final n = Note(
        pitch: const Pitch(step: 'C', octave: 2),
        duration: const Duration(DurationType.quarter),
      );
      expect(TabFretting.place(n, TabTuning.guitarStandard), isNull);
    });

    test('chord tones land on distinct strings', () {
      Note n(String step, int octave) => Note(
        pitch: Pitch(step: step, octave: octave),
        duration: const Duration(DurationType.quarter),
      );
      // C major: C3 E3 G3 C4 E4.
      final notes = [n('C', 3), n('E', 3), n('G', 3), n('C', 4), n('E', 4)];
      final placed = TabFretting.placeChord(notes, TabTuning.guitarStandard);
      final strings = placed.values.map((p) => p!.string).toSet();
      expect(strings.length, 5);
      for (final note in notes) {
        final p = placed[note]!;
        expect(
          TabTuning.guitarStandard.midiAt(string: p.string, fret: p.fret),
          note.pitch.midiNumber,
        );
      }
    });
  });

  group('Staff', () {
    test('a tuning or a tab clef makes a staff tablature', () {
      expect(Staff(tabTuning: TabTuning.bassStandard).isTablature, isTrue);
      expect(_tabStaff(const []).isTablature, isTrue);
      final plain = Staff(
        measures: [Measure()..add(Clef(clefType: ClefType.treble))],
      );
      expect(plain.isTablature, isFalse);
      expect(Staff(lineCount: 4).effectiveTabTuning, TabTuning.bassStandard);
    });

    test('toTablature shares the notes and swaps clef and key', () {
      final note = Note(
        pitch: const Pitch(step: 'E', octave: 3),
        duration: const Duration(DurationType.whole),
      );
      final notation = Staff(
        measures: [
          Measure()
            ..add(Clef(clefType: ClefType.treble8vb))
            ..add(KeySignature(1))
            ..add(TimeSignature(numerator: 4, denominator: 4))
            ..add(note),
        ],
      );
      final tab = notation.toTablature();
      expect(tab.isTablature, isTrue);
      expect(tab.lineCount, 6);
      final elements = tab.measures.single.elements;
      expect(elements.whereType<KeySignature>(), isEmpty);
      expect(elements.whereType<Clef>().single.clefType, ClefType.tab6);
      expect(identical(elements.whereType<Note>().single, note), isTrue);
      // The notation staff is untouched.
      expect(notation.measures.single.elements.whereType<KeySignature>(), [
        isA<KeySignature>(),
      ]);
    });
  });

  group('MusicXML', () {
    test('technical string/fret and the techniques round-trip', () {
      final staff = _tabStaff([
        _fretted(
          3,
          5,
          tech: const TabTechniques(legato: TabLegato.hammerOn, palmMute: true),
        ),
        _fretted(3, 7, tech: const TabTechniques(slide: TabSlide.shift)),
        _fretted(
          3,
          9,
          tech: const TabTechniques(
            bend: TabBend(semitones: 1, release: true),
            vibrato: true,
          ),
        ),
        Chord(
          notes: [
            _fretted(
              2,
              5,
              tech: const TabTechniques(harmonic: TabHarmonic.natural),
            ),
            _fretted(1, 0, tech: const TabTechniques(deadNote: true)),
          ],
          duration: const Duration(DurationType.quarter),
        ),
      ], tuning: TabTuning.guitarDropD);

      final xml = MusicXMLParser.staffToMusicXML(staff);
      expect(xml, contains('<sign>TAB</sign>'));
      expect(xml, contains('<staff-tuning line="1">'));
      expect(xml, contains('<hammer-on type="start">H</hammer-on>'));
      expect(xml, contains('<hammer-on type="stop">H</hammer-on>'));
      expect(xml, contains('<slide type="start"/>'));
      expect(xml, contains('<slide type="stop"/>'));
      expect(xml, contains('<notehead>x</notehead>'));

      final back = MusicXMLParser.parseMusicXML(xml);
      expect(back.isTablature, isTrue);
      expect(back.lineCount, 6);
      expect(back.tabTuning, TabTuning.guitarDropD);
      final before = _notes(staff);
      final after = _notes(back);
      expect(after.length, before.length);
      for (var i = 0; i < before.length; i++) {
        expect(after[i].tabString, before[i].tabString, reason: 'note $i');
        expect(after[i].tabFret, before[i].tabFret, reason: 'note $i');
        expect(
          after[i].tabTechniques,
          before[i].tabTechniques,
          reason: 'note $i',
        );
      }
    });

    test('a capo and a five-string tuning survive the round trip', () {
      final banjo = TabTuning.fromPitches('Banjo', [
        'D4',
        'B3',
        'G3',
        'D3',
        'G4',
      ]);
      final staff = Staff(
        lineCount: 5,
        tabTuning: banjo,
        capo: 2,
        measures: [
          Measure()
            ..add(Clef(clefType: ClefType.tab6))
            ..add(
              Note(
                pitch: const Pitch(step: 'G', octave: 4),
                duration: const Duration(DurationType.whole),
                tabString: 5,
                tabFret: 0,
              ),
            ),
        ],
      );
      final back = MusicXMLParser.parseMusicXML(
        MusicXMLParser.staffToMusicXML(staff),
      );
      expect(back.lineCount, 5);
      expect(back.capo, 2);
      expect(back.tabTuning, banjo);
    });

    test(
      'slide in/out are the scoop, plop, falloff and doit articulations',
      () {
        for (final slide in [
          TabSlide.inFromBelow,
          TabSlide.inFromAbove,
          TabSlide.outDownwards,
          TabSlide.outUpwards,
        ]) {
          final staff = _tabStaff([
            _fretted(2, 5, tech: TabTechniques(slide: slide)),
          ]);
          final back = MusicXMLParser.parseMusicXML(
            MusicXMLParser.staffToMusicXML(staff),
          );
          expect(_notes(back).single.tabTechniques?.slide, slide);
        }
      },
    );

    test('hostile tablature values import without error', () {
      const xml = '''<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="4.0">
  <part-list><score-part id="P1"><part-name>Gtr</part-name></score-part></part-list>
  <part id="P1">
    <measure number="1">
      <attributes>
        <divisions>1</divisions>
        <clef><sign>TAB</sign><line>5</line></clef>
        <staff-details>
          <staff-lines>6</staff-lines>
          <staff-tuning line="-2147483648"><tuning-step>E</tuning-step><tuning-octave>2</tuning-octave></staff-tuning>
          <staff-tuning line="99"><tuning-step>A</tuning-step><tuning-octave>2</tuning-octave></staff-tuning>
          <staff-tuning line="1"><tuning-step>E</tuning-step><tuning-alter>Infinity</tuning-alter><tuning-octave>2</tuning-octave></staff-tuning>
          <staff-tuning line="2"><tuning-step>A</tuning-step><tuning-alter>NaN</tuning-alter><tuning-octave>2</tuning-octave></staff-tuning>
        </staff-details>
      </attributes>
      <note>
        <pitch><step>E</step><octave>2</octave></pitch>
        <duration>4</duration><type>whole</type>
        <notations><technical>
          <string>99999999999999999999</string><fret>-3</fret>
          <bend><bend-alter>Infinity</bend-alter></bend>
        </technical></notations>
      </note>
    </measure>
  </part>
</score-partwise>''';
      final staff = MusicXMLParser.parseMusicXML(xml);
      // Only lines 1 and 2 name strings; the non-finite alters read as 0.
      expect(staff.tabTuning!.strings.map((s) => s.number), [5, 6]);
      expect(staff.tabTuning!.strings.map((s) => s.alter), [0, 0]);
      final bend = _notes(staff).single.tabTechniques!.bend!;
      expect(bend.semitones, 2);
      expect(bend.label, 'full');
    });

    test('a staff without tablature exports exactly as before', () {
      final staff = Staff(
        measures: [
          Measure()
            ..add(Clef(clefType: ClefType.treble))
            ..add(
              Note(
                pitch: const Pitch(step: 'C', octave: 5),
                duration: const Duration(DurationType.whole),
              ),
            ),
        ],
      );
      final xml = MusicXMLParser.staffToMusicXML(staff);
      expect(xml, isNot(contains('staff-details')));
      expect(xml, isNot(contains('<technical>')));
      expect(xml, isNot(contains('<notehead>')));
    });
  });

  test('an editor copy of a note keeps its string, fret and techniques', () {
    final note = _fretted(
      3,
      7,
      tech: const TabTechniques(bend: TabBend(semitones: 1), vibrato: true),
    );
    final copy = copyNote(note, duration: const Duration(DurationType.half));
    expect(copy.tabString, 3);
    expect(copy.tabFret, 7);
    expect(copy.tabTechniques, note.tabTechniques);
  });

  group('ChordShape', () {
    test('parses compact and separated shapes, lowest string first', () {
      final c = ChordShape.parse('x32010', name: 'C', fingers: 'x32010');
      expect(c.frets, [null, 3, 2, 0, 1, 0]);
      expect(c.fingers, [null, 3, 2, 0, 1, 0]);
      expect(c.resolvedBaseFret(), 1);
      final high = ChordShape.parse('x-10-12-12-12-10');
      expect(high.frets, [null, 10, 12, 12, 12, 10]);
      expect(high.resolvedBaseFret(), 10);
    });
  });
}
