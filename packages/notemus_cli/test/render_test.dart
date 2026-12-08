import 'dart:typed_data';

import 'package:notemus_cli/notemus_cli.dart';
import 'package:notemus_cli/src/commands/render.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('svg says it is not available yet and exits 69', () async {
    final dir = tempDir();
    final r = await notemus([
      'render',
      fixture('tab.musicxml'),
      '${dir.path}/x.svg',
    ]);
    expect(r.exitCode, ExitCode.unavailable);
    expect(r.stderr, contains('SVG output is not available yet'));
    expect(dir.listSync(), isEmpty);
  });

  test('pdf and png are not available in the pure-Dart CLI', () async {
    for (final extension in ['pdf', 'png']) {
      final r = await notemus([
        'render',
        fixture('tab.musicxml'),
        'x.$extension',
      ]);
      expect(r.exitCode, ExitCode.unavailable, reason: extension);
    }
  });

  test('an unknown extension is a usage error', () async {
    final r = await notemus(['render', fixture('tab.musicxml'), 'x.doc']);
    expect(r.exitCode, ExitCode.usage);
    expect(r.stderr, contains('.svg'));
  });

  test('help lists each output format and whether it works', () async {
    final r = await notemus(['help', 'render']);
    expect(r.stdout, contains('svg  not available yet'));
  });

  test('a working renderer plugs in through Renderers.all', () async {
    final fake = _FakeSvg();
    Renderers.all.insert(0, fake);
    addTearDown(() => Renderers.all.remove(fake));
    final dir = tempDir();
    final r = await notemus([
      'render',
      fixture('tab.musicxml'),
      '${dir.path}/x.svg',
    ]);
    expect(r.exitCode, 0, reason: '$r');
    expect(r.stderr, contains('x-1.svg'));
    expect(r.stderr, contains('x-2.svg'));
  });

  test('pagePath numbers pages before the extension', () {
    expect(pagePath('out/score.svg', 3), 'out/score-3.svg');
  });
}

class _FakeSvg implements ScoreRenderer {
  @override
  String get name => 'svg';
  @override
  List<String> get extensions => const ['svg'];
  @override
  bool get multiPage => false;
  @override
  String? get unavailableReason => null;
  @override
  Future<List<RenderedPage>> render(score, options) async => [
    RenderedPage(1, Uint8List.fromList('<svg/>'.codeUnits)),
    RenderedPage(2, Uint8List.fromList('<svg/>'.codeUnits)),
  ];
}
