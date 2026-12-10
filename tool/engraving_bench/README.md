# Engraving benchmark

Measures flutter_notemus against [Verovio](https://www.verovio.org) on real
MusicXML scores, so that "better engraving" is a number and not a claim. Every
engraving PR can be judged by how it moves these numbers; the baseline lives in
[`doc/engraving-bench/BASELINE.md`](../../doc/engraving-bench/BASELINE.md).

Verovio (LGPL) is used only as an external tool: the pinned `verovio` pip
package renders SVG and MEI, and this directory reads that output. No Verovio
code is copied or ported here.

## Running it locally

Needs Flutter on `PATH`, Python 3.10+, and the DejaVu Serif font
(`fonts-dejavu-core` on Debian/Ubuntu). From the repository root:

```bash
flutter pub get
cd tool/engraving_bench
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/python -m bench.run --fast          # 35 files, a few minutes
.venv/bin/python -m bench.run                 # 570 files, about 6.5 min on 8 cores
```

The report lands in `work/report/`: `summary.md`, `report.json`, and
`crops/<pair>/NN.png`, the pictures of the "Where to look" section. Useful
flags:

| Flag | Effect |
|---|---|
| `--fast` | the fast subset (21 Lieder + 14 LilyPond tests) |
| `--only Winterreise` | files whose name contains the text |
| `--limit N` | the first N selected files |
| `--method exact` | collisions from the exact shapes of the display list (default) |
| `--method raster` | the themed-layer rasters of the first release (kept for one release) |
| `--method both` | both, side by side in the report (what the baseline uses) |
| `--no-ink` | skip the collision metric |
| `--no-crops` | skip the "where to look" pictures (one more `flutter test` process) |
| `--jobs K` / `--shards S` | worker processes / parallel `flutter test` processes |
| `--timeout SEC` | per-file timeout for each engine (default 180) |
| `--keep` | keep flutter_notemus' item files and masks in `work/notemus/*/` |

Clean up afterwards (the corpus, masks and venv are all under this directory
and ignored by git):

```bash
rm -rf work .venv && (cd ../.. && flutter clean)
```

## Corpus

`corpus/manifest.json` pins every file: source repository, commit, path and
SHA-256. The corpus is downloaded at run time into `work/corpus/` and is never
committed. `python -m bench.corpus pin` rebuilds the manifest from the commits
named in `bench/corpus.py`.

| Source | Files | Licence |
|---|---:|---|
| OpenScore Lieder Corpus, as compressed MusicXML in [When in Rome](https://github.com/MarkGotham/When-in-Rome) @ `1c61fe4` | 404 | CC0-1.0 ([OpenScore licence](https://github.com/OpenScore/Lieder/blob/main/LICENSE.txt)). When in Rome only converted the format; its CC BY-SA covers its analyses, not the scores. |
| Unofficial MusicXML test suite in [LilyPond](https://github.com/lilypond/lilypond/tree/7fcf8038a1d338a5508bbf2f3ed8e7cabcd50b70/input/regression/musicxml) @ `7fcf803` | 166 | MIT (stated in `00-Introduction.itexi` of the suite) |

Left out on purpose: the music21 corpus (licences vary per collection, several
non-commercial or unstated) and When in Rome's string quartets (from DCMLab's
ABC corpus, CC BY-NC-SA).

The fast subset is every 20th Lieder file plus 14 LilyPond tests chosen for
coverage (pitches, rhythm, chords, tuplets, grace notes, notations, spanners,
multi-part, piano staff, barlines, lyrics). It is marked `"fast": true` in the
manifest.

## What is measured

Both engines lay out the same file at the same page width: 111.1 staff spaces
(Verovio's 210 mm page with 5 mm margins at its default unit) and break
systems on their own (Verovio `breaks: auto`). Both use Bravura for music and
DejaVu Serif for text.

1. **Robustness.** Parse, layout and paint outcome per file: `ok`,
   `parse_error`, `layout_error`, `paint_error`, `empty`, `timeout`, `crash`.
   Every file runs under a per-file timeout; a hang or a crash costs one file.
2. **Reading fidelity.** Measure, note, rest and grace-note counts, and a
   per-measure multiset diff of note tokens `midi:written-duration:dots`
   (summed over all staves, measures matched by index). Verovio's reading is
   taken from the MEI it produces (`@oct.ges`/`@accid.ges` when present, so the
   pitch is the sounding one, as in MusicXML). `agreement` is the share of
   tokens that match. This compares two readings; it does not say which one is
   right, but every mismatch is a place to look.
3. **Collisions.** Twelve ink categories ("layers"): notehead (with dots),
   stem (with flags), beam, accidental, rest, articulation (with ornaments
   and fermatas), dynamic (with hairpins), slur (with ties), text (lyrics
   with their hyphens and extender lines, directions, tempo), clef/key/time,
   barline (with braces and brackets), harmony (chord symbols and their
   diagrams; Verovio's `harm`). Staff lines, ledger lines, measure
   numbers, tuplets, octave lines, breath marks and caesuras are not counted.
   The `PAIRS` list of `bench/metrics.py` names the 55 pairs that must never
   overlap, e.g. accidental/notehead, dynamic/stem, slur/notehead, text/beam;
   pairs that touch by design (notehead/stem, stem/beam, slur over a stem)
   are not in it. Two methods:
   * **exact** (default, `bench/geometry.py`). Every drawn item has a layer,
     an **owner** (the score element it belongs to) and its real shape: glyph
     outlines from the font, filled polygons, stroked polylines, text glyphs.
     All the ink one owner has in one layer is one *unit*: the noteheads of a
     chord, the letters of `pp`, the beams of a beam group, a note's stem,
     flag, dots, accidentals, articulations and lyric syllable. A collision is
     a pair of units whose two layers are a pair of `PAIRS` and whose
     shapes overlap by at least 0.04 square staff spaces; the overlap is
     measured by sampling both shapes at pixel centres, 20 pixels per staff
     space, over the intersection of their boxes. Each collision names both
     owners (kind, id, part, staff, measure, beat) and is attributed to the
     owner's system.
     * flutter_notemus: the runner paints the score once through
       `DisplayListCanvas` and exports `DisplayList.items` (category, SMuFL
       name, owning element scope with its system, staff, measure and onset).
       Glyph outlines come from the fonts through `VectorFontSet` (Bravura
       and the bench text face); a glyph without an outline falls back to its
       SMuFL bounding box from the font metadata. Stems a beam painter draws
       are given to the note whose notehead they stand on.
     * Verovio: `bench/raster.py` walks the SVG and classifies each element
       by its `class` (`g.accid`, `g.dynam`, `g.slur`, ...); the owner is the
       nearest enclosing `g` of an owning class (`note`, `chord`, `rest`,
       `beam`, `slur`, `dynam`, `dir`, ...; a note inside a chord belongs to
       the chord). Glyphs are the `<use>`d outlines of the SVG, text is drawn
       with the same DejaVu Serif and Bravura files.
   * **raster** (`--method raster`, kept for one release). Each engine's
     output is rasterized at 10 px per staff space into eleven binary
     layers; a collision is a connected region of at least 4 px where two
     layers of `PAIRS` both have ink, attributed to the nearest system.
     flutter_notemus paints the score once per layer with a `MusicScoreTheme`
     in which only that layer's colours are opaque (eleven layouts per file);
     Verovio's SVG is filled into the layer of its `class`.

   Why the counts differ between the two, and why the exact method is the
   one to read: see "The two collision scales" below.
4. **Spacing.** Rhythmic events are merged into onset columns within each
   measure; consecutive columns give a (duration, distance) pair. Per system:
   the Spearman rank correlation between duration and distance (`rho`, 1 is
   best: longer values always get more room), the coefficient of variation of
   the distances of equal durations (`cv`, 0 is best), and the number of
   columns drawn at or left of the previous one (should be 0). Plus the number
   of systems each engine needs at the same page width, and whether the music
   is wider than the page.
5. **Speed.** flutter_notemus: wall time of the `GrandStaffPainter`
   constructor (the whole layout), per measure, and where it goes
   (`GrandStaffPainter.layoutTimings`: measuring, breaking, fitting,
   finishing, hiding empty staves). Verovio: `loadData`, which
   parses and lays out, per measure. The notemus figure is Dart JIT inside
   `flutter test` with other shards running, so compare it across runs of this
   benchmark, not with an AOT release build.

## The two collision scales

The exact method counts **pairs of elements whose ink overlaps**; the raster
method counted **connected pixel regions** where two layers overlap. The
numbers are not on the same scale:

* One exact collision is one pair of units: a dynamic touching three
  noteheads of one chord is one collision (the chord's noteheads are one
  unit), where the raster method saw one region per separate patch of
  overlap. A slur through two notes is two collisions in both.
* Thin ink is seen. Small text (lyrics), hairlines and thin stems lost most
  of their pixels to the 50 % coverage threshold of the raster masks, so
  their overlaps were under-counted; outlines do not lose them.
* Both engines are sampled the same way. The raster method filled Verovio's
  shapes with PIL, which includes the outline and fattens ink by about a
  pixel, while flutter_notemus' masks came from anti-aliased painting
  thresholded at 50 %: the same overlap counted more easily on Verovio's
  side.
* The categories are the engines' own: on flutter_notemus' side the
  display list's `DlCategory` (from the element scope and the SMuFL name),
  not the colour a renderer happened to use. Lyric extender lines, which
  the raster method saw as notehead ink (they derive their colour from
  `noteheadColor`), are text.

The baseline reports both, so a PR measured before this switch can be
compared on the raster scale.

## Known limits of the measurement

* **Collisions inside one unit are not seen.** Two accidentals of a chord on
  top of each other, or two noteheads of a chord, are one unit. Noteheads of
  two different voices are two units and do count.
* **Owners differ a little between the engines.** Verovio draws fermatas,
  trills and other control events outside the note, so each is its own
  owner; flutter_notemus draws articulations and ornaments inside the note.
  A note with two articulations has one articulation unit in flutter_notemus
  and in Verovio (both inside the note), but a fermata is a separate unit
  only in Verovio. Lyric hyphens and extender lines are their own owners in
  flutter_notemus, and part of the syllable in Verovio.
* **Text.** Verovio's text is drawn with PIL from the SVG's `<text>` (font,
  size and anchor), upright even when the SVG asks for italics;
  flutter_notemus' text is placed glyph by glyph where the painter laid it
  out, with Flutter's synthetic oblique for italics.
* **Invisible rests.** Verovio turns `print-object="no"` rests into MEI
  `<space>`, which the reading does not count as rests, while flutter_notemus
  keeps them as `Rest`. Rest-count differences in such measures are expected;
  note agreement is not affected.
* **Vertical layout differs by design.** flutter_notemus uses a fixed staff
  gap (11 staff spaces); Verovio adapts it. Collisions between staves count
  for both, but system *height* is not compared.
* **Measures and beats** in the report are 1-based measure indices from the
  first measure of the file (a pickup is measure 1) and quarter-note beats
  from the barline. Elements that span time (slurs, beams, hairpins) take
  the location of the nearest note and are marked `near`.
* **The reference is not ground truth.** Verovio has collisions too (shown in
  the report); the target is to be at or below its numbers, not at zero.

## How it fits together

```
bench/run.py            driver: fetch, Verovio phase, notemus phase, report
bench/corpus.py         pinned manifest, download and SHA-256 check
bench/worker.py         Verovio per file (own process); notemus result analysis
bench/geometry.py       the exact collision rule, applied to both engines
bench/raster.py         Verovio SVG -> classified shapes (and raster masks)
bench/metrics.py        the shared rules: raster collisions, spacing, fidelity
bench/report.py         report.json and summary.md, worst offenders
notemus_runner_test.dart  the flutter_notemus side, run by `flutter test`
```

`notemus_runner_test.dart` skips itself unless it gets
`--dart-define=BENCH_CONFIG=...`, so it never runs as part of the package
tests (it is outside `test/` anyway). It writes one JSON line per file and a
`start` line before each, which is how the driver knows which file hung. The
shapes of the exact method go to `work/notemus/shard*/items/<id>.json`
(deleted once analysed). After the run the driver starts it once more in
`crops` mode to paint the "where to look" pictures.

## CI

`.github/workflows/engraving-bench.yml` runs the fast subset on every push to
`master`, the full corpus every Monday, and either on demand
(`workflow_dispatch`). It does not run on pull requests. The report is
uploaded as the `engraving-bench-*` artifact and the summary is shown on the
run page. It never fails on the numbers.

## Follow-ups of the first release, resolved

The first release listed four places where the public API stopped. All four
are now read from the display list or a public getter:

1. **Per-glyph ink boxes with a category**: `DisplayList.items` (one
   recording instead of eleven themed layouts), now with exact shapes and the
   owning element of every collision.
2. **Positions of a multi-staff layout**: the spacing rows come from the
   recording (the notehead or rest glyph origin of each event, the point
   Verovio's side reads), so the runner no longer uses the
   `@visibleForTesting` `GrandStaffPainter.alignedSystem`; the brace gutter
   is part of the recorded coordinates (and is `staffOrigin(0, 0).dx`).
3. **System geometry**: per-system staff rectangles from the recorded staff
   lines (`staffRects` in each result), used to place collisions and crop
   pictures; the raster method's system spans use them too.
4. **Layout timing**: `GrandStaffPainter.layoutTimings` splits the layout
   into measuring, breaking, fitting, finishing and hiding empty staves.
