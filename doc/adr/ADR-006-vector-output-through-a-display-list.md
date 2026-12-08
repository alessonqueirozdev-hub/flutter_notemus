# ADR-006: Vector output goes through a recorded display list, written by pure-Dart backends

**Status:** Accepted (implemented on `feat/svg`)
**Date:** 2026-12-08
**Deciders:** package maintainer

## Context

Every export the package had ended in pixels. `ScoreRasterizer` paints the
score onto a `dart:ui` canvas and encodes a PNG; `PdfExporter` embeds one such
PNG per page. Nothing could produce SVG, and a PDF could not be zoomed, searched
or printed at the printer's resolution.

Three facts shape any fix:

1. **The painters own the engraving.** `StaffRenderer`, `GrandStaffPainter`,
   `ScorePages` and about twenty renderers (roughly 15 000 lines) draw straight
   onto a Flutter `Canvas`, using `Offset`, `Paint`, `Path` and, for every glyph
   and every word, a `TextPainter`. The layout engine in `notemus_core` is pure
   Dart, but the final geometry (stem ends, beam polygons, slur outlines, the
   offsets of every glyph) is only computed inside those painters.
2. **Glyphs reach the canvas as opaque paragraphs.** A SMuFL glyph is a
   one-character `TextPainter` painted with `drawParagraph`. A `ui.Paragraph`
   does not expose its text, its font or its glyph ids. A `ui.Path` does not
   expose its segments either.
3. **The Flutter path is frozen.** 70+ PNG goldens are recorded on Windows CI
   and must stay byte-identical, and on-screen painting must not get slower.

## Options considered

**A. A second, vector-native renderer.** Rewrite the painters against a new
pure-Dart canvas interface and run them for SVG and PDF. It gives pure-Dart SVG
at once, but it is a rewrite of the engraving: two renderers would drift, every
golden is at risk, and the rewrite is far larger than one wave.

**B. Move the painters onto an interface step by step.** Introduce a
`NotemusCanvas` interface with a Flutter backend and a recording backend, and
port one renderer at a time. Safe per step, but until the last renderer moves
nothing can be exported, and each step touches every call in that renderer.

**C. Record what the painters already do (chosen).** Give the painters a
recording `Canvas` (`DisplayListCanvas implements Canvas`). Lines, rectangles,
circles, round rectangles, paths, clips and transforms arrive through the normal
`Canvas` API and are recorded as they are. The two things a `Canvas` cannot
see — paragraph text and path segments — are made visible by two tiny
indirections at the call sites:

* `paintTextPainter(canvas, painter, offset)` replaces `painter.paint(canvas,
  offset)`. On a real canvas it calls exactly `painter.paint(canvas, offset)`.
  On a recording canvas it records the text, its style, its baseline and the
  advance of every character, all read from the laid-out `TextPainter`;
  `drawGlyphWithBBox` additionally passes the SMuFL glyph name.
* `newPath()` replaces `Path()`. Outside a recording it returns `Path()`. While
  a recording is open it returns a `RecordingPath`, which implements `Path`,
  keeps a native path for geometry queries, and remembers its segments
  exactly (cubic and quadratic curves included).

  Element scopes (`beginElement` / `endElement`) tell the recorder which score
  element owns the commands that follow; on a real canvas they return at once.

## Decision

Option C, with the backends in `notemus_core`:

* `notemus_core` gets `src/vector/`: the display-list model (`DisplayList`,
  `DlCommand` and its subclasses, `DlPaint`, `DlPath`, `Affine2D`, clips and
  the element tree), an OpenType reader (`SfntFont`: `cmap`, `hmtx`, CFF
  charstrings with subroutines, TrueType `glyf`), a font subsetter that writes
  a CFF-flavoured OpenType subset, the SVG writer, and a vector PDF writer.
  All pure Dart, no new dependency (`archive` already provides zlib).
* `flutter_notemus` gets the recorder (`DisplayListCanvas`, `RecordingPath`,
  the call-site helpers) and the user-facing exporters (`ScoreSvgExporter`,
  `exportScoreToSvg`, `PdfExporter.exportPages(vector: true)`), which paint
  through the same code as `ScoreRasterizer` and `ScorePages`.

### Why the Flutter path cannot change

Every helper has the form `if (canvas is DisplayListCanvas) { record } else {
<the exact call that was there before> }`. On a real canvas the same `Canvas`
methods are called with the same arguments in the same order, so the pictures
the engine rasterizes are identical, and the goldens are too. The cost on
screen is one type test per text item and per element scope, and one boolean
read per `newPath()`.

### Why the backends are pure Dart

The SVG and PDF writers only read the display list, and the display list only
holds pure-Dart values. A display list can therefore be turned into SVG or PDF
by `dart run`, on a server or on the web. What still needs Flutter is
**producing** the display list from a `Score`, because the painters are
`dart:ui` code (see "Road to pure-Dart rendering" below).

### Glyphs keep their identity

A glyph command carries the SMuFL name, the code point, the font family, the
size and the baseline origin. The SVG writer draws it as `<text>` in an
embedded subset of the music font (`@font-face` with a `data:` URL), or as a
`<path>` defined once in `<defs>` and placed with `<use>`
(`glyphsAsPaths: true`). The PDF writer embeds the same subset as a
`/FontFile3 /Type1C` font, so glyphs and words are real text in the PDF, with a
`/ToUnicode` map. Subsetting writes a fresh CFF with the used glyphs only,
desubroutinized and unhinted, so the same code subsets Bravura (CFF), Greciliae
(TrueType, whose quadratic outlines convert exactly to cubics) and any
TrueType text face.

WOFF2 was not chosen: it needs a Brotli encoder, and there is no pure-Dart one
in the dependency tree. A subset is small enough as plain OpenType (a typical
score uses 20 to 60 glyphs; the subset is a few KB against 513 KB for
Bravura).

Bravura and Greciliae are under the SIL OFL 1.1, which allows embedding and
subsetting; the SVG and PDF writers add the OFL notice next to the embedded
font.

### The element map

Every command records the innermost element scope it was drawn in. An element
scope has a kind (`note`, `rest`, `chord`, `clef`, `beam`, `slur`, ...), an
id (the element's `xmlId` when it has one, otherwise a generated one), `data-*`
attributes (system, measure, staff, voice, onset) and the source object.
`DisplayList.items` lists every drawn item with its category (`notehead`,
`stem`, `beam`, `accidental`, `rest`, `articulation`, `dynamic`, `slur`, `text`,
`clefkey`, `barline`, `staffLine`, `ledgerLine`, ...), its glyph name, its
owning element and its bounding box. The SVG writer emits the same tree as
`<g id class data-*>` groups.

## Consequences

* SVG for one staff, for a multi-staff group, and per page; vector PDF pages.
* The goldens are untouched by construction; the CI golden job checks it.
* The engraving bench can read the element map instead of painting 11 themed
  layers (see `doc/vector-output.md`).
* A call site that paints a `TextPainter` directly, or builds a `Path()`
  directly, still works on screen but degrades in vector output: unknown text
  is dropped with a warning in `DisplayList.warnings`, and an unknown path is
  flattened from its `PathMetrics`. A test walks the corpus and fails when a
  warning appears.

## Road to pure-Dart rendering

What separates `Score -> SVG` from running without Flutter, in order:

1. **Text measurement.** Painters measure words and glyphs with `TextPainter`.
   Glyph advances can come from `SmuflMetadata` and `SfntFont`; words need the
   core `TextMeasurer` backed by `SfntFont` (`hmtx` plus kerning), which the
   font reader added here makes possible.
2. **Value types.** Replace `Offset`, `Rect`, `Size`, `Color` in the painters
   with `Offset2D`, `Rect2D`, `Size2D` and an ARGB int, as the layout engine
   already did.
3. **The canvas.** Replace `Canvas`, `Paint` and `Path` with a pure-Dart
   interface (`DisplayListBuilder`, already the shape of the recorder), with a
   Flutter adapter that forwards to `dart:ui`.
4. **Move the painters into `notemus_core`**, one renderer at a time, starting
   with the leaves (barlines, rests, articulations) and ending with
   `StaffRenderer` and `GrandStaffPainter`. Each move is checked against the
   goldens and against the display list recorded before the move.

Each step keeps the display list identical, so the SVG of the corpus is the
oracle for every move.
