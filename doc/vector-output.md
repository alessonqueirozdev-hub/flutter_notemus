# Vector output: SVG and vector PDF

Design and rationale: [ADR-006](adr/ADR-006-vector-output-through-a-display-list.md).

The painters that draw a score on screen also draw it for export. A
`DisplayListCanvas` records what they draw into a `DisplayList` (pure Dart,
in `notemus_core`), and two pure-Dart writers serialize it: `SvgWriter` and
`PdfVectorWriter`. Nothing in the on-screen path changes.

## SVG

```dart
// One call: every staff group stacked in systems 800 px wide.
final svg = await exportScoreToSvg(score, width: 800);

// One SVG per page, in points, page for page like ScorePages and the PDF.
final pages = await exportScorePagesToSvg(score, format: const PageFormat());

// Finer control.
final exporter = ScoreSvgExporter(
  metadata: metadata,                       // loaded SmuflMetadata
  options: const SvgOptions(glyphsAsPaths: false, title: 'Ave Maria'),
  textFonts: {'Academico': academicoBytes}, // embed a text face
);
final staffSvg = await exporter.staffToSvg(staff, width: 900);
final groupSvg = await exporter.groupToSvg(pianoGroup, width: 900);
final pageSvg = await exporter.pageToSvg(scorePages, 0);
```

What the document contains:

* **SVG 1.1**, `viewBox` in the painter's units (logical pixels for staves,
  points for pages).
* **Glyphs keep their identity.** Each SMuFL glyph is a `<text>` with its
  code point and `data-glyph="noteheadBlack"`, in an embedded subset of the
  music font (`@font-face` with a `data:font/otf` URL; Bravura subsets are a
  few KB). With `SvgOptions(glyphsAsPaths: true)` each glyph outline is
  defined once in `<defs>` and placed with `<use>`, which needs no font
  support from the viewer (librsvg, Inkscape, print RIPs).
* **Text** (lyrics, titles, tempo marks, measure numbers) is `<text>` naming
  the families the painters used, each character at the x the screen used.
  A face given in `textFonts` is embedded as a subset; otherwise the viewer
  resolves the names. `textAsPaths: true` turns text into outlines too.
* **Element groups.** Every score element is a `<g id class data-*>`:
  `class="nm-note"`, `nm-rest`, `nm-chord`, `nm-clef`, `nm-keySignature`,
  `nm-timeSignature`, `nm-barline`, `nm-beam`, `nm-slur`, `nm-tie`,
  `nm-dynamic`, `nm-tuplet`, `nm-staffLines`, `nm-system`, `nm-staff`, ...,
  with `data-system`, `data-measure`, `data-onset`, `data-voice`,
  `data-pitch`, `data-duration`. The `id` is the element's `xmlId` when it
  has one. Style them with CSS, hit-test them in a browser, animate a
  playhead over `data-onset`.
* Fonts embedded in the output carry their licence notice in `<desc>`.
  Bravura and Greciliae are under the SIL OFL 1.1, which allows embedding
  subsets in documents; the subsets are renamed (`NotemusFont0`, ...) because
  both fonts reserve their names.

## Vector PDF

```dart
final bytes = await PdfExporter(score: score, metadata: metadata)
    .exportPages(format: const PageFormat(), vector: true);
```

Pages are the same `ScorePages` pages the raster path rasterizes. Lines,
beams, slurs and shapes are PDF paths; glyphs and words are text in embedded
CFF subsets (`/FontFile3 /Type1C`, up to 255 glyphs per font object) with a
`/ToUnicode` map, so titles and lyrics are selectable and searchable. Text
whose face is not given in `textFonts` uses a standard PDF font (Times or
Helvetica, not embedded). The raster path stays the default.

## Without Flutter

The writers are pure Dart. A display list built by hand, or by any other
painter, is serialized on the Dart VM:

```dart
import 'package:notemus_core/notemus_core.dart';

final fonts = VectorFontSet()..addBytes('Bravura', bravuraBytes);
final svg = SvgWriter(fonts: fonts).write(displayList);
final pdf = PdfVectorWriter(fonts: fonts).write([PdfVectorPage(displayList)]);
```

Producing the display list from a `Score` still runs the Flutter painters
(they measure text with `TextPainter`). ADR-006 lists the steps that remain
before `Score -> SVG` runs on the plain Dart VM.

## Recording any painter

```dart
final list = DisplayListCanvas.record(size, (canvas) {
  myCustomPainter.paint(canvas, size);
});
```

Third-party painters record faithfully when they paint text through
`paintTextPainter(canvas, painter, offset)` and build paths with
`newPath()`; both behave exactly like `painter.paint(canvas, offset)` and
`Path()` on a real canvas. Anything the recorder could not represent is
listed in `DisplayList.warnings`.

## Gregorian chant and Jianpu

Their painters paint text through `paintTextPainter` and paths through
`newPath()`, so `ScoreSvgExporter.recordPainter(size, painter.paint)` records
them (Greciliae neumes as glyphs, Jianpu numerals as text). They do not yet
open element scopes, so their SVG has no per-neume or per-note groups: that is
a follow-up.
