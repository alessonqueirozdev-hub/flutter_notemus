# Several voices on one staff

How flutter_notemus lays out two or more voices (parts, layers) that share a
staff: which way their stems point, where their rests go, and how their
simultaneous events share a column. The rules come from the engraving
literature, restated here in our own words:

- Elaine Gould, *Behind Bars: The Definitive Guide to Music Notation*
  (Faber, 2011): the chapters on rests (positions on the staff, rests in
  two-part writing, bar rests) and on two or more parts on one staff (stem
  direction, noteheads at a unison or a second, dots and accidentals of two
  parts, rests of one part while the other plays).
- Ted Ross, *The Art of Music Engraving and Processing* (Hansen, 1970), on
  the horizontal arrangement of noteheads at a second and on rest positions.

No code from GPL or LGPL engravers (Verovio, MuseScore, LilyPond) was read or
ported.

The code is in `LayoutEngine` (`packages/notemus_core/lib/src/layout/
layout_engine.dart`): `stemDirections` and `_resolveVoicePassages` (rule 1),
`restStaffPositions` with `_placeRestsAgainstVoices` and
`_placeRestsUnderOwnBeams` (rule 2), and `_layoutMultiVoiceMeasure` with
`_displacedVoiceAt` (rules 3 to 5). The unit tests are
`packages/notemus_core/test/voices_test.dart`.

Every decision below is a VALUE owned by the layout (ADR-005): an identity
map on the engine and, for stems, a field on `PositionedElement`. Nothing is
written to the model. Renderers ask the layout first and fall back to the
older voice-number rule only for elements the layout never saw.

## Conventions

Staff positions count half staff spaces from the middle line, up positive:
the lines are at -4, -2, 0, 2 and 4. Voices are numbered as in the file
(MusicXML `<voice>`, MEI `@n` of the layer, ...). "Odd" voices are 1, 3, 5,
7; "even" voices are 2, 4, 6, 8, which keeps the pairing of a piano's lower
staff (voices 5 and 6) the same as the upper one's.

## 1. Stem direction is decided per passage

- A voice is **present** at an instant when it has a note, a chord or a
  printed rest sounding there. An invisible gap (`Space`, MusicXML
  `<forward>`, a rest with `print-object="no"`) does not make it present.
- A note or chord is in a **polyphonic passage** when another voice of the
  same staff is present during any part of its own duration. Its stem then
  follows its voice: odd voices up, even voices down. A rest of the other
  voice counts: the rest tells the reader the second part is silent, not
  gone, and the stems keep showing which part is which.
- Everywhere else the note is a single line and takes the ordinary rule by
  staff position (above the middle line down, below it up, on it down),
  **whatever its voice number**. The number is a file's bookkeeping, not an
  engraving instruction: the MusicXML importer tags every note of a melody
  with voice 1, and a left hand is often written in voice 2 or 5.
- A beam group is one passage: if any of its notes is in a polyphonic
  passage, the whole group follows the voice. One beam never mixes the two
  rules.
- An explicit `Voice.forcedStemDirection` that departs from the parity rule
  is the author's request and is honoured everywhere. One that only restates
  the parity rule (as `Voice.voice1()` and `Voice.voice2()` do) follows the
  passage rule.

Published as `LayoutEngine.stemDirections` / `stemDirectionOf(element)`
(`StemDirection.up`, `.down`, or `.auto` for the positional rule) and as
`PositionedElement.stemDirection`. `NoteRenderer`, `ChordRenderer` (through
`ChordLayout.resolveGeometry`), `OrnamentRenderer`, `SlurRenderer`, the beam
analysis and the grand-staff painter all read it, so a stem, its beam, its
ornaments and its slur always agree.

## 2. Rests

- A rest in a single-line passage sits at the standard place: a whole rest
  hangs from the fourth line, a half rest sits on the middle line, shorter
  rests are centred on the staff.
- A rest in a polyphonic passage starts from its voice's standard place (odd
  voices at the single-voice place, even voices two staff spaces lower) and
  then moves **away from the other voices**: up for an odd voice, down for an
  even one. It moves **by whole staff spaces** (two staff positions), so a
  rest keeps its relation to the lines, until its ink clears, by half a staff
  space, the noteheads of the other voices in its column and the stems of
  those that point towards it (3.5 spaces, the standard stem). It gives up
  after five staff spaces.
- A **whole-bar rest** of one voice is centred between the first event of
  the bar and the closing barline, as a bar rest always is, and then moved
  vertically by the same rule when the other voice is playing.
- A rest inside a **beamed group of its own voice** (a beam that runs over
  it, as in a beamed run of chords with a rest in it) steps away from the
  beam, towards the noteheads, by whole staff spaces, until it clears the
  beam's inner edge by a quarter space. The beam belongs to the notes on
  either side, so the rest yields. Rests of another voice under a beam are
  the beam's business: the beam analysis treats them as obstacles
  (doc/engraving/beams.md, section 3), at their decided positions.

Published as `LayoutEngine.restStaffPositions` /
`restStaffPositionOf(rest)`; `RestRenderer.render` takes it as
`staffPosition`.

## 3. Simultaneous events share a column

- Every distinct onset of any voice is a column. Events of different voices
  at the same onset are placed at the same X.
- When two voices meet a **second** apart at the same instant, their heads
  cannot share the column: the **lower** note moves one notehead width to
  the right. With the upper voice's stem up and the lower voice's stem down,
  the two stems then meet on one vertical line, which is how the interval is
  read.
- A **unison** of two heads with the same value and dots is drawn as one
  shared notehead with two stems (both voices draw it at the same place). A
  unison of different values (a white head and a black one, a dotted note and
  an undotted one) is split like a second.
- **Dots**: when only the upper note is dotted, the upper note moves to the
  right instead, so its dot lands after the other head rather than on it.
- The room for a displaced head is reserved in the column's spacing, so the
  head cannot run into the next column.

## 4. The union of the voices spaces the bar

Each voice asks for the room it needs since its own previous event, with the
unchanged spacing law (`IntelligentSpacingEngine`, owned by the horizontal
spacing work); a column goes where the most demanding voice puts it. A run of
semiquavers under a long note of the other voice therefore gets the room it
would have alone, instead of being squeezed into the long note's space, and
an instant that only one voice marks is a column of its own instead of a
point interpolated between another voice's columns. A column never comes
back to the left of the previous one: it stays at least half a notehead
after it.

- A column is aligned on the point the eye reads, the one the spacing law
  measures between (doc/engraving/horizontal-spacing.md): the left edge of a
  rest (drawn centred on its origin), the leftmost head of a chord. A rest
  sharing a column with a note of another voice starts where the notehead
  starts.
- What an event draws to its left (an accidental, half a rest) clears the ink
  of every voice's last event, not only its own voice's: a voice whose
  previous note is a whole beat back still keeps its accidental off the other
  voice's note just before the column.
- An invisible gap takes the time it lasts: the event after it is placed the
  law distance of the gap's length after the gap's onset.
- A voice's first event with nothing before it reserves what a bar's first
  event does in a one-voice bar (its accidental, a syllable's overhang).

Tuplets are still placed as one block on their own inner grid; an event of
another voice inside a tuplet's span keeps its own spacing and is not aligned
with the tuplet's inner notes (see "Not yet" below).

## 5. A clef change takes its own column

A clef, key or meter change written inside a voice is a column of its own:
after the ink of every voice before it (with 0.8 staff spaces of air) and
before every voice's event at its onset (with 0.6). The same change written
into two voices is drawn once. Every voice's rhythmic chain restarts after
it, as in a one-voice bar. The change is applied in time order, so a note of
another voice that sounds before the change is placed with the clef that was
in force at its own instant.

## Not yet

- Accidentals of two voices at the same column are each drawn beside their
  own head; they are not packed into shared columns as a chord's are.
- Events of one voice inside another voice's tuplet are not aligned with the
  tuplet's inner notes.
- A displaced head of a chord against a single note of the other voice moves
  the whole chord.
