import 'dart:io';

import 'package:notemus_cli/notemus_cli.dart';
import 'package:notemus_cli/src/input.dart';
import 'package:notemus_cli/src/playback.dart';
import 'package:notemus_core/notemus_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('writes a Standard MIDI File', () async {
    final dir = tempDir();
    final out = p.join(dir.path, 'score.mid');
    final r = await notemus(['midi', fixture('repeats.musicxml'), out]);
    expect(r.exitCode, 0, reason: '$r');
    final bytes = File(out).readAsBytesSync();
    expect(String.fromCharCodes(bytes.sublist(0, 4)), 'MThd');
    expect(r.stderr, contains('Wrote '));
  });

  test('--no-unfold ignores D.S. but keeps repeats', () async {
    final score = (await loadScore(
      fixture('repeats.musicxml'),
      BufferConsole(),
    )).score;
    final unfolded = buildPlayback(score);
    final plain = buildPlayback(score, unfold: false);
    expect(unfolded.sequence.playedMeasures, hasLength(9));
    expect(plain.sequence.playedMeasures, hasLength(7)); // 1 2 1 3 4 5 6
  });

  test('channels: one per part by default, one per staff on request', () {
    final score = NotationConverter.read(
      File(fixture('repeats.musicxml')).readAsBytesSync(),
      NotationFileFormat.musicXml,
    );
    Set<int> channelsOf(Playback playback) => {
      for (final track in playback.sequence.tracks.skip(1))
        for (final e in track.events)
          if (e.type == MidiEventType.noteOn) e.channel,
    };
    expect(channelsOf(buildPlayback(score)), {0, 1});
    expect(channelsOf(buildPlayback(score, channels: ChannelMode.staff)), {
      0,
      1,
      2,
    });
  });

  test('--bpm replaces every tempo', () {
    final score = NotationConverter.read(
      File(fixture('repeats.musicxml')).readAsBytesSync(),
      NotationFileFormat.musicXml,
    );
    final playback = buildPlayback(score, bpm: 60);
    final tempos = [
      for (final track in playback.sequence.tracks)
        for (final e in track.events)
          if (e.type == MidiEventType.tempo) e.bpm,
    ];
    expect(tempos, [60]);
    expect(playback.seconds, 27.0);
  });

  test('--metronome adds a click track', () async {
    final score = NotationConverter.read(
      File(fixture('repeats.musicxml')).readAsBytesSync(),
      NotationFileFormat.musicXml,
    );
    final plain = buildPlayback(score);
    final clicking = buildPlayback(score, metronome: true);
    expect(clicking.sequence.tracks.length, plain.sequence.tracks.length + 1);
  });

  test('writes to stdout with -', () async {
    final r = await notemus(['midi', fixture('tunes.abc'), '-']);
    expect(r.exitCode, 0, reason: '$r');
    expect(String.fromCharCodes(r.console.stdoutBytes.sublist(0, 4)), 'MThd');
  });

  test('a bad --bpm is a usage error', () async {
    final r = await notemus([
      'midi',
      '--bpm',
      'fast',
      fixture('tunes.abc'),
      '-',
    ]);
    expect(r.exitCode, 64);
  });
}
