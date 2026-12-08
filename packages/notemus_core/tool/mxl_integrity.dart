// Measures whether the MusicXML importer builds the bars and voices the file
// encodes.
//
//   dart run tool/mxl_integrity.dart <corpus-dir> [--verovio <dir>]
//       [--manifest <manifest.json> --fast] [--only <text>] [--json <out>]
//       [--examples N]
//
// <corpus-dir> holds `.xml`, `.musicxml` and `.mxl` files (the engraving
// bench downloads its corpus into `tool/engraving_bench/work/corpus`). With
// `--verovio <dir>`, `<dir>/<stem>.json` is Verovio's reading of the same file
// (written by `tool/mxl_integrity_verovio.py`) and every note's onset is
// compared with it. `--manifest` + `--fast` keeps the bench's fast subset.
//
// For every file the tool reads the XML itself, as a second, deliberately
// simple reader that only follows the time cursor of the MusicXML 4.0 spec
// (`<duration>`, `<backup>`, `<forward>`, `<chord/>`, `<grace/>`), and
// imports the file with `MusicXMLParser.scoreFromBytes`. It then reports, per
// staff and bar:
//
// * bar length against the meter, per part (a piano voice crosses staves):
//   OVERFULL (a voice longer than the meter), SHORT (no voice fills it) and
//   PICKUP (a short first bar), each split by whether the FILE's own
//   durations say the same ("as written") or the importer made it so
//   ("import"); a short pickup the model does not mark implicit is counted
//   on its own;
// * voices: the model's voices with rhythmic content against the distinct
//   `<voice>` numbers of that staff's notes in the file (more = excess), and
//   voices left without any rhythmic content;
// * tuplets: noteheads the file puts under a `<time-modification>` against
//   noteheads the model puts inside a Tuplet (per part and bar; a deficit is
//   a chord tone or a note that escaped its tuplet);
// * the cursor: `<backup>`s that reach before the barline and notes or
//   forwards that run past the meter's end (properties of the file);
// * with Verovio: the multiset of (onset in the bar, MIDI key) of every
//   non-grace note, per bar (all staves together), against Verovio's.
//
// The numbers are printed as a Markdown table; `--json` also writes the
// per-file detail with up to `--examples` bar labels per category.

import 'dart:convert';
import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:xml/xml.dart';

const double _tol = 1e-4;

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln(
      'usage: dart run tool/mxl_integrity.dart <corpus-dir> [--verovio <dir>]'
      ' [--manifest <file> --fast] [--only <text>] [--json <out>]'
      ' [--examples N]',
    );
    exitCode = 64;
    return;
  }
  String? option(String name) {
    final i = args.indexOf(name);
    return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
  }

  final corpus = Directory(args.first);
  final verovioDir = option('--verovio');
  final only = option('--only');
  final jsonOut = option('--json');
  final examples = int.tryParse(option('--examples') ?? '') ?? 8;
  Set<String>? fastIds;
  final manifest = option('--manifest');
  if (manifest != null && args.contains('--fast')) {
    final data = jsonDecode(File(manifest).readAsStringSync()) as Map;
    fastIds = {
      for (final f in (data['files'] as List).cast<Map>())
        if (f['fast'] == true) f['id'] as String,
    };
  }

  final files = corpus.listSync().whereType<File>().where((f) {
    final name = f.uri.pathSegments.last;
    if (!RegExp(r'\.(xml|musicxml|mxl)$').hasMatch(name)) return false;
    if (only != null && !name.contains(only)) return false;
    if (fastIds != null && !fastIds.contains(_stem(name))) return false;
    return true;
  }).toList()..sort((a, b) => a.path.compareTo(b.path));

  final total = _Tally();
  final perFile = <Map<String, Object?>>[];
  for (final file in files) {
    final name = file.uri.pathSegments.last;
    final tally = _Tally();
    try {
      _measureFile(file, tally, verovioDir, examples);
    } catch (error) {
      tally.failed = 1;
      tally.error = '$error'.split('\n').first;
    }
    total.add(tally);
    perFile.add({'file': name, ...tally.toJson()});
  }

  stdout.writeln(_summary(total, files.length, verovioDir != null));
  if (jsonOut != null) {
    File(jsonOut).writeAsStringSync(
      const JsonEncoder.withIndent(
        ' ',
      ).convert({'total': total.toJson(), 'files': perFile}),
    );
  }
}

String _stem(String name) => name.substring(0, name.lastIndexOf('.'));

/// Counters for one file, or summed over the corpus.
class _Tally {
  int failed = 0;
  String? error;
  int staffBars = 0;
  int partBars = 0;
  int overfullImport = 0;
  int overfullWritten = 0;
  int shortImport = 0;
  int shortWritten = 0;
  int pickups = 0;
  int pickupsUnmarked = 0;
  int excessVoiceBars = 0;
  int excessVoices = 0;
  int emptyVoices = 0;
  int tupletNotesFile = 0;
  int tupletNotesModel = 0;
  int tupletDeficitBars = 0;
  int negativeBackups = 0;
  int voiceOverlaps = 0;
  int pastEndBars = 0;
  int importWarnings = 0;
  int overfullWarnings = 0;
  // Onsets against Verovio.
  int compared = 0;
  int measureCountMismatch = 0;
  int bars = 0;
  int barsDisagreeing = 0;
  int oursNotes = 0;
  int theirNotes = 0;
  int matched = 0;
  int matchedOnset = 0;
  final Map<String, List<String>> examples = {};

  void example(String category, String label, int limit) {
    final list = examples.putIfAbsent(category, () => <String>[]);
    if (list.length < limit) list.add(label);
  }

  void add(_Tally o) {
    failed += o.failed;
    staffBars += o.staffBars;
    partBars += o.partBars;
    overfullImport += o.overfullImport;
    overfullWritten += o.overfullWritten;
    shortImport += o.shortImport;
    shortWritten += o.shortWritten;
    pickups += o.pickups;
    pickupsUnmarked += o.pickupsUnmarked;
    excessVoiceBars += o.excessVoiceBars;
    excessVoices += o.excessVoices;
    emptyVoices += o.emptyVoices;
    tupletNotesFile += o.tupletNotesFile;
    tupletNotesModel += o.tupletNotesModel;
    tupletDeficitBars += o.tupletDeficitBars;
    negativeBackups += o.negativeBackups;
    voiceOverlaps += o.voiceOverlaps;
    pastEndBars += o.pastEndBars;
    importWarnings += o.importWarnings;
    overfullWarnings += o.overfullWarnings;
    compared += o.compared;
    measureCountMismatch += o.measureCountMismatch;
    bars += o.bars;
    barsDisagreeing += o.barsDisagreeing;
    oursNotes += o.oursNotes;
    theirNotes += o.theirNotes;
    matched += o.matched;
    matchedOnset += o.matchedOnset;
  }

  Map<String, Object?> toJson() => {
    if (failed > 0) 'failed': failed,
    'error': ?error,
    'staffBars': staffBars,
    'partBars': partBars,
    'overfullImport': overfullImport,
    'overfullWritten': overfullWritten,
    'shortImport': shortImport,
    'shortWritten': shortWritten,
    'pickups': pickups,
    'pickupsUnmarked': pickupsUnmarked,
    'excessVoiceBars': excessVoiceBars,
    'excessVoices': excessVoices,
    'emptyVoices': emptyVoices,
    'tupletNotesFile': tupletNotesFile,
    'tupletNotesModel': tupletNotesModel,
    'tupletDeficitBars': tupletDeficitBars,
    'negativeBackups': negativeBackups,
    'voiceOverlaps': voiceOverlaps,
    'pastEndBars': pastEndBars,
    'importWarnings': importWarnings,
    'overfullWarnings': overfullWarnings,
    'compared': compared,
    'measureCountMismatch': measureCountMismatch,
    'bars': bars,
    'barsDisagreeing': barsDisagreeing,
    'oursNotes': oursNotes,
    'theirNotes': theirNotes,
    'matched': matched,
    'matchedOnset': matchedOnset,
    if (examples.isNotEmpty) 'examples': examples,
  };
}

String _pct(int a, int b) =>
    b == 0 ? '-' : '${(100.0 * a / b).toStringAsFixed(2)}%';

String _summary(_Tally t, int files, bool withVerovio) {
  final b = StringBuffer()
    ..writeln('| Metric | Value |')
    ..writeln('|---|---:|')
    ..writeln('| files | $files |')
    ..writeln('| files that failed to import | ${t.failed} |')
    ..writeln('| staff-bars | ${t.staffBars} |')
    ..writeln('| part-bars | ${t.partBars} |')
    ..writeln('| overfull, by the import | ${t.overfullImport} |')
    ..writeln('| overfull, as written in the file | ${t.overfullWritten} |')
    ..writeln('| short (not first bar), by the import | ${t.shortImport} |')
    ..writeln('| short (not first bar), as written | ${t.shortWritten} |')
    ..writeln('| short first bars (pickups) | ${t.pickups} |')
    ..writeln('| pickups not marked implicit | ${t.pickupsUnmarked} |')
    ..writeln('| staff-bars with excess voices | ${t.excessVoiceBars} |')
    ..writeln('| excess voices | ${t.excessVoices} |')
    ..writeln('| voices with no rhythmic content | ${t.emptyVoices} |')
    ..writeln('| tuplet noteheads in the file | ${t.tupletNotesFile} |')
    ..writeln('| tuplet noteheads in the model | ${t.tupletNotesModel} |')
    ..writeln('| part-bars with a tuplet deficit | ${t.tupletDeficitBars} |')
    ..writeln('| `<backup>` before the barline (file) | ${t.negativeBackups} |')
    ..writeln(
      '| notes overlapping their own `<voice>` (file) | ${t.voiceOverlaps} |',
    )
    ..writeln('| part-bars running past the meter (file) | ${t.pastEndBars} |')
    ..writeln('| importer warnings | ${t.importWarnings} |')
    ..writeln('| importer overfull-bar warnings | ${t.overfullWarnings} |');
  if (withVerovio) {
    b
      ..writeln('| files compared with Verovio | ${t.compared} |')
      ..writeln(
        '| files with a different bar count | ${t.measureCountMismatch} |',
      )
      ..writeln('| bars compared | ${t.bars} |')
      ..writeln(
        '| bars whose onsets differ | ${t.barsDisagreeing}'
        ' (${_pct(t.barsDisagreeing, t.bars)}) |',
      )
      ..writeln('| notes (ours / Verovio) | ${t.oursNotes} / ${t.theirNotes} |')
      ..writeln(
        '| notes matching onset+key | ${t.matched}'
        ' (${_pct(t.matched, t.theirNotes)} of Verovio\'s) |',
      )
      ..writeln(
        '| notes matching onset | ${t.matchedOnset}'
        ' (${_pct(t.matchedOnset, t.theirNotes)} of Verovio\'s) |',
      );
  }
  return b.toString();
}

// ── The file, read by the spec ─────────────────────────────────────────────

/// What the file itself says about one bar of one part.
class _RawBar {
  _RawBar(this.label);
  final String label;

  /// Meter capacity in quarter notes, or null (no meter, senza-misura).
  double? capacity;

  /// Per staff: where each `<voice>`'s content ends, in quarter notes.
  final Map<int, Map<String, double>> voiceEnds = {};

  /// Per staff: the `<voice>` numbers its notes carry.
  final Map<int, Set<String>> voices = {};
  int tupletNotes = 0;
  int negativeBackups = 0;

  /// Notes that start before their `<voice>` on that staff has ended: the
  /// file reuses one voice number for two simultaneous lines.
  int overlaps = 0;
  bool pastEnd = false;
}

List<List<_RawBar>> _readParts(XmlDocument doc) {
  final root = doc.rootElement;
  final partBars = <List<_RawBar>>[];
  if (root.name.local == 'score-timewise') {
    final byPart = <int, List<XmlElement>>{};
    for (final m in root.findElements('measure')) {
      final parts = m.findElements('part').toList();
      for (var p = 0; p < parts.length; p++) {
        (byPart[p] ??= []).add(parts[p]);
      }
    }
    for (final p in (byPart.keys.toList()..sort())) {
      partBars.add(_readBars(byPart[p]!, (e) => e));
    }
    return partBars;
  }
  for (final part in root.findElements('part')) {
    partBars.add(_readBars(part.findElements('measure').toList(), (e) => e));
  }
  return partBars;
}

List<_RawBar> _readBars(
  List<XmlElement> measures,
  XmlElement Function(XmlElement) content,
) {
  var divisions = 1.0;
  double? capacity;
  final bars = <_RawBar>[];
  for (final m in measures) {
    final bar = _RawBar(m.getAttribute('number') ?? '?');
    var cursor = 0.0;
    for (final child in content(m).childElements) {
      switch (child.name.local) {
        case 'attributes':
          final d = double.tryParse(_text(child, 'divisions') ?? '');
          if (d != null && d > 0) divisions = d;
          for (final time in child.findElements('time')) {
            if (time.findElements('senza-misura').isNotEmpty) {
              capacity = null;
              continue;
            }
            var total = 0.0;
            final beats = time.findElements('beats').toList();
            final types = time.findElements('beat-type').toList();
            for (var i = 0; i < beats.length && i < types.length; i++) {
              final type = double.tryParse(types[i].innerText.trim()) ?? 4;
              for (final term in beats[i].innerText.split('+')) {
                total += (double.tryParse(term.trim()) ?? 0) * 4 / type;
              }
            }
            capacity = total > 0 ? total : null;
          }
        case 'note':
          final staff = int.tryParse(_text(child, 'staff') ?? '') ?? 1;
          final voice = _text(child, 'voice') ?? '1';
          final grace = child.findElements('grace').isNotEmpty;
          final chord = child.findElements('chord').isNotEmpty;
          final tm = child.findElements('time-modification').firstOrNull;
          if (!grace && tm != null && child.findElements('rest').isEmpty) {
            final a = int.tryParse(_text(tm, 'actual-notes') ?? '');
            final n = int.tryParse(_text(tm, 'normal-notes') ?? '');
            if (a != null && n != null && a != n) bar.tupletNotes++;
          }
          (bar.voices[staff] ??= {}).add(voice);
          if (grace) break;
          final d =
              (double.tryParse(_text(child, 'duration') ?? '') ?? 0) /
              divisions;
          if (chord) {
            // A chord tone shares its base note's onset, which is `cursor`
            // minus the base's duration; its end is the base's end.
            break;
          }
          final ends = bar.voiceEnds[staff] ??= {};
          if (cursor < (ends[voice] ?? 0) - _tol) bar.overlaps++;
          cursor += d;
          if ((ends[voice] ?? 0) < cursor) ends[voice] = cursor;
        case 'backup':
          cursor -=
              (double.tryParse(_text(child, 'duration') ?? '') ?? 0) /
              divisions;
          if (cursor < -_tol) {
            bar.negativeBackups++;
            cursor = 0;
          }
        case 'forward':
          cursor +=
              (double.tryParse(_text(child, 'duration') ?? '') ?? 0) /
              divisions;
          final voice = _text(child, 'voice');
          if (voice != null) {
            final staff = int.tryParse(_text(child, 'staff') ?? '') ?? 1;
            final ends = bar.voiceEnds[staff] ??= {};
            if ((ends[voice] ?? 0) < cursor) ends[voice] = cursor;
          }
      }
      final cap = capacity;
      if (cap != null && cursor > cap + _tol) bar.pastEnd = true;
    }
    bar.capacity = capacity;
    bars.add(bar);
  }
  return bars;
}

String? _text(XmlElement e, String name) =>
    e.findElements(name).firstOrNull?.innerText.trim();

int _staffCount(XmlElement part) {
  var count = 1;
  for (final e in part.findAllElements('staves')) {
    final n = int.tryParse(e.innerText.trim());
    if (n != null && n > count) count = n;
  }
  for (final e in part.findAllElements('staff')) {
    final n = int.tryParse(e.innerText.trim());
    if (n != null && n > count) count = n;
  }
  return count;
}

// ── The model ──────────────────────────────────────────────────────────────

/// Rhythmic value (whole notes) per voice that has any, and the voices that
/// have none.
({Map<int, double> values, int empty}) _voiceValues(Measure m) {
  if (m is MultiVoiceMeasure) {
    final values = <int, double>{};
    var empty = 0;
    for (final v in m.voices) {
      var total = 0.0;
      for (final e in v.elements) {
        total += Measure.musicalValueOf(e);
      }
      if (total > 0) {
        values[v.number] = total;
      } else {
        empty++;
      }
    }
    return (values: values, empty: empty);
  }
  final values = m.musicalValueByVoice;
  return (values: values, empty: 0);
}

int _tupletHeads(MusicalElement e, {bool inside = false}) {
  if (e is Tuplet) {
    var n = 0;
    for (final c in e.elements) {
      n += _tupletHeads(c, inside: true);
    }
    return n;
  }
  if (!inside) return 0;
  if (e is Note) return e.isGraceNote ? 0 : 1;
  if (e is Chord) {
    return e.notes.every((n) => n.isGraceNote) ? 0 : e.notes.length;
  }
  return 0;
}

Iterable<List<MusicalElement>> _voiceLists(Measure m) sync* {
  if (m is MultiVoiceMeasure) {
    yield m.elements;
    for (final v in m.voices) {
      yield v.elements;
    }
  } else {
    yield m.elements;
  }
}

/// (onset in quarters × 1000, MIDI key) of every non-grace note of [m].
void _onsets(Measure m, int transpose, List<(int, int)> out) {
  void walk(
    List<MusicalElement> elements,
    double start,
    double scale,
    void Function(double) end,
  ) {
    var t = start;
    for (final e in elements) {
      if (e is Tuplet) {
        final ratio = e.actualNotes > 0 ? e.normalNotes / e.actualNotes : 1.0;
        walk(e.elements, t, scale * ratio, (v) => t = v);
        continue;
      }
      final key = (t * 4 * 1000).round();
      if (e is Note && !e.isGraceNote) {
        out.add((key, e.pitch.midiNumber + transpose));
      } else if (e is Chord) {
        for (final n in e.notes) {
          if (!n.isGraceNote) out.add((key, n.pitch.midiNumber + transpose));
        }
      }
      t += Measure.musicalValueOf(e) * scale;
    }
    end(t);
  }

  for (final list in _voiceLists(m)) {
    walk(list, 0, 1, (_) {});
  }
}

void _measureFile(File file, _Tally tally, String? verovioDir, int examples) {
  final bytes = file.readAsBytesSync();
  final xml = MusicXMLParser.decodeBytes(bytes);
  final doc = XmlDocument.parse(xml);
  final warnings = <String>[];
  final score = MusicXMLParser.scoreFromMusicXML(xml, warnings: warnings);
  tally.importWarnings = warnings.length;
  tally.overfullWarnings = warnings
      .where((w) => w.contains('whole notes in voice'))
      .length;

  final rawParts = _readParts(doc);
  final root = doc.rootElement;
  final staffCounts = root.name.local == 'score-timewise'
      ? List<int>.filled(rawParts.length, 1)
      : [for (final p in root.findElements('part')) _staffCount(p)];
  final staves = score.allStaves;

  var staffIndex = 0;
  for (var p = 0; p < rawParts.length; p++) {
    final raw = rawParts[p];
    final partStaves = <Staff>[];
    for (var s = 0; s < staffCounts[p]; s++) {
      if (staffIndex < staves.length) partStaves.add(staves[staffIndex]);
      staffIndex++;
    }
    // Tuplet noteheads per part-bar (cross-staff notes move between staves).
    for (var b = 0; b < raw.length; b++) {
      var model = 0;
      for (final staff in partStaves) {
        if (b >= staff.measures.length) continue;
        for (final list in _voiceLists(staff.measures[b])) {
          for (final e in list) {
            model += _tupletHeads(e);
          }
        }
      }
      tally.tupletNotesFile += raw[b].tupletNotes;
      tally.tupletNotesModel += model;
      if (model < raw[b].tupletNotes) {
        tally.tupletDeficitBars++;
        tally.example('tupletDeficit', 'p${p + 1} m${raw[b].label}', examples);
      }
      tally.negativeBackups += raw[b].negativeBackups;
      tally.voiceOverlaps += raw[b].overlaps;
      if (raw[b].pastEnd) tally.pastEndBars++;
    }

    for (var s = 0; s < partStaves.length; s++) {
      final staff = partStaves[s];
      final staffNumber = staffCounts[p] == 1 ? null : s + 1;
      for (var b = 0; b < staff.measures.length; b++) {
        final m = staff.measures[b];
        final rawBar = b < raw.length ? raw[b] : null;
        final label =
            'p${p + 1}${staffNumber == null ? '' : 's$staffNumber'}'
            ' m${rawBar?.label ?? b + 1}';
        tally.staffBars++;
        final v = _voiceValues(m);
        tally.emptyVoices += v.empty;
        if (v.empty > 0) tally.example('emptyVoice', label, examples);

        final fileVoices = rawBar == null
            ? 0
            : rawBar.voices[staffNumber ?? 1]?.length ??
                  (staffNumber == null
                      ? rawBar.voices.values.fold<int>(
                          0,
                          (a, e) => a + e.length,
                        )
                      : 0);
        final modelVoices = v.values.length;
        if (rawBar != null && modelVoices > fileVoices && fileVoices > 0) {
          tally.excessVoiceBars++;
          tally.excessVoices += modelVoices - fileVoices;
          tally.example('excessVoice', label, examples);
        }
      }
    }

    // Bar length per PART: a voice may cross to the other staff of a piano
    // (its notes live on the staff its beam starts on), so one staff alone
    // can be short where the part is not.
    TimeSignature? meter;
    final barCount = partStaves.isEmpty ? 0 : partStaves.first.measures.length;
    for (var b = 0; b < barCount; b++) {
      final rawBar = b < raw.length ? raw[b] : null;
      final label = 'p${p + 1} m${rawBar?.label ?? b + 1}';
      tally.partBars++;
      final first = partStaves.first.measures[b];
      meter = first.timeSignature ?? meter;
      final meterNow = meter;
      if (meterNow == null || meterNow.isFreeTime) continue;
      final capacity = meterNow.measureValue;
      var longest = 0.0;
      for (final staff in partStaves) {
        if (b >= staff.measures.length) continue;
        for (final value in _voiceValues(staff.measures[b]).values.values) {
          if (value > longest) longest = value;
        }
      }
      var fileLongest = 0.0;
      for (final ends
          in rawBar?.voiceEnds.values ?? const <Map<String, double>>[]) {
        for (final end in ends.values) {
          if (end / 4 > fileLongest) fileLongest = end / 4;
        }
      }
      final fileCapacity = (rawBar?.capacity ?? capacity * 4) / 4;
      if (longest > capacity + _tol) {
        if (fileLongest > fileCapacity + _tol) {
          tally.overfullWritten++;
          tally.example('overfullWritten', label, examples);
        } else {
          tally.overfullImport++;
          tally.example('overfullImport', label, examples);
        }
      } else if (longest < capacity - _tol && longest > 0) {
        if (b == 0) {
          tally.pickups++;
          if (!first.isImplicit) {
            tally.pickupsUnmarked++;
            tally.example('pickupUnmarked', label, examples);
          }
        } else if (fileLongest < fileCapacity - _tol) {
          tally.shortWritten++;
        } else {
          tally.shortImport++;
          tally.example('shortImport', label, examples);
        }
      }
    }
  }

  if (verovioDir == null) return;
  final ref = File('$verovioDir/${_stem(file.uri.pathSegments.last)}.json');
  if (!ref.existsSync()) return;
  final data = jsonDecode(ref.readAsStringSync()) as Map;
  final measures = data['measures'] as List?;
  if (measures == null) return;
  final barCount = staves.fold<int>(
    0,
    (a, s) => s.measures.length > a ? s.measures.length : a,
  );
  tally.compared = 1;
  if (measures.length != barCount) {
    tally.measureCountMismatch = 1;
    return;
  }
  for (var b = 0; b < barCount; b++) {
    final ours = <(int, int)>[];
    for (final staff in staves) {
      if (b >= staff.measures.length) continue;
      final t = staff.transposition;
      _onsets(
        staff.measures[b],
        t == null ? 0 : t.chromatic + 12 * t.octaveChange,
        ours,
      );
    }
    final theirs = [
      for (final n in ((measures[b] as Map)['notes'] as List).cast<List>())
        (((n[0] as num) * 1000).round(), (n[1] as num).toInt()),
    ];
    tally.bars++;
    tally.oursNotes += ours.length;
    tally.theirNotes += theirs.length;
    final both = _multisetMatch(ours, theirs);
    final onsetOnly = _multisetMatch(
      [for (final o in ours) (o.$1, 0)],
      [for (final o in theirs) (o.$1, 0)],
    );
    tally.matched += both;
    tally.matchedOnset += onsetOnly;
    if (onsetOnly != theirs.length || onsetOnly != ours.length) {
      tally.barsDisagreeing++;
      final label = (measures[b] as Map)['n'] ?? '${b + 1}';
      tally.example('onsetDiffers', 'm$label', examples);
    }
  }
}

/// Size of the multiset intersection, with onsets equal within 1/1000 of a
/// quarter (rounding of thirds and fifths).
int _multisetMatch(List<(int, int)> a, List<(int, int)> b) {
  final counts = <(int, int), int>{};
  for (final x in a) {
    counts[x] = (counts[x] ?? 0) + 1;
  }
  var hit = 0;
  final missed = <(int, int)>[];
  for (final y in b) {
    final c = counts[y] ?? 0;
    if (c > 0) {
      counts[y] = c - 1;
      hit++;
    } else {
      missed.add(y);
    }
  }
  for (final y in missed) {
    for (final d in const [-1, 1]) {
      final k = (y.$1 + d, y.$2);
      final c = counts[k] ?? 0;
      if (c > 0) {
        counts[k] = c - 1;
        hit++;
        break;
      }
    }
  }
  return hit;
}
