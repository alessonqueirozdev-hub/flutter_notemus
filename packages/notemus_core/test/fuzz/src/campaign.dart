// The fuzz loop: corpus, input selection, oracles, minimization, reports.
//
// Shared by the fixed-seed suite in `test/fuzz/fuzz_smoke_test.dart` (run on
// every PR) and the open-ended CLI in `tool/fuzz.dart` (weekly, and locally).

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:notemus_core/notemus_core.dart'
    show MuseScoreExporter, MusicXMLParser;

import 'generators.dart';
import '../../guitarpro/support/gpx_builder.dart';
import 'gp_generator.dart';
import 'mutators.dart';
import 'targets.dart';
import 'worker.dart';

/// The package root of notemus_core, whatever the working directory.
Directory packageRoot() {
  for (final candidate in <String>['.', 'packages/notemus_core']) {
    final pubspec = File('$candidate/pubspec.yaml');
    if (pubspec.existsSync() &&
        pubspec.readAsStringSync().contains('name: notemus_core')) {
      return Directory(candidate).absolute;
    }
  }
  throw StateError('Run from the repository root or packages/notemus_core.');
}

/// Seed inputs per kind, plus the dictionary harvested from them.
class Corpus {
  final Map<InputKind, List<Object>> seeds = <InputKind, List<Object>>{
    for (final kind in InputKind.values) kind: <Object>[],
  };
  final Dictionary dictionary = Dictionary();

  List<String> textSeeds(InputKind kind) => <String>[
    for (final s in seeds[kind]!) s as String,
  ];

  static InputKind? kindOfFile(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.simple.json')) return InputKind.simpleJson;
    if (lower.endsWith('.json')) return InputKind.json;
    if (lower.endsWith('.musicxml') || lower.endsWith('.xml')) {
      return InputKind.musicXml;
    }
    if (lower.endsWith('.mei')) return InputKind.mei;
    if (lower.endsWith('.gabc')) return InputKind.gabc;
    if (lower.endsWith('.mxl')) return InputKind.mxl;
    if (lower.endsWith('.abc')) return InputKind.abc;
    if (RegExp(r'\.gp[345]$').hasMatch(lower)) return InputKind.guitarPro;
    if (lower.endsWith('.gpx')) return InputKind.gpx;
    if (lower.endsWith('.gp')) return InputKind.gp;
    if (lower.endsWith('.mscx')) return InputKind.museScore;
    if (lower.endsWith('.mscz')) return InputKind.mscz;
    if (lower.endsWith('.krn')) return InputKind.kern;
    if (lower.endsWith('.ly')) return InputKind.lilyPond;
    return null;
  }

  void addFile(File file) {
    final kind = kindOfFile(file.path);
    if (kind == null) return;
    if (kind.isBinary) {
      seeds[kind]!.add(file.readAsBytesSync());
    } else {
      final text = utf8.decode(file.readAsBytesSync(), allowMalformed: true);
      seeds[kind]!.add(text);
      if (kind.isXml) dictionary.harvest(text);
    }
  }

  /// The package's seed corpus and regression fixtures, plus the repository's
  /// own fixtures when the package sits inside the repository.
  static Corpus load() {
    final root = packageRoot();
    final corpus = Corpus();
    final dirs = <String>[
      '${root.path}/test/fuzz/corpus',
      '${root.path}/test/fuzz/regressions',
      '${root.path}/test/fixtures/abc',
      '${root.path}/test/fixtures/guitarpro',
      '${root.path}/../../test/parsers/fixtures',
      '${root.path}/../../example/assets',
    ];
    for (final path in dirs) {
      final dir = Directory(path);
      if (!dir.existsSync()) continue;
      final files =
          dir
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.lengthSync() < 2 * 1024 * 1024)
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      files.forEach(corpus.addFile);
    }
    // Every MusicXML seed also seeds the `.mxl` targets, compressed and plain,
    // and every MuseScore seed the `.mscz` ones.
    for (final xml in corpus.textSeeds(InputKind.musicXml)) {
      corpus.seeds[InputKind.mxl]!
        ..add(buildMxl(xml))
        ..add(Uint8List.fromList(utf8.encode(xml)));
    }
    for (final mscx in corpus.textSeeds(InputKind.museScore)) {
      corpus.seeds[InputKind.mscz]!
        ..add(buildMxl(mscx, scorePath: 'score.mscx'))
        ..add(Uint8List.fromList(utf8.encode(mscx)));
    }
    return corpus;
  }
}

class FuzzConfig {
  FuzzConfig({
    required this.seed,
    this.budget = const Duration(minutes: 1),
    this.maxCases,
    this.caseTimeout = const Duration(seconds: 10),
    this.targets,
    this.minimize = true,
    this.outDir,
    this.workerSetup,
    this.log,
    this.maxInputLength,
    this.coverage,
  });

  final int seed;
  final Duration budget;
  final int? maxCases;
  final Duration caseTimeout;

  /// Target names to fuzz; null = all.
  final Set<String>? targets;
  final bool minimize;

  /// Where to write crashing inputs; null = nowhere.
  final Directory? outDir;
  final WorkerSetup? workerSetup;
  final void Function(String line)? log;

  /// Inputs longer than this (characters or bytes) are skipped; null = no
  /// bound. The PR suite sets one to stay within its time budget; the long
  /// run keeps the multi-megabyte inputs that stress the limits.
  final int? maxInputLength;

  /// When set, the run is coverage-guided: an input that makes the worker
  /// reach lines no earlier input reached joins the corpus as a seed.
  final CoverageProbe? coverage;
}

/// Reports how many source lines of notemus_core the worker has executed.
abstract class CoverageProbe {
  Future<int> hitLines();
}

class Finding {
  Finding(this.target, this.input, this.result);

  final FuzzTarget target;
  Object input;
  final CaseResult result;
  int count = 1;
  bool minimized = false;

  String get signature => result.signature(target.name);
}

class TargetStats {
  final Map<Outcome, int> outcomes = <Outcome, int>{};
  int cases = 0;
  int slowestMicros = 0;
  int slowestInputLength = 0;
  double worstMicrosPerKiB = 0;
}

class FuzzReport {
  final Map<String, Finding> findings = <String, Finding>{};
  final Map<String, TargetStats> stats = <String, TargetStats>{};
  int cases = 0;
  Duration elapsed = Duration.zero;

  /// Coverage-guided runs only: lines reached, and inputs kept for reaching
  /// new ones.
  int coveredLines = 0;
  int coverageSeeds = 0;
  int workerRestarts = 0;

  String summary() {
    final b = StringBuffer()
      ..writeln(
        'cases: $cases in ${elapsed.inSeconds}s, '
        'unique findings: ${findings.length}, worker restarts: $workerRestarts'
        '${coveredLines > 0 ? ', lines covered: $coveredLines '
                  '(+$coverageSeeds seeds)' : ''}',
      );
    final names = stats.keys.toList()..sort();
    for (final name in names) {
      final s = stats[name]!;
      final outcomes = Outcome.values
          .where((o) => (s.outcomes[o] ?? 0) > 0)
          .map((o) => '${o.name}=${s.outcomes[o]}')
          .join(' ');
      b.writeln(
        '  $name: ${s.cases} cases ($outcomes); slowest '
        '${(s.slowestMicros / 1000).toStringAsFixed(1)} ms '
        '(${s.slowestInputLength} B)',
      );
    }
    final sorted = findings.values.toList()
      ..sort((a, b) => a.signature.compareTo(b.signature));
    for (final f in sorted) {
      b.writeln('  FINDING x${f.count} ${f.signature}');
      if (f.result.message != null) {
        b.writeln('    ${f.result.message!.replaceAll('\n', ' ')}');
      }
    }
    return b.toString();
  }
}

/// A case is an amplification when the model or MIDI it built is out of
/// proportion to the input: more than [modelPerByte] model objects or
/// [midiPerByte] MIDI events per input byte, above a floor.
bool isAmplification(CaseResult result, int inputLength) {
  const floor = 20000;
  const modelPerByte = 4;
  const midiPerByte = 64;
  return result.modelSize > floor + modelPerByte * inputLength ||
      result.downstreamSize > floor + midiPerByte * inputLength;
}

int inputLength(Object input) =>
    input is String ? input.length : (input as Uint8List).length;

/// Produces the next input for [kind].
Object nextInput(InputKind kind, Corpus corpus, math.Random r) {
  final dict = corpus.dictionary;
  switch (kind) {
    case InputKind.musicXml:
    case InputKind.mei:
      final seeds = corpus.textSeeds(kind);
      final roll = r.nextInt(100);
      final base = roll < 45 || seeds.isEmpty
          ? (kind == InputKind.musicXml ? generateMusicXml(r) : generateMei(r))
          : pick(r, seeds);
      if (roll < 25) return base; // a pristine generated document
      return mutateText(base, kind, r, dict, seeds);
    case InputKind.json:
    case InputKind.simpleJson:
      final seeds = corpus.textSeeds(kind);
      final roll = r.nextInt(100);
      final base = roll < 50 || seeds.isEmpty
          ? jsonEncode(
              kind == InputKind.json
                  ? generateJsonTree(r)
                  : generateSimpleJsonTree(r),
            )
          : pick(r, seeds);
      if (roll < 25) return base;
      return mutateText(base, kind, r, dict, seeds);
    case InputKind.gabc:
      final seeds = corpus.textSeeds(kind);
      final base = r.nextBool() || seeds.isEmpty
          ? generateGabc(r)
          : pick(r, seeds);
      if (r.nextInt(4) == 0) return base;
      return mutateText(base, kind, r, dict, seeds);
    case InputKind.mxl:
      return _nextMxl(corpus, r);
    case InputKind.abc:
      final seeds = corpus.textSeeds(kind);
      final base = r.nextInt(5) < 2 || seeds.isEmpty
          ? generateAbc(r)
          : pick(r, seeds);
      if (r.nextInt(4) == 0) return base;
      return mutateText(base, kind, r, dict, seeds);
    case InputKind.guitarPro:
      return _nextGuitarPro(corpus, r);
    case InputKind.gpx:
    case InputKind.gp:
      return _nextGpif(kind, corpus, r);
    case InputKind.museScore:
      final seeds = corpus.textSeeds(kind);
      final base = seeds.isEmpty || r.nextInt(3) == 0
          ? generateMscx(r)
          : pick(r, seeds);
      if (r.nextInt(5) == 0) return base;
      return mutateText(base, kind, r, dict, seeds);
    case InputKind.mscz:
      return _nextMscz(corpus, r);
    case InputKind.kern:
      final seeds = corpus.textSeeds(kind);
      final roll = r.nextInt(100);
      final base = roll < 50 || seeds.isEmpty
          ? generateKern(r)
          : pick(r, seeds);
      if (roll < 25) return base;
      return mutateText(base, kind, r, dict, seeds);
    case InputKind.lilyPond:
      final seeds = corpus.textSeeds(kind);
      final roll = r.nextInt(100);
      final base = roll < 50 || seeds.isEmpty
          ? generateLilyPond(r)
          : pick(r, seeds);
      if (roll < 25) return base;
      return mutateText(base, kind, r, dict, seeds);
  }
}

/// A MuseScore document from a generated MusicXML one, through the
/// MusicXML importer and the MuseScore exporter; a seed when the importer
/// rejects the generated document.
String generateMscx(math.Random r) {
  try {
    return MuseScoreExporter.scoreToMscx(
      MusicXMLParser.scoreFromMusicXML(generateMusicXml(r)),
    );
  } on FormatException {
    return '<museScore version="4.60"><Score><Division>480</Division>'
        '<Staff id="1"><Measure><voice><Rest><durationType>measure'
        '</durationType><duration>4/4</duration></Rest></voice></Measure>'
        '</Staff></Score></museScore>';
  }
}

Object _nextMscz(Corpus corpus, math.Random r) {
  final seeds = corpus.textSeeds(InputKind.museScore);
  String document() {
    final base = seeds.isEmpty || r.nextBool()
        ? generateMscx(r)
        : pick(r, seeds);
    return r.nextBool()
        ? base
        : mutateText(base, InputKind.museScore, r, corpus.dictionary, seeds);
  }

  final roll = r.nextInt(100);
  if (roll < 35) {
    return buildMxl(
      document(),
      scorePath: pick(r, <String>['score.mscx', 'a/Song.mscx']),
      compress: r.nextInt(4) > 0,
    );
  }
  if (roll < 50) {
    return buildMxl(
      document(),
      scorePath: 'score.mscx',
      container: pick(r, <String>[
        '<container/>',
        '<container><rootfiles><rootfile full-path="style.mss"/></rootfiles>'
            '</container>',
        '<container><rootfiles><rootfile full-path="../x.mscx"/></rootfiles>'
            '</container>',
        'not xml <<<',
      ]),
    );
  }
  if (roll < 85) {
    final bytes = corpus.seeds[InputKind.mscz]!;
    final base = bytes.isEmpty || r.nextBool()
        ? buildMxl(document(), scorePath: 'score.mscx')
        : pick(r, bytes) as Uint8List;
    var out = mutateBytes(base, r);
    if (r.nextBool()) out = mutateBytes(out, r);
    return out;
  }
  return textToBytes(document(), r);
}

/// A GPIF document: a generated song written by the exporter, sometimes
/// mutated as XML.
String _gpifText(Corpus corpus, math.Random r) {
  var text = generateGpif(r);
  if (r.nextBool()) {
    text = mutateText(text, InputKind.musicXml, r, corpus.dictionary, const []);
  }
  return text;
}

Object _nextGpif(InputKind kind, Corpus corpus, math.Random r) {
  final seeds = corpus.seeds[kind]!;
  final roll = r.nextInt(100);
  if (roll < 40 || seeds.isEmpty) {
    final text = _gpifText(corpus, r);
    if (kind == InputKind.gp) return buildGp(text);
    return buildGpx(text, compress: r.nextInt(4) != 0);
  }
  if (roll < 50 && kind == InputKind.gp) {
    // Odd archives: no score, a decoy, a padded entry.
    return switch (r.nextInt(3)) {
      0 => buildGp('<GPIF/>'),
      1 => buildMxl(_gpifText(corpus, r), scorePath: 'Content/score.gpif'),
      _ => buildGp(
        _gpifText(corpus, r),
        extra: [
          ArchiveFile.bytes(
            'Content/pad.bin',
            Uint8List(pick(r, <int>[1 << 10, 1 << 20])),
          ),
        ],
      ),
    };
  }
  final base = pick(r, seeds) as Uint8List;
  var out = mutateBytes(base, r);
  if (r.nextBool()) out = mutateBytes(out, r);
  return out;
}

Object _nextGuitarPro(Corpus corpus, math.Random r) {
  final seeds = corpus.seeds[InputKind.guitarPro]!;
  final roll = r.nextInt(100);
  if (roll < 35) return generateGuitarPro(r);
  final base = roll < 65 || seeds.isEmpty
      ? generateGuitarPro(r)
      : pick(r, seeds) as Uint8List;
  var out = mutateBytes(base, r);
  if (r.nextBool()) out = mutateBytes(out, r);
  if (r.nextInt(4) == 0) out = mutateBytes(out, r);
  return out;
}

Object _nextMxl(Corpus corpus, math.Random r) {
  final xmlSeeds = corpus.textSeeds(InputKind.musicXml);
  String score() {
    final base = r.nextBool() || xmlSeeds.isEmpty
        ? generateMusicXml(r)
        : pick(r, xmlSeeds);
    return r.nextBool()
        ? base
        : mutateText(base, InputKind.musicXml, r, corpus.dictionary, xmlSeeds);
  }

  final roll = r.nextInt(100);
  if (roll < 30) return buildMxl(score(), compress: r.nextInt(4) > 0);
  if (roll < 50) return _oddContainer(score(), r);
  if (roll < 80) {
    final seeds = corpus.seeds[InputKind.mxl]!;
    final base = seeds.isEmpty || r.nextBool()
        ? buildMxl(score())
        : pick(r, seeds) as Uint8List;
    var out = mutateBytes(base, r);
    if (r.nextBool()) out = mutateBytes(out, r);
    return out;
  }
  return textToBytes(score(), r);
}

Uint8List _oddContainer(String score, math.Random r) {
  switch (r.nextInt(10)) {
    case 0:
      return buildMxl(score, container: '<container/>');
    case 1:
      return buildMxl(
        score,
        container: '<container><rootfiles><rootfile/></rootfiles></container>',
      );
    case 2:
      return buildMxl(score, scorePath: '../../evil.musicxml');
    case 3:
      return buildMxl(score, scorePath: '/abs/score.xml');
    case 4:
      return buildMxl(score, container: 'not xml <<<');
    case 5:
      final extra = <ArchiveFile>[
        for (var i = 0, n = pick(r, <int>[10, 500, 3000]); i < n; i++)
          ArchiveFile.string('dir$i/f$i.xml', '<x/>'),
      ];
      return buildMxl(score, extra: extra);
    case 6:
      return buildMxl(
        score,
        container:
            '<container><rootfiles><rootfile full-path="META-INF/container.xml"/></rootfiles></container>',
      );
    case 7:
      // A nested archive as the score.
      final inner = buildMxl(score);
      final archive = Archive()
        ..add(
          ArchiveFile.string(
            'META-INF/container.xml',
            '<container><rootfiles><rootfile full-path="inner.mxl"/></rootfiles></container>',
          ),
        )
        ..add(ArchiveFile.bytes('inner.mxl', inner));
      return ZipEncoder().encodeBytes(archive);
    case 8:
      // No container at all; the first score-looking entry is used.
      final archive = Archive()
        ..add(ArchiveFile.string('a/b/score.musicxml', score))
        ..add(ArchiveFile.string('META-INF/other.xml', '<x/>'));
      return ZipEncoder().encodeBytes(archive);
    default:
      // Highly compressible padding next to the score.
      return buildMxl(
        score,
        extra: <ArchiveFile>[
          ArchiveFile.bytes(
            'pad.bin',
            Uint8List(pick(r, <int>[1 << 10, 1 << 20, 4 << 20])),
          ),
        ],
      );
  }
}

/// Runs one campaign.
Future<FuzzReport> runCampaign(FuzzConfig config) async {
  final corpus = Corpus.load();
  final targets = <FuzzTarget>[
    for (final t in allTargets)
      if (config.targets == null || config.targets!.contains(t.name)) t,
  ];
  final report = FuzzReport();
  final worker = await FuzzWorker.spawn(setup: config.workerSetup);
  final random = math.Random(config.seed);
  final watch = Stopwatch()..start();
  final log = config.log;

  try {
    // First pass: every seed through every target of its kind, unmutated.
    for (final target in targets) {
      for (final seed in corpus.seeds[target.kind]!) {
        await _runOne(worker, config, report, target, seed);
      }
    }
    var lastLog = 0;
    while (watch.elapsed < config.budget &&
        (config.maxCases == null || report.cases < config.maxCases!)) {
      final target = targets[report.cases % targets.length];
      final input = nextInput(target.kind, corpus, random);
      final bound = config.maxInputLength;
      if (bound != null && inputLength(input) > bound) continue;
      await _runOne(worker, config, report, target, input);
      final probe = config.coverage;
      if (probe != null) {
        final lines = await probe.hitLines();
        if (lines > report.coveredLines) {
          if (report.coveredLines > 0) {
            corpus.seeds[target.kind]!.add(input);
            report.coverageSeeds++;
          }
          report.coveredLines = lines;
        }
      }
      if (log != null && watch.elapsed.inSeconds - lastLog >= 30) {
        lastLog = watch.elapsed.inSeconds;
        log(
          '[${watch.elapsed.inSeconds}s] ${report.cases} cases, '
          '${report.findings.length} unique findings',
        );
      }
    }

    if (config.minimize) {
      for (final finding in report.findings.values) {
        await _minimize(worker, config, finding);
      }
    }
  } finally {
    report.elapsed = watch.elapsed;
    report.workerRestarts = worker.restarts;
    await worker.close();
  }

  final out = config.outDir;
  if (out != null && report.findings.isNotEmpty) {
    writeFindings(report, out);
  }
  return report;
}

Future<CaseResult> _classify(
  FuzzWorker worker,
  FuzzConfig config,
  FuzzTarget target,
  Object input,
) async {
  var result = await worker.run(target, input, config.caseTimeout);
  if (result.outcome == Outcome.ok &&
      isAmplification(result, inputLength(input))) {
    result = result.withOutcome(Outcome.amplification);
  }
  return result;
}

Future<void> _runOne(
  FuzzWorker worker,
  FuzzConfig config,
  FuzzReport report,
  FuzzTarget target,
  Object input,
) async {
  final result = await _classify(worker, config, target, input);
  report.cases++;
  final stats = report.stats.putIfAbsent(target.name, TargetStats.new);
  stats.cases++;
  stats.outcomes[result.outcome] = (stats.outcomes[result.outcome] ?? 0) + 1;
  final length = inputLength(input);
  if (result.outcome != Outcome.hang && result.micros > stats.slowestMicros) {
    stats.slowestMicros = result.micros;
    stats.slowestInputLength = length;
  }
  if (result.outcome == Outcome.ok || result.outcome == Outcome.rejected) {
    return;
  }
  final signature = result.signature(target.name);
  final existing = report.findings[signature];
  if (existing != null) {
    existing.count++;
    // Keep the smallest reproducer seen.
    if (length < inputLength(existing.input)) existing.input = input;
    return;
  }
  report.findings[signature] = Finding(target, input, result);
  config.log?.call('NEW $signature (${result.message ?? ''})');
}

/// Shrinks [finding]'s input while it still fails with the same signature
/// (delta debugging over lines, then chunks of characters/bytes).
Future<void> _minimize(
  FuzzWorker worker,
  FuzzConfig config,
  Finding finding,
) async {
  final signature = finding.signature;
  final isHang = finding.result.outcome == Outcome.hang;
  // A hang costs a full timeout per attempt; give it few.
  var budget = isHang ? 12 : 600;
  final deadline = DateTime.now().add(
    isHang ? const Duration(minutes: 3) : const Duration(seconds: 40),
  );

  Future<bool> stillFails(Object candidate) async {
    if (budget-- <= 0 || DateTime.now().isAfter(deadline)) return false;
    final result = await _classify(worker, config, finding.target, candidate);
    return result.signature(finding.target.name) == signature;
  }

  final input = finding.input;
  if (input is String) {
    var current = input;
    for (final separator in <String>['\n', '>', '']) {
      // Character-level passes only once the input is already small.
      if (separator.isEmpty && current.length > 4096) break;
      var units = separator.isEmpty
          ? current.split('')
          : _splitKeep(current, separator);
      var chunk = (units.length + 1) ~/ 2;
      while (chunk >= 1 && units.length > 1 && budget > 0) {
        var removed = false;
        for (
          var start = 0;
          start < units.length && budget > 0;
          start += chunk
        ) {
          final candidateUnits = <String>[
            ...units.sublist(0, start),
            ...units.sublist(math.min(units.length, start + chunk)),
          ];
          if (candidateUnits.isEmpty) continue;
          final candidate = candidateUnits.join();
          if (await stillFails(candidate)) {
            units = candidateUnits;
            current = candidate;
            removed = true;
            start -= chunk;
          }
        }
        if (!removed) chunk ~/= 2;
      }
      if (budget <= 0) break;
    }
    finding.input = current;
  } else if (input is Uint8List) {
    // Try shorter prefixes; archives rarely survive anything finer.
    var current = input;
    while (current.length > 1 && budget > 0) {
      final candidate = Uint8List.sublistView(current, 0, current.length ~/ 2);
      if (!await stillFails(candidate)) break;
      current = candidate;
    }
    finding.input = current;
  }
  finding.minimized = true;
}

List<String> _splitKeep(String s, String separator) {
  final parts = s.split(separator);
  return <String>[
    for (var i = 0; i < parts.length; i++)
      i < parts.length - 1 ? '${parts[i]}$separator' : parts[i],
  ]..removeWhere((p) => p.isEmpty);
}

/// A short, stable, file-system-safe name for a signature.
String signatureSlug(String signature) {
  var hash = 0x811c9dc5;
  for (final unit in signature.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xFFFFFFFF;
  }
  final readable = signature
      .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
      .replaceAll(RegExp(r'_+'), '_');
  final short = readable.length > 60 ? readable.substring(0, 60) : readable;
  return '${short}_${hash.toRadixString(16).padLeft(8, '0')}';
}

/// Writes each finding's input and a description next to it.
void writeFindings(FuzzReport report, Directory out) {
  out.createSync(recursive: true);
  for (final finding in report.findings.values) {
    final slug = signatureSlug(finding.signature);
    final ext = finding.target.kind.extension;
    final input = finding.input;
    final file = File('${out.path}/$slug.$ext');
    if (input is String) {
      file.writeAsStringSync(input);
    } else {
      file.writeAsBytesSync(input as Uint8List);
    }
    File('${out.path}/$slug.txt').writeAsStringSync(
      'signature: ${finding.signature}\n'
      'target: ${finding.target.name}\n'
      'count: ${finding.count}\n'
      'minimized: ${finding.minimized}\n'
      'message: ${finding.result.message}\n\n'
      '${finding.result.stack ?? ''}\n',
    );
  }
  File('${out.path}/summary.txt').writeAsStringSync(report.summary());
}
