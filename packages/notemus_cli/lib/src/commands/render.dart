import 'package:path/path.dart' as p;

import '../errors.dart';
import '../input.dart';
import '../render/renderer.dart';
import 'base.dart';

/// `notemus render <file> <out>`.
class RenderCommand extends NotemusCommand {
  RenderCommand(super.console) {
    addInputOptions();
    argParser
      ..addOption(
        'format',
        valueHelp: 'name',
        help:
            'Output format, instead of guessing from the extension: '
            '${Renderers.all.map((r) => r.name).join(', ')}.',
      )
      ..addMultiOption(
        'page',
        valueHelp: 'n',
        help: 'Render only these pages (1-based). Default: every page.',
      )
      ..addOption(
        'page-format',
        defaultsTo: 'a4',
        valueHelp: 'name',
        help: 'Page size.',
      )
      ..addOption(
        'scale',
        defaultsTo: '1.0',
        valueHelp: 'factor',
        help: 'Staff size relative to the default.',
      );
  }

  @override
  String get name => 'render';

  @override
  String get description {
    final lines = [
      for (final r in Renderers.all)
        '  ${r.name.padRight(4)} ${r.unavailableReason == null ? 'available' : 'not available yet'}',
    ];
    return 'Engrave a score to a vector or image file.\n\n'
        'Output formats in this build:\n${lines.join('\n')}';
  }

  @override
  String get invocation => 'notemus render [options] <file> <output>';

  @override
  Future<int> run() async {
    final args = positional(2, 2, 'an input file and an output path');
    final (input, output) = (args[0], args[1]);
    final renderer = _renderer(output);
    final reason = renderer.unavailableReason;
    if (reason != null) {
      throw CliException(reason, exitCode: ExitCode.unavailable);
    }
    final scale = double.tryParse(argResults!['scale'] as String);
    if (scale == null || scale <= 0) {
      usageException('--scale takes a positive number.');
    }
    final pages = [
      for (final raw in argResults!['page'] as List<String>)
        int.tryParse(raw) ??
            (throw CliException.usage('--page takes a number: "$raw".')),
    ];
    final loaded = await load(input);
    reportWarnings(loaded.label, loaded.warnings);
    final rendered = await renderer.render(
      loaded.score,
      RenderOptions(
        pages: pages.isEmpty ? null : pages,
        pageFormat: argResults!['page-format'] as String,
        scale: scale,
      ),
    );
    if (rendered.isEmpty) {
      throw CliException('${loaded.label}: nothing to render.');
    }
    if (rendered.length == 1 || renderer.multiPage) {
      await writeOutput(output, rendered.first.bytes);
      if (output != stdioPath) note('Wrote $output.');
      return 0;
    }
    if (output == stdioPath) {
      usageException(
        '${rendered.length} pages cannot go to stdout; pick one with --page.',
      );
    }
    for (final page in rendered) {
      final path = pagePath(output, page.number);
      await writeOutput(path, page.bytes);
      note('Wrote $path.');
    }
    return 0;
  }

  ScoreRenderer _renderer(String output) {
    final option = argResults!['format'] as String?;
    if (option != null) {
      return Renderers.forName(option) ??
          (throw CliException.usage(
            'Unknown render format "$option". Known: '
            '${Renderers.all.map((r) => r.name).join(', ')}.',
          ));
    }
    if (output == stdioPath) {
      usageException('Rendering to stdout needs --format.');
    }
    final extension = p.extension(output);
    return Renderers.forName(extension) ??
        (throw CliException.usage(
          'Cannot tell the render format of "$output". Use one of the '
          'extensions ${Renderers.all.expand((r) => r.extensions).map((e) => '.$e').join(', ')} '
          'or pass --format.',
        ));
  }
}

/// `score-2.svg` for page 2 of `score.svg`.
String pagePath(String output, int page) {
  final extension = p.extension(output);
  return '${p.withoutExtension(output)}-$page$extension';
}
