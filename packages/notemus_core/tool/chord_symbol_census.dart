// Chord symbols over a directory of MusicXML scores: how many the files
// hold, how many the importer reads, and how many survive a round trip
// through every format that can carry them.
//
//   dart run tool/chord_symbol_census.dart <corpus-dir> [--json <file>]
//
// "In the files" counts the `<harmony>` elements that name a chord (a
// `<root>`, or a `<kind>` of none: N.C.). "Imported" counts the chord
// symbols of the imported model: `ChordSymbol`s, and, to measure a model
// from before they existed, `MusicText`s of `TextType.chord` and
// `HarmonicLabel`s. For each format, the model is written and read back,
// and a symbol counts as round-tripped when the same text comes back in the
// same bar of the same staff.

import 'dart:convert';
import 'dart:io';

import 'package:notemus_core/notemus_core.dart';

/// The chord symbols of [score] as "staff:bar:text", in order.
List<String> chordKeys(Score score) {
  final out = <String>[];
  final staves = score.allStaves;
  for (var s = 0; s < staves.length; s++) {
    final measures = staves[s].measures;
    for (var m = 0; m < measures.length; m++) {
      for (final e in measures[m].allElements) {
        final String? text = switch (e) {
          MusicText(type: TextType.chord, :final text) => text,
          HarmonicLabel(:final symbol) => symbol,
          _ => null,
        };
        if (text != null && text.trim().isNotEmpty) {
          out.add('$s:$m:${text.trim()}');
        }
      }
    }
  }
  return out;
}

int _matches(List<String> a, List<String> b) {
  final rest = <String, int>{};
  for (final k in b) {
    rest[k] = (rest[k] ?? 0) + 1;
  }
  var n = 0;
  for (final k in a) {
    final c = rest[k] ?? 0;
    if (c > 0) {
      rest[k] = c - 1;
      n++;
    }
  }
  return n;
}

final RegExp _harmony = RegExp(r'<harmony[\s>][\s\S]*?</harmony>');

int harmonyElements(String xml) {
  var n = 0;
  for (final m in _harmony.allMatches(xml)) {
    final h = m.group(0)!;
    if (h.contains('<root>') ||
        h.contains('<root ') ||
        RegExp(r'<kind[^>]*>\s*none\s*</kind>').hasMatch(h)) {
      n++;
    }
  }
  return n;
}

const _formats = <String, NotationFileFormat>{
  'MusicXML': NotationFileFormat.musicXml,
  'MEI': NotationFileFormat.mei,
  'MuseScore': NotationFileFormat.mscx,
  'ABC': NotationFileFormat.abc,
  'Humdrum': NotationFileFormat.humdrum,
  'LilyPond': NotationFileFormat.lilyPond,
  'Guitar Pro': NotationFileFormat.guitarPro,
  'JSON': NotationFileFormat.json,
};

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln(
      'usage: dart run tool/chord_symbol_census.dart <corpus-dir> '
      '[--json <file>]',
    );
    exitCode = 64;
    return;
  }
  final jsonOut = args.contains('--json')
      ? args[args.indexOf('--json') + 1]
      : null;
  final files =
      Directory(args.first)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => RegExp(r'\.(mxl|musicxml|xml)$').hasMatch(f.path))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  var inFiles = 0;
  var filesWith = 0;
  var imported = 0;
  final kept = {for (final k in _formats.keys) k: 0};
  final failed = {for (final k in _formats.keys) k: 0};
  final perFile = <Map<String, Object?>>[];

  for (final file in files) {
    final bytes = file.readAsBytesSync();
    final name = file.uri.pathSegments.last;
    String xml;
    try {
      xml = MusicXMLParser.decodeBytes(bytes);
    } catch (_) {
      continue;
    }
    final count = harmonyElements(xml);
    if (count == 0) continue;
    inFiles += count;
    filesWith++;
    final Score score;
    try {
      score = MusicXMLParser.scoreFromBytes(bytes);
    } catch (e) {
      perFile.add({'file': name, 'inFile': count, 'error': '$e'});
      continue;
    }
    final keys = chordKeys(score);
    imported += keys.length;
    final row = <String, Object?>{
      'file': name,
      'inFile': count,
      'imported': keys.length,
    };
    for (final entry in _formats.entries) {
      try {
        final out = NotationConverter.write(score, entry.value);
        final back = NotationConverter.read(out, entry.value);
        final n = _matches(keys, chordKeys(back));
        kept[entry.key] = kept[entry.key]! + n;
        row[entry.key] = n;
      } catch (e) {
        failed[entry.key] = failed[entry.key]! + 1;
        row[entry.key] = 'error';
      }
    }
    perFile.add(row);
  }

  final b = StringBuffer()
    ..writeln('Scores: ${files.length}, with chord symbols: $filesWith')
    ..writeln('Chord symbols in the files: $inFiles')
    ..writeln('Imported: $imported')
    ..writeln()
    ..writeln('| Format | Round-tripped | Files that failed |')
    ..writeln('|---|---:|---:|');
  for (final k in _formats.keys) {
    b.writeln('| $k | ${kept[k]} | ${failed[k]} |');
  }
  stdout.write(b);
  if (jsonOut != null) {
    File(jsonOut).writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'scores': files.length,
        'scoresWithChordSymbols': filesWith,
        'inFiles': inFiles,
        'imported': imported,
        'roundTripped': kept,
        'failed': failed,
        'files': perFile,
      }),
    );
  }
}
