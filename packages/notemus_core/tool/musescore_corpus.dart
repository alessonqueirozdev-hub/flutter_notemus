// MuseScore import and export measured on a corpus of paired files.
//
//   dart run tool/musescore_corpus.dart <dir> [--out <dir>] [--only <text>]
//
// <dir> holds, per piece, files sharing one stem: `<stem>.mscx` (MuseScore
// 2/3), `<stem>.mscz` (MuseScore 4) and `<stem>.mxl` (the same piece as
// compressed MusicXML). `tool/musescore_lieder.py fetch` builds such a
// directory from the pinned OpenScore Lieder corpus (see
// `tool/musescore_lieder.json`). For every piece it measures:
//
// * import: whether the .mscx and the .mscz read without error;
// * cross-check: the .mscx model and the .mscz model against the MusicXML
//   model of the same piece (test/support/model_signature.dart);
// * 3-vs-4: the .mscx model against the .mscz model;
// * round trip: MusicXML -> MuseScore 4 .mscx -> model, against the MusicXML
//   model, and the same through .mscz bytes.
//
// MuseScore has four voices per staff and no voice numbers of its own, and a
// MusicXML export numbers the voices of a piano's lower staff 5-8; the
// comparisons therefore number the voices of each bar of each staff by rank
// (1, 2, ... in order) on both sides. Beams are compared only in the round trip: MuseScore
// stores a beam only where the engraver overrode the automatic one, so the
// cross-check compares notes without their beam.
//
// The cross-check is reported twice: as is, and "adjusted" for four things
// the MusicXML importer reads differently from what the file says, not for
// losses on either side:
// * it ignores text placement (every text comes back "above");
// * it splits a tempo mark into its words (MusicText) and its metronome
//   (TempoMark without text), where the MuseScore importer keeps one
//   TempoMark with its words;
// * it reads `<accidental cautionary="yes" parentheses="no">` (MuseScore's
//   courtesy accidental) as a parenthesized accidental;
// * it repeats every direction of a multi-staff part (a piano's dynamics,
//   texts, tempo) on each staff of the part; the adjusted comparison keeps the
//   copy on the part's first staff only.

import 'dart:convert';
import 'dart:io';

import 'package:notemus_core/notemus_core.dart';

import '../test/support/model_signature.dart';

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln(
      'usage: dart run tool/musescore_corpus.dart <dir> [--out <dir>] '
      '[--only <text>] [--no-round-trip]',
    );
    exitCode = 64;
    return;
  }
  String? option(String name) {
    final i = args.indexOf(name);
    return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
  }

  final dir = Directory(args.first);
  final out = option('--out');
  final only = option('--only');
  final mxlDir = option('--mxl');
  final roundTrip = !args.contains('--no-round-trip');
  if (out != null) Directory(out).createSync(recursive: true);

  final stems =
      dir
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .where((n) => RegExp(r'\.(mscx|mscz|mxl)$').hasMatch(n))
          .map((n) => n.substring(0, n.lastIndexOf('.')))
          .where((n) => only == null || n.contains(only))
          .toSet()
          .toList()
        ..sort();

  final stats = <String, _Stat>{
    'mscx vs MusicXML': _Stat(),
    'mscz vs MusicXML': _Stat(),
    'mscx vs MusicXML (adjusted)': _Stat(),
    'mscz vs MusicXML (adjusted)': _Stat(),
    'mscx vs mscz': _Stat(),
    if (roundTrip) 'MusicXML -> mscx -> model': _Stat(),
    if (roundTrip) 'MusicXML -> mscz -> model': _Stat(),
  };
  final importFailures = <String, String>{};
  var mscxRead = 0, mscxTotal = 0, msczRead = 0, msczTotal = 0;
  final versions = <String, int>{};
  final warningsByKind = <String, int>{};
  final exportWarnings = <String, int>{};
  final perFile = <Map<String, Object?>>[];

  File? file(String stem, String ext) {
    final f = File('${dir.path}/$stem.$ext');
    return f.existsSync() ? f : null;
  }

  for (final stem in stems) {
    final row = <String, Object?>{'stem': stem};
    Score? xml, mscx, mscz;
    final mxl = mxlDir == null
        ? file(stem, 'mxl')
        : (File('$mxlDir/$stem.mxl').existsSync()
              ? File('$mxlDir/$stem.mxl')
              : null);
    if (mxl != null) {
      try {
        xml = MusicXMLParser.scoreFromBytes(mxl.readAsBytesSync());
      } catch (e) {
        row['mxl_error'] = '$e';
      }
    }
    for (final ext in ['mscx', 'mscz']) {
      final f = file(stem, ext);
      if (f == null) continue;
      final bytes = f.readAsBytesSync();
      if (ext == 'mscx') {
        mscxTotal++;
      } else {
        msczTotal++;
      }
      try {
        final text = MuseScoreParser.decodeBytes(bytes);
        final version =
            RegExp(
              r'<museScore version="([^"]+)"',
            ).firstMatch(text)?.group(1) ??
            '?';
        versions[version] = (versions[version] ?? 0) + 1;
        final warnings = <String>[];
        final score = MuseScoreParser.scoreFromBytes(bytes, warnings: warnings);
        for (final w in warnings) {
          final kind = w
              .replaceAll(RegExp(r'Staff \d+, measure \d+: '), '')
              .replaceAll(RegExp(r'\d+'), 'N');
          final short = kind.length > 90 ? kind.substring(0, 90) : kind;
          warningsByKind[short] = (warningsByKind[short] ?? 0) + 1;
        }
        if (ext == 'mscx') {
          mscx = score;
          mscxRead++;
        } else {
          mscz = score;
          msczRead++;
        }
      } catch (e, st) {
        importFailures['$stem.$ext'] =
            '$e\n${st.toString().split('\n').take(3).join('\n')}';
      }
    }

    void measure(
      String name,
      Score? a,
      Score? b, {
      required bool beams,
      bool adjusted = false,
    }) {
      if (a == null || b == null) return;
      final result = _compare(a, b, beams: beams, adjusted: adjusted);
      stats[name]!.add(result);
      row[name] = {
        'items': result.total,
        'matched': result.matched,
        'header': result.headerEqual,
        'sample': result.isEqual ? null : result.sample(),
      };
    }

    measure('mscx vs MusicXML', xml, mscx, beams: false);
    measure('mscz vs MusicXML', xml, mscz, beams: false);
    measure(
      'mscx vs MusicXML (adjusted)',
      xml,
      mscx,
      beams: false,
      adjusted: true,
    );
    measure(
      'mscz vs MusicXML (adjusted)',
      xml,
      mscz,
      beams: false,
      adjusted: true,
    );
    measure('mscx vs mscz', mscx, mscz, beams: true);

    if (roundTrip && xml != null) {
      try {
        final warnings = <String>[];
        final text = MuseScoreExporter.scoreToMscx(xml, warnings: warnings);
        for (final w in warnings) {
          final kind = w
              .replaceAll(RegExp(r'Staff \d+, measure \d+: '), '')
              .replaceAll(RegExp(r'\d+'), 'N');
          final short = kind.length > 90 ? kind.substring(0, 90) : kind;
          exportWarnings[short] = (exportWarnings[short] ?? 0) + 1;
        }
        if (out != null) File('$out/$stem.mscx').writeAsStringSync(text);
        measure(
          'MusicXML -> mscx -> model',
          xml,
          MuseScoreParser.scoreFromMscx(text),
          beams: true,
        );
        final bytes = MuseScoreExporter.scoreToMscz(xml);
        measure(
          'MusicXML -> mscz -> model',
          xml,
          MuseScoreParser.scoreFromBytes(bytes),
          beams: true,
        );
      } catch (e, st) {
        importFailures['$stem round trip'] =
            '$e\n${st.toString().split('\n').take(3).join('\n')}';
      }
    }
    perFile.add(row);
  }

  String table(Map<String, int> counts, {int limit = 40}) {
    final rows = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [
      '| kind | count |',
      '|---|---:|',
      for (final r in rows.take(limit)) '| ${r.key} | ${r.value} |',
    ].join('\n');
  }

  final summary = StringBuffer()
    ..writeln('# MuseScore corpus measurement')
    ..writeln()
    ..writeln('| | |')
    ..writeln('|---|---:|')
    ..writeln('| pieces | ${stems.length} |')
    ..writeln('| .mscx read | $mscxRead / $mscxTotal |')
    ..writeln('| .mscz read | $msczRead / $msczTotal |')
    ..writeln(
      '| file versions | ${(versions.entries.toList()..sort((a, b) => a.key.compareTo(b.key))).map((e) => '${e.key}: ${e.value}').join(', ')} |',
    )
    ..writeln()
    ..writeln(
      '| comparison | pieces | identical | headers equal | items | agreement |',
    )
    ..writeln('|---|---:|---:|---:|---:|---:|');
  stats.forEach((name, s) {
    summary.writeln(
      '| $name | ${s.files} | ${s.identical} | ${s.headers} | ${s.total} | '
      '${s.percent} |',
    );
  });
  stats.forEach((name, s) {
    summary
      ..writeln()
      ..writeln('## $name: items only on the left (missing)')
      ..writeln()
      ..writeln(table(s.missing))
      ..writeln()
      ..writeln('## $name: items only on the right (changed or extra)')
      ..writeln()
      ..writeln(table(s.extra));
  });
  summary
    ..writeln()
    ..writeln('## Import warnings')
    ..writeln()
    ..writeln(table(warningsByKind))
    ..writeln()
    ..writeln('## Export warnings (MusicXML models)')
    ..writeln()
    ..writeln(table(exportWarnings));
  if (importFailures.isNotEmpty) {
    summary
      ..writeln()
      ..writeln('## Failures')
      ..writeln();
    importFailures.forEach(
      (k, v) => summary.writeln('- `$k`: ${v.split('\n').first}'),
    );
  }
  stdout.write(summary);
  if (out != null) {
    File('$out/summary.md').writeAsStringSync(summary.toString());
    File('$out/report.json').writeAsStringSync(
      const JsonEncoder.withIndent(
        ' ',
      ).convert({'failures': importFailures, 'per_file': perFile}),
    );
  }
}

class _Stat {
  int files = 0, identical = 0, headers = 0, total = 0, matched = 0;
  final Map<String, int> missing = {};
  final Map<String, int> extra = {};

  void add(_Result r) {
    files++;
    if (r.isEqual) identical++;
    if (r.headerEqual) headers++;
    total += r.total;
    matched += r.matched;
    for (final m in r.missing) {
      missing[m.kind] = (missing[m.kind] ?? 0) + 1;
    }
    for (final x in r.extra) {
      extra[x.kind] = (extra[x.kind] ?? 0) + 1;
    }
  }

  String get percent => total == 0
      ? '-'
      : '${(100 * matched / total).toStringAsFixed(2)} % ($matched / $total)';
}

class _Result {
  _Result(this.headerA, this.headerB, List<SigItem> a, List<SigItem> b) {
    total = a.length;
    final pool = <String, List<SigItem>>{};
    for (final item in b) {
      (pool['${item.key}\u0000${item.token}'] ??= []).add(item);
    }
    for (final item in a) {
      final bucket = pool['${item.key}\u0000${item.token}'];
      if (bucket != null && bucket.isNotEmpty) {
        bucket.removeLast();
        matched++;
      } else {
        missing.add(item);
      }
    }
    for (final bucket in pool.values) {
      extra.addAll(bucket);
    }
  }

  final List<String> headerA;
  final List<String> headerB;
  int total = 0;
  int matched = 0;
  final List<SigItem> missing = [];
  final List<SigItem> extra = [];

  bool get headerEqual => headerA.join('\n') == headerB.join('\n');
  bool get isEqual => headerEqual && missing.isEmpty && extra.isEmpty;

  String sample() => [
    if (!headerEqual) ...[
      'header expected: ${headerA.join(' | ')}',
      'header actual:   ${headerB.join(' | ')}',
    ],
    for (final m in missing.take(12)) '- ${m.key} ${m.token}',
    for (final x in extra.take(12)) '+ ${x.key} ${x.token}',
  ].join('\n');
}

_Result _compare(
  Score a,
  Score b, {
  required bool beams,
  bool adjusted = false,
}) => _Result(
  scoreHeader(a),
  scoreHeader(b),
  _normalized(
    adjusted ? _withoutPartCopies(a, scoreItems(a)) : scoreItems(a),
    beams: beams,
    adjusted: adjusted,
  ),
  _normalized(scoreItems(b), beams: beams, adjusted: adjusted),
);

/// [items] without the copies of a multi-staff part's directions that the
/// MusicXML importer puts on the part's lower staves.
List<SigItem> _withoutPartCopies(Score score, List<SigItem> items) {
  final firstOf = <int, int>{};
  var index = 0;
  for (final group in score.staffGroups) {
    final first = index + 1;
    for (var i = 0; i < group.staves.length; i++) {
      index++;
      if (i > 0 && group.bracket == BracketType.brace) firstOf[index] = first;
    }
  }
  if (firstOf.isEmpty) return items;
  const directions = {'dynamic', 'text', 'tempo', 'repeat', 'octave'};
  final onFirst = <String>{
    for (final item in items)
      if (directions.contains(item.kind))
        '${item.key.split('/')[0]}/${item.key.split('/')[1]}|${item.token}',
  };
  return [
    for (final item in items)
      if (!(directions.contains(item.kind) &&
          firstOf.containsKey(int.parse(item.key.split('/')[0])) &&
          onFirst.contains(
            '${firstOf[int.parse(item.key.split('/')[0])]}/'
            '${item.key.split('/')[1]}|${item.token}',
          )))
        item,
  ];
}

/// Renumbers the voices of each bar of each staff by rank and, unless [beams], drops the beam
/// from note and chord tokens.
List<SigItem> _normalized(
  List<SigItem> items, {
  required bool beams,
  bool adjusted = false,
}) {
  final voicesByStaff = <String, Set<int>>{};
  for (final item in items) {
    final parts = item.key.split('/');
    final voice = int.tryParse(parts[2]);
    if (voice != null) {
      (voicesByStaff['${parts[0]}/${parts[1]}'] ??= {}).add(voice);
    }
  }
  final rank = <String, Map<int, int>>{
    for (final entry in voicesByStaff.entries)
      entry.key: {
        for (final (i, v) in (entry.value.toList()..sort()).indexed) v: i + 1,
      },
  };
  final beam = RegExp(r',beam:[a-z]+');
  final tempo = RegExp(r'^tempo\(([a-zA-Z]+),([^,]*),(.*)\)$');
  final text = RegExp(r'^text\(([a-zA-Z]+),(.*),([a-z]+)\)$');
  final result = <SigItem>[];
  for (final item in items) {
    final parts = item.key.split('/');
    final voice = int.tryParse(parts[2]);
    if (voice != null) parts[2] = '${rank['${parts[0]}/${parts[1]}']![voice]}';
    final key = parts.join('/');
    var token = beams ? item.token : item.token.replaceAll(beam, ',beam:-');
    if (adjusted) {
      final t = tempo.firstMatch(token);
      if (t != null && t.group(3) != 'null') {
        result.add(SigItem(key, 'text(expression,${t.group(3)},-)'));
        token = 'tempo(${t.group(1)},${t.group(2)},null)';
      }
      final x = text.firstMatch(token);
      if (x != null) token = 'text(${x.group(1)},${x.group(2)},-)';
      token = token.replaceAll('par:parentheses', 'par:none');
    }
    result.add(SigItem(key, token));
  }
  return result;
}
