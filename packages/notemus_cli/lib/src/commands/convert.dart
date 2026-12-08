import 'package:notemus_core/notemus_core.dart';

import '../errors.dart';
import '../formats.dart';
import '../input.dart';
import 'base.dart';

/// `notemus convert <in> <out>`.
///
/// Generic over `NotationConverter`: every `NotationFileFormat` the core
/// reads or writes is accepted here, with no per-format code.
class ConvertCommand extends NotemusCommand {
  ConvertCommand(super.console) {
    addInputOptions();
    argParser.addOption(
      'to',
      valueHelp: 'format',
      help:
          'Write this format instead of guessing from the output extension '
          '(required when writing to stdout).',
    );
  }

  @override
  String get name => 'convert';

  @override
  String get description =>
      'Convert a score between formats. Reads '
      '${readableFormats.map(formatName).join(', ')}; writes '
      '${writableFormats.map(formatName).join(', ')}. '
      'Use - for stdin or stdout.';

  @override
  String get invocation => 'notemus convert [options] <input> <output>';

  @override
  Future<int> run() async {
    final args = positional(2, 2, 'an input and an output path');
    final (input, output) = (args[0], args[1]);
    final to = _outputFormat(output);
    final loaded = await load(input);
    final warnings = <String>[];
    final List<int> bytes;
    try {
      bytes = NotationConverter.write(loaded.score, to, warnings: warnings);
    } on UnsupportedError catch (e) {
      throw CliException('${e.message}');
    } on FormatException catch (e) {
      throw CliException(
        'cannot write ${loaded.label} as ${formatName(to)}: ${e.message}',
      );
    }
    reportWarnings(loaded.label, loaded.warnings);
    reportWarnings(output == stdioPath ? '<stdout>' : output, warnings);
    await writeOutput(output, bytes);
    if (output != stdioPath) {
      note(
        'Wrote $output (${formatName(to)}, ${bytes.length} bytes) from '
        '${loaded.label} (${formatName(loaded.format)}).',
      );
    }
    return 0;
  }

  NotationFileFormat _outputFormat(String output) {
    final option = argResults!['to'] as String?;
    final NotationFileFormat format;
    if (option != null) {
      format = parseFormatOption('to', option);
    } else if (output == stdioPath) {
      usageException('Writing to stdout needs --to <format>.');
    } else {
      final byExtension = formatOfPath(output);
      if (byExtension == null) {
        usageException(
          'Cannot tell the output format of "$output" from its extension. '
          'Pass --to (one of ${writableFormats.map(formatName).join(', ')}).',
        );
      }
      format = byExtension;
    }
    if (!format.canWrite) {
      throw CliException(
        '${formatName(format)} can be read but not written. Writable formats: '
        '${writableFormats.map(formatName).join(', ')}.',
      );
    }
    return format;
  }
}
