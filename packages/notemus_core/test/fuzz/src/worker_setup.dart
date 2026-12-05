// Worker isolate configurations.

import 'package:notemus_core/notemus_core.dart';

/// Crashes surface with their real type (the import guard rethrows them), so
/// the fuzzer sees the bug, not the guard's FormatException.
void strictWorker() {
  ImportGuard.rethrowUnexpected = true;
}

/// The guard as users get it: every failure must be a FormatException. A
/// [NotationImportError] is still reported as a crash by `runCase`.
void productionWorker() {
  ImportGuard.rethrowUnexpected = false;
}
