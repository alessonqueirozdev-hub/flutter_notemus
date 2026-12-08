import 'dart:io';

import 'package:notemus_cli/notemus_cli.dart';

Future<void> main(List<String> arguments) async {
  exitCode = await runNotemus(arguments);
}
