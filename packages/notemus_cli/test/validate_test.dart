import 'dart:convert';
import 'dart:io';

import 'package:notemus_cli/src/commands/validate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('exit 0 when every file is valid', () async {
    final r = await notemus([
      'validate',
      fixture('repeats.musicxml'),
      fixture('tab.gp'),
    ]);
    expect(r.exitCode, 0, reason: '$r');
    expect(r.stdout, contains('ok       test/fixtures/tab.gp'));
    expect(
      r.stdout,
      contains('2 files: 2 ok, 0 with warnings, 0 with errors.'),
    );
  });

  test('exit 1 when a file has import warnings', () async {
    final r = await notemus([
      'validate',
      fixture('tunes.abc'),
      fixture('warns.abc'),
    ]);
    expect(r.exitCode, 1, reason: '$r');
    expect(r.stdout, contains('warnings test/fixtures/warns.abc (1 warning)'));
    expect(r.stdout, contains('decoration !foo! is not known'));
  });

  test(
    'exit 2 when a file cannot be read, even with warnings elsewhere',
    () async {
      final r = await notemus([
        'validate',
        fixture('warns.abc'),
        fixture('broken.musicxml'),
        'no/such.mei',
      ]);
      expect(r.exitCode, 2, reason: '$r');
      expect(
        r.stdout,
        contains(
          'error    test/fixtures/broken.musicxml: not a readable musicXml file',
        ),
      );
      expect(
        r.stdout,
        contains('error    no/such.mei: no such file, directory or match'),
      );
    },
  );

  test('a directory is searched for every readable extension', () async {
    final r = await notemus(['validate', '--json', 'test/fixtures']);
    final json = jsonDecode(r.stdout) as Map;
    final files = [
      for (final x in json['results'] as List) p.basename(x['file'] as String),
    ];
    expect(files, [
      'broken.musicxml',
      'repeats.musicxml',
      'tab.gp',
      'tab.musicxml',
      'tunes.abc',
      'warns.abc',
    ]);
    expect(json['errors'], 1);
    expect(json['warnings'], 1);
    expect(r.exitCode, 2);
  });

  test('glob patterns are expanded on every platform', () async {
    final dir = tempDir();
    for (final name in ['a.abc', 'b.abc', 'c.musicxml']) {
      File(p.join(dir.path, name)).writeAsBytesSync(
        File(
          fixture(name.endsWith('abc') ? 'tunes.abc' : 'tab.musicxml'),
        ).readAsBytesSync(),
      );
    }
    final pattern = '${dir.path.replaceAll(r'\', '/')}/*.abc';
    final r = await notemus(['validate', '--json', pattern]);
    expect(r.exitCode, 0, reason: '$r');
    final files = [
      for (final x in jsonDecode(r.stdout)['results'] as List)
        p.basename(x['file'] as String),
    ];
    expect(files, ['a.abc', 'b.abc']);
  });

  test('--quiet prints only problems and the summary', () async {
    final r = await notemus([
      '--quiet',
      'validate',
      fixture('tunes.abc'),
      fixture('warns.abc'),
    ]);
    expect(r.stdout, isNot(contains('ok ')));
    expect(r.stdout, contains('warnings test/fixtures/warns.abc'));
    expect(r.stdout, isNot(contains('decoration')));
  });

  test('stdin can be validated', () async {
    final r = await notemus([
      'validate',
      '-',
    ], stdin: File(fixture('tunes.abc')).readAsBytesSync());
    expect(r.exitCode, 0, reason: '$r');
    expect(r.stdout, contains('ok       <stdin>'));
  });

  test('splitGlob separates the literal root from the pattern', () {
    expect(splitGlob('*.mei'), ('.', '*.mei'));
    expect(splitGlob('scores/**.xml'), ('scores', '**.xml'));
    expect(splitGlob('/tmp/a/*.abc'), ('/tmp/a', '*.abc'));
    expect(splitGlob('/*.abc'), ('/', '*.abc'));
    expect(splitGlob(r'C:\Users\x\*.abc'), ('C:/Users/x', '*.abc'));
    expect(splitGlob('C:/*.abc'), ('C:/', '*.abc'));
    expect(splitGlob('a/*/b/*.krn'), ('a', '*/b/*.krn'));
  });

  test('a backslash glob works too (Windows style)', () async {
    final dir = tempDir();
    File(
      p.join(dir.path, 'a.abc'),
    ).writeAsBytesSync(File(fixture('tunes.abc')).readAsBytesSync());
    final r = await notemus(['validate', p.join(dir.path, '*.abc')]);
    expect(r.exitCode, 0, reason: '$r');
    expect(r.stdout, contains('1 file: 1 ok'));
  });
}
