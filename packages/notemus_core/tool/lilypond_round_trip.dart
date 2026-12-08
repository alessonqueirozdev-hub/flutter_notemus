// MusicXML -> LilyPond -> model round trip over a directory of scores.
//
//   dart run tool/lilypond_round_trip.dart <corpus-dir> [--out <dir>] [--only <text>]
//
// For every .mxl/.musicxml/.xml file: import it (model A), export A to LilyPond,
// import that LilyPond (model B), and compare A with B the way the round-trip
// tests do (test/support/model_signature.dart). Prints a summary in Markdown
// and, with --out, writes every LilyPond file there (to check with
// Humdrum tools or load in Verovio) plus report.json.

import 'dart:convert';
import 'dart:io';

import 'package:notemus_core/notemus_core.dart';

import '../test/support/model_signature.dart';

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln(
      'usage: dart run tool/lilypond_round_trip.dart <corpus-dir> '
      '[--out <dir>] [--only <text>]',
    );
    exitCode = 64;
    return;
  }
  final corpus = Directory(args.first);
  String? option(String name) {
    final i = args.indexOf(name);
    return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
  }

  final out = option('--out');
  final only = option('--only');
  if (out != null) Directory(out).createSync(recursive: true);

  final files =
      corpus
          .listSync()
          .whereType<File>()
          .where((f) => RegExp(r'\.(mxl|musicxml|xml)$').hasMatch(f.path))
          .where((f) => only == null || f.path.contains(only))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  var total = 0;
  var matched = 0;
  var identical = 0;
  var headerEqual = 0;
  final failures = <String, String>{};
  final missingByKind = <String, int>{};
  final extraByKind = <String, int>{};
  final exportWarnings = <String, int>{};
  final perFile = <Map<String, Object?>>[];

  for (final file in files) {
    final name = file.uri.pathSegments.last;
    try {
      final a = MusicXMLParser.scoreFromBytes(file.readAsBytesSync());
      final warnings = <String>[];
      final ly = LilyPondExporter.scoreToLilyPond(a, warnings: warnings);
      for (final w in warnings) {
        final kind = w.replaceAll(RegExp(r'^Staff \d+, measure \d+: '), '');
        final short = kind.length > 70 ? kind.substring(0, 70) : kind;
        exportWarnings[short] = (exportWarnings[short] ?? 0) + 1;
      }
      if (out != null) {
        File(
          '$out/${name.replaceAll(RegExp(r'\.[^.]+$'), '')}.ly',
        ).writeAsStringSync(ly);
      }
      final b = LilyPondParser.scoreFromLilyPond(ly);
      final diff = SigDiff(a, b);
      total += diff.total;
      matched += diff.matched;
      if (diff.isEqual) identical++;
      if (diff.headerEqual) headerEqual++;
      for (final m in diff.missing) {
        missingByKind[m.kind] = (missingByKind[m.kind] ?? 0) + 1;
      }
      for (final x in diff.extra) {
        extraByKind[x.kind] = (extraByKind[x.kind] ?? 0) + 1;
      }
      perFile.add({
        'file': name,
        'items': diff.total,
        'matched': diff.matched,
        'equal': diff.isEqual,
        'header_equal': diff.headerEqual,
        'sample': diff.isEqual ? null : diff.toString(),
      });
    } catch (e, st) {
      failures[name] = '$e\n${st.toString().split('\n').take(4).join('\n')}';
      perFile.add({'file': name, 'error': '$e'});
    }
  }

  String table(Map<String, int> counts) {
    final rows = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [
      '| kind | items |',
      '|---|---:|',
      for (final r in rows) '| ${r.key} | ${r.value} |',
    ].join('\n');
  }

  final summary = StringBuffer()
    ..writeln('# MusicXML -> LilyPond -> model round trip')
    ..writeln()
    ..writeln('| | |')
    ..writeln('|---|---:|')
    ..writeln('| files | ${files.length} |')
    ..writeln('| failed (exception) | ${failures.length} |')
    ..writeln('| identical models | $identical |')
    ..writeln('| identical headers | $headerEqual |')
    ..writeln(
      '| item agreement | ${(total == 0 ? 0 : 100 * matched / total).toStringAsFixed(2)} % ($matched / $total) |',
    )
    ..writeln()
    ..writeln('## Items lost (in the MusicXML model, not after LilyPond)')
    ..writeln()
    ..writeln(table(missingByKind))
    ..writeln()
    ..writeln(
      '## Items changed or added (after LilyPond, not in the MusicXML model)',
    )
    ..writeln()
    ..writeln(table(extraByKind))
    ..writeln()
    ..writeln('## Exporter warnings')
    ..writeln()
    ..writeln(table(exportWarnings));
  if (failures.isNotEmpty) {
    summary
      ..writeln()
      ..writeln('## Failures')
      ..writeln();
    failures.forEach(
      (k, v) => summary.writeln('- `$k`: ${v.split('\n').first}'),
    );
  }
  stdout.write(summary);

  if (out != null) {
    File('$out/report.json').writeAsStringSync(
      const JsonEncoder.withIndent(' ').convert({
        'files': files.length,
        'failed': failures.length,
        'identical': identical,
        'items': total,
        'matched': matched,
        'missing_by_kind': missingByKind,
        'extra_by_kind': extraByKind,
        'per_file': perFile,
      }),
    );
    File('$out/summary.md').writeAsStringSync(summary.toString());
  }
}
