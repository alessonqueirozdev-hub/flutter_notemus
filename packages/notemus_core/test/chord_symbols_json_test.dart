// JSON chord symbols: the `chordSymbol` element written by JsonMusicExporter
// and read by SimpleJsonParser.chordSymbolFromJson keeps every field of a
// ChordSymbol, and older or hand-written documents still read.

import 'dart:convert';

import 'package:notemus_core/notemus_core.dart';
import 'package:notemus_core/src/parsers/simple_json_parser.dart';
import 'package:test/test.dart';

/// Every field of a chord symbol.
String _sig(ChordSymbol c) {
  final shape = c.chordShape;
  return [
    c.text,
    c.root,
    c.kind.name,
    c.degrees.map((d) => '${d.type.name}:$d').join(','),
    c.bass,
    c.kindText,
    c.isNoChord,
    c.literal,
    c.offset,
    c.placement.name,
    c.visible,
    if (shape != null) ...[
      shape.name,
      shape.frets,
      shape.fingers,
      shape.barres.map(
        (b) => '${b.fret}/${b.firstString}-${b.lastString}/${b.finger}',
      ),
      shape.baseFret,
    ],
  ].join(';');
}

final _symbols = <ChordSymbol>[
  ChordSymbol.parse('Cmaj7'),
  ChordSymbol.parse('Am7', placement: TextPlacement.below),
  ChordSymbol.parse('F#m7b5/E', offset: 0.5),
  ChordSymbol.parse('G7(b9,#11)', visible: false),
  ChordSymbol.parse('C/E'),
  ChordSymbol.noChord(offset: 0.25),
  ChordSymbol.parse('Intro'),
  ChordSymbol.parse('Db7alt'),
  ChordSymbol.parse('Csus4add9'),
  ChordSymbol(
    root: const ChordStep('E', -1),
    kind: ChordKind.other,
    kindText: 'Ma7(no3)',
  ),
  ChordSymbol.parse(
    'F',
    chordShape: ChordShape.parse(
      '133211',
      name: 'F barre',
      fingers: '134211',
      barres: const [
        ChordBarre(fret: 1, firstString: 0, lastString: 5, finger: 1),
      ],
      baseFret: 1,
    ),
  ),
  ChordSymbol.parse('Bb6/9', chordShape: ChordShape.parse('x1x011')),
];

Map<String, dynamic> _roundTripMap(ChordSymbol s) =>
    jsonDecode(jsonEncode(JsonMusicExporter.chordSymbolToJson(s)))
        as Map<String, dynamic>;

void main() {
  test('every field survives a write and a read', () {
    for (final s in _symbols) {
      final back = SimpleJsonParser.chordSymbolFromJson(_roundTripMap(s));
      expect(back, isNotNull, reason: s.text);
      expect(_sig(back!), _sig(s));
    }
  });

  test('the element carries the structure, not only the text', () {
    final map = JsonMusicExporter.chordSymbolToJson(
      ChordSymbol.parse('F#m7b5/E', offset: 0.5),
    );
    expect(map['type'], 'chordSymbol');
    expect(map['text'], 'F#m7b5/E');
    expect(map['root'], {'step': 'F', 'alter': 1});
    expect(map['kind'], 'half-diminished');
    expect(map['bass'], {'step': 'E'});
    expect(map['offset'], 0.5);
    expect(map.containsKey('placement'), isFalse);
    expect(map.containsKey('visible'), isFalse);
    final degrees = JsonMusicExporter.chordSymbolToJson(
      ChordSymbol.parse('G7(b9,#11)'),
    )['degrees'];
    expect(degrees, [
      {'value': 9, 'alter': -1, 'type': 'alter'},
      {'value': 11, 'alter': 1, 'type': 'alter'},
    ]);
    expect(
      JsonMusicExporter.chordSymbolToJson(ChordSymbol.noChord())['noChord'],
      isTrue,
    );
  });

  test('parseSingleElement reads a chordSymbol element', () {
    final e = SimpleJsonParser.parseSingleElement(
      jsonEncode(
        JsonMusicExporter.chordSymbolToJson(ChordSymbol.parse('Ebm(maj7)')),
      ),
    );
    expect(e, isA<ChordSymbol>());
    final symbol = e! as ChordSymbol;
    expect(symbol.kind, ChordKind.majorMinor);
    expect(symbol.root, const ChordStep('E', -1));
  });

  test('older and hand-written documents still read', () {
    ChordSymbol? read(String json) => SimpleJsonParser.chordSymbolFromJson(
      jsonDecode(json) as Map<String, dynamic>,
    );
    // Only the text.
    expect(
      read('{"type": "chordSymbol", "text": "Am7/G"}')!.bass,
      const ChordStep('G'),
    );
    // Only a root: a major triad.
    expect(read('{"root": {"step": "D"}}')!.text, 'D');
    // Unknown fields and malformed ones are ignored.
    final odd = read(
      '{"root": {"step": "A", "alter": "sharp"}, "kind": "minor", '
      '"degrees": [{"value": "nine"}, 3, {"value": 9}], '
      '"bass": {"step": "H"}, "offset": -1, "visible": "no", '
      '"placement": 7, "chordShape": {"frets": "x02210"}, '
      '"future": {"anything": true}}',
    )!;
    expect(odd.root, const ChordStep('A'));
    expect(odd.kind, ChordKind.minor);
    expect(odd.degrees, const [ChordDegree(9)]);
    expect(odd.bass, isNull);
    expect(odd.offset, isNull);
    expect(odd.visible, isTrue);
    expect(odd.placement, TextPlacement.above);
    expect(odd.chordShape, isNull);
    // An unknown kind keeps the root.
    expect(
      read('{"root": {"step": "C"}, "kind": "hyper"}')!.kind,
      ChordKind.major,
    );
    // Nothing to read.
    expect(read('{"type": "chordSymbol"}'), isNull);
  });

  group('in a staff', () {
    Staff staff() {
      final voiced = MultiVoiceMeasure()
        ..addVoice(
          Voice(
            number: 1,
            elements: [
              ChordSymbol.parse('Dm7'),
              Note(
                pitch: const Pitch(step: 'D', octave: 5),
                duration: const Duration(DurationType.whole),
              ),
            ],
          ),
        );
      return Staff(
        measures: [
          Measure()
            ..elements.addAll([
              Clef(),
              TimeSignature(numerator: 4, denominator: 4),
              for (final s in _symbols.take(4)) ...[
                s,
                Note(
                  pitch: const Pitch(step: 'C', octave: 5),
                  duration: const Duration(DurationType.quarter),
                ),
              ],
            ]),
          Measure()
            ..elements.addAll([
              Tuplet(
                actualNotes: 3,
                normalNotes: 2,
                elements: [
                  ChordSymbol.parse('C7'),
                  for (var i = 0; i < 3; i++)
                    Note(
                      pitch: const Pitch(step: 'C', octave: 5),
                      duration: const Duration(DurationType.half),
                    ),
                ],
              ),
            ]),
          voiced,
        ],
      );
    }

    List<Map<String, dynamic>> chordMaps(Object? json) {
      final out = <Map<String, dynamic>>[];
      void walk(Object? node) {
        if (node is Map<String, dynamic>) {
          if (node['type'] == 'chordSymbol') out.add(node);
          node.values.forEach(walk);
        } else if (node is List) {
          node.forEach(walk);
        }
      }

      walk(json);
      return out;
    }

    test('measures, tuplets and voices write their chord symbols', () {
      final json = jsonDecode(JsonMusicExporter.staffToJson(staff()));
      final read = [
        for (final m in chordMaps(json))
          SimpleJsonParser.chordSymbolFromJson(m)!,
      ];
      expect(read.map((s) => s.text), [
        'Cmaj7',
        'Am7',
        'F#m7b5/E',
        'G7(b9,#11)',
        'C7',
        'Dm7',
      ]);
      expect(read.map(_sig).take(4), _symbols.take(4).map(_sig));
    });

    test('JsonMusicParser reads them back in place', () {
      final back = JsonMusicParser.parseStaff(
        JsonMusicExporter.staffToJson(staff()),
      );
      final found = <ChordSymbol>[];
      void walk(Iterable<MusicalElement> elements) {
        for (final e in elements) {
          if (e is ChordSymbol) found.add(e);
          if (e is Tuplet) walk(e.elements);
        }
      }

      for (final m in back.measures) {
        walk(m.allElements);
      }
      expect(found.map(_sig).take(4), _symbols.take(4).map(_sig));
      expect(found.map((s) => s.text).skip(4), ['C7', 'Dm7']);
      final first = back.measures.first.elements;
      expect(first.indexOf(found.first) + 1, lessThan(first.length));
      expect(first[first.indexOf(found.first) + 1], isA<Note>());
    });
  });
}
