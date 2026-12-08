import 'dart:io';

import 'package:notemus_cli/notemus_cli.dart';
import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('--version prints the package version', () async {
    final r = await notemus(['--version']);
    expect(r.exitCode, 0);
    expect(r.stdout.trim(), 'notemus $notemusCliVersion');
  });

  test('the version constant matches pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final version = RegExp(
      r'^version:\s*(\S+)',
      multiLine: true,
    ).firstMatch(pubspec)!.group(1);
    expect(notemusCliVersion, version);
  });

  test('--help lists every command on stdout', () async {
    final r = await notemus(['--help']);
    expect(r.exitCode, 0);
    for (final command in [
      'info',
      'convert',
      'timeline',
      'midi',
      'validate',
      'render',
      'formats',
    ]) {
      expect(r.stdout, contains(command));
    }
    expect(r.stdout, contains('--quiet'));
    expect(r.stdout, contains('--verbose'));
  });

  test('help <command> prints the command usage', () async {
    final r = await notemus(['help', 'convert']);
    expect(r.exitCode, 0);
    expect(r.stdout, contains('notemus convert [options] <input> <output>'));
  });

  test('an unknown command is a usage error (64)', () async {
    final r = await notemus(['frobnicate']);
    expect(r.exitCode, ExitCode.usage);
    expect(r.stderr, contains('Could not find a command named "frobnicate"'));
  });

  test('an unknown option is a usage error (64)', () async {
    final r = await notemus(['info', '--nope', fixture('tunes.abc')]);
    expect(r.exitCode, ExitCode.usage);
  });

  test('--quiet and --verbose together are a usage error', () async {
    final r = await notemus(['-q', '-v', 'formats']);
    expect(r.exitCode, ExitCode.usage);
  });

  test('a missing file exits 66 with one line and no stack', () async {
    final r = await notemus(['info', 'no/such/file.musicxml']);
    expect(r.exitCode, ExitCode.noInput);
    expect(
      r.stderr.trim(),
      'notemus: error: no/such/file.musicxml: no such file.',
    );
  });

  test('an unreadable document exits 65 and names the format', () async {
    final r = await notemus(['info', fixture('broken.musicxml')]);
    expect(r.exitCode, ExitCode.data);
    expect(
      r.stderr,
      startsWith(
        'notemus: error: test/fixtures/broken.musicxml: '
        'not a readable musicXml file',
      ),
    );
    expect(r.stderr, isNot(contains('.dart')));
  });

  group('an unexpected error', () {
    late ScoreRenderer boom;
    setUp(() {
      boom = _ThrowingRenderer();
      Renderers.all.add(boom);
      addTearDown(() => Renderers.all.remove(boom));
    });

    test('exits 70 without a stack trace', () async {
      final dir = tempDir();
      final r = await notemus([
        'render',
        fixture('tab.musicxml'),
        '${dir.path}/x.boom',
      ]);
      expect(r.exitCode, ExitCode.software);
      expect(r.stderr, contains('notemus: internal error: Bad state: boom'));
      expect(r.stderr, contains('--verbose'));
      expect(r.stderr, isNot(contains('.dart')));
    });

    test('prints the stack trace with --verbose', () async {
      final dir = tempDir();
      final r = await notemus([
        '--verbose',
        'render',
        fixture('tab.musicxml'),
        '${dir.path}/x.boom',
      ]);
      expect(r.exitCode, ExitCode.software);
      expect(r.stderr, contains('.dart'));
    });
  });

  test('formats lists every NotationFileFormat', () async {
    final r = await notemus(['formats']);
    expect(r.exitCode, 0);
    for (final format in NotationFileFormat.values) {
      expect(r.stdout, contains(format.name));
    }
    final json = await notemus(['formats', '--json']);
    expect(json.stdout, contains('"name": "musicXml"'));
  });

  test('lib/ and bin/ import nothing from Flutter', () {
    for (final dir in ['lib', 'bin']) {
      for (final entity in Directory(dir).listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final source = entity.readAsStringSync();
        expect(
          RegExp(
            r'''^\s*(import|export)\s+['"](package:flutter[/_]|dart:ui)''',
            multiLine: true,
          ).hasMatch(source),
          isFalse,
          reason: '${entity.path} imports Flutter',
        );
      }
    }
  });
}

class _ThrowingRenderer implements ScoreRenderer {
  @override
  String get name => 'boom';
  @override
  List<String> get extensions => const ['boom'];
  @override
  bool get multiPage => false;
  @override
  String? get unavailableReason => null;
  @override
  Future<List<RenderedPage>> render(Score score, RenderOptions options) =>
      throw StateError('boom');
}
