// Pure-Dart text layout (notemus_core's TextShaper, SfntTextMeasurer and
// SfntGlyphMeasurer) against Flutter's TextPainter, on what the corpus
// actually draws: every string and every SMuFL glyph recorded from the golden
// corpus and from engraved pages with a title block, plus a grid of sizes,
// heights, weights and letter spacings.
//
// The same font files are given to both sides: Flutter gets them through a
// FontLoader under the family the painters ask for, the core gets the bytes.
// The differences are printed (run with --reporter=expanded) and held under
// the tolerances below.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_notemus/flutter_notemus.dart' as fn show Duration;
import 'package:notemus_core/notemus_core.dart' as core;

import '../golden/_harness.dart';
import '../golden/corpus.dart';

/// A text family present on the host, as (regular, italic, bold, bold
/// italic) files; the first set whose regular face exists wins. The bundled
/// face comes first when the package ships one.
const _candidateFamilies = <List<String>>[
  [
    '/usr/share/fonts/truetype/liberation/LiberationSerif-Regular.ttf',
    '/usr/share/fonts/truetype/liberation/LiberationSerif-Italic.ttf',
    '/usr/share/fonts/truetype/liberation/LiberationSerif-Bold.ttf',
    '/usr/share/fonts/truetype/liberation/LiberationSerif-BoldItalic.ttf',
  ],
  [
    '/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSerif-Italic.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSerif-Bold.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSerif-BoldItalic.ttf',
  ],
  [
    r'C:\Windows\Fonts\times.ttf',
    r'C:\Windows\Fonts\timesi.ttf',
    r'C:\Windows\Fonts\timesbd.ttf',
    r'C:\Windows\Fonts\timesbi.ttf',
  ],
  [
    '/System/Library/Fonts/Supplemental/Times New Roman.ttf',
    '/System/Library/Fonts/Supplemental/Times New Roman Italic.ttf',
    '/System/Library/Fonts/Supplemental/Times New Roman Bold.ttf',
    '/System/Library/Fonts/Supplemental/Times New Roman Bold Italic.ttf',
  ],
];

/// The family the grid registers the host faces under, on both sides. The
/// corpus test sees the fonts the golden harness registered instead.
const _gridFamily = 'ParitySerif';

/// How the host's engine scales advances: FreeType on Linux.
final _scaling = Platform.isLinux
    ? core.AdvanceScaling.freeType
    : core.AdvanceScaling.exact;

/// Largest allowed difference, in logical pixels, between TextPainter and the
/// pure-Dart layout. On Linux the engine is FreeType + HarfBuzz and the
/// layout is reproduced to float precision; elsewhere the platform's font
/// stack rounds differently and the differences are reported.
final _widthTolerance = Platform.isLinux ? 0.001 : 0.05;
final _verticalTolerance = Platform.isLinux ? 0.001 : 0.05;

class _Stats {
  final String label;
  var count = 0;
  var worst = 0.0;
  var sum = 0.0;
  String? worstCase;
  _Stats(this.label);

  void add(double diff, String what) {
    final d = diff.abs();
    count++;
    sum += d;
    if (d > worst) {
      worst = d;
      worstCase = what;
    }
  }

  @override
  String toString() =>
      '$label: n=$count max=${worst.toStringAsFixed(5)} '
      'mean=${(count == 0 ? 0 : sum / count).toStringAsFixed(6)}'
      '${worstCase == null ? '' : ' worst=$worstCase'}';
}

Note _n(String step, int octave, DurationType type, {String? lyric}) => Note(
  pitch: Pitch(step: step, octave: octave),
  duration: fn.Duration(type),
  syllables: lyric == null ? null : [Syllable(text: lyric)],
);

Score _titledScore() => Score(
  title: 'Sonatina in G — Allegro moderato',
  subtitle: 'für Klavier, Op. 36 Nº 1',
  composer: 'Muzio Clementi (1752–1832)',
  arranger: 'arr. Ação Coração',
  lyricist: 'Words: Œdipe Ñandú',
  copyright: '© 2026 — CC0',
  staffGroups: [
    StaffGroup(
      staves: [
        Staff(
          measures: [
            Measure()
              ..elements.addAll([
                Clef(clefType: ClefType.treble),
                TimeSignature(numerator: 4, denominator: 4),
                _n('C', 5, DurationType.quarter, lyric: 'Kyrie'),
                _n('D', 5, DurationType.quarter, lyric: 'eléison'),
                _n('E', 5, DurationType.quarter, lyric: 'office'),
                _n('F', 5, DurationType.quarter, lyric: 'AVATAR'),
              ]),
            Measure()
              ..elements.addAll([
                _n('G', 5, DurationType.half, lyric: 'Wave'),
                _n('E', 5, DurationType.half, lyric: 'fluffy'),
              ]),
          ],
        ),
      ],
    ),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fonts = core.TextFontCollection();
  final corpusFonts = core.TextFontCollection();
  late core.SfntFont bravura;

  setUpAll(() async {
    await loadNotemusFonts();
    final files = _candidateFamilies.firstWhere(
      (f) => File(f.first).existsSync(),
      orElse: () => const [],
    );
    // The corpus side mirrors, family by family, what the harness gave
    // FontLoader (the engine takes a family's first matching face).
    for (final e in notemusTestFontFiles.entries) {
      for (final path in e.value) {
        corpusFonts.addBytes(e.key, File(path).readAsBytesSync());
      }
    }
    // ignore: avoid_print
    print('harness fonts: $notemusTestFontFiles');
    final loader = FontLoader(_gridFamily);
    for (final path in files) {
      final file = File(path);
      if (!file.existsSync()) continue;
      final bytes = file.readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
      fonts.addBytes(_gridFamily, bytes);
    }
    await loader.load();
    // ignore: avoid_print
    print('grid faces: ${files.where((f) => File(f).existsSync()).join(', ')}');
    bravura = core.SfntFont.parse(
      File('assets/smufl/Bravura.otf').readAsBytesSync(),
    );
    fonts.add('Bravura', bravura);
  });

  /// Every text and glyph command the corpus and two engraved pages record.
  Future<List<core.DlCommand>> recordCorpus() async {
    final exporter = ScoreSvgExporter(metadata: SmuflMetadata());
    final commands = <core.DlCommand>[];
    for (final c in corpus) {
      final list = await exporter.recordStaff(
        c.build(),
        width: c.size.width,
        staffSpace: c.staffSpace,
      );
      commands.addAll(list.commands);
    }
    final pages = ScorePages(score: _titledScore(), metadata: SmuflMetadata());
    for (var i = 0; i < pages.pageCount; i++) {
      commands.addAll((await exporter.recordPage(pages, i)).commands);
    }
    return commands;
  }

  test('corpus strings: widths and character positions', () async {
    if (!textFontAvailable) {
      markTestSkipped('no text face on this host');
      return;
    }
    final commands = await recordCorpus();
    final texts = commands.whereType<core.DlText>().toList();
    expect(texts, isNotEmpty);
    final width = _Stats('text width');
    final charX = _Stats('text charX');
    final seen = <String>{};
    for (final t in texts) {
      final key =
          '${t.text}|${t.fontFamily}|${t.fontSize}|${t.fontWeight}'
          '|${t.italic}|${t.letterSpacing}';
      if (!seen.add(key)) continue;
      final faces = corpusFonts.resolve(
        [t.fontFamily, ...t.fontFallback],
        weight: t.fontWeight,
        italic: t.italic,
      );
      if (faces.isEmpty) continue;
      final shaped = core.TextShaper.shape(
        t.text,
        faces,
        core.TextLayoutStyle(
          fontSize: t.fontSize,
          height: 1.0,
          letterSpacing: t.letterSpacing,
          advanceScaling: _scaling,
        ),
      );
      // The recorder measures a run from its first character's left edge
      // to its last one's right edge, which equals the advance width when
      // there is no letter spacing.
      if (t.letterSpacing == 0) width.add(shaped.width - t.width, key);
      final recorded = t.charX;
      if (recorded != null) {
        final xs = shaped.charX;
        for (var i = 0; i < math.min(xs.length, recorded.length); i++) {
          charX.add((xs[i] - xs.first) - recorded[i], '$key@$i');
        }
      }
    }
    // ignore: avoid_print
    print('$width\n$charX');
    expect(width.count, greaterThan(20));
    expect(width.worst, lessThanOrEqualTo(_widthTolerance));
    expect(charX.worst, lessThanOrEqualTo(_widthTolerance));
  });

  test('corpus glyphs: width, height and baseline', () async {
    final commands = await recordCorpus();
    final measurer = core.SfntGlyphMeasurer(bravura);
    final width = _Stats('glyph width');
    final height = _Stats('glyph height');
    final baseline = _Stats('glyph baseline');
    final seen = <String>{};
    for (final g in commands.whereType<core.DlGlyph>()) {
      if (!g.fontFamily.toLowerCase().endsWith('bravura')) continue;
      final key = '${g.name}|${g.codepoint}|${g.fontSize}';
      if (!seen.add(key)) continue;
      // Exactly the painter PerformanceOptimizer builds for a glyph.
      final tp = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(g.codepoint),
          style: TextStyle(
            fontFamily: 'Bravura',
            package: 'flutter_notemus',
            fontSize: g.fontSize,
            height: 1.0,
            letterSpacing: 0.0,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final m = measurer.measure(
        g.codepoint,
        g.fontSize,
        advanceScaling: _scaling,
      );
      width.add(m.width - tp.width, key);
      height.add(m.height - tp.height, key);
      baseline.add(
        m.alphabeticBaseline -
            tp.computeDistanceToActualBaseline(TextBaseline.alphabetic),
        key,
      );
      tp.dispose();
    }
    // ignore: avoid_print
    print('$width\n$height\n$baseline');
    expect(width.count, greaterThan(50));
    expect(width.worst, lessThanOrEqualTo(_widthTolerance));
    expect(height.worst, lessThanOrEqualTo(_verticalTolerance));
    expect(baseline.worst, lessThanOrEqualTo(_verticalTolerance));
  });

  test('a grid of sizes, heights, weights, slants and spacings', () {
    if (fonts.family(_gridFamily) == null) {
      markTestSkipped('no serif text face on this host');
      return;
    }
    const strings = [
      'Allegro ma non troppo',
      'AVATAR Wave To',
      'office fifty fluffy',
      'Kyrie eléison, ação',
      'rit.  e  dim.',
      '3',
      'Andante (q = 72)',
    ];
    final width = _Stats('grid width');
    final height = _Stats('grid height');
    final baseline = _Stats('grid baseline');
    final measurer = core.SfntTextMeasurer(
      fonts,
      families: const [_gridFamily],
      advanceScaling: _scaling,
    );
    final viaMeasurer = _Stats('SfntTextMeasurer');
    for (final s in strings) {
      for (final size in [7.0, 10.0, 12.0, 13.7, 16.0, 24.0, 36.0]) {
        for (final h in <double?>[null, 1.0, 1.2]) {
          for (final weight in [null, 300, 500, 600, 700, 900]) {
            for (final italic in [false, true]) {
              for (final ls in [0.0, 0.5, 2.0]) {
                final tp = TextPainter(
                  text: TextSpan(
                    text: s,
                    style: TextStyle(
                      fontFamily: _gridFamily,
                      fontSize: size,
                      height: h,
                      fontWeight: weight == null
                          ? null
                          : FontWeight.values[weight ~/ 100 - 1],
                      fontStyle: italic ? FontStyle.italic : FontStyle.normal,
                      letterSpacing: ls,
                    ),
                  ),
                  textDirection: TextDirection.ltr,
                )..layout();
                final key = '$s|$size|h=$h|w=$weight|i=$italic|ls=$ls';
                final shaped = core.TextShaper.shape(
                  s,
                  fonts.resolve(
                    const [_gridFamily],
                    weight: weight ?? 400,
                    italic: italic,
                  ),
                  core.TextLayoutStyle(
                    fontSize: size,
                    height: h,
                    letterSpacing: ls,
                    advanceScaling: _scaling,
                  ),
                );
                width.add(shaped.width - tp.width, key);
                height.add(shaped.height - tp.height, key);
                baseline.add(
                  shaped.alphabeticBaseline -
                      tp.computeDistanceToActualBaseline(
                        TextBaseline.alphabetic,
                      ),
                  key,
                );
                if (h == 1.0) {
                  viaMeasurer.add(
                    measurer.measureWidth(
                          s,
                          fontSize: size,
                          italic: italic,
                          fontWeight: weight,
                          letterSpacing: ls,
                        ) -
                        tp.width,
                    key,
                  );
                }
                tp.dispose();
              }
            }
          }
        }
      }
    }
    // ignore: avoid_print
    print('$width\n$height\n$baseline\n$viaMeasurer');
    expect(width.worst, lessThanOrEqualTo(_widthTolerance));
    expect(viaMeasurer.worst, lessThanOrEqualTo(_widthTolerance));
    expect(height.worst, lessThanOrEqualTo(_verticalTolerance));
    expect(baseline.worst, lessThanOrEqualTo(_verticalTolerance));
  });
}
