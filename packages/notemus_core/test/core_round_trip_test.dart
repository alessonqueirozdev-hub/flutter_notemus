// The core's public surface, exercised on the plain Dart VM: build a score in
// Dart, write it out, read it back, and map it to MIDI. No Flutter binding, no
// assets, no font metrics.

import 'dart:typed_data';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

Staff _scale() => Staff(
  measures: [
    Measure()
      ..add(Clef(clefType: ClefType.treble))
      ..add(KeySignature(1))
      ..add(TimeSignature(numerator: 4, denominator: 4))
      ..add(
        Note(
          pitch: const Pitch(step: 'G', octave: 4),
          duration: const Duration(DurationType.quarter),
        ),
      )
      ..add(
        Note(
          pitch: const Pitch(step: 'A', octave: 4),
          duration: const Duration(DurationType.quarter),
        ),
      )
      ..add(
        Note(
          pitch: const Pitch(step: 'B', octave: 4),
          duration: const Duration(DurationType.quarter),
        ),
      )
      ..add(Rest(duration: const Duration(DurationType.quarter))),
    Measure()..add(
      Chord(
        notes: [
          Note(
            pitch: const Pitch(step: 'G', octave: 4),
            duration: const Duration(DurationType.whole),
          ),
          Note(
            pitch: const Pitch(step: 'B', octave: 4),
            duration: const Duration(DurationType.whole),
          ),
          Note(
            pitch: const Pitch(step: 'D', octave: 5),
            duration: const Duration(DurationType.whole),
          ),
        ],
        duration: const Duration(DurationType.whole),
      ),
    ),
  ],
);

List<String> _pitches(Staff staff) => [
  for (final m in staff.measures)
    for (final e in m.elements)
      if (e is Note)
        '${e.pitch.step}${e.pitch.octave}'
      else if (e is Chord)
        for (final n in e.notes) '${n.pitch.step}${n.pitch.octave}',
];

void main() {
  group('model', () {
    test('pitch arithmetic needs no Flutter', () {
      expect(const Pitch(step: 'C', octave: 4).midiNumber, 60);
      expect(const Pitch(step: 'A', octave: 4).midiNumber, 69);
    });
  });

  group('JSON', () {
    test('round-trips a staff', () {
      final json = JsonMusicParser.staffToJson(_scale());
      expect(NotationParser.detectFormat(json), NotationFormat.json);
      final back = JsonMusicParser.parseStaff(json);
      expect(_pitches(back), _pitches(_scale()));
    });
  });

  group('MusicXML', () {
    test('round-trips a staff', () {
      final xml = MusicXMLParser.staffToMusicXML(_scale());
      expect(NotationParser.detectFormat(xml), NotationFormat.musicXml);
      final back = MusicXMLParser.parseMusicXML(xml);
      expect(_pitches(back), _pitches(_scale()));
    });
  });

  group('MEI', () {
    test('parses a minimal document', () {
      const mei = '''
<mei xmlns="http://www.music-encoding.org/ns/mei" meiversion="5.0">
  <music><body><mdiv><score>
    <scoreDef meter.count="4" meter.unit="4">
      <staffGrp><staffDef n="1" lines="5" clef.shape="G" clef.line="2"/></staffGrp>
    </scoreDef>
    <section><measure n="1"><staff n="1"><layer n="1">
      <note pname="c" oct="4" dur="4"/>
      <note pname="e" oct="4" dur="4"/>
      <note pname="g" oct="4" dur="2"/>
    </layer></staff></measure></section>
  </score></mdiv></body></music>
</mei>''';
      expect(NotationParser.detectFormat(mei), NotationFormat.mei);
      expect(_pitches(MEIParser.parseMEI(mei)), ['C4', 'E4', 'G4']);
    });
  });

  group('GABC', () {
    test('parses chant into neumes', () {
      final result = GabcParser.parse('name: Test;\n%%\n(c4) Ky(f)ri(gh)e(h)');
      expect(result.clef.type, ChantClefType.doClef);
      expect(result.headers['name'], 'Test');
      expect(result.elements.whereType<Neume>(), hasLength(3));
    });
  });

  group('MIDI', () {
    test('maps a staff and writes a standard MIDI file', () {
      final sequence = MidiMapper.fromStaff(_scale());
      final ons = sequence.tracks
          .expand((t) => t.events)
          .where((e) => e.type == MidiEventType.noteOn)
          .map((e) => e.note)
          .toList();
      // G4 A4 B4, then the G major triad.
      expect(ons, [67, 69, 71, 67, 71, 74]);

      final Uint8List bytes = MidiFileWriter.write(sequence);
      expect(String.fromCharCodes(bytes.sublist(0, 4)), 'MThd');
    });
  });
}
