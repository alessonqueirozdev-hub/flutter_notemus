// Draws the editor's overlays over a laid-out score.

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:notemus_core/notemus_core.dart'
    show
        EditSelection,
        ElementSelection,
        EmptySelection,
        RangeSelection,
        ScorePoint;

import '../../core/core.dart';
import '../layout/layout_engine.dart';
import '../rendering/renderers/base_glyph_renderer.dart';
import '../rendering/staff_coordinate_system.dart';
import '../rendering/staff_renderer.dart';
import '../smufl/smufl_metadata_loader.dart';
import '../theme/music_score_theme.dart';
import 'editor_layout.dart';
import 'score_editor_controller.dart';

/// Colours of the editor's overlays.
@immutable
class EditorOverlayStyle {
  /// Fill behind selected elements.
  final Color selectionColor;

  /// Outline of selected elements.
  final Color selectionBorderColor;

  /// Fill of a range selection.
  final Color rangeColor;

  /// The insertion caret.
  final Color caretColor;

  /// The note a click would write.
  final Color ghostColor;

  /// A loop band.
  final Color loopColor;

  /// The marquee being dragged.
  final Color marqueeColor;

  const EditorOverlayStyle({
    this.selectionColor = const Color(0x332563EB),
    this.selectionBorderColor = const Color(0xCC2563EB),
    this.rangeColor = const Color(0x262563EB),
    this.caretColor = const Color(0xFF7C3AED),
    this.ghostColor = const Color(0x997C3AED),
    this.loopColor = const Color(0x2216A34A),
    this.marqueeColor = const Color(0x332563EB),
  });

  @override
  bool operator ==(Object other) =>
      other is EditorOverlayStyle &&
      other.selectionColor == selectionColor &&
      other.selectionBorderColor == selectionBorderColor &&
      other.rangeColor == rangeColor &&
      other.caretColor == caretColor &&
      other.ghostColor == ghostColor &&
      other.loopColor == loopColor &&
      other.marqueeColor == marqueeColor;

  @override
  int get hashCode => Object.hash(
    selectionColor,
    selectionBorderColor,
    rangeColor,
    caretColor,
    ghostColor,
    loopColor,
    marqueeColor,
  );
}

class _GlyphPen extends BaseGlyphRenderer {
  _GlyphPen({
    required super.coordinates,
    required super.metadata,
    required super.glyphSize,
  });

  void head(Canvas canvas, String glyph, Offset at, Color color) =>
      drawGlyphWithBBox(
        canvas,
        glyphName: glyph,
        position: at,
        color: color,
        options: GlyphDrawOptions.noteheadDefault,
      );
}

/// Paints the editor's overlays: element colours, the loop band, the
/// selection, the insertion caret, the ghost note, a pitch drag and the
/// marquee. Everything is in content coordinates (see [EditorLayout]).
class ScoreEditorOverlayPainter extends CustomPainter {
  final EditorLayout layout;
  final ScoreEditorController controller;
  final EditorOverlayStyle style;
  final SmuflMetadata metadata;
  final MusicScoreTheme theme;

  /// The marquee rectangle being dragged, or null.
  final Rect? marquee;

  /// The voice whose events the caret follows.
  final int voice;

  ScoreEditorOverlayPainter({
    required this.layout,
    required this.controller,
    required this.style,
    required this.metadata,
    required this.theme,
    this.marquee,
    this.voice = 1,
  }) : super(repaint: controller);

  double get _ss => layout.staffSpace;

  @override
  void paint(Canvas canvas, Size size) {
    final loop = controller.loop;
    if (loop != null) {
      final paint = Paint()..color = style.loopColor;
      for (final r in layout.bandsFor(loop.start, loop.end, margin: 2.5)) {
        canvas.drawRect(r, paint);
      }
    }
    _paintColors(canvas, size);
    _paintSelection(canvas, controller.selection);
    if (controller.input.isInserting) _paintCaret(canvas);
    final ghost = controller.ghost;
    if (ghost != null && controller.input.isInserting) {
      final x = layout.xFor(ghost.point, voice: voice);
      final system = layout.systemOf(ghost.point.measure);
      if (x != null && system != null) {
        _paintHead(
          canvas,
          x,
          system,
          ghost.staffPosition,
          controller.input.duration.type.glyphName,
          style.ghostColor,
        );
      }
    }
    final drag = controller.drag;
    if (drag != null) {
      final p = layout.positionedOf(drag.ref.element);
      final note = drag.ref.targetNote;
      final x = note == null
          ? p?.position.dx
          : layout.engine.noteXPositions[note];
      if (x != null && p != null) {
        _paintHead(
          canvas,
          x,
          p.system,
          drag.staffPosition,
          (note?.duration ?? const MusicDuration(DurationType.quarter))
              .type
              .glyphName,
          style.ghostColor,
        );
      }
    }
    final m = marquee;
    if (m != null) {
      canvas.drawRect(m, Paint()..color = style.marqueeColor);
      canvas.drawRect(
        m,
        Paint()
          ..color = style.selectionBorderColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
  }

  /// Re-draws the coloured elements in their colour, clipped to their boxes.
  ///
  /// The score painter draws every glyph in the theme's colours; drawing the
  /// same systems again in another colour, clipped to an element's box, puts
  /// that colour exactly over its glyphs without changing the score painter
  /// (whose output stays byte-identical when nothing is coloured). Staff
  /// lines are drawn transparent, so they keep the theme's colour.
  void _paintColors(Canvas canvas, Size size) {
    final colors = controller.colors;
    if (colors.isEmpty || metadata.isNotLoaded) return;
    final byColor = <Color, List<MusicalElement>>{};
    colors.forEach((e, c) => (byColor[c] ??= []).add(e));
    final bySystem = <int, List<PositionedElement>>{};
    for (final p in layout.elements) {
      (bySystem[p.system] ??= []).add(p);
    }
    byColor.forEach((color, elements) {
      final clip = Path();
      final systems = <int>{};
      for (final e in elements) {
        final box = layout.boundsOf(e);
        final p = layout.positionedOf(e);
        if (box == null || p == null) continue;
        clip.addRect(box);
        systems.add(p.system);
      }
      if (systems.isEmpty) return;
      final tinted = theme.copyWith(
        staffLineColor: const Color(0x00000000),
        noteheadColor: color,
        stemColor: color,
        restColor: color,
        articulationColor: color,
        ornamentColor: color,
        accidentalColor: color,
        beamColor: color,
        tieColor: color,
        slurColor: color,
        dynamicColor: color,
        clefColor: color,
        barlineColor: const Color(0x00000000),
        timeSignatureColor: color,
        keySignatureColor: color,
        tupletColor: color,
        textColor: color,
      );
      canvas.save();
      canvas.clipPath(clip);
      canvas.translate(0, layout.topInset);
      for (final system in systems) {
        final list = bySystem[system];
        if (list == null) continue;
        final systemY = system * _ss * 10 + _ss * 5.0;
        StaffRenderer(
          coordinates: StaffCoordinateSystem(
            staffSpace: _ss,
            staffBaseline: Offset(0, systemY),
          ),
          metadata: metadata,
          theme: tinted,
        ).renderStaff(canvas, list, size, layoutEngine: layout.engine);
      }
      canvas.restore();
    });
  }

  void _paintSelection(Canvas canvas, EditSelection selection) {
    switch (selection) {
      case EmptySelection():
        return;
      case RangeSelection():
        if (!selection.coversStaff(layout.staffIndex)) return;
        final fill = Paint()..color = style.rangeColor;
        final border = Paint()
          ..color = style.selectionBorderColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2;
        for (final r in layout.bandsFor(selection.start, selection.end)) {
          final rr = RRect.fromRectAndRadius(r, Radius.circular(_ss * 0.3));
          canvas.drawRRect(rr, fill);
          canvas.drawRRect(rr, border);
        }
      case ElementSelection(:final elements):
        final fill = Paint()..color = style.selectionColor;
        final border = Paint()
          ..color = style.selectionBorderColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2;
        for (final ref in elements) {
          if (ref.staff != layout.staffIndex) continue;
          final box = layout.boundsOf(ref.element, note: ref.note);
          if (box == null) continue;
          final rr = RRect.fromRectAndRadius(box, Radius.circular(_ss * 0.25));
          canvas.drawRRect(rr, fill);
          canvas.drawRRect(rr, border);
        }
    }
  }

  void _paintCaret(Canvas canvas) {
    final cursor = controller.input.cursor;
    if (cursor.staff != layout.staffIndex) return;
    var system = layout.systemOf(cursor.measure);
    if (system == null && cursor.measure > 0) {
      // Past the last bar: stand after the last barline.
      system = layout.systemOf(cursor.measure - 1);
    }
    final x = layout.xFor(cursor, voice: voice);
    if (system == null || x == null) return;
    final extent = layout.staffExtent(system);
    if (extent == null) return;
    final caretX = x - _ss * 0.35;
    final paint = Paint()
      ..color = style.caretColor
      ..strokeWidth = _ss * 0.18
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(caretX, extent.top - _ss),
      Offset(caretX, extent.bottom + _ss),
      paint,
    );
    final tri = Path()
      ..moveTo(caretX - _ss * 0.45, extent.top - _ss * 1.6)
      ..lineTo(caretX + _ss * 0.45, extent.top - _ss * 1.6)
      ..lineTo(caretX, extent.top - _ss * 1.0)
      ..close();
    canvas.drawPath(tri, Paint()..color = style.caretColor);
  }

  void _paintHead(
    Canvas canvas,
    double x,
    int system,
    int staffPosition,
    String glyph,
    Color color,
  ) {
    final y = layout.yForStaffPosition(staffPosition, system);
    final line = Paint()
      ..color = color
      ..strokeWidth = _ss * 0.16;
    // Ledger lines past the staff.
    for (var p = 6; p <= staffPosition; p += 2) {
      final ly = layout.yForStaffPosition(p, system);
      canvas.drawLine(
        Offset(x - _ss * 0.4, ly),
        Offset(x + _ss * 1.6, ly),
        line,
      );
    }
    for (var p = -6; p >= staffPosition; p -= 2) {
      final ly = layout.yForStaffPosition(p, system);
      canvas.drawLine(
        Offset(x - _ss * 0.4, ly),
        Offset(x + _ss * 1.6, ly),
        line,
      );
    }
    if (metadata.isNotLoaded) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(x + _ss * 0.6, y),
          width: _ss * 1.2,
          height: _ss * 0.9,
        ),
        Paint()..color = color,
      );
      return;
    }
    _GlyphPen(
      coordinates: StaffCoordinateSystem(
        staffSpace: _ss,
        staffBaseline: Offset(0, layout.middleLineY(system) ?? y),
      ),
      metadata: metadata,
      glyphSize: _ss * 4.0,
    ).head(canvas, glyph, Offset(x, y), color);
  }

  @override
  bool shouldRepaint(covariant ScoreEditorOverlayPainter old) =>
      !identical(old.layout, layout) ||
      old.style != style ||
      old.marquee != marquee ||
      old.voice != voice ||
      !identical(old.controller, controller) ||
      old.theme != theme;
}

/// Points used by the overlay, exposed for tests.
@visibleForTesting
double? caretXFor(EditorLayout layout, ScorePoint point, {int voice = 1}) {
  final x = layout.xFor(point, voice: voice);
  return x == null ? null : x - layout.staffSpace * 0.35;
}
