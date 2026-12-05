// Runs fuzz cases in a separate isolate, so a hang can be detected and killed.
//
// The importers are synchronous: a case that loops forever never yields, so a
// timer in the same isolate (and `dart test`'s own timeout) would never fire.
// A worker isolate can be killed from outside with `Isolate.immediate`; the VM
// delivers that at the next loop back-edge or call, even inside a busy loop.

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:notemus_core/notemus_core.dart' show NotationImportError;

import 'targets.dart';

/// How one case ended.
enum Outcome {
  /// The importer returned a result.
  ok,

  /// The importer threw a [FormatException] (the contract).
  rejected,

  /// The importer threw anything else, or the MIDI stage failed.
  crash,

  /// The case ran past its time limit and the worker was killed.
  hang,

  /// The result was out of proportion to the input (unbounded allocation).
  amplification,
}

class CaseResult {
  CaseResult({
    required this.outcome,
    this.stage = 'import',
    this.errorType,
    this.message,
    this.stack,
    this.micros = 0,
    this.modelSize = 0,
    this.downstreamSize = 0,
  });

  final Outcome outcome;

  /// `import` or `midi` (the MIDI mapping/writing of an accepted result).
  final String stage;
  final String? errorType;
  final String? message;
  final String? stack;
  final int micros;
  final int modelSize;
  final int downstreamSize;

  /// The first stack frame inside notemus_core, as `file.dart:line`.
  String get frame {
    final s = stack;
    if (s == null) return '?';
    final match = _frame.firstMatch(s);
    return match == null ? '?' : '${match.group(1)}:${match.group(2)}';
  }

  static final RegExp _frame = RegExp(
    r'package:notemus_core/(?:[\w/]*/)?([\w]+\.dart):(\d+)',
  );

  /// Groups findings: same target, same failure kind, same place.
  String signature(String target) => switch (outcome) {
    Outcome.hang => '$target|hang',
    Outcome.amplification => '$target|amplification@$stage',
    _ => '$target|$errorType@$stage|$frame',
  };

  CaseResult withOutcome(Outcome newOutcome) => CaseResult(
    outcome: newOutcome,
    stage: stage,
    errorType: errorType,
    message: message,
    stack: stack,
    micros: micros,
    modelSize: modelSize,
    downstreamSize: downstreamSize,
  );
}

/// Debug name of the worker isolate (the coverage probe finds it by name).
const String workerIsolateName = 'notemus-fuzz-worker';

/// Hook the worker isolate runs once at start-up (e.g. to configure the
/// import guard). Must be a top-level or static function.
typedef WorkerSetup = void Function();

class FuzzWorker {
  FuzzWorker._(this._setup);

  final WorkerSetup? _setup;
  Isolate? _isolate;
  SendPort? _send;
  ReceivePort? _receive;
  Completer<List<Object?>>? _pending;
  int _nextId = 0;

  /// Number of times the worker was killed and respawned.
  int restarts = 0;

  static Future<FuzzWorker> spawn({WorkerSetup? setup}) async {
    final worker = FuzzWorker._(setup);
    await worker._start();
    return worker;
  }

  Future<void> _start() async {
    final receive = ReceivePort();
    final ready = Completer<SendPort>();
    receive.listen((message) {
      if (message is SendPort) {
        ready.complete(message);
      } else if (message is List<Object?>) {
        _pending?.complete(message);
      }
    });
    _receive = receive;
    _isolate = await Isolate.spawn(
      _workerMain,
      <Object?>[receive.sendPort, _setup],
      errorsAreFatal: false,
      debugName: workerIsolateName,
    );
    _send = await ready.future;
  }

  void _kill() {
    _isolate?.kill(priority: Isolate.immediate);
    _receive?.close();
    _isolate = null;
    _send = null;
    _receive = null;
  }

  Future<void> close() async => _kill();

  /// Runs [input] through [target]; a case past [timeout] is a [Outcome.hang]
  /// and costs a worker restart.
  Future<CaseResult> run(
    FuzzTarget target,
    Object input,
    Duration timeout,
  ) async {
    final id = _nextId++;
    final completer = Completer<List<Object?>>();
    _pending = completer;
    final payload = input is Uint8List
        ? TransferableTypedData.fromList(<TypedData>[input])
        : input;
    _send!.send(<Object?>[id, target.name, payload]);
    try {
      final reply = await completer.future.timeout(timeout);
      return CaseResult(
        outcome: Outcome.values.byName(reply[1]! as String),
        stage: reply[2]! as String,
        errorType: reply[3] as String?,
        message: reply[4] as String?,
        stack: reply[5] as String?,
        micros: reply[6]! as int,
        modelSize: reply[7]! as int,
        downstreamSize: reply[8]! as int,
      );
    } on TimeoutException {
      _kill();
      restarts++;
      await _start();
      return CaseResult(outcome: Outcome.hang, micros: timeout.inMicroseconds);
    } finally {
      _pending = null;
    }
  }
}

void _workerMain(List<Object?> args) {
  final reply = args[0]! as SendPort;
  final setup = args[1] as WorkerSetup?;
  setup?.call();
  final receive = ReceivePort();
  reply.send(receive.sendPort);
  receive.listen((message) {
    final request = message as List<Object?>;
    final id = request[0]! as int;
    final target = targetNamed(request[1]! as String);
    final raw = request[2];
    final Object input = raw is TransferableTypedData
        ? raw.materialize().asUint8List()
        : raw!;
    reply.send(<Object?>[id, ...runCase(target, input)]);
  });
}

String _clip(String s, int max) =>
    s.length <= max ? s : '${s.substring(0, max)}…';

String _stackTop(StackTrace stack) =>
    stack.toString().split('\n').take(24).join('\n');

/// Runs one case in the current isolate. Returns
/// `[outcome, stage, errorType, message, stack, micros, modelSize, downstream]`.
List<Object?> runCase(FuzzTarget target, Object input) {
  final watch = Stopwatch()..start();
  TargetOutput output;
  try {
    output = target.run(input);
  } on NotationImportError catch (e) {
    // The last-resort guard caught a bug: it honours the contract, but it is
    // a bug all the same.
    return <Object?>[
      Outcome.crash.name,
      'import',
      'guarded ${e.cause.runtimeType}',
      _clip(e.cause.toString(), 300),
      _stackTop(e.causeStackTrace),
      watch.elapsedMicroseconds,
      0,
      0,
    ];
  } on FormatException catch (e) {
    return <Object?>[
      Outcome.rejected.name,
      'import',
      e.runtimeType.toString(),
      _clip(e.message, 300),
      null,
      watch.elapsedMicroseconds,
      0,
      0,
    ];
  } catch (e, stack) {
    return <Object?>[
      Outcome.crash.name,
      'import',
      e.runtimeType.toString(),
      _clip(e.toString(), 300),
      _stackTop(stack),
      watch.elapsedMicroseconds,
      0,
      0,
    ];
  }
  var downstream = 0;
  final midi = output.downstream;
  if (midi != null) {
    try {
      downstream = midi();
    } catch (e, stack) {
      return <Object?>[
        Outcome.crash.name,
        'midi',
        e.runtimeType.toString(),
        _clip(e.toString(), 300),
        _stackTop(stack),
        watch.elapsedMicroseconds,
        output.modelSize,
        0,
      ];
    }
  }
  return <Object?>[
    Outcome.ok.name,
    'import',
    null,
    null,
    null,
    watch.elapsedMicroseconds,
    output.modelSize,
    downstream,
  ];
}
