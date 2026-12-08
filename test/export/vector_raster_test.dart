// Vector output (ADR-006): the SVG and the vector PDF are checked for
// structure, and rasterized by an external renderer (Chrome for SVG,
// pdftoppm for PDF) to compare against the PNG export of the same score at
// the same scale. The raster comparisons are skipped when the renderer is not
// installed; CI installs both on Linux.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:xml/xml.dart';

import '../golden/_harness.dart';
import '../golden/corpus.dart';

/// Chrome or Chromium, or null.
String? _chrome() {
  final env = Platform.environment['NOTEMUS_CHROME'];
  if (env != null && File(env).existsSync()) return env;
  if (!Platform.isLinux) return null;
  for (final name in const [
    'google-chrome',
    'google-chrome-stable',
    'chromium',
    'chromium-browser',
  ]) {
    final r = Process.runSync('which', [name]);
    if (r.exitCode == 0) return (r.stdout as String).trim();
  }
  return null;
}

String? _pdftoppm() {
  if (!Platform.isLinux && !Platform.isMacOS) return null;
  final r = Process.runSync('which', ['pdftoppm']);
  return r.exitCode == 0 ? (r.stdout as String).trim() : null;
}

/// The text face the golden harness registers, embedded in the vector output
/// under every family the painters may ask for.
Map<String, Uint8List> _textFonts() {
  for (final path in const [
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    '/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf',
    r'C:\Windows\Fonts\arial.ttf',
    '/Library/Fonts/Arial.ttf',
    '/System/Library/Fonts/Supplemental/Arial.ttf',
  ]) {
    final f = File(path);
    if (f.existsSync()) {
      final bytes = f.readAsBytesSync();
      return {
        for (final family in const [
          kTextFontFamily,
          'Academico',
          'Century Schoolbook',
          'Edwin',
        ])
          family: bytes,
      };
    }
  }
  return const {};
}

class _Rgba {
  final int width, height;
  final Uint8List bytes;
  _Rgba(this.width, this.height, this.bytes);

  /// Luminance of (x, y), composited on white.
  int lum(int x, int y) {
    final i = (y * width + x) * 4;
    final a = bytes[i + 3] / 255;
    double c(int v) => v * a + 255 * (1 - a);
    return (0.299 * c(bytes[i]) +
            0.587 * c(bytes[i + 1]) +
            0.114 * c(bytes[i + 2]))
        .round();
  }
}

Future<_Rgba> _decode(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final out = _Rgba(image.width, image.height, data!.buffer.asUint8List());
  image.dispose();
  codec.dispose();
  return out;
}

Future<_Rgba> _fromImage(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return _Rgba(image.width, image.height, data!.buffer.asUint8List());
}

/// How far two renderings of the same music are apart.
///
/// Ink is a pixel darker than mid-grey. `inkMismatch` is the share of the
/// union of both inks that only one of them has, after forgiving a pixel of
/// anti-aliasing: an ink pixel counts as matched when the other image has ink
/// within 1 px of it.
({double inkMismatch, int inkA, int inkB}) _compare(_Rgba a, _Rgba b) {
  final w = a.width < b.width ? a.width : b.width;
  final h = a.height < b.height ? a.height : b.height;
  bool ink(_Rgba img, int x, int y) => img.lum(x, y) < 128;
  bool inkNear(_Rgba img, int x, int y) {
    for (var dy = -1; dy <= 1; dy++) {
      for (var dx = -1; dx <= 1; dx++) {
        final xx = x + dx, yy = y + dy;
        if (xx < 0 || yy < 0 || xx >= w || yy >= h) continue;
        if (ink(img, xx, yy)) return true;
      }
    }
    return false;
  }

  var inkA = 0, inkB = 0, union = 0, unmatched = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final ia = ink(a, x, y), ib = ink(b, x, y);
      if (ia) inkA++;
      if (ib) inkB++;
      if (!ia && !ib) continue;
      union++;
      if (ia && !ib && !inkNear(b, x, y)) unmatched++;
      if (ib && !ia && !inkNear(a, x, y)) unmatched++;
    }
  }
  return (
    inkMismatch: union == 0 ? 0 : unmatched / union,
    inkA: inkA,
    inkB: inkB,
  );
}

Future<Uint8List> _chromeRaster(
  String chrome,
  String svg,
  double width,
  double height,
  double scale,
) async {
  final dir = await Directory.systemTemp.createTemp('notemus_svg_');
  try {
    final file = File('${dir.path}/score.svg')..writeAsStringSync(svg);
    final png = '${dir.path}/score.png';
    final result = await Process.run(chrome, [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--hide-scrollbars',
      '--force-device-scale-factor=$scale',
      '--window-size=${width.ceil()},${height.ceil()}',
      '--user-data-dir=${dir.path}/profile',
      '--screenshot=$png',
      file.uri.toString(),
    ]);
    if (!File(png).existsSync()) {
      throw StateError('Chrome produced no screenshot: ${result.stderr}');
    }
    return File(png).readAsBytesSync();
  } finally {
    dir.deleteSync(recursive: true);
  }
}

Future<List<Uint8List>> _pdfRaster(
  String pdftoppm,
  Uint8List pdf,
  int dpi,
) async {
  final dir = await Directory.systemTemp.createTemp('notemus_pdf_');
  try {
    File('${dir.path}/score.pdf').writeAsBytesSync(pdf);
    final r = await Process.run(pdftoppm, [
      '-r',
      '$dpi',
      '-png',
      '${dir.path}/score.pdf',
      '${dir.path}/page',
    ]);
    if (r.exitCode != 0) throw StateError('pdftoppm failed: ${r.stderr}');
    final pages =
        dir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.png'))
            .toList()
          ..sort((x, y) => x.path.compareTo(y.path));
    return [for (final p in pages) p.readAsBytesSync()];
  } finally {
    dir.deleteSync(recursive: true);
  }
}

/// With NOTEMUS_VECTOR_OUT set, writes the SVG and both rasters (as PNG)
/// there for inspection.
Future<void> _dump(
  String name, {
  String? svg,
  required _Rgba a,
  required _Rgba b,
}) async {
  final out = Platform.environment['NOTEMUS_VECTOR_OUT'];
  if (out == null) return;
  if (svg != null) File('$out/$name.svg').writeAsStringSync(svg);
  for (final (tag, img) in [('ref', a), ('vec', b)]) {
    final buffer = await ui.ImmutableBuffer.fromUint8List(img.bytes);
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: img.width,
      height: img.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final codec = await descriptor.instantiateCodec();
    final frame = await codec.getNextFrame();
    final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    File('$out/$name.$tag.png').writeAsBytesSync(png!.buffer.asUint8List());
    frame.image.dispose();
  }
}

/// Corpus cases compared in raster: plain notes, accidentals, beams and
/// tuplets, articulations, several systems, ties and slurs, text.
const _rasterCases = [
  's01_c_major_scale',
  's02_ode_to_joy',
  'm02_accidentals',
  'm04_triplets',
  'm04c_articulations_extended',
  'm04e_multi_system',
  'm04r_chord_ties',
  'm04s_rehearsal_marks',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final chrome = _chrome();
  final pdftoppm = _pdftoppm();
  late Map<String, Uint8List> textFonts;

  setUpAll(() async {
    await loadNotemusFonts();
    textFonts = _textFonts();
  });

  group('display list', () {
    test('every corpus case records without a warning', () async {
      final exporter = ScoreSvgExporter(metadata: SmuflMetadata());
      for (final c in corpus) {
        final list = await exporter.recordStaff(
          c.build(),
          width: c.size.width,
          staffSpace: c.staffSpace,
        );
        expect(list.warnings, isEmpty, reason: c.id);
        expect(list.commands, isNotEmpty, reason: c.id);
        // Paths are recorded exactly, not sampled.
        expect(
          list.commands.whereType<DlPathCommand>().where((p) => p.approximated),
          isEmpty,
          reason: c.id,
        );
      }
    });

    test('glyphs keep their SMuFL name and their owning note', () async {
      final c = corpus.firstWhere((c) => c.id == 's02_ode_to_joy');
      final list = await ScoreSvgExporter(
        metadata: SmuflMetadata(),
      ).recordStaff(c.build(), width: c.size.width, staffSpace: c.staffSpace);
      final glyphs = list.commands.whereType<DlGlyph>().toList();
      expect(glyphs.where((g) => g.name == null), isEmpty);
      final heads = glyphs.where((g) => g.name!.startsWith('notehead'));
      expect(heads, isNotEmpty);
      for (final h in heads) {
        expect(h.inkBounds, isNotNull);
        final owners = list.elementPath(h.element).map((e) => e.kind);
        expect(owners, anyOf(contains('note'), contains('chord')));
      }
    });

    // ELEMENT-MAP-TEST-START
    test('the element map names every ink category the bench uses', () async {
      final c = corpus.firstWhere((c) => c.id == 's02_ode_to_joy');
      final list = await ScoreSvgExporter(
        metadata: SmuflMetadata(),
      ).recordStaff(c.build(), width: c.size.width, staffSpace: c.staffSpace);
      final items = list.items;
      for (final category in [
        DlCategory.notehead,
        DlCategory.stem,
        DlCategory.staffLine,
        DlCategory.clefkey,
        DlCategory.barline,
      ]) {
        expect(
          items.where((i) => i.category == category),
          isNotEmpty,
          reason: category.name,
        );
      }
      for (final h in items.where((i) => i.category == DlCategory.notehead)) {
        expect(h.glyphName, startsWith('notehead'));
        expect(h.ownerOfKind({'note', 'chord'}), isNotNull);
        expect(h.bounds, isNotNull);
      }
      // A stem is owned by its note, and sits at one side of its notehead.
      final stem = items.firstWhere((i) => i.category == DlCategory.stem);
      final note = stem.ownerOfKind({'note'})!;
      final head = items.firstWhere(
        (i) =>
            i.category == DlCategory.notehead &&
            i.ownerOfKind({'note'})?.id == note.id,
      );
      final sb = stem.bounds!, hb = head.bounds!;
      expect(
        (sb.left - hb.left).abs() < 2 || (sb.right - hb.right).abs() < 2,
        isTrue,
        reason: 'stem $sb, head $hb',
      );
    });
    // ELEMENT-MAP-TEST-END

    test('a real canvas is untouched by the helpers', () {
      // Outside a recording, newPath() is a plain engine path.
      expect(newPath(), isNot(isA<RecordingPath>()));
    });
  });

  group('SVG', () {
    test('is well-formed SVG 1.1 with grouped, identified elements', () async {
      final c = corpus.firstWhere((c) => c.id == 's02_ode_to_joy');
      final svg = await ScoreSvgExporter(
        metadata: SmuflMetadata(),
      ).staffToSvg(c.build(), width: c.size.width, staffSpace: c.staffSpace);
      final doc = XmlDocument.parse(svg);
      expect(doc.rootElement.getAttribute('version'), '1.1');
      final notes = doc
          .findAllElements('g')
          .where((g) => g.getAttribute('class') == 'nm-note')
          .toList();
      expect(notes, isNotEmpty);
      for (final n in notes) {
        expect(n.getAttribute('data-pitch'), matches(RegExp(r'^[A-G]')));
        expect(n.getAttribute('data-measure'), isNotNull);
      }
      final ids = [
        for (final g in doc.findAllElements('g')) ?g.getAttribute('id'),
      ];
      expect(ids.toSet().length, ids.length, reason: 'ids are unique');
      expect(
        doc.findAllElements('style').single.innerText,
        contains('@font-face'),
      );
    });

    test('a whole score and its pages export', () async {
      final score = Score(
        title: 'Vector',
        composer: 'Notemus',
        staffGroups: [
          StaffGroup(
            staves: [corpus.first.build(), corpus[1].build()],
            bracket: BracketType.brace,
          ),
        ],
      );
      final one = await exportScoreToSvg(score);
      expect(
        XmlDocument.parse(one)
            .findAllElements('g')
            .where((g) => g.getAttribute('class') == 'nm-bracket'),
        isNotEmpty,
      );
      final pages = await exportScorePagesToSvg(score);
      expect(pages, isNotEmpty);
      final first = XmlDocument.parse(pages.first);
      expect(first.rootElement.getAttribute('width'), '595.276');
      expect(
        first
            .findAllElements('g')
            .where((g) => g.getAttribute('class') == 'nm-credit'),
        isNotEmpty,
      );
    });

    for (final id in _rasterCases) {
      for (final paths in [false, true]) {
        test(
          'rasterizes like the PNG export: $id${paths ? ' (glyphs as paths)' : ''}',
          () async {
            final c = corpus.firstWhere((c) => c.id == id);
            final metadata = SmuflMetadata();
            final staff = c.build();
            final image = await ScoreRasterizer.renderStaffToImage(
              staff: staff,
              metadata: metadata,
              width: c.size.width,
              staffSpace: c.staffSpace,
              pixelRatio: 2,
            );
            final reference = await _fromImage(image);
            image.dispose();
            final exporter = ScoreSvgExporter(
              metadata: metadata,
              textFonts: textFonts,
              options: SvgOptions(glyphsAsPaths: paths, textAsPaths: paths),
            );
            final list = await exporter.recordStaff(
              staff,
              width: c.size.width,
              staffSpace: c.staffSpace,
            );
            final svg = await exporter.toSvg(list);
            final shot = await _decode(
              await _chromeRaster(
                chrome!,
                svg,
                list.size.width,
                list.size.height,
                2,
              ),
            );
            await _dump(
              '$id${paths ? '.paths' : ''}',
              svg: svg,
              a: reference,
              b: shot,
            );
            final d = _compare(reference, shot);
            // ignore: avoid_print
            print(
              '$id paths=$paths: ink ${d.inkA} vs ${d.inkB}, '
              'mismatch ${(d.inkMismatch * 100).toStringAsFixed(2)} %',
            );
            expect(d.inkB, greaterThan(d.inkA * 0.9));
            expect(d.inkMismatch, lessThan(0.02));
          },
          skip: chrome == null ? 'Chrome/Chromium not found' : false,
        );
      }
    }
  });

  group('vector PDF', () {
    Score pagedScore() => Score(
      title: 'Ode to Joy',
      composer: 'L. van Beethoven',
      staffGroups: [
        StaffGroup(
          staves: [corpus.firstWhere((c) => c.id == 's02_ode_to_joy').build()],
        ),
        StaffGroup(
          staves: [
            corpus.firstWhere((c) => c.id == 'm04e_multi_system').build(),
          ],
        ),
      ],
    );

    test('has real pages, embedded font subsets and selectable text', () async {
      final exporter = PdfExporter(
        score: pagedScore(),
        metadata: SmuflMetadata(),
      );
      final bytes = await exporter.exportPages(
        vector: true,
        textFonts: textFonts,
      );
      expect(exporter.warnings, isEmpty);
      final text = String.fromCharCodes(bytes);
      expect(text, startsWith('%PDF-1.6'));
      // A4 in points.
      expect(text, contains('/MediaBox [0 0 595.2756 841.8898]'));
      expect(text, contains('/FontFile3'));
      expect(text, contains('/ToUnicode'));
      expect(text, isNot(contains('/Subtype /Image')));
      expect(bytes.length, lessThan(200 * 1024));
    });

    test(
      'rasterizes like the PNG pages',
      () async {
        final score = pagedScore();
        final metadata = SmuflMetadata();
        final pages = ScorePages(score: score, metadata: metadata);
        final bytes = await PdfExporter(
          score: score,
          metadata: metadata,
        ).exportPages(vector: true, textFonts: textFonts);
        // 144 dpi = 2 device pixels per point.
        final rasters = await _pdfRaster(pdftoppm!, bytes, 144);
        expect(rasters, hasLength(pages.pageCount));
        for (var i = 0; i < pages.pageCount; i++) {
          final reference = await _decode(await pages.toPng(i, pixelRatio: 2));
          final shot = await _decode(rasters[i]);
          await _dump('pdf-page${i + 1}', a: reference, b: shot);
          final d = _compare(reference, shot);
          // ignore: avoid_print
          print(
            'PDF page ${i + 1}: ink ${d.inkA} vs ${d.inkB}, '
            'mismatch ${(d.inkMismatch * 100).toStringAsFixed(2)} %',
          );
          expect(d.inkB, greaterThan(d.inkA * 0.9));
          expect(d.inkMismatch, lessThan(0.02));
        }
      },
      skip: pdftoppm == null ? 'pdftoppm not found' : false,
    );
  });
}
