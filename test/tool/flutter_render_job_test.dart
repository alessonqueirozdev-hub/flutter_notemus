// The job behind `notemus render --flutter` (tool/flutter_render), run here
// so the Flutter suite on every platform proves that SVG, vector PDF, raster
// PDF and PNG come out of it. The CLI side (packages/notemus_cli) only starts
// `flutter test` on tool/flutter_render/render_test.dart and reads back what
// this job wrote.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/flutter_render/render_job.dart';

const String _musicXml = '''<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="4.0">
  <work><work-title>Render Job</work-title></work>
  <part-list><score-part id="P1"><part-name>Flute</part-name></score-part></part-list>
  <part id="P1">
    <measure number="1">
      <attributes><divisions>1</divisions><key><fifths>1</fifths></key>
        <time><beats>4</beats><beat-type>4</beat-type></time>
        <clef><sign>G</sign><line>2</line></clef></attributes>
      <note><pitch><step>G</step><octave>4</octave></pitch><duration>1</duration><type>quarter</type></note>
      <note><pitch><step>A</step><octave>4</octave></pitch><duration>1</duration><type>quarter</type></note>
      <note><pitch><step>B</step><octave>4</octave></pitch><duration>2</duration><type>half</type></note>
    </measure>
    <measure number="2">
      <note><pitch><step>D</step><octave>5</octave></pitch><duration>4</duration><type>whole</type></note>
    </measure>
  </part>
</score-partwise>
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late String input;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('notemus_render_job_');
    input = '${dir.path}${Platform.pathSeparator}score.musicxml';
    File(input).writeAsStringSync(_musicXml);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  String out(String name) => '${dir.path}${Platform.pathSeparator}$name';

  Future<(List<String>, List<String>)> run(
    String kind, {
    bool vector = true,
    List<int>? pages,
  }) async {
    final warnings = <String>[];
    final files = await runRenderJob(
      RenderJob(
        input: input,
        format: 'musicXml',
        output: out('score.$kind'),
        kind: kind,
        vector: vector,
        pages: pages,
      ),
      warnings,
    );
    return (files, warnings);
  }

  test('svg: one SVG page with the notes as vector glyphs', () async {
    final (files, warnings) = await run('svg');
    expect(files, [out('score.svg')]);
    final svg = File(files.single).readAsStringSync();
    expect(svg, startsWith('<?xml'));
    expect(svg, contains('<svg'));
    // A4 in points.
    expect(svg, contains('595.276'));
    expect(svg, isNot(contains('<image')));
    expect(warnings, contains(contains('No text font')));
  });

  test('pdf: vector by default, raster on request', () async {
    final (vectorFiles, _) = await run('pdf');
    final vector = File(vectorFiles.single).readAsBytesSync();
    expect(latin1.decode(vector.sublist(0, 5)), '%PDF-');

    final (rasterFiles, _) = await run('pdf', vector: false);
    final raster = File(rasterFiles.single).readAsBytesSync();
    expect(latin1.decode(raster.sublist(0, 5)), '%PDF-');
    // A raster page embeds an image XObject; the vector page draws paths.
    expect(latin1.decode(raster), contains('/Image'));
    expect(latin1.decode(vector), isNot(contains('/Subtype /Image')));
  });

  test('png: a PNG per page', () async {
    final (files, _) = await run('png');
    final png = File(files.single).readAsBytesSync();
    expect(png.sublist(1, 4), 'PNG'.codeUnits);
  });

  test('a page that does not exist writes nothing and says so', () async {
    final (files, warnings) = await run('svg', pages: [9]);
    expect(files, isEmpty);
    expect(warnings, contains(contains('No page to render')));
  });

  test('page paths and paper names', () {
    expect(renderPagePath('/a/b/score.svg', 2), '/a/b/score-2.svg');
    expect(renderPagePath('noext', 3), 'noext-3');
    expect(renderPaper('Letter').name, 'Letter');
    expect(renderPaper(null).name, 'A4');
  });
}
