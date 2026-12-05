# Editing a score

`notemus_core` has an editing layer: an `EditSession` over a `Score`, with
the commands of a notation editor, undo and redo, a selection, note input and
change notifications. It is pure Dart and runs under `dart test`.
`flutter_notemus` re-exports it.

```dart
final session = EditSession.forStaff(staff);

session.enterInsertMode(at: const ScorePoint(0, 0)); // key N
session.durationKey(5);                              // quarter
for (final letter in ['C', 'D', 'E', 'F', 'G']) {
  session.enterNote(letter);                         // A–G: pitches
}
session.addInterval(3);                              // a third above the G
session.exitInsertMode();                            // Esc

session.undo();
session.redo();
```

## The two states

The editor has two states, as Finale, Sibelius, Dorico and MuseScore do, and
almost every key changes meaning between them.

- **Selection** (`EditorMode.selection`, the default). Clicking selects.
  Letters and numbers are commands on the selection: a number key changes the
  selected element's duration, `T` ties it. Nothing typed creates music.
  `enterNote` and `enterRest` throw `EditException` in this state.
- **Insertion** (`EditorMode.insertion`, key `N`, `enterInsertMode`). A
  cursor (`input.cursor`) marks a rhythmic position. `enterNote('C')` writes
  a C there with the current duration and moves the cursor on by that
  duration, crossing the barline at the end of the bar. A rest does the same.
  Changing the duration (`durationKey`, `toggleDot`) does not move the cursor:
  it only says what the next note is worth. `exitInsertMode` (Esc) selects the
  last entered element.

## Note entry

- **Duration keys** grow with the duration: `1` 64th, `2` 32nd, `3` 16th,
  `4` eighth, `5` quarter, `6` half, `7` whole, `8` breve
  (`NoteInputState.durationForKey`). `.` toggles a dot, `0` is a rest.
- **Octave**: a typed letter lands in the octave nearest the previous note,
  within a fourth, so it is never more than a tritone away. With no previous
  note it stays near the middle line of the staff under the clef in force
  (octave clefs included).
- **Key**: the key signature supplies the alteration: `F` in G major writes
  F sharp, without an accidental drawn, because the key implies it.
- **Chords**: `addNoteToChord('E')` (Shift+letter), `addPitchToChord`,
  `addInterval(3)` (Alt+number; negative goes below).
- **Pitch changes** on the selection, or on the last entered note in
  insertion mode: `transposeChromatic` (↑/↓, sharps going up, flats going down
  unless the key spells the note), `transposeOctave` (Ctrl+↑/↓),
  `transposeDiatonic`, `respell` (enharmonic), `setAlter`,
  `raiseAccidental`/`lowerAccidental`, `setPitch` (a drag).
- **Voices** 1 to 4 (`setVoice`). Capacity is per voice. Voice 2 and above
  live in a `MultiVoiceMeasure` voice of their own (the editor converts a
  plain measure when a voice other than 1 is first written), because a `Rest`
  carries no voice number and would otherwise count in voice 1.

## What an edit does to the bar

- **Overwrite, not insert.** Writing at a position replaces what is there and
  keeps the bar's length: the music after it does not move. What the new
  element cuts short becomes rests; a long note cut at its start keeps its
  head as a shorter note.
- **A note longer than the room left in the bar** is cut at the barline and
  tied into the next bar (split into tied values where one value cannot write
  the length); a rest just continues. Measures are added at the end as needed.
- **Deleting leaves rests, not gaps.** A deleted note becomes a rest of the same
  length, a deleted chord tone leaves the chord, a deleted range becomes rests
  on the beat in every voice; in voices other than 1, a bar left with only
  rests is emptied.
- **Ties stay sound.** After every command, a tie that no longer joins two
  notes of the same pitch is removed, and a note tied into from a matching
  note is marked as the tie's end.
- **Tuplets** (`makeTuplet(3, 2)`) are edited inside: a note written in a
  tuplet takes its written value and is cut to the room left in the tuplet. A
  value written at a tuplet's start that is as long as the whole tuplet
  replaces it; something written across a tuplet from outside replaces the
  tuplet whole.

The invariants, checked after every step of a randomized test: no voice holds
more than its meter; voice 1 of a metered, non-pickup bar is exactly full; the
other voices are empty or exactly full; every staff has the same number of
bars; every tie joins two notes of the same pitch.

## Commands

| Area | Commands |
|---|---|
| Entry | `enterNote`, `enterPitch`, `enterRest`, `addNoteToChord`, `addPitchToChord`, `addInterval`, `toggleTie` |
| Duration | `durationKey`, `setDuration`, `toggleDot`, `setInputDuration` |
| Pitch | `transposeChromatic`, `transposeDiatonic`, `transposeOctave`, `respell`, `setAlter`, `raiseAccidental`, `lowerAccidental`, `setPitch` |
| Marks | `toggleArticulation`, `toggleOrnament`, `addDynamic`, `addHairpin`, `addSlur`, `removeSlurs`, `removeMark`, `addGraceNote`, `makeTuplet` |
| Lyrics | `setLyric`, `enterLyric` (with `LyricBreak.word`, `.hyphen`, `.melisma`), `extendMelisma` |
| Structure | `setClef`, `setKeySignature`, `insertMeasures`, `appendMeasures`, `deleteMeasures` |
| Clipboard | `copy`, `cut`, `paste` |
| Deleting | `deleteSelection` |

Your own commands implement `ScoreCommand` and run with `execute`; the
`EditContext` they get has the same primitives the built-in ones use
(`write`, `replace`, `clearRange`, `insertMeasures`, …).

## Selection and navigation

`EditSelection` is one of:

- `ElementSelection`: one element or a list of them, not necessarily
  contiguous (`select`, `toggleInSelection` for Ctrl+click). An `ElementRef`
  points at the model object itself (the instance the layout positions and
  `ScoreHitTester` returns), with its staff, measure, voice and exact onset; a
  chord tone is the chord plus `note`.
- `RangeSelection`: staves × time, from `start` to `end`
  (`selectMeasures` selects whole bars, `selectRange`, `selectAll`).
- `EmptySelection`.

Navigation: `selectNext`/`selectPrevious` (←/→; with `extend` they grow a
range, Shift+←/→), `nextMeasure`/`previousMeasure` (Ctrl+←/→), `moveStaff`
(up and down a staff), `moveInChord` (Alt+↑/↓). In insertion mode the same
calls move the cursor instead.

## Undo and redo

Every command, or every `group('label', () { … })` of commands, is one undo
step. A step records each measure it touched as it was before and after (the
element lists, and the measure lists of staves whose bars were added, removed
or replaced), and the selection and input state. Undo puts back **the same
objects**, not copies: elements are never mutated in place (an edited note is
replaced by a modified copy), so restoring the lists restores the score
exactly. A command that throws changes nothing: whatever it did is rolled
back. `maxUndoSteps` bounds the history.

## Change notifications

`addListener` and `changes` (a broadcast stream) report each change as a
`ScoreChange`: its kind (`edit`, `undo`, `redo`, or `state` when only the
selection or the input changed), the step's label, the measures whose content
changed (`MeasureLocation`, by index after the change), and whether bars were
added, removed or replaced (`structural`). A layout can re-engrave just the
named measures when `structural` is false.

## Exact time

Positions and lengths are `ScoreTime`, an exact fraction of a whole note. The
model stores durations as doubles, which is exact for plain and dotted values
but not for tuplets: three triplet eighths added as doubles do not come back to
exactly a quarter. `DurationMath` converts between the two and decomposes a
length into the values that write it on the beat.
