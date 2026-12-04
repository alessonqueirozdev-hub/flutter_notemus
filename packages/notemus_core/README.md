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
| MEI | `MEIParser` (MEI v5 import) |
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

## Versioning

`notemus_core` and `flutter_notemus` are released together, with the same
version number.

## License

Apache License 2.0. See [LICENSE](LICENSE).
