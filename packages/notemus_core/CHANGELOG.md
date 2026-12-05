# Changelog

All notable changes to notemus_core are documented in this file.

The format is based on Keep a Changelog and this project follows Semantic Versioning.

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

### Added — tablature (#45)

- `Staff.tabTuning`, `Staff.capo`, `Staff.isTablature`,
  `Staff.effectiveTabTuning`, and `Staff.toTablature()` (the linked tab staff
  of a notation staff).
- `Note.tabTechniques` (`TabTechniques`: `TabLegato`, `TabSlide`, `TabBend`,
  `TabHarmonic`, vibrato, palm mute, let ring, dead, ghost and tapped notes).
- `TabString.alter`, `TabTuning.fromPitches`, `pitchAt`, `midiAt`,
  `defaultFor`, and the seven-string, five-string bass, ukulele and E-flat
  tunings. `TabFretting` places a pitch on a string and fret.
- MusicXML import and export of `<technical><string>/<fret>`, the guitar
  techniques, `<staff-tuning>`, `<capo>` and the TAB clef (which was written
  as a C clef).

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
