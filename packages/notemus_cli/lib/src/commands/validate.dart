import 'dart:convert';
import 'dart:io';

import 'package:glob/glob.dart';
import 'package:glob/list_local_fs.dart';
import 'package:path/path.dart' as p;

import '../errors.dart';
import '../formats.dart';
import '../input.dart';
import 'base.dart';

/// The verdict on one file.
enum Verdict { ok, warnings, error }

/// `notemus validate <file…>`.
///
/// Exit code: 0 when every file imports cleanly, 1 when some import with
/// warnings, 2 when some cannot be imported.
class ValidateCommand extends NotemusCommand {
  ValidateCommand(super.console) {
    argParser
      ..addOption(
        'from',
        valueHelp: 'format',
        help: 'Read every input as this format.',
      )
      ..addFlag('json', negatable: false, help: 'Print the results as JSON.');
  }

  @override
  String get name => 'validate';

  @override
  String get description =>
      'Import files and report whether they read cleanly. Takes files, '
      'directories (searched for every readable extension) and glob '
      'patterns such as "scores/**.musicxml". Exit code 0: all valid, '
      '1: some have import warnings, 2: some cannot be read.';

  @override
  String get invocation => 'notemus validate [options] <file|dir|glob>...';

  @override
  Future<int> run() async {
    final args = positional(1, 1 << 20, 'at least one file, directory or glob');
    final from = argResults!['from'] as String?;
    final forced = from == null ? null : parseFormatOption('from', from);
    final json = argResults!['json'] == true;

    final results = <Map<String, Object?>>[];
    var worst = Verdict.ok;
    void record(
      String path,
      Verdict verdict, {
      String? error,
      List<String> warnings = const [],
    }) {
      if (verdict.index > worst.index) worst = verdict;
      results.add({
        'file': path,
        'status': verdict.name,
        'error': ?error,
        'warnings': warnings,
      });
      if (json) return;
      switch (verdict) {
        case Verdict.ok:
          if (!quiet) console.out('ok       $path');
        case Verdict.warnings:
          console.out(
            'warnings $path (${warnings.length} '
            'warning${warnings.length == 1 ? '' : 's'})',
          );
          if (!quiet) {
            for (final w in verbose ? warnings : warnings.take(10)) {
              console.out('  - $w');
            }
            if (!verbose && warnings.length > 10) {
              console.out('  ... and ${warnings.length - 10} more');
            }
          }
        case Verdict.error:
          console.out('error    $path: $error');
      }
    }

    for (final arg in args) {
      final paths = _expand(arg);
      if (paths == null) {
        record(arg, Verdict.error, error: 'no such file, directory or match');
        continue;
      }
      for (final path in paths) {
        try {
          final bytes = await readInputBytes(path, console);
          final loaded = importScore(path, bytes, from: forced);
          final warnings = [...loaded.warnings];
          if (loaded.score.allStaves.isEmpty) {
            warnings.add('The score has no staves.');
          }
          record(
            loaded.label,
            warnings.isEmpty ? Verdict.ok : Verdict.warnings,
            warnings: warnings,
          );
        } on CliException catch (e) {
          final prefix = '${path == stdioPath ? '<stdin>' : path}: ';
          record(
            path == stdioPath ? '<stdin>' : path,
            Verdict.error,
            error: e.message.startsWith(prefix)
                ? e.message.substring(prefix.length)
                : e.message,
          );
        }
      }
    }

    final counts = {
      for (final v in Verdict.values)
        v: results.where((r) => r['status'] == v.name).length,
    };
    if (json) {
      console.out(
        const JsonEncoder.withIndent('  ').convert({
          'files': results.length,
          'ok': counts[Verdict.ok],
          'warnings': counts[Verdict.warnings],
          'errors': counts[Verdict.error],
          'results': results,
        }),
      );
    } else if (!quiet || worst != Verdict.ok) {
      console.out(
        '${results.length} file${results.length == 1 ? '' : 's'}: '
        '${counts[Verdict.ok]} ok, ${counts[Verdict.warnings]} with warnings, '
        '${counts[Verdict.error]} with errors.',
      );
    }
    return switch (worst) {
      Verdict.ok => 0,
      Verdict.warnings => 1,
      Verdict.error => 2,
    };
  }

  /// The files [arg] names: itself, the readable files under a directory, or
  /// the matches of a glob; null when it names nothing.
  List<String>? _expand(String arg) {
    if (arg == stdioPath) return [arg];
    final isGlob = arg.contains(RegExp(r'[*?\[{]'));
    if (!isGlob) {
      if (File(arg).existsSync()) return [arg];
      if (Directory(arg).existsSync()) {
        final files = [
          for (final entity in Directory(arg).listSync(recursive: true))
            if (entity is File && formatOfPath(entity.path)?.canRead == true)
              entity.path,
        ]..sort();
        return files.isEmpty ? null : files;
      }
      return null;
    }
    // A glob is never handed to File/Directory as a whole: Windows rejects
    // '*' in a path. The literal leading directories become the root of a
    // relative pattern, which is how `package:glob` lists on every platform.
    final (root, pattern) = splitGlob(arg);
    final List<String> files;
    try {
      if (!Directory(root).existsSync()) return null;
      files = [
        for (final entity in Glob(pattern).listSync(root: root))
          if (entity is File) p.normalize(entity.path),
      ]..sort();
    } on FileSystemException {
      return null;
    } on FormatException catch (e) {
      throw CliException.usage('Bad glob pattern "$arg": ${e.message}');
    }
    return files.isEmpty ? null : files;
  }
}

/// Splits a glob into the directory its literal leading segments name and
/// the pattern relative to it: `C:\\x\\*.abc` gives (`C:/x`, `*.abc`),
/// `scores/**.xml` gives (`scores`, `**.xml`), `*.mei` gives (`.`, `*.mei`).
(String, String) splitGlob(String glob) {
  final segments = glob.replaceAll(r'\', '/').split('/');
  var literal = 0;
  while (literal < segments.length - 1 &&
      !segments[literal].contains(RegExp(r'[*?\[{]'))) {
    literal++;
  }
  var root = segments.take(literal).join('/');
  if (literal > 0 && root.isEmpty) root = '/'; // "/*.abc"
  if (RegExp(r'^[A-Za-z]:$').hasMatch(root)) root = '$root/'; // "C:"
  if (root.isEmpty) root = '.';
  return (root, segments.skip(literal).join('/'));
}
