// The two TextFaces: the Flutter engine's places a run exactly where a
// recorded TextPainter puts it, and the pure-Dart one matches it.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_notemus/flutter_notemus.dart';
import 'package:flutter_notemus/src/rendering/flutter_notation_canvas.dart';
import 'package:flutter_notemus/src/rendering/flutter_text_face.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../golden/_harness.dart';

const _strings = [
  'Allegro',
  'rit. e dim.',
  'Kyrie eléison, ação',
  'AVATAR fi ffl',
  '3',
  'nha\u203Fa',
];

List<TextStyle> _styles() => [
  for (final size in [9.0, 12.0, 13.7, 20.0])
    for (final italic in [false, true])
      for (final weight in [FontWeight.w400, FontWeight.w700])
        for (final ls in [0.0, 1.5])
          TextStyle(
            fontSize: size,
            fontStyle: italic ? FontStyle.italic : FontStyle.normal,
            fontWeight: weight,
            letterSpacing: ls,
            height: 1.0,
            color: const Color(0xD8102030),
          ).withMusicTextFallback(),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadNotemusFonts);

  test('a run the engine laid out is recorded as its TextPainter is', () {
    const offset = Offset(31.25, 47.5);
    var compared = 0;
    for (final style in _styles()) {
      for (final s in _strings) {
        final painter = TextPainter(
          text: TextSpan(text: s, style: style),
          textDirection: TextDirection.ltr,
        )..layout();
        final viaRecorder = DisplayListCanvas.record(
          const Size(400, 200),
          (canvas) => paintTextPainter(canvas, painter, offset),
        ).commands.whereType<core.DlText>().single;
        final run = FlutterTextFace.runOf(painter, textRunStyleOf(style));
        final builder = core.DisplayListBuilder(
          size: const core.Size2D(400, 200),
        )..drawTextRun(run, core.Offset2D(offset.dx, offset.dy));
        final viaRun = builder.finish().commands.single as core.DlText;
        expect(viaRun.text, viaRecorder.text);
        expect(viaRun.fontFamily, viaRecorder.fontFamily);
        expect(viaRun.fontFallback, viaRecorder.fontFallback);
        expect(viaRun.fontSize, viaRecorder.fontSize);
        expect(viaRun.fontWeight, viaRecorder.fontWeight);
        expect(viaRun.italic, viaRecorder.italic);
        expect(viaRun.letterSpacing, viaRecorder.letterSpacing);
        expect(viaRun.color, viaRecorder.color);
        expect(viaRun.origin, viaRecorder.origin, reason: '"$s" $style');
        expect(viaRun.charX, viaRecorder.charX);
        expect(viaRun.width, viaRecorder.width);
        expect(viaRun.box, viaRecorder.box);
        painter.dispose();
        compared++;
      }
    }
    expect(compared, _styles().length * _strings.length);
  });

  test('on screen a run is the TextPainter, painted where it was', () async {
    Future<List<int>> raster(void Function(Canvas) paint) async {
      final recorder = ui.PictureRecorder();
      paint(Canvas(recorder));
      final image = await recorder.endRecording().toImage(300, 80);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return bytes!.buffer.asUint8List();
    }

    final style = _styles()[3];
    final direct = await raster((canvas) {
      final p = TextPainter(
        text: TextSpan(text: 'Kyrie eléison', style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      p.paint(canvas, const Offset(12.5, 20));
    });
    final viaRun = await raster((canvas) {
      final run = FlutterTextFace.instance.layout(
        'Kyrie eléison',
        textRunStyleOf(style),
      );
      FlutterNotationCanvas(
        canvas,
      ).drawTextRun(run, const core.Offset2D(12.5, 20));
    });
    expect(viaRun, direct);
  });

  test('the pure-Dart face matches the engine on the harness fonts', () {
    final fonts = core.TextFontCollection();
    for (final e in notemusTestFontFiles.entries) {
      for (final path in e.value) {
        fonts.addBytes(e.key, File(path).readAsBytesSync());
      }
    }
    final pure = core.SfntTextFace(
      fonts,
      advanceScaling: Platform.isLinux
          ? core.AdvanceScaling.freeType
          : core.AdvanceScaling.exact,
    );
    final tolerance = Platform.isLinux ? 0.001 : 0.05;
    var worst = 0.0;
    var worstAt = '';
    for (final style in _styles()) {
      for (final s in _strings) {
        final runStyle = textRunStyleOf(style);
        final engine = FlutterTextFace.instance.layout(s, runStyle);
        final dart = pure.layout(s, runStyle);
        for (var i = 0; i < s.length; i++) {
          final d = (engine.charLeft[i] - dart.charLeft[i]).abs();
          if (d > worst) {
            worst = d;
            worstAt =
                '"$s"@$i ${runStyle.fontSize} w${runStyle.fontWeight} '
                'i${runStyle.italic} ls${runStyle.letterSpacing}';
          }
        }
        expect(
          (engine.width - dart.width).abs(),
          lessThan(tolerance),
          reason: '"$s" ${runStyle.fontSize}',
        );
        final key =
            '"$s" ${runStyle.fontSize} w${runStyle.fontWeight} '
            'i${runStyle.italic} ls${runStyle.letterSpacing}';
        expect(
          (engine.baseline - dart.baseline).abs(),
          lessThan(tolerance),
          reason: 'baseline $key: ${engine.baseline} vs ${dart.baseline}',
        );
        expect(engine.height, dart.height, reason: 'height $key');
      }
    }
    // ignore: avoid_print
    print('pure vs engine charLeft: worst $worst px at $worstAt');
    expect(worst, lessThan(tolerance));
  });
}
