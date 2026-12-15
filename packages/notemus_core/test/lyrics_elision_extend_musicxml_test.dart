// MusicXML lyrics: an <elision> (two syllables on one note, "nha‿a") is read
// whole and written back, the melisma lines the renderer draws are written
// as <extend>, and verses keep their number when verse 1 is only an <extend>.
//
// The fixture is real output of a pt-BR syllabifier (Ode to Joy melody,
// "Alegria, alegria, a centelha divinal, filha do Elísio, vem, ó minha
// amada"): bar 16 has the synalepha, bars 6, 8, 13 and 14 have melismas.

import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

List<Note> _notes(Score score) => [
  for (final m in score.staffGroups.first.staves.first.measures)
    ...m.elements.whereType<Note>(),
];

List<Syllable> _lyrics(Score score) => [
  for (final n in _notes(score))
    if (n.syllables?.isNotEmpty ?? false) n.syllables!.first,
];

Note _note(String step, {List<Syllable>? syllables, bool grace = false}) =>
    Note(
      pitch: Pitch(step: step, octave: 4),
      duration: const Duration(DurationType.quarter),
      syllables: syllables,
      isGraceNote: grace,
    );

void main() {
  final fixture = File(
    'test/fixtures/lyrics-elision-extend.musicxml',
  ).readAsStringSync();

  test('an elision is read as one syllable joined by the undertie', () {
    final lyrics = _lyrics(MusicXMLParser.scoreFromMusicXML(fixture));
    final nha = lyrics.firstWhere((s) => s.text.startsWith('nha'));
    expect(nha.text, 'nha${Syllable.elisionMark}a');
    // "mi-nha" ends here and "a-ma-da" begins: hyphen before and after.
    expect(nha.type, SyllableType.middle);
    expect(lyrics.map((s) => s.text).last, 'da');
  });

  test('elision and melismas survive the MusicXML round trip', () {
    final score = MusicXMLParser.scoreFromMusicXML(fixture);
    final xml = MusicXMLParser.scoreToMusicXML(score);
    expect(xml, contains('<elision>${Syllable.elisionMark}</elision>'));
    // Five melismas in the fixture: "a" (bar 6), "nal," (8), "o," (13),
    // "vem," (14) and the tie of "a," (4–5) — the renderer draws all five.
    expect('<extend type="start"/>'.allMatches(xml).length, 5);
    expect('<extend type="stop"/>'.allMatches(xml).length, 5);

    final again = MusicXMLParser.scoreFromMusicXML(xml);
    expect(
      _lyrics(again).map((s) => (s.text, s.type)).toList(),
      _lyrics(score).map((s) => (s.text, s.type)).toList(),
    );
    expect(MusicXMLParser.scoreToMusicXML(again), xml);
  });

  test('the elision keeps each side\'s syllabic', () {
    final staff = Staff()
      ..add(
        Measure()..add(
          _note(
            'C',
            syllables: [
              Syllable(
                text: 'nha${Syllable.elisionMark}a',
                type: SyllableType.middle,
              ),
            ],
          ),
        ),
      );
    final xml = MusicXMLParser.staffToMusicXML(staff);
    final lyric = RegExp(r'<lyric[\s\S]*?</lyric>').firstMatch(xml)![0]!;
    final compact = lyric.replaceAll(RegExp(r'\s+'), '');
    expect(
      compact,
      contains(
        '<syllabic>end</syllabic><text>nha</text>'
        '<elision>${Syllable.elisionMark}</elision>'
        '<syllabic>begin</syllabic><text>a</text>',
      ),
    );
  });

  test('extend: held over notes, ended by a rest, skipped for grace notes', () {
    final held = _note('C', syllables: [const Syllable(text: 'Ah')]);
    final m1 = _note('D');
    final grace = _note('E', grace: true);
    final m2 = _note('F');
    final after = _note('G', syllables: [const Syllable(text: 'lo')]);
    final lone = _note('A');
    final staff = Staff()
      ..add(
        Measure()
          ..add(held)
          ..add(m1)
          ..add(grace)
          ..add(m2),
      )
      ..add(
        Measure()
          ..add(Rest(duration: const Duration(DurationType.quarter)))
          ..add(after)
          ..add(Rest(duration: const Duration(DurationType.quarter)))
          ..add(lone),
      );
    final xml = MusicXMLParser.staffToMusicXML(
      staff,
    ).replaceAll(RegExp(r'\s+'), '');
    // Start on "Ah", stop on the last plain note before the rest; the grace
    // note and the lone note after "lo" + rest get nothing.
    expect('<extendtype="start"/>'.allMatches(xml).length, 1);
    expect('<extendtype="stop"/>'.allMatches(xml).length, 1);
    final stop = xml.indexOf('<extendtype="stop"/>');
    expect(xml.lastIndexOf('<step>F</step>', stop), greaterThan(0));
    expect(
      xml.lastIndexOf('<step>F</step>', stop),
      greaterThan(xml.lastIndexOf('<step>E</step>', stop)),
    );
  });

  test('verse 2 stays verse 2 when verse 1 is only an extend', () {
    const doc = '''<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="4.0">
  <part-list><score-part id="P1"><part-name>V</part-name></score-part></part-list>
  <part id="P1"><measure number="1">
    <attributes><divisions>1</divisions><time><beats>2</beats><beat-type>4</beat-type></time>
      <clef><sign>G</sign><line>2</line></clef></attributes>
    <note><pitch><step>C</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>quarter</type>
      <lyric number="1"><syllabic>single</syllabic><text>Ah</text><extend type="start"/></lyric>
      <lyric number="2"><syllabic>single</syllabic><text>Oh</text></lyric></note>
    <note><pitch><step>D</step><octave>4</octave></pitch><duration>1</duration><voice>1</voice><type>quarter</type>
      <lyric number="1"><extend type="stop"/></lyric>
      <lyric number="2"><syllabic>single</syllabic><text>so</text></lyric></note>
  </measure></part>
</score-partwise>''';
    final notes = _notes(MusicXMLParser.scoreFromMusicXML(doc));
    expect(notes[0].syllables!.map((s) => s.text), ['Ah', 'Oh']);
    expect(notes[1].syllables!.map((s) => s.text), ['', 'so']);
  });
}
