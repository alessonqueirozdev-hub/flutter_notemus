import 'dart:convert';

import '../playback.dart';
import 'base.dart';

/// `notemus timeline <file>`.
class TimelineCommand extends NotemusCommand {
  TimelineCommand(super.console) {
    addInputOptions();
    argParser
      ..addOption(
        'bpm',
        valueHelp: 'n',
        help: 'Play at this constant tempo, ignoring the score\'s tempo marks.',
      )
      ..addFlag('json', negatable: false, help: 'Print the events as JSON.')
      ..addFlag('csv', negatable: false, help: 'Print the events as CSV.')
      ..addOption(
        'output',
        abbr: 'o',
        valueHelp: 'path',
        help: 'Write to this file instead of stdout.',
      );
  }

  @override
  String get name => 'timeline';

  @override
  String get description =>
      'List every note as it plays, with repeats, endings, D.C., D.S., '
      'Fine and Coda followed: time, bar, beat, pitch, duration, velocity, '
      'staff and voice.';

  @override
  String get invocation => 'notemus timeline [options] <file>';

  @override
  Future<int> run() async {
    final path = positional(1, 1, 'one input file (or - for stdin)').single;
    final json = argResults!['json'] == true;
    final csv = argResults!['csv'] == true;
    if (json && csv) usageException('Pick one of --json and --csv.');
    final bpm = intOption('bpm', max: 1000);
    final loaded = await load(path);
    reportWarnings(loaded.label, loaded.warnings);
    final playback = buildPlayback(loaded.score, bpm: bpm);
    reportWarnings(loaded.label, playback.warnings);
    final events = buildTimeline(playback);
    final String text;
    if (json) {
      text = timelineJson(loaded.label, playback, events);
    } else if (csv) {
      text = timelineCsv(events);
    } else {
      text = timelineTable(events);
    }
    await writeText(argResults!['output'] as String?, text);
    return 0;
  }
}

String _fixed(double value, [int digits = 3]) => value.toStringAsFixed(digits);

double _round(double value) => (value * 1e6).roundToDouble() / 1e6;

/// The CSV form: one header line, one line per event.
String timelineCsv(List<TimelineEvent> events) {
  final lines = <String>[
    'time,measure,pass,beat,pitch,midi,duration,quarters,velocity,channel,'
        'staff,voice',
    for (final e in events)
      [
        _fixed(e.time, 6),
        e.measure,
        e.pass,
        _fixed(e.beat, 6),
        e.pitch,
        e.midi,
        _fixed(e.duration, 6),
        _fixed(e.quarters, 6),
        e.velocity,
        e.channel + 1,
        e.staff,
        e.voice,
      ].join(','),
  ];
  return lines.join('\n');
}

/// The JSON form.
String timelineJson(
  String label,
  Playback playback,
  List<TimelineEvent> events,
) => const JsonEncoder.withIndent('  ').convert({
  'file': label,
  'ticksPerQuarter': playback.ticksPerQuarter,
  'seconds': _round(playback.seconds),
  'quarters': _round(playback.quarters),
  'events': [
    for (final e in events)
      {
        'time': _round(e.time),
        'measure': e.measure,
        'pass': e.pass,
        'beat': _round(e.beat),
        'pitch': e.pitch,
        'midi': e.midi,
        'duration': _round(e.duration),
        'quarters': _round(e.quarters),
        'velocity': e.velocity,
        'channel': e.channel + 1,
        'staff': e.staff,
        'voice': e.voice,
        'tick': e.tick,
      },
  ],
});

/// The text form: an aligned table.
String timelineTable(List<TimelineEvent> events) {
  final header = [
    'TIME',
    'BAR',
    'BEAT',
    'PITCH',
    'MIDI',
    'DUR',
    'VEL',
    'STAFF',
    'VOICE',
  ];
  final rows = <List<String>>[
    header,
    for (final e in events)
      [
        _fixed(e.time),
        e.pass > 1 ? '${e.measure}/${e.pass}' : '${e.measure}',
        _trim(e.beat),
        e.pitch,
        '${e.midi}',
        _fixed(e.duration),
        '${e.velocity}',
        '${e.staff}',
        '${e.voice}',
      ],
  ];
  final widths = [
    for (var c = 0; c < header.length; c++)
      rows.fold<int>(0, (w, r) => r[c].length > w ? r[c].length : w),
  ];
  const rightAligned = {0, 1, 2, 4, 5, 6, 7, 8};
  return [
    for (final row in rows)
      [
        for (var c = 0; c < row.length; c++)
          rightAligned.contains(c)
              ? row[c].padLeft(widths[c])
              : row[c].padRight(widths[c]),
      ].join('  ').trimRight(),
    if (events.isEmpty) '(no notes)',
  ].join('\n');
}

String _trim(double value) {
  final text = value.toStringAsFixed(3);
  return text.replaceFirst(RegExp(r'\.?0+$'), '');
}
