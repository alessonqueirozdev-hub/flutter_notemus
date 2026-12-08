import 'dart:io';
import 'dart:typed_data';

import 'package:notemus_cli/notemus_cli.dart';
import 'package:notemus_cli/src/commands/render.dart';
import 'package:notemus_cli/src/render/flutter_driver.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('svg without --flutter points to --flutter and exits 69', () async {
    final dir = tempDir();
    final r = await notemus([
      'render',
      fixture('tab.musicxml'),
      '${dir.path}/x.svg',
    ]);
    expect(r.exitCode, ExitCode.unavailable);
    expect(r.stderr, contains('Run the same command with --flutter'));
    expect(dir.listSync(), isEmpty);
  });

  test('pdf and png without --flutter exit 69 too', () async {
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
    expect(r.stdout, contains('svg  with --flutter'));
    expect(r.stdout, contains('--[no-]vector'));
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

  group('--flutter (argument checks only; nothing starts Flutter here)', () {
    test('renders svg, png or pdf only', () async {
      final r = await notemus([
        'render',
        '--flutter',
        fixture('tab.musicxml'),
        'x.tiff',
      ]);
      expect(r.exitCode, ExitCode.usage);
      expect(r.stderr, contains('--flutter renders svg, png or pdf'));
    });

    test('rejects a --flutter-root that is not a checkout', () async {
      final dir = tempDir();
      final r = await notemus([
        'render',
        '--flutter',
        '--flutter-root',
        dir.path,
        fixture('tab.musicxml'),
        p.join(dir.path, 'x.png'),
      ]);
      expect(r.exitCode, ExitCode.usage);
      expect(r.stderr, contains('is not a flutter_notemus checkout'));
    });

    test('a missing --text-font exits 66', () async {
      final dir = tempDir();
      final r = await notemus([
        'render',
        '--flutter',
        '--text-font',
        p.join(dir.path, 'none.ttf'),
        fixture('tab.musicxml'),
        p.join(dir.path, 'x.png'),
      ]);
      expect(r.exitCode, ExitCode.noInput);
    });

    test('the request carries the kind, the pages and --vector', () {
      final request = renderRequest(
        input: 'in.musicxml',
        format: 'musicXml',
        output: 'out.pdf',
        kind: 'pdf',
        paper: 'letter',
        pages: [2],
        pixelRatio: 2,
        vector: false,
        textFont: null,
        result: 'r.json',
      );
      expect(request['kind'], 'pdf');
      expect(request['vector'], isFalse);
      expect(request['pages'], [2]);
      expect(p.isAbsolute(request['input']! as String), isTrue);
      expect(p.isAbsolute(request['output']! as String), isTrue);
    });

    test('finds the repository root above packages/notemus_cli', () {
      final root = findFlutterRoot([Directory.current.path]);
      expect(root, isNotNull);
      expect(File(p.join(root!, flutterRenderEntryPoint)).existsSync(), isTrue);
      expect(findFlutterRoot([Directory.systemTemp.path]), isNull);
    });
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
