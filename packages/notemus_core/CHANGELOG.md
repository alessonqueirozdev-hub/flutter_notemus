# Changelog

All notable changes to notemus_core are documented in this file.

The format is based on Keep a Changelog and this project follows Semantic Versioning.

## [Unreleased]

### Added — chord painter (ADR-006, step 3)

- `ChordPainter`: a whole chord on a `NotationCanvas` from its
  `ChordGeometry`, with the beamed-chord controls (`suppressStem`,
  `suppressFlag`, `stemEndY`, `stemAnchor`) and hooks for the glyphs it
  draws, its dynamic and its lyrics.
- `AugmentationDotPainter.paintDots`: dots for one notehead of a chord.

### Added — note painter (ADR-006, step 3)

- `NotePainter`: a whole note on a `NotationCanvas` (ledger lines,
  accidental, notehead, stem, flag or tremolo, articulations, ornaments,
  augmentation dots), with hooks for the glyphs it draws and for the parts
  the core does not paint yet (a note's dynamic and lyrics). `beamCountFor`
  and `stemUpFor` are its helpers.

### Added — text for score painters (ADR-006, step 3)

- `TextFace`, `TextRun`, `TextRunStyle`: one line of text laid out with the
  x of every character, its width, height and line metrics. `SfntTextFace`
  lays it out in pure Dart over `TextShaper` and a `TextFontCollection`; the
  Flutter package's face is the engine's, so the same interface gives the
  same positions on both sides (measured within 0.001 px on Linux).
- `NotationCanvas.drawTextRun`, recording a run at its first character's
  box, on its baseline, as a recorder reads a laid-out line.
- `LyricPlacement` (where the lyric line goes) and `LyricPainter` (a
  syllable centred on its note).
- Fixed: `TextShaper` no longer forms the optional ligatures (`liga`,
  `clig`) in letter-spaced text, as CSS asks and Flutter's engine does; "fi"
  with letter spacing was 0.14 px narrower than the screen at 9 px.

### Added — note primitive painters (ADR-006, step 3)

- `StemPainter`, `FlagPainter`, `AugmentationDotPainter`,
  `LedgerLinePainter` and `AccidentalPainter` (`paintDecorated` for an
  accidental between parentheses or brackets).
- `SMuFLPositioningEngine` is exported (the painters take it).

### Added — ornament and tuplet painters (ADR-006, step 3)

- `OrnamentPainter` (ornament signs on their optical centre, grace notes
  and their tapered slurs, arpeggio signs) and `TupletBracketPainter`
  (`TupletBeamLine`; the bracket sloped with the notes and clear of the
  beams, the numeral on it with a white mask).
- `NotationCanvas.drawRoundRect`; `stemVoiceFor` (how a layout's stem
  decision and a voice number decide a stem).

### Added — score painters (ADR-006, step 3)

- `MusicFontFace`: the music font as a painter draws with it (the family,
  glyph names to code points, the line a one-glyph run lays out to), and
  `SfntMusicFontFace`, read from the font file and SMuFL's metadata.
- `drawSmuflGlyph`, `drawSmuflGlyphWithBBox` (with `GlyphPlacement`: box
  alignment, size, rotation, scale, fallback glyph, baseline correction) and
  `drawSmuflGlyphAlignedToAnchor`: glyph placement on a `NotationCanvas`,
  returning a `PlacedGlyph` for collision tracking; `quantizeGlyphFontSize`.
- `BarlinePainter`, `RestPainter`, `ArticulationPainter`, `BreathPainter`:
  the first painters moved out of package:flutter_notemus.

### Changed — vector fonts by style

- `VectorFontSet` holds several faces per family (regular, italic, bold,
  bold italic) and `resolve` takes the run's weight and slant, picking the
  face as `TextFontFamily.match` does; a synthetic bold or slant is used only
  when the family lacks the face. `TextFontCollection.toVectorFontSet` now
  hands over every face, not just the regular one.

### Changed — several voices on one staff (doc/engraving/voices.md)

- `LayoutEngine.stemDirections` / `stemDirectionOf` (new, identity-keyed,
  ADR-005): `StemDirection.up`/`down` where another voice of the staff is
  present during the note (a printed rest counts, an invisible `Space` does
  not), `StemDirection.auto` (by staff position) elsewhere, widened to whole
  beam groups. A `Voice.forcedStemDirection` against the parity rule is
  honoured everywhere. `PositionedElement.stemDirection` carries it;
  `ChordLayout.resolveStemDirection` and `resolveGeometry` take it as
  `stemDirection`. The beam analysis forces a group's direction only in a
  polyphonic passage.
- `LayoutEngine.restStaffPositions` / `restStaffPositionOf` (new): a rest of
  a polyphonic passage moves away from the other voices' noteheads, stems and
  accidentals by whole staff spaces; a rest under a beam of its own voice
  moves towards the notes until it clears the beam; a rest of a single-line
  passage keeps the standard place whatever its voice. A voice whose bar is
  one whole-bar rest has it centred in the bar.
- `_layoutMultiVoiceMeasure` spaces a bar on the union of its voices' onsets
  (each voice asks the unchanged spacing law for the room since its own
  previous event; the column takes the largest), instead of interpolating
  voices 2+ on voice 1's timeline. A mid-measure clef/key/meter takes its own
  column and is applied in time order across voices. Seconds and unisons of
  different values between voices move the lower note one notehead right
  (the dotted upper note when only it is dotted), with the room reserved;
  this replaces the post-layout `_resolveCrossVoiceCollisions`, which moved
  the lower voice LEFT. Tuplet notes of a polyphonic bar are now registered
  for beams and positions like a one-voice bar's.
- Columns are aligned on the reading point the spacing law measures
  (`_anchorOffset`); an event's accidental clears every voice's last ink; an
  event after a `Space` is the gap's law distance after it.
- Engraving bench, full corpus, with the shortest-relative law: rest
  collisions with notes, stems, beams and accidentals 2 427 → 226; backward
  onset columns 378 → 90; median CV 0.167 → 0.142; layout about 13 % slower
  on polyphonic music.

### Added — a pure-Dart drawing surface (ADR-006, step 2)

- `NotationCanvas`: what a score painter needs from a canvas (save/restore,
  transforms, clips, lines, rectangles, ovals, paths, SMuFL glyphs and text
  runs placed by their baseline origin, element scopes), on core value types
  with no `dart:ui`.
- `DisplayListBuilder`, a `NotationCanvas` that records into a
  `DisplayList`: the recording state package:flutter_notemus's
  `DisplayListCanvas` used to hold, now in pure Dart.

### Changed — Edwin first

- `kNotemusTextFamilies` starts with `Edwin`, the text face
  package:flutter_notemus now ships and draws every string in.

### Added — chord symbols

- `ChordSymbol`, a `MusicText` of `TextType.chord` (so code reading chord
  symbols as text keeps working) with a structured reading: `root` and `bass`
  (`ChordStep`), `kind` (`ChordKind`, the MusicXML `<kind>` vocabulary),
  `degrees` (`ChordDegree`: added, altered, omitted), `kindText`, "no chord"
  (`ChordSymbol.noChord`, N.C.), literal text, an `offset` in the bar for a
  chord change in the middle of a note, and an optional `ChordShape`.
  `ChordSymbol.parse` reads the common text spellings (`Cmaj7`, `CΔ7`,
  `F#m7b5/E`, `G7(b9,#11)`, `C7sus4`, `C6/9`, `N.C.`); `text` is the ASCII
  spelling it reads back; `transposed` respells root and bass.
- `ChordSymbolTypesetter` and `ChordSymbolStyle`: how a symbol is printed
  (runs of text and SMuFL `csym*` glyphs, the extension raised), in the
  standard, jazz or classic signs.
- `MarkKind.chordSymbol`: chord symbols are placed by `MarkPlacer` above the
  expression text and below tempo and rehearsal marks, on one line per system
  where the room allows (`MarkPlacementMetrics.alignChordSymbols`).
  `DlCategory.chordSymbol` classifies their ink in a display list.
- Import and export in every format that carries chord symbols: MusicXML
  `<harmony>` (root, kind and its text, degrees, bass, `<frame>` diagrams,
  `<offset>`; Roman numerals and functions as `HarmonicLabel`), MEI `<harm>`,
  ABC `"G7"`, Humdrum `**mxhm`, MuseScore `<Harmony>`, Guitar Pro chords, LilyPond
  `\chordmode` (`ChordNames`), and a `chordSymbol` element in JSON. Before,
  MusicXML dropped them on import, and the MusicXML, MuseScore, Guitar Pro
  and JSON exporters dropped the ones other importers read.
- Editing: `EditSession.setChordSymbol`, `enterChordSymbol` (type a symbol
  and move to the next event) and `chordSymbolAt`; transposing a selected
  passage (`transposeChromatic`, `transposeDiatonic`) respells its chord
  symbols with the notes.
- Layout: neighbouring events that both carry a chord symbol, and the last
  event of a bar, keep the room their symbols need.
- `tool/chord_symbol_census.dart` counts the chord symbols of a corpus, the
  imported ones and the ones that survive a round trip per format.

### Changed — shortest-relative horizontal spacing

- `LayoutEngine` spaces with `SpacingLaw.shortestRelative` by default:
  `IntelligentSpacingEngine.lawDistance(duration, reference)` gives the
  onset-to-onset distance in a system whose shortest value is `reference`
  (`quarterSpace * shortestHalvingRatio ^ log2(quarter / reference) *
  sqrt(duration / reference)`), widened only where an accidental, a
  displaced head, a flag or a lyric syllable would otherwise come closer
  than `noteClearance` / `lyricClearance`. Rests are spaced like notes, and
  the distance is measured between the points the eye reads (the left edge
  of a notehead or of a rest glyph). Only the stem rules of the optical
  compensation apply (`OpticalCompensator.calculateStemCompensation`).
- A measure ends `barlineAllowance` beyond its last event's own distance,
  with `barlineSpaceAfter` after the barline and at least
  `barlineSpaceBefore` before it (3 and 2.5 spaces before). A syllable
  stays clear of the barline on both sides.
- Tuplets: `TupletGrid.slotWidths(slotLaw:)` places a tuplet's notes on the
  same law at their sounding duration; the engine publishes the slots it
  used in `LayoutEngine.tupletSlotWidths` for the renderers.

### Added

- `SpacingLaw`, `SpacingPreferences.legacy` (the previous law, bit for bit)
  and the law's constants on `SpacingPreferences` (`quarterSpace`,
  `shortestHalvingRatio`, `noteClearance`, `lyricClearance`,
  `barlineSpaceAfter`, `barlineAllowance`, `barlineSpaceBefore`).
  `SpacingPreferences`, `SpacingLaw`, `SpacingModel` and
  `IntelligentSpacingEngine` are exported from `package:notemus_core`.
- `LayoutEngine(spacingReference:)`, `effectiveSpacingReference`,
  `shortestDurationIn` and `spacingPreferences`.
- `MeasureSpan.shortest` / `reference` and
  `SystemBreakerOptions.referenceExponent`: the breaker predicts a
  measure's width in each candidate system from that system's shortest
  value (`SystemBreaker.elasticOf`). `SystemBreakerOptions.shortLastPenalty`
  keeps a piece from ending with a lone measure.

### Added — pure-Dart text layout (ADR-006, step 1)

- `TextShaper.shape` lays out one line of text from the font files, with no
  Flutter: `cmap`, GSUB ligatures (`ccmp`, `locl`, `rlig`, `clig`, `liga`),
  GPOS pair kerning (or the legacy `kern` table), per-character fallback
  along a family chain, letter and word spacing, and the line metrics
  Flutter's engine reports (ascent, descent and line gap from `hhea`, or
  `OS/2` with `USE_TYPO_METRICS`; with a `height` multiplier half the gap
  joins each side and the sum is scaled to `fontSize * height`; the line
  height is rounded to a whole pixel). `ShapedText` gives `width`, `height`,
  `alphabeticBaseline`, the glyphs and the x of every character.
- `AdvanceScaling.freeType` reproduces how FreeType scales advances (Flutter
  on Linux and Android: the size truncated to 1/64 px); `exact` is the font's
  own design.
- `SfntTextMeasurer`, a `TextMeasurer` over a `TextFontCollection` (faces by
  family, matched by weight and slant with the CSS rules Flutter uses), for
  `LayoutEngine(textMeasurer: ...)` on a server or in a CLI.
- `SfntGlyphMeasurer.measure`: a SMuFL glyph's width, height and baseline as
  the painters' one-character `TextPainter` reports them, and its exact ink
  box (curve extrema).
- Measured against `TextPainter` (package:flutter_notemus,
  `test/text/sfnt_text_parity_test.dart`): see `doc/pure-dart-text.md`.

### Added — vertical spacing

- `VerticalSpacing`: least distances between staves (grand staff, bracketed
  group, two parts) and systems, and the clear room kept between the ink of
  two staves; `VerticalSpacing.fixed()` for the fixed spacing used before.
  `PageFormat.verticalSpacing` (adaptive by default).
- `VerticalContour` and `VerticalContour.clearance`: the top or bottom outline
  of a staff's ink, and the distance at which two outlines clear.
- `InkProfile.topContour`, `bottomContour`, `columnCount`.
- `SystemExtent.topContour`, `bottomContour`, `contourResolution`;
  `PagePlanner.separation`. With outlines the planner stacks two systems by
  them (never further apart than by their boxes); without, by their boxes as
  before.

### Added — beamed chords

- `BeamGrouper` beams chords like notes; `BeamGrouper.chordBeamKey` names the
  note that stands for a chord in the beam maps (`LayoutEngine.beams`,
  `beamOf`), and `AdvancedBeamGroup.stemStartY` / `stemNoteXOffset` record
  where a chord's stem starts. Without a voice forcing it, a group's stem
  direction counts every notehead of its chords.

### Changed — mark placement

- `FloatingMark.ink`: the boxes a mark's ink really covers (a hairpin's two
  lines). With no clear place, the overlap is counted on them; once placed
  the mark still claims its whole box. `MarkPlacer.place` takes `strokes` /
  `belowStrokes` / `aboveStrokes`, the slurs, ties and beams of each staff: a
  stroke through a hairpin's wedge counts as if the wedge were ink.
- `FloatingMark.extender`: a lyric hyphen or melisma line. The lyric line
  clears it wherever the line still fits; otherwise the syllables alone place
  the line.

### Fixed — MusicXML import builds the bars and voices the file encodes

Measured with the new `tool/mxl_integrity.dart` (and
`tool/mxl_integrity_verovio.py`, which reads Verovio's score-time onsets from
its MEI) on the 570 files of the engraving bench (before: `master` 93fbedf):

| | before | after |
|---|---:|---:|
| bars overfull because of the import | 782 | 4 |
| voices with no rhythmic content | 2 237 | 7 |
| tuplet noteheads outside their tuplet | 3 149 (732 bars) | 0 |
| short first bars not marked implicit | 76 | 1 |
| bars whose onsets differ from Verovio's | 1 734 (8.78 %) | 51 (0.26 %) |
| notes with Verovio's onset | 96.57 % | 99.90 % |
| LilyPond MIDI notes found in the model's MIDI (`tool/lilypond_midi_check.dart`) | 77.30 % | 90.08 % |

- Every note lands on the file's time cursor. A voice whose next note starts
  after its content ends is padded with invisible `Space` (inside a hidden
  `Tuplet` when the gap is a tuplet fraction; inside an open tuplet, in
  written time); this used to happen only after `<forward>`, so a voice
  entering after a plain `<backup>`, or returning from the other staff of a
  piano, slid back. A note that starts before its voice has ended (one
  `<voice>` number for two lines, or none at all) opens a new voice.
- `<direction><staff>` is read: a piano's dynamics, hairpins and texts are no
  longer repeated on both staves. Directions, mid-bar attributes and barlines
  go to the lowest-numbered voice with an event boundary where they were
  read, so a piano's lower staff (voices 5-8) no longer gets a voice 1 with
  nothing in it.
- The chord tones of a tuplet's last note stay inside the tuplet.
- `Chord.isGraceChord`: a chord of grace notes takes no time in
  `Measure.musicalValueOf`, `Tuplet.totalDuration`, the layout's onsets and
  `MidiMapper` (it used to count its written value; the MEI and MuseScore
  importers build such chords too). Grace notes no longer end a triplet
  written without a bracket.
- The cursor counts quarter notes, so a `<divisions>` change in a bar keeps
  the positions after it.
- A short first bar is marked implicit when every part agrees (a pickup
  without `implicit="yes"`).
- A whole-bar rest lasts its own `<duration>`: in 5/4 or 9/8 the longest
  value that fits plus invisible space, where it used to be a whole rest; a
  `<type>whole` no longer overfills a 3/4 bar.
- `<senza-misura/>` is free time; `<beats>3+2</beats>` and composite meters
  (`2/4` + `3/8`) are additive meters, where the first was dropped and the
  second read as its first pair.
- A `<time-modification>` that contradicts the note's `<duration>` yields to
  it when the duration implies a whole `normal-notes` (nested tuplets written
  with a product ratio in another unit, LilyPond test 23d).
- `scoreFromMusicXML` reports overfull bars too, naming the bar and the part
  ("Measure 7 (part "P1", staff 2) holds ..."), and a voice whose note values
  fall short of its `<duration>`s. The music is kept as written.
- `MusicXMLParser.scoreToMusicXML` writes `Space` as `<forward>`, so the
  padding comes back.
- The MEI importer folds the voice 1 it made for a bar's clef and barlines
  into the lowest layer when the staff's layers are numbered from 5.
- Regression tests: `test/musicxml_integrity_test.dart`. The MEI-fixture
  round trips through ABC and MuseScore compare voices by rank, since those
  formats number a staff's voices by position.

### Added — placement data for floating marks

- `Dynamic.placement` (above/below, null = the engraver decides) and
  `Dynamic.visible`, `TempoMark.visible`, `MusicText.visible` (false for a
  mark kept for playback but not printed).
- `InkProfile`, `FloatingMark`, `MarkPlacer` and `MarkPlacementMetrics`
  (`src/layout/mark_placement.dart`): the pure-Dart placement of dynamics,
  hairpins, text and lyrics against a staff's ink, used by flutter_notemus.

### Fixed — MusicXML directions

- A `<direction>` goes to the staff its `<staff>` names: in a two-staff part
  every direction used to be added to both staves, so each dynamic of a piano
  part was printed twice.
- Dynamics and expression text are filed in front of the next note of their
  own voice at the same time, instead of at the current end of voice 1 (a
  left-hand "p" written after a `<backup>` landed on the barline).
- `placement` and `print-object="no"` are read; a bare `<sound tempo>` gives
  a `TempoMark` that is not printed, and a metronome mark with the words
  around it in one `<direction>` ("Allegretto. (" q = 96 ")") gives one
  `TempoMark` with both.
- The MusicXML exporter writes `Dynamic.placement` and marks a hidden tempo
  `print-object="no"`. MEI `@place` on `<dynam>`/`<hairpin>` and the JSON
  model fields `placement`/`visible` are read.

### Added — slur and tie shaping against ink (internal)

- `SlurShaper` (in `lib/src/layout/slur_shaper.dart`, not exported) shapes
  slurs and ties against an `InkObstacleMap` of the ink between their ends:
  a cubic Bézier whose height follows the span, an endpoint pass, a slope
  limit, and an obstacle pass that moves the control points (or, near an
  end, the end) outward until a minimum clearance holds, keeping the curve
  convex. Ties are shortened past dots and accidentals and kept off staff
  lines. Used by `flutter_notemus`; see `doc/engraving/slurs-and-ties.md`.

### Changed — beam placement

- `BeamAnalyzer` places the primary beam with a scored search on a
  quarter-space grid (`placeBeam`): slant from `idealSlantSpaces` (Gould's
  interval table, horizontal for concave, equal-ended and alternating groups,
  at most `kMaximumBeamSlope` of the width), every stem at least
  `minimumStemLengthSpaces`, the nearest note at the standard length, notes
  far outside the staff reaching the middle line, and every beam level that
  touches the staff quantized (`isQuantizedBeamCentre`: straddle, sit or
  hang). The rules are in `doc/engraving/beams.md`.
- `analyzeAdvancedBeamGroup` takes an optional `stemDirection` and
  `obstacles` (`BeamObstacle`: another voice's noteheads and rests the beam
  must clear); the layout passes both for groups in polyphonic bars, and
  tracks open groups per voice. `RestGlyphs.staffPositionFor` is the rest
  position rule `RestRenderer` draws with.
- `BeamGrouper` puts chords on the beaming timeline as boundaries.

### Fixed — `overrideNoteX` moves the beam ends with the note

- `LayoutEngine.overrideNoteX` also moves the end of every
  `AdvancedBeamGroup` anchored on the note (the left end on its first note,
  the right end on its last), so a caller that moves notes after layout no
  longer leaves a sloped beam extrapolated away from its stems.

### Added — LilyPond import and export

- `LilyPondExporter.scoreToLilyPond` / `staffToLilyPond` write a
  self-contained LilyPond 2.24 file: one variable per voice in absolute
  pitches with bar checks, `StaffGroup`/`PianoStaff`/`GrandStaff`/
  `ChoirStaff`, `Staff`/`TabStaff`, `Voice`, `Lyrics` (`\lyricsto`),
  `ChordNames` and `FiguredBass` contexts, a `\layout` score and an
  `\unfoldRepeats` `\midi` score. Everything the model holds that LilyPond
  can say is written (see the README); repeats become `\repeat volta` with
  `\alternative` where they nest. LilyPond 2.24.4 compiles 497 of the
  570 exports of the engraving-bench corpus with no error and no warning
  (none fails), and on the 382 files whose bars fill their meter its MIDI
  shares 96.30 % of its notes with the model's MIDI.
- `LilyPondParser.scoreFromLilyPond` / `parseStaff` read the subset of the
  input language listed in the README: absolute, `\relative`, `\fixed` and
  `\transpose`d note entry with duration carry-over and `q`, chords, ties,
  slurs, beams, tuplets, grace notes, articulations, dynamics, clefs, keys,
  meters, `\partial`, `\bar`, `\repeat` with `\alternative`, variables,
  contexts, `<< >>` and `\\` voices, lyrics, chord names, figured bass and
  `\header`. `\include` is never followed and Scheme is never evaluated.
  MusicXML → model → LilyPond → model keeps 99.26 % of the corpus items
  (345 identical models, no failure); the hand-written fixtures read
  back as LilyPond plays them.
- `NotationFormat.lilyPond`, `NotationFileFormat.lilyPond` (`.ly`, `.ily`)
  in `NotationParser` and `NotationConverter`; fuzz targets, a grammar
  generator and mutators for LilyPond; `tool/lilypond_round_trip.dart` and
  `tool/lilypond_midi_check.dart`.

### Added — playback follows D.C., D.S., Fine and Coda

- `MidiGenerationOptions.followJumps` (default false): `MidiMapper` and
  `PlaybackPlan` also follow D.C., D.S., Fine, To Coda and Coda, not only
  repeat barlines and endings. `MidiSequence.playedMeasures` and `noteSpans`
  still name the written bars, with their repeat pass, so a playhead keeps
  working. After a jump, repeats are not taken again and only the last
  ending plays; a plain D.C./D.S. stops at Fine, else takes the coda.
- `unfoldScore` returns the score in playing order (`UnfoldedScore`: a
  linear score with no repeats or jumps left, and the written bar each
  played bar comes from as a `PlayedBar`). It moved here from `notemus_cli`.
  A repeat with no count plays as many times as its endings number.

### Added — Display list and pure-Dart SVG / PDF writers (ADR-006)

- `DisplayList` and its commands (`DlLine`, `DlRect`, `DlOval`,
  `DlPathCommand`, `DlGlyph`, `DlText`), `DlPaint`, `DlPath`, `Affine2D`,
  clips and element scopes: a renderer-agnostic record of what a painter drew,
  with glyph identity. `DisplayList.items` resolves each command to a
  `DlCategory` (notehead, stem, beam, slur, ...), its glyph name, its owning
  element and its bounding box.
- `SvgWriter` (SVG 1.1; glyphs as `<text>` in an embedded font subset or as
  `<path>` outlines; `<g id class data-*>` per element) and
  `PdfVectorWriter` (PDF 1.6; paths, CFF font subsets as `/FontFile3
  /Type1C` with `/ToUnicode`, standard-14 fallback for text without a face).
- `SfntFont` reads OpenType and TrueType fonts (`cmap`, `hmtx`, CFF
  charstrings with subroutines, `glyf` with composites) and `FontSubset`
  writes a renamed, desubroutinized CFF-flavoured OpenType subset or a bare
  CFF. No new dependency; written from the OpenType and CFF specifications.

### Added — Humdrum **kern import and export

- `KernParser.scoreFromKern` / `parseKern` read a Humdrum document, written
  from the Humdrum reference (no code ported from humlib or Verovio):
  spines and their manipulators (`*^`, `*v`, `*x`, `*+`, `*-`), split
  spines as voices, `*staff`/`*part` and `!!!system-decoration` as staves and
  groups, reference records into the header and `Score.metadata`
  (`'humdrum.references'`), `**kern` pitches, accidentals (with editorial
  ones declared by `!!!RDF**kern`), durations with dots, reciprocal and
  rational tuplet values, rests, grace notes, ties, slurs and phrases with
  elision, beams, articulations, ornaments, clefs, keys and key
  designations, meters, `*met`, `*MM`, instruments, transposition, octave
  marks, section labels as endings, every barline style and number,
  `!LO:TX` text, `**dynam` (dynamics and hairpins), `**text`/`**silbe`
  (lyrics, one spine per verse) and `**mxhm`/`**harm` (chord labels).
- `KernExporter.scoreToKern` / `staffToKern` (and `KernParser.scoreToKern`)
  write valid `**kern` that the importer reads back to the same model for
  everything `**kern` expresses: model → `**kern` → model keeps 99.65 % of
  the items of the 570-file engraving-bench corpus (MusicXML → model →
  `**kern` → model; 331 identical models, no file fails), and Verovio
  6.4.1 loads and renders all 570 exported files without an
  error. Where `**kern` has no standard spelling the exporter writes Humdrum
  layout parameters that other readers ignore (`!LO:NM:tup=` for tuplet
  grouping the durations cannot imply, `*voiceN` for model voice numbers,
  `*IG"` for a group label) and pads short voices with invisible rests
  declared by an RDF signifier.
- `NotationFormat.humdrum`, `NotationFileFormat.humdrum` (`.krn`): format
  detection, `NotationParser.parseStaff` and `NotationConverter`.
- Fuzzing: `**kern` targets, a generator with balanced and unbalanced spine
  manipulators, Humdrum mutators and `.krn` seeds; every importer still
  throws only `FormatException`.
- `tool/kern_round_trip.dart` measures the round trip over a directory;
  `tool/verovio_check.py` also checks `.krn` files and runs each file in its
  own process, so a crash inside Verovio fails one file, not the run.

### Added — MuseScore import and export

- `MuseScoreParser` reads MuseScore files: `.mscx` (XML) and `.mscz` (the
  ZIP MuseScore saves by default), from MuseScore 3 and 4 in full and
  MuseScore 2 on a best-effort basis; MuseScore 1 is refused with a
  `FormatException`. It reads the metadata and title frame; parts, staves,
  instrument names, transposition (MuseScore stores concert pitch, the model
  keeps the written pitch, spelled with `tpc2`), brackets, barline spans and
  tablature tuning; pickups and irregular bars, repeats, voltas, jumps,
  markers and line/page breaks; up to four voices per staff; chords, rests,
  grace notes, nested tuplets, ties, slurs, hand-set beams, articulations,
  ornaments, fermatas, arpeggios, single-chord tremolos, cross-staff notes,
  fret and string; clef, key and meter changes; dynamics, hairpins, tempo,
  staff, system and expression text, rehearsal marks, chord symbols, octave
  lines, breath marks and caesuras; lyrics with syllables and verses.
- `MuseScoreExporter` writes MuseScore 4.60 `.mscx` and `.mscz`; what it
  writes reads back to the same model (`MuseScoreExporter.notExported` lists
  what does not survive).
- `NotationFormat.museScore`, detected by `NotationParser`, and
  `NotationFileFormat.mscx` / `.mscz` in `NotationConverter`.
- `.mscz` is read through `readZipEntry`, under the `.mxl` reader's size and
  ratio limits.
- Fuzz targets for `.mscx` and `.mscz` (including an export round trip) and
  MuseScore seeds in the fixed-seed run.
- `tool/musescore_corpus.dart` measures import, the MuseScore 3/4 agreement,
  the cross-check against MusicXML of the same songs and the MusicXML ->
  MuseScore -> model round trip on the OpenScore Lieder corpus
  (`tool/musescore_lieder.py fetch` downloads it, pinned).

### Added — ABC notation import and export

- `AbcParser` reads ABC 2.1 (abcnotation.com/wiki/abc:standard:v2.1):
  `parseTunes` (every tune of a file), `scoreFromAbc`/`tuneFromAbc` (one tune,
  picked by its `X:` number), `tuneNumbers`, `parseStaff`. Header fields
  (`X T C L M K Q V P W`, the rest into `Score.metadata` as `abc.*`), meters
  (`C`, `C|`, `none`, additive), keys with modes, explicit accidentals,
  `clef=`, `middle=`, `octave=`, `transpose=`, voices with names and clefs,
  `%%score`/`%%staves` (voices on one staff, braces, brackets, joined bar
  lines), lengths and broken rhythm, rests `z x Z X`, spacer `y`, chords,
  ties, nested slurs, grace notes and acciaccaturas, tuplets `(p:q:r`,
  decorations (`!…!` and `.~HLMOPSTuv`, redefinable with `U:`), chord
  symbols (`HarmonicLabel`) and annotations, every bar line, repeats and
  endings, line breaks (`\`, `$`, `I:linebreak`), voice overlay `&`, inline
  fields and `w:` lyrics with verses.
- `AbcExporter.scoreToAbc`, `staffToAbc` and `scoresToAbc` write ABC 2.1 that
  `AbcParser` reads back to the same model; what ABC cannot hold is listed in
  `AbcExporter.notExported`.
- `NotationFormat.abc` (detected by `NotationParser`) and
  `NotationFileFormat.abc` (`.abc`) in `NotationConverter`.
- Every ABC entry point runs inside the import guard and throws only
  `FormatException`; the ABC targets join the fuzz suite (mutation and a
  grammar generator), and `tool/abc_round_trip.dart` measures MusicXML →
  ABC → model on a corpus.

### Added — Guitar Pro 6, 7 and 8 import, `.gp` export

- `.gpx` (Guitar Pro 6): a pure-Dart BCFZ decompressor and BCFS file-system
  reader, bounded by `ImportLimits` (declared size, compression ratio, sector
  indices).
- `.gp` (Guitar Pro 7/8): `Content/score.gpif` read through the `.mxl` ZIP
  reader and its zip-bomb guards (new `readZipEntry`, internal).
- One GPIF reader for both: score header, master track (tempo automations,
  anacrusis), master bars (key, time, repeats, alternate endings, sections,
  double bars, directions), tracks (GP6 and GP7 layouts: tuning, capo, MIDI,
  lyrics, chord diagrams), up to four voices, beats (rhythm, tuplets, grace,
  dynamic, text, tremolo, lyrics, pick stroke, slap, pop) and notes (string,
  fret, spelling, ties, accents, ghost, dead, palm mute, let ring, vibrato,
  slides, hammer-on/pull-off, harmonics, bends, trill, tap). Ids shared by
  many bars are capped against the document size.
- `GuitarProExporter.scoreToGp` / `scoreToGpif`: `.gp` export, read back by
  the importer to the same model; what GPIF cannot hold is reported through
  `warnings`.
- `NotationFileFormat.guitarPro` reads `.gpx` and `.gp` and writes `.gp`.
- Fuzz targets for `.gpx`, `.gp` and the re-export of both binary and GPIF
  input.

### Added — Guitar Pro 3, 4 and 5 import

- `GuitarProParser.scoreFromBytes` / `parseStaff` / `detectFormat` and
  `GuitarProFormat`: `.gp3`, `.gp4` and `.gp5` onto tablature staves (tuning,
  capo, string count), with an optional linked notation staff per track.
  Read: header and notices, track lyrics, tempo and tempo changes, key and
  time signatures, repeats with their count, alternate endings, markers,
  double bars, GP5 directions; per beat duration, dots, tuplets, rests, empty
  beats, voice 2, chord diagrams, text; per note string, fret, ties, dead and
  ghost notes, accents, dynamics, bends, hammer-on/pull-off, slides,
  harmonics, vibrato, palm mute, let ring, grace notes, tremolo picking,
  trills, tapping, slap, pop and pick strokes.
- The binary reader bounds-checks every read and caps every count; it runs
  under `guardImport` like every importer and throws only `FormatException`.
  The Guitar Pro formats are fuzz targets (seed files, byte mutation and a
  structured binary generator).
- `NotationFormat.guitarPro`, `NotationFileFormat.guitarPro` (read only) and
  `NotationParser.parseStaffBytes`.
- Model: `TabTechniques.slap` and `pop`, `Barline.repeatTimes`,
  `MusicText.chordShape`.

### Added — pages

- `PageFormat`, `PaperSize`, `PageOrientation`, `PageMargins`, `StaffSize`
  (mm or rastral 0–8), `PageUnit`, `PageNumbering`, `MeasureNumbering`: a
  page format in real units.
- `PagePlanner`, `PagePlan`, `PlannedPage`, `SystemExtent`: systems onto
  pages, with vertical justification and forced page breaks.
- `Measure.breakBefore` (`MeasureBreak`): explicit system and page breaks,
  read from MusicXML `<print new-system/new-page>` and MEI `<sb/>`/`<pb/>`,
  and written back by both exporters.
- `Score.lyricist`; the MusicXML import reads the title, subtitle, composer,
  lyricist, arranger and rights from `<work>`, `<movement-title>`,
  `<identification>` and `<credit>`, and `scoreToMusicXML` writes them.
- `LayoutEngine.inkExtent`: how far a staff's ink reaches above and below
  it.

### Added — line breaking

- `SystemBreaker`, `MeasureSpan`, `SystemBreakerOptions` and `SystemLine`: an
  optimal-fit (Knuth–Plass style) system breaker over measure widths, with
  forced breaks, a ragged last system and a greedy fallback for very long
  scores.
- `LayoutEngine.spacingScale`: lays a staff out tighter or looser than
  natural spacing (1.0, the default, leaves the layout unchanged).
  `LayoutCursor.trailingSpaceScale` scales the space after a barline.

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

### Added — MEI export (#31)

- **`MeiExporter.scoreToMei` / `staffToMei`** (also `MEIParser.scoreToMei` /
  `staffToMei`) write MEI 5.1 common music notation: the `<meiHead>` (from
  `Score.meiHeader`, or from the title, subtitle, composer, arranger and
  copyright), `<staffGrp>` groups with brackets and labels, staff labels,
  clefs, keys, meters and transposition, every note, rest, chord, space,
  tuplet and beam, written and sounding accidentals, grace notes, ties,
  slurs (across barlines and staves), articulations, ornaments, fermatas,
  dynamics, hairpins, tempo, directions, rehearsal marks, lyrics, repeat
  marks, endings, barlines, octave lines, breath marks, caesuras, clef, key
  and meter changes, cross-staff notes, tremolos, tablature
  (`@tab.fret`/`@tab.string`), figured bass and harmony labels, and the
  mensural, neume and tablature-only elements. `MeiExporter.notExported`
  lists what is not written.
- **`NotationConverter.convert(bytes, from, to)`**, with
  `NotationFileFormat`: one call between MusicXML, `.mxl`, MEI and JSON in
  both directions, and to MIDI. Pure Dart and byte based, for the coming CLI.
- **Measured round trips.** MEI → model → MEI → model is identical for all
  24 MEI fixtures, and the second export is byte-identical to the first.
  MusicXML → MEI → model keeps 99.87 % of the model items of the 570-file
  engraving-bench corpus (451 models identical, no failure). Exported MEI validates against the pinned MEI 5.1
  `mei-all.rng` in CI (xmllint) and renders without error in Verovio 6.4.1
  (`tool/verovio_check.py`).

### Changed — the MEI importer reads what the exporter writes

What Verovio and other MEI 5 tools write too, and what was dropped before:

- Control events of a `<measure>` (`<dynam>`, `<hairpin>`, `<dir>`, `<reh>`,
  `<tempo>` with `@mm`/`@mm.unit`, `<repeatMark>`, `<breath>`, `<caesura>`,
  `<octave>`, `<harm>` with `<fb>`) are placed in front of the event their
  `@startid` names, or at their `@tstamp`. Ornaments (`<trill>`,
  `<mordent>`, `<turn>`, `<fermata>`, `<ornam>`, `<arpeg>`, `<gliss>`)
  attach to their note, chord or rest. A `<dynam startid>` used to be
  inserted *after* its note; it now stands in front of it, where the dynamic
  begins.
- `<slur>` and `<tie>` are resolved over the whole document, so a slur that
  crosses a barline keeps its end. `<slur @n>` fills `Note.slurs`.
- `<scoreDef>`/`<staffDef>` between bars change the clef, key and meter;
  `<clef>`, `<keySig>`, `<meterSig>`, `<space>`, `<mRest>`, `<mSpace>`,
  `<bTrem>` and `<fTrem>` inside a layer are read.
- `<accid>` and `<artic>` children, MEI articulation tokens (`stacc`, `acc`,
  `ten`, `marc`, ...), `@grace`, `@staff` (cross-staff), `@stem.mod`
  (tremolo strokes), `@beam`, and beams around tuplets. Grace notes inside a
  beam of ordinary notes are no longer counted in it.
- `@accid.ges` alone now sets only the sounding pitch: it used to set
  `Pitch.accidentalType` too, which printed an accidental the source did not
  show.
- Nested `<staffGrp>`s become separate `StaffGroup`s, with `@bar.thru`; the
  header's arranger and `<availability>` fill `Score.arranger` and
  `Score.copyright`; an empty `<title>` is no title.
- `@right="dblheavy"` is `BarlineType.heavyHeavy` (it was `heavy`).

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
