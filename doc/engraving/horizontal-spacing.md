# Horizontal spacing

How flutter_notemus decides how far apart the events of a system are, and how
it breaks the music into systems. The rules come from the engraving
literature, restated here in our own words:

- Elaine Gould, *Behind Bars: The Definitive Guide to Music Notation*
  (Faber, 2011), the section on horizontal spacing (pp. 39–40): space grows
  with duration but not in proportion to it, notes of equal duration are
  spaced equally across a system, the shortest values in a passage set the
  scale, and accidentals, dots and lyrics take extra room only where the
  normal space cannot hold them.
- Ted Ross, *The Art of Music Engraving and Processing* (Hansen, 1970),
  the chapter on spacing: a spacing scale in which each longer value takes a
  roughly constant factor more than the next shorter one, anchored on the
  shortest note of the line, and optical adjustment between stems of
  opposite directions.
- John S. Gourlay, *Spacing a Line of Music* (Ohio State University technical
  report, 1987): spacing relative to the shortest duration of the line, and
  the line as a whole stretched or squeezed by one factor so equal durations
  stay equal.
- Kai Haken and Dorothea Blostein, *A New Algorithm for Horizontal Spacing
  of Printed Music* (ICMC 1995): the line as springs whose rest lengths are
  the duration spacing and whose minimum lengths come from the ink, so a
  collision is solved locally instead of by spreading the line.
- Donald Knuth and Michael Plass, *Breaking Paragraphs into Lines* (Software
  — Practice and Experience 11, 1981): the optimal-fit line breaker the
  system breaker is modelled on.

No code from GPL or LGPL engravers (Verovio, MuseScore, LilyPond) was read or
ported. The constants below were calibrated against the literature first and
only then measured against Verovio with the engraving bench.

The code is `IntelligentSpacingEngine.lawDistance`
(`packages/notemus_core/lib/src/layout/spacing/spacing_engine.dart`) for the
law, `LayoutEngine._lawGap` / `_lawEndGap` for how the layout applies it,
`SystemBreaker` for the line breaking and `GrandStaffPainter` for the system
reference. The unit tests are
`packages/notemus_core/test/horizontal_spacing_test.dart`.

## Conventions

All lengths are in staff spaces. A **distance** is measured from the onset
of one event to the onset of the next, origin to origin: the left edge of a
notehead, the centre of a rest. Durations are in whole notes. The **system
reference** `s` is the shortest sounding value in the system, on any staff
(tuplet notes at their sounding length, grace notes not counted), clamped to
1/32 .. 1/2.

## 1. The spacing law

The distance an event of duration `d` takes, in a system whose shortest value
is `s`, is

```text
space(s) = quarterSpace * shortestHalvingRatio ^ log2(1/4 / s)
D(d)     = space(s) * sqrt(d / s)
```

The shortest value of the system gets `space(s)`; every longer value grows
from it by √2 per doubling (Gould's and Ross's ratio; the shape is the
`SpacingModel`, square root by default). The shortest value's own space shrinks
a little each time the shortest value halves, so a passage of semiquavers is
denser than a passage of crotchets, but not twice as dense (Gould; Gourlay's
"spacing relative to the shortest note").

| constant | default | meaning |
|---|---:|---|
| `quarterSpace` | 2.9 | a crotchet's distance when it is the shortest value |
| `shortestHalvingRatio` | 0.76 | factor on the shortest value's space per halving |

What that gives:

| shortest value | semiquaver | quaver | crotchet | minim | semibreve |
|---|---:|---:|---:|---:|---:|
| semiquaver | 1.68 | 2.37 | 3.35 | 4.74 | 6.70 |
| quaver | | 2.20 | 3.12 | 4.41 | 6.23 |
| crotchet | | | 2.90 | 4.10 | 5.80 |

With semiquavers present, a crotchet takes about 3⅓ spaces, a minim about 4¾
and a semibreve about 6¾: the scale of Gould's spacing table, a little
tighter, which the engraving bench chose between two literature-sized
variants (a crotchet of 3.0 and of 2.9 when it is the shortest value). The
quaver-only and crotchet-only rows are tighter because the shortest value
sets the scale.

Rests are spaced like notes of the same value: the onset grid is what the eye
reads, and equal durations must look equal (Gould p.40). The legacy law gave
a rest 80 % of a note's space.

## 2. Equal durations get equal space

`D` is a pure function of the duration within a system, so equal durations
get equal distances. A distance is widened only where ink would otherwise
come too close (Haken and Blostein's minimum spring length), and only that one
distance:

- **Accidentals and displaced noteheads.** The ink an event draws to the left
  of its origin (accidental columns, a chord's displaced head, half a rest)
  must clear the ink of the previous event by `noteClearance` (0.4). A sharp
  in front of a crotchet in a crotchet passage fits in the crotchet's space
  and costs nothing; a sharp in a run of semiquavers widens that one step.
  In a squeezed system the clearance shrinks with the scale, never below
  `minGap` (0.25): tight spacing may bring notes closer than is
  comfortable, never into contact.
- **Dots** belong to the dotted note's own width; the dotted value's longer
  duration already gives it more space, and the floor above keeps the dot
  clear of the next note.
- **Flags.** An unbeamed up-stem flag hangs into the next space; it counts
  against the next event's accidental, never against a plain notehead.
- **Grace notes** take their room out of the previous note's distance, so the
  note they ornament still lands where the law puts it; they then sit close
  to it.
- **Lyrics.** Two neighbouring syllables, each centred on its notehead, keep
  `lyricClearance` (0.6) apart (a syllable's hyphen counts as its ink). Where
  a syllable is wider than the notes' space, only that step widens; the rest
  of the system keeps its spacing. A syllable on the last note of a bar stays
  0.25 clear of the barline, and a syllable on the first note of a bar takes
  the room it needs after the barline. A syllable followed by a note
  without one (a melisma) keeps 0.15 clear of that note's head.
- **Tuplets** are on the same law: each tuplet note gets the distance of its
  sounding duration (a triplet quaver lasts 1/12). Where the narrowest tuplet
  note of a bar would come closer than a notehead plus the clearance, every
  tuplet note of that bar is widened by one factor, so the proportions inside
  and between the groups hold (the rule `TupletGrid` already followed).

Clefs, key and time signatures in the middle of a bar, barlines and the
opening block of a system are not durations; they sit in the space between
two onsets and do not change the law's distances elsewhere.

### Optical correction

A stem-up note followed by a stem-down note looks closer than it is, so it
gets 0.15 more; stem-down then stem-up gets 0.1 less; a rest followed by a
stem-up note gets 0.08 more (Ross). This is the stem part of
`OpticalCompensator` (`calculateStemCompensation`). It applies to unbeamed
notes of one voice, whose stem direction follows the pitch; a beam or a voice
decides its stems as a group. The accidental, dot and duration rules of the
compensator are not used by this law: their cases already get room only where
it is needed.

## 3. Barlines

The barline sits in the distance between the last event of a measure and the
first of the next, which is the last event's `D` plus `barlineAllowance`
(1.0): the barline is felt as a little extra room, not as a fixed block.
The barline leaves `barlineSpaceAfter` (1.2) before the next measure's first
ink (an accidental on that note comes on top), and at least
`barlineSpaceBefore` (0.9) after the last ink (plus a flag hanging past it).
So a crotchet before a barline in a quaver passage takes roughly what a
crotchet takes inside the bar, and a semibreve leaves its long space before
the barline, not after it.

## 4. Stretching and squeezing a system

A system is laid out at one spacing scale: every distance `D` is multiplied by
it, the floors of section 2 are not (Gourlay; Haken and Blostein). Below 1 the
music gets denser until the floors take over; the painter never lays a system
out above 1 and instead spreads the distances between the first and the last
event of a short system proportionally, so equal durations stay equal.

## 5. Line breaking

`SystemBreaker` chooses the breaks that minimise the total badness of all
systems (Knuth and Plass): each measure is a fixed width plus an elastic
width measured at two scales, a system's scale is what makes it exactly as
wide as the line, and badness grows with the cube of the distance from the
ideal scale.

- **Ideal 1.0, minimum 0.7, stretch tolerance 1.6.** The new law's natural
  spacing is the ideal (the legacy law needed an ideal of 0.85 because its
  natural spacing was wide). Each measure's elastic width is measured at
  scales 1 and 0.8 (the legacy law used 0.5): at 0.5 the ink floors already
  carry most of the width and the elastic part measured there underestimates
  what a system really gives between 0.7 and 1.
- **The reference of each system.** The score is measured once, as one line
  against the shortest value of the whole score. A system whose own shortest
  value is longer is laid out more tightly: its elastic width is
  `elastic * (reference / s) ^ g`, with `g = 0.5 + log2(shortestHalvingRatio)`
  = 0.104 by default (exact for the square-root law), and the breaker uses
  that width for every candidate system.
- **No lonely last bar.** A last system of a single measure costs 10⁶
  demerits when the piece has more than one measure, so the breaker moves a
  measure down unless that would make a system impossible. When the last
  system turns out too wide once laid out, it is split in front of its last
  two measures, not its last one. An encoded system break (`<print
  new-system>`, MEI `<sb>`) in front of the last measure is still honoured.
- **Never wider than the page.** A system that is still too wide after
  layout is squeezed further (to 0.4) and, failing that, gives its last
  measure to the next system; only a single measure wider than the line can
  overflow, and then by its own width.

## 6. The legacy law

`SpacingPreferences.legacy` (`SpacingLaw.legacy`) reproduces the 3.x spacing
bit for bit: a gap of `3.5 * sqrt(d / crotchet)` after each note's width,
accidentals, lyric overhang and all optical rules added on top, rests at 80 %,
3 spaces before a barline and 2.5 after it, and the breaker's ideal at 0.85.
`MusicScore`, `GrandStaff`, `ScoreView`, `PagedScoreView`, `ScorePages`,
`GrandStaffPainter` and `LayoutEngine` take `spacingPreferences`.

## 7. Measured

On the engraving bench's 570 files (`--method exact`), against master with
the vertical spacing of #110:

| | legacy law | this law | Verovio |
|---|---:|---:|---:|
| systems at the same page width | 7,114 | 5,166 | 4,460 |
| systems / Verovio's, median file | 1.46× | 1.00× | 1 |
| files ending on a one-measure system | 149 | 36 | – |
| same duration, unequal space (median CV), single-voice files | 0.094 | 0.077 | 0.043 |
| same duration, unequal space (median CV), all files | 0.147 | 0.167 | 0.124 |

The CV over all files is held back by bars with several voices, which still
go through the old voice layout (an event of voice 2 is interpolated between
voice 1's onsets); see the pull request for the split, the collisions per
pair and the layout time. 410 of the files carry 4,234 encoded system breaks,
which the engine honours and Verovio (`breaks: auto`) does not: they alone
force 4,644 systems. On the 160 files without them this law needs 287 systems
against Verovio's 310.
