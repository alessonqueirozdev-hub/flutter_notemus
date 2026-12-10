# Vertical spacing of staves and systems

How flutter_notemus decides how far apart the staves of a system are drawn,
and how far apart two systems are. The rules are the engraving conventions as
published in the literature, restated in our own words; no code or rule set
was taken from another engraver.

Sources:

* Elaine Gould, *Behind Bars: The Definitive Guide to Music Notation* (Faber
  Music, 2011): the chapters on layout (spacing staves and systems on the
  page, keyboard and vocal staves) and on dynamics (the marks shared by the
  two hands of a keyboard part).
* Ted Ross, *The Art of Music Engraving and Processing* (Hansen, 1970): the
  layout of the plate, where staves are spaced by what is printed between
  them.
* SMuFL 1.4 (W3C Music Notation Community Group): glyph bounding boxes, from
  which the ink of every symbol is measured.

## The principles

1. **The space between two staves belongs to what is printed in it.** Notes
   on ledger lines, stems, beams and slurs that leave a staff, and the marks
   placed between two staves (the dynamics of a keyboard part, the lyrics
   under a vocal line, an expression or tempo mark over the next staff) must
   all fit, with some clear room, before the next staff starts. A fixed
   distance cannot promise that: it is either too small for a passage in
   ledger lines or wasteful everywhere else.
2. **Ink is compared where it faces ink.** A high note at the start of a bar
   does not collide with a low note at its end. The distance two staves need
   is decided column by column along their outlines, not by the boxes around
   their whole width, so one extreme note opens the gap only as far as
   whatever stands opposite it requires.
3. **One distance per pair of staves in a system.** The staves of a system
   are straight and parallel: a gap may differ from system to system, but
   along one system it is constant, and a grand staff reads as one
   instrument because its two staves stay at one distance all along.
4. **A least distance, by relationship.** Staves of one instrument (a piano's
   hands) sit closest; staves of one bracketed group (the voices of a choir)
   next; the last staff of one part and the first of the next part are
   separated at least as much, so the parts read as separate. The distances
   are measured between staff lines, as clear room.
5. **Systems are spaced by the same rule.** The bottom outline of a system
   (its last staff, its marks under it, its lyrics) against the top outline
   of the next (its first staff, high notes, tempo and expression marks, bar
   numbers), with a least distance and clear room of its own.

## The method

### Order of operations: marks are placed into an open gap

The floating marks (dynamics, hairpins, text, tempo, lyrics) are placed at
paint time against the ink each staff really carries (see
[placement.md](placement.md)). The gap they need is therefore only known once
they are placed, and where they are placed depended, before, on the fixed gap
(a mark squeezed between two staves took the middle of what room there was).

flutter_notemus places them **into an open gap**, in two passes, both
deterministic:

1. **Measuring pass** (`GrandStaffPainter`, in its constructor). Every system
   is drawn once on a measuring canvas that draws nothing. Each staff is
   drawn as usual through `InkTrackingCanvas`, its ties and slurs are shaped
   as if no staff were above or below it, and its marks are placed by
   `MarkPlacer` the same way: against its own ink only, as if the gap were
   unlimited. Each staff's `InkProfile` then holds its notes, stems, beams,
   curves, articulations and its placed marks, per quarter staff space of
   width; its top and bottom outlines (`InkProfile.topContour`,
   `bottomContour`) become `VerticalContour`s, an empty column holding the
   staff's own outer line.
2. **Gaps.** For two adjacent staves, `VerticalContour.clearance` gives the
   smallest middle-line-to-middle-line distance at which every column of the
   upper staff's bottom outline clears the lower staff's top outline, each
   column compared with the columns within `horizontalPadding` (half a staff
   space) either side, plus `staffPadding`. The distance used is the larger
   of that and the least distance of the pair (principle 4, plus the height
   of the two staves). Systems are stacked the same way with
   `systemDistance` and `systemPadding`.
3. **Real paint.** A system with nothing spanning two of its staves (no
   cross-staff beam or slur) is drawn from the measuring pass: each staff was
   recorded there (`ui.Picture`, in the staff's own coordinates) and `paint`
   draws the recordings where the gaps put the staves, then the barlines and
   brackets. The marks stay where the measuring pass placed them, in the room
   made for them; nothing is drawn or placed twice, and a repaint (scrolling,
   a page turn) costs a replay. A vector export (`DisplayListCanvas`: SVG,
   PDF, the bench) draws the same system live, with the same inputs (marks
   placed into the open gap, curves from the cache), so it draws the same
   thing; a test checks the two agree pixel for pixel.
   A system with a cross-staff beam or slur is drawn live: its marks are
   placed again with their neighbours and with the cross-staff ink, which
   exists only once the gap is known.

A two-pass layout that measured with the old gap and then re-placed would
let the first, squeezed, placement decide how wide the gap gets; placing into
an open gap measures what the marks need when nothing is in their way, which
is what the gap is for.

What spans two staves is not measured: a cross-staff beam or slur, and the
notes a cross-staff beam draws on the other staff, are placed between the
staves once the gap is known, and stretch with it.

### The least distances

| Option (`VerticalSpacing`) | Default | Between |
|---|---:|---|
| `grandStaffDistance` | 7.0 sp | the staves of one braced instrument |
| `groupDistance` | 7.0 sp | two staves of one bracketed group |
| `partDistance` | 7.0 sp | the last staff of a part and the first of the next |
| `systemDistance` | 6.0 sp | the bottom line of a system and the top line of the next |
| `staffPadding` | 1.0 sp | clear room between the ink of two staves |
| `systemPadding` | 1.5 sp | clear room between the ink of two systems |
| `horizontalPadding` | 0.5 sp | how far sideways a column looks at the other outline |

The defaults are the fixed distances flutter_notemus used before (11 staff
spaces from middle line to middle line, i.e. 7 of clear room, and 6 between
systems): a score whose ink stays inside that room is laid out exactly as it
was, to the bit. Only where ink needs more room does a gap open. The
padding is at least the largest clearance a mark keeps from other ink
(`MarkPlacementStyle`: 0.6 sp for dynamics), so a mark placed in the open gap
keeps its clearance from the neighbour staff too.

The separate values let a house style follow principle 4 strictly (for
example `partDistance: 8`, or a smaller `grandStaffDistance`); they are equal
by default so that this change moves nothing that did not collide. Gould
spaces systems further apart than the staves inside a system; the default
`systemDistance` keeps the previous, tighter value for the same reason, and
an application that wants the clearer separation sets it.

### Grand staff, cross-staff notation

The two staves of a piano part get one distance per system (principle 3).
The dynamics between them (placed under the upper staff, Gould's position
for marks that apply to both hands) are part of the upper staff's bottom
outline. Cross-staff beams and slurs are drawn after the gap is set, between
the staves wherever they are: a wider gap gives them longer stems or a
deeper arch, never a collision with the staff they cross to.

### Pages

`ScorePages` hands every system's outlines to `PagePlanner`
(`SystemExtent.topContour` and `bottomContour`, in staff spaces). The planner
stacks two systems by their facing outlines plus `PageFormat.systemGapSpaces`
of clear room, which is never more than stacking their boxes, and still
fills full pages by stretching the gaps (vertical justification, up to
`maxSystemGapFactor`). Margins, the title block, header and footer are
unchanged. A `SystemExtent` without outlines is stacked by its box as
before. The extents themselves now include the marks: a lyric line under the
last staff of a system counts in its height.

`GrandStaffPainter.pages` (the bands of one continuous layout that
`PagedScoreView` shows without a `PageFormat`) cuts between two systems in
the middle of the free band between their ink, when there is one.

### Hidden empty staves

`hideEmptyStaves` removes staves from a system before the measuring pass, so
the gaps are measured between the staves that are actually shown.

### Cost, and when to keep the fixed spacing

The measuring pass costs about what a paint costs, and it runs in the
painter's constructor (`GrandStaffLayoutTimings.verticalSpacingMs`): the
layout alone takes about three times as long as with fixed spacing. The first
paint then replays the recordings instead of drawing everything, so layout
plus first paint, what a screen waits for, is no slower, and every repaint is
much faster. Measured in the pull request that introduced this.

`VerticalSpacing.fixed()` is the right choice when the layout is used
without painting most of it: counting the pages or systems of a very large
score, hit-testing or playback positions without drawing, a layout redone on
every keystroke of a multi-staff editor. (The single-staff `EditableScore`
does not use `GrandStaffPainter` and is not affected.)

## Examples

Each picture shows one system of a song from the bench corpus (OpenScore
Lieder, CC0), with the fixed spacing above the grey rule and the adaptive
spacing below it.

* Wolf, *Die Zigeunerin*, m. 44-45: the melisma lines of the voice ran
  through the beams of its own melisma and the piano's `pp` sat on the beams
  of the left hand. The gap under the voice opens for the beams and the
  lyric line; the `pp` gets room between the hands.
  ![](vertical-spacing/melisma-under-beam.png)
* Holmès, *Les lys bleus*, m. 62-63: the lyrics and the expression text of
  the piano's upper staff lay on the piano's high chords.
  ![](vertical-spacing/text-over-tuplet.png)
* Mahler, *Oft denk' ich*, m. 53: the lyric extenders crossed the slur
  over the piano's upper staff.
  ![](vertical-spacing/melisma-over-slur.png)

## API

* `VerticalSpacing` (notemus_core): the options above. `VerticalSpacing()`
  is adaptive; `VerticalSpacing.fixed()` keeps every staff the painter's
  `staffGap` apart and the systems a fixed distance apart, as before.
* `GrandStaffPainter(verticalSpacing: ...)`, `GrandStaff(verticalSpacing:)`,
  `PagedScoreView(verticalSpacing:)`, `PageFormat(verticalSpacing:)`. An
  explicit `staffGap` without a `verticalSpacing` keeps the fixed spacing, so
  an application that set it keeps its layout.
* `GrandStaffPainter.systemContours(i)` (the measured outlines of a system),
  `systemBlockTop(i)` (where a system's block starts, now that blocks differ
  in height), `GrandStaffLayoutTimings.verticalSpacingMs`.
* `InkProfile.topContour`, `bottomContour`, `columnCount`; `VerticalContour`;
  `SystemExtent.topContour`, `bottomContour`, `contourResolution`;
  `PagePlanner.separation`.

## Measurement

The effect is measured with `tool/engraving_bench` on the full corpus
(`--vertical fixed` lays the score out with the fixed spacing, for the
"before" column); the numbers are in the pull request that introduced this.
