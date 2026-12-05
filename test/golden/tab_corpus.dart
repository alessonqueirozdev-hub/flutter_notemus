// Tablature cases for the golden suite and the tab rendering tests.
//
// Each case builds a widget: a tablature staff through the public
// `MusicScore`, or notation above a linked tab staff through `GrandStaff`.

import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_notemus/flutter_notemus.dart' as fn show Duration;

/// One tablature golden.
class TabCase {
  final String id;
  final String title;
  final Size size;
  final Widget Function(MusicScoreTheme theme) build;

  const TabCase({
    required this.id,
    required this.title,
    required this.build,
    this.size = const Size(900, 260),
  });
}

fn.Duration _d(DurationType t, {int dots = 0}) => fn.Duration(t, dots: dots);

/// A fretted note: the pitch comes from [tuning], so notation and tab agree.
Note tabNote(
  int string,
  int fret, {
  DurationType dur = DurationType.quarter,
  int dots = 0,
  TabTechniques? tech,
  TieType? tie,
  TabTuning tuning = TabTuning.guitarStandard,
  bool grace = false,
}) => Note(
  pitch: tuning.pitchAt(string: string, fret: fret)!,
  duration: _d(dur, dots: dots),
  tabString: string,
  tabFret: fret,
  tabTechniques: tech,
  tie: tie,
  isGraceNote: grace,
);

Chord tabChord(
  List<(int, int)> frets, {
  DurationType dur = DurationType.quarter,
  int dots = 0,
  TabTuning tuning = TabTuning.guitarStandard,
}) => Chord(
  notes: [for (final (s, f) in frets) tabNote(s, f, dur: dur, tuning: tuning)],
  duration: _d(dur, dots: dots),
);

Rest tabRest(DurationType dur, {int dots = 0}) =>
    Rest(duration: _d(dur, dots: dots));

Measure bar(List<MusicalElement> elements) {
  final m = Measure();
  for (final e in elements) {
    m.add(e);
  }
  return m;
}

Staff tabStaff(
  List<List<MusicalElement>> bars, {
  TabTuning tuning = TabTuning.guitarStandard,
}) => Staff(
  lineCount: tuning.stringCount,
  tabTuning: tuning,
  measures: [for (final b in bars) bar(b)],
);

Clef _tabClef([int strings = 6]) =>
    Clef(clefType: strings <= 4 ? ClefType.tab4 : ClefType.tab6);
TimeSignature _ts(int n, int d) => TimeSignature(numerator: n, denominator: d);

const _e = DurationType.eighth;
const _s = DurationType.sixteenth;
const _q = DurationType.quarter;
const _h = DurationType.half;
const _w = DurationType.whole;

/// A riff: single notes, open strings, two-digit frets, rests, dotted notes.
Staff riffStaff() => tabStaff([
  [
    _tabClef(),
    _ts(4, 4),
    tabNote(6, 0, dur: _e),
    tabNote(6, 3, dur: _e),
    tabNote(5, 0, dur: _e),
    tabNote(5, 2, dur: _e),
    tabNote(4, 0, dur: _q, dots: 1),
    tabNote(4, 2, dur: _e),
  ],
  [
    tabNote(3, 12, dur: _s),
    tabNote(2, 10, dur: _s),
    tabNote(1, 12, dur: _s),
    tabNote(2, 10, dur: _s),
    tabRest(_q),
    tabNote(1, 15, dur: _h),
  ],
]);

/// Chords stacked per string, whole and half values.
Staff chordStaff() => tabStaff([
  [
    _tabClef(),
    _ts(4, 4),
    tabChord([(5, 3), (4, 2), (3, 0), (2, 1), (1, 0)], dur: _h),
    tabChord([(6, 3), (5, 2), (4, 0), (3, 0), (2, 0), (1, 3)], dur: _h),
  ],
  [
    tabChord([(5, 0), (4, 2), (3, 2), (2, 1), (1, 0)], dur: _q),
    tabChord([(5, 0), (4, 2), (3, 2), (2, 1), (1, 0)], dur: _e),
    tabChord([(5, 0), (4, 2), (3, 2), (2, 1), (1, 0)], dur: _e),
    tabChord([(4, 0), (3, 2), (2, 3), (1, 2)], dur: _h),
  ],
  [
    tabChord([(6, 0), (5, 2), (4, 2), (3, 1), (2, 0), (1, 0)], dur: _w),
  ],
]);

/// Every technique in the model.
Staff techniqueStaff() => tabStaff([
  [
    _tabClef(),
    _ts(4, 4),
    tabNote(
      3,
      5,
      dur: _e,
      tech: const TabTechniques(legato: TabLegato.hammerOn),
    ),
    tabNote(3, 7, dur: _e),
    tabNote(
      2,
      8,
      dur: _e,
      tech: const TabTechniques(legato: TabLegato.pullOff),
    ),
    tabNote(2, 5, dur: _e),
    tabNote(
      3,
      5,
      dur: _q,
      tech: const TabTechniques(slide: TabSlide.shift),
    ),
    tabNote(3, 9, dur: _q),
  ],
  [
    tabNote(
      2,
      8,
      dur: _q,
      tech: const TabTechniques(bend: TabBend()),
    ),
    tabNote(
      2,
      8,
      dur: _q,
      tech: const TabTechniques(bend: TabBend(semitones: 1, release: true)),
    ),
    tabNote(
      1,
      5,
      dur: _q,
      tech: const TabTechniques(bend: TabBend(preBend: true), vibrato: true),
    ),
    tabNote(1, 5, dur: _q, tech: const TabTechniques(vibrato: true)),
  ],
  [
    tabNote(6, 0, dur: _e, tech: const TabTechniques(palmMute: true)),
    tabNote(6, 0, dur: _e, tech: const TabTechniques(palmMute: true)),
    tabNote(
      6,
      0,
      dur: _e,
      tech: const TabTechniques(palmMute: true, deadNote: true),
    ),
    tabNote(6, 0, dur: _e, tech: const TabTechniques(palmMute: true)),
    tabNote(
      4,
      12,
      dur: _q,
      tech: const TabTechniques(harmonic: TabHarmonic.natural),
    ),
    tabNote(2, 5, dur: _q, tech: const TabTechniques(ghostNote: true)),
  ],
  [
    tabNote(1, 12, dur: _q, tech: const TabTechniques(tap: true)),
    tabNote(
      3,
      7,
      dur: _q,
      tech: const TabTechniques(slide: TabSlide.inFromBelow, letRing: true),
    ),
    tabNote(
      2,
      5,
      dur: _q,
      tech: const TabTechniques(
        harmonic: TabHarmonic.artificial,
        letRing: true,
      ),
    ),
    tabNote(
      1,
      7,
      dur: _q,
      tech: const TabTechniques(slide: TabSlide.outDownwards),
    ),
  ],
]);

/// Sixteenths, a triplet, ties across the barline and a dotted rhythm.
Staff rhythmStaff() => tabStaff([
  [
    _tabClef(),
    _ts(4, 4),
    tabNote(3, 2, dur: _e, dots: 1),
    tabNote(3, 4, dur: _s),
    Tuplet(
      actualNotes: 3,
      normalNotes: 2,
      elements: [
        tabNote(2, 3, dur: _e),
        tabNote(2, 5, dur: _e),
        tabNote(1, 3, dur: _e),
      ],
    ),
    tabNote(1, 5, dur: _s),
    tabNote(1, 3, dur: _s),
    tabNote(2, 5, dur: _s),
    tabNote(2, 3, dur: _s),
    tabNote(3, 4, dur: _q, tie: TieType.start),
  ],
  [
    tabNote(3, 4, dur: _h, tie: TieType.end),
    tabRest(_e),
    tabNote(4, 2, dur: _e),
    tabNote(4, 4, dur: _q),
  ],
]);

/// A four-string bass in drop D, 6/8.
const _bassDropD = TabTuning(
  name: 'Bass drop D',
  strings: [
    TabString(number: 1, pitchName: 'G', octave: 2),
    TabString(number: 2, pitchName: 'D', octave: 2),
    TabString(number: 3, pitchName: 'A', octave: 1),
    TabString(number: 4, pitchName: 'D', octave: 1),
  ],
);

Staff bassStaff() => tabStaff(tuning: _bassDropD, [
  [
    _tabClef(4),
    _ts(6, 8),
    tabNote(4, 0, dur: _e, tuning: _bassDropD),
    tabNote(4, 0, dur: _e, tuning: _bassDropD),
    tabNote(4, 3, dur: _e, tuning: _bassDropD),
    tabNote(3, 0, dur: _q, dots: 1, tuning: _bassDropD),
  ],
  [
    tabNote(3, 2, dur: _e, tuning: _bassDropD),
    tabNote(2, 0, dur: _e, tuning: _bassDropD),
    tabNote(2, 2, dur: _e, tuning: _bassDropD),
    tabNote(1, 0, dur: _q, dots: 1, tuning: _bassDropD),
  ],
]);

/// Notation (treble 8vb) above the linked tab staff.
Staff notationForCombined() {
  final staff = Staff(
    measures: [
      bar([
        Clef(clefType: ClefType.treble8vb),
        _ts(4, 4),
        tabNote(6, 0, dur: _e),
        tabNote(5, 2, dur: _e),
        tabNote(4, 2, dur: _e),
        tabNote(3, 1, dur: _e),
        tabChord([(3, 0), (2, 1), (1, 0)], dur: _h),
      ]),
      bar([
        tabNote(2, 1, dur: _q),
        tabNote(2, 3, dur: _e),
        tabNote(1, 0, dur: _e),
        tabNote(
          1,
          3,
          dur: _q,
          tech: const TabTechniques(bend: TabBend()),
        ),
        tabNote(1, 0, dur: _q),
      ]),
    ],
  );
  return staff;
}

Widget _music(
  Staff staff,
  MusicScoreTheme theme, {
  TablatureStyle style = const TablatureStyle(),
}) => MusicScore(
  staff: staff,
  theme: theme.copyWith(tablature: style),
  enableResponsiveLayout: false,
  preventVerticalOverflow: false,
);

final List<TabCase> tabCorpus = [
  TabCase(
    id: 'tab01_riff',
    title: 'riff: single notes, two-digit frets, rests, beams',
    build: (theme) => _music(riffStaff(), theme),
  ),
  TabCase(
    id: 'tab02_chords',
    title: 'chords stacked per string',
    build: (theme) => _music(chordStaff(), theme),
  ),
  TabCase(
    id: 'tab03_techniques',
    title: 'H/P, slides, bends, vibrato, P.M., harmonics, x, (5), T, let ring',
    size: const Size(1100, 560),
    build: (theme) => _music(techniqueStaff(), theme),
  ),
  TabCase(
    id: 'tab04_tab_only',
    title: 'tab only: no rhythm, no rests',
    build: (theme) => _music(
      riffStaff(),
      theme,
      style: const TablatureStyle(showRhythm: false),
    ),
  ),
  TabCase(
    id: 'tab05_rhythm',
    title: 'sixteenths, triplet, dotted rhythm, tie across the barline',
    build: (theme) => _music(rhythmStaff(), theme),
  ),
  TabCase(
    id: 'tab06_bass_drop_d',
    title: 'four-string bass in drop D, 6/8',
    size: const Size(700, 240),
    build: (theme) => _music(bassStaff(), theme),
  ),
  TabCase(
    id: 'tab07_combined',
    title: 'notation above a linked tab staff, one onset grid',
    size: const Size(900, 420),
    build: (theme) {
      final notation = notationForCombined();
      return GrandStaff(
        group: StaffGroup(staves: [notation, notation.toTablature()]),
        theme: theme,
      );
    },
  ),
  TabCase(
    id: 'tab08_wrapped',
    title: 'two systems',
    size: const Size(520, 520),
    build: (theme) => _music(riffStaff(), theme),
  ),
  TabCase(
    id: 'tab09_lilypond_71e',
    title: 'LilyPond 71e-TabStaves.xml: 4, 5 and 6 strings, declared tunings',
    size: const Size(1000, 1400),
    build: (theme) => ScoreView(
      score: MusicXMLParser.scoreFromMusicXML(
        File(
          'test/parsers/fixtures/lilypond/71e-TabStaves.xml',
        ).readAsStringSync(),
      ),
      theme: theme,
    ),
  ),
  TabCase(
    id: 'tab10_tab_above_notation',
    title: 'tab staff on top of its notation staff',
    size: const Size(900, 420),
    build: (theme) {
      final notation = notationForCombined();
      return GrandStaff(
        group: StaffGroup(staves: [notation.toTablature(), notation]),
        theme: theme,
      );
    },
  ),
  TabCase(
    id: 'tab11_chord_diagrams',
    title: 'chord diagrams: open, muted, barre, fingering, 5fr',
    size: const Size(620, 180),
    build: (theme) => Wrap(
      spacing: 16,
      children: [
        ChordDiagram(
          shape: ChordShape.parse('x32010', name: 'C', fingers: 'x32010'),
        ),
        ChordDiagram(
          shape: ChordShape.parse('320003', name: 'G', fingers: '210004'),
        ),
        ChordDiagram(
          shape: ChordShape.parse('xx0232', name: 'D', fingers: 'xx0132'),
        ),
        ChordDiagram(
          shape: ChordShape.parse(
            '133211',
            name: 'F',
            fingers: '134211',
            barres: const [
              ChordBarre(fret: 1, firstString: 0, lastString: 5, finger: 1),
            ],
          ),
        ),
        ChordDiagram(
          shape: ChordShape.parse(
            'x57765',
            name: 'D',
            fingers: 'x13421',
            barres: const [
              ChordBarre(fret: 5, firstString: 1, lastString: 5, finger: 1),
            ],
          ),
        ),
      ],
    ),
  ),
];
