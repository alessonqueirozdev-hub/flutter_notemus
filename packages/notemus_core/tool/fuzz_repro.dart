// Replays one input through one fuzz target and says how it ends.
//
//   dart run --enable-vm-service tool/fuzz_repro.dart <target> <file> [seconds]
//
// Prints the outcome, the exception and its stack. When the case runs past
// [seconds] (default 5), it pauses the worker isolate through the VM service
// and prints where it is stuck, which is what a hang report needs.

import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'dart:isolate';

import 'package:vm_service/vm_service.dart' hide Isolate;
import 'package:vm_service/vm_service_io.dart';

import '../test/fuzz/src/targets.dart';
import '../test/fuzz/src/worker.dart';

Future<void> main(List<String> args) async {
  if (args.length < 2) {
    stderr.writeln(
      'usage: dart run --enable-vm-service tool/fuzz_repro.dart '
      '<target> <file> [seconds]',
    );
    exit(64);
  }
  final target = targetNamed(args[0]);
  final file = File(args[1]);
  final seconds = args.length > 2 ? int.parse(args[2]) : 5;
  final Object input = target.kind.isBinary
      ? file.readAsBytesSync()
      : file.readAsStringSync();

  final done = ReceivePort();
  final isolate = await Isolate.spawn(_run, <Object?>[
    done.sendPort,
    target.name,
    input,
  ], debugName: 'fuzz-repro');
  final reply = await done.first.timeout(
    Duration(seconds: seconds),
    onTimeout: () => null,
  );
  if (reply is List<Object?>) {
    stdout
      ..writeln('outcome: ${reply[0]} (${reply[1]})')
      ..writeln('error: ${reply[2]}: ${reply[3]}')
      ..writeln('time: ${(reply[5]! as int) / 1000} ms')
      ..writeln('model size: ${reply[6]}, midi size: ${reply[7]}')
      ..writeln(reply[4] ?? '');
    isolate.kill();
    exit(0);
  }

  stdout.writeln('HANG: still running after ${seconds}s');
  final info = await Service.getInfo();
  final uri = info.serverWebSocketUri;
  if (uri == null) {
    stdout.writeln('(run with --enable-vm-service to see where it is stuck)');
    isolate.kill(priority: Isolate.immediate);
    exit(2);
  }
  final service = await vmServiceConnectUri(uri.toString());
  final vm = await service.getVM();
  final ref = vm.isolates!.firstWhere((i) => i.name == 'fuzz-repro');
  await service.pause(ref.id!);
  for (var i = 0; i < 50; i++) {
    final state = await service.getIsolate(ref.id!);
    if (state.pauseEvent?.kind == EventKind.kPauseInterrupted) break;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  final stack = await service.getStack(ref.id!, limit: 40);
  for (final frame in stack.frames ?? <Frame>[]) {
    final location = frame.location;
    final script = location?.script?.uri ?? '?';
    var line = '?';
    final tokenPos = location?.tokenPos;
    if (location?.script?.id != null && tokenPos != null) {
      final s = await service.getObject(ref.id!, location!.script!.id!);
      if (s is Script) line = '${s.getLineNumberFromTokenPos(tokenPos)}';
    }
    stdout.writeln('  ${frame.function?.name}  $script:$line');
  }
  isolate.kill(priority: Isolate.immediate);
  await service.dispose();
  exit(2);
}

void _run(List<Object?> args) {
  final reply = args[0]! as SendPort;
  final target = targetNamed(args[1]! as String);
  reply.send(runCase(target, args[2]!));
}
