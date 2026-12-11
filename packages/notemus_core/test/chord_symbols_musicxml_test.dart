// MusicXML <harmony>: chord symbols are read into ChordSymbol and written
// back, with their degrees, bass, frame (chord diagram) and offset.

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

const _doc = '''<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="4.0">
  <part-list><score-part id="P1"><part-name>Lead</part-name></score-part></part-list>
  <part id="P1">
    <measure number="1">
      <attributes><divisions>2</divisions><time><beats>4</beats><beat-type>4</beat-type></time>
        <clef><sign>G</sign><line>2</line></clef></attributes>
      <harmony>
        <root><root-step>B</root-step><root-alter>-1</root-alter></root>
        <kind text="maj7">major-seventh</kind>
        <bass><bass-step>D</bass-step></bass>
        <frame><frame-strings>6</frame-strings><frame-frets>4</frame-frets><first-fret>5</first-fret>
          <frame-note><string>5</string><fret>5</fret></frame-note>
          <frame-note><string>4</string><fret>7</fret></frame-note>
          <frame-note><string>3</string><fret>7</fret></frame-note>
          <frame-note><string>2</string><fret>6</fret></frame-note>
        </frame>
      </harmony>
      <note><pitch><step>D</step><octave>5</octave></pitch><duration>4</duration><type>half</type></note>
      <harmony>
        <root><root-step>G</root-step></root>
        <kind>dominant</kind>
        <degree><degree-value>9</degree-value><degree-alter>-1</degree-alter><degree-type>alter</degree-type></degree>
        <degree><degree-value>13</degree-value><degree-alter>1</degree-alter><degree-type>alter</degree-type></degree>
      </harmony>
      <note><pitch><step>B</step><octave>4</octave></pitch><duration>4</duration><type>half</type></note>
    </measure>
    <measure number="2">
      <harmony><root><root-step>F</root-step><root-alter>1</root-alter></root><kind text="m7b5">half-diminished</kind></harmony>
      <note><pitch><step>A</step><octave>4</octave></pitch><duration>8</duration><type>whole</type></note>
      <harmony><root><root-step>C</root-step></root><kind text="N.C.">none</kind><offset>-4</offset></harmony>
    </measure>
    <measure number="3">
      <harmony><root><root-step>C</root-step></root><kind text="7sus4">suspended-fourth</kind>
        <degree><degree-value>7</degree-value><degree-alter>-1</degree-alter><degree-type>add</degree-type></degree></harmony>
      <note><pitch><step>G</step><octave>4</octave></pitch><duration>8</duration><type>whole</type></note>
    </measure>
  </part>
</score-partwise>''';

List<ChordSymbol> _symbols(Score score) => [
  for (final staff in score.allStaves)
    for (final m in staff.measures)
      for (final e in m.allElements)
        if (e is ChordSymbol) e,
];

void main() {
  test('reads <harmony>', () {
    final score = MusicXMLParser.scoreFromMusicXML(_doc);
    final s = _symbols(score);
    expect(s.map((c) => c.text), [
      'Bbmaj7/D',
      'G7(b9,#13)',
      'F#m7b5',
      'N.C.',
      'C7sus4',
    ]);
    expect(s[0].chordShape!.frets, [null, 5, 7, 7, 6, null]);
    expect(s[0].chordShape!.baseFret, 5);
    expect(s[0].kindText, isNull, reason: '"maj7" is a spelling of the kind');
    // At the note: no offset. Half way through the whole note: 0.5.
    expect(s[0].offset, isNull);
    expect(s[1].offset, isNull);
    expect(s[3].isNoChord, isTrue);
    expect(s[3].offset, closeTo(0.5, 1e-9));
    // The symbol stands before the note it is over.
    final bar1 = score.allStaves.first.measures.first.elements;
    final i = bar1.indexOf(s[1]);
    expect((bar1[i + 1] as Note).pitch.step, 'B');
  });

  test('round-trips through the exporter', () {
    final score = MusicXMLParser.scoreFromMusicXML(_doc);
    final xml = MusicXMLParser.scoreToMusicXML(score);
    expect(xml, contains('<harmony'));
    final again = _symbols(MusicXMLParser.scoreFromMusicXML(xml));
    final before = _symbols(score);
    expect(again.length, before.length);
    for (var i = 0; i < before.length; i++) {
      expect(again[i].text, before[i].text);
      expect(again[i].root, before[i].root);
      expect(again[i].kind, before[i].kind);
      expect(again[i].degrees, before[i].degrees);
      expect(again[i].bass, before[i].bass);
      expect(again[i].isNoChord, before[i].isNoChord);
      expect(again[i].offset, before[i].offset);
      expect(again[i].chordShape, before[i].chordShape);
    }
  });

  test('a literal in the chord line survives', () {
    final staff = Staff()
      ..add(
        Measure()
          ..elements.addAll([
            TimeSignature(numerator: 4, denominator: 4),
            ChordSymbol.parse('Intro'),
            Note(
              pitch: const Pitch(step: 'C', octave: 5),
              duration: const Duration(DurationType.whole),
            ),
          ]),
      );
    final xml = MusicXMLParser.scoreToMusicXML(Score.singleStaff(staff));
    final again = _symbols(MusicXMLParser.scoreFromMusicXML(xml));
    expect(again.single.isLiteral, isTrue);
    expect(again.single.text, 'Intro');
  });
}
