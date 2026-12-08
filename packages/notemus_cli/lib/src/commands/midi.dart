import 'package:notemus_core/notemus_core.dart';

import '../errors.dart';
import '../input.dart';
import '../playback.dart';
import 'base.dart';

/// `notemus midi <file> <out.mid>`.
class MidiCommand extends NotemusCommand {
  MidiCommand(super.console) {
    addInputOptions();
    argParser
      ..addOption(
        'bpm',
        valueHelp: 'n',
        help: 'Play at this constant tempo, ignoring the score\'s tempo marks.',
      )
      ..addFlag(
        'unfold',
        defaultsTo: true,
        help:
            'Follow D.C., D.S., Fine and Coda as well as repeats and endings. '
            'With --no-unfold only repeats and endings are played.',
      )
      ..addOption(
        'channels',
        allowed: ['part', 'staff'],
        defaultsTo: 'part',
        allowedHelp: {
          'part': 'One MIDI channel per part: the staves of a piano share one.',
          'staff': 'One MIDI channel per staff.',
        },
        help: 'How MIDI channels are assigned (channel 10 is skipped).',
      )
      ..addFlag(
        'metronome',
        negatable: false,
        help: 'Add a metronome click track on channel 10.',
      );
  }

  @override
  String get name => 'midi';

  @override
  String get description =>
      'Write a Standard MIDI File of how the score plays.';

  @override
  String get invocation => 'notemus midi [options] <file> <out.mid>';

  @override
  Future<int> run() async {
    final args = positional(2, 2, 'an input file and an output .mid path');
    final (input, output) = (args[0], args[1]);
    final bpm = intOption('bpm', max: 1000);
    final loaded = await load(input);
    reportWarnings(loaded.label, loaded.warnings);
    final playback = buildPlayback(
      loaded.score,
      bpm: bpm,
      unfold: argResults!['unfold'] == true,
      channels: argResults!['channels'] == 'staff'
          ? ChannelMode.staff
          : ChannelMode.part,
      metronome: argResults!['metronome'] == true,
    );
    reportWarnings(loaded.label, playback.warnings);
    final List<int> bytes;
    try {
      bytes = MidiFileWriter.write(playback.sequence);
    } on ArgumentError catch (e) {
      throw CliException('cannot write MIDI: ${e.message}');
    }
    await writeOutput(output, bytes);
    if (output != stdioPath) {
      note(
        'Wrote $output (${playback.sequence.tracks.length} tracks, '
        '${playback.seconds.toStringAsFixed(1)} s).',
      );
    }
    return 0;
  }
}
