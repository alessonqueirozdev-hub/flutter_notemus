# Engraving benchmark: baseline

The numbers every engraving PR is measured against. Produced by
[`tool/engraving_bench`](../../tool/engraving_bench/README.md) on the full corpus
(570 MusicXML files: 404 OpenScore Lieder, CC0; 166 LilyPond MusicXML test
suite files, MIT), flutter_notemus at `master` `96abc19` (3.0.0) against the
pinned `verovio==6.4.1` pip package. Run it again with:

```bash
cd tool/engraving_bench && python -m bench.run          # full corpus
cd tool/engraving_bench && python -m bench.run --fast   # 35-file subset
```

How to read it: Verovio is the reference, not ground truth (it has collisions
too, and misreads a few files, e.g. it propagates an `<accidental-mark>` into
the pitch of later notes in `32a-Notations.xml`). The goal is to reach or beat
its numbers. Lower is better for collisions, CV, non-positive gaps, system
count and time; higher is better for agreement and rho.

## Top engraving problems, ranked

Ranked by how much ink they put in the wrong place across the corpus. Totals
are collisions over all 570 files (flutter_notemus vs Verovio); one collision
is one connected overlap of at least 0.04 square staff spaces.

1. **Dynamics are placed without looking at the notes.** 18,807 collisions
   involve a dynamic or hairpin, against 310 for Verovio: on noteheads (6,811
   vs 3), through slurs (4,950 vs 77), on stems (3,182 vs 64), on beams (1,554
   vs 121), on accidentals (712 vs 1). Dynamics need a skyline below/above the
   staff, the way Verovio stacks them under the lowest ink.
2. **Slurs and ties run through noteheads.** 13,357 collisions involve a slur
   or tie (Verovio 1,115); notehead/slur alone is 6,688 vs 351, rest/slur 563
   vs 84. The curve does not clear the noteheads (and accidentals, articulations)
   between its endpoints.
3. **Line breaking and horizontal fit disagree with the final layout.** 355
   of 570 files lay out music wider than the 111.1-staff-space page (median
   content width 118.3 sp), yet flutter_notemus needs 1.44x the systems
   Verovio needs for the same width (6,879 vs 4,460; p90 1.8x). Systems are
   both overfull and too few measures long: the breaker measures something
   narrower than what is finally drawn, and the spacing is looser than
   Verovio's.
4. **Beams collide with noteheads, rests and text.** 9,729 collisions involve
   a beam (Verovio 234): notehead/beam 4,104 vs 18, beam/text 2,805 vs 61,
   beam/rest 540 vs 4. Part of it is beams that pass over other noteheads in
   the group, part is runaway cross-staff beams that cross whole systems (see
   `Brahms,_Johannes/6_Songs,_Op.3/3_Liebe_und_Frühling_II`).
5. **Polyphony: voices off the shared grid, rests not displaced.** 2,483 onset
   columns are drawn at or left of the previous one (Verovio 304), e.g. a
   voice-2 note on beat 1.5 drawn left of beat 1.25 in
   `Wolf,_Hugo/Eichendorff-Lieder/07_Die_Zigeunerin`; equal durations get
   unequal room (median CV 0.157 vs 0.124). Rests are not moved out of the
   other voice: notehead/rest 1,698 vs 582, stem/rest 1,247 vs 86.

Also worth a ticket:

* **Text without a skyline.** Directions, tempo marks and lyrics hit stems
  (1,754 vs 57), beams and dynamics; hidden metronome marks
  (`print-object="no"`) are drawn, and stacked when a score encodes a gradual
  tempo change.
* **MusicXML import is the slow half.** Layout alone is 1.63 ms per measure
  (median), but parse + layout is 10.1 ms against Verovio's 8.2 ms for both.
  Timings depend on the machine and its load: this baseline ran on an 8-core
  laptop shared with another test run, while the fast subset on the GitHub
  runner measured 0.23 ms (layout) and 1.71 vs 1.87 ms (parse + layout). Only
  compare speed between runs in the same environment, e.g. two CI runs.
* **Reading fidelity is already high** (0.991 mean note agreement, 559/570
  files identical): the gaps are tablature (`71e`), percussion (`73a`), and an
  extra measure in `34b-Colors.xml`/`34c-Font-Size.xml`. Measure counts differ
  on multi-measure rests, where Verovio collapses them.

## Full report

Run 2026-12-04 on `96abc19`, full corpus (570 files), 10 px per staff space, page width 111.1 staff spaces, Verovio 6.4.1-fbe8f46.

### Headline

| Metric | flutter_notemus | Verovio |
|---|---:|---:|
| Files engraved without error | 570/570 (100.0%) | 570/570 (100.0%) |
| Note agreement with the other engine's reading (pitch + written duration) | 0.9912 mean over 570 files | reference |
| Files read identically (every note) | 559/570 | reference |
| Same measure count | 560/570 | reference |
| Collisions per system | 6.45 | 0.54 |
| Systems with at least one collision | 80.5% | 19.7% |
| Files with no collision | 157/570 | 310/570 |
| Spacing: duration/space rank correlation (median file) | 0.63 | 0.61 |
| Spacing: same duration, unequal space (median CV) | 0.157 | 0.124 |
| Onset columns at or left of the previous one | 2483 of 108777 | 304 of 121954 |
| Systems, same page width (total) | 6879 | 4460 |
| Files whose music is wider than the page (> 102%) | 355 (median width 118.3 sp) | n/a |
| Layout time per measure, median (p90) | 1.63 ms (4.26) | see next row |
| Parse + layout time per measure, median (p90) | 10.14 ms (20.24) | 8.21 ms (20.16) |

Collisions, spacing and system counts are computed over the 570 files both engines engraved. Reading fidelity uses every file both engines could read.

### Robustness

| Outcome | flutter_notemus | Verovio |
|---|---:|---:|
| ok | 570 | 570 |

### Reading fidelity

| Count (files both read) | flutter_notemus | Verovio |
|---|---:|---:|
| Measures | 21020 | 20978 |
| Notes | 374679 | 374596 |
| Rests | 37279 | 34024 |
| Grace notes | 1919 | 1919 |

### Collisions by category pair

| Pair | flutter_notemus | Verovio |
|---|---:|---:|
| notehead/dynamic | 6811 | 3 |
| notehead/slur | 6688 | 351 |
| dynamic/slur | 4950 | 77 |
| notehead/beam | 4104 | 18 |
| stem/dynamic | 3182 | 64 |
| beam/text | 2805 | 61 |
| stem/text | 1754 | 57 |
| notehead/rest | 1698 | 582 |
| beam/dynamic | 1554 | 121 |
| stem/rest | 1247 | 86 |
| dynamic/text | 1036 | 32 |
| notehead/text | 968 | 58 |
| notehead/articulation | 936 | 69 |
| accidental/dynamic | 712 | 1 |
| accidental/slur | 584 | 541 |
| accidental/beam | 567 | 22 |
| rest/slur | 563 | 84 |
| notehead/barline | 563 | 4 |
| beam/rest | 540 | 4 |
| slur/text | 442 | 56 |
| accidental/notehead | 413 | 10 |
| dynamic/barline | 250 | 8 |
| rest/barline | 245 | 2 |
| accidental/rest | 230 | 4 |
| articulation/dynamic | 228 | 4 |
| accidental/stem | 220 | 13 |
| stem/clefkey | 206 | 3 |
| articulation/slur | 130 | 6 |
| text/barline | 121 | 20 |
| beam/articulation | 116 | 6 |
| stem/articulation | 109 | 10 |
| notehead/clefkey | 101 | 2 |
| accidental/text | 55 | 15 |
| rest/dynamic | 47 | 0 |
| rest/clefkey | 44 | 0 |
| beam/clefkey | 43 | 2 |
| dynamic/clefkey | 37 | 0 |
| articulation/text | 23 | 14 |
| accidental/barline | 23 | 0 |
| accidental/clefkey | 13 | 0 |
| rest/articulation | 10 | 9 |
| rest/text | 5 | 2 |
| text/clefkey | 3 | 1 |
| accidental/articulation | 2 | 0 |

### Worst offenders

#### Robustness: files flutter_notemus could not engrave

None.

#### Reading fidelity: lowest pitch/duration agreement with Verovio

- `02d-Rests-Multimeasure-TimeSignatures.xml`: agreement 0.000; 6 measures differ; measures 10 vs 5; notes 1 vs 1; first bad: [{"measure": 4, "onlyOurs": [], "onlyTheirs": ["72:1:0"], "rests": [1, 0]}]
- `71e-TabStaves.xml`: agreement 0.000; 2 measures differ; measures 2 vs 2; notes 65 vs 0; first bad: [{"measure": 0, "onlyOurs": ["28:4:0", "38:4:0", "38:8:0", "43:4:0", "43:8:0", "45:8:0"], "onlyTheirs": [], "rests": [5, 1]}]
- `32a-Notations.xml`: agreement 0.272; 21 measures differ; measures 24 vs 24; notes 103 vs 103; first bad: [{"measure": 1, "onlyOurs": ["72:4:0"], "onlyTheirs": ["74:4:0"], "rests": [0, 0]}]
- `34b-Colors.xml`: agreement 0.315; 10 measures differ; measures 14 vs 13; notes 59 vs 57; first bad: [{"measure": 1, "onlyOurs": ["71:4:1"], "onlyTheirs": [], "rests": [1, 1]}]
- `73a-Percussion.xml`: agreement 0.333; 2 measures differ; measures 2 vs 2; notes 9 vs 3; first bad: [{"measure": 0, "onlyOurs": ["65:2:1", "65:4:0", "72:4:0", "76:2:1"], "onlyTheirs": [], "rests": [0, 0]}]
- `34c-Font-Size.xml`: agreement 0.375; 5 measures differ; measures 7 vs 6; notes 25 vs 24; first bad: [{"measure": 1, "onlyOurs": ["71:4:1"], "onlyTheirs": [], "rests": [1, 1]}]
- `01f-Pitches-ParenthesizedMicrotoneAccidentals.xml`: agreement 0.750; 1 measures differ; measures 4 vs 4; notes 16 vs 16; first bad: [{"measure": 3, "onlyOurs": ["62:4:0", "62:4:0", "62:4:0", "62:4:0"], "onlyTheirs": ["61:4:0", "61:4:0", "61:4:0", "61:4:0"], "rests": [0, 0]}]
- `41c-StaffGroups.xml`: agreement 0.964; 1 measures differ; measures 1 vs 1; notes 28 vs 27; first bad: [{"measure": 0, "onlyOurs": ["76:4:0"], "onlyTheirs": [], "rests": [56, 56]}]
- `Mahler,_Gustav/Kindertotenlieder/5_In_diesem_Wetter`: agreement 0.996; 20 measures differ; measures 139 vs 139; notes 1937 vs 1929; first bad: [{"measure": 0, "onlyOurs": [], "onlyTheirs": [], "rests": [4, 3]}]
- `Mayer,_Emilie/3_Lieder,_Op.7/3_Wenn_der_Abendstern_die_Rosen`: agreement 0.999; 7 measures differ; measures 28 vs 28; notes 669 vs 669; first bad: [{"measure": 1, "onlyOurs": [], "onlyTheirs": [], "rests": [3, 1]}]

#### Collisions: most per system (flutter_notemus minus Verovio)

- `Schumann,_Clara/6_Lieder,_Op.23/3_Geheimes_Flüstern_hier_und_dort`: 35.8/system vs 0.9; top pairs: stem/rest 82, notehead/beam 72, notehead/rest 36
- `Franz,_Robert/6_Gesänge,_Op.14/5_Liebesfrühling`: 32.7/system vs 0.2; top pairs: dynamic/slur 56, notehead/slur 46, notehead/dynamic 42
- `Wolf,_Hugo/Eichendorff-Lieder/07_Die_Zigeunerin`: 27.6/system vs 2.0; top pairs: notehead/slur 210, beam/rest 92, beam/dynamic 86
- `Wolf,_Hugo/Eichendorff-Lieder/12_Heimweh`: 25.6/system vs 0.8; top pairs: notehead/slur 280, stem/dynamic 33, dynamic/slur 32
- `Schumann,_Robert/Dichterliebe,_Op.48/12_Am_leuchtenden_Sommermorgen`: 24.1/system vs 0.4; top pairs: notehead/beam 59, stem/rest 33, notehead/rest 27
- `Holmès,_Augusta_Mary_Anne/Les_Heures/2_L’Heure_d’Or`: 27.6/system vs 4.2; top pairs: notehead/slur 148, dynamic/slur 85, notehead/dynamic 60
- `Chaminade,_Cécile/_/Madrigal`: 20.0/system vs 0.9; top pairs: notehead/slur 63, beam/text 39, notehead/beam 31
- `Franz,_Robert/6_Gesänge,_Op.14/1_Widmung`: 18.7/system vs 0.0; top pairs: notehead/dynamic 53, dynamic/slur 25, notehead/slur 15
- `Jaëll,_Marie/4_Mélodies/4_Le_bonheur_s’effeuille_et_passe`: 21.6/system vs 3.1; top pairs: notehead/slur 49, notehead/beam 38, notehead/dynamic 33
- `Schubert,_Franz/Op.52/7_Lied_des_gefangenen_Jägers,_D.843`: 17.8/system vs 0.0; top pairs: notehead/dynamic 338, stem/dynamic 32, dynamic/slur 31

#### Spacing: weakest duration/space correlation

- `Hensel,_Fanny_(Mendelssohn)/6_Lieder,_Op.9/2_Ferne`: rho -0.65 vs Verovio 0.57; non-positive gaps 2
- `Schumann,_Robert/Frauenliebe_und_Leben,_Op.42/4_Du_Ring_an_meinem_Finger`: rho -0.39 vs Verovio 0.52; non-positive gaps 9
- `Wolf,_Hugo/Eichendorff-Lieder/19_Die_Nacht`: rho -0.21 vs Verovio 0.34; non-positive gaps 12
- `Reichardt,_Louise/Zwölf_Gesänge/01_Erinnrung_zum_Bach`: rho -0.09 vs Verovio 0.41; non-positive gaps 4
- `Hensel,_Fanny_(Mendelssohn)/3_Lieder/3_Die_Nonne`: rho -0.08 vs Verovio 0.67; non-positive gaps 0
- `Brahms,_Johannes/7_Lieder,_Op.48/3_Liebesklage_des_Mädchens`: rho 0.02 vs Verovio 0.36; non-positive gaps 4
- `Lang,_Josephine/6_Lieder,_Op.13/1_Abschied`: rho 0.12 vs Verovio 0.15; non-positive gaps 11
- `Kralik,_Mathilde/Blumenlieder/1_Maiglöckchen`: rho 0.13 vs Verovio 0.46; non-positive gaps 2
- `Brahms,_Johannes/7_Lieder,_Op.48/5_Trost_in_Tränen`: rho 0.13 vs Verovio 0.72; non-positive gaps 16
- `Schubert,_Franz/_/An_die_Musik,_D.547`: rho 0.13 vs Verovio 0.73; non-positive gaps 1

#### System count: most systems relative to Verovio (same page width)

- `Lang,_Josephine/6_Lieder,_Op.25/4_Lied_(Immer_sich_rein_kindlich_erfreu’n)`: 62 vs 18 systems; content width 120.6 sp for a 111.1 sp page
- `02c-Rests-MultiMeasureRests.xml`: 3 vs 1 systems; content width 110.9 sp for a 111.1 sp page
- `Brahms,_Johannes/6_Songs,_Op.3/6_Lied`: 34 vs 14 systems; content width 223.9 sp for a 111.1 sp page
- `Hensel,_Fanny_(Mendelssohn)/6_Lieder,_Op.1/5_Morgenständchen`: 30 vs 13 systems; content width 117.5 sp for a 111.1 sp page
- `Schubert,_Franz/Schwanengesang,_D.957/05_Aufenthalt`: 45 vs 20 systems; content width 113.7 sp for a 111.1 sp page
- `Schubert,_Franz/Die_schöne_Müllerin,_D.795/17_Die_böse_Farbe`: 32 vs 15 systems; content width 114.3 sp for a 111.1 sp page
- `Lang,_Josephine/6_Lieder,_Op.25/2_Winterseufzer`: 19 vs 9 systems; content width 101.8 sp for a 111.1 sp page
- `Schubert,_Franz/Winterreise,_D.911/15_Die_Kraehe`: 21 vs 10 systems; content width 101.6 sp for a 111.1 sp page
- `Wolf,_Hugo/Eichendorff-Lieder/01_Der_Freund`: 21 vs 10 systems; content width 122.6 sp for a 111.1 sp page
- `Wolf,_Hugo/Eichendorff-Lieder/16_Liebesglück`: 23 vs 11 systems; content width 112.3 sp for a 111.1 sp page

#### Speed: slowest layout per measure

- `Schubert,_Franz/Op.52/5_Normans_Gesang,_D.846`: 19.2 ms/measure (108 measures) vs Verovio 15.91
- `Schubert,_Franz/Die_schöne_Müllerin,_D.795/09_Des_Müllers_Blumen`: 11.8 ms/measure (21 measures) vs Verovio 4.23
- `41b-MultiParts-MoreThan10.xml`: 10.9 ms/measure (1 measures) vs Verovio 33.00
- `Schubert,_Franz/Op.52/1_Ellens_Gesang_I,_D.837`: 10.7 ms/measure (176 measures) vs Verovio 11.38
- `41c-StaffGroups.xml`: 9.9 ms/measure (1 measures) vs Verovio 378.10
- `Chaminade,_Cécile/_/L’été`: 9.9 ms/measure (147 measures) vs Verovio 14.66
- `Chaminade,_Cécile/_/L'été`: 9.4 ms/measure (147 measures) vs Verovio 17.24
- `Kinkel,_Johanna/6_Lieder,_Op.15/2_Du_nah’st!`: 8.9 ms/measure (24 measures) vs Verovio 10.39
- `Hensel,_Fanny_(Mendelssohn)/3_Songs/1_Das_Heimweh`: 8.5 ms/measure (24 measures) vs Verovio 9.86
- `24e-GraceNote-StaffChange.xml`: 8.3 ms/measure (1 measures) vs Verovio 27.19

### Corpus

- **OpenScore Lieder Corpus (MusicXML conversion in When in Rome)**: 404 files, `MarkGotham/When-in-Rome` at `1c61fe41b8c2`, licence CC0-1.0 (https://github.com/OpenScore/Lieder/blob/main/LICENSE.txt). The scores are the OpenScore Lieder Corpus, released under CC0 (https://github.com/OpenScore/Lieder/blob/main/LICENSE.txt). When in Rome converted them from MuseScore to compressed MusicXML; its own CC BY-SA 4.0 covers its analyses and code, not the scores, and a format conversion adds no authorship. The files are downloaded at run time and never committed.
- **Unofficial MusicXML test suite (LilyPond)**: 166 files, `lilypond/lilypond` at `7fcf8038a1d3`, licence MIT (https://github.com/lilypond/lilypond/blob/7fcf8038a1d338a5508bbf2f3ed8e7cabcd50b70/input/regression/musicxml/00-Introduction.itexi). Reinhold Kainhofer's unofficial MusicXML test suite, distributed with LilyPond under the MIT license (see input/regression/musicxml/00-Introduction.itexi, 'License of the test suite'). Downloaded at run time and never committed.

Timings: Verovio phase 252.6 s, flutter_notemus phase 577.3 s (4 parallel `flutter test` processes, 8 jobs).
