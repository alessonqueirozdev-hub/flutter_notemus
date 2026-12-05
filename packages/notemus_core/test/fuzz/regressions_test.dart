// Replays every regression fixture through every entry point of its format.
//
// Each file under test/fuzz/regressions/ is a minimized input that once
// crashed, hung or exhausted an importer (see the README there). Whatever an
// entry point does with it now, it must be a result or a FormatException,
// reached within the time limit, and the MIDI pipeline must survive any
// result. Cases run in a worker isolate so a regressed hang fails the test
// instead of freezing it.

import 'dart:io';

import 'package:test/test.dart';

import 'src/campaign.dart';
import 'src/targets.dart';
import 'src/worker.dart';
import 'src/worker_setup.dart';

void main() {
  final root = Directory('test/fuzz/regressions');
  final files =
      root
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => Corpus.kindOfFile(f.path) != null)
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  late FuzzWorker worker;
  setUpAll(() async => worker = await FuzzWorker.spawn(setup: strictWorker));
  tearDownAll(() => worker.close());

  test('there are regression fixtures', () => expect(files, isNotEmpty));

  for (final file in files) {
    final kind = Corpus.kindOfFile(file.path)!;
    final name = file.path.substring(root.path.length + 1);
    test(name, () async {
      final Object input = kind.isBinary
          ? file.readAsBytesSync()
          : file.readAsStringSync();
      for (final target in targetsOf(kind)) {
        var result = await worker.run(
          target,
          input,
          const Duration(seconds: 20),
        );
        if (result.outcome == Outcome.ok &&
            isAmplification(result, inputLength(input))) {
          result = result.withOutcome(Outcome.amplification);
        }
        expect(
          result.outcome,
          anyOf(Outcome.ok, Outcome.rejected),
          reason:
              '${target.name} on $name: ${result.signature(target.name)}\n'
              '${result.message}\n${result.stack ?? ''}',
        );
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
}
