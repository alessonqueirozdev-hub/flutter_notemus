# Slurs and ties

How flutter_notemus places and shapes slurs and ties, and where each rule
comes from. The shaping is in `packages/notemus_core/lib/src/layout/slur_shaper.dart`
(`SlurShaper`, pure Dart, unit-tested in
`packages/notemus_core/test/slur_shaper_test.dart`); the choice of side and
attachment points is in `lib/src/rendering/renderers/slur_renderer.dart`.

Sources: Elaine Gould, *Behind Bars* (Faber, 2011), "Slurs" pp. 104-117 and
"Ties" pp. 59-66; Ted Ross, *The Art of Music Engraving and Processing*
(Hansen, 1970), chapters on ties and slurs; Herbert Chlapik, *Die Praxis des
Notengraphikers* (Doblinger, 1987); the SMuFL `engravingDefaults`
(`slurEndpointThickness`, `slurMidpointThickness`, `tieEndpointThickness`,
`tieMidpointThickness`). The algorithm is our own; no code from GPL/LGPL
engravers was consulted or ported.

All distances are in staff spaces (sp).

## The ink a curve must clear

A slur can only avoid what it knows about. While a staff paints its notes,
rests, chords and tuplets, and then its beams, it paints through an
`InkProbeCanvas`: a pass-through canvas that also records a box for everything
drawn, in the staff's coordinates. Glyphs are boxed from their SMuFL bounding
box (a notehead is as tall as its ink, not as its text line), lines and
rectangles from their geometry, and paths along their outline, so a slanted
beam is boxed where it is. The result is an `InkObstacleMap`: noteheads,
stems, flags, beams, accidentals, augmentation dots, articulations,
ornaments, rests, ledger lines, tuplet brackets and numbers.

Recorded as **soft marks** instead:

* dynamics, hairpins and words (lyrics, directions): a slur is placed closer
  to the notes than the dynamics, which are placed around it (Gould p.105),
  so a slur never climbs over them; where its arch reaches into one, the arch
  is made flatter, as long as the hard clearances above still hold;
* the notes of the staves above and below (a grand staff draws every staff's
  notes first and the curves after), treated the same way: a slur whose arch
  would reach into the next staff is flattened rather than lifted over it.

Left out: clefs, key and time signatures, pedal marks, segni and codas, and
staff lines (slurs and ties cross them freely; ties avoid them for
legibility, see below).

What the probe records never depends on colours, so a theme that hides a
category paints the same shapes.

Placed ties join the map as ink (a slur goes outside a tie, Gould p.112).
Placed slurs join it as curves: a later slur clears them away from its own
ends, so nested slurs stack, but two slurs may still meet on one note.

## Slurs

### Side (Gould pp. 106-108)

1. In polyphony (two voices on a staff) the voice decides: the upper voice
   (odd voice numbers) above, the lower voice below.
2. Otherwise the stems of all the notes under the slur decide: all stems down
   puts the slur above, all stems up below; mixed stems put it above. A
   stemless note counts with the stem it would have. The stem direction is
   the one actually drawn: a beamed note's comes from its beam group.

### Endpoints (Gould pp. 110-111)

* On the notehead side the slur starts a little to the right of the head's
  centre (ends a little to the left), clear of the head by
  `endpointClearance` (0.18 sp of white).
* When the stem is on the slur's side (a slur above an up-stem note), the end
  attaches at the stem end: x at the stem, y beyond the stem tip, its beam or
  flag.
* An end then moves outward until it clears the ink in its column
  (`endpointWindow`, 0.32 sp either side): staccato and tenuto dots, accents
  and other articulations on the slur's side end up inside the slur, which
  ends beyond them. Ink well beyond the end (more than `endpointRise`,
  0.6 sp, past it: a fermata above a slur) is passed underneath instead.
* A second slur that starts or ends on the same side of the same note starts
  0.45 sp further out.
* Slurs from grace notes are drawn by the grace-note renderer, which attaches
  them to the grace note's own geometry.

### Shape

A slur is a cubic Bézier with its control points at a quarter of the span
from each end (`controlInset`).

* **Height from the span.** `0.25 + 0.33 * sqrt(span)` sp, between 0.45 and
  2.0 sp, and never more than 0.3 of the span: short slurs are flat, long ones
  rise slowly (Gould p.109: the curve should be shallow, with its height in
  proportion to its length).
* **Slope.** A chord steeper than 0.7 (rise over run) has its inner end (the
  one nearer the notes) moved outward, by at most 1.5 sp.
* **Obstacle pass.** The curve is sampled every 0.2 sp (16 to 160 samples).
  At every sample the shaper looks at the ink boxes in that column: a box
  wholly beyond the curve with room to spare is passed under; any other box
  must lie at least `clearance` (0.2 sp) plus half the curve's thickness
  inside it (0.18 sp near the ends). The deepest violation is fixed first:
  * within 12% of an end, by moving that end outward (at most 2 sp);
  * elsewhere, by the smallest move of the two control points that lifts that
    sample by the amount needed (the two weights are the cubic's Bernstein
    weights at that sample), which makes the curve asymmetric when the music
    rises or falls under it;
  * repeated until every sample is clear (at most 48 steps);
  * then, where the arch reaches into a soft mark beyond it, the control
    points are moved back towards the chord in steps of 15% (down to 60% of
    the minimum height) while every hard clearance still holds.
  When ink close to an end cannot be cleared that way, the pass is run again
  with the control points at an eighth of the span, which lets the curve rise
  faster near the ends.
* **No S-shapes.** Control points only move outward, and the control polygon
  is kept convex (each control point at least a third of the other's offset),
  so the curve never has an inflection.
* **Thickness.** The renderer strokes the curve with the SMuFL
  `slurEndpointThickness` at the ends and `slurMidpointThickness` in the
  middle (Bravura: 0.1 and 0.22 sp); the shaper uses the same profile.

### Which notes a slur joins

* Slur starts and ends are matched by their number in **reading order**
  (system, then left to right). A staff's element list holds a polyphonic bar
  voice by voice, so in list order a slur that starts in one voice and ends in
  the other could have its end before its start; it was then drawn as two
  halves running to the edges of the system.
* A chord carries the numbered slur events of its notes. It used to carry a
  single unnumbered one, so a slur from a chord to a single note never found
  its end (same symptom). On one element, ends are taken before starts.
* A slur attaches to the outermost note of a chord on its side, whichever
  note of the chord the file hung it on (ending on an inner note drew it
  through the notes beyond).
* Two slurs with the same two ends (a file that puts a slur on several notes
  of a chord) are drawn once.

### Slurs across a line break, and across staves

* A slur whose ends are on two systems is two halves (Gould p.109): one from
  the first note to a little past the end of its system, ending in the air,
  and one from the start of the next system (after the restated clef and key)
  to the last note. Each half goes through the same obstacle pass; its free
  end is not moved.
* A slur from one staff of a keyboard part to the other is one curve between
  the two notes, drawn after both staves, clearing the ink of both
  (`GrandStaffPainter`). Before, each staff saw only one end and drew a half
  running to the edge of the system.
* Slurs whose start or end is a note inside a tuplet now find that note: the
  notes a tuplet draws are added to the list the slur and tie passes read.

## Ties

### Side (Gould pp. 59-62)

* A single note: opposite its stem; in polyphony, the voice's side (upper
  voice above, lower voice below).
* A chord: the outer ties curve outward (top note up, bottom note down). The
  others go towards the nearer outside; the middle note of an odd chord
  follows the single-note rule.

### Placement

* An outer tie runs from the first note's head to the second's, just outside
  the heads (0.17 sp from the head to the tie's centre line), on the stem-free
  side of each head.
* A tie inside a chord runs beside the heads, from just after the first head
  to just before the second, moved off a staff line into the space on its
  side (Gould p.62).
* **In the space, not on a line** (Ross; Gould p.60). When the middle of a tie
  that lies inside the staff would sit on a staff line, the tie is moved
  outward or made a little taller or flatter, by the smallest amount that
  leaves white space (`tieStaffLineClearance`, 0.05 sp) between its middle and
  the line.
* **Dots and accidentals.** Ink in the tie's path near its start (the
  augmentation dot of a dotted note) moves the start past it; ink near its end
  (an accidental on the second note) moves the end before it; the tie keeps
  at least 0.7 sp of length. Ink in the middle lifts the tie, by at most
  0.6 sp.
* **Height.** `0.15 + 0.05 * span` sp, between 0.22 and 0.55 sp: ties are
  flatter than slurs (Gould p.60).
* **Across a line break** a tie is two halves, as a slur is (Gould p.63).
* **Thickness.** SMuFL `tieEndpointThickness` and `tieMidpointThickness`.

## Limits and follow-ups

* Articulations at the ends are kept inside the slur. Gould places accents
  (and other marks that are not staccato or tenuto) outside the slur at its
  ends; that needs the articulation pass to know where the slur is, and is
  left for a later change.
* Laissez-vibrer ties: the model has no field for them (MusicXML
  `<tied type="let-ring">` is not imported), so none are drawn.
* A slur's side follows the rules above; an explicit `placement` in the
  source file is not imported yet.

## Measurement

See the PR that introduced this for the engraving-bench numbers before and
after (`tool/engraving_bench`, full corpus).
