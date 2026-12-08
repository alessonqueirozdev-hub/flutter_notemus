// The `notemus` command runner: global flags, the commands, and turning every
// failure into a message and an exit code.

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import 'commands/convert.dart';
import 'commands/formats.dart';
import 'commands/info.dart';
import 'commands/midi.dart';
import 'commands/render.dart';
import 'commands/timeline.dart';
import 'commands/validate.dart';
import 'console.dart';
import 'errors.dart';
import 'version.dart';

/// The `notemus` command line.
class NotemusCommandRunner extends CommandRunner<int> {
  NotemusCommandRunner(this.console)
    : super(
        'notemus',
        'Inspect, convert, validate and play music notation files.',
        usageLineLength: 80,
      ) {
    argParser
      ..addFlag(
        'version',
        negatable: false,
        help: 'Print the version and exit.',
      )
      ..addFlag(
        'quiet',
        abbr: 'q',
        negatable: false,
        help: 'Print only errors and the requested output.',
      )
      ..addFlag(
        'verbose',
        abbr: 'v',
        negatable: false,
        help: 'Print every warning, and a stack trace on internal errors.',
      );
    addCommand(InfoCommand(console));
    addCommand(ConvertCommand(console));
    addCommand(TimelineCommand(console));
    addCommand(MidiCommand(console));
    addCommand(ValidateCommand(console));
    addCommand(RenderCommand(console));
    addCommand(FormatsCommand(console));
  }

  final Console console;

  @override
  String? get usageFooter =>
      '\nExamples:\n'
      '  notemus info score.musicxml\n'
      '  notemus convert song.gp5 song.musicxml --track 2\n'
      '  notemus convert tunes.abc - --tune 3 --to musicXml\n'
      '  notemus timeline score.mxl --csv -o events.csv\n'
      '  notemus midi score.mei score.mid --bpm 90\n'
      '  notemus validate "scores/**.musicxml"';

  @override
  void printUsage() => console.out(usage);

  @override
  Future<int?> runCommand(ArgResults topLevelResults) async {
    if (topLevelResults['version'] == true) {
      console.out('notemus $notemusCliVersion');
      return ExitCode.ok;
    }
    if (topLevelResults['quiet'] == true &&
        topLevelResults['verbose'] == true) {
      throw UsageException('Pick one of --quiet and --verbose.', usage);
    }
    return super.runCommand(topLevelResults);
  }
}

/// Runs `notemus` with [arguments] and returns the exit code.
///
/// Never throws: a usage error, an unreadable file or a bug each become a
/// message on [console]'s standard error and an exit code (see [ExitCode]).
/// Stack traces are printed only with `--verbose`.
Future<int> runNotemus(List<String> arguments, {Console? console}) async {
  final io = console ?? IoConsole();
  final verbose = arguments.contains('--verbose') || arguments.contains('-v');
  try {
    final runner = NotemusCommandRunner(io);
    return await runner.run(arguments) ?? ExitCode.ok;
  } on UsageException catch (e) {
    io.err('notemus: ${e.message}\n\n${e.usage}');
    return ExitCode.usage;
  } on CliException catch (e) {
    io.err('notemus: error: ${e.message}');
    return e.exitCode;
  } catch (e, stack) {
    io.err('notemus: internal error: $e');
    if (verbose) {
      io.err('$stack');
    } else {
      io.err(
        'This is a bug in notemus. Run again with --verbose for the stack '
        'trace, and report it with the input file.',
      );
    }
    return ExitCode.software;
  } finally {
    await io.flush();
  }
}
