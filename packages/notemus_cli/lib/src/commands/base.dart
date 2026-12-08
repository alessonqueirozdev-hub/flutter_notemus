// What every notemus command shares: the console, --quiet/--verbose, the
// input options and output writing.

import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:notemus_core/notemus_core.dart';

import '../console.dart';
import '../errors.dart';
import '../formats.dart';
import '../input.dart';

/// Base class of the notemus commands.
abstract class NotemusCommand extends Command<int> {
  NotemusCommand(this.console);

  final Console console;

  bool get quiet => globalResults?['quiet'] == true;
  bool get verbose => globalResults?['verbose'] == true;

  @override
  void printUsage() => console.out(usage);

  /// A status line on standard error, unless --quiet.
  void note(String message) {
    if (!quiet) console.err(message);
  }

  /// The importer's or exporter's [warnings] on standard error, unless
  /// --quiet; the first ten unless --verbose.
  void reportWarnings(String label, List<String> warnings) {
    if (quiet || warnings.isEmpty) return;
    const shown = 10;
    final list = verbose ? warnings : warnings.take(shown);
    for (final warning in list) {
      console.err('warning: $label: $warning');
    }
    if (!verbose && warnings.length > shown) {
      console.err(
        'warning: $label: ... and ${warnings.length - shown} more '
        '(--verbose shows them all)',
      );
    }
  }

  /// The positional arguments, checked to be between [min] and [max].
  List<String> positional(int min, int max, String what) {
    final rest = argResults!.rest;
    if (rest.length < min) {
      usageException('Missing $what.');
    }
    if (rest.length > max) {
      usageException(
        'Too many arguments: ${rest.skip(max).join(' ')}. Expected $what.',
      );
    }
    return rest;
  }

  /// Adds --from, --tune and --part (alias --track).
  void addInputOptions() {
    argParser
      ..addOption(
        'from',
        valueHelp: 'format',
        help:
            'Read the input as this format instead of guessing from the '
            'extension or content.',
      )
      ..addOption(
        'tune',
        valueHelp: 'X',
        help:
            'ABC only: read the tune with this X: number (default: the first).',
      )
      ..addMultiOption(
        'part',
        aliases: ['track'],
        valueHelp: 'n|name',
        help:
            'Keep only these parts (1-based number or part name; repeat or '
            'separate with commas). For Guitar Pro, a part is a track.',
      );
  }

  NotationFileFormat? get fromOption {
    final value = argResults!['from'] as String?;
    return value == null ? null : parseFormatOption('from', value);
  }

  ScoreSelection get selection {
    final tune = argResults!['tune'] as String?;
    int? number;
    if (tune != null) {
      number = int.tryParse(tune.trim());
      if (number == null) usageException('--tune takes a number: "$tune".');
    }
    return ScoreSelection(
      tune: number,
      parts: argResults!['part'] as List<String>,
    );
  }

  /// Reads the input at [path] with the input options.
  Future<LoadedScore> load(String path) =>
      loadScore(path, console, from: fromOption, selection: selection);

  /// An integer option, checked to lie in [min]..[max].
  int? intOption(String name, {int min = 1, int max = 1 << 30}) {
    final raw = argResults![name] as String?;
    if (raw == null) return null;
    final value = int.tryParse(raw.trim());
    if (value == null || value < min || value > max) {
      usageException('--$name takes a whole number from $min to $max: "$raw".');
    }
    return value;
  }

  /// Writes [bytes] to [path], or to standard output for `-`.
  Future<void> writeOutput(String path, List<int> bytes) async {
    if (path == stdioPath) {
      console.outBytes(bytes);
      return;
    }
    try {
      await File(path).writeAsBytes(bytes, flush: true);
    } on FileSystemException catch (e) {
      throw CliException(
        '$path: cannot write (${e.osError?.message ?? e.message}).',
        exitCode: ExitCode.cantCreate,
      );
    }
  }

  /// Writes [text] to [path] (`-` or null for standard output).
  Future<void> writeText(String? path, String text) async {
    if (path == null || path == stdioPath) {
      console.out(text);
      return;
    }
    await writeOutput(path, utf8.encode('$text\n'));
  }
}
