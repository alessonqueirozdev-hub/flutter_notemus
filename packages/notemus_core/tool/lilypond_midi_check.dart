// Compares the MIDI the `lilypond` binary writes with the MIDI of our model,
// note by note.
//
//   dart run tool/lilypond_midi_check.dart export <musicxml-dir> <ly-dir>
//   dart run tool/lilypond_midi_check.dart import <ly-dir>
//
// export: for every <id>.midi in <ly-dir> (LilyPond's output for our export
// <id>.ly), the model is the MusicXML import of <musicxml-dir>/<id>.*: does
// the LilyPond file sound like the model it was written from?
// import: for every <id>.ly with an <id>.midi beside it, the model is our
// import of the .ly: does the importer read the file as LilyPond plays it?
//
// A note is its onset (in quarter notes from the start, as written ticks
// divided by the file's division) and its MIDI key; tempo does not matter.
// Grace notes are left out of our MIDI (LilyPond plays them off the beat),
// and a constant shift (LilyPond starts its file at an opening grace note)
// is taken out.
// Prints, per file and in total, the share of LilyPond's notes that our MIDI
// has, and of ours that LilyPond's has.

import 'dart:io';
import 'dart:typed_data';

import 'package:notemus_core/notemus_core.dart';

void main(List<String> args) {
  if (args.length < 2) {
    stderr.writeln(
      'usage: lilypond_midi_check.dart export <xml-dir> <ly-dir>'
      ' | import <ly-dir>',
    );
    exitCode = 64;
    return;
  }
  final mode = args[0];
  final lyDir = Directory(mode == 'export' ? args[2] : args[1]);
  final xmlDir = mode == 'export' ? Directory(args[1]) : null;
  var lilyTotal = 0, lilyFound = 0, oursTotal = 0, oursFound = 0;
  var files = 0, exact = 0, failed = 0;
  // The same over the files whose bars all last what their meter says: an
  // over-full bar (an import artefact) is played on by LilyPond and folded
  // back by the model's MIDI at the meter's barline, and a pickup the model
  // does not mark implicit is a full bar to the model's MIDI.
  var regLily = 0, regLilyFound = 0, regOurs = 0, regOursFound = 0;
  var regFiles = 0;
  final rows = <String>[];
  final midis =
      lyDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.midi'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final midi in midis) {
    final name = midi.uri.pathSegments.last;
    final id = name.substring(0, name.length - 5);
    try {
      Score score;
      if (xmlDir != null) {
        final source = xmlDir.listSync().whereType<File>().where((f) {
          final n = f.uri.pathSegments.last;
          return n.startsWith('$id.') && !n.endsWith('.ly');
        }).firstOrNull;
        if (source == null) continue;
        score = MusicXMLParser.scoreFromBytes(source.readAsBytesSync());
      } else {
        final ly = File('${lyDir.path}/$id.ly');
        if (!ly.existsSync()) continue;
        score = LilyPondParser.scoreFromLilyPond(ly.readAsStringSync());
      }
      final ours = _notes(
        MidiFileWriter.write(
          MidiMapper.fromScore(
            score,
            options: const MidiGenerationOptions(playGraceNotes: false),
          ),
        ),
      );
      ours.sort(_cmp);
      final heard = _notes(midi.readAsBytesSync())..sort(_cmp);
      var lily = heard;
      // Grace notes before the first beat move LilyPond's whole file later:
      // try the shifts the first notes suggest and keep the best.
      var best = _match(lily, ours);
      final shifts = <int>{
        for (final (t, k) in heard.take(24))
          for (final (u, j) in ours.take(24))
            if (k == j && t != u && (t - u).abs() < 960) t - u,
      };
      for (final shift in shifts) {
        final moved = [for (final (t, k) in heard) (t - shift, k)];
        final m = _match(moved, ours);
        if (m.$1 > best.$1) {
          best = m;
          lily = moved;
        }
      }
      final (a, b) = best;
      if (args.contains('--verbose')) {
        stdout.writeln('$id lily: $lily');
        stdout.writeln('$id ours: $ours');
      }
      files++;
      lilyTotal += lily.length;
      lilyFound += a;
      oursTotal += ours.length;
      oursFound += b;
      if (a == lily.length && b == ours.length) exact++;
      final ly = File('${lyDir.path}/$id.ly');
      final text = ly.existsSync() ? ly.readAsStringSync() : null;
      if (text != null &&
          !text.contains('Timing.measureLength') &&
          !text.contains('%{notemus:counted%}')) {
        regFiles++;
        regLily += lily.length;
        regLilyFound += a;
        regOurs += ours.length;
        regOursFound += b;
      }
      rows.add(
        '| $id | ${lily.length} | ${_pct(a, lily.length)} | '
        '${ours.length} | ${_pct(b, ours.length)} |',
      );
    } catch (e) {
      failed++;
      rows.add('| $id | error: $e | | | |');
    }
  }
  stdout
    ..writeln('# LilyPond MIDI against the model MIDI ($mode)')
    ..writeln()
    ..writeln('| | |')
    ..writeln('|---|---:|')
    ..writeln('| files | $files |')
    ..writeln('| failed | $failed |')
    ..writeln('| identical note lists | $exact |')
    ..writeln(
      '| LilyPond notes in model MIDI | ${_pct(lilyFound, lilyTotal)} '
      '($lilyFound / $lilyTotal) |',
    )
    ..writeln(
      '| model notes in LilyPond MIDI | ${_pct(oursFound, oursTotal)} '
      '($oursFound / $oursTotal) |',
    )
    ..writeln(
      '| files whose bars all fill their meter (pickups marked) | $regFiles |',
    )
    ..writeln(
      '| ... LilyPond notes in model MIDI | '
      '${_pct(regLilyFound, regLily)} ($regLilyFound / $regLily) |',
    )
    ..writeln(
      '| ... model notes in LilyPond MIDI | '
      '${_pct(regOursFound, regOurs)} ($regOursFound / $regOurs) |',
    )
    ..writeln()
    ..writeln('| file | LilyPond notes | found | model notes | found |')
    ..writeln('|---|---:|---:|---:|---:|');
  for (final r in rows) {
    if (args.contains('--all') ||
        !r.contains('100.00 % | ') ||
        r.split('|').where((c) => c.contains('100.00')).length < 2) {
      stdout.writeln(r);
    }
  }
}

String _pct(int a, int b) =>
    b == 0 ? '-' : '${(100 * a / b).toStringAsFixed(2)} %';

/// Note-ons as onset (quarters, 1/960 precision) and key.
List<(int, int)> _notes(Uint8List bytes) {
  final d = ByteData.sublistView(bytes);
  if (bytes.length < 14 ||
      String.fromCharCodes(bytes.sublist(0, 4)) != 'MThd') {
    throw const FormatException('not a MIDI file');
  }
  final division = d.getUint16(12);
  var pos = 8 + d.getUint32(4);
  final out = <(int, int)>[];
  while (pos + 8 <= bytes.length) {
    final id = String.fromCharCodes(bytes.sublist(pos, pos + 4));
    final len = d.getUint32(pos + 4);
    final end = pos + 8 + len;
    if (id == 'MTrk') {
      var p = pos + 8;
      var tick = 0;
      var status = 0;
      int vlq() {
        var v = 0;
        while (true) {
          final b = bytes[p++];
          v = (v << 7) | (b & 0x7F);
          if (b & 0x80 == 0) return v;
        }
      }

      while (p < end) {
        tick += vlq();
        var b = bytes[p];
        if (b & 0x80 != 0) {
          status = b;
          p++;
        }
        if (status == 0xFF) {
          p++; // type
          final l = vlq();
          p += l;
          continue;
        }
        if (status == 0xF0 || status == 0xF7) {
          final l = vlq();
          p += l;
          continue;
        }
        final kind = status & 0xF0;
        final a1 = bytes[p++];
        if (kind == 0xC0 || kind == 0xD0) continue;
        final a2 = bytes[p++];
        if (kind == 0x90 && a2 > 0) {
          out.add(((tick * 960 / division).round(), a1));
        }
      }
    }
    pos = end;
  }
  return out;
}

/// How many of [a] are in [b], and of [b] in [a] (multisets, onsets within
/// a 64th of a quarter).
(int, int) _match(List<(int, int)> a, List<(int, int)> b) {
  int count(List<(int, int)> x, List<(int, int)> y) {
    final pool = <int, List<int>>{};
    for (final (t, k) in y) {
      (pool[k] ??= []).add(t);
    }
    var found = 0;
    for (final (t, k) in x) {
      final list = pool[k];
      if (list == null) continue;
      final i = list.indexWhere((u) => (u - t).abs() <= 15);
      if (i >= 0) {
        list.removeAt(i);
        found++;
      }
    }
    return found;
  }

  return (count(a, b), count(b, a));
}

int _cmp((int, int) a, (int, int) b) =>
    a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2);
