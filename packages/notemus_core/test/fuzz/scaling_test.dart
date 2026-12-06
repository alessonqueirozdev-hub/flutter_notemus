// Bounded time per input byte: every importer must scale linearly.
//
// Each case imports a document of n units and one of 8n units. Linear code
// takes about 8 times as long; the quadratic paths fixed by this suite took 64
// times as long (`Measure.add` re-summing the bar on every note, the GABC
// regular expressions backtracking over a long run). The bound, 24, leaves
// room for timer noise and garbage collection without letting a quadratic
// path through. Timing tests are machine-sensitive, so this runs with the fuzz
// tag (Ubuntu CI only).
@Tags(<String>['fuzz'])
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:notemus_core/notemus_core.dart' hide Duration;
import 'package:notemus_core/src/parsers/simple_json_parser.dart';
import 'package:test/test.dart';

import 'src/mutators.dart' show buildMxl;

/// Best of three, in microseconds.
int timeOf(void Function() body) {
  var best = 1 << 62;
  for (var i = 0; i < 3; i++) {
    final watch = Stopwatch()..start();
    body();
    if (watch.elapsedMicroseconds < best) best = watch.elapsedMicroseconds;
  }
  return best;
}

void expectLinear(String name, int units, void Function(int units) run) {
  run(units); // warm up the JIT
  final small = timeOf(() => run(units));
  final large = timeOf(() => run(units * 8));
  final ratio = large / (small < 1000 ? 1000 : small);
  printOnFailure('$name: ${small}us for $units units, ${large}us for 8x');
  expect(ratio, lessThan(24), reason: '$name grows faster than linearly');
}

String musicXml(int notes, {bool oneMeasure = true}) {
  const note =
      '<note><pitch><step>C</step><octave>4</octave></pitch>'
      '<duration>1</duration><voice>1</voice><type>eighth</type></note>';
  final body = oneMeasure
      ? '<measure number="1"><attributes><divisions>2</divisions>'
            '<time><beats>4</beats><beat-type>4</beat-type></time></attributes>'
            '${note * notes}</measure>'
      : List<String>.generate(
          notes,
          (i) =>
              '<measure number="${i + 1}">${i == 0 ? '<attributes><divisions>2</divisions></attributes>' : ''}$note</measure>',
        ).join();
  return '<score-partwise version="4.0"><part-list><score-part id="P1">'
      '<part-name>P</part-name></score-part></part-list><part id="P1">'
      '$body</part></score-partwise>';
}

String mei(int notes) =>
    '<mei xmlns="http://www.music-encoding.org/ns/mei"><music><body><mdiv>'
    '<score><scoreDef><staffGrp><staffDef n="1" lines="5" clef.shape="G" '
    'clef.line="2" meter.count="4" meter.unit="4"/></staffGrp></scoreDef>'
    '<section><measure n="1"><staff n="1"><layer n="1">'
    '${'<note pname="c" oct="4" dur="8"/>' * notes}'
    '</layer></staff></measure></section></score></mdiv></body></music></mei>';

String json(int notes) => jsonEncode(<String, Object>{
  'measures': <Object>[
    <String, Object>{
      'elements': <Object>[
        <String, Object>{
          'type': 'timeSignature',
          'numerator': 4,
          'denominator': 4,
        },
        for (var i = 0; i < notes; i++)
          <String, Object>{
            'type': 'note',
            'pitch': <String, Object>{'step': 'C', 'octave': 4},
            'duration': <String, Object>{'type': 'eighth'},
          },
      ],
    },
  ],
});

void main() {
  test('MusicXML: one bar of n notes', () {
    expectLinear('MusicXML bar', 1500, (n) {
      MusicXMLParser.parseMusicXML(musicXml(n));
    });
  });

  test('MusicXML: n bars, whole score', () {
    expectLinear('MusicXML score', 1000, (n) {
      MusicXMLParser.scoreFromMusicXML(musicXml(n, oneMeasure: false));
    });
  });

  test('.mxl: n notes compressed', () {
    final cache = <int, Uint8List>{};
    expectLinear('mxl', 1500, (n) {
      MusicXMLParser.scoreFromBytes(
        cache.putIfAbsent(n, () => buildMxl(musicXml(n))),
      );
    });
  });

  test('MEI: one layer of n notes', () {
    expectLinear('MEI', 1500, (n) => MEIParser.scoreFromMei(mei(n)));
  });

  test('JSON: one bar of n notes', () {
    expectLinear('JSON', 1500, (n) => JsonMusicParser.parseStaff(json(n)));
  });

  test('simple JSON: n notes', () {
    expectLinear('simple JSON', 2000, (n) {
      SimpleJsonParser.parseSimpleNotes(
        jsonEncode(<Object>[
          for (var i = 0; i < n; i++)
            <String, String>{'note': 'C4', 'duration': 'eighth'},
        ]),
      );
    });
  });

  test('GABC: n syllables', () {
    expectLinear('GABC syllables', 2000, (n) {
      GabcParser.parse('(c4) ${'ky(fgf) ri(g) ' * n}(::)');
    });
  });

  test('GABC: one run of n characters with no closing parenthesis', () {
    expectLinear(
      'GABC run',
      4000,
      (n) => GabcParser.parse('(c4) x(${'g' * n}'),
    );
  });

  test('Humdrum: one bar of n triplet notes with lyrics, both ways', () {
    String kern(int n) =>
        '**kern\t**dynam\t**text\n*M4/4\t*\t*\n=1-\t=1-\t=1-\n'
        '${'12cL\tp\tla-\n12d\t<\t-la\n12eJ\t[\tla\n' * (n ~/ 3)}'
        '==\t==\t==\n*-\t*-\t*-\n';
    expectLinear('Humdrum bar', 1500, (n) {
      KernExporter.scoreToKern(KernParser.scoreFromKern(kern(n)));
    });
  });

  test('Humdrum: n bars with a spine split and join in each', () {
    String kern(int n) =>
        '**kern\t**kern\n*clefF4\t*clefG2\n'
        '${'=\t=\n*\t*^\n4C\t4c\t4e\n4D\t4d\t4f\n*\t*v\t*v\n' * n}'
        '==\t==\n*-\t*-\n';
    expectLinear('Humdrum manipulators', 600, (n) {
      KernExporter.scoreToKern(KernParser.scoreFromKern(kern(n)));
    });
  });

  test('MIDI: mapping and writing n notes', () {
    expectLinear('MIDI', 1500, (n) {
      final staff = MusicXMLParser.parseMusicXML(
        musicXml(n, oneMeasure: false),
      );
      MidiFileWriter.write(MidiMapper.fromStaff(staff));
    });
  });
}
