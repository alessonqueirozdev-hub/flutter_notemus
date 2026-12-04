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
.venv/bin/python -m bench.run                 # 570 files, see timings below
```

The report lands in `work/report/` (`summary.md` and `report.json`). Useful
flags:

| Flag | Effect |
|---|---|
| `--fast` | the fast subset (21 Lieder + 14 LilyPond tests) |
| `--only Winterreise` | files whose name contains the text |
| `--limit N` | the first N selected files |
| `--no-ink` | skip the collision metric (several times faster) |
| `--jobs K` / `--shards S` | worker processes / parallel `flutter test` processes |
| `--timeout SEC` | per-file timeout for each engine (default 180) |
| `--keep` | keep flutter_notemus' ink masks in `work/notemus/*/masks` |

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
3. **Collisions.** Each engine's output is rasterized at 10 px per staff space
   into eleven binary ink layers: notehead (with dots), stem (with flags),
   beam, accidental, rest, articulation (with ornaments and fermatas), dynamic
   (with hairpins), slur (with ties), text (lyrics, directions, tempo),
   clef/key/time, barline (with braces). Staff lines, ledger lines, measure
   numbers, tuplets and octave lines are not painted. A collision is a
   connected region of at least 4 px (0.04 sp²) where two layers in the
   `PAIRS` list of `bench/metrics.py` both have ink, e.g. accidental/notehead,
   dynamic/stem, slur/notehead, text/beam. Pairs that touch by design
   (notehead/stem, stem/beam, slur over a stem) are not in the list. Each
   collision is attributed to the nearest system.
   * flutter_notemus: the runner paints the score once per layer with a
     `MusicScoreTheme` in which only that layer's colours are opaque, and
     thresholds alpha at 50%.
   * Verovio: `bench/raster.py` reads the SVG and fills each element into the
     layer given by its `class` (`g.accid`, `g.dynam`, `g.slur`, ...).
4. **Spacing.** Rhythmic events are merged into onset columns within each
   measure; consecutive columns give a (duration, distance) pair. Per system:
   the Spearman rank correlation between duration and distance (`rho`, 1 is
   best: longer values always get more room), the coefficient of variation of
   the distances of equal durations (`cv`, 0 is best), and the number of
   columns drawn at or left of the previous one (should be 0). Plus the number
   of systems each engine needs at the same page width, and whether the music
   is wider than the page.
5. **Speed.** flutter_notemus: wall time of the `GrandStaffPainter`
   constructor (the whole layout), per measure. Verovio: `loadData`, which
   parses and lays out, per measure. The notemus figure is Dart JIT inside
   `flutter test` with other shards running, so compare it across runs of this
   benchmark, not with an AOT release build.

## Known limits of the measurement

* **Collisions inside one category are not seen.** Two accidentals of a chord
  on top of each other, or the noteheads of two voices, are on the same layer.
* **flutter_notemus' melisma line is notehead ink.** `StaffRenderer` draws it
  with `theme.noteheadColor.withValues(alpha: 0.85)`, so it lands on the
  notehead layer, while Verovio's extender is lyric text. Overlaps it takes
  part in are real, but are filed under `notehead/...` pairs. (Hidden layers
  use transparent *white* for this reason: a derived colour stays light and
  is not counted as ink.)
* **Invisible rests.** Verovio turns `print-object="no"` rests into MEI
  `<space>`, which the reading does not count as rests, while flutter_notemus
  keeps them as `Rest`. Rest-count differences in such measures are expected;
  note agreement is not affected.
* **Vertical layout differs by design.** flutter_notemus uses a fixed staff
  gap (11 staff spaces); Verovio adapts it. Collisions between staves count
  for both, but system *height* is not compared.
* **The reference is not ground truth.** Verovio has collisions too (shown in
  the report); the target is to be at or below its numbers, not at zero.

## How it fits together

```
bench/run.py            driver: fetch, Verovio phase, notemus phase, report
bench/corpus.py         pinned manifest, download and SHA-256 check
bench/worker.py         Verovio per file (own process); notemus mask analysis
bench/raster.py         Verovio SVG -> per-category ink masks
bench/metrics.py        the shared rules: collisions, spacing, fidelity
bench/report.py         report.json and summary.md, worst offenders
notemus_runner_test.dart  the flutter_notemus side, run by `flutter test`
```

`notemus_runner_test.dart` skips itself unless it gets
`--dart-define=BENCH_CONFIG=...`, so it never runs as part of the package
tests (it is outside `test/` anyway). It writes one JSON line per file and a
`start` line before each, which is how the driver knows which file hung.

## CI

`.github/workflows/engraving-bench.yml` runs the fast subset on every push to
`master`, the full corpus every Monday, and either on demand
(`workflow_dispatch`). It does not run on pull requests. The report is
uploaded as the `engraving-bench-*` artifact and the summary is shown on the
run page. It never fails on the numbers.

## Follow-ups: exact data the public API does not expose

The benchmark uses only `package:flutter_notemus/flutter_notemus.dart`. Where
the API stops, it takes the best available route; each of these `lib/` changes
would make a metric exact or cheaper:

1. **Per-glyph ink boxes with a category.** Collisions are measured by
   painting the score eleven times with themes that hide all but one category,
   which costs eleven layouts per file and depends on every renderer honouring
   its theme colour. A paint-time hook that reports each glyph or stroke drawn
   (category, SMuFL name, owning element, rect or path) would give exact
   per-glyph boxes from one pass, and let the benchmark name the two elements
   that collide instead of a pixel location.
2. **A public layout result for multi-staff scores.** Positions come from
   `GrandStaffPainter.alignedSystem`, which is annotated `@visibleForTesting`.
   A public, documented equivalent (per system, per staff, with the brace
   offset) would remove the `ignore` in the runner and the hard-coded 2.2 sp
   brace pad.
3. **System geometry.** The staff y positions are recomputed from
   `contentTopInset`, `systemBlockHeight` and `staffGap`. A per-system staff
   rectangle list would remove that duplication.
4. **Layout timing hooks.** Layout time is the constructor's wall time; a
   split between measure layout, system breaking and alignment would show
   where the time goes.
