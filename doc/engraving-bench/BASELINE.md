# Engraving benchmark: baseline

The numbers every engraving PR is measured against. Produced by
[`tool/engraving_bench`](../../tool/engraving_bench/README.md) on the full corpus
(570 MusicXML files: 404 OpenScore Lieder, CC0; 166 LilyPond MusicXML test
suite files, MIT), flutter_notemus at `master` `9104cee`, the end of the
engraving phase (beams #101 and #103, slurs #105, dynamics and text #106,
MusicXML import #108, vertical spacing #110, horizontal spacing #112, chord
symbols #114, the Edwin text face #116, polyphony #115), against the pinned
`verovio==6.4.1` pip package, with **both collision methods**
(`--method both`). It ran on GitHub Actions (a manual dispatch of the
"Engraving bench" workflow, `ubuntu-latest`, 4 jobs and 2 shards) on
`815edc1`, which is `9104cee` plus a workflow change that also prints the
summary in the job log. Run it again with:

```bash
cd tool/engraving_bench && python -m bench.run                 # full corpus, exact method
cd tool/engraving_bench && python -m bench.run --fast          # 35-file subset
cd tool/engraving_bench && python -m bench.run --method both   # both scales, as here
```

How to read it: Verovio is the reference, not ground truth (it has collisions
too, and misreads a few files, e.g. it propagates an `<accidental-mark>` into
the pitch of later notes in `32a-Notations.xml`). The goal is to reach or beat
its numbers. Lower is better for collisions, CV, non-positive gaps, system
count and time; higher is better for agreement and rho. **Compare a PR with
this baseline on the same method**: before/after with `--method exact` (the
default), or with `--method raster` against the raster rows.

## Where it stands

Against the previous baseline (`8fbfc1f`, 9 December 2026, the start of the
engraving work):

| Metric | `8fbfc1f` | `9104cee` (now) | Verovio |
|---|---:|---:|---:|
| Collisions per system (exact) | 5.48 | **0.32** | 0.36 |
| Systems with at least one collision (exact) | 79.9% | **14.9%** | 16.3% |
| Files with no collision (exact) | 152/570 | 322/570 | 324/570 |
| Collisions between elements of two different staves (exact) | – | **63** | 97 |
| Collisions per system (raster) | 5.53 | **0.44** | 0.54 |
| Spacing: duration/space rank correlation (median file) | 0.62 | **0.67** | 0.61 |
| Spacing: same duration, unequal space (median CV) | 0.156 | 0.142 | 0.124 |
| Onset columns at or left of the previous one | 2,227 | **90** | 304 |
| Systems, same page width (total) | 7,236 | 5,147 | 4,460 |
| Music height, first top line to last bottom line (total sp) | – | 182,285 | 160,546 |
| Parse + layout time per measure, median, in the same run | 9.75 vs 3.42 ms | 4.04 vs 2.36 ms | – |

flutter_notemus now has fewer collisions per system than Verovio on both
scales and fewer systems with any collision. In totals over the corpus the
exact count went from 39,669 to 1,657 (Verovio 1,612, so still 3 % more ink
overlaps in all, spread over 15 % more systems) and the raster count from
40,044 to 2,244 (Verovio 2,422). It also has fewer collisions between
staves, a closer duration/space correlation and fewer columns out of
order. It is still behind on even spacing (CV), on line
breaking (1.15x the systems at the same width, and 13.5 % more height), and
on speed (1.7x Verovio's parse + layout time per measure in the same run,
down from 2.9x). Times depend on the machine and its load: compare engines
only within one run.

## The change of scale (exact vs raster)

Since `8fbfc1f` a collision is **a pair of score elements whose real ink
overlaps** by at least 0.04 square staff spaces (glyph outlines, paths and
text glyphs from the display list on flutter_notemus' side, the classified
SVG on Verovio's, sampled the same way for both). The raster scale of the
first release (connected regions of at least 4 pixels where two ink layers
overlap) is still reported for one release, so older numbers can be
compared; the history of this file at `8fbfc1f` explains how the two differ
by category.

## Top engraving problems, ranked

Totals are exact collisions over all 570 files (flutter_notemus vs Verovio).
The "Where to look" lists below name the worst places of each kind.

1. **Articulations on the notes they belong to.** 605 collisions involve an
   articulation, against 85 for Verovio: notehead/articulation 519 vs 54
   (the busiest pair of all), rest/articulation 29 vs 7, stem/articulation
   26 vs 2, beam/articulation 21 vs 6. Most are a staccato or accent of a
   chord drawn on one of the chord's own noteheads; some sit on a notehead
   of the other voice.
2. **Ink on barlines.** 295 collisions involve a barline (Verovio 55):
   notehead/barline 104 vs 0, rest/barline 79 vs 0, dynamic/barline 69 vs 25,
   text/barline 34 vs 29, accidental/barline 9 vs 0. The first or last event
   of a measure, or a mark there, reaches the barline.
3. **Line breaking and even spacing.** 5,147 systems against 4,460 at the
   same width (1.15x, from 1.62x), and equal durations still get unequal room
   (median CV 0.142 vs 0.124). The files with explicit breaks
   (`52a-PageLayout`, `52b-Breaks`) and multi-measure rests
   (`02c-Rests-MultiMeasureRests`) head the system-count list.
4. **Rests against stems.** stem/rest 70 vs 27. notehead/rest is now below
   Verovio (146 vs 478), but concentrated: one song (`Geheimes Flüstern hier
   und dort`) has 40 of them.
5. **Speed.** Parse + layout takes 4.04 ms per measure against Verovio's
   2.36 ms; layout alone 1.70 ms, of which vertical spacing takes 67.5 %
   (32.8 s over the corpus), measuring the measures 18.5 % and fitting the
   systems 13.7 %.

Slurs (375 vs 710), rests (361 vs 583), accidentals (123 vs 284), dynamics
(105 vs 214) and text (55 vs 185) are below Verovio's counts. Chord symbols
(`harmony`, a layer added with #114) have no collision.

## Run time

The exact method paints each score once instead of eleven times.

| Run | Verovio phase | flutter_notemus phase | crop pictures | total |
|---|---:|---:|---:|---:|
| first baseline, raster, laptop (8 jobs, 4 shards) | 253 s | 577 s | – | ~14 min |
| `--method exact`, quiet laptop (`2616ce0`, 3 jobs, 2 shards) | 192 s | 108 s | 73 s | 6 min 28 s |
| `--method both`, quiet laptop (`2616ce0`, 3 jobs, 2 shards) | 293 s | 410 s | 74 s | 13 min |
| `--method both`, `8fbfc1f`, laptop shared with other benches | 445 s | 1,663 s | 169 s | 38 min |
| `--method both`, this report, GitHub Actions (4 jobs, 2 shards) | 188 s | 441 s | – | 11 min 26 s |

## Full report (`--method both`)

Run 2026-12-12 on `815edc1`, full corpus (570 files), 10 px per staff space, page width 111.1 staff spaces, Verovio 6.4.1-fbe8f46.

### Headline

| Metric | flutter_notemus | Verovio |
|---|---:|---:|
| Files engraved without error | 570/570 (100.0%) | 570/570 (100.0%) |
| Note agreement with the other engine's reading (pitch + written duration) | 0.9912 mean over 570 files | reference |
| Files read identically (every note) | 561/570 | reference |
| Same measure count | 560/570 | reference |
| Collisions per system (exact: element pairs whose ink overlaps) | 0.32 | 0.36 |
| Systems with at least one collision (exact) | 14.9% | 16.3% |
| Files with no collision (exact) | 322/570 | 324/570 |
| Collisions between elements of two different staves (exact) | 63 | 97 |
| Collisions per system (raster: overlapping pixel regions, the scale before this release) | 0.44 | 0.54 |
| Systems with at least one collision (raster) | 17.3% | 19.7% |
| Files with no collision (raster) | 312/570 | 310/570 |
| Collisions between elements of two different staves (raster) | 0 | 0 |
| Spacing: duration/space rank correlation (median file) | 0.67 | 0.61 |
| Spacing: same duration, unequal space (median CV) | 0.142 | 0.124 |
| Onset columns at or left of the previous one | 90 of 105946 | 304 of 121954 |
| Systems, same page width (total) | 5147 | 4460 |
| Files whose music is wider than the page (> 102%) | 0 (median width 111.1 sp) | n/a |
| Pages at the same page format (A4-equivalent, 159.4 sp tall; vertical spacing adaptive) | 2170 | n/a |
| Music height, first top line to last bottom line (total sp, 565 files) | 182285.3 | 160546.3 |
| Layout time per measure, median (p90) | 1.70 ms (3.51) | see next row |
| Parse + layout time per measure, median (p90) | 4.04 ms (7.78) | 2.36 ms (4.29) |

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

### Collisions by category

Each collision counts once for each of its two categories.

| Category | notemus exact | Verovio exact | notemus raster | Verovio raster |
|---|---:|---:|---:|---:|
| notehead | 1143 | 910 | 1561 | 1097 |
| articulation | 605 | 85 | 819 | 118 |
| slur | 375 | 710 | 368 | 1115 |
| rest | 361 | 583 | 579 | 773 |
| barline | 295 | 55 | 332 | 34 |
| accidental | 123 | 284 | 162 | 606 |
| stem | 121 | 100 | 236 | 233 |
| beam | 119 | 93 | 287 | 234 |
| dynamic | 105 | 214 | 105 | 310 |
| text | 55 | 185 | 21 | 315 |
| clefkey | 12 | 4 | 18 | 8 |
| harmony | 0 | 1 | 0 | 1 |

### Collisions by category pair

| Pair | notemus exact | Verovio exact | notemus raster | Verovio raster |
|---|---:|---:|---:|---:|
| notehead/articulation | 519 | 54 | 707 | 69 |
| notehead/slur | 279 | 309 | 275 | 351 |
| notehead/rest | 146 | 478 | 213 | 582 |
| notehead/barline | 104 | 0 | 143 | 4 |
| rest/barline | 79 | 0 | 122 | 2 |
| stem/rest | 70 | 27 | 153 | 86 |
| dynamic/barline | 69 | 25 | 58 | 8 |
| notehead/beam | 48 | 7 | 159 | 18 |
| accidental/slur | 40 | 240 | 42 | 541 |
| text/barline | 34 | 29 | 5 | 19 |
| accidental/notehead | 31 | 8 | 44 | 10 |
| rest/articulation | 29 | 7 | 27 | 9 |
| accidental/beam | 27 | 20 | 42 | 22 |
| rest/slur | 27 | 65 | 29 | 84 |
| stem/articulation | 26 | 2 | 44 | 10 |
| beam/articulation | 21 | 6 | 36 | 6 |
| accidental/stem | 13 | 7 | 21 | 13 |
| notehead/dynamic | 13 | 4 | 15 | 3 |
| dynamic/slur | 13 | 63 | 17 | 77 |
| accidental/barline | 9 | 0 | 4 | 0 |
| beam/rest | 9 | 3 | 26 | 4 |
| beam/clefkey | 8 | 2 | 11 | 2 |
| articulation/slur | 8 | 3 | 5 | 6 |
| slur/text | 8 | 30 | 0 | 56 |
| stem/dynamic | 5 | 47 | 10 | 64 |
| beam/text | 4 | 13 | 9 | 61 |
| stem/text | 4 | 16 | 4 | 57 |
| stem/clefkey | 3 | 1 | 4 | 3 |
| dynamic/text | 3 | 29 | 1 | 32 |
| beam/dynamic | 2 | 42 | 4 | 121 |
| notehead/text | 2 | 49 | 2 | 58 |
| accidental/articulation | 2 | 0 | 0 | 0 |
| accidental/rest | 1 | 1 | 9 | 4 |
| notehead/clefkey | 1 | 1 | 3 | 2 |
| articulation/dynamic | 0 | 3 | 0 | 4 |
| text/clefkey | 0 | 0 | 0 | 1 |
| harmony/barline | 0 | 1 | 0 | 1 |
| accidental/dynamic | 0 | 1 | 0 | 1 |
| articulation/text | 0 | 10 | 0 | 14 |
| accidental/text | 0 | 7 | 0 | 15 |
| rest/text | 0 | 2 | 0 | 2 |

### Where flutter_notemus' layout time goes

Sum over every file, from `GrandStaffPainter.layoutTimings`. The display-list recording that every measurement reads took 35.3 s in all.

| Stage | Time (s) | Share |
|---|---:|---:|
| verticalSpacing | 32.8 | 67.5% |
| measuring | 9.0 | 18.5% |
| fitting | 6.7 | 13.7% |
| breaking | 0.1 | 0.1% |
| finishing | 0.0 | 0.1% |
| hidingEmptyStaves | 0.0 | 0.0% |

### Where to look (condensed)

The three largest exact overlaps of the twelve busiest pairs. The full list (20 per pair, with a cropped picture of each) is in the `report/` of every bench run and in the `engraving-bench-*` artifact of the CI run.

#### notehead/articulation (519 in all)

1. `Chaminade,_Cécile/_/Avril_s’éveille`, m. 13, beat 1, staff 2, system 4: notehead of chord `chord-80` (part 2, staff 2, m. 13, beat 1) x articulation of chord `chord-80` (part 2, staff 2, m. 13, beat 1), 0.25 sp².
2. `Kralik,_Mathilde/Blumenlieder/5_Rosen`, m. 71, beat 3, staff 3, system 16: notehead of chord `chord-235` (part 2, staff 3, m. 71, beat 3) x articulation of chord `chord-235` (part 2, staff 3, m. 71, beat 3), 0.23 sp².
3. `Holmès,_Augusta_Mary_Anne/Contes_divins/6_Les_moutons_des_anges`, m. 20, beat 1, staff 3, system 7: notehead of chord `chord-82` (part 2, staff 3, m. 20, beat 1) x articulation of chord `chord-82` (part 2, staff 3, m. 20, beat 1), 0.23 sp².

#### notehead/slur (279 in all)

1. `Holmès,_Augusta_Mary_Anne/Contes_divins/2_Les_lys_bleus`, m. 45, beat 1, staff 3, system 15: notehead of tuplet `tuplet-54` (part 2, staff 3, m. 45, beat 1) x slur of slur `slur-48` (part 2, staff 3), 0.52 sp².
2. `Wolf,_Hugo/Eichendorff-Lieder/09_Der_Schreckenberger`, m. 23, beat 1, staff 2, system 7: notehead of tuplet `tuplet-7` (part 2, staff 2, m. 23, beat 1) x slur of slur `slur-30` (part 2, staff 2), 0.40 sp².
3. `Schumann,_Clara/_/Lorelei`, m. 30, beat 6, staff 2, system 10: notehead of chord `chord-243` (part 2, staff 2, m. 30, beat 6) x slur of slur `slur-47` (part 2, staff 2), 0.34 sp².

#### notehead/rest (146 in all)

1. `Chaminade,_Cécile/_/Chanson_espagnole`, m. 23, beat 1.5, staff 3, system 9: notehead of chord `chord-58` (part 2, staff 3, m. 23, beat 1.5) x rest of rest `rest-93` (part 2, staff 3, m. 23, beat 1.5), 0.59 sp².
2. `Wolf,_Hugo/Eichendorff-Lieder/06_Der_Soldat_II`, m. 11, beat 1, staff 3, system 4: notehead of chord `chord-131` (part 2, staff 3, m. 11, beat 1) x rest of rest `rest-40` (part 2, staff 3, m. 11, beat 1), 0.56 sp².
3. `Schumann,_Robert/Frauenliebe_und_Leben,_Op.42/5_Helft_mir,_ihr_Schwestern`, m. 6, beat 2, staff 2, system 2: notehead of beam `beam-78` (part 2, staff 2) x rest of rest `rest-5` (part 2, staff 2, m. 6, beat 2), 0.53 sp².

#### notehead/barline (104 in all)

1. `Coleridge-Taylor,_Samuel/6_Sorrow_Songs,_Op.57/5_Unmindful_of_the_Roses`, m. 17, beat 3, staff 2, system 6: notehead of chord `chord-107` (part 2, staff 2, m. 17, beat 3) x barline of barline `barline-76` (part 2, staff 2), 0.67 sp².
2. `Holmès,_Augusta_Mary_Anne/Les_Heures/2_L’Heure_d’Or`, m. 28, beat 3, staff 2, system 12: notehead of chord `chord-220` (part 2, staff 2, m. 28, beat 3) x barline of barline `barline-130` (part 2, staff 2), 0.67 sp².
3. `Lang,_Josephine/6_Lieder,_Op.26/3_Du_denkst_an_mich_so_selten`, m. 69, beat 1, staff 2, system 12: notehead of chord `chord-248` (part 2, staff 2, m. 69, beat 1) x barline of barline `barline-296` (part 2, staff 2), 0.56 sp².

#### rest/barline (79 in all)

1. `Coleridge-Taylor,_Samuel/6_Sorrow_Songs,_Op.57/5_Unmindful_of_the_Roses`, m. 34, beat 3, staff 2, system 11: rest of rest `rest-84` (part 2, staff 2, m. 34, beat 3) x barline of barline `barline-147` (part 2, staff 2), 0.33 sp².
2. `Jaëll,_Marie/4_Mélodies/3_Les_petits_oiseaux`, m. 26, beat 5, staff 3, system 15: rest of rest `rest-272` (part 2, staff 3, m. 26, beat 5) x barline of barline `barline-121` (part 2, staff 3), 0.33 sp².
3. `Kinkel,_Johanna/6_Lieder,_Op.15/5_Rette_Vater,_dein_geliebtes_Kind!`, m. 16, beat 2, staff 2, system 4: rest of rest `rest-11` (part 2, staff 2, m. 16, beat 2) x barline of barline `barline-66` (part 2, staff 2), 0.33 sp².

#### stem/rest (70 in all)

1. `Coleridge-Taylor,_Samuel/6_Sorrow_Songs,_Op.57/3_Oh,_Roses_for_the_flush_of_youth`, m. 57, beat 1, staff 3, system 15: stem of chord `chord-196` (part 2, staff 3, m. 57, beat 1) x rest of rest `rest-92` (part 2, staff 3, m. 57, beat 1), 0.26 sp².
2. `Schumann,_Clara/_/Lorelei`, m. 49, beat 4, staff 3, system 17: stem of chord `chord-339` (part 2, staff 3, m. 49, beat 4) x rest of rest `rest-136` (part 2, staff 3, m. 49, beat 4), 0.23 sp².
3. `Lang,_Josephine/6_Lieder,_Op.26/1_Wiegenlied`, m. 27, beat 2.5, staff 2, system 5: stem of note `note-249` (part 2, staff 2, m. 27, beat 2.5) x rest of rest `rest-128` (part 2, staff 2, m. 27, beat 2.5), 0.23 sp².

#### dynamic/barline (69 in all)

1. `Lang,_Josephine/6_Lieder,_Op.10/1_Gedenkst_du_mein`, m. 69, beat 1, staff 2, system 11: dynamic of dynamic `dynamic-45` (part 2, staff 2, m. 69, beat 1) x barline of barline `barline-293` (part 2, staff 2), 0.37 sp².
2. `Burleigh,_Harry_Thacker/_/Nobody_Knows_de_Trouble_I’ve_Seen`, m. 44, beat 1, staff 3, system 14: dynamic of dynamic `dynamic-58` (part 2, staff 3, m. 44, beat 1) x barline of barline `barline-190` (part 2, staff 3), 0.21 sp².
3. `White,_Maude_Valérie/3_Little_Songs/3_Let_Us_Forget`, m. 41, beat 1, staff 2, system 7: dynamic of dynamic `dynamic-27` (part 2, staff 2, m. 41, beat 1) x barline of barline `barline-173` (part 2, staff 2), 0.15 sp².

#### notehead/beam (48 in all)

1. `Zumsteeg,_Emilie/6_Lieder,_Op.4/5_Der_Sternenhimmel`, m. 11, beat 2, staff 2, system 3: notehead of tuplet `tuplet-30` (part 2, staff 2, m. 11, beat 2) x beam of beam `beam-19` (part 2, staff 2), 0.88 sp².
2. `Schumann,_Robert/Dichterliebe,_Op.48/08_Und_wüssten’s_die_Blumen`, m. 33, beat 1.167, staff 3, system 11: notehead of tuplet `tuplet-6` (part 2, staff 3, m. 33, beat 1.167) x beam of beam `beam-193` (part 2, staff 3), 0.79 sp².
3. `Schumann,_Robert/Dichterliebe,_Op.48/08_Und_wüssten’s_die_Blumen`, m. 35, beat 1.167, staff 3, system 12: notehead of tuplet `tuplet-15` (part 2, staff 3, m. 35, beat 1.167) x beam of beam `beam-200` (part 2, staff 3), 0.79 sp².

#### accidental/slur (40 in all)

1. `Burleigh,_Harry_Thacker/5_Songs_of_Laurence_Hope/5_Till_I_Wake`, m. 12, beat 1.5, staff 3, system 2: accidental of note `note-65` (part 2, staff 3, m. 12, beat 1.5) x slur of slur `slur-11` (part 2, staff 3), 0.27 sp².
2. `Viardot,_Pauline/6_Mélodies,_VWV_1133-11371176/5_Madrid,_VWV_1136`, m. 50, beat 2.25, staff 3, system 14: accidental of note `note-419` (part 2, staff 3, m. 50, beat 2.25) x slur of slur `slur-74` (part 2, staff 3), 0.17 sp².
3. `Schubert,_Franz/Op.59/2_Dass_sie_hier_gewesen`, m. 57, beat 2, staff 3, system 8: accidental of chord `chord-228` (part 2, staff 3, m. 57, beat 2) x slur of tie `tie-136` (part 2, staff 3), 0.17 sp².

#### text/barline (34 in all)

1. `Mahler,_Gustav/Kindertotenlieder/4_Oft_denk’_ich,_sie_sind_nur_ausgegangen`, m. 1, beat 1, staff 2, system 1: text of text `text-4` (part 2, staff 2, m. 1, beat 1) x barline of barline `barline-13` (part 1, staff 1), 0.10 sp².
2. `Burleigh,_Harry_Thacker/_/Ethiopia_Saluting_the_Colors`, m. 9, beat 0, staff 2, system 2: text of text `text-2` (part 2, staff 2, m. 9, beat 0) x barline of barline `barline-42` (part 2, staff 2), 0.09 sp².
3. `Mahler,_Gustav/Kindertotenlieder/5_In_diesem_Wetter`, m. 125, beat 1, staff 2, system 32: text of text `text-27` (part 2, staff 2, m. 125, beat 1) x barline of barline `barline-532` (part 2, staff 2), 0.08 sp².

#### accidental/notehead (31 in all)

1. `Schubert,_Franz/Op.59/2_Dass_sie_hier_gewesen`, m. 22, beat 2, staff 3, system 3: accidental of chord `chord-82` (part 2, staff 3, m. 22, beat 2) x notehead of chord `chord-81` (part 2, staff 3, m. 22, beat 1), 0.61 sp².
2. `Schumann,_Robert/Dichterliebe,_Op.48/09_Das_ist_ein_Flöten_und_Geigen`, m. 73, beat 2, staff 3, system 13: accidental of chord `chord-190` (part 2, staff 3, m. 73, beat 2) x notehead of chord `chord-189` (part 2, staff 3, m. 73, beat 1.75), 0.60 sp².
3. `Schubert,_Franz/_/An_die_Musik,_D.547`, m. 14, beat 4, staff 2, system 3: accidental of chord `chord-103` (part 2, staff 2, m. 14, beat 4) x notehead of chord `chord-102` (part 2, staff 2, m. 14, beat 3.5), 0.57 sp².

#### rest/articulation (29 in all)

1. `Schubert,_Franz/Die_schöne_Müllerin,_D.795/08_Morgengruß`, m. 17, beat 3, staff 2, system 3: rest of rest `rest-32` (part 2, staff 2, m. 17, beat 3) x articulation of note `note-105` (part 2, staff 2, m. 17, beat 3), 0.23 sp².
2. `Brahms,_Johannes/6_Songs,_Op.3/4_Lied_aus_dem_Gedicht_„Ivan“`, m. 37, beat 1, staff 3, system 10: rest of rest `rest-190` (part 2, staff 3, m. 37, beat 1) x articulation of chord `chord-154` (part 2, staff 3, m. 37, beat 1), 0.18 sp².
3. `Brahms,_Johannes/6_Songs,_Op.3/4_Lied_aus_dem_Gedicht_„Ivan“`, m. 5, beat 1, staff 3, system 2: rest of rest `rest-21` (part 2, staff 3, m. 5, beat 1) x articulation of chord `chord-30` (part 2, staff 3, m. 5, beat 1), 0.16 sp².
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
- `Chausson,_Ernest/7_Mélodies,_Op.2/3_Les_Papillons`: agreement 1.000; 59 measures differ; measures 64 vs 64; notes 977 vs 977; first bad: [{"measure": 0, "onlyOurs": [], "onlyTheirs": [], "rests": [3, 1]}]

#### Collisions (exact): most per system (flutter_notemus minus Verovio), largest overlaps

- `Schumann,_Clara/6_Lieder,_Op.23/3_Geheimes_Flüstern_hier_und_dort`: 5.0/system vs 1.2; top pairs: notehead/rest 40, notehead/slur 4, accidental/slur 3
  - m. 21, beat 1.75, staff 3, system 5: notehead of note `note-209` (part 2, staff 3, m. 21, beat 1.75) x rest of rest `rest-73` (part 2, staff 3, m. 21, beat 1.75), 0.45 sp²
  - m. 24, beat 1.75, staff 3, system 5: notehead of note `note-215` (part 2, staff 3, m. 24, beat 1.75) x rest of rest `rest-84` (part 2, staff 3, m. 24, beat 1.75), 0.45 sp²
  - m. 34, beat 1.75, staff 3, system 7: notehead of note `note-321` (part 2, staff 3, m. 34, beat 1.75) x rest of rest `rest-120` (part 2, staff 3, m. 34, beat 1.75), 0.45 sp²
- `43g-MultiStaff-PartSymbol.xml`: 3.0/system vs 0.0; top pairs: rest/barline 3
  - m. 2, beat 1, staff 2, system 1: rest of rest `rest-4` (part 1, staff 2, m. 2, beat 1) x barline of barline `barline-13` (part 1, staff 2), 0.09 sp²
  - m. 2, beat 1, staff 3, system 1: rest of rest `rest-6` (part 1, staff 3, m. 2, beat 1) x barline of barline `barline-13` (part 1, staff 3), 0.09 sp²
  - m. 2, beat 1, staff 4, system 1: rest of rest `rest-8` (part 1, staff 4, m. 2, beat 1) x barline of barline `barline-13` (part 1, staff 4), 0.09 sp²
- `Chausson,_Ernest/7_Mélodies,_Op.2/6_Hébé`: 3.0/system vs 0.1; top pairs: notehead/slur 37, beam/text 1, slur/text 1
  - m. 36, staff 2, system 12: slur of slur `slur-56` (part 2, staff 2) x text of melisma `melisma-34` (part 1, staff 1), 0.24 sp²
  - m. 11, staff 3, system 4: notehead of beam `beam-17` (part 2, staff 3) x slur of slur `slur-14` (part 2, staff 3), 0.21 sp²
  - m. 12, staff 3, system 4: notehead of beam `beam-17` (part 2, staff 3) x slur of slur `slur-15` (part 2, staff 3), 0.21 sp²
- `Schubert,_Franz/Die_schöne_Müllerin,_D.795/20_Des_Baches_Wiegenlied`: 3.5/system vs 0.7; top pairs: notehead/articulation 26, stem/rest 1, rest/barline 1
  - m. 10, beat 3, staff 2, system 3: notehead of note `note-179` (part 2, staff 2, m. 10, beat 3) x articulation of note `note-175` (part 2, staff 2, m. 10, beat 3), 0.21 sp²
  - m. 11, beat 3, staff 2, system 4: notehead of note `note-233` (part 2, staff 2, m. 11, beat 3) x articulation of note `note-229` (part 2, staff 2, m. 11, beat 3), 0.21 sp²
  - m. 14, beat 3, staff 2, system 5: notehead of chord `chord-5` (part 2, staff 2, m. 14, beat 3) x articulation of note `note-304` (part 2, staff 2, m. 14, beat 3), 0.21 sp²
- `Lang,_Josephine/3_Lieder,_Op.8/3_Ewige_Nähe`: 2.7/system vs 0.2; top pairs: accidental/beam 13, notehead/articulation 7, notehead/beam 3
  - m. 15, beat 3.5, staff 3, system 5: notehead of chord `chord-65` (part 2, staff 3, m. 15, beat 3.5) x beam of beam `beam-55` (part 2, staff 3), 0.54 sp²
  - m. 12, beat 5, staff 3, system 3: notehead of chord `chord-46` (part 2, staff 3, m. 12, beat 5) x beam of beam `beam-41` (part 2, staff 3), 0.30 sp²
  - m. 16, beat 3, staff 3, system 5: accidental of chord `chord-67` (part 2, staff 3, m. 16, beat 3) x beam of beam `beam-56` (part 2, staff 3), 0.26 sp²
- `45f-Repeats-InvalidEndings.xml`: 2.5/system vs 0.0; top pairs: rest/barline 5
  - m. 3, beat 1, staff 1, system 1: rest of rest `rest-3` (part 1, staff 1, m. 3, beat 1) x barline of barline `barline-20` (part 1, staff 1), 0.09 sp²
  - m. 4, beat 1, staff 1, system 1: rest of rest `rest-4` (part 1, staff 1, m. 4, beat 1) x barline of barline `barline-22` (part 1, staff 1), 0.09 sp²
  - m. 7, beat 1, staff 1, system 1: rest of rest `rest-7` (part 1, staff 1, m. 7, beat 1) x barline of barline `barline-26` (part 1, staff 1), 0.09 sp²
- `Coleridge-Taylor,_Samuel/6_Sorrow_Songs,_Op.57/5_Unmindful_of_the_Roses`: 2.3/system vs 0.0; top pairs: notehead/articulation 6, notehead/slur 6, notehead/rest 3
  - m. 33, beat 2, staff 3, system 11: notehead of chord `chord-219` (part 2, staff 3, m. 33, beat 2) x clefkey of clef `clef-4` (part 2, staff 3, m. 33, beat 3), 0.67 sp²
  - m. 17, beat 3, staff 2, system 6: notehead of chord `chord-107` (part 2, staff 2, m. 17, beat 3) x barline of barline `barline-76` (part 2, staff 2), 0.67 sp²
  - m. 34, beat 3, staff 2, system 11: rest of rest `rest-84` (part 2, staff 2, m. 34, beat 3) x barline of barline `barline-147` (part 2, staff 2), 0.33 sp²
- `45e-Repeats-Combination.xml`: 2.0/system vs 0.0; top pairs: rest/barline 2
  - m. 3, beat 1, staff 1, system 1: rest of rest `rest-3` (part 1, staff 1, m. 3, beat 1) x barline of barline `barline-19` (part 1, staff 1), 0.09 sp²
  - m. 8, beat 1, staff 1, system 1: rest of rest `rest-8` (part 1, staff 1, m. 8, beat 1) x barline of barline `barline-27` (part 1, staff 1), 0.09 sp²
- `Schumann,_Robert/Dichterliebe,_Op.48/01_Im_wunderschönen_Monat_Mai`: 3.2/system vs 1.2; top pairs: notehead/slur 12, accidental/notehead 2, stem/dynamic 2
  - m. 13, staff 3, system 3: notehead of beam `beam-35` (part 2, staff 3) x slur of slur `slur-27` (part 2, staff 3), 0.23 sp²
  - m. 16, staff 2, system 4: notehead of beam `beam-46` (part 2, staff 2) x slur of slur `slur-40` (part 2, staff 2), 0.23 sp²
  - m. 19, staff 3, system 5: notehead of beam `beam-63` (part 2, staff 3) x slur of slur `slur-47` (part 2, staff 3), 0.23 sp²
- `Chaminade,_Cécile/_/L’Idéal`: 2.1/system vs 0.1; top pairs: notehead/articulation 17, stem/articulation 2, rest/articulation 2
  - m. 12, beat 1, staff 2, system 4: notehead of chord `chord-58` (part 2, staff 2, m. 12, beat 1) x articulation of chord `chord-58` (part 2, staff 2, m. 12, beat 1), 0.23 sp²
  - m. 29, beat 1, staff 2, system 10: notehead of chord `chord-151` (part 2, staff 2, m. 29, beat 1) x articulation of chord `chord-151` (part 2, staff 2, m. 29, beat 1), 0.23 sp²
  - m. 14, beat 2.5, staff 2, system 5: notehead of chord `chord-77` (part 2, staff 2, m. 14, beat 2.5) x articulation of chord `chord-77` (part 2, staff 2, m. 14, beat 2.5), 0.23 sp²

#### Spacing: weakest duration/space correlation

- `71f-AllChordTypes.xml`: rho -0.22 vs Verovio 0.42; non-positive gaps 0
- `Wolf,_Hugo/Eichendorff-Lieder/05_Der_Soldat_I`: rho 0.12 vs Verovio 0.13; non-positive gaps 0
- `Wolf,_Hugo/Eichendorff-Lieder/07_Die_Zigeunerin`: rho 0.13 vs Verovio 0.55; non-positive gaps 0
- `Schubert,_Franz/Die_schöne_Müllerin,_D.795/03_Halt!`: rho 0.19 vs Verovio 0.37; non-positive gaps 0
- `Wolf,_Hugo/Eichendorff-Lieder/19_Die_Nacht`: rho 0.20 vs Verovio 0.34; non-positive gaps 0
- `Kinkel,_Johanna/6_Lieder,_Op.15/3_Wiegenlied`: rho 0.22 vs Verovio 0.23; non-positive gaps 0
- `Schumann,_Robert/Dichterliebe,_Op.48/07_Ich_grolle_nicht`: rho 0.23 vs Verovio 0.32; non-positive gaps 0
- `Schumann,_Robert/Dichterliebe,_Op.48/03_Die_Rose,_die_Lilie`: rho 0.23 vs Verovio 0.57; non-positive gaps 0
- `Wolf,_Hugo/Eichendorff-Lieder/03_Verschwiegene_Liebe`: rho 0.25 vs Verovio 0.28; non-positive gaps 0
- `Schubert,_Franz/_/An_die_Musik,_D.547`: rho 0.26 vs Verovio 0.73; non-positive gaps 0

#### System count: most systems relative to Verovio (same page width)

- `02c-Rests-MultiMeasureRests.xml`: 3 vs 1 systems; content width 111.1 sp for a 111.1 sp page
- `52a-PageLayout.xml`: 3 vs 1 systems; content width 111.1 sp for a 111.1 sp page
- `52b-Breaks.xml`: 3 vs 1 systems; content width 111.1 sp for a 111.1 sp page
- `Reichardt,_Louise/Zwölf_Gesänge,_Op.3/10_Der_Mond`: 8 vs 4 systems; content width 111.1 sp for a 111.1 sp page
- `23b-Tuplets-Styles.xml`: 4 vs 2 systems; content width 111.1 sp for a 111.1 sp page
- `23c-Tuplet-Display-NonStandard.xml`: 2 vs 1 systems; content width 111.1 sp for a 111.1 sp page
- `31d-Directions-Compounds.xml`: 2 vs 1 systems; content width 111.1 sp for a 111.1 sp page
- `41i-PartNameDisplay-Override.xml`: 2 vs 1 systems; content width 111.1 sp for a 111.1 sp page
- `41k-PartName-Print.xml`: 2 vs 1 systems; content width 111.1 sp for a 111.1 sp page
- `41l-GroupNameDisplay-Override.xml`: 2 vs 1 systems; content width 111.1 sp for a 111.1 sp page

#### Speed: slowest layout per measure

- `43b-MultiStaff-DifferentKeys.xml`: 16.2 ms/measure (1 measures) vs Verovio 3.48
- `Chaminade,_Cécile/_/L'été`: 11.4 ms/measure (147 measures) vs Verovio 4.14
- `Chaminade,_Cécile/_/L’été`: 11.2 ms/measure (147 measures) vs Verovio 3.66
- `Schubert,_Franz/Op.52/6_Ellens_Gesang_III,_D.839_(Ave_Maria)`: 8.8 ms/measure (17 measures) vs Verovio 5.61
- `71c-ChordsFrets.xml`: 8.0 ms/measure (2 measures) vs Verovio 1.82
- `Wolf,_Hugo/Eichendorff-Lieder/07_Die_Zigeunerin`: 7.4 ms/measure (47 measures) vs Verovio 6.54
- `Wolf,_Hugo/Eichendorff-Lieder/16_Liebesglück`: 5.8 ms/measure (24 measures) vs Verovio 7.90
- `Schumann,_Clara/6_Lieder,_Op.23/2_An_einem_lichten_Morgen`: 5.7 ms/measure (39 measures) vs Verovio 4.42
- `Schumann,_Robert/Dichterliebe,_Op.48/08_Und_wüssten’s_die_Blumen`: 5.6 ms/measure (38 measures) vs Verovio 4.89
- `Franz,_Robert/6_Gesänge,_Op.14/6_Frage_nicht`: 5.6 ms/measure (20 measures) vs Verovio 4.78

### Corpus

- **OpenScore Lieder Corpus (MusicXML conversion in When in Rome)**: 404 files, `MarkGotham/When-in-Rome` at `1c61fe41b8c2`, licence CC0-1.0 (https://github.com/OpenScore/Lieder/blob/main/LICENSE.txt). The scores are the OpenScore Lieder Corpus, released under CC0 (https://github.com/OpenScore/Lieder/blob/main/LICENSE.txt). When in Rome converted them from MuseScore to compressed MusicXML; its own CC BY-SA 4.0 covers its analyses and code, not the scores, and a format conversion adds no authorship. The files are downloaded at run time and never committed.
- **Unofficial MusicXML test suite (LilyPond)**: 166 files, `lilypond/lilypond` at `7fcf8038a1d3`, licence MIT (https://github.com/lilypond/lilypond/blob/7fcf8038a1d338a5508bbf2f3ed8e7cabcd50b70/input/regression/musicxml/00-Introduction.itexi). Reinhold Kainhofer's unofficial MusicXML test suite, distributed with LilyPond under the MIT license (see input/regression/musicxml/00-Introduction.itexi, 'License of the test suite'). Downloaded at run time and never committed.

Timings: Verovio phase 187.7 s, flutter_notemus phase 440.8 s (2 parallel `flutter test` processes, 4 jobs).
