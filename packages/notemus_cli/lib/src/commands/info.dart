import 'dart:convert';

import '../info_report.dart';
import 'base.dart';

/// `notemus info <file>`.
class InfoCommand extends NotemusCommand {
  InfoCommand(super.console) {
    addInputOptions();
    argParser
      ..addFlag('json', negatable: false, help: 'Print the report as JSON.')
      ..addOption(
        'bpm',
        valueHelp: 'n',
        help: 'Compute the duration at this constant tempo.',
      );
  }

  @override
  String get name => 'info';

  @override
  String get description =>
      'Show what a score holds: format, title and credits, parts and staves '
      '(clefs, transposition, tab tuning), key, meter and tempo changes, '
      'counts, duration and import warnings.';

  @override
  String get invocation => 'notemus info [options] <file>';

  @override
  Future<int> run() async {
    final path = positional(1, 1, 'one input file (or - for stdin)').single;
    final loaded = await load(path);
    final report = infoReport(loaded, bpm: intOption('bpm', max: 1000));
    if (argResults!['json'] == true) {
      console.out(const JsonEncoder.withIndent('  ').convert(report));
    } else {
      console.out(infoText(report));
    }
    return 0;
  }
}
