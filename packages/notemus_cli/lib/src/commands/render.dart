import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:path/path.dart' as p;

import '../errors.dart';
import '../formats.dart';
import '../input.dart';
import '../render/flutter_driver.dart';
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
      )
      ..addFlag(
        'flutter',
        negatable: false,
        help:
            'Render SVG, PNG or PDF with the Flutter SDK, by running `flutter test` '
            'on tool/flutter_render/render_test.dart of a flutter_notemus '
            'checkout. Needs `flutter` on PATH.',
      )
      ..addOption(
        'flutter-root',
        valueHelp: 'dir',
        help:
            'The flutter_notemus checkout for --flutter (default: the current '
            'directory or one of its parents).',
      )
      ..addOption(
        'text-font',
        valueHelp: 'file',
        help:
            'With --flutter: a .ttf/.otf for titles, lyrics and numbers '
            '(default: \$NOTEMUS_TEXT_FONT, else a common system serif).',
      )
      ..addOption(
        'pixel-ratio',
        defaultsTo: '2',
        valueHelp: 'n',
        help: 'With --flutter and PNG: pixels per point.',
      )
      ..addFlag(
        'vector',
        defaultsTo: true,
        help:
            'With --flutter and PDF: draw vector pages (the default); '
            '--no-vector puts one raster image on each page.',
      );
  }

  @override
  String get name => 'render';

  @override
  String get description {
    final lines = [
      for (final r in Renderers.all)
        '  ${r.name.padRight(4)} ${r.unavailableReason == null ? 'available' : 'with --flutter'}',
    ];
    return 'Engrave a score to a vector or image file.\n\n'
        'Output formats in this build:\n${lines.join('\n')}\n\n'
        'With --flutter, SVG (one file per page), PDF (vector by default) and '
        'PNG (one file per page) are engraved by the Flutter SDK from a '
        'flutter_notemus checkout.';
  }

  @override
  String get invocation => 'notemus render [options] <file> <output>';

  @override
  Future<int> run() async {
    final args = positional(2, 2, 'an input file and an output path');
    final (input, output) = (args[0], args[1]);
    if (argResults!['flutter'] == true) return _runFlutter(input, output);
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

  Future<int> _runFlutter(String input, String output) async {
    final kind =
        ((argResults!['format'] as String?) ??
                p.extension(output).replaceFirst('.', ''))
            .toLowerCase();
    if (!const {'svg', 'png', 'pdf'}.contains(kind)) {
      usageException('--flutter renders svg, png or pdf, not "$kind".');
    }
    if (output == stdioPath) {
      usageException('--flutter writes files; pass an output path.');
    }
    final ratio = double.tryParse(argResults!['pixel-ratio'] as String);
    if (ratio == null || ratio <= 0 || ratio > 8) {
      usageException('--pixel-ratio takes a number from 0 to 8.');
    }
    final rootOption = argResults!['flutter-root'] as String?;
    final root = rootOption != null
        ? (isFlutterRoot(rootOption)
              ? rootOption
              : throw CliException.usage(
                  '$rootOption is not a flutter_notemus checkout with '
                  '$flutterRenderEntryPoint.',
                ))
        : findFlutterRoot([
            Directory.current.path,
            p.dirname(Platform.script.toFilePath()),
          ]);
    if (root == null) {
      throw CliException(
        '--flutter needs a checkout of flutter_notemus (it runs '
        '$flutterRenderEntryPoint with `flutter test`). Run from inside one '
        'or pass --flutter-root.',
        exitCode: ExitCode.unavailable,
      );
    }
    final textFont = resolveTextFont(argResults!['text-font'] as String?);

    final loaded = await load(input);
    reportWarnings(loaded.label, loaded.warnings);
    // The Flutter side re-reads the file. Hand it the original when nothing
    // was selected, else the selection as MusicXML.
    var source = input;
    var format = formatName(loaded.format);
    Directory? temp;
    if (input == stdioPath || !selection.isEmpty) {
      temp = Directory.systemTemp.createTempSync('notemus_render_in_');
      source = p.join(temp.path, 'input.musicxml');
      File(source).writeAsBytesSync(
        NotationConverter.write(loaded.score, NotationFileFormat.musicXml),
      );
      format = NotationFileFormat.musicXml.name;
    }
    try {
      note('Rendering with Flutter in $root ...');
      final pages = [
        for (final raw in argResults!['page'] as List<String>)
          int.tryParse(raw) ??
              (throw CliException.usage('--page takes a number: "$raw".')),
      ];
      final result = await renderWithFlutter(
        flutterRoot: root,
        input: source,
        format: format,
        output: output,
        kind: kind,
        paper: argResults!['page-format'] as String,
        pages: pages.isEmpty ? null : pages,
        pixelRatio: ratio,
        vector: argResults!['vector'] == true,
        textFont: textFont,
        log: verbose ? console.err : null,
      );
      reportWarnings(loaded.label, result.warnings);
      for (final file in result.files) {
        note('Wrote $file.');
      }
      return 0;
    } finally {
      temp?.deleteSync(recursive: true);
    }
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
