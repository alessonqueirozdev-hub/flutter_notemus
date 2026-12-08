import 'dart:io';

import 'package:notemus_cli/notemus_cli.dart';
import 'package:test/test.dart';

/// What one `notemus` run left behind.
class RunResult {
  RunResult(this.exitCode, this.console);

  final int exitCode;
  final BufferConsole console;

  String get stdout => console.stdout;
  String get stderr => console.stderr;

  @override
  String toString() =>
      'exit $exitCode\n--- stdout\n$stdout\n--- stderr\n$stderr';
}

/// Runs `notemus` in-process.
Future<RunResult> notemus(List<String> args, {List<int>? stdin}) async {
  final console = BufferConsole(stdin: stdin);
  final code = await runNotemus(args, console: console);
  return RunResult(code, console);
}

/// A fixture's path as a user would type it, with forward slashes on every
/// platform so that the outputs (which echo the path) are the same
/// everywhere.
String fixture(String name) => 'test/fixtures/$name';

/// Compares [actual] with `test/goldens/<name>`. Run with UPDATE_GOLDENS=1 to
/// (re)write the golden files.
void expectGolden(String actual, String name) {
  final file = File.fromUri(
    Directory.current.uri.resolve('test/goldens/$name'),
  );
  final normalized = actual.replaceAll('\r\n', '\n');
  if (Platform.environment['UPDATE_GOLDENS'] == '1') {
    file.writeAsStringSync(normalized);
    return;
  }
  expect(
    file.existsSync(),
    isTrue,
    reason: 'Missing golden ${file.path}; run with UPDATE_GOLDENS=1.',
  );
  expect(
    normalized,
    file.readAsStringSync().replaceAll('\r\n', '\n'),
    reason:
        'Output differs from ${file.path}; run with UPDATE_GOLDENS=1 '
        'if the change is intended.',
  );
}

/// A fresh temporary directory, deleted after the test.
Directory tempDir() {
  final dir = Directory.systemTemp.createTempSync('notemus_cli_test_');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}
