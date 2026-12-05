# Changelog

All notable changes to notemus_core are documented in this file.

The format is based on Keep a Changelog and this project follows Semantic Versioning.

## [Unreleased]

### Added — the editing layer (#17)

- **`EditSession`**: edits a `Score` in place through the commands of a
  notation editor, with undo and redo (each command, or each `group` of
  commands, is one step; undo restores the very same element objects),
  rollback of a command that throws, and change notifications
  (`addListener`, `changes`) naming the measures each change touched. See
  `doc/EDITING.md` in the repository.
- **Selection** (`EditSelection`: `ElementSelection` for one element or a
  non-contiguous list, `RangeSelection` for staves × time, whole measures
  included) and navigation (next/previous element, next/previous measure,
  staff up/down, chord tones, Shift to extend a range).
- **Note input** (`NoteInputState`, `EditorMode`): selection and insertion
  modes, a cursor that advances by the current duration and crosses
  barlines, the duration number keys (`1` = 64th … `7` = whole), A–G entry in
  the octave nearest the previous note and with the key's alteration.
- **Commands**: notes, rests, chords and intervals, dots, ties, accidentals
  and respelling, chromatic/diatonic/octave transposition, voices 1–4,
  tuplets, grace notes, articulations, ornaments, dynamics, hairpins, slurs,
  lyrics (syllables with hyphens and melismas, verses), clef and key changes
  mid-score, inserting and deleting measures, copy/cut/paste of a range, and
  `ScoreCommand` for your own.
- **Bar semantics**: overwrite mode (the music after a written note does not
  move); a note that does not fit the bar is tied across the barline; deleting
  leaves rests, not gaps; capacity is per voice; ties that no longer join two
  equal pitches are removed. A randomized test checks after every step that
  bars hold exactly their meter, ties are sound, and undoing everything
  restores the original objects.
- `ScoreTime` (exact fractions of a whole note, tuplets included),
  `DurationMath` and `PitchMath`.

### Added — breath marks in the editor

- `addBreathMark` writes a breath mark after each selected note.

### Added — re-barring (#46)

- **`rebar(Staff)`**: a pure function returning a new `Staff` in which no bar
  holds more than its meter. Each voice carries its overflow into the next
  bar; a note straddling the barline is split and tied (it still sounds as one
  note), pickups and unmetered bars are left alone, and an over-full voice 2
  does not move voice 1's barlines. `RebarResult` reports what moved. Opt-in:
  no importer calls it.
- **Insert mode** in the editor: `enterNote(..., shift: true)` pushes the
  rest of the voice later and re-bars it, tying across each barline where a
  note is cut.
- **`EditSession.setTimeSignature`** changes the meter mid-score and re-bars
  every staff up to the next meter change; `rebarOverfullMeasures` re-bars an
  imported score as one undoable step.

### Fixed — editing

- Deleting bars keeps the clef, key and meter in force for the music after
  them.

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
