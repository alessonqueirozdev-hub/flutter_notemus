// Where the CLI reads and writes: the process's stdin/stdout/stderr, or
// in-memory buffers in tests.

import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:typed_data';

/// The three standard streams of the CLI.
///
/// Commands never touch `dart:io`'s `stdout`/`stderr` directly, so the same
/// code runs from `bin/notemus.dart` ([IoConsole]) and from the tests
/// ([BufferConsole]).
abstract class Console {
  /// Writes [text] and a newline to standard output.
  void out(String text);

  /// Writes raw [bytes] to standard output (a converted file sent to `-`).
  void outBytes(List<int> bytes);

  /// Writes [text] and a newline to standard error.
  void err(String text);

  /// Reads all of standard input.
  Future<Uint8List> readStdin();

  /// Waits until everything written has been handed to the OS.
  Future<void> flush();
}

/// The process's real streams.
class IoConsole implements Console {
  @override
  void out(String text) => io.stdout.writeln(text);

  @override
  void outBytes(List<int> bytes) => io.stdout.add(bytes);

  @override
  void err(String text) => io.stderr.writeln(text);

  @override
  Future<Uint8List> readStdin() async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in io.stdin) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  @override
  Future<void> flush() async {
    await io.stdout.flush();
    await io.stderr.flush();
  }
}

/// In-memory streams, for tests and for embedding the CLI.
class BufferConsole implements Console {
  BufferConsole({List<int>? stdin})
    : _stdin = Uint8List.fromList(stdin ?? const <int>[]);

  final Uint8List _stdin;
  final BytesBuilder _out = BytesBuilder();
  final StringBuffer _err = StringBuffer();

  /// Everything written to standard output, as bytes.
  Uint8List get stdoutBytes => _out.toBytes();

  /// Everything written to standard output, decoded as UTF-8.
  String get stdout => utf8.decode(stdoutBytes, allowMalformed: true);

  /// Everything written to standard error.
  String get stderr => _err.toString();

  @override
  void out(String text) => _out.add(utf8.encode('$text\n'));

  @override
  void outBytes(List<int> bytes) => _out.add(bytes);

  @override
  void err(String text) => _err.writeln(text);

  @override
  Future<Uint8List> readStdin() async => _stdin;

  @override
  Future<void> flush() async {}
}
