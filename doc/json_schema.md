# Flutter Notemus JSON Format Reference

This document describes the JSON format accepted by `JsonParser` and `SimpleJsonParser`.

## Top-Level Staff Object

```json
{
  "name": "My Score",
  "measures": []
}
```

## Measure Object

```json
{
  "elements": []
}
```

The bar's opening block may also be written as measure-level keys, beside
`"elements"`. They are read in score order — clef, key, meter — and are
equivalent to the corresponding entries in `"elements"`:

```json
{
  "clef": "treble",
  "keySignature": 0,
  "timeSignature": { "numerator": 4, "denominator": 4 },
  "elements": []
}
```

`"clef"` also accepts the object form (`{"clefType": "treble"}`) and
`"keySignature"` also accepts `{"count": 0}`. This is sugar on the way in only:
`JsonMusicExporter` always writes these into `"elements"`, so a round trip
normalises to one shape.

Two optional keys describe the bar itself:

```json
{
  "number": 0,
  "implicit": true,
  "elements": []
}
```

`"number"` is the printed bar number; without it the bar is counted from 1.
`"implicit": true` marks a pickup (anacrusis) or another bar left out of the
count: it is not numbered, it plays only as long as its content, and it may be
shorter than the meter. It is the JSON form of MusicXML `implicit="yes"` and
of MEI `metcon="false"` on a pickup.

`"irregular": true` marks a bar whose content does not fill its meter but
which still counts: it keeps its bar number and plays only as long as its
content. It is the JSON form of MEI `metcon="false"` away from a pickup.

## Element Types

### Note

The pitch may be nested under `"pitch"`, given as the shorthand string
`"pitch": "C5"`, or written with `"step"`/`"octave"` (and optionally
`"alter"`/`"accidental"`) directly on the note. A nested `"pitch"` wins where
both are present. Likewise `"duration"` accepts either the object form or the
shorthand `"duration": "quarter"`.

```json
{
  "type": "note",
  "pitch": { "step": "C", "octave": 4, "alter": 0 },
  "duration": { "type": "quarter", "dots": 0 },
  "voice": 1,
  "beam": "begin|continue|end",
  "tie": "start|stop",
  "slur": "start|stop",
  "tremoloStrokes": 0,
  "articulations": ["staccato", "accent", "tenuto", "marcato"],
  "ornaments": [{ "type": "trill" }]
}
```

### Rest

```json
{
  "type": "rest",
  "duration": { "type": "quarter", "dots": 0 }
}
```

### Chord

```json
{
  "type": "chord",
  "notes": [
    { "pitch": { "step": "C", "octave": 4 }, "duration": { "type": "quarter" } },
    { "pitch": { "step": "E", "octave": 4 }, "duration": { "type": "quarter" } }
  ]
}
```

### Chord Symbol

A chord symbol of a lead sheet ("Cmaj7", "F#m7b5/E", "N.C."), written in the
element list immediately before the note, chord or rest it stands over.

```json
{
  "type": "chordSymbol",
  "text": "G7(b9,#11)/B",
  "root": { "step": "G", "alter": 0 },
  "kind": "dominant",
  "degrees": [
    { "value": 9, "alter": -1, "type": "alter" },
    { "value": 11, "alter": 1, "type": "alter" }
  ],
  "bass": { "step": "B" },
  "kindText": "7alt",
  "offset": 0.5,
  "placement": "above",
  "visible": true,
  "chordShape": {
    "name": "G7",
    "frets": [3, 2, 0, 0, 0, 1],
    "fingers": [3, 2, null, null, null, 1],
    "barres": [{ "fret": 1, "firstString": 0, "lastString": 5, "finger": 1 }],
    "baseFret": 1
  }
}
```

| Field | Meaning |
|-------|---------|
| `root` | The root: `step` `A`-`G`, `alter` in semitones (-2..2, default 0). |
| `kind` | The quality, as a MusicXML `<kind>` value: `major`, `minor`, `dominant`, `major-seventh`, `minor-seventh`, `half-diminished`, `diminished-seventh`, `suspended-fourth`, `power`, `other`... Default `major`. |
| `degrees` | Added, altered or omitted degrees in written order. `alter` counts from the major or perfect interval (b7 is `{"value": 7, "alter": -1}`); `type` is `add`, `alter` (default) or `subtract`. |
| `bass` | The bass of a slash chord, same shape as `root`. |
| `kindText` | The source's own spelling of the quality, printed instead of the house spelling of `kind`. |
| `offset` | Where the symbol stands, in whole notes from the start of the measure, when that is not the start of the note it is written before (a chord change in the middle of a long note). |
| `noChord` | `true` for the "no chord" mark (N.C.); then there is no `root`. |
| `literal` | Text that is not a chord symbol ("Intro"), printed as it is; no `root`. |
| `placement` | `above` (default), `below` or `inside`. |
| `visible` | Default `true`. |
| `chordShape` | An optional fretted diagram: `frets` lists one entry per string from the lowest string up (`null` muted, `0` open); `fingers` uses the same order; `barres` count strings from 0 at the lowest; `baseFret` is the fret on the top row (omitted: chosen from the frets). |
| `text` | The ASCII spelling, written for readers that only print the symbol. It is read only when `root`, `noChord` and `literal` are all absent, and is then parsed as a chord symbol. |

Every field but `type` is optional, and a field that is malformed is
ignored, so older documents and hand-written ones still read:
`{"type": "chordSymbol", "text": "Am7/G"}` is enough.

### Clef

```json
{
  "type": "clef",
  "clefType": "treble|bass|alto|tenor|percussion|tab"
}
```

### Key Signature

```json
{
  "type": "keySignature",
  "count": 2,
  "previousCount": 0
}
```

`count` > 0 = sharps, `count` < 0 = flats, `count` = 0 = C major / A minor.
`previousCount` (optional): when set, natural signs are shown before the new key.

### Time Signature

```json
{
  "type": "timeSignature",
  "numerator": 4,
  "denominator": 4
}
```

### Barline

```json
{
  "type": "barline",
  "barlineType": "single|double|final|repeatForward|repeatBackward|repeatBoth"
}
```

### Dynamic

```json
{
  "type": "dynamic",
  "dynamicType": "ppp|pp|p|mp|mf|f|ff|fff|sfz|fp|crescendo|diminuendo",
  "isHairpin": false,
  "length": 80.0,
  "customText": "cresc. molto"
}
```

### Ottava Mark (8va, 8vb)

```json
{
  "type": "octaveMark",
  "octaveType": "va8|vb8|va15|vb15",
  "length": 120.0,
  "showBracket": true
}
```

### Volta Bracket (1st/2nd Ending)

```json
{
  "type": "voltaBracket",
  "number": 1,
  "length": 150.0,
  "hasOpenEnd": false,
  "label": "1."
}
```

### Tuplet

```json
{
  "type": "tuplet",
  "ratio": 3,
  "in": 2,
  "notes": []
}
```

## Duration Types

| JSON value | Note value |
|-----------|------------|
| `"whole"` | Whole note |
| `"half"` | Half note |
| `"quarter"` | Quarter note |
| `"eighth"` | Eighth note |
| `"sixteenth"` | Sixteenth note |
| `"thirtySecond"` | 32nd note |
| `"sixtyFourth"` | 64th note |
| `"oneHundredTwentyEighth"` | 128th note |

## Pitch Steps and Accidentals

Steps: `"C"`, `"D"`, `"E"`, `"F"`, `"G"`, `"A"`, `"B"`

Alter (semitones): `-2` = double flat, `-1` = flat, `0` = natural, `1` = sharp, `2` = double sharp

## Articulation Types

`staccato`, `staccatissimo`, `accent`, `strongAccent`, `tenuto`, `marcato`, `portato`,
`fermata`, `fermataBelow`, `snappizzicato`, `leftHandPizzicato`, `bowUpBowing`, `bowDownBowing`,
`openString`, `harmonic`, `upBow`, `downBow`

## Ornament Types

`trill`, `trillSharp`, `trillFlat`, `trillNatural`, `mordent`, `invertedMordent`,
`turn`, `turnInverted`, `acciaccatura`, `appoggiaturaUp`, `appoggiaturaDown`,
`fermata`, `fermataBelow`, `arpeggio`, `glissando`
