// Open-ended fuzzing of every notemus_core importer.
//
//   dart run tool/fuzz.dart                         # 20 minutes, random seed
//   dart run tool/fuzz.dart --minutes 5 --seed 42   # reproducible
//   dart run tool/fuzz.dart --target mei.parseMEI --target gabc.parse
//   dart run tool/fuzz.dart --coverage              # coverage-guided (opt-in)
//
// Crashing inputs (minimized) and a summary go to --out (default
// `fuzz-out/`). Exit code 1 when anything crashed, hung or amplified.
//
// Each finding is a candidate regression fixture: copy the minimized input to
// test/fuzz/regressions/<kind>/, fix the importer, and add a focused test.

import 'dart:io';
import 'dart:math' as math;

import '../test/fuzz/src/campaign.dart';
import '../test/fuzz/src/coverage_guided.dart';
import '../test/fuzz/src/targets.dart';
import '../test/fuzz/src/worker_setup.dart';

Future<void> main(List<String> args) async {
  var minutes = 20.0;
  int? seed;
  var out = 'fuzz-out';
  var timeoutSeconds = 10;
  var coverage = false;
  var guarded = false;
  final targets = <String>{};

  for (var i = 0; i < args.length; i++) {
    String value() {
      if (i + 1 >= args.length) _usage('missing value for ${args[i]}');
      return args[++i];
    }

    switch (args[i]) {
      case '--minutes':
        minutes = double.parse(value());
      case '--seed':
        seed = int.parse(value());
      case '--out':
        out = value();
      case '--timeout':
        timeoutSeconds = int.parse(value());
      case '--target':
        targets.add(value());
      case '--coverage':
        coverage = true;
      case '--guarded':
        guarded = true;
      case '--list':
        for (final t in allTargets) {
          stdout.writeln('${t.name}  (${t.kind.extension})');
        }
        return;
      case '-h':
      case '--help':
        _usage(null);
      default:
        _usage('unknown argument ${args[i]}');
    }
  }
  for (final name in targets) {
    if (!allTargets.any((t) => t.name == name)) _usage('unknown target $name');
  }

  final resolvedSeed = seed ?? math.Random().nextInt(1 << 31);
  stdout.writeln(
    'notemus_core fuzz: seed $resolvedSeed, ${minutes}m, '
    '${coverage ? 'coverage-guided' : 'mutation + grammar'}, '
    'guard ${guarded ? 'ON (production mode)' : 'OFF (crashes surface raw)'}',
  );

  final config = FuzzConfig(
    seed: resolvedSeed,
    budget: Duration(milliseconds: (minutes * 60000).round()),
    caseTimeout: Duration(seconds: timeoutSeconds),
    targets: targets.isEmpty ? null : targets,
    outDir: Directory(out),
    workerSetup: guarded ? productionWorker : strictWorker,
    log: stdout.writeln,
  );
  final report = coverage
      ? await runCoverageGuided(config)
      : await runCampaign(config);

  stdout.writeln(report.summary());
  stdout.writeln('seed: $resolvedSeed');
  if (report.findings.isNotEmpty) {
    stdout.writeln('Findings written to $out/');
    exitCode = 1;
  }
}

Never _usage(String? error) {
  if (error != null) stderr.writeln(error);
  stderr.writeln(
    'usage: dart run tool/fuzz.dart [--minutes N] [--seed N] [--out DIR] '
    '[--timeout SECONDS] [--target NAME]... [--coverage] [--guarded] [--list]',
  );
  exit(error == null ? 0 : 64);
}
