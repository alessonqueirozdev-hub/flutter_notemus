// Writes two samples of the playground from the sources in tool/sources/,
// both written for this repository and released under CC0-1.0:
//
// - assets/samples/greensleeves.mei, the lead sheet. Its source is ABC, whose
//   chord symbols the importer reads as `HarmonicLabel`s, which the engraver
//   does not draw yet; they are rewritten here as chord texts
//   (`MusicText` of `TextType.chord`), which it draws, and saved as MEI,
//   which keeps them.
// - assets/samples/ode_to_joy.musicxml, from a hand-written MEI file, so the
//   gallery opens a MusicXML file too.
//
// Run from packages/notemus_core (it needs only the pure-Dart core):
//
//   cd packages/notemus_core
//   dart run ../../example/tool/make_converted_samples.dart
//
// notemus_core arrives through flutter_notemus; this script runs from the
// core package, which depends on nothing else.
// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:notemus_core/notemus_core.dart';

const _tool = '../../example/tool/sources';
const _out = '../../example/assets/samples';

void main() {
  final abc = File('$_tool/greensleeves.abc').readAsBytesSync();
  final leadSheet = NotationConverter.read(abc, NotationFileFormat.abc);
  var chords = 0;
  for (final staff in leadSheet.allStaves) {
    for (final measure in staff.measures) {
      final elements = measure.elements;
      for (var i = 0; i < elements.length; i++) {
        final element = elements[i];
        if (element is HarmonicLabel && element.symbol != null) {
          elements[i] = MusicText(
            text: element.symbol!,
            type: TextType.chord,
            placement: TextPlacement.above,
          );
          chords++;
        }
      }
    }
  }
  _write(
      'greensleeves.mei',
      NotationConverter.write(
        leadSheet,
        NotationFileFormat.mei,
      ));
  stdout.writeln('  $chords chord symbols');

  final mei = File('$_tool/ode_to_joy.mei').readAsBytesSync();
  _write(
      'ode_to_joy.musicxml',
      NotationConverter.convert(
        mei,
        NotationFileFormat.mei,
        NotationFileFormat.musicXml,
      ));
}

void _write(String name, List<int> bytes) {
  File('$_out/$name').writeAsBytesSync(bytes);
  stdout.writeln('wrote $name (${bytes.length} bytes)');
}
