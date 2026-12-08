import 'dart:convert';

import '../formats.dart';
import 'base.dart';

/// `notemus formats`: what the converter reads and writes.
class FormatsCommand extends NotemusCommand {
  FormatsCommand(super.console) {
    argParser.addFlag('json', negatable: false, help: 'Print as JSON.');
  }

  @override
  String get name => 'formats';

  @override
  String get description =>
      'List the notation formats this build reads and writes.';

  @override
  Future<int> run() async {
    positional(0, 0, 'no arguments');
    if (argResults!['json'] == true) {
      console.out(
        const JsonEncoder.withIndent('  ').convert([
          for (final f in allFormats)
            {
              'name': formatName(f),
              'read': f.canRead,
              'write': f.canWrite,
              'extensions': f.extensions,
            },
        ]),
      );
      return 0;
    }
    final width = allFormats
        .map((f) => formatName(f).length)
        .fold<int>(6, (a, b) => a > b ? a : b);
    console.out('${'FORMAT'.padRight(width)}  READ  WRITE  EXTENSIONS');
    for (final f in allFormats) {
      console.out(
        '${formatName(f).padRight(width)}  '
        '${(f.canRead ? 'yes' : '-').padRight(4)}  '
        '${(f.canWrite ? 'yes' : '-').padRight(5)}  '
        '${f.extensions.map((e) => '.$e').join(' ')}',
      );
    }
    return 0;
  }
}
