# Placement of dynamics, hairpins, text, chord symbols and lyrics

How flutter_notemus decides where the marks that float outside the staff go:
dynamics and hairpins, expression and instruction text, tempo marks,
rehearsal marks, and the lines of a lyric. The rules below are the engraving
conventions as published in the literature, restated in our own words; no code
or rule set was taken from another engraver.

Sources:

* Elaine Gould, *Behind Bars: The Definitive Guide to Music Notation* (Faber
  Music, 2011): "Dynamics" (placement, alignment, hairpins), "Text"
  (expression and technical text, tempo indications, rehearsal marks), "Vocal
  music" (lyrics, placement of dynamics on a sung staff).
* Ted Ross, *The Art of Music Engraving and Processing* (Hansen, 1970):
  vertical order of the marks around the staff.
* SMuFL 1.4 (W3C Music Notation Community Group): glyph bounding boxes and the
  engraving defaults (`hairpinThickness`, `textEnclosureThickness`).

## The method

A mark is placed against the ink the staff really carries, not against a fixed
offset from the staff lines.

1. `StaffRenderer.renderStaff` draws one staff of one system through an
   `InkTrackingCanvas`, which passes every drawing call to the real canvas and
   records the box of what was drawn into an `InkProfile` (highest and lowest
   ink per quarter staff space of width). The boxes are exact: a music glyph
   gets its SMuFL bounding box, a line or path is followed along its length
   (a slanted beam claims its slope, a slur its curve). Noteheads, ledger
   lines, stems, flags, beams, accidentals, articulations, ornaments, slurs,
   ties, tuplet brackets and octave lines all land in the profile. The staff
   lines do not: a mark never enters the staff anyway.
2. While that happens, every floating mark is handed to `DeferredMarks`
   instead of being drawn.
3. Each collected mark is measured at its nominal position (by painting it on
   a measuring canvas), then `MarkPlacer` (notemus_core) moves it outward
   until it clears the profile, and it is painted. Each placed mark is added
   to the profile, so the next one clears it too.

4. On a system of several staves (`GrandStaffPainter`), every staff is drawn
   before any mark is placed, and the staves are finished top to bottom. The
   space between two staves is shared: a mark below a staff must also stay
   clear of the ink of the staff under it, and a mark above a staff clear of
   the staff over it (including the marks that staff has just placed below
   itself). The same holds between systems: the marks above a system's first
   staff clear the last staff of the system before it.
5. When there is no clear place at all (a run of low ledger notes over a
   high left hand, say; the staff and system gaps are fixed), the mark is put
   where it overlaps the least ink: every height between its staff and the
   far edge of its own ink is tried, counting the columns where it would
   overlap ink on either staff, and grazing the padding counts for a tenth.
   The profile keeps every run of ink per column, not only the extremes, so
   a hole is found too, e.g. the free space between a staff and a slur that
   hangs under it. A dynamic or a word that still overlaps ink, and is not
   part of an aligned run, may then slide sideways by up to `maxNudge` (0.6
   sp) if that clears it.

6. A hairpin is measured by its two lines, not by the wedge they enclose
   (`FloatingMark.ink`). Where there is room, the whole wedge still clears the
   ink with its padding. Where there is none (a beam of the hand above and a
   beam of the hand below leaving the gap too low for the wedge), the overlap
   is counted on the lines, so the hairpin can thread between stems and
   noteheads. Once placed it claims its whole wedge for the marks placed
   after it. A long stroke is the exception: a slur, a tie or a beam through
   the wedge counts as if the wedge were ink, because a hairpin cut by a
   stroke reads as a collision (a stem or a notehead inside it does not). The
   staff keeps those strokes in a profile of their own for this
   (`PendingStaffMarks.strokes`; beams by their band, without their stems),
   and cross-staff slurs join every staff's.
7. The hyphens and melisma (extender) lines of a lyric are drawn after the
   syllables, on whatever line the syllables were given. They are placed with
   them: where the line still fits between the staves, it is lowered until
   the extenders clear the ink too, a melisma under a low beam included, on
   this staff and on the staff below. Where it does not fit, only the
   syllables decide where the line goes, as before. Their ink then joins the
   profile, so the marks placed after them clear them.

Unless the staff below (or above) leaves it no room, a mark only ever moves
away from its staff. Its nominal position (the one flutter_notemus always
used) is the closest it comes, so a passage with nothing in the way looks as
it did before.

All distances are options of `MarkPlacementStyle` (`MusicScoreTheme.markPlacement`),
in staff spaces.

## Dynamics and hairpins

* **Side.** Below the staff for an instrument, or where the source puts them
  (MusicXML `placement`, MEI `@place`). On a staff that carries lyrics they
  go above it, together with the expression text, even when the source put
  them below: the space below a vocal line belongs to the words (Gould,
  vocal music). `dynamicsAboveVocalStaves: false` follows the source there
  too, and the lyrics then go below the dynamics. On a grand
  staff, the dynamics of the upper staff sit below it, i.e. between the two
  staves, which is where Gould puts dynamics that apply to both hands.
* **Clearance.** At least `dynamicPadding` (0.6 sp) from any ink: noteheads
  and their ledger lines, stems, beams, slurs and ties, articulations, tuplet
  brackets. The check extends `horizontalPadding` (0.2 sp) beyond the mark on
  each side, so a dynamic does not end up grazing the stem beside it.
* **One line per passage.** Dynamics and hairpins that follow each other
  closely (less than `alignmentGap`, 4 sp, edge to edge) share one line, the
  line of the one that has to go furthest out. A run of dynamics therefore
  reads as a line and does not zigzag with the notes (Gould: dynamics within
  a phrase are aligned). A mark far from its neighbours keeps its own line.
* **Barlines.** A dynamic or a word that touches a barline is moved
  sideways, to the side of the barline its own centre is on: a barline
  crosses the whole height around the staff (between the staves of a grand
  staff too), so no vertical move gets a mark off it.
* **Hairpins.** A hairpin starts at its note and ends at the next dynamic or
  at the barline. It starts half a staff space after a dynamic standing at
  its own note, and stops half a staff space before the dynamic it runs into,
  so it never touches the letters it connects (Gould: the hairpin begins
  after the opening dynamic and finishes before the closing one). It is
  centred on the dynamics' line and shares it.

## Text above the staff

Expression and instruction text, tempo marks and rehearsal marks go above the
staff (or below it, when the source says so), clear of the highest ink by
`textPadding` (0.5 sp). When several coincide they are stacked outward in a
fixed order (Ross; Gould): dynamics placed above (vocal staves) nearest the
staff, then expression text, then tempo indications, and the rehearsal mark
outermost. Each mark clears the ones placed before it, so two directions at
the same beat stack instead of overprinting.

A tempo word and its metronome mark written as one MusicXML `<direction>`
("Lento", "quarter = 48") are one tempo indication, drawn as one mark.

## Chord symbols

Sources: Gould, *Behind Bars*, "Chord symbols" (with "Guitar" for chord
diagrams); SMuFL 1.4, the chord-symbol ranges U+E870–U+E87F and
U+ED60–U+ED6F (`csym*` glyphs).

* **Side and order.** Above the staff, unless the source puts them below.
  They are placed after the expression text and before tempo and rehearsal
  marks, so the stacking outward is: dynamics (vocal staves), expression
  text, chord symbols, tempo, rehearsal mark.
* **One line per system.** The symbols of a system share one baseline, as
  far out as the symbol that needs it most (Gould: chord symbols are aligned
  so they read as a line, not as a contour). When that line would run into
  the staff above, each symbol is placed on its own instead
  (`ChordSymbolStyle.alignOnOneLine`, `MarkPlacementMetrics.alignChordSymbols`).
* **Horizontal position.** The symbol starts at the note it is written
  before. A symbol with an `offset` (a chord change in the middle of a long
  note) is placed between the notes around that moment, in proportion to
  time.
* **Typesetting.** The root letter at full size, its accidental a SMuFL
  sign (never the letter "b") beside it; the quality (minor, diminished,
  half-diminished, augmented) at full size; the extension and everything
  after it (7, maj7, 9, sus4, added and altered degrees) smaller and raised,
  alterations bracketed when there are several; a slash and the bass at full
  size. The theme picks the signs (`ChordSymbolStyle`: standard `Cm7`,
  `Cmaj7`; jazz `C–7`, `CΔ7`, `C°7`, `Cø7`; classic `Cmin7`, `Cdim7`).
* **Chord diagrams.** A symbol that carries a fretted shape draws its chord
  diagram over it, centred on it; the diagram is part of the mark and is
  placed with it.
* **Clearance.** As text: `textPadding` from any ink.

## Lyrics

* Below the staff, under everything else on that side: notes, dynamics left
  below the staff, text placed below. `lyricsBelowDynamics: false` puts the
  words directly under the staff and the dynamics under the words instead (a
  house style of some choral editions).
* Every verse is a straight line across the whole system: the first line is
  lowered as far as its lowest syllable needs, and the other verses keep
  their spacing below it. Hyphens and melisma (extender) lines move with the
  words.

## Hidden marks

A mark the source marks `print-object="no"` is part of the music, not of the
page: it is kept in the model (`Dynamic.visible`, `TempoMark.visible`,
`MusicText.visible` are false) for playback and never drawn. A bare MusicXML
`<sound tempo>` is a playback instruction (a gradual "rit." is often encoded as
a run of them) and is imported the same way. Such marks take no room in the
layout either.

## Final pass

After every mark is placed, any two that still overlap (two dynamics of one
aligned run that land on the same beat, for instance) are separated by moving
the later one outward. Lyrics are never moved by this pass: their line is
common to the system.

## Measurement

The effect is measured with `tool/engraving_bench` on the full corpus; the
numbers before and after are in the pull request that introduced this.
