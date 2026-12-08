# notemus_cli

`notemus` is a command-line tool for music notation files. It can inspect,
convert, validate and play them. It is written in pure Dart on top of
[`notemus_core`](https://pub.dev/packages/notemus_core), with no Flutter
dependency.

| Reads | Writes |
|---|---|
| MusicXML (`.musicxml`, `.xml`, `.mxl`), MEI (`.mei`), MuseScore (`.mscx`, `.mscz`), ABC (`.abc`), Humdrum `**kern` (`.krn`), LilyPond (`.ly`), Guitar Pro (`.gp3`, `.gp4`, `.gp5`, `.gpx`, `.gp`), Notemus JSON (`.json`) | the same, plus Standard MIDI (`.mid`) |

`notemus formats` prints that list for the build you have. It is read from
`notemus_core`'s `NotationFileFormat`, so a format added to the core appears
in every command with no CLI change.

## Install

```bash
dart pub global activate notemus_cli
notemus --help
```

Prebuilt native executables for Linux (x64), macOS (arm64 and x64) and
Windows (x64) are attached to every
[GitHub release](https://github.com/alessonqueirozdev-hub/flutter_notemus/releases).
They need no Dart SDK.

From a clone of the repository:

```bash
cd packages/notemus_cli
dart run bin/notemus.dart --help
dart compile exe bin/notemus.dart -o notemus
```

## Commands

### `info`: what a score holds

```console
$ notemus info score.musicxml
File:       score.musicxml
Format:     musicXml (from the extension)
Title:      Repeat Study
Composer:   A. Notemus
Parts:      2
  1. Clarinet in B-flat
     staff 1: "Clarinet in B-flat", treble clef, 5 lines, sounds -2 semitones
  2. Piano (2 staves)
     staff 2: treble clef, 5 lines
     staff 3: bass clef, 5 lines
Key:        A major (3 sharps) (bar 1)
Meter:      3/4 (bar 1)
Tempo:      quarter = 90 (bar 1)
Bars:       6
Notes:      32, 6 chords, 7 rests
Duration:   27 quarter notes in 9 played bars, 18.000 s
Warnings:   none
```

`info` reports:

- the format and how it was detected;
- the title, credits and metadata;
- every part and staff, with its clef, line count, transposition, and tab
  tuning and capo;
- key, meter and tempo changes;
- counts of notes, grace notes, chords, rests and tuplets;
- the duration as played, with repeats and jumps followed;
- the importer's warnings.

`--json` prints the same report as JSON. `--bpm` computes the duration at a
fixed tempo.

### `convert`: any format to any format

```bash
notemus convert score.mxl score.mei
notemus convert song.gp5 song.musicxml --track 2      # one Guitar Pro track
notemus convert tunes.abc tune3.musicxml --tune 3     # one ABC tune, by X:
notemus convert score.krn - --to musicxml | less      # to stdout
curl -s https://example.org/score.mei | notemus convert - out.mscz
```

The output format comes from the output extension or `--to`. The input
format comes from `--from`, else the extension, else the content. Writing to
stdout (`-`) needs `--to`. Warnings from the importer and the exporter go to
stderr.

### `timeline`: every note as it plays

```console
$ notemus timeline score.musicxml
  TIME  BAR  BEAT  PITCH  MIDI    DUR  VEL  STAFF  VOICE
 0.000    1     1  C5       72  0.667   96      1      1
 0.000    1     1  B4       71  1.333   96      2      1
 ...
 4.000  1/2     1  C5       72  0.667   96      1      1
```

`timeline` follows repeats, first and second endings, D.C., D.S., Fine and
Coda. A bar played on a repeat's second pass shows as `1/2`. `--csv` and
`--json` print the same events as data:

- `time` and `duration`, in seconds;
- `measure` (the printed bar number) and `pass`;
- `beat`, 1-based, in units of the meter's denominator;
- the sounding `pitch` and its `midi` key;
- `quarters`, `velocity`, `channel`, `staff` and `voice`.

`--bpm` replaces the score's tempi with one constant tempo. `-o` writes the
result to a file.

The unfolding follows the conventions of most players:

- after a D.C. or D.S., repeats are not taken again and only the last ending
  plays;
- a plain D.C. or D.S. stops at Fine if there is one, else takes the coda.

### `midi`: a Standard MIDI File

```bash
notemus midi score.musicxml score.mid
notemus midi score.mei score.mid --bpm 90 --channels staff --metronome
```

By default `midi` uses one channel per part (both piano staves share one),
skips channel 10, and unfolds jumps as `timeline` does. `--no-unfold` plays
repeats and endings only. `notemus convert x.musicxml x.mid` gives the core
converter's plain MIDI.

### `validate`: batch checks for CI

```bash
notemus validate scores/                    # every readable file under it
notemus validate "corpus/**.musicxml" a.mei
notemus validate --json scores/ > report.json
```

`validate` imports each file with the core's import guard. The exit code is
the worst result:

| Exit | Meaning |
|---|---|
| `0` | every file imports cleanly |
| `1` | some files import with warnings |
| `2` | some files cannot be read |

Glob patterns are expanded by notemus itself, so they work the same on
Windows. `--quiet` prints only the problems and the summary.

### `render`: engraving to SVG, PDF or PNG

```bash
notemus render --flutter score.musicxml score.svg      # one SVG per page
notemus render --flutter score.mei score.pdf           # vector PDF
notemus render --flutter score.mei score.pdf --no-vector   # one image per page
notemus render --flutter song.gp5 song.png --track 2 --page 1 --page-format letter
```

Engraving is done by flutter_notemus, which measures and draws through
`dart:ui`. The pure-Dart CLI cannot load `dart:ui`, so `render` draws through
the Flutter SDK when given `--flutter`. Without the flag it exits with code 69
and says to add it; it never writes a placeholder.

How `--flutter` works:

- It runs `tool/flutter_render/render_test.dart` of a
  [flutter_notemus](https://github.com/alessonqueirozdev-hub/flutter_notemus)
  checkout with `flutter test`. That file is the only Flutter code involved.
- It needs `flutter` on `PATH`. Run the command from inside the checkout, or
  pass `--flutter-root`.

What each format produces:

| Format | Output |
|---|---|
| SVG | One file per page, in points, the same pages as the PDF. Bravura and the text font are embedded as subsets, so the files open anywhere. |
| PDF | Vector pages by default; `--no-vector` puts a raster image on each page. |
| PNG | One file per page; `--pixel-ratio` sets pixels per point. |

- `--page` picks pages and `--page-format` the paper (`a4`, `letter`, ...).
  Multi-page SVG and PNG are written as `score-1.svg`, `score-2.svg`, and so
  on.
- `flutter test` has no system fonts. Titles, numbers and lyrics use
  `--text-font`, else `$NOTEMUS_TEXT_FONT`, else a common system serif (DejaVu
  Serif, Liberation Serif, Times New Roman). Without any of them, text is
  drawn as boxes and a warning says so.

`render` is built around a `ScoreRenderer` interface (`Renderers.all`), so a
pure-Dart renderer can be added later without changing the command.

## Global options and exit codes

`--help`, `--version`, `--quiet` (errors and requested output only) and
`--verbose` (every warning, and a stack trace for internal errors). Errors
print one line, never a Dart stack trace unless `--verbose`.

| Exit | Meaning |
|---|---|
| `0` | success |
| `64` | bad command line |
| `65` | the input is not readable notation |
| `66` | an input file is missing |
| `69` | the feature is not available here (`render` without `--flutter`, or no Flutter SDK) |
| `70` | a bug in notemus; please report it with the file |
| `73` | an output file cannot be written |

`validate` uses `0`/`1`/`2` as above.

## As a library

```dart
import 'package:notemus_cli/notemus_cli.dart';

final console = BufferConsole();
final code = await runNotemus(['info', '--json', 'score.mei'], console: console);
print(console.stdout);
```

## Versioning

`notemus_cli` is released in lockstep with `notemus_core` and
`flutter_notemus`, with the same version number. It depends on
`notemus_core >=3.0.0 <3.1.0`.

## License

Apache-2.0. See [LICENSE](LICENSE).
