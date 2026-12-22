// Unit tests for the pure-Dart text layout. They use a face installed on the
// host (skipped without one); the comparison with Flutter's own layout is
// test/text/sfnt_text_parity_test.dart in package:flutter_notemus.
import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:notemus_core/src/text/text_shaper.dart'
    show faceVerticalMetrics;
import 'package:test/test.dart';

const _candidates = [
  '/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf',
  '/usr/share/fonts/truetype/liberation/LiberationSerif-Regular.ttf',
  r'C:\Windows\Fonts\times.ttf',
  '/System/Library/Fonts/Supplemental/Times New Roman.ttf',
];

void main() {
  final path = _candidates.cast<String?>().firstWhere(
    (p) => File(p!).existsSync(),
    orElse: () => null,
  );
  final skip = path == null ? 'no text face on this host' : null;
  late SfntFont font;
  late TextFontCollection fonts;

  setUpAll(() {
    if (path == null) return;
    fonts = TextFontCollection()
      ..addBytes('Body', File(path).readAsBytesSync());
    font = fonts.resolve(const ['Body']).single;
  });

  double unitWidth(String s, double size) {
    var w = 0.0;
    for (final r in s.runes) {
      w += font.advanceOf(font.glyphIdFor(r));
    }
    return w * size / font.unitsPerEm;
  }

  test('a run without kerning pairs is the sum of its advances', () {
    final line = TextShaper.shape('nnn', [
      font,
    ], const TextLayoutStyle(fontSize: 20));
    expect(line.width, closeTo(unitWidth('nnn', 20), 1e-9));
    expect(line.charX, hasLength(3));
    expect(line.charX.first, 0);
  }, skip: skip);

  test('letter spacing follows every character, the last one too', () {
    const style = TextLayoutStyle(fontSize: 20);
    final plain = TextShaper.shape('abc', [font], style);
    final spaced = TextShaper.shape('abc', [
      font,
    ], const TextLayoutStyle(fontSize: 20, letterSpacing: 2));
    expect(spaced.width - plain.width, closeTo(6, 1e-9));
    // Each character box starts half the spacing after its pen position.
    expect(spaced.charX.first, closeTo(1, 1e-9));
  }, skip: skip);

  test('a height multiplier sets the line height, gap included', () {
    final line = TextShaper.shape('Ag', [
      font,
    ], const TextLayoutStyle(fontSize: 30, height: 1.5));
    expect(line.ascent + line.descent, closeTo(45, 1e-9));
    expect(line.leading, 0);
    expect(line.height, 45);
    final m = faceVerticalMetrics(font);
    final total = m.ascent + m.descent + m.lineGap;
    expect(
      line.alphabeticBaseline,
      closeTo((m.ascent + m.lineGap / 2) * 45 / total, 1e-9),
    );
  }, skip: skip);

  test('without a multiplier the gap is split around the line', () {
    final line = TextShaper.shape('Ag', [
      font,
    ], const TextLayoutStyle(fontSize: 30));
    final m = faceVerticalMetrics(font);
    final s = 30 / font.unitsPerEm;
    expect(line.ascent, closeTo(m.ascent * s, 1e-9));
    expect(line.leading, closeTo(m.lineGap * s, 1e-9));
    expect(
      line.alphabeticBaseline,
      closeTo((m.ascent + m.lineGap / 2) * s, 1e-9),
    );
  }, skip: skip);

  test('FreeType scaling truncates the size to 1/64 px', () {
    const size = 13.7;
    final exact = TextShaper.shape('nnnnnnnn', [
      font,
    ], const TextLayoutStyle(fontSize: size));
    final ft = TextShaper.shape(
      'nnnnnnnn',
      [font],
      const TextLayoutStyle(
        fontSize: size,
        advanceScaling: AdvanceScaling.freeType,
      ),
    );
    final truncated = (size * 64).truncate() / 64;
    expect(ft.width, closeTo(unitWidth('nnnnnnnn', truncated), 0.01));
    expect(ft.width, lessThanOrEqualTo(exact.width));
  }, skip: skip);

  test('SfntTextMeasurer measures in the first registered family', () {
    final measurer = SfntTextMeasurer(fonts, families: const ['Nope', 'Body']);
    expect(
      measurer.measureWidth('nnn', fontSize: 20),
      closeTo(unitWidth('nnn', 20), 1e-9),
    );
    final none = SfntTextMeasurer(TextFontCollection());
    expect(
      none.measureWidth('nnn', fontSize: 20),
      const ApproximateTextMeasurer().measureWidth('nnn', fontSize: 20),
    );
  }, skip: skip);

  test('letter spacing turns the optional ligatures off', () {
    final tight = TextShaper.shape('fi', [
      font,
    ], const TextLayoutStyle(fontSize: 20));
    if (tight.glyphs.length != 1) {
      markTestSkipped('the host face has no fi ligature');
      return;
    }
    final spaced = TextShaper.shape('fi', [
      font,
    ], const TextLayoutStyle(fontSize: 20, letterSpacing: 1));
    expect(spaced.glyphs, hasLength(2));
  }, skip: skip);
}
