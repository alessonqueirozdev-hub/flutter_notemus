import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

const _musicXml = '''<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="4.0">
  <work><work-title>Winterreise</work-title></work>
  <movement-title>Gute Nacht</movement-title>
  <identification>
    <creator type="composer">Franz Schubert</creator>
    <creator type="poet">Wilhelm Müller</creator>
    <rights>Public domain</rights>
  </identification>
  <part-list><score-part id="P1"><part-name>Voice</part-name></score-part></part-list>
  <part id="P1">
    <measure number="1">
      <attributes><divisions>1</divisions><time><beats>4</beats><beat-type>4</beat-type></time>
        <clef><sign>G</sign><line>2</line></clef></attributes>
      <note><pitch><step>C</step><octave>4</octave></pitch><duration>4</duration><type>whole</type></note>
    </measure>
    <measure number="2">
      <print new-system="yes"/>
      <note><pitch><step>D</step><octave>4</octave></pitch><duration>4</duration><type>whole</type></note>
    </measure>
    <measure number="3">
      <print new-page="yes"/>
      <note><pitch><step>E</step><octave>4</octave></pitch><duration>4</duration><type>whole</type></note>
    </measure>
  </part>
</score-partwise>
''';

const _credits = '''<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="4.0">
  <credit page="1"><credit-type>title</credit-type><credit-words>From Credits</credit-words></credit>
  <credit page="1"><credit-type>lyricist</credit-type><credit-words>A Poet</credit-words></credit>
  <part-list><score-part id="P1"><part-name>V</part-name></score-part></part-list>
  <part id="P1"><measure number="1"><attributes><divisions>1</divisions></attributes>
    <note><rest/><duration>4</duration></note></measure></part>
</score-partwise>
''';

const _mei = '''<?xml version="1.0" encoding="UTF-8"?>
<mei xmlns="http://www.music-encoding.org/ns/mei" meiversion="5.0">
  <music><body><mdiv><score>
    <scoreDef meter.count="4" meter.unit="4"><staffGrp>
      <staffDef n="1" lines="5" clef.shape="G" clef.line="2"/>
    </staffGrp></scoreDef>
    <section>
      <measure n="1"><staff n="1"><layer n="1"><note pname="c" oct="4" dur="1"/></layer></staff></measure>
      <sb/>
      <measure n="2"><staff n="1"><layer n="1"><note pname="d" oct="4" dur="1"/></layer></staff></measure>
      <pb/>
      <measure n="3"><staff n="1"><layer n="1"><note pname="e" oct="4" dur="1"/></layer></staff></measure>
    </section>
  </score></mdiv></body></music>
</mei>
''';

void main() {
  group('MusicXML', () {
    test('reads the title, movement, composer, poet and rights', () {
      final score = MusicXMLParser.scoreFromMusicXML(_musicXml);
      expect(score.title, 'Winterreise');
      expect(score.subtitle, 'Gute Nacht');
      expect(score.composer, 'Franz Schubert');
      expect(score.lyricist, 'Wilhelm Müller');
      expect(score.copyright, 'Public domain');
    });

    test('falls back to <credit> texts', () {
      final score = MusicXMLParser.scoreFromMusicXML(_credits);
      expect(score.title, 'From Credits');
      expect(score.lyricist, 'A Poet');
    });

    test('reads <print new-system> and <print new-page>', () {
      final staff = MusicXMLParser.scoreFromMusicXML(
        _musicXml,
      ).allStaves.single;
      expect(
        [for (final m in staff.measures) m.breakBefore],
        [MeasureBreak.none, MeasureBreak.system, MeasureBreak.page],
      );
    });

    test('writes the breaks and credits back', () {
      final score = MusicXMLParser.scoreFromMusicXML(_musicXml);
      final again = MusicXMLParser.scoreFromMusicXML(
        MusicXMLParser.scoreToMusicXML(score),
      );
      expect(again.title, score.title);
      expect(again.subtitle, score.subtitle);
      expect(again.composer, score.composer);
      expect(again.lyricist, score.lyricist);
      expect(again.copyright, score.copyright);
      expect(
        [for (final m in again.allStaves.single.measures) m.breakBefore],
        [MeasureBreak.none, MeasureBreak.system, MeasureBreak.page],
      );
    });
  });

  test('MEI export writes <sb/>, <pb/> and the lyricist back', () {
    final score = MusicXMLParser.scoreFromMusicXML(_musicXml);
    final mei = MeiExporter.scoreToMei(score);
    expect(mei, contains('<sb/>'));
    expect(mei, contains('<pb/>'));
    final again = MEIParser.scoreFromMei(mei);
    expect(again.lyricist, 'Wilhelm Müller');
    expect(
      [for (final m in again.allStaves.single.measures) m.breakBefore],
      [MeasureBreak.none, MeasureBreak.system, MeasureBreak.page],
    );
  });

  test('MEI <sb/> and <pb/> become breaks', () {
    final staff = MEIParser.parseMEI(_mei);
    expect(
      [for (final m in staff.measures) m.breakBefore],
      [MeasureBreak.none, MeasureBreak.system, MeasureBreak.page],
    );
  });
}
