// What `notemus info` reports about a score, as data (for --json) and text.

import 'dart:convert';

import 'package:notemus_core/notemus_core.dart';

import 'formats.dart';
import 'input.dart';
import 'playback.dart';

/// Builds the report of `notemus info` as JSON-ready data.
Map<String, Object?> infoReport(LoadedScore loaded, {int? bpm}) {
  final score = loaded.score;
  final staves = score.allStaves;
  final first = staves.isEmpty ? null : staves.first;
  final numbers = first == null ? const <int>[] : barNumbers(first);
  final counts = _Counts();
  for (final staff in staves) {
    for (final measure in staff.measures) {
      for (final element in measure.allElements) {
        counts.add(element);
      }
    }
  }
  final playback = buildPlayback(score, bpm: bpm);

  var staffNumber = 0;
  return <String, Object?>{
    'file': loaded.label,
    'format': formatName(loaded.format),
    'formatDetectedBy': loaded.formatSource.name,
    'tunes': ?loaded.tuneNumbers,
    'title': score.title,
    'subtitle': score.subtitle,
    'composer': score.composer,
    'arranger': score.arranger,
    'lyricist': score.lyricist,
    'copyright': score.copyright,
    'metadata': {
      for (final entry in score.metadata.entries)
        entry.key: _jsonSafe(entry.value),
    },
    'parts': [
      for (var p = 0; p < score.staffGroups.length; p++)
        {
          'number': p + 1,
          'name': partName(score.staffGroups[p]),
          'abbreviation': score.staffGroups[p].abbreviation,
          'staves': [
            for (final staff in score.staffGroups[p].staves)
              _staffReport(staff, ++staffNumber),
          ],
        },
    ],
    'keys': first == null ? const [] : _keyChanges(first, numbers),
    'meters': first == null ? const [] : _meterChanges(first, numbers),
    'tempos': first == null ? const [] : _tempoChanges(staves, numbers),
    'counts': {
      'parts': score.staffGroups.length,
      'staves': staves.length,
      'measures': staves.fold<int>(
        0,
        (max, s) => s.measures.length > max ? s.measures.length : max,
      ),
      'notes': counts.notes,
      'graceNotes': counts.grace,
      'chords': counts.chords,
      'rests': counts.rests,
      'tuplets': counts.tuplets,
    },
    'duration': {
      'playedMeasures': playback.sequence.playedMeasures.length,
      'quarters': _round(playback.quarters),
      'seconds': _round(playback.seconds),
      'bpm': ?bpm,
    },
    'warnings': [...loaded.warnings],
  };
}

/// [report] as the text `notemus info` prints.
String infoText(Map<String, Object?> report) {
  final lines = <String>[];
  void field(String name, Object? value) {
    if (value == null) return;
    final text = value.toString();
    if (text.isEmpty) return;
    lines.add('${'$name:'.padRight(11)} $text');
  }

  final detectedBy = switch (report['formatDetectedBy']) {
    'option' => 'from --from',
    'extension' => 'from the extension',
    _ => 'from the content',
  };
  field('File', report['file']);
  field('Format', '${report['format']} ($detectedBy)');
  final tunes = report['tunes'] as List?;
  if (tunes != null && tunes.length > 1) {
    field(
      'Tunes',
      '${tunes.length} (X: ${tunes.map((t) => t ?? '?').join(', ')}); '
          'pick one with --tune',
    );
  }
  for (final key in [
    'title',
    'subtitle',
    'composer',
    'arranger',
    'lyricist',
    'copyright',
  ]) {
    field(key[0].toUpperCase() + key.substring(1), report[key]);
  }
  final metadata = report['metadata'] as Map;
  if (metadata.isNotEmpty) {
    lines.add('Metadata:');
    for (final entry in metadata.entries) {
      var value = entry.value is String
          ? entry.value as String
          : jsonEncode(entry.value);
      if (value.length > 70) value = '${value.substring(0, 67)}...';
      lines.add('  ${entry.key}: $value');
    }
  }

  final parts = report['parts'] as List;
  field('Parts', parts.length);
  for (final part in parts.cast<Map>()) {
    final staves = (part['staves'] as List).cast<Map>();
    lines.add(
      '  ${part['number']}. ${part['name'] ?? '(unnamed)'}'
      '${staves.length == 1 ? '' : ' (${staves.length} staves)'}',
    );
    for (final staff in staves) {
      lines.add('     staff ${staff['number']}: ${_staffText(staff)}');
    }
  }

  String changes(List list, String Function(Map) describe) => list.isEmpty
      ? 'none'
      : list
            .cast<Map>()
            .map((c) => '${describe(c)} (bar ${c['bar']})')
            .join(', ');
  field('Key', changes(report['keys'] as List, (c) => c['name'] as String));
  field(
    'Meter',
    changes(report['meters'] as List, (c) => c['signature'] as String),
  );
  field(
    'Tempo',
    changes(report['tempos'] as List, (c) {
      final bpm = c['bpm'];
      final text = c['text'];
      final mark = bpm == null ? null : '${c['beatUnit']} = $bpm';
      return [?text, ?mark].join(' ');
    }),
  );

  final counts = report['counts'] as Map;
  field('Bars', counts['measures']);
  final grace = counts['graceNotes'] as int;
  field(
    'Notes',
    '${counts['notes']}${grace > 0 ? ' ($grace grace)' : ''}, '
        '${counts['chords']} chords, ${counts['rests']} rests'
        '${counts['tuplets'] == 0 ? '' : ', ${counts['tuplets']} tuplets'}',
  );
  final duration = report['duration'] as Map;
  final bpm = duration['bpm'];
  field(
    'Duration',
    '${_number(duration['quarters'] as num)} quarter notes in '
        '${duration['playedMeasures']} played bars, '
        '${_clock(duration['seconds'] as num)}'
        '${bpm == null ? '' : ' at $bpm BPM'}',
  );
  final warnings = (report['warnings'] as List).cast<String>();
  field('Warnings', warnings.isEmpty ? 'none' : warnings.length);
  for (final warning in warnings) {
    lines.add('  - $warning');
  }
  return lines.join('\n');
}

Map<String, Object?> _staffReport(Staff staff, int number) {
  Clef? clef;
  for (final measure in staff.measures) {
    for (final element in measure.allElements) {
      if (element is Clef) {
        clef = element;
        break;
      }
    }
    if (clef != null) break;
  }
  final transposition = staff.transposition;
  return {
    'number': number,
    'name': staff.name,
    'clef': clef?.clefType.name,
    'lines': staff.lineCount,
    if (transposition != null)
      'transposition': {
        'semitones': transposition.semitones,
        'chromatic': transposition.chromatic,
        'diatonic': transposition.diatonic,
        'octaveChange': transposition.octaveChange,
      },
    if (staff.isTablature)
      'tablature': {
        'tuning': staff.effectiveTabTuning.name,
        'strings': [
          for (final string in staff.effectiveTabTuning.strings)
            _stringName(string),
        ],
        'capo': staff.capo,
      },
  };
}

String _staffText(Map staff) {
  final parts = <String>[
    if (staff['name'] != null) '"${staff['name']}"',
    '${staff['clef'] ?? 'no'} clef',
    '${staff['lines']} lines',
  ];
  final transposition = staff['transposition'] as Map?;
  if (transposition != null) {
    final s = transposition['semitones'] as int;
    parts.add('sounds ${s > 0 ? '+' : ''}$s semitones');
  }
  final tab = staff['tablature'] as Map?;
  if (tab != null) {
    parts.add('tab tuning ${(tab['strings'] as List).join(' ')}');
    if (tab['capo'] != 0) parts.add('capo ${tab['capo']}');
  }
  return parts.join(', ');
}

String _stringName(TabString string) {
  final alter = string.alter;
  final accidental = alter > 0 ? '#' * alter : (alter < 0 ? 'b' * -alter : '');
  return '${string.pitchName}$accidental${string.octave}';
}

const _majorKeys = [
  'Cb', 'Gb', 'Db', 'Ab', 'Eb', 'Bb', 'F', //
  'C', 'G', 'D', 'A', 'E', 'B', 'F#', 'C#',
];
const _minorKeys = [
  'Ab', 'Eb', 'Bb', 'F', 'C', 'G', 'D', //
  'A', 'E', 'B', 'F#', 'C#', 'G#', 'D#', 'A#',
];

/// `G major (1 sharp)`, `D minor (1 flat)`, `3 sharps` for a key with no
/// mode, `dorian (2 sharps)`.
String keyName(int fifths, KeyMode? mode) {
  final count = fifths.abs();
  final accidentals = fifths == 0
      ? 'no sharps or flats'
      : '$count ${fifths > 0 ? 'sharp' : 'flat'}${count == 1 ? '' : 's'}';
  final inRange = fifths >= -7 && fifths <= 7;
  switch (mode) {
    case KeyMode.major:
    case null:
      return inRange
          ? '${_majorKeys[fifths + 7]} major ($accidentals)'
          : accidentals;
    case KeyMode.minor:
    case KeyMode.aeolian:
      return inRange
          ? '${_minorKeys[fifths + 7]} minor ($accidentals)'
          : accidentals;
    case KeyMode.none:
      return accidentals;
    default:
      return '${mode.name} ($accidentals)';
  }
}

List<Map<String, Object?>> _keyChanges(Staff staff, List<int> numbers) {
  final result = <Map<String, Object?>>[];
  int? last;
  KeyMode? lastMode;
  for (var i = 0; i < staff.measures.length; i++) {
    for (final element in staff.measures[i].allElements) {
      if (element is! KeySignature) continue;
      if (element.count == last && element.mode == lastMode) continue;
      last = element.count;
      lastMode = element.mode;
      result.add({
        'bar': numbers[i],
        'fifths': element.count,
        'mode': element.mode?.name,
        'name': keyName(element.count, element.mode),
      });
    }
  }
  return result;
}

List<Map<String, Object?>> _meterChanges(Staff staff, List<int> numbers) {
  final result = <Map<String, Object?>>[];
  String? last;
  for (var i = 0; i < staff.measures.length; i++) {
    for (final element in staff.measures[i].allElements) {
      if (element is! TimeSignature) continue;
      final signature = element.isFreeTime
          ? 'free'
          : '${element.numerator}/${element.denominator}';
      if (signature == last) continue;
      last = signature;
      result.add({
        'bar': numbers[i],
        'signature': signature,
        'numerator': element.numerator,
        'denominator': element.denominator,
      });
    }
  }
  return result;
}

List<Map<String, Object?>> _tempoChanges(
  List<Staff> staves,
  List<int> numbers,
) {
  final seen = <String>{};
  final byBar = <int, List<Map<String, Object?>>>{};
  for (final staff in staves) {
    for (var i = 0; i < staff.measures.length && i < numbers.length; i++) {
      for (final element in staff.measures[i].allElements) {
        int? bpm;
        String? unit;
        String? text;
        if (element is TempoMark) {
          bpm = element.bpm;
          unit = element.beatUnit.name;
          text = element.text;
        } else if (element is MetronomeMark) {
          bpm = element.bpm;
          unit = element.beatUnit?.name;
          text = element.text;
        } else {
          continue;
        }
        if (bpm == null && (text == null || text.trim().isEmpty)) continue;
        if (!seen.add('$i|$bpm|$unit|$text')) continue;
        (byBar[i] ??= []).add({
          'bar': numbers[i],
          'bpm': bpm,
          'beatUnit': unit,
          'text': text?.trim().isEmpty ?? true ? null : text!.trim(),
        });
      }
    }
  }
  final indices = byBar.keys.toList()..sort();
  return [for (final i in indices) ...byBar[i]!];
}

class _Counts {
  int notes = 0;
  int grace = 0;
  int chords = 0;
  int rests = 0;
  int tuplets = 0;

  void add(MusicalElement element) {
    if (element is Note) {
      notes++;
      if (element.isGraceNote) grace++;
    } else if (element is Chord) {
      chords++;
      notes += element.notes.length;
    } else if (element is Rest) {
      rests++;
    } else if (element is Tuplet) {
      tuplets++;
      for (final inner in element.elements) {
        add(inner);
      }
    }
  }
}

Object? _jsonSafe(Object? value) {
  if (value == null || value is String || value is bool) return value;
  if (value is num) return value.isFinite ? value : value.toString();
  if (value is Map) {
    return {
      for (final e in value.entries) e.key.toString(): _jsonSafe(e.value),
    };
  }
  if (value is Iterable) return [for (final v in value) _jsonSafe(v)];
  return value.toString();
}

double _round(double value) => (value * 1000).roundToDouble() / 1000;

String _number(num value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
}

/// `1:05.250` for 65.25 seconds, `12.500 s` under a minute.
String _clock(num seconds) {
  if (seconds < 60) return '${seconds.toStringAsFixed(3)} s';
  final minutes = seconds ~/ 60;
  final rest = seconds - minutes * 60;
  return '$minutes:${rest.toStringAsFixed(3).padLeft(6, '0')}';
}
