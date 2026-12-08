// Reading a score from a path or stdin, with format detection and the
// --tune / --part selections every reading command shares.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:notemus_core/notemus_core.dart';

import 'console.dart';
import 'errors.dart';
import 'formats.dart';

/// The path that means standard input or standard output.
const String stdioPath = '-';

/// A score read from the command line, with where it came from.
class LoadedScore {
  LoadedScore({
    required this.label,
    required this.format,
    required this.formatSource,
    required this.score,
    required this.warnings,
    this.tuneNumbers,
  });

  /// The path as the user typed it, or `<stdin>`.
  final String label;

  final NotationFileFormat format;
  final FormatSource formatSource;
  final Score score;

  /// What the importer had to drop or guess.
  final List<String> warnings;

  /// For an ABC file, the `X:` numbers of every tune in it.
  final List<int?>? tuneNumbers;
}

/// Which tune and which parts of an input to keep.
class ScoreSelection {
  const ScoreSelection({this.tune, this.parts = const <String>[]});

  /// An ABC tune's `X:` number; null for the first tune.
  final int? tune;

  /// Parts to keep, each a 1-based index or a part name; empty keeps all.
  final List<String> parts;

  bool get isEmpty => tune == null && parts.isEmpty;
}

/// Reads all bytes of [path], or of standard input when it is `-`.
Future<Uint8List> readInputBytes(String path, Console console) async {
  if (path == stdioPath) return console.readStdin();
  final file = File(path);
  if (!file.existsSync()) {
    if (Directory(path).existsSync()) {
      throw CliException('$path is a directory.', exitCode: ExitCode.noInput);
    }
    throw CliException('$path: no such file.', exitCode: ExitCode.noInput);
  }
  try {
    return await file.readAsBytes();
  } on FileSystemException catch (e) {
    throw CliException(
      '$path: cannot read (${e.osError?.message ?? e.message}).',
      exitCode: ExitCode.noInput,
    );
  }
}

/// The format to read [path] as: [forced] (from `--from`), else its
/// extension, else its content.
(NotationFileFormat, FormatSource) resolveInputFormat(
  String path,
  Uint8List bytes, {
  NotationFileFormat? forced,
}) {
  if (forced != null) return (forced, FormatSource.option);
  if (path != stdioPath) {
    final byExtension = formatOfPath(path);
    if (byExtension != null) return (byExtension, FormatSource.extension);
  }
  final sniffed = sniffFormat(bytes);
  if (sniffed != null) return (sniffed, FormatSource.content);
  final label = path == stdioPath ? '<stdin>' : path;
  throw CliException(
    '$label: cannot tell which notation format this is. '
    'Pass --from (one of ${readableFormats.map(formatName).join(', ')}).',
  );
}

/// Reads and imports [path]. Every import failure becomes a [CliException].
Future<LoadedScore> loadScore(
  String path,
  Console console, {
  NotationFileFormat? from,
  ScoreSelection selection = const ScoreSelection(),
}) async {
  final bytes = await readInputBytes(path, console);
  return importScore(path, bytes, from: from, selection: selection);
}

/// Imports [bytes], read from [path] (`-` for stdin).
LoadedScore importScore(
  String path,
  Uint8List bytes, {
  NotationFileFormat? from,
  ScoreSelection selection = const ScoreSelection(),
}) {
  final label = path == stdioPath ? '<stdin>' : path;
  final (format, source) = resolveInputFormat(path, bytes, forced: from);
  if (!format.canRead) {
    throw CliException(
      '$label: ${formatName(format)} files can be written but not read.',
    );
  }
  final isAbc = format.name == 'abc';
  if (selection.tune != null && !isAbc) {
    throw CliException.usage(
      '--tune selects a tune of an ABC file; $label is ${formatName(format)}.',
    );
  }
  final warnings = <String>[];
  Score score;
  List<int?>? tunes;
  try {
    if (isAbc) {
      final text = _text(bytes);
      tunes = AbcParser.tuneNumbers(text);
      score = AbcParser.scoreFromAbc(
        text,
        referenceNumber: selection.tune,
        warnings: warnings,
      );
    } else {
      score = NotationConverter.read(bytes, format, warnings: warnings);
    }
  } on NotationImportError catch (e) {
    throw CliException(
      '$label: the ${formatName(format)} importer failed on this file. '
      'This is a notemus bug; please report it with the file. (${e.message})',
      exitCode: ExitCode.software,
    );
  } on FormatException catch (e) {
    throw CliException(
      '$label: not a readable ${formatName(format)} file: ${e.message}',
    );
  } on UnsupportedError catch (e) {
    throw CliException('$label: ${e.message}');
  }
  if (selection.parts.isNotEmpty) {
    score = selectParts(score, selection.parts, label: label);
  }
  return LoadedScore(
    label: label,
    format: format,
    formatSource: source,
    score: score,
    warnings: warnings,
    tuneNumbers: tunes,
  );
}

/// The display name of a part: its group name, else its first staff's.
String? partName(StaffGroup group) {
  final name = group.name?.trim();
  if (name != null && name.isNotEmpty) return name;
  final staffName = group.staves.first.name?.trim();
  return staffName == null || staffName.isEmpty ? null : staffName;
}

/// [score] with only the parts (staff groups) named by [selectors]: 1-based
/// indices or part names (case-insensitive), in the order the score has them.
Score selectParts(Score score, List<String> selectors, {String? label}) {
  final groups = score.staffGroups;
  final keep = <int>{};
  for (final raw in selectors) {
    final selector = raw.trim();
    if (selector.isEmpty) continue;
    final index = int.tryParse(selector);
    if (index != null) {
      if (index < 1 || index > groups.length) {
        throw CliException.usage(
          'Part $index does not exist${label == null ? '' : ' in $label'}: '
          '${_describeParts(groups)}.',
        );
      }
      keep.add(index - 1);
      continue;
    }
    final matches = [
      for (var i = 0; i < groups.length; i++)
        if (partName(groups[i])?.toLowerCase() == selector.toLowerCase()) i,
    ];
    if (matches.isEmpty) {
      throw CliException.usage(
        'No part is named "$selector"${label == null ? '' : ' in $label'}: '
        '${_describeParts(groups)}.',
      );
    }
    keep.addAll(matches);
  }
  final sorted = keep.toList()..sort();
  return score.copyWith(staffGroups: [for (final i in sorted) groups[i]]);
}

String _describeParts(List<StaffGroup> groups) {
  if (groups.isEmpty) return 'the score has no parts';
  return 'the parts are ${[for (var i = 0; i < groups.length; i++) '${i + 1} (${partName(groups[i]) ?? 'unnamed'})'].join(', ')}';
}

String _text(Uint8List bytes) {
  final start =
      bytes.length >= 3 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF
      ? 3
      : 0;
  try {
    return utf8.decode(Uint8List.sublistView(bytes, start));
  } on FormatException {
    throw const FormatException('the file is not UTF-8 text');
  }
}
