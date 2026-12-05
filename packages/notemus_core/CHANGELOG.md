# Changelog

All notable changes to notemus_core are documented in this file.

The format is based on Keep a Changelog and this project follows Semantic Versioning.

## [Unreleased]

### Fixed — importers never crash, hang or exhaust memory

Every import entry point now returns a result or throws a `FormatException`
(see "Malformed and hostile input" in the README). Fuzzing found 60 distinct
failures in 17,043 cases (15 minutes, seed 2): 13 `TypeError`s in
`SimpleJsonParser`, `UnsupportedError`s from `NaN`/`Infinity` reaching
`round()`/`toInt()` in the importers and the MIDI mapper, `ArgumentError` from
`Pitch.fromString` in JSON, `XmlNodeTypeException` for two DOCTYPEs, hangs on
a huge `dots`, `<forward>` or `<staves>` value and on GABC regular-expression
backtracking, and a `<forward>` that allocated 250 million rests. The same run
now finds none.

- New `ImportLimits` (input length, nesting depth, staves, `.mxl` entries,
  inflated size, compression ratio) and `ImportLimitException`.
- `.mxl` entries are inflated under a size and ratio cap, enforced while
  inflating, so a zip bomb whose header lies is stopped at the limit.
- New last-resort guard: an unexpected error becomes a `NotationImportError`
  (a `FormatException`), counted in `ImportGuard.unexpectedErrors`.
- Numbers read from documents are dropped when non-finite or beyond ±2^31;
  meters and tuplet ratios need both terms in 1..1024; dots are clamped to 8;
  `<forward>` padding to 64 whole notes. Each is reported in `warnings`.
- Linear time: importers no longer call `Measure.add` per element (it re-summed
  the bar each time, O(n²) per bar), and `MusicDuration.absoluteValue` is
  O(1) instead of a loop over the dots.
- `MidiFileWriter` bridges gaps longer than a delta time instead of looping
  for ever in its VLQ encoder, writes negative ticks at 0, and throws an
  `ArgumentError` for more than 65535 tracks. `MidiMapper` no longer throws on
  an infinite or `NaN` duration.
- Fuzzing in `test/fuzz/` (fixed seeds on every PR) and `tool/fuzz.dart`
  (open-ended, optional coverage guidance).

## [3.0.0] - Unreleased

First release as a package of its own. The code is the Flutter-free part of
[flutter_notemus](https://pub.dev/packages/flutter_notemus) 3.0.0, moved
without behavioural changes:

- the music model (`Staff`, `Measure`, `Note`, `Chord`, `Pitch`, …);
- the MusicXML, MEI, JSON and GABC importers and exporters;
- the MIDI mapping, the MIDI file writer and the playback plan;
- the accidental resolver, staff position calculator and jianpu pitch mapper.

`flutter_notemus` re-exports all of it, so apps that import
`package:flutter_notemus/flutter_notemus.dart` see the same names as before.

The changes in code:

- `BoundingBox`, `PointF2D` and `SizeF2D` no longer convert to and from
  Flutter's `Rect`, `Offset` and `Size` themselves. Those conversions are
  extensions in `flutter_notemus`.
- New immutable geometry value types, `Offset2D`, `Size2D` and `Rect2D`
  (`src/geometry/geometry.dart`), with Flutter's own formulas, so results are
  bit-identical to `Offset`, `Size` and `Rect`.
- `GlyphMetrics` and `SmuflJsonGlyphMetrics` (`src/smufl/glyph_metrics.dart`):
  SMuFL font metrics read from the font's metadata JSON, with no asset
  loader. The SMuFL positioning engine, the grace-note geometry and the beam
  analyzer moved here and read them.
- `ChordLayout` and `ChordGeometry` (`src/layout/chord_geometry.dart`): the
  horizontal geometry of a chord, plus `AccidentalGlyphs` and `RestGlyphs`.
- `TextMeasurer` (`src/layout/text_measurer.dart`): the interface through which
  the layout measures text; the host implements it.
- `GlyphMetrics.glyphAdvanceWidth`.
- `LayoutEngine`, `PositionedElement`, `LayoutResult` and `LayoutCursor`
  (`src/layout/layout_engine.dart`), exported with the geometry, metrics and
  text-measurer types: the whole layout runs without Flutter.
  `ApproximateTextMeasurer` estimates text widths when the host has no text
  engine.
- The spacing engine and its collision detector, the slur calculator and
  `MeasureValidator` moved here and use those types.
  `MeasureValidator.printValidationReport` sends its lines to an optional
  `log` callback (default `print`).
