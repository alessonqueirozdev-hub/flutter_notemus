// test/export/pdf_text_test.dart
//
// The words of a vector PDF read back as they were written. The layout
// measures text in the bundled Edwin; the vector pages must embed that face,
// or the letters land at Edwin's positions in another font's widths and a
// text extractor (or a reader's search) sees "Jes u Chris t" for "Jesu
// Christ". This file registers the real Edwin faces (the golden harness
// registers a host face under that name instead), so it runs on its own.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_test/flutter_test.dart';

import '../golden/corpus.dart';

String? _pdftotext() {
  if (!Platform.isLinux && !Platform.isMacOS) return null;
  final r = Process.runSync('which', ['pdftotext']);
  return r.exitCode == 0 ? (r.stdout as String).trim() : null;
}

Future<void> _register(String family, List<String> paths) async {
  final loader = FontLoader(family);
  for (final path in paths) {
    final bytes = File(path).readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

Future<String> _extract(String pdftotext, List<int> pdf) async {
  final dir = Directory.systemTemp.createTempSync('notemus_pdf_text');
  try {
    File('${dir.path}/score.pdf').writeAsBytesSync(pdf);
    final r = await Process.run(pdftotext, [
      '-enc',
      'UTF-8',
      '${dir.path}/score.pdf',
      '-',
    ]);
    if (r.exitCode != 0) throw StateError('pdftotext failed: ${r.stderr}');
    return r.stdout as String;
  } finally {
    dir.deleteSync(recursive: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final pdftotext = _pdftotext();

  setUpAll(() async {
    await _register('packages/flutter_notemus/Bravura', [
      'assets/smufl/Bravura.otf',
    ]);
    await _register(kBundledTextFontFamily, [
      for (final f in const [
        'Edwin-Roman.otf',
        'Edwin-Italic.otf',
        'Edwin-Bold.otf',
        'Edwin-BdIta.otf',
      ])
        'assets/text/$f',
    ]);
  });

  test(
    'the title and composer of a vector PDF extract word for word',
    () async {
      const title = 'Jesu Christ, du bist mein Leben (BWV 253)';
      const composer = 'Johann Sebastian Bach';
      final score = Score(
        title: title,
        composer: composer,
        staffGroups: [
          StaffGroup(
            staves: [
              corpus.firstWhere((c) => c.id == 's02_ode_to_joy').build(),
            ],
          ),
        ],
      );
      final exporter = PdfExporter(score: score, metadata: SmuflMetadata());
      final bytes = await exporter.exportPages(vector: true);
      expect(exporter.warnings, isEmpty);
      // The text is in an embedded face, not a standard 14 font.
      expect(String.fromCharCodes(bytes), isNot(contains('/Times-')));

      final lines = (await _extract(
        pdftotext!,
        bytes,
      )).split('\n').map((l) => l.trim()).toList();
      expect(lines, contains(title));
      expect(lines, contains(composer));
    },
    skip: pdftotext == null ? 'pdftotext not found' : false,
  );
}
