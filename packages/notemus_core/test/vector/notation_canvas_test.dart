import 'dart:math' as math;

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

const _stroke = DlPaint(stroke: true, strokeWidth: 1);

void main() {
  DisplayListBuilder builder() =>
      DisplayListBuilder(size: const Size2D(200, 100));

  test('commands carry the transform current when they were drawn', () {
    final b = builder()
      ..drawLine(const Offset2D(0, 0), const Offset2D(10, 0), _stroke)
      ..save()
      ..translate(5, 7)
      ..scale(2)
      ..drawRect(Rect2D.fromLTRB(0, 0, 1, 1), const DlPaint())
      ..restore()
      ..drawCircle(const Offset2D(3, 4), 2, const DlPaint());
    final list = b.finish();
    expect(list.commands, hasLength(3));
    expect(list.commands[0].transform, Affine2D.identity);
    final t = list.commands[1].transform;
    expect([t.a, t.b, t.c, t.d, t.e, t.f], [2, 0, 0, 2, 5, 7]);
    expect(list.commands[2].transform, Affine2D.identity);
    final oval = list.commands[2] as DlOval;
    expect(oval.rect, Rect2D.fromLTRB(1, 2, 5, 6));
  });

  test('saveCount and restoreToCount never pop the initial state', () {
    final b = builder();
    expect(b.saveCount, 1);
    b
      ..save()
      ..save()
      ..translate(1, 1);
    expect(b.saveCount, 3);
    b.restoreToCount(0);
    expect(b.saveCount, 1);
    expect(b.currentTransform, Affine2D.identity);
    b.restore();
    expect(b.saveCount, 1);
  });

  test('rotate and transform compose like a canvas', () {
    final b = builder()
      ..translate(10, 0)
      ..rotate(math.pi / 2)
      ..transform(const Affine2D.translation(0, 3));
    // A point at the local origin lands at (10 - 3, 0).
    final p = b.currentTransform.apply(const Offset2D(0, 0));
    expect(p.dx, closeTo(7, 1e-12));
    expect(p.dy, closeTo(0, 1e-12));
  });

  test('clips nest, are stored in surface units and restore with save', () {
    final b = builder()
      ..save()
      ..translate(10, 10)
      ..clipRect(Rect2D.fromLTRB(0, 0, 50, 20))
      ..drawLine(const Offset2D(0, 0), const Offset2D(1, 1), _stroke)
      ..clipRect(Rect2D.fromLTRB(5, 5, 100, 100))
      ..drawLine(const Offset2D(0, 0), const Offset2D(1, 1), _stroke);
    expect(b.destinationClipBounds, Rect2D.fromLTRB(15, 15, 60, 30));
    b
      ..restore()
      ..drawLine(const Offset2D(0, 0), const Offset2D(1, 1), _stroke);
    final list = b.finish();
    expect(list.clips, hasLength(2));
    expect(list.clips[0].rect, Rect2D.fromLTRB(10, 10, 60, 30));
    expect(list.clips[1].parent, 0);
    expect([for (final c in list.commands) c.clip], [0, 1, -1]);
    expect(b.destinationClipBounds, Rect2D.fromLTRB(0, 0, 200, 100));
  });

  test('element scopes nest and take ids from their source', () {
    final source = Object();
    final b =
        DisplayListBuilder(
            size: const Size2D(10, 10),
            idOf: (s) => identical(s, source) ? 'n1' : null,
          )
          ..beginElement('measure')
          ..beginElement('note', source: source, data: const {'pitch': 'C4'})
          ..drawRect(Rect2D.fromLTRB(0, 0, 1, 1), const DlPaint())
          ..endElement()
          ..beginElement('note', source: source)
          ..endElement()
          ..beginElement('note')
          ..endElement()
          ..endElement();
    final list = b.finish();
    expect(
      [for (final e in list.elements) e.id],
      ['measure-1', 'n1', 'n1', 'note-1'],
    );
    expect(list.elements[1].parent, 0);
    expect(list.elements[1].data, {'pitch': 'C4'});
    expect(list.commands.single.element, 1);
    expect(list.warnings, isEmpty);
  });

  test('unbalanced scopes are reported, not thrown', () {
    final b = builder()
      ..endElement()
      ..beginElement('note');
    expect(b.finish().warnings, hasLength(2));
  });

  test('text boxes are stored in surface units', () {
    final b = builder()
      ..translate(10, 20)
      ..drawText(
        text: 'Allegro',
        fontFamily: 'Edwin',
        fontSize: 12,
        color: 0xFF000000,
        origin: const Offset2D(0, 0),
        width: 40,
        box: Rect2D.fromLTRB(0, -10, 40, 3),
      );
    final t = b.finish().commands.single as DlText;
    expect(t.box, Rect2D.fromLTRB(10, 10, 50, 23));
    expect(t.origin, const Offset2D(0, 0));
  });

  test('a path is recorded as given, and drawPath marks it exact', () {
    final path = DlPath.rect(Rect2D.fromLTRB(0, 0, 4, 4));
    final b = builder()
      ..drawPath(path, const DlPaint())
      ..addPath(path, const DlPaint(), approximated: true);
    final list = b.finish();
    final exact = list.commands[0] as DlPathCommand;
    final sampled = list.commands[1] as DlPathCommand;
    expect(exact.path.segments, path.segments);
    expect(exact.approximated, isFalse);
    expect(sampled.approximated, isTrue);
  });

  test('NotationCanvas is the surface painters draw on', () {
    void paint(NotationCanvas canvas) {
      canvas
        ..save()
        ..translate(1, 2)
        ..drawLine(const Offset2D(0, 0), const Offset2D(1, 0), _stroke)
        ..restore();
    }

    final b = builder();
    paint(b);
    expect(b.finish().commands, hasLength(1));
  });
}
