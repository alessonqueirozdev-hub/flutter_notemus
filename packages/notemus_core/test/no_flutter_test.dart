// Proves the package is pure Dart.
//
// Running this file under `dart test` is half the proof already: a library
// that reached `dart:ui` or `package:flutter` would not even compile on the
// plain Dart VM. The scan below is the other half — it names the offending
// file when someone adds such an import, instead of failing with a compiler
// error far from the cause — and it also rejects the platform libraries that
// would keep the core off the web and out of a WasmGC module.

import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('no library under lib/ imports Flutter or a platform-only library', () {
    final forbidden = RegExp(
      r'''^\s*(import|export)\s+['"]'''
      r'''(package:flutter(_[a-z_]+)?/|dart:(ui|io|html|ffi|isolate|mirrors|js_interop|js_util)\b)''',
      multiLine: true,
    );
    final offenders = <String>[];
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
    for (final file in files) {
      for (final match in forbidden.allMatches(file.readAsStringSync())) {
        offenders.add('${file.path}: ${match.group(0)!.trim()}');
      }
    }
    // A sanity floor, so a wrong working directory cannot pass vacuously.
    expect(files.length, greaterThan(50));
    expect(offenders, isEmpty);
  });

  test('the pubspec depends on nothing from the Flutter SDK', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, isNot(contains('sdk: flutter')));
    expect(pubspec, isNot(contains('flutter:')));
  });
}
