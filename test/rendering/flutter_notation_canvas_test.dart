// The Flutter adapter of the core NotationCanvas: it draws what direct
// dart:ui calls draw, puts glyphs and text on their baseline origin, and
// keeps a recorder under it informed.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_notemus/src/export/display_list_canvas.dart';
import 'package:flutter_notemus/src/rendering/flutter_notation_canvas.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../golden/_harness.dart';

const _size = Size(120, 80);

Future<Uint8List> _raster(void Function(Canvas canvas) paint) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Offset.zero & _size);
  paint(canvas);
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    _size.width.toInt(),
    _size.height.toInt(),
  );
  final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return bytes!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadNotemusFonts);

  test('notationCanvasOf: the builder of a recorder, else an adapter', () {
    final recorder = DisplayListCanvas(size: _size);
    expect(notationCanvasOf(recorder), same(recorder.builder));
    recorder.finish();
    final screen = Canvas(ui.PictureRecorder());
    expect(notationCanvasOf(screen), isA<FlutterNotationCanvas>());
  });

  test(
    'shapes rasterize exactly as the dart:ui calls they stand for',
    () async {
      const stroke = core.DlPaint(
        color: 0xFF203040,
        stroke: true,
        strokeWidth: 1.5,
        cap: core.DlStrokeCap.round,
      );
      const fill = core.DlPaint(color: 0xCC804020);
      final curve = core.DlPath([
        const core.DlMoveTo(10, 60),
        const core.DlCubicTo(30, 20, 70, 20, 90, 60),
        const core.DlQuadTo(50, 75, 10, 60),
        const core.DlClose(),
      ], evenOdd: true);

      final viaAdapter = await _raster((canvas) {
        final c = FlutterNotationCanvas(canvas)
          ..save()
          ..translate(5, 3)
          ..scale(1.1, 0.9)
          ..clipRect(core.Rect2D.fromLTRB(0, 0, 100, 70))
          ..drawLine(
            const core.Offset2D(0, 5),
            const core.Offset2D(100, 9),
            stroke,
          )
          ..drawRect(core.Rect2D.fromLTRB(4, 12, 30, 20), fill)
          ..drawOval(core.Rect2D.fromLTRB(40, 10, 70, 22), stroke)
          ..drawCircle(const core.Offset2D(90, 16), 6, fill)
          ..drawPath(curve, fill)
          ..restore();
        expect(c.saveCount, 1);
      });

      final direct = await _raster((canvas) {
        canvas
          ..save()
          ..translate(5, 3)
          ..scale(1.1, 0.9)
          ..clipRect(const Rect.fromLTRB(0, 0, 100, 70));
        canvas.drawLine(
          const Offset(0, 5),
          const Offset(100, 9),
          Paint()
            ..color = const Color(0xFF203040)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawRect(
          const Rect.fromLTRB(4, 12, 30, 20),
          Paint()..color = const Color(0xCC804020),
        );
        canvas.drawOval(
          const Rect.fromLTRB(40, 10, 70, 22),
          Paint()
            ..color = const Color(0xFF203040)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(
          const Offset(90, 16),
          6,
          Paint()..color = const Color(0xCC804020),
        );
        canvas.drawPath(
          Path()
            ..fillType = PathFillType.evenOdd
            ..moveTo(10, 60)
            ..cubicTo(30, 20, 70, 20, 90, 60)
            ..quadraticBezierTo(50, 75, 10, 60)
            ..close(),
          Paint()..color = const Color(0xCC804020),
        );
        canvas.restore();
      });

      expect(viaAdapter, direct);
    },
  );

  test('transform and currentTransform round-trip', () {
    final c = FlutterNotationCanvas(Canvas(ui.PictureRecorder()))
      ..translate(3, 4)
      ..transform(const core.Affine2D(2, 0, 0, 3, 1, 1));
    final t = c.currentTransform;
    // The local origin maps to translate(3, 4) of (1, 1).
    expect([t.a, t.b, t.c, t.d, t.e, t.f], [2, 0, 0, 3, 4, 5]);
  });

  test('glyphs and text land on their baseline origin in a recording', () {
    final list = DisplayListCanvas.record(_size, (canvas) {
      FlutterNotationCanvas(canvas)
        ..beginElement('note', id: 'n1')
        ..drawGlyph(
          codepoint: 0xE0A4,
          name: 'noteheadBlack',
          fontFamily: 'packages/flutter_notemus/Bravura',
          fontSize: 32,
          origin: const core.Offset2D(20, 40),
          color: 0xFF000000,
        )
        ..endElement()
        ..drawText(
          text: 'Allegro',
          fontFamily: 'Academico',
          fontSize: 12,
          color: 0xFF000000,
          origin: const core.Offset2D(50, 30),
          width: 0,
        );
    });
    final glyph = list.commands.whereType<core.DlGlyph>().single;
    expect(glyph.name, 'noteheadBlack');
    expect(glyph.origin.dx, closeTo(20, 1e-9));
    expect(glyph.origin.dy, closeTo(40, 1e-9));
    expect(glyph.element, 0);
    expect(list.elements.single.id, 'n1');
    final text = list.commands.whereType<core.DlText>().single;
    expect(text.text, 'Allegro');
    expect(text.origin.dx, closeTo(50, 1e-9));
    expect(text.origin.dy, closeTo(30, 1e-9));
    expect(text.element, -1);
  });

  test('paths drawn during a recording are recorded exactly', () {
    final path = core.DlPath([
      const core.DlMoveTo(0, 0),
      const core.DlCubicTo(1, 2, 3, 4, 5, 6),
    ]);
    final list = DisplayListCanvas.record(_size, (canvas) {
      FlutterNotationCanvas(canvas).drawPath(path, const core.DlPaint());
    });
    final cmd = list.commands.single as core.DlPathCommand;
    expect(cmd.approximated, isFalse);
    expect(cmd.path.segments, hasLength(2));
    expect(cmd.path.segments.last, isA<core.DlCubicTo>());
  });
}
