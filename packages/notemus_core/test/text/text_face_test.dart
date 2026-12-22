// The core's TextFace over font files, and runs placed on a canvas.
import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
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
  late SfntTextFace face;

  setUpAll(() {
    if (path == null) return;
    face = SfntTextFace(
      TextFontCollection()..addBytes('Body', File(path).readAsBytesSync()),
    );
  });

  const style = TextRunStyle(fontFamily: 'Body', fontSize: 20, height: 1.0);

  test('a run has a box per code unit, left to right', () {
    final run = face.layout('Allegro', style);
    expect(run.charLeft, hasLength(7));
    expect(run.charRight, hasLength(7));
    expect(run.charLeft.first, 0);
    for (var i = 1; i < 7; i++) {
      expect(run.charLeft[i], greaterThan(run.charLeft[i - 1]));
      expect(run.charRight[i - 1], lessThanOrEqualTo(run.charLeft[i] + 1e-9));
    }
    expect(run.charRight.last, closeTo(run.width, 1e-9));
    expect(run.height, 20);
    // The rounding of the line height goes above the baseline.
    final shaped = TextShaper.shape(
      'Allegro',
      face.fonts.resolve(const ['Body']),
      const TextLayoutStyle(fontSize: 20, height: 1.0),
    );
    expect(
      run.baseline,
      closeTo(
        shaped.alphabeticBaseline +
            (shaped.height - (shaped.ascent + shaped.descent)),
        1e-9,
      ),
    );
  }, skip: skip);

  test('a run is recorded at its first box, on its baseline', () {
    final run = face.layout('rit.', style);
    final b = DisplayListBuilder(size: const Size2D(200, 100))
      ..drawTextRun(run, const Offset2D(30, 40));
    final t = b.finish().commands.single as DlText;
    expect(t.text, 'rit.');
    expect(t.fontFamily, 'Body');
    expect(t.origin, Offset2D(30, 40 + run.baseline));
    expect(t.charX, run.charLeft);
    expect(t.width, closeTo(run.width, 1e-9));
    expect(t.box!.top, closeTo(40 + run.baseline - run.ascent, 1e-9));
  }, skip: skip);

  test('a syllable is centred on its note and on the lyric line', () {
    final b = DisplayListBuilder(size: const Size2D(200, 100));
    LyricPainter(face).paint(b, 'Glo', 100, 60, style);
    final t = b.finish().commands.single as DlText;
    final run = face.layout('Glo', style);
    expect(t.origin.dx, closeTo(100 - run.width / 2, 1e-9));
    expect(t.origin.dy, closeTo(60 - run.height / 2 + run.baseline, 1e-9));
    expect(
      LyricPainter.displayText(Syllable(text: 'x', type: SyllableType.hyphen)),
      '-',
    );
  }, skip: skip);

  test('an empty syllable lays out and records nothing', () {
    final run = face.layout('', style);
    expect(run.charLeft, isEmpty);
    expect(run.width, 0);
    final b = DisplayListBuilder(size: const Size2D(200, 100));
    LyricPainter(face).paint(b, '', 100, 60, style);
    expect(b.finish().commands, isEmpty);
  }, skip: skip);

  test('an elided syllable keeps its undertie as a character', () {
    final text = 'nha${Syllable.elisionMark}a';
    final run = face.layout(text, style);
    expect(run.charLeft, hasLength(text.length));
    final b = DisplayListBuilder(size: const Size2D(200, 100));
    LyricPainter(face).paint(b, text, 100, 60, style);
    expect((b.finish().commands.single as DlText).text, text);
  }, skip: skip);

  test('the lyric line clears the lowest notehead, never rising', () {
    double y(List<double> noteYs) => LyricPlacement.firstLineY(
      elements: [
        for (final ny in noteYs)
          (
            element: Note(
              pitch: const Pitch(step: 'C', octave: 4),
              duration: const Duration(DurationType.quarter),
            ),
            system: 0,
            y: ny,
          ),
      ],
      system: 0,
      staffBaselineY: 100,
      staffSpace: 10,
    );
    expect(y(const [90]), 135); // the fixed floor: 100 + 20 + 15
    expect(y(const [140]), 140 + 6 + 10);
    expect(y(const []), 135);
  });
}
