// Reads a MusicXML score and writes it as a standard MIDI file, with no Flutter.
//
// Also the entry point CI compiles with `dart compile wasm`, which proves the
// core runs as a WasmGC module.

// ignore_for_file: avoid_print

import 'package:notemus_core/notemus_core.dart';

const _musicXml = '''
<score-partwise version="4.0">
  <part-list><score-part id="P1"><part-name>Melody</part-name></score-part></part-list>
  <part id="P1">
    <measure number="1">
      <attributes>
        <divisions>1</divisions>
        <time><beats>4</beats><beat-type>4</beat-type></time>
        <clef><sign>G</sign><line>2</line></clef>
      </attributes>
      <note><pitch><step>C</step><octave>4</octave></pitch><duration>1</duration><type>quarter</type></note>
      <note><pitch><step>E</step><octave>4</octave></pitch><duration>1</duration><type>quarter</type></note>
      <note><pitch><step>G</step><octave>4</octave></pitch><duration>2</duration><type>half</type></note>
    </measure>
  </part>
</score-partwise>
''';

void main() {
  final staff = MusicXMLParser.parseMusicXML(_musicXml);
  final notes = staff.measures
      .expand((m) => m.elements)
      .whereType<Note>()
      .map((n) => '${n.pitch.step}${n.pitch.octave}')
      .join(' ');
  print('Notes: $notes');

  final midi = MidiFileWriter.write(MidiMapper.fromStaff(staff));
  print('MIDI file: ${midi.length} bytes');

  print('As JSON: ${JsonMusicParser.staffToJson(staff, pretty: false)}');
}
