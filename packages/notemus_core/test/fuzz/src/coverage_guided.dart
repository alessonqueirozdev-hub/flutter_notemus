// Coverage-guided fuzzing, opt-in: `dart run --enable-vm-service
// tool/fuzz.dart --coverage`.
//
// After every case the VM service reports which lines of notemus_core the
// worker isolate has executed; an input that reaches a new line joins the
// corpus, so later mutations start from it. Slower per case than the plain
// run (one source report per case), but it climbs into paths that random
// mutation of the original seeds rarely reaches.

import 'dart:developer';

import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

import 'campaign.dart';
import 'worker.dart';

class _VmCoverageProbe implements CoverageProbe {
  _VmCoverageProbe(this._service);

  final VmService _service;
  String? _isolateId;
  int _best = 0;

  Future<String?> _worker() async {
    final vm = await _service.getVM();
    for (final ref in vm.isolates ?? const <IsolateRef>[]) {
      if (ref.name == workerIsolateName) return ref.id;
    }
    return null;
  }

  @override
  Future<int> hitLines() async {
    try {
      _isolateId ??= await _worker();
      final id = _isolateId;
      if (id == null) return _best;
      final report = await _service.getSourceReport(
        id,
        <String>[SourceReportKind.kCoverage],
        reportLines: true,
        libraryFilters: <String>['package:notemus_core/'],
      );
      final hit = <String>{};
      for (final range in report.ranges ?? const <SourceReportRange>[]) {
        final script = range.scriptIndex;
        for (final line in range.coverage?.hits ?? const <int>[]) {
          hit.add('$script:$line');
        }
      }
      // A restarted worker starts from zero; keep the best seen so far.
      if (hit.length > _best) _best = hit.length;
      return _best;
    } on SentinelException {
      _isolateId = null; // the worker was killed after a hang
      return _best;
    } on RPCError {
      _isolateId = null;
      return _best;
    }
  }
}

Future<FuzzReport> runCoverageGuided(FuzzConfig config) async {
  final info = await Service.getInfo();
  final uri = info.serverWebSocketUri;
  if (uri == null) {
    throw StateError(
      'Coverage-guided fuzzing needs the VM service: '
      'dart run --enable-vm-service tool/fuzz.dart --coverage',
    );
  }
  final service = await vmServiceConnectUri(uri.toString());
  try {
    return await runCampaign(
      FuzzConfig(
        seed: config.seed,
        budget: config.budget,
        maxCases: config.maxCases,
        caseTimeout: config.caseTimeout,
        targets: config.targets,
        minimize: config.minimize,
        outDir: config.outDir,
        workerSetup: config.workerSetup,
        log: config.log,
        maxInputLength: config.maxInputLength,
        coverage: _VmCoverageProbe(service),
      ),
    );
  } finally {
    await service.dispose();
  }
}
