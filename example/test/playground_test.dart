// The playground is the landing page of the web demo, so these check what a
// visitor does first: a sample opens, a deep link opens the sample it names,
// a file opens (and a broken one says so instead of crashing), and the
// export menu offers every format the core writes.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_notemus_example/playground/export_targets.dart';
import 'package:flutter_notemus_example/playground/exports.dart';
import 'package:flutter_notemus_example/playground/host/playground_host.dart';
import 'package:flutter_notemus_example/playground/playground_page.dart';
import 'package:flutter_notemus_example/playground/samples.dart';
import 'package:flutter_notemus_example/showcase_bootstrap.dart';

class FakeHost implements PlaygroundHost {
  FakeHost({Uri? uri, this.nextFile})
      : initialUri = uri ?? Uri.parse('https://example.test/');

  PickedFile? nextFile;
  final List<(String, Uint8List, String)> saved = [];
  final List<Map<String, String>> queries = [];
  final StreamController<PickedFile> drops = StreamController.broadcast();

  @override
  final Uri initialUri;

  @override
  bool get canPickFiles => true;

  @override
  Future<PickedFile?> pickFile(List<String> extensions) async => nextFile;

  @override
  Future<String?> saveFile(
    String fileName,
    Uint8List bytes,
    String mimeType,
  ) async {
    saved.add((fileName, bytes, mimeType));
    return null;
  }

  @override
  Stream<PickedFile> get droppedFiles => drops.stream;

  @override
  Stream<bool> get dragHover => const Stream.empty();

  @override
  void replaceQuery(Map<String, String> query) => queries.add(query);

  @override
  void openUrl(String url) {}

  @override
  PlaygroundSynth? createSynth() => null;

  @override
  void markFirstScore() {}
}

const String _abcTune = '''
X:1
T:Test Tune
M:4/4
L:1/4
K:G
G A B c | d2 B2 | c B A G | G4 |]
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await ensureShowcaseAssetsLoaded();
    // Outside the tests' fake clock: a deferred library's first load does
    // not finish under it.
    await PlaygroundPage.preloadAll();
  });

  Future<PlaygroundPageState> pumpPlayground(
    WidgetTester tester,
    FakeHost host, {
    Size size = const Size(1400, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          // material_ui replaces this from Flutter 3.47; the example keeps
          // the framework's, as main.dart does.
          // ignore: deprecated_member_use
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        home: PlaygroundPage(host: host, prefetch: false),
      ),
    );
    return tester.state<PlaygroundPageState>(find.byType(PlaygroundPage));
  }

  /// A few frames, for dialogs and menus to open (pumpAndSettle would wait
  /// on the progress indicators forever).
  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Scrolls the sample gallery to [id]'s card and taps it.
  Future<void> tapSample(WidgetTester tester, String id) async {
    final card = find.byKey(ValueKey('sample-$id'));
    await tester.scrollUntilVisible(
      card,
      120,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('sample-list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pump();
    await tester.tap(card);
  }

  /// Pumps until [done] or about five seconds of frames have gone by. The
  /// asset reads are real I/O, so they are given real time to finish.
  Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump();
  }

  testWidgets('the default sample opens on arrival', (tester) async {
    final state = await pumpPlayground(tester, FakeHost());
    await pumpUntil(tester, () => state.document != null);

    expect(state.error, isNull);
    expect(state.document?.title, 'Für Elise');
    expect(find.byType(ScoreView), findsOneWidget);
    expect(find.byKey(const ValueKey('sample-fur-elise')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every bundled sample opens without an error', (tester) async {
    final state = await pumpPlayground(tester, FakeHost());
    await pumpUntil(tester, () => state.document != null);

    for (final sample in kPlaygroundSamples) {
      unawaited(state.openSample(sample));
      await pumpUntil(tester, () => state.document?.name == sample.fileName);
      expect(state.error, isNull, reason: sample.id);
      expect(state.document?.name, sample.fileName, reason: sample.id);
      expect(tester.takeException(), isNull, reason: sample.id);
    }
  });

  testWidgets('tapping a sample card opens that sample', (tester) async {
    final state = await pumpPlayground(tester, FakeHost());
    await pumpUntil(tester, () => state.document != null);

    await tapSample(tester, 'greensleeves');
    await pumpUntil(tester, () => state.document?.title == 'Greensleeves');

    expect(state.document?.title, 'Greensleeves');
    expect(state.document?.formatName, 'MEI');
  });

  testWidgets('a deep link opens the sample and view it names', (tester) async {
    final host = FakeHost(
      uri: Uri.parse('https://example.test/?sample=old-hundredth&view=pages'),
    );
    final state = await pumpPlayground(tester, host);
    await pumpUntil(tester, () => state.document != null);

    expect(state.document?.title, 'Old Hundredth');
    expect(find.byType(PagedScoreView), findsOneWidget);
    expect(find.byType(ScoreView), findsNothing);
  });

  testWidgets('an unknown sample in the link falls back to the first one', (
    tester,
  ) async {
    final host = FakeHost(uri: Uri.parse('https://example.test/?sample=nope'));
    final state = await pumpPlayground(tester, host);
    await pumpUntil(tester, () => state.document != null);

    expect(state.document?.name, kPlaygroundSamples.first.fileName);
  });

  testWidgets('choosing a sample writes its deep link', (tester) async {
    final host = FakeHost();
    final state = await pumpPlayground(tester, host);
    await pumpUntil(tester, () => state.document != null);

    await tapSample(tester, 'ode-to-joy');
    await pumpUntil(tester, () => state.document?.title == 'Ode to Joy');

    expect(host.queries.last['sample'], 'ode-to-joy');
  });

  testWidgets('opening a valid file shows it', (tester) async {
    final host = FakeHost(
      nextFile: PickedFile(
        'tune.abc',
        Uint8List.fromList(utf8.encode(_abcTune)),
      ),
    );
    final state = await pumpPlayground(tester, host);
    await pumpUntil(tester, () => state.document != null);

    await tester.tap(find.byKey(const ValueKey('open-file')));
    await pumpUntil(tester, () => state.document?.title == 'Test Tune');

    expect(state.document?.title, 'Test Tune');
    expect(state.error, isNull);
    expect(find.byKey(const ValueKey('open-error')), findsNothing);
  });

  testWidgets('a file without an extension is detected from its content', (
    tester,
  ) async {
    final host = FakeHost();
    final state = await pumpPlayground(tester, host);
    await pumpUntil(tester, () => state.document != null);

    host.drops.add(
      PickedFile('download', Uint8List.fromList(utf8.encode(_abcTune))),
    );
    await pumpUntil(tester, () => state.document?.title == 'Test Tune');

    expect(state.document?.formatName, 'ABC');
  });

  testWidgets('a broken file shows a friendly error, never a crash', (
    tester,
  ) async {
    final host = FakeHost(
      nextFile: PickedFile(
        'broken.musicxml',
        Uint8List.fromList(utf8.encode('<score-partwise><part>')),
      ),
    );
    final state = await pumpPlayground(tester, host);
    await pumpUntil(tester, () => state.document != null);
    final before = state.document;

    await tester.tap(find.byKey(const ValueKey('open-file')));
    await pumpUntil(tester, () => state.error != null);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('open-error')), findsOneWidget);
    expect(state.error!.message, contains('could not be read'));
    // The score that was open stays open.
    expect(state.document, same(before));

    // Dismissing the banner clears it.
    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pump();
    expect(find.byKey(const ValueKey('open-error')), findsNothing);
  });

  testWidgets('random bytes are refused with an error', (tester) async {
    final host = FakeHost(
      nextFile: PickedFile(
        'noise.bin',
        Uint8List.fromList(List.generate(512, (i) => (i * 37 + 11) % 256)),
      ),
    );
    final state = await pumpPlayground(tester, host);
    await pumpUntil(tester, () => state.document != null);

    await tester.tap(find.byKey(const ValueKey('open-file')));
    await pumpUntil(tester, () => state.error != null);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('open-error')), findsOneWidget);
  });

  testWidgets('a MIDI file is refused: the format is written, not read', (
    tester,
  ) async {
    final host = FakeHost(
      nextFile: PickedFile('song.mid', Uint8List.fromList([0x4D, 0x54, 0x68])),
    );
    final state = await pumpPlayground(tester, host);
    await pumpUntil(tester, () => state.document != null);

    await tester.tap(find.byKey(const ValueKey('open-file')));
    await pumpUntil(tester, () => state.error != null);

    expect(state.error!.message, contains('not opened'));
  });

  testWidgets('the export menu offers every format the core writes', (
    tester,
  ) async {
    final state = await pumpPlayground(tester, FakeHost());
    await pumpUntil(tester, () => state.document != null);

    await tester.tap(find.byKey(const ValueKey('export')));
    await pumpFrames(tester);

    final writable = NotationFileFormat.values.where((f) => f.canWrite);
    expect(writable, isNotEmpty);
    for (final format in writable) {
      final tile = find.byKey(ValueKey('export-${format.name}'));
      await tester.scrollUntilVisible(
        tile,
        80,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('export-list')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(tile, findsOneWidget, reason: format.name);
    }
    for (final rendered in RenderedExport.values) {
      final tile = find.byKey(ValueKey('export-${rendered.name}'));
      await tester.scrollUntilVisible(
        tile,
        80,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('export-list')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(tile, findsOneWidget, reason: rendered.name);
    }
  });

  testWidgets('exporting MusicXML saves a file that reads back', (
    tester,
  ) async {
    final host = FakeHost();
    final state = await pumpPlayground(tester, host);
    await pumpUntil(tester, () => state.document != null);

    await tester.tap(find.byKey(const ValueKey('export')));
    await pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('export-musicXml')));
    await pumpUntil(tester, () => host.saved.isNotEmpty);

    expect(host.saved, hasLength(1));
    final (name, bytes, mime) = host.saved.single;
    expect(name, endsWith('.musicxml'));
    expect(mime, contains('musicxml'));
    final back = NotationConverter.read(bytes, NotationFileFormat.musicXml);
    expect(back.title, 'Für Elise');
  });

  for (final rendered in RenderedExport.values) {
    testWidgets('the ${rendered.name} export renders the pages', (
      tester,
    ) async {
      final bytes = File(
        'assets/samples/ode_to_joy.musicxml',
      ).readAsBytesSync();
      final score = NotationConverter.read(bytes, NotationFileFormat.musicXml);
      // Rasterising is real work on the engine, outside the fake clock.
      final output = await tester.runAsync(
        () => exportScore(
          ExportTarget.rendered(rendered),
          score,
          pageFormat: const PageFormat(paper: PaperSize.letter),
        ),
      );

      expect(output, isNotNull);
      expect(output!.bytes.length, greaterThan(1000));
      switch (rendered) {
        case RenderedExport.pdf:
          expect(String.fromCharCodes(output.bytes.take(5)), '%PDF-');
        case RenderedExport.pdfVector:
          expect(String.fromCharCodes(output.bytes.take(5)), '%PDF-');
          // Glyphs as embedded fonts, not a picture of the page.
          expect(latin1.decode(output.bytes), contains('/FontFile'));
        case RenderedExport.svg:
          final svg = utf8.decode(output.bytes);
          expect(svg, contains('<svg'));
          expect(svg, contains('</svg>'));
        case RenderedExport.png:
          expect(output.bytes.take(4), [0x89, 0x50, 0x4E, 0x47]);
      }
    });
  }

  testWidgets('a Guitar Pro file offers tab and notation toggles and tracks', (
    tester,
  ) async {
    final state = await pumpPlayground(tester, FakeHost());
    await pumpUntil(tester, () => state.document != null);

    unawaited(state.openSample(sampleById('blues-lick')!));
    await pumpUntil(tester, () => state.document?.isGuitarPro ?? false);

    expect(find.byKey(const ValueKey('show-tab')), findsOneWidget);
    expect(find.byKey(const ValueKey('show-notation')), findsOneWidget);
    expect(find.byKey(const ValueKey('part-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('part-1')), findsOneWidget);

    ScoreView view() => tester.widget<ScoreView>(find.byType(ScoreView));
    final all = view().score.staffCount;
    expect(all, 4);

    await tester.tap(find.byKey(const ValueKey('show-notation')));
    await tester.pump();
    expect(view().score.allStaves.every((s) => s.isTablature), isTrue);

    await tester.tap(find.byKey(const ValueKey('part-1')));
    await tester.pump();
    expect(view().score.staffGroups, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a multi-tune ABC file lets the visitor pick a tune', (
    tester,
  ) async {
    final state = await pumpPlayground(tester, FakeHost());
    await pumpUntil(tester, () => state.document != null);

    unawaited(state.openSample(sampleById('songbook')!));
    await pumpUntil(
      tester,
      () => state.document?.tuneTitles.isNotEmpty ?? false,
    );
    expect(state.document!.tuneTitles, hasLength(4));
    expect(find.byKey(const ValueKey('tune')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('tune')));
    await pumpFrames(tester);
    await tester.tap(find.text('2. Drunken Sailor').last);
    await pumpUntil(tester, () => state.document?.tuneIndex == 1);
    expect(state.document?.title, 'Drunken Sailor');
  });

  testWidgets('edit mode shows the editor with its palette', (tester) async {
    final state = await pumpPlayground(tester, FakeHost());
    await pumpUntil(tester, () => state.document != null);

    await tester.tap(find.byKey(const ValueKey('edit')));
    await pumpUntil(
      tester,
      () => find.byType(EditableScore).evaluate().isNotEmpty,
    );

    expect(find.byType(EditableScore), findsOneWidget);
    expect(find.text('N  Write'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('edit')));
    await tester.pump();
    expect(find.byType(EditableScore), findsNothing);
  });

  testWidgets('the page fits a phone screen', (tester) async {
    final state = await pumpPlayground(
      tester,
      FakeHost(),
      size: const Size(390, 844),
    );
    await pumpUntil(tester, () => state.document != null);

    expect(tester.takeException(), isNull);
    expect(state.document?.title, 'Für Elise');
    // The samples move to a drawer on a narrow screen.
    expect(find.byKey(const ValueKey('sample-fur-elise')), findsNothing);
  });

  testWidgets('the playback bar says honestly what plays', (tester) async {
    final state = await pumpPlayground(tester, FakeHost());
    await pumpUntil(tester, () => state.document != null);

    expect(find.textContaining('issue #15'), findsWidgets);
    expect(find.textContaining('playhead runs silently'), findsOneWidget);
  });
}
