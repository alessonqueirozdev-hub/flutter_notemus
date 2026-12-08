import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('timeline text golden', () async {
    final r = await notemus(['timeline', fixture('repeats.musicxml')]);
    expect(r.exitCode, 0, reason: '$r');
    expectGolden(r.stdout, 'timeline_repeats_musicxml.txt');
  });

  test('timeline --csv golden', () async {
    final r = await notemus(['timeline', '--csv', fixture('repeats.musicxml')]);
    expect(r.exitCode, 0, reason: '$r');
    expectGolden(r.stdout, 'timeline_repeats_musicxml.csv');
  });

  test('timeline --json golden (ABC tune 1, repeat unfolded)', () async {
    final r = await notemus(['timeline', '--json', fixture('tunes.abc')]);
    expect(r.exitCode, 0, reason: '$r');
    expectGolden(r.stdout, 'timeline_tunes_abc.json');
  });

  test('bars play through repeats, endings, segno and Fine', () async {
    final r = await notemus([
      'timeline',
      '--json',
      fixture('repeats.musicxml'),
    ]);
    final events = (jsonDecode(r.stdout)['events'] as List).cast<Map>();
    final bars = <String>[];
    for (final e in events.where((e) => e['staff'] == 1)) {
      final bar = '${e['measure']}/${e['pass']}';
      if (bars.isEmpty || bars.last != bar) bars.add(bar);
    }
    expect(bars, [
      '1/1',
      '2/1',
      '1/2',
      '3/2',
      '4/1',
      '5/1',
      '6/1',
      '4/1',
      '5/1',
    ]);
  });

  test('clarinet notes sound a major second lower', () async {
    final r = await notemus([
      'timeline',
      '--json',
      fixture('repeats.musicxml'),
    ]);
    final first = (jsonDecode(r.stdout)['events'] as List)
        .cast<Map>()
        .firstWhere((e) => e['staff'] == 1);
    // Written D5, sounding C5.
    expect(first['pitch'], 'C5');
    expect(first['midi'], 72);
  });

  test('--bpm sets a constant tempo', () async {
    final r = await notemus([
      'timeline',
      '--json',
      '--bpm',
      '60',
      fixture('repeats.musicxml'),
    ]);
    final json = jsonDecode(r.stdout) as Map;
    expect(json['seconds'], 27.0);
    final events = (json['events'] as List).cast<Map>();
    expect(events[4]['time'], 1.0);
  });

  test('--json and --csv together are a usage error', () async {
    final r = await notemus([
      'timeline',
      '--json',
      '--csv',
      fixture('tunes.abc'),
    ]);
    expect(r.exitCode, 64);
  });

  test('-o writes to a file', () async {
    final dir = tempDir();
    final out = '${dir.path}/events.csv';
    final r = await notemus([
      'timeline',
      '--csv',
      '-o',
      out,
      fixture('tunes.abc'),
    ]);
    expect(r.exitCode, 0, reason: '$r');
    expect(r.stdout, isEmpty);
    final lines = File(out).readAsLinesSync();
    expect(lines.first, startsWith('time,measure,pass,beat,pitch'));
    expect(lines, hasLength(1 + 14)); // two bars of 7 notes, repeated
  });
}
