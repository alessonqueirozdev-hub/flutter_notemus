# notemus_core

The pure-Dart core of [Notemus](https://pub.dev/packages/flutter_notemus): the
music model, the importers and exporters, and the MIDI mapping, with no Flutter
dependency.

It runs wherever Dart runs: a server, a command-line tool, `dart test`, a web
worker, or a WasmGC module (`dart compile wasm`).

> **Flutter apps do not need this package directly.**
> [`flutter_notemus`](https://pub.dev/packages/flutter_notemus) depends on it
> and re-exports all of it, so `import 'package:flutter_notemus/flutter_notemus.dart'`
> keeps exposing every name listed here.

## What is in it

| Area | Names |
| --- | --- |
| Music model | `Staff`, `Measure`, `Note`, `Rest`, `Chord`, `Pitch`, `Duration`, `Clef`, `KeySignature`, `TimeSignature`, `Tuplet`, `Score`, `StaffGroup`, … (everything in `core/core.dart`) |
| MusicXML | `MusicXMLParser` (`.xml`, `.musicxml` and compressed `.mxl`; import and export) |
| MEI | `MEIParser` (MEI v5 import), `MeiExporter` (MEI 5.1 export) |
| MuseScore | `MuseScoreParser` (`.mscx` and `.mscz` from MuseScore 2, 3 and 4), `MuseScoreExporter` (MuseScore 4 `.mscx` and `.mscz`) |
| ABC | `AbcParser` (ABC 2.1 import, every tune of a file), `AbcExporter` (ABC 2.1 export) |
| Guitar Pro | `GuitarProParser`, `GuitarProFormat` (`.gp3`, `.gp4`, `.gp5`, `.gpx`, `.gp` import, onto tablature staves), `GuitarProExporter` (`.gp` export) |
| Humdrum | `KernParser` (`**kern` import, `.krn`), `KernExporter` (`**kern` export) |
| LilyPond | `LilyPondParser` (import of a documented subset of LilyPond 2.24, `.ly`), `LilyPondExporter` (`.ly` export) |
| Conversion | `NotationConverter`, `NotationFileFormat` (MusicXML, `.mxl`, MEI, MuseScore `.mscx`/`.mscz`, ABC, Humdrum `**kern`, LilyPond, JSON, Guitar Pro, MIDI out) |
| JSON | `JsonMusicParser`, `JsonMusicExporter` |
| Format detection | `NotationParser`, `NotationFormat` |
| Gregorian chant | `GabcParser`, `GabcResult`, `ChantClef` |
| MIDI | `MidiMapper`, `ChantMidiMapper`, `MidiFileWriter`, `MidiSequence`, playback plans |
| Theory helpers | `AccidentalResolver`, `StaffPositionCalculator`, `JianpuPitchMapper` |

| Layout | `LayoutEngine`, `PositionedElement`, `LayoutResult`, `LayoutCursor`, on `Offset2D`/`Rect2D`/`Size2D`, reading font metrics through `GlyphMetrics` (`SmuflJsonGlyphMetrics` parses a SMuFL font's metadata JSON) and measuring text through a `TextMeasurer` (`ApproximateTextMeasurer` when there is no text engine) |

Rendering, the widgets, PDF/PNG export and the native audio backend are in
`flutter_notemus`.

## Using it next to flutter_notemus

`flutter_notemus` keeps its own `LayoutEngine`, `PositionedElement`,
`LayoutResult` and `LayoutCursor`, on Flutter's `Offset` and its
`SmuflMetadata`, as a facade over the ones here, and hides these. So a
library that imports **both** packages sees two classes of each name. Import
one of the two with a prefix:

```dart
import 'package:flutter_notemus/flutter_notemus.dart';
import 'package:notemus_core/notemus_core.dart' as core;

final flutterLayout = LayoutEngine(staff, availableWidth: 600, metadata: smufl);
final pureLayout = core.LayoutEngine(
  staff,
  availableWidth: 600,
  metadata: core.SmuflJsonGlyphMetrics.fromJson(metadataJson, glyphnamesJson),
);
```

or import only one of them. Given the same font metrics and a score without
text, both place every element at the same position. The Flutter facade is
planned to give way to the core types in 4.0.

## Example

```dart
import 'package:notemus_core/notemus_core.dart';

void main() {
  final staff = MusicXMLParser.parseMusicXML(musicXmlSource);

  // Standard MIDI file bytes.
  final midi = MidiFileWriter.write(MidiMapper.fromStaff(staff));

  // Round-trip through JSON.
  final json = JsonMusicParser.staffToJson(staff);
  final again = JsonMusicParser.parseStaff(json);
}
```

A runnable version is in [`example/notemus_core_example.dart`](example/notemus_core_example.dart).

## Malformed and hostile input

Every import entry point (`MusicXMLParser` text and bytes, `MEIParser`,
`KernParser`, `LilyPondParser`, `MuseScoreParser` text and bytes, `JsonMusicParser`,
`SimpleJsonParser`, `NotationParser`, `GabcParser`)
either returns a result or throws a `FormatException`:

| Thrown | When |
| --- | --- |
| `FormatException` | the document cannot be read (bad XML or JSON, a pitch with no octave, a corrupt `.mxl`, invalid UTF-8, …) |
| `ImportLimitException` (a `FormatException`) | the document exceeds an `ImportLimits` bound |
| `NotationImportError` (a `FormatException`) | the last-resort guard caught an internal error: a bug, please report it with the document |

Nothing else escapes: no `RangeError`, `TypeError`, null-check error,
`StateError` or stack overflow. Import time is bounded per input byte and
allocation is bounded:

| `ImportLimits` field | Default | Why |
| --- | --- | --- |
| `maxInputLength` | 64 Mi code units / bytes | a large orchestral score is a few MiB |
| `maxNestingDepth` | 512 | the importers recurse into tuplets and beams |
| `maxStaves` | 256 per score or per MusicXML part | each staff is a pass over its part |
| `maxArchiveEntries` | 1024 | a `.mxl` holds a handful of files |
| `maxEntryBytes` | 64 MiB inflated | enforced while inflating, so a lying ZIP header is cut off too |
| `maxCompressionRatio` | 200:1 above 1 MiB | MusicXML compresses 6–20:1; a zip bomb ~1000:1 |

The bytes entry points (`decodeBytes`, `scoreFromBytes`,
`parseMusicXMLBytes`) take a `limits:` argument. DTDs are never resolved: an
internal entity (billion laughs) or an external one (`SYSTEM "file:///…"`)
stays unexpanded text, and nothing is fetched.

Values out of any musical range are clamped or dropped with a line in
`warnings`, never passed on: a `0` meter denominator, a `0:2` tuplet, more
than 8 augmentation dots, a `<forward>` gap over 64 whole notes, `NaN` or
`Infinity` anywhere a number is read.

`MidiFileWriter.write` accepts any sequence (negative ticks, empty tracks,
thousands of voices, gaps longer than a delta time) and throws an
`ArgumentError` only for what a Standard MIDI File cannot hold, such as more
than 65535 tracks.

### Fuzzing

The contract is checked by fuzzing, in `test/fuzz/`:

- **mutation** of a seed corpus (truncation, deleted, duplicated or renamed
  tags, swapped attributes, extreme numbers, NaN, deep nesting, invalid
  UTF-8, entity expansion, external entities, hostile ZIP archives);
- **grammar-aware generation** of MusicXML, MEI, JSON and GABC (voices,
  `<backup>`/`<forward>`, tuplets, ties, divisions that change mid-part);
- every result also goes through `MidiMapper` and `MidiFileWriter`.

```sh
dart test                                  # includes the fixed-seed fuzz run
dart test --tags fuzz                      # only the fuzz run and the scaling test
dart run tool/fuzz.dart --minutes 20       # open-ended, random seed
dart run tool/fuzz.dart --seed 42 --target gabc.parse --minutes 5
dart run tool/fuzz.dart --coverage         # coverage-guided (needs --enable-vm-service)
dart run --enable-vm-service tool/fuzz_repro.dart <target> <file>   # replay one input
```

Each crash found becomes a minimized fixture in `test/fuzz/regressions/`, a
focused test in `test/fuzz/importer_hardening_test.dart` and a fix in the
importer.

## Versioning

`notemus_core` and `flutter_notemus` are released together, with the same
version number.

## License

Apache License 2.0. See [LICENSE](LICENSE).
