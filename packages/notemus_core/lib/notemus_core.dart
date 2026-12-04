// lib/notemus_core.dart
// Public entry point of the pure-Dart core of Notemus.

/// Notemus core: the music model, the importers and exporters, and the MIDI
/// mapping of [flutter_notemus](https://pub.dev/packages/flutter_notemus),
/// with no Flutter dependency.
///
/// It runs anywhere Dart runs: a server, a CLI, `dart test`, a web worker, or
/// a WasmGC module. `package:flutter_notemus` depends on this package and
/// re-exports everything here, so Flutter apps keep importing
/// `package:flutter_notemus/flutter_notemus.dart` and need not import this
/// library as well.
///
/// ```dart
/// import 'package:notemus_core/notemus_core.dart';
///
/// final staff = MusicXMLParser.parseMusicXML(xml);
/// final midi = MidiMapper.fromStaff(staff);
/// final bytes = MidiFileWriter.write(midi);
/// ```
///
/// What it exports is exactly the part of `flutter_notemus`'s public surface
/// that does not draw: no name was added or removed by the move.
library;

// The music model.
export 'core/core.dart';

// MIDI mapping, the MIDI file writer and the playback plan. The method-channel
// backend that talks to the native audio plugins stays in flutter_notemus.
export 'src/midi/chant_midi_mapper.dart';
export 'src/midi/midi_file_writer.dart';
export 'src/midi/midi_mapper.dart';
export 'src/midi/midi_models.dart';
export 'src/midi/midi_native_sequence_bridge.dart';
export 'src/midi/native_audio_contract.dart';
export 'src/playback/playback_plan.dart';

// Importers and exporters.
export 'src/parsers/json_parser.dart';
export 'src/parsers/mei_parser.dart';
export 'src/parsers/musicxml_parser.dart';
export 'src/parsers/notation_format.dart';
export 'src/parsers/notation_parser.dart';
export 'src/rendering/gregorian/gabc_parser.dart' show GabcParser, GabcResult;

// Gregorian chant clefs, needed to read what the GABC parser returns.
export 'src/rendering/gregorian/chant_clef.dart'
    show ChantClef, ChantClefType, ChantClefChange;

// Spelling and staff positions: pure theory, no drawing.
// `LayoutEngine.accidentalDecisions` returns a Map<Note, AccidentalDisplay>, so
// the enum is part of the public surface.
export 'src/rendering/accidental_resolver.dart'
    show AccidentalDisplay, AccidentalResolver;
export 'src/rendering/jianpu/jianpu_pitch_mapper.dart';
export 'src/rendering/staff_position_calculator.dart';

// SMuFL glyph categories (names only; metrics need the Flutter asset loader).
export 'src/smufl/glyph_categories.dart';
