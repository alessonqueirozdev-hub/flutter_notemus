// MuseScore chord symbols: a <Harmony> is read as a ChordSymbol from its
// root and bass pitch classes and its name text; one placed inside a note
// with a <location> keeps its place as an offset; the export writes the
// structure back and a round trip keeps it.

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

String _harmony({int? root, String? name, int? base, String extra = ''}) =>
    '''
          <Harmony>$extra
            <harmonyInfo>
              ${root == null ? '' : '<root>$root</root>'}
              ${name == null ? '' : '<name>$name</name>'}
              ${base == null ? '' : '<base>$base</base>'}
              </harmonyInfo>
            </Harmony>''';

String _chord(String duration, int pitch, int tpc) =>
    '''
          <Chord>
            <durationType>$duration</durationType>
            <Note>
              <pitch>$pitch</pitch>
              <tpc>$tpc</tpc>
              </Note>
            </Chord>''';

/// Hand-written in the MuseScore 4 layout. Tonal pitch classes: C 14,
/// G 15, A 17, E 18, F# 20, B-flat 12.
final _document =
    '''
<?xml version="1.0" encoding="UTF-8"?>
<museScore version="4.60">
  <Score>
    <Division>480</Division>
    <Part id="1">
      <Staff id="1">
        <StaffType group="pitched">
          <name>stdNormal</name>
          </StaffType>
        </Staff>
      <trackName>Guitar</trackName>
      <Instrument id="guitar">
        <longName>Guitar</longName>
        </Instrument>
      </Part>
    <Staff id="1">
      <Measure>
        <voice>
          <TimeSig>
            <sigN>4</sigN>
            <sigD>4</sigD>
            </TimeSig>
${_harmony(root: 14, name: 'Maj7')}
${_chord('quarter', 72, 14)}
${_harmony(root: 17, name: 'm7')}
${_chord('quarter', 69, 17)}
${_harmony(root: 20, name: 'm7b5', base: 18)}
${_chord('quarter', 66, 20)}
${_harmony(root: 15, name: '7(b9,#11)')}
${_chord('quarter', 67, 15)}
          </voice>
        </Measure>
      <Measure>
        <voice>
${_harmony(root: 14, base: 18)}
${_chord('half', 64, 18)}
          <location>
            <fractions>-1/4</fractions>
            </location>
${_harmony(root: 15, name: '7')}
          <location>
            <fractions>1/4</fractions>
            </location>
${_harmony(name: 'N.C.')}
          <Rest>
            <durationType>half</durationType>
            </Rest>
          </voice>
        </Measure>
      <Measure>
        <voice>
${_harmony(root: 12, name: 'b5', extra: '\n            <visible>0</visible>\n            <placement>below</placement>')}
${_chord('half', 70, 12)}
${_harmony(name: 'Intro')}
${_chord('half', 70, 12)}
          </voice>
        </Measure>
      </Staff>
    </Score>
  </museScore>
''';

List<ChordSymbol> _symbols(Score score) => [
  for (final staff in score.allStaves)
    for (final m in staff.measures)
      for (final e in m.allElements)
        if (e is ChordSymbol) e,
];

/// What MuseScore carries of a chord symbol.
String _sig(ChordSymbol c) => [
  c.root,
  c.kind.name,
  c.degrees.join(','),
  c.bass,
  c.isNoChord,
  c.literal,
  c.offset,
  c.placement.name,
  c.visible,
].join(';');

void main() {
  late Score score;
  final warnings = <String>[];
  setUpAll(
    () => score = MuseScoreParser.scoreFromMscx(_document, warnings: warnings),
  );

  test('reads without warnings', () => expect(warnings, isEmpty));

  test('Harmony becomes a ChordSymbol from root, name and base', () {
    final s = _symbols(score);
    expect(s.map((c) => c.text), [
      'Cmaj7',
      'Am7',
      'F#m7b5/E',
      'G7(b9,#11)',
      'C/E',
      'G7',
      'N.C.',
      'Bbb5',
      'Intro',
    ]);
    expect(s[0].root, const ChordStep('C'));
    expect(s[0].kind, ChordKind.majorSeventh);
    expect(s[1].root, const ChordStep('A'));
    expect(s[1].kind, ChordKind.minorSeventh);
    expect(s[2].root, const ChordStep('F', 1));
    expect(s[2].kind, ChordKind.halfDiminished);
    expect(s[2].bass, const ChordStep('E'));
    expect(s[3].degrees, const [ChordDegree(9, -1), ChordDegree(11, 1)]);
    expect(s[4].kind, ChordKind.major);
    expect(s[4].bass, const ChordStep('E'));
    expect(s[6].isNoChord, isTrue);
    // A name starting with an accidental alters the chord, not the root.
    expect(s[7].root, const ChordStep('B', -1));
    expect(s[7].kind, ChordKind.major);
    expect(s[7].degrees, const [ChordDegree(5, -1)]);
    expect(s[7].visible, isFalse);
    expect(s[7].placement, TextPlacement.below);
    expect(s[8].isLiteral, isTrue);
  });

  test('a Harmony inside a note is attached to it with an offset', () {
    final bar = score.allStaves.single.measures[1];
    final order = [
      for (final e in bar.elements)
        if (e is ChordSymbol)
          '${e.text}@${e.offset}'
        else if (e is Note)
          'note'
        else if (e is Rest)
          'rest',
    ];
    expect(order, ['C/E@null', 'G7@0.25', 'note', 'N.C.@null', 'rest']);
  });

  test('export writes harmonyInfo from the structure', () {
    final exportWarnings = <String>[];
    final mscx = MuseScoreExporter.scoreToMscx(score, warnings: exportWarnings);
    expect(mscx, contains('<root>20</root>'));
    expect(mscx, contains('<name>m7b5</name>'));
    expect(mscx, contains('<base>18</base>'));
    expect(mscx, contains('<name>N.C.</name>'));
    expect(mscx, contains('<fractions>-1/4</fractions>'));
  });

  test('round trip keeps root, kind, degrees, bass and offset', () {
    final back = MuseScoreParser.scoreFromMscx(
      MuseScoreExporter.scoreToMscx(score),
    );
    expect(
      _symbols(back).map(_sig).toList(),
      _symbols(score).map(_sig).toList(),
    );
  });

  test('a hand-built model comes back, offsets included', () {
    Note n(DurationType t) => Note(
      pitch: const Pitch(step: 'C', octave: 5),
      duration: Duration(t),
    );
    final staff = Staff(
      measures: [
        Measure()
          ..elements.addAll([
            Clef(),
            TimeSignature(numerator: 4, denominator: 4),
            ChordSymbol(root: const ChordStep('D'), kind: ChordKind.minor11th),
            ChordSymbol.parse('G13', offset: 0.75),
            ChordSymbol.parse('Db7alt', offset: 0.5),
            n(DurationType.whole),
          ]),
        Measure()
          ..elements.addAll([
            ChordSymbol.parse('C6/9'),
            n(DurationType.half),
            ChordSymbol.parse('Ebm(maj7)/Bb'),
            ChordSymbol.noChord(offset: 0.75),
            n(DurationType.half),
          ]),
      ],
    );
    final first = _symbols(Score.singleStaff(staff));
    final back = _symbols(
      MuseScoreParser.scoreFromMscx(
        MuseScoreExporter.scoreToMscx(Score.singleStaff(staff)),
      ),
    );
    // The importer lists symbols inside a note by their place in the bar.
    expect(back.map((c) => c.text), [
      'Dm11',
      'Db7alt',
      'G13',
      'C6/9',
      'Ebm(maj7)/Bb',
      'N.C.',
    ]);
    String key(ChordSymbol c) => '${c.text}|${_sig(c)}|${c.kindText}';
    expect(back.map(key).toSet(), first.map(key).toSet());
  });

  test('plain chord text is still written as a Harmony', () {
    final staff = Staff(
      measures: [
        Measure()
          ..elements.addAll([
            MusicText(text: 'Dm7', type: TextType.chord),
            Note(
              pitch: const Pitch(step: 'D', octave: 5),
              duration: const Duration(DurationType.whole),
            ),
          ]),
      ],
    );
    final mscx = MuseScoreExporter.scoreToMscx(Score.singleStaff(staff));
    expect(mscx, contains('<Harmony>'));
    final back = _symbols(MuseScoreParser.scoreFromMscx(mscx)).single;
    expect(back.kind, ChordKind.minorSeventh);
  });
}
