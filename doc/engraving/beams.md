# Beam placement

How flutter_notemus decides where a beam goes. The rules come from the
engraving literature, restated here in our own words:

- Elaine Gould, *Behind Bars: The Definitive Guide to Music Notation*
  (Faber, 2011), the chapter on beams: slant, position against the stave,
  stem lengths, beams in two-part writing, cross-stave beams.
- Ted Ross, *The Art of Music Engraving and Processing* (Hansen, 1970), on
  beam positions against the staff lines.
- The SMuFL specification, `engravingDefaults`: `beamThickness`,
  `beamSpacing`, `stemThickness`.

No code from GPL or LGPL engravers (Verovio, MuseScore, LilyPond) was read or
ported. The scoring search in step 4 below is our own design.

The code is `BeamAnalyzer` (`packages/notemus_core/lib/src/beaming/`) for the
geometry and `BeamRenderer` (`lib/src/beaming/`) for the drawing. The unit
tests are `packages/notemus_core/test/beam_placement_test.dart`.

## Conventions

All lengths are in staff spaces. Heights are measured from the middle line,
**towards the beam**: up for an up-stem group, down for a down-stem group, so
one code path serves both directions. Staff lines are at heights -2, -1, 0, 1
and 2. A beam is `beamThickness` thick (Bravura: 0.5); the levels of a
multi-level beam are `beamThickness + beamSpacing` apart (Bravura: 0.75). A
stem ends at the **outer** edge of the primary beam, the edge away from the
noteheads.

## 1. Who decides

- The grouping (which notes share a beam) is `LayoutEngine.beamOf`. The
  author's `Note.beam` is only a hint (ADR-005).
- A chord is one beat of the group like a single note. It takes part through
  its first note (`BeamGrouper.chordBeamKey`), which carries the chord's
  entry in the beam maps. For the geometry, the chord's notehead **nearest**
  the beam is the one the clearance rule measures, and its stem starts from
  the notehead **farthest** from the beam (`AdvancedBeamGroup.stemStartY`),
  in the column that notehead is drawn in (`stemNoteXOffset`). The chord then
  draws no stem or flag of its own.
- Stem direction:
  - In a bar where two or more voices sound on the same staff, the voice
    decides: odd voices stem up, even voices stem down, as for unbeamed notes
    (`NoteRenderer`, `ChordGeometry.resolveStemDirection`). Gould treats each
    part of two-part writing as having a fixed direction, so that the parts
    stay apart.
  - Otherwise the notehead farthest from the middle line decides, chords
    included; a note on the middle line stems down.

## 2. Slant

`BeamAnalyzer.idealSlantSpaces`:

1. **Horizontal** when:
   - the first and last notes are at the same height;
   - the group is concave: an inner note is nearer the beam than both end
     notes, so any slant would cramp that note's stem;
   - the group alternates between two notes (A B A B): a repeated figure is not
     a contour.
2. Otherwise the slant follows the interval between the first and the last
   note, in the direction of the melody, from Gould's table
   (`SMuFLPositioningEngine.kBeamSlantByDiatonicStep`):

   | Interval | 2nd | 3rd | 4th | 5th | 6th | 7th | octave or more |
   |---|---:|---:|---:|---:|---:|---:|---:|
   | Slant (spaces) | 0.25 | 0.5 | 1.0 | 1.0 | 1.25 | 1.25 | 1.5 |

3. **Limited by the width.** Close notes take less slant than their interval:
   the slope is at most `kMaximumBeamSlope` (1/3 of a space per space of
   width, about 18 degrees), but a group that moves keeps at least a quarter
   space.
4. The slant is rounded **down** to the quarter-space grid: it may be reduced
   to fit the staff, never exaggerated.

## 3. Stems

- **Minimum** (`minimumStemLengthSpaces`): 3.5 spaces from the notehead to the
  outer edge of the primary beam, plus 0.75 for each further beam level. It
  holds for **every** note of the group, not only the end notes. This is the
  clearance rule: a stem that is at least this long means the beam is on the
  far side of every notehead, with the whole beam stack between.
- **Standard**: the note nearest the beam (the one with the shortest stem)
  gets the minimum, give or take the quarter-space quantization.
- **Maximum** (`maximumStemLengthSpaces`): 5.5 spaces plus the beam stack. A
  stem longer than that is allowed only when no legal slant avoids it; the
  search below then prefers a steeper slant (up to 1.5 spaces past the
  table's, never past the width limit).
- **Other voices.** In a bar with two or more voices on the staff, the
  noteheads and rests of the other voices under the beam's span are
  obstacles: the innermost beam clears each by a quarter space
  (`kObstacleClearance`). Gould's two-part writing keeps the parts' beams off
  each other's notes. An obstacle that would lift the beam more than two and a
  half spaces above where its own notes put it (`kMaximumObstacleLift`) is
  ignored: parts that cross that far need an editorial fix, not an absurdly
  long stem.
- **Middle line.** When the stems point into the staff from notes far outside
  it, the innermost beam reaches the middle line, measured at the middle of
  the group (Gould: stems of notes on ledger lines extend to the middle
  line).

## 4. Quantization against the staff

`BeamAnalyzer.isQuantizedBeamCentre`. Where a beam lies on the staff, each end
of each beam level must:

- **straddle** a line (the line runs through the middle of the beam), or
- **sit** on a line (the beam's lower edge on the line), or
- **hang** from a line (the beam's upper edge on the line).

With a half-space beam that means its centre is on a line or a quarter space
off it, never in the middle of a space: a beam there leaves a sliver of white
between itself and both lines, which reads as a printing fault (Gould; Ross).
A beam at least a quarter space clear of the outer lines is not constrained.

For a two-level beam the primary must straddle or take the one sit/hang
position that puts the second level on a legal position too; for three levels
only one position works. The search checks every level.

## 5. The search

`BeamAnalyzer.placeBeam`. For each candidate slant (from horizontal to the
ideal slant, plus the steeper ones from section 3) and each height on the
quarter-space grid above the lowest legal one:

1. Reject it if any stem is shorter than the minimum, or if the beam does not
   clear another voice's notehead or rest under it (section 3).
2. Reject it if any end of any level breaks the quantization rule.
3. Score the rest:
   `|height - ideal height| + 1.5 × |slant - ideal slant| + 3 × (total stem
   length past the maximum)`, where the ideal height gives the nearest note
   the standard stem and respects the middle-line rule.
4. Keep the cheapest. Ties go to the beam nearest the notes.

## 6. Multi-level beams

- Levels are `beamThickness + beamSpacing` apart, from the SMuFL
  `engravingDefaults` (`BeamRenderer`), stacked towards the noteheads.
- Secondary beams break at beat subdivisions (`BeatPositionCalculator`).
- A note that has more beams than both its neighbours gets a fractional beam
  (a stub) one notehead wide, pointing to the note it belongs with: right at
  the start of a group, left at the end, and inside a group towards the
  shorter neighbouring value (the dotted-rhythm case).
- Feathered beams (accelerando/ritardando) are not drawn by the package;
  `lib/src/beaming/INTEGRATION_GUIDE.md` lists them as future work.

## 7. Grand staff and cross-staff beams

- A grand staff lays each staff out on its own and then moves the notes onto
  a shared onset grid and justifies the system. The ends of every beam move
  with their first and last notes (`LayoutEngine.overrideNoteX`), so a sloped
  beam is never extrapolated away from its own stems. (Before this, Für Elise
  bar 3 drew the left hand's beam far above its stems, towards the treble
  staff, and long sloped beams crossed whole systems.)
- A beam group with notes on both staves is drawn by `GrandStaffPainter`
  between the staves: each notehead on its own staff, stems from each head to
  one horizontal beam halfway between the outermost heads (a kneed beam).

## 8. What other passes rely on

- Dynamics, text and slurs read the beam from the `AdvancedBeamGroup`
  (`leftX`/`leftY`/`rightX`/`rightY`, `interpolateBeamY`) after alignment.
- Rests are placed by `RestGlyphs.staffPositionFor` (voice 1 on the middle
  line, voice 2 below it); a beam of another voice clears them, and the
  automatic grouping never beams over a rest of its own voice. Tuplet
  numerals and brackets clear the beam actually drawn (`TupletRenderer`).
