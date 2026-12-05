// The fixed-seed fuzz run for every pull request.
//
// A deterministic slice of what tool/fuzz.dart does open-ended: mutation of
// the seed corpus, grammar-aware MusicXML/MEI/JSON/GABC generation, hostile
// `.mxl` archives, all through every import entry point and then through the
// MIDI mapper and writer. Any crash, hang (10 s) or amplification fails the
// test with its signature, message and minimized input. Set FUZZ_OUT to a
// directory to also get the inputs as files (CI uploads them).
//
//   dart test --tags fuzz                     # this and the scaling test
//   FUZZ_CASES=20000 dart test --tags fuzz    # a longer fixed-seed run
@Tags(<String>['fuzz'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'src/campaign.dart';
import 'src/worker_setup.dart';

void main() {
  final cases = int.tryParse(Platform.environment['FUZZ_CASES'] ?? '') ?? 3000;
  final out = Platform.environment['FUZZ_OUT'];

  Future<void> campaign(int seed, int count, void Function() setup) async {
    final report = await runCampaign(
      FuzzConfig(
        seed: seed,
        budget: const Duration(minutes: 10),
        maxCases: count,
        workerSetup: setup,
        maxInputLength: 256 * 1024,
        outDir: out == null ? null : Directory('$out/seed-$seed'),
      ),
    );
    final summary = report.summary();
    printOnFailure(summary);
    final details = <String>[
      for (final f in report.findings.values)
        '${f.signature}\n  ${f.result.message}\n  input: '
            '${f.input is String ? f.input : '<${inputLength(f.input)} bytes>'}',
    ];
    expect(report.findings, isEmpty, reason: '$summary\n${details.join('\n')}');
  }

  test(
    'fixed seed, guard bypassed: no importer crashes, hangs or amplifies',
    () => campaign(20261204, cases, strictWorker),
    timeout: const Timeout(Duration(minutes: 12)),
  );

  test(
    'fixed seed, guard as shipped: every failure is a FormatException',
    () => campaign(42, cases ~/ 6, productionWorker),
    timeout: const Timeout(Duration(minutes: 12)),
  );
}
