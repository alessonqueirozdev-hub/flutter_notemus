# Changelog

All notable changes to notemus_cli are documented in this file.

The format is based on Keep a Changelog and this project follows Semantic Versioning.

## [Unreleased]

The first release of the CLI. It will ship as 3.0.0, in lockstep with
`notemus_core` and `flutter_notemus`.

### Added — the `notemus` command-line tool

- `notemus info`: format, title and credits, parts and staves (clefs,
  transposition, tab tuning and capo), key, meter and tempo changes, counts,
  duration as played, and import warnings, as text or `--json`.
- `notemus convert`: every format `NotationConverter` reads to every format
  it writes. The commands dispatch over `NotationFileFormat`, so new core
  formats need no CLI change. `--from`/`--to`, `--tune` (ABC `X:`),
  `--part`/`--track`, and stdin/stdout with `-`.
- `notemus timeline`: every sounding note with time, bar, pass, beat, pitch,
  duration, velocity, channel, staff and voice, as a table, `--csv` or
  `--json`. Repeats, endings, D.C., D.S., Fine and Coda are followed.
- `notemus midi`: a Standard MIDI File, with jumps unfolded, one channel per
  part (or per staff), `--bpm` and `--metronome`.
- `notemus validate`: imports files, directories and glob patterns. Exits 0
  when all are clean, 1 on warnings, 2 on errors; `--json` for CI.
- `notemus render`: a `ScoreRenderer` interface for output formats. SVG, PDF
  and PNG report that they are not available yet (exit 69) until the
  pure-Dart SVG writer lands in `notemus_core`.
- `notemus render --flutter` writes SVG (one file per page, fonts embedded),
  vector PDF (`--no-vector` for raster pages) and PNG, through
  flutter_notemus's `exportScorePagesToSvg` and
  `PdfExporter.exportPages(vector: true)`. Without `--flutter`, `render`
  exits 69 and says to add it.
- `notemus render --flutter`: PNG pages and PDF through the Flutter SDK, by
  running `tool/flutter_render/render_test.dart` of a flutter_notemus
  checkout with `flutter test`. The CLI's own import graph stays pure Dart.
  `--flutter-root`, `--text-font`, `--pixel-ratio`, `--page`,
  `--page-format`.
- `timeline`, `midi` and `info` follow jumps through
  `MidiGenerationOptions.followJumps` of `notemus_core`, where the unfolding
  now lives.
- `notemus formats`, `--version`, `--quiet`, `--verbose`. Errors print one
  line and a sysexits-style exit code, with no stack trace unless
  `--verbose`.
