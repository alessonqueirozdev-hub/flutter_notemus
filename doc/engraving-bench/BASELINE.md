# Engraving benchmark: baseline

The numbers every engraving PR is measured against. Produced by
[`tool/engraving_bench`](../../tool/engraving_bench/README.md) on the full corpus
(570 MusicXML files: 404 OpenScore Lieder, CC0; 166 LilyPond MusicXML test
suite files, MIT), flutter_notemus at `master` `7830081` with the exact bench
(`2616ce0`, which changes no layout), against the pinned `verovio==6.4.1` pip
package, with **both collision methods** (`--method both`). Run it again with:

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

## The change of scale (exact vs raster)

Until this baseline, a collision was a connected region of at least 4 pixels
(10 px per staff space) where two ink layers overlapped, flutter_notemus'
layers coming from eleven paints with single-category themes. Now a collision
is **a pair of score elements whose real ink overlaps** by at least 0.04
square staff spaces: glyph outlines, paths and text glyphs from the display
list on flutter_notemus' side, the classified SVG on Verovio's, measured the
same way for both (centre sampling at 20 px per staff space). Each collision
names the two elements, with part, staff, measure and beat.

| Collisions per system | flutter_notemus | Verovio | ratio |
|---|---:|---:|---:|
| raster (the old scale) | 6.07 | 0.54 | 11x |
| exact (the new scale) | 5.92 | 0.36 | 16x |

Totals over the corpus: 42,863 vs 1,612 exact, 43,922 vs 2,422 raster.
Verovio's raster numbers are exactly those of the previous baseline (the SVG
side did not change), which checks the raster method was kept as it was;
flutter_notemus' raster figure moved from 6.45 to 6.07 with the engraving work
merged since `96abc19`.

Why the scales differ, by category:

* **Text goes up** (12,067 exact vs 7,201 raster on flutter_notemus' side):
  small lyric text lost most of its strokes to the 50 % coverage threshold of
  the raster masks, so dynamics on lyrics (dynamic/text 4,024 vs 1,055) and
  slurs through lyrics (slur/text 1,509 vs 373) were under-counted.
* **Most other pairs go down a little**: a dynamic touching three noteheads of
  one chord is one collision (the chord's noteheads are one unit), and
  near-misses that the raster's anti-aliased edges merged no longer count.
* **Verovio goes down more** (0.54 → 0.36): the raster method filled its
  shapes with PIL, which includes the outline and fattens ink by about a
  pixel, while flutter_notemus' masks were thresholded at 50 % coverage. Both
  engines are now sampled the same way, so the comparison is fairer, and the
  gap is wider than the raster scale said.

## Top engraving problems, ranked

Totals are exact collisions over all 570 files (flutter_notemus vs Verovio).
The "Where to look" lists below name the worst places of each kind.

1. **Dynamics are placed without looking at the notes or the lyrics.**
   17,790 collisions involve a dynamic or hairpin, against 214 for Verovio:
   on noteheads (5,918 vs 4), on lyrics and other text (4,024 vs 29), through
   slurs (3,363 vs 63), on stems (2,183 vs 47), on beams (920 vs 42), on
   accidentals (690 vs 1). Dynamics need a skyline below/above the staff.
2. **Slurs and ties run through noteheads and lyrics.** 12,408 collisions
   involve a slur or tie (Verovio 710): notehead/slur 6,107 vs 309, slur/text
   1,509 vs 30, accidental/slur 666 vs 240, rest/slur 590 vs 65.
3. **Beams collide with text and noteheads.** 8,033 collisions involve a beam
   (Verovio 93): beam/text 3,452 vs 13, notehead/beam 2,862 vs 7, beam/rest
   405 vs 3.
4. **Line breaking.** flutter_notemus needs 1.62x the systems Verovio needs at
   the same width (7,236 vs 4,460): spacing looser than Verovio's.
5. **Polyphony: voices off the shared grid, rests not displaced.** 2,227 onset
   columns are drawn at or left of the previous one (Verovio 304); equal
   durations get unequal room (median CV 0.156 vs 0.124). notehead/rest 2,065
   vs 478, stem/rest 1,167 vs 27.

Also worth a ticket: **text without a skyline** (stem/text 1,856 vs 16,
notehead/text 847 vs 49), and **MusicXML import is the slow half** of the
time (layout 0.77 ms per measure, parse + layout 3.57 ms against Verovio's
2.36 ms; machine-dependent, compare only runs in the same environment).
Inside layout, measuring the measures for the line breaker takes 56 % and
fitting the systems 44 %.

## Run time

The exact method paints each score once instead of eleven times. On the same
8-core laptop, shared with other sessions' runs, with 3 jobs and 2 shards:

| Run | Verovio phase | flutter_notemus phase | crop pictures | total |
|---|---:|---:|---:|---:|
| previous baseline, raster (8 jobs, 4 shards) | 253 s | 577 s | – | ~14 min |
| `--method exact` | 192 s | 108 s | 73 s | 6 min 28 s |
| `--method both` (this report) | 293 s | 410 s | 74 s | 13 min |

## Full report (`--method both`)

### Headline

| Metric | flutter_notemus | Verovio |
|---|---:|---:|
| Files engraved without error | 570/570 (100.0%) | 570/570 (100.0%) |
| Note agreement with the other engine's reading (pitch + written duration) | 0.9912 mean over 570 files | reference |
| Files read identically (every note) | 559/570 | reference |
| Same measure count | 560/570 | reference |
| Collisions per system (exact: element pairs whose ink overlaps) | 5.92 | 0.36 |
| Systems with at least one collision (exact) | 82.6% | 16.3% |
| Files with no collision (exact) | 152/570 | 324/570 |
| Collisions per system (raster: overlapping pixel regions, the scale before this release) | 6.07 | 0.54 |
| Systems with at least one collision (raster) | 78.9% | 19.7% |
| Files with no collision (raster) | 155/570 | 310/570 |
| Spacing: duration/space rank correlation (median file) | 0.62 | 0.61 |
| Spacing: same duration, unequal space (median CV) | 0.156 | 0.124 |
| Onset columns at or left of the previous one | 2227 of 107337 | 304 of 121954 |
| Systems, same page width (total) | 7236 | 4460 |
| Files whose music is wider than the page (> 102%) | 0 (median width 111.1 sp) | n/a |
| Layout time per measure, median (p90) | 0.77 ms (1.66) | see next row |
| Parse + layout time per measure, median (p90) | 3.57 ms (6.70) | 2.36 ms (5.05) |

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
| notehead | 19557 | 910 | 21830 | 1097 |
| dynamic | 17790 | 214 | 19016 | 310 |
| slur | 12408 | 710 | 13452 | 1115 |
| text | 12067 | 186 | 7201 | 316 |
| beam | 8033 | 93 | 9347 | 234 |
| stem | 5523 | 100 | 6583 | 233 |
| rest | 4752 | 583 | 4513 | 773 |
| accidental | 2519 | 284 | 2672 | 606 |
| articulation | 1417 | 85 | 1535 | 118 |
| barline | 1378 | 55 | 1257 | 34 |
| clefkey | 282 | 4 | 438 | 8 |

### Collisions by category pair

| Pair | notemus exact | Verovio exact | notemus raster | Verovio raster |
|---|---:|---:|---:|---:|
| notehead/slur | 6107 | 309 | 6715 | 351 |
| notehead/dynamic | 5918 | 4 | 6815 | 3 |
| dynamic/text | 4024 | 29 | 1055 | 32 |
| beam/text | 3452 | 13 | 2921 | 61 |
| dynamic/slur | 3363 | 63 | 5094 | 77 |
| notehead/beam | 2862 | 7 | 3797 | 18 |
| stem/dynamic | 2183 | 47 | 3218 | 64 |
| notehead/rest | 2065 | 478 | 1671 | 582 |
| stem/text | 1856 | 16 | 1689 | 57 |
| slur/text | 1509 | 30 | 373 | 56 |
| stem/rest | 1167 | 27 | 1178 | 86 |
| beam/dynamic | 920 | 42 | 1471 | 121 |
| notehead/text | 847 | 49 | 938 | 58 |
| notehead/articulation | 748 | 54 | 928 | 69 |
| accidental/dynamic | 690 | 1 | 713 | 1 |
| accidental/slur | 666 | 240 | 571 | 541 |
| notehead/barline | 603 | 0 | 471 | 4 |
| rest/slur | 590 | 65 | 554 | 84 |
| beam/rest | 405 | 3 | 538 | 4 |
| dynamic/barline | 343 | 25 | 346 | 8 |
| accidental/notehead | 341 | 8 | 393 | 10 |
| accidental/beam | 327 | 20 | 486 | 22 |
| articulation/dynamic | 237 | 3 | 222 | 4 |
| accidental/rest | 230 | 1 | 223 | 4 |
| text/barline | 219 | 30 | 151 | 20 |
| articulation/slur | 173 | 3 | 145 | 6 |
| rest/barline | 157 | 0 | 240 | 2 |
| accidental/stem | 150 | 7 | 185 | 13 |
| articulation/text | 102 | 10 | 20 | 14 |
| stem/clefkey | 100 | 1 | 205 | 3 |
| stem/articulation | 67 | 2 | 108 | 10 |
| notehead/clefkey | 66 | 1 | 102 | 2 |
| rest/dynamic | 57 | 0 | 45 | 0 |
| accidental/barline | 56 | 0 | 49 | 0 |
| dynamic/clefkey | 55 | 0 | 37 | 0 |
| beam/articulation | 54 | 6 | 97 | 6 |
| accidental/text | 52 | 7 | 43 | 15 |
| rest/clefkey | 45 | 0 | 49 | 0 |
| rest/articulation | 31 | 7 | 9 | 9 |
| beam/clefkey | 13 | 2 | 37 | 2 |
| accidental/articulation | 5 | 0 | 6 | 0 |
| rest/text | 5 | 2 | 6 | 2 |
| accidental/clefkey | 2 | 0 | 3 | 0 |
| text/clefkey | 1 | 0 | 5 | 1 |

### Where flutter_notemus' layout time goes

Sum over every file, from `GrandStaffPainter.layoutTimings`. The display-list recording that every measurement reads took 31.0 s in all.

| Stage | Time (s) | Share |
|---|---:|---:|
| measuring | 11.9 | 57.0% |
| fitting | 8.9 | 42.6% |
| finishing | 0.0 | 0.2% |
| breaking | 0.0 | 0.2% |
| hidingEmptyStaves | 0.0 | 0.0% |

### Where to look (condensed)

The three largest exact overlaps of the twelve busiest pairs. The full list (20 per pair, with a cropped picture of each) is in the `report/` of every bench run and in the `engraving-bench-*` artifact of the weekly CI run.

#### notehead/slur (6107 in all)

1. `Holmès,_Augusta_Mary_Anne/Contes_divins/1_L’aubépine_de_Saint_Patrick`, m. 13, beat 2, staff 3, system 5: notehead of tuplet `tuplet-18` (part 3, staff 3, m. 13, beat 2) x slur of tie `tie-53` (part 2, staff 2), 0.69 sp².
2. `Chausson,_Ernest/7_Mélodies,_Op.2/5_Sérénade_italienne`, m. 9, beat 1, staff 2, system 5: notehead of tuplet `tuplet-24` (part 2, staff 2, m. 9, beat 1) x slur of tie `tie-8` (part 2, staff 2), 0.53 sp².
3. `Jaëll,_Marie/4_Mélodies/2_Éternel_amour`, m. 31, beat 4, staff 3, system 14: notehead of tuplet `tuplet-96` (part 2, staff 3, m. 31, beat 4) x slur of slur `slur-68` (part 2, staff 2), 0.52 sp².

#### notehead/dynamic (5918 in all)

1. `Schubert,_Franz/Schwanengesang,_D.957/05_Aufenthalt`, m. 119, beat 3, staff 2, system 41: notehead of tuplet `tuplet-311` (part 2, staff 2, m. 119, beat 3) x dynamic of dynamic `dynamic-75` (part 2, staff 2, m. 119, beat 3), 0.90 sp².
2. `Schubert,_Franz/Schwanengesang,_D.957/05_Aufenthalt`, m. 15, beat 2, staff 2, system 6: notehead of tuplet `tuplet-29` (part 2, staff 2, m. 15, beat 2) x dynamic of dynamic `dynamic-7` (part 2, staff 2, m. 15, beat 2), 0.88 sp².
3. `Schubert,_Franz/Die_schöne_Müllerin,_D.795/17_Die_böse_Farbe`, m. 63, beat 1, staff 3, system 32: notehead of tuplet `tuplet-203` (part 2, staff 3, m. 63, beat 1) x dynamic of dynamic `dynamic-33` (part 2, staff 3, m. 63, beat 1), 0.83 sp².

#### dynamic/text (4024 in all)

1. `Chaminade,_Cécile/_/Plaintes_d’amour`, m. 38, beat 1, staff 1, system 24: dynamic of dynamic `dynamic-81` (part 1, staff 1, m. 38, beat 1) x text of melisma `melisma-70` (part 1, staff 1), 2.52 sp².
2. `Chaminade,_Cécile/_/Ritournelle`, m. 47, beat 1, staff 1, system 18: dynamic of dynamic `dynamic-48` (part 1, staff 1, m. 47, beat 1) x text of melisma `melisma-52` (part 1, staff 1), 1.24 sp².
3. `Chaminade,_Cécile/_/Chanson_Groënlandaise`, m. 17, beat 1, staff 1, system 6: dynamic of dynamic `dynamic-4` (part 1, staff 1, m. 17, beat 1) x text of melisma `melisma-16` (part 1, staff 1), 0.95 sp².

#### beam/text (3452 in all)

1. `Wolf,_Hugo/Eichendorff-Lieder/07_Die_Zigeunerin`, m. 45, staff 1, system 39: beam of beam `beam-424` (part 1, staff 1) x text of melisma `melisma-115` (part 1, staff 1), 6.25 sp².
2. `Mayer,_Emilie/3_Lieder,_Op.7/3_Wenn_der_Abendstern_die_Rosen`, m. 11, staff 1, system 6: beam of beam `beam-34` (part 1, staff 1) x text of melisma `melisma-16` (part 1, staff 1), 4.45 sp².
3. `Paradis,_Maria_Theresia_von/12_Lieder,_1786/01_An_das_Klavier`, m. 13, beat 3, staff 2, system 5: beam of beam `beam-37` (part 2, staff 2) x text of text `text-13` (part 2, staff 2, m. 13, beat 3), 2.68 sp².

#### dynamic/slur (3363 in all)

1. `Viardot,_Pauline/6_Mélodies,_VWV_1133-11371176/5_Madrid,_VWV_1136`, m. 50, beat 1, staff 3, system 20: dynamic of dynamic `dynamic-50` (part 2, staff 3, m. 50, beat 1) x slur of slur `slur-46` (part 2, staff 3), 4.47 sp².
2. `Chaminade,_Cécile/_/Aubade`, m. 32, beat 1, staff 2, system 14: dynamic of dynamic `dynamic-38` (part 2, staff 2, m. 32, beat 1) x slur of slur `slur-25` (part 2, staff 2), 4.13 sp².
3. `Schubert,_Franz/Winterreise,_D.911/17_Im_Dorfe`, m. 37, beat 1, staff 3, system 32: dynamic of dynamic `dynamic-36` (part 2, staff 3, m. 37, beat 1) x slur of slur `slur-71` (part 2, staff 3), 3.70 sp².

#### notehead/beam (2862 in all)

1. `Schubert,_Franz/Die_schöne_Müllerin,_D.795/17_Die_böse_Farbe`, m. 3, beat 1, staff 3, system 2: notehead of tuplet `tuplet-13` (part 2, staff 3, m. 3, beat 1) x beam of beam `beam-10` (part 1, staff 1), 1.71 sp².
2. `Wolf,_Hugo/Eichendorff-Lieder/01_Der_Freund`, m. 12, beat 4, staff 2, system 8: notehead of tuplet `tuplet-48` (part 2, staff 2, m. 12, beat 4) x beam of beam `beam-30` (part 2, staff 2), 1.49 sp².
3. `Schubert,_Franz/Schwanengesang,_D.957/02_Kriegers_Ahnung`, m. 43, beat 2.5, staff 2, system 14: notehead of tuplet `tuplet-58` (part 2, staff 2, m. 43, beat 2.5) x beam of beam `beam-60` (part 2, staff 2), 1.33 sp².

#### stem/dynamic (2183 in all)

1. `Chaminade,_Cécile/_/Bonne_humeur`, m. 19, beat 6.5, staff 2, system 6: stem of note `note-105` (part 2, staff 2, m. 19, beat 6.5) x dynamic of dynamic `dynamic-17` (part 2, staff 2, m. 19, beat 7), 0.51 sp².
2. `Wolf,_Hugo/Eichendorff-Lieder/07_Die_Zigeunerin`, m. 9, beat 1, staff 3, system 8: stem of note `note-286` (part 2, staff 3, m. 9, beat 1) x dynamic of dynamic `dynamic-42` (part 2, staff 3, m. 9, beat 1), 0.48 sp².
3. `Wolf,_Hugo/Eichendorff-Lieder/06_Der_Soldat_II`, m. 13, beat 1, staff 3, system 6: stem of chord `chord-149` (part 2, staff 3, m. 13, beat 1) x dynamic of dynamic `dynamic-53` (part 2, staff 2, m. 13, beat 1), 0.44 sp².

#### notehead/rest (2065 in all)

1. `Schumann,_Clara/_/Lorelei`, m. 7, beat 5.5, staff 2, system 4: notehead of chord `chord-76` (part 2, staff 2, m. 7, beat 5.5) x rest of rest `rest-24` (part 2, staff 2, m. 7, beat 6), 1.14 sp².
2. `Jaëll,_Marie/4_Mélodies/3_Les_petits_oiseaux`, m. 47, beat 9.5, staff 3, system 32: notehead of tuplet `tuplet-15` (part 2, staff 3, m. 47, beat 9.5) x rest of rest `rest-431` (part 2, staff 3, m. 47, beat 9.5), 0.84 sp².
3. `Schumann,_Clara/6_Lieder,_Op.13/3_Liebeszauber`, m. 11, beat 3.5, staff 3, system 6: notehead of tuplet `tuplet-82` (part 2, staff 3, m. 11, beat 3.5) x rest of rest `rest-14` (part 2, staff 3, m. 11, beat 4.5), 0.49 sp².

#### stem/text (1856 in all)

1. `Schumann,_Robert/Dichterliebe,_Op.48/05_Ich_will_meine_Seele_tauchen`, m. 1, beat 1, staff 1, system 1: stem of note `note-1` (part 1, staff 1, m. 1, beat 1) x text of text `text-1` (part 1, staff 1, m. 1, beat 1), 0.21 sp².
2. `Kralik,_Mathilde/Blumenlieder/5_Rosen`, m. 65, beat 1, staff 3, system 25: stem of chord `chord-220` (part 2, staff 3, m. 65, beat 1) x text of text `text-33` (part 2, staff 3, m. 65, beat 1), 0.20 sp².
3. `Jaëll,_Marie/4_Mélodies/3_Les_petits_oiseaux`, m. 3, beat 1.75, staff 2, system 2: stem of note `note-9` (part 2, staff 2, m. 3, beat 1.75) x text of text `text-12` (part 2, staff 2, m. 3, beat 1), 0.20 sp².

#### slur/text (1509 in all)

1. `Jaëll,_Marie/4_Mélodies/3_Les_petits_oiseaux`, m. 62, beat 1, staff 3, system 39: slur of slur `slur-217` (part 2, staff 3) x text of text `text-27` (part 1, staff 1, m. 62, beat 1), 1.15 sp².
2. `Burleigh,_Harry_Thacker/_/Ethiopia_Saluting_the_Colors`, m. 54, staff 1, system 19: slur of slur `slur-62` (part 1, staff 1) x text of melisma `melisma-55` (part 1, staff 1), 1.13 sp².
3. `Chaminade,_Cécile/_/Chanson_Groënlandaise`, m. 61, staff 1, system 22: slur of slur `slur-215` (part 1, staff 1) x text of melisma `melisma-64` (part 1, staff 1), 1.12 sp².

#### stem/rest (1167 in all)

1. `Brahms,_Johannes/6_Songs,_Op.3/3_Liebe_und_Frühling_II`, m. 9, beat 1, staff 2, system 5: stem of chord `chord-12` (part 2, staff 2, m. 9, beat 1) x rest of rest `rest-17` (part 1, staff 1, m. 9, beat 1), 0.53 sp².
2. `Wolf,_Hugo/Eichendorff-Lieder/20_Waldmädchen`, m. 134, beat 1, staff 3, system 50: stem of chord `chord-288` (part 2, staff 3, m. 134, beat 1) x rest of rest `rest-135` (part 1, staff 1, m. 138, beat 1), 0.38 sp².
3. `Wolf,_Hugo/Eichendorff-Lieder/07_Die_Zigeunerin`, m. 30, beat 3.25, staff 3, system 25: stem of note `note-797` (part 2, staff 3, m. 30, beat 3.25) x rest of rest `rest-344` (part 2, staff 3, m. 30, beat 4), 0.29 sp².

#### beam/dynamic (920 in all)

1. `Wolf,_Hugo/Eichendorff-Lieder/07_Die_Zigeunerin`, m. 14, beat 1, staff 2, system 13: beam of beam `beam-151` (part 2, staff 2) x dynamic of dynamic `dynamic-53` (part 2, staff 2, m. 14, beat 1), 5.80 sp².
2. `Brahms,_Johannes/6_Songs,_Op.3/6_Lied`, m. 38, beat 4, staff 2, system 22: beam of beam `beam-164` (part 2, staff 2) x dynamic of dynamic `dynamic-102` (part 2, staff 2, m. 38, beat 4), 5.03 sp².
3. `Schumann,_Robert/Dichterliebe,_Op.48/09_Das_ist_ein_Flöten_und_Geigen`, m. 43, beat 1, staff 2, system 13: beam of beam `beam-83` (part 2, staff 2) x dynamic of dynamic `dynamic-22` (part 2, staff 2, m. 43, beat 1), 4.81 sp².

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

#### Collisions (exact): most per system (flutter_notemus minus Verovio), largest overlaps

- `Brahms,_Johannes/Marienlieder,_Op.22/6_Magdalena`: 32.5/system vs 0.0; top pairs: dynamic/text 16, stem/rest 15, beam/text 13
  - m. 6, beat 3, staff 4, system 2: beam of beam `beam-51` (part 1, staff 4) x dynamic of dynamic `dynamic-12` (part 1, staff 4, m. 6, beat 3), 1.07 sp²
  - m. 7, beat 1, staff 3, system 2: accidental of note `note-177` (part 1, staff 3, m. 7, beat 1) x rest of rest `rest-16` (part 1, staff 3, m. 7, beat 1), 0.29 sp²
  - m. 4, beat 1, staff 1, system 1: notehead of note `note-21` (part 1, staff 1, m. 4, beat 1) x rest of rest `rest-2` (part 1, staff 1, m. 4, beat 1), 0.28 sp²
- `Wolf,_Hugo/Eichendorff-Lieder/12_Heimweh`: 28.8/system vs 0.6; top pairs: notehead/slur 344, accidental/slur 27, stem/dynamic 25
  - m. 37, beat 1, staff 3, system 13: dynamic of dynamic `dynamic-48` (part 2, staff 3, m. 37, beat 1) x slur of slur `slur-173` (part 2, staff 3), 0.72 sp²
  - m. 38, beat 1, staff 3, system 13: notehead of chord `chord-161` (part 2, staff 3, m. 38, beat 1) x dynamic of dynamic `dynamic-49` (part 2, staff 3, m. 38, beat 1), 0.51 sp²
  - m. 38, beat 3.5, staff 3, system 13: notehead of chord `chord-164` (part 2, staff 3, m. 38, beat 3.5) x beam of beam `beam-64` (part 2, staff 3), 0.50 sp²
- `Chaminade,_Cécile/_/Madrigal`: 25.4/system vs 0.4; top pairs: notehead/slur 69, beam/text 61, notehead/beam 44
  - m. 11, beat 1, staff 1, system 2: beam of beam `beam-16` (part 1, staff 1) x dynamic of dynamic `dynamic-8` (part 1, staff 1, m. 11, beat 1), 1.56 sp²
  - m. 11, beat 1, staff 1, system 2: beam of beam `beam-17` (part 1, staff 1) x dynamic of dynamic `dynamic-8` (part 1, staff 1, m. 11, beat 1), 1.56 sp²
  - m. 36, beat 1, staff 1, system 8: beam of beam `beam-109` (part 1, staff 1) x dynamic of dynamic `dynamic-37` (part 1, staff 1, m. 36, beat 1), 0.94 sp²
- `Wolf,_Hugo/Eichendorff-Lieder/07_Die_Zigeunerin`: 26.3/system vs 1.6; top pairs: notehead/slur 245, notehead/rest 170, stem/rest 106
  - m. 45, staff 1, system 39: beam of beam `beam-424` (part 1, staff 1) x text of melisma `melisma-115` (part 1, staff 1), 6.25 sp²
  - m. 14, beat 1, staff 2, system 13: beam of beam `beam-151` (part 2, staff 2) x dynamic of dynamic `dynamic-53` (part 2, staff 2, m. 14, beat 1), 5.80 sp²
  - m. 22, beat 1, staff 2, system 20: beam of beam `beam-218` (part 2, staff 2) x dynamic of dynamic `dynamic-84` (part 2, staff 2, m. 22, beat 1), 4.18 sp²
- `Franz,_Robert/6_Gesänge,_Op.14/5_Liebesfrühling`: 24.3/system vs 0.2; top pairs: notehead/dynamic 39, dynamic/slur 32, notehead/slur 26
  - m. 11, beat 1, staff 3, system 3: beam of beam `beam-29` (part 2, staff 3) x dynamic of dynamic `dynamic-29` (part 2, staff 2, m. 11, beat 1), 1.53 sp²
  - m. 26, beat 1, staff 3, system 7: dynamic of dynamic `dynamic-90` (part 2, staff 3, m. 26, beat 1) x slur of tie `tie-34` (part 2, staff 3), 0.89 sp²
  - m. 22, beat 2, staff 2, system 6: dynamic of dynamic `dynamic-72` (part 2, staff 2, m. 22, beat 2) x slur of slur `slur-51` (part 2, staff 2), 0.86 sp²
- `Schubert,_Franz/Op.52/7_Lied_des_gefangenen_Jägers,_D.843`: 19.8/system vs 0.0; top pairs: notehead/dynamic 324, stem/dynamic 48, dynamic/text 42
  - m. 8, beat 1, staff 2, system 3: notehead of chord `chord-48` (part 2, staff 2, m. 8, beat 1) x dynamic of dynamic `dynamic-12` (part 2, staff 2, m. 8, beat 1), 0.69 sp²
  - m. 11, beat 1, staff 2, system 4: notehead of chord `chord-75` (part 2, staff 2, m. 11, beat 1) x dynamic of dynamic `dynamic-19` (part 2, staff 2, m. 11, beat 1), 0.69 sp²
  - m. 33, beat 1, staff 2, system 11: notehead of chord `chord-246` (part 2, staff 2, m. 33, beat 1) x dynamic of dynamic `dynamic-79` (part 2, staff 2, m. 33, beat 1), 0.69 sp²
- `Holmès,_Augusta_Mary_Anne/Les_Heures/2_L’Heure_d’Or`: 23.6/system vs 4.2; top pairs: notehead/slur 158, notehead/dynamic 64, dynamic/slur 50
  - m. 23, beat 1, staff 2, system 11: dynamic of dynamic `dynamic-55` (part 2, staff 2, m. 23, beat 1) x slur of slur `slur-31` (part 2, staff 2), 1.47 sp²
  - m. 10, beat 1, staff 2, system 5: dynamic of dynamic `dynamic-20` (part 2, staff 2, m. 10, beat 1) x slur of slur `slur-5` (part 2, staff 2), 1.32 sp²
  - m. 23, beat 1, staff 2, system 11: dynamic of dynamic `dynamic-55` (part 2, staff 2, m. 23, beat 1) x slur of slur `slur-34` (part 2, staff 3), 1.27 sp²
- `Wolf,_Hugo/Eichendorff-Lieder/03_Verschwiegene_Liebe`: 19.2/system vs 0.0; top pairs: dynamic/slur 56, notehead/slur 43, notehead/rest 38
  - m. 8, beat 1, staff 3, system 4: dynamic of dynamic `dynamic-26` (part 2, staff 3, m. 8, beat 1) x slur of slur `slur-21` (part 2, staff 3), 1.06 sp²
  - m. 7, beat 1, staff 3, system 3: dynamic of dynamic `dynamic-19` (part 2, staff 3, m. 7, beat 1) x slur of slur `slur-18` (part 2, staff 3), 0.96 sp²
  - m. 21, beat 1, staff 3, system 10: dynamic of dynamic `dynamic-88` (part 2, staff 3, m. 21, beat 1) x slur of slur `slur-55` (part 2, staff 3), 0.85 sp²
- `Chaminade,_Cécile/_/Rêve_d’un_soir`: 19.5/system vs 0.7; top pairs: dynamic/text 36, notehead/slur 35, dynamic/slur 25
  - m. 24, staff 1, system 8: slur of slur `slur-62` (part 1, staff 1) x text of melisma `melisma-22` (part 1, staff 1), 0.86 sp²
  - m. 14, beat 1, staff 1, system 5: beam of beam `beam-36` (part 1, staff 1) x text of text `text-10` (part 1, staff 1, m. 14, beat 1), 0.84 sp²
  - m. 14, beat 1, staff 2, system 5: notehead of chord `chord-37` (part 2, staff 2, m. 14, beat 1) x dynamic of dynamic `dynamic-47` (part 2, staff 2, m. 14, beat 1), 0.59 sp²
- `Chausson,_Ernest/7_Mélodies,_Op.2/2_Le_Charme`: 18.6/system vs 0.6; top pairs: notehead/slur 54, dynamic/text 16, notehead/rest 15
  - m. 15, beat 1, staff 1, system 4: beam of beam `beam-32` (part 1, staff 1) x text of text `text-15` (part 1, staff 1, m. 15, beat 1), 1.04 sp²
  - m. 20, beat 1, staff 3, system 6: dynamic of dynamic `dynamic-38` (part 2, staff 3, m. 20, beat 1) x slur of slur `slur-41` (part 2, staff 3), 0.70 sp²
  - m. 28, beat 4.25, staff 2, system 7: notehead of chord `chord-73` (part 2, staff 2, m. 28, beat 4.25) x beam of beam `beam-55` (part 2, staff 2), 0.53 sp²

#### Spacing: weakest duration/space correlation

- `Reichardt,_Louise/Zwölf_Gesänge/01_Erinnrung_zum_Bach`: rho -0.10 vs Verovio 0.41; non-positive gaps 3
- `Wolf,_Hugo/Eichendorff-Lieder/19_Die_Nacht`: rho -0.10 vs Verovio 0.34; non-positive gaps 11
- `Hensel,_Fanny_(Mendelssohn)/6_Lieder,_Op.9/2_Ferne`: rho -0.05 vs Verovio 0.57; non-positive gaps 2
- `Brahms,_Johannes/7_Lieder,_Op.48/3_Liebesklage_des_Mädchens`: rho 0.02 vs Verovio 0.36; non-positive gaps 4
- `Schubert,_Franz/_/An_die_Musik,_D.547`: rho 0.04 vs Verovio 0.73; non-positive gaps 1
- `Wolf,_Hugo/Eichendorff-Lieder/03_Verschwiegene_Liebe`: rho 0.05 vs Verovio 0.28; non-positive gaps 19
- `Wolf,_Hugo/Eichendorff-Lieder/07_Die_Zigeunerin`: rho 0.07 vs Verovio 0.55; non-positive gaps 91
- `Schumann,_Robert/Dichterliebe,_Op.48/03_Die_Rose,_die_Lilie`: rho 0.08 vs Verovio 0.57; non-positive gaps 2
- `Hensel,_Fanny_(Mendelssohn)/6_Lieder,_Op.1/3_Warum_sind_denn_die_Rosen_so_blass`: rho 0.09 vs Verovio 0.90; non-positive gaps 0
- `Wolf,_Hugo/Eichendorff-Lieder/05_Der_Soldat_I`: rho 0.10 vs Verovio 0.13; non-positive gaps 1

#### System count: most systems relative to Verovio (same page width)

- `02c-Rests-MultiMeasureRests.xml`: 3 vs 1 systems; content width 111.1 sp for a 111.1 sp page
- `52a-PageLayout.xml`: 3 vs 1 systems; content width 111.1 sp for a 111.1 sp page
- `52b-Breaks.xml`: 3 vs 1 systems; content width 111.1 sp for a 111.1 sp page
- `Schubert,_Franz/Die_schöne_Müllerin,_D.795/07_Ungeduld`: 19 vs 7 systems; content width 111.1 sp for a 111.1 sp page
- `Schubert,_Franz/Winterreise,_D.911/15_Die_Kraehe`: 25 vs 10 systems; content width 111.1 sp for a 111.1 sp page
- `Hensel,_Fanny_(Mendelssohn)/6_Lieder,_Op.7/3_Frühling`: 27 vs 11 systems; content width 111.1 sp for a 111.1 sp page
- `Schubert,_Franz/Schwanengesang,_D.957/05_Aufenthalt`: 49 vs 20 systems; content width 111.1 sp for a 111.1 sp page
- `Wolf,_Hugo/Eichendorff-Lieder/08_Nachtzauber`: 44 vs 18 systems; content width 111.1 sp for a 111.1 sp page
- `Lang,_Josephine/6_Lieder,_Op.25/4_Lied_(Immer_sich_rein_kindlich_erfreu’n)`: 42 vs 18 systems; content width 111.1 sp for a 111.1 sp page
- `Reichardt,_Louise/Zwölf_Gesänge,_Op.3/10_Der_Mond`: 9 vs 4 systems; content width 111.1 sp for a 111.1 sp page

#### Speed: slowest layout per measure

- `Chaminade,_Cécile/_/L'été`: 5.8 ms/measure (147 measures) vs Verovio 3.08
- `Chaminade,_Cécile/_/L’été`: 5.3 ms/measure (147 measures) vs Verovio 6.22
- `Franz,_Robert/6_Gesänge,_Op.14/6_Frage_nicht`: 3.4 ms/measure (20 measures) vs Verovio 9.39
- `71e-TabStaves.xml`: 3.4 ms/measure (2 measures) vs Verovio 8.44
- `Wolf,_Hugo/Eichendorff-Lieder/07_Die_Zigeunerin`: 3.3 ms/measure (47 measures) vs Verovio 5.82
- `Hensel,_Fanny_(Mendelssohn)/6_Lieder,_Op.9/1_Die_Ersehnte`: 3.1 ms/measure (14 measures) vs Verovio 2.41
- `61h-Lyrics-BeamsMelismata.xml`: 3.1 ms/measure (4 measures) vs Verovio 2.46
- `Wolf,_Hugo/Eichendorff-Lieder/16_Liebesglück`: 3.0 ms/measure (24 measures) vs Verovio 6.26
- `41c-StaffGroups.xml`: 2.9 ms/measure (1 measures) vs Verovio 44.77
- `Hensel,_Fanny_(Mendelssohn)/6_Lieder,_Op.7/2_Erwin`: 2.9 ms/measure (23 measures) vs Verovio 3.62

### Corpus

- **OpenScore Lieder Corpus (MusicXML conversion in When in Rome)**: 404 files, `MarkGotham/When-in-Rome` at `1c61fe41b8c2`, licence CC0-1.0 (https://github.com/OpenScore/Lieder/blob/main/LICENSE.txt). The scores are the OpenScore Lieder Corpus, released under CC0 (https://github.com/OpenScore/Lieder/blob/main/LICENSE.txt). When in Rome converted them from MuseScore to compressed MusicXML; its own CC BY-SA 4.0 covers its analyses and code, not the scores, and a format conversion adds no authorship. The files are downloaded at run time and never committed.
- **Unofficial MusicXML test suite (LilyPond)**: 166 files, `lilypond/lilypond` at `7fcf8038a1d3`, licence MIT (https://github.com/lilypond/lilypond/blob/7fcf8038a1d338a5508bbf2f3ed8e7cabcd50b70/input/regression/musicxml/00-Introduction.itexi). Reinhold Kainhofer's unofficial MusicXML test suite, distributed with LilyPond under the MIT license (see input/regression/musicxml/00-Introduction.itexi, 'License of the test suite'). Downloaded at run time and never committed.

Timings: Verovio phase 292.9 s, flutter_notemus phase 410.2 s (2 parallel `flutter test` processes, 3 jobs).
