# Changelog

All notable changes to notemus_core are documented in this file.

The format is based on Keep a Changelog and this project follows Semantic Versioning.

## [3.0.0] - Unreleased

First release as a package of its own. The code is the Flutter-free part of
[flutter_notemus](https://pub.dev/packages/flutter_notemus) 3.0.0, moved
without behavioural changes:

- the music model (`Staff`, `Measure`, `Note`, `Chord`, `Pitch`, …);
- the MusicXML, MEI, JSON and GABC importers and exporters;
- the MIDI mapping, the MIDI file writer and the playback plan;
- the accidental resolver, staff position calculator and jianpu pitch mapper.

`flutter_notemus` re-exports all of it, so apps that import
`package:flutter_notemus/flutter_notemus.dart` see the same names as before.

The one change in code: `BoundingBox`, `PointF2D` and `SizeF2D` no longer
convert to and from Flutter's `Rect`, `Offset` and `Size` themselves. Those
conversions are extensions in `flutter_notemus`.
