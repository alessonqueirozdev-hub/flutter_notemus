import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('info golden text', () {
    for (final name in ['repeats.musicxml', 'tab.gp', 'tunes.abc']) {
      test(name, () async {
        final r = await notemus(['info', fixture(name)]);
        expect(r.exitCode, 0, reason: '$r');
        expectGolden(r.stdout, 'info_${name.replaceAll('.', '_')}.txt');
      });
    }
  });

  test('info --json golden', () async {
    final r = await notemus(['info', '--json', fixture('repeats.musicxml')]);
    expect(r.exitCode, 0, reason: '$r');
    expectGolden(r.stdout, 'info_repeats_musicxml.json');
  });

  test('info reports parts, staves, transposition and tab tuning', () async {
    final report =
        jsonDecode(
              (await notemus([
                'info',
                '--json',
                fixture('repeats.musicxml'),
              ])).stdout,
            )
            as Map<String, dynamic>;
    expect(report['format'], 'musicXml');
    expect(report['title'], 'Repeat Study');
    expect(report['composer'], 'A. Notemus');
    final parts = report['parts'] as List;
    expect(parts.map((p) => p['name']), ['Clarinet in B-flat', 'Piano']);
    expect((parts[1]['staves'] as List).map((s) => s['clef']), [
      'treble',
      'bass',
    ]);
    expect(parts[0]['staves'][0]['transposition']['semitones'], -2);
    expect(report['counts']['measures'], 6);
    expect(report['duration']['playedMeasures'], 9);
    expect(report['duration']['seconds'], 18.0);

    final tab =
        jsonDecode(
              (await notemus(['info', '--json', fixture('tab.gp')])).stdout,
            )
            as Map<String, dynamic>;
    final staff = tab['parts'][0]['staves'][0];
    expect(staff['tablature']['strings'], ['E4', 'B3', 'G3', 'D3', 'A2', 'E2']);
    expect(staff['tablature']['capo'], 2);
  });

  test('--bpm changes the duration', () async {
    final report =
        jsonDecode(
              (await notemus([
                'info',
                '--json',
                '--bpm',
                '60',
                fixture('repeats.musicxml'),
              ])).stdout,
            )
            as Map<String, dynamic>;
    expect(report['duration']['seconds'], 27.0);
  });

  test('--tune picks an ABC tune and --part a part', () async {
    final tune = await notemus([
      'info',
      '--json',
      '--tune',
      '2',
      fixture('tunes.abc'),
    ]);
    expect(jsonDecode(tune.stdout)['title'], 'Second Tune');
    final part = await notemus([
      'info',
      '--json',
      '--part',
      'piano',
      fixture('repeats.musicxml'),
    ]);
    final parts = jsonDecode(part.stdout)['parts'] as List;
    expect(parts.single['name'], 'Piano');
    final missing = await notemus([
      'info',
      '--part',
      '9',
      fixture('repeats.musicxml'),
    ]);
    expect(missing.exitCode, 64);
    expect(missing.stderr, contains('1 (Clarinet in B-flat), 2 (Piano)'));
  });

  test('--tune on a non-ABC file is a usage error', () async {
    final r = await notemus([
      'info',
      '--tune',
      '1',
      fixture('repeats.musicxml'),
    ]);
    expect(r.exitCode, 64);
  });

  test('reads stdin and detects the format from the content', () async {
    final bytes = File(fixture('repeats.musicxml')).readAsBytesSync();
    final r = await notemus(['info', '-'], stdin: bytes);
    expect(r.exitCode, 0, reason: '$r');
    expect(r.stdout, contains('Format:     musicXml (from the content)'));
    final gp = await notemus([
      'info',
      '-',
    ], stdin: File(fixture('tab.gp')).readAsBytesSync());
    expect(gp.stdout, contains('guitarPro (from the content)'));
  });

  test('--from overrides the extension', () async {
    final dir = tempDir();
    final copy = File('${dir.path}/score.txt')
      ..writeAsBytesSync(File(fixture('tunes.abc')).readAsBytesSync());
    final r = await notemus(['info', '--from', 'abc', copy.path]);
    expect(r.exitCode, 0, reason: '$r');
    expect(r.stdout, contains('abc (from --from)'));
  });

  test('import warnings are listed', () async {
    final r = await notemus(['info', fixture('warns.abc')]);
    expect(r.stdout, contains('Warnings:   1'));
    expect(r.stdout, contains('decoration !foo! is not known'));
  });
}
