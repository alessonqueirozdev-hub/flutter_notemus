// lib/src/rendering/deferred_marks.dart
//
// Marks that float outside the staff (dynamics, hairpins, expression, tempo
// and rehearsal text, lyrics) are not drawn where the renderers meet them.
// While `StaffRenderer.renderStaff` draws everything else, the renderers hand
// each such mark to [DeferredMarks.current] instead; once the staff's ink is
// known, [DeferredMarks.resolveAndPaint] measures every mark, places it with
// `MarkPlacer` (notemus_core) and only then paints it.
//
// The collector is reached through a static, not threaded through the dozen
// renderer constructors that can draw a dynamic or a syllable: painting is
// synchronous and single-threaded, and `renderStaff` installs and removes it
// around its own body (restoring any outer one).

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../export/display_list_canvas.dart';
import '../../core/core.dart' show TextPlacement;
import '../smufl/smufl_metadata_loader.dart';
import '../theme/mark_placement_style.dart';
import 'ink_probe_canvas.dart';
import 'ink_tracking_canvas.dart';

/// Paints a mark on [canvas], moved down by [dy] (up when negative).
typedef MarkPainter = void Function(Canvas canvas, double dy);

/// One postponed mark.
class DeferredMark {
  DeferredMark({
    required this.kind,
    required this.side,
    required this.painter,
    this.scope,
    this.alignable = true,
    this.hairpinStart,
    this.hairpinLength,
  });

  final core.MarkKind kind;
  final core.MarkSide side;

  /// Draws the mark. Not final: [DeferredMarks.add] wraps it in the canvas
  /// transform the renderer reported it under.
  MarkPainter painter;

  /// The display-list element scope the mark is painted in, so a vector
  /// export still knows what it is.
  final ({String kind, Object? source, Map<String, String> data})? scope;

  final bool alignable;

  /// For a hairpin: where it starts and how long it is. [DeferredMarks]
  /// shortens it so it does not run into the dynamics at either end, and the
  /// painter reads the values back.
  double? hairpinStart;
  double? hairpinLength;

  /// Ink box at offset zero (set while resolving).
  core.Rect2D? box;

  /// The boxes the mark's ink really covers at offset zero (set while
  /// resolving a hairpin, whose two lines enclose an empty wedge).
  List<core.Rect2D>? ink;

  /// Offsets chosen by the placer.
  double dy = 0.0;
  double dx = 0.0;
}

/// The collector for one `renderStaff` call.
class DeferredMarks {
  DeferredMarks({
    required this.target,
    required this.metadata,
    required this.staffSpace,
    required this.style,
    this.vocal = false,
  });

  /// The collector the renderers report to, or null when marks are drawn in
  /// place (no staff renderer is collecting).
  static DeferredMarks? current;

  /// The canvas whose marks are collected. A renderer drawing on any other
  /// canvas — the measuring canvas, the final paint — draws for real.
  final InkTrackingCanvas target;

  final SmuflMetadata metadata;
  final double staffSpace;
  final MarkPlacementStyle style;

  /// Whether the staff carries lyrics in this system.
  final bool vocal;

  /// The side a dynamic, a hairpin or a word goes on. On a sung staff it is
  /// above, whatever the source says (Gould: the space below a vocal line
  /// belongs to the words), unless [MarkPlacementStyle.dynamicsAboveVocalStaves]
  /// is off; otherwise the source's own placement, and below by default.
  core.MarkSide sideForDynamic(TextPlacement? placement) {
    if (vocal && style.dynamicsAboveVocalStaves) return core.MarkSide.above;
    return placement == TextPlacement.above
        ? core.MarkSide.above
        : core.MarkSide.below;
  }

  /// The display-list scope for a mark owned by [source]: the standalone
  /// element being rendered when there is one, else a scope of its own.
  ({String kind, Object? source, Map<String, String> data}) scopeFor(
    String kind,
    Object source,
  ) {
    final scope = elementScope;
    if (scope != null && identical(scope.source, source)) return scope;
    return (kind: kind, source: source, data: const <String, String>{});
  }

  final List<DeferredMark> marks = <DeferredMark>[];

  /// Scope for the marks added while a standalone element is being rendered
  /// (set by `StaffRenderer` around the element).
  ({String kind, Object? source, Map<String, String> data})? elementScope;

  /// Vertical offset applied to the lyric lines, for the passes that draw
  /// hyphens and melisma lines after the syllables.
  double lyricDy = 0.0;

  /// Whether a renderer drawing on [canvas] should hand its mark over.
  ///
  /// The staff renderer may wrap [target] in the slurs' `InkProbeCanvas`
  /// before handing it to the renderers; the probe is looked through.
  bool collects(Canvas canvas) {
    var c = canvas;
    while (c is InkProbeCanvas) {
      c = c.delegate;
    }
    return identical(c, target);
  }

  /// Collects [mark]. A renderer that moved the canvas before reporting it
  /// (a `translate` around a group) gets the same move when it is painted.
  void add(DeferredMark mark) {
    final t = target.currentTransform;
    if (t.a == 1 && t.b == 0 && t.c == 0 && t.d == 1 && t.e == 0 && t.f == 0) {
      marks.add(mark);
      return;
    }
    final inner = mark.painter;
    mark.painter = (canvas, dy) {
      canvas.save();
      canvas.transform(
        Float64List.fromList([
          t.a, t.b, 0, 0, //
          t.c, t.d, 0, 0, //
          0, 0, 1, 0, //
          t.e, t.f, 0, 1, //
        ]),
      );
      inner(canvas, dy);
      canvas.restore();
    };
    marks.add(mark);
  }

  /// Measures, places and paints every collected mark on [canvas].
  void resolveAndPaint(
    Canvas canvas, {
    required core.InkProfile profile,
    required core.MarkPlacementMetrics metrics,
    core.InkProfile? strokes,
    core.InkProfile? below,
    core.InkProfile? belowStrokes,
    double belowOffset = 0.0,
    core.InkProfile? above,
    core.InkProfile? aboveStrokes,
    double aboveOffset = 0.0,
    List<({double left, double right})> barlines = const [],
    List<core.Rect2D> lyricLines = const [],
  }) {
    if (marks.isEmpty) return;
    core.Rect2D? measure(DeferredMark m) {
      final probe = InkTrackingCanvas(
        inner: null,
        metadata: metadata,
        resolution: staffSpace / 4,
      );
      m.painter(probe, 0.0);
      if (m.kind == core.MarkKind.hairpin) {
        m.ink = List<core.Rect2D>.of(probe.boxes);
      }
      return probe.bounds;
    }

    // Dynamics first: the hairpins are trimmed against them.
    for (final m in marks) {
      if (m.kind != core.MarkKind.hairpin) m.box = measure(m);
    }
    // A barline crosses the whole height around the staff, so no vertical
    // move gets a mark off it: a dynamic or a word that touches one is moved
    // sideways, to the side of the barline its own centre is on.
    if (barlines.isNotEmpty) {
      final gap = staffSpace * 0.3;
      for (final m in marks) {
        // A chord symbol belongs to its beat: the layout keeps the room it
        // needs before the barline, and moving it would put it over the
        // neighbouring chord instead.
        if (m.kind == core.MarkKind.hairpin ||
            m.kind == core.MarkKind.lyric ||
            m.kind == core.MarkKind.chordSymbol) {
          continue;
        }
        final box = m.box;
        if (box == null) continue;
        var dx = 0.0;
        for (final bar in barlines) {
          final left = box.left + dx, right = box.right + dx;
          if (left >= bar.right + gap || right <= bar.left - gap) continue;
          final centre = (left + right) / 2;
          dx += centre >= (bar.left + bar.right) / 2
              ? bar.right + gap - left
              : bar.left - gap - right;
        }
        if (dx == 0.0) continue;
        m.box = core.Rect2D.fromLTRB(
          box.left + dx,
          box.top,
          box.right + dx,
          box.bottom,
        );
        final inner = m.painter;
        m.painter = (canvas, dy) {
          canvas.save();
          canvas.translate(dx, 0);
          inner(canvas, dy);
          canvas.restore();
        };
      }
    }
    for (final m in marks) {
      if (m.kind == core.MarkKind.hairpin) {
        _trimHairpin(m);
        m.box = measure(m);
      }
    }

    final floating = <core.FloatingMark>[];
    final owners = <core.FloatingMark, DeferredMark>{};
    for (final m in marks) {
      final box = m.box;
      if (box == null) continue;
      final f = core.FloatingMark(
        kind: m.kind,
        side: m.side,
        box: box,
        alignable: m.alignable,
        ink: m.ink,
      );
      floating.add(f);
      owners[f] = m;
    }
    // The hyphens and melisma (extender) lines are drawn after the syllables,
    // on whatever line the syllables were given, so they are placed with them:
    // as part of the lyric line, which therefore has to clear the beams and
    // stems under a melisma too, and whose ink the marks placed after it see.
    // They have no painter here; `StaffRenderer` draws them at [lyricDy].
    if (lyricLines.isNotEmpty) {
      final lyricSide = [
        for (final f in floating)
          if (f.kind == core.MarkKind.lyric) f.side,
      ].firstOrNull;
      if (lyricSide != null) {
        for (final line in lyricLines) {
          floating.add(
            core.FloatingMark(
              kind: core.MarkKind.lyric,
              side: lyricSide,
              box: line,
              extender: true,
            ),
          );
        }
      }
    }
    core.MarkPlacer(metrics).place(
      floating,
      profile,
      strokes: strokes,
      below: below,
      belowStrokes: belowStrokes,
      belowOffset: belowOffset,
      above: above,
      aboveStrokes: aboveStrokes,
      aboveOffset: aboveOffset,
    );
    for (final f in floating) {
      owners[f]
        ?..dy = f.dy
        ..dx = f.dx;
      if (f.kind == core.MarkKind.lyric) lyricDy = f.dy;
    }

    final rec = DisplayListCanvas.of(canvas);
    for (final m in marks) {
      if (m.box == null) continue;
      final scope = m.scope;
      if (scope != null) {
        rec?.beginElement(scope.kind, source: scope.source, data: scope.data);
      }
      try {
        if (m.dx == 0) {
          m.painter(canvas, m.dy);
        } else {
          canvas.save();
          canvas.translate(m.dx, 0);
          m.painter(canvas, m.dy);
          canvas.restore();
        }
      } finally {
        if (scope != null) rec?.endElement();
      }
    }
  }

  /// Keeps a hairpin clear of the dynamics it connects (Gould: the hairpin
  /// starts just after the dynamic that opens it and stops just before the
  /// one that closes it).
  void _trimHairpin(DeferredMark hairpin) {
    final from = hairpin.hairpinStart;
    final length = hairpin.hairpinLength;
    if (from == null || length == null) return;
    var start = from;
    var end = from + length;
    final gap = staffSpace * 0.5;
    final minimum = staffSpace * 1.5;
    for (final m in marks) {
      if (m.kind != core.MarkKind.dynamic || m.side != hairpin.side) continue;
      final box = m.box;
      if (box == null) continue;
      // The dynamic at the hairpin's own note.
      if (box.left <= start + staffSpace * 0.5 && box.right > start) {
        start = math.max(start, box.right + gap);
      }
      // The dynamic it runs into.
      if (box.left > start &&
          box.left < end + staffSpace * 0.5 &&
          box.right > end - staffSpace * 3) {
        end = math.min(end, box.left - gap);
      }
    }
    if (end - start < minimum) {
      // Not enough room between the two dynamics: keep the hairpin legible
      // and let the placer's final pass separate what still touches.
      end = start + minimum;
    }
    hairpin.hairpinStart = start;
    hairpin.hairpinLength = end - start;
  }
}
