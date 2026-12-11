# Pure-Dart text and glyph layout

Step 1 of the road to rendering a score without Flutter
([ADR-006](adr/ADR-006-vector-output-through-a-display-list.md)). Every
painter measures text and glyphs with a `TextPainter`; a pure-Dart renderer
needs the same numbers from the font files alone. `notemus_core` now
computes them, and a test proves they match.

## What is in the core

| API | What it gives |
| --- | --- |
| `TextShaper.shape(text, fonts, style)` | One line of text: `width`, `height`, `alphabeticBaseline`, `ascent`/`descent`/`leading`, the glyphs, and the x of every character (`charX`). |
| `TextLayoutStyle` | `fontSize`, `height` multiplier, `letterSpacing`, `wordSpacing`, `advanceScaling`. |
| `TextFontCollection` | Faces by family, matched by weight and slant with the CSS rules Flutter's engine uses. |
| `SfntTextMeasurer` | A `TextMeasurer` for `LayoutEngine(textMeasurer: ...)`, measuring in the first registered family of `kNotemusTextFamilies` (`Academico`, `Century Schoolbook`, `Edwin`, `serif`), with `ApproximateTextMeasurer` when none is registered. |
| `SfntGlyphMeasurer.measure(codepoint, size)` | What a painter's one-character `TextPainter` reports for a SMuFL glyph (width, height, baseline) plus its exact ink box from the curve extrema. |

What the shaper does:

* `cmap`, then GSUB ligatures (`ccmp`, `locl`, `rlig`, `clig`, `liga`;
  single and ligature substitution, extension lookups), then GPOS pair
  kerning (`kern` feature, PairPos formats 1 and 2) or the legacy `kern`
  table when GPOS has no `kern` feature. Lookups run in lookup-list order,
  as HarfBuzz does.
* Per-character fallback along the family chain; spaces stay with the run
  they are in.
* Letter spacing after every character, the last one included, with each
  character's box starting half the spacing after its pen position; word
  spacing after every space; a ligature's advance split evenly among its
  characters.
* Line metrics as SkParagraph computes them: `hhea` ascent, descent and line
  gap (`OS/2` typo values when `USE_TYPO_METRICS` is set); without a height
  multiplier the gap is split above and below; with one, half the gap joins
  each side and the sum is scaled to `fontSize * height`; the line height is
  rounded to a whole pixel; the baseline is `ascent + leading / 2`.

What it does not do: bidirectional text, line breaking, contextual or mark
positioning, hinting. None of those occur in what the painters draw.

## FreeType scaling

On Linux and Android Flutter's engine rasterizes with FreeType, which
truncates the font size to 1/64 px before scaling advances
(`xScale = FT_DivFix(trunc(size * 64), unitsPerEm)`, each advance rounded in
16.16). At 13.7 px that is about 0.1 % narrower than the font's design.
`AdvanceScaling.freeType` reproduces it; `exact` (the default) is the design
width, which is what macOS and Windows report and what an SVG viewer will
draw. Kerning and vertical metrics use the exact size on every platform.

## Parity with TextPainter

`test/text/sfnt_text_parity_test.dart` (package:flutter_notemus) compares the
two on:

* every text run the golden corpus and two engraved pages record (title,
  subtitle, composer, arranger, lyricist, copyright, lyrics, tempo marks,
  measure numbers…), against the fonts the golden harness registers;
* every SMuFL glyph they record, against a `TextPainter` built exactly as the
  painters build it;
* a grid of 7 strings × 7 sizes (7 to 36 px, 13.7 included) × 3 heights
  (none, 1.0, 1.2) × 6 weights × 2 slants × 3 letter spacings, in a
  four-face serif family installed on the host.

Measured on Linux (Flutter 3.41, FreeType scaling), worst absolute
difference in logical pixels:

| What | Cases | Width | Height | Baseline |
| --- | ---: | ---: | ---: | ---: |
| Corpus text (DejaVu Sans) | 31 runs, 210 characters | 0.00002 | — | — |
| Corpus glyphs (Bravura) | 80 | 0 | 0 | 0 |
| Grid (Liberation Serif) | 5 292 | 0.00003 | 0 | 0 |

The remaining width difference is float rounding. The test fails above
0.001 px on Linux and 0.05 px elsewhere; macOS and Windows numbers are in
the CI log of the PR that added it.

## Two findings on the way

* **Bravura's metadata disagrees with the font on four Sagittal pairs.** In
  `bravura_metadata.json` 1.392 the boxes and advances of `accSagittal…Up` /
  `…Down` and `…Tina` / `…Mina` are swapped relative to the glyphs at those
  code points in `Bravura.otf`. The core test excludes `accSagittal*` from
  the metadata comparison; the painters do not draw them.
* **A family registered twice keeps its first face.** The golden harness
  registers DejaVu Sans under `Academico`, `Century Schoolbook` and `Edwin`;
  a measurer must see the same file, so the parity test reads the harness's
  registrations (`notemusTestFontFiles`) instead of guessing.

## The text face to ship (issue #28)

The package ships no text face, so on a host without the fallback families
every string is a `.notdef` box. The recommendation is **Edwin**:

* it is OFL, Century-Schoolbook style, and made for music engraving (it is
  the text face MuseScore ships for scores), so it sits naturally next to
  Bravura;
* it is already in the chain (`Academico, Century Schoolbook, Edwin,
  serif`), so shipping it under its own package family changes nothing for a
  consumer who sets `MusicTextFont.use`;
* it has the four faces the painters ask for (regular, italic, bold, bold
  italic).

Academico (Bravura's first `textFontFamily`) is the alternative; it is also
OFL. Bundling either one needs the font files downloaded into `assets/`,
which waits for the owner's go-ahead; it is a follow-up to this step, not
part of it. Only the font asset would come from those projects, never code.
