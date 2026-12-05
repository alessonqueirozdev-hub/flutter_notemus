// An editable view of one staff of a score.

import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:notemus_core/notemus_core.dart'
    show
        ElementRef,
        ElementSelection,
        NoteEntryCommands,
        RangeSelection,
        ScorePoint;

import '../../core/core.dart' hide Duration;
import '../interaction/score_taps.dart'
    show measureIndexAtX, noteForHit, systemAtY;
import '../layout/layout_engine.dart';
import '../smufl/smufl_metadata_loader.dart';
import '../theme/music_score_theme.dart';
import '../../flutter_notemus.dart' show MusicScorePainter;
import 'editor_layout.dart';
import 'editor_overlay_painter.dart';
import 'score_editor_controller.dart';

/// Shows one staff of [ScoreEditorController.session]'s score and lets the
/// user edit it with the pointer:
///
/// - in selection mode, a tap selects the element under it (Ctrl/Cmd+tap adds
///   or removes it, Shift+tap extends a range to it); a tap on an empty part
///   of a bar selects the whole bar; a tap off the staff clears the
///   selection;
/// - in insertion mode, a caret marks where the next note goes, a ghost note
///   follows the pointer snapped to the nearest line or space and rhythmic
///   position, and a tap writes that note there.
///
/// Selection, element colours and a loop band are drawn over the score. The
/// score itself is drawn by the same painter as `MusicScore`, so it looks the
/// same; the overlays exist only in this widget.
class EditableScore extends StatefulWidget {
  /// The controller holding the session and the view state.
  final ScoreEditorController controller;

  /// Which staff of the score to show (`Score.allStaves` index).
  final int staffIndex;

  /// The score's colours and type.
  final MusicScoreTheme theme;

  /// The staff space in pixels.
  final double staffSpace;

  /// The overlays' colours.
  final EditorOverlayStyle style;

  /// Padding around the score.
  final EdgeInsets padding;

  const EditableScore({
    super.key,
    required this.controller,
    this.staffIndex = 0,
    this.theme = const MusicScoreTheme(),
    this.staffSpace = 12.0,
    this.style = const EditorOverlayStyle(),
    this.padding = const EdgeInsets.all(8),
  });

  @override
  State<EditableScore> createState() => EditableScoreState();
}

/// The state of an [EditableScore]; public so tests and hosts can reach its
/// layout and scroll position.
class EditableScoreState extends State<EditableScore> {
  late SmuflMetadata _metadata;
  late Future<void> _metadataFuture;
  final ScrollController _vertical = ScrollController();
  final ScrollController _horizontal = ScrollController();

  EditorLayout? _layout;
  int _layoutRevision = -1;
  double _layoutWidth = -1;
  Size _contentSize = Size.zero;

  /// The current layout geometry, or null before the first layout.
  EditorLayout? get layout => _layout;

  /// The vertical scroll controller.
  ScrollController get scrollController => _vertical;

  ScoreEditorController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _metadata = SmuflMetadata();
    _metadataFuture = _metadata.load();
    _controller.addListener(_onControllerChange);
  }

  @override
  void didUpdateWidget(covariant EditableScore oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onControllerChange);
      oldWidget.controller.attachView(null, null);
      widget.controller.addListener(_onControllerChange);
      _layoutRevision = -1;
    }
    if (oldWidget.staffSpace != widget.staffSpace ||
        oldWidget.staffIndex != widget.staffIndex) {
      _layoutRevision = -1;
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChange);
    _controller.attachView(null, null);
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  void _onControllerChange() {
    if (_controller.revision != _layoutRevision) {
      setState(() {});
    }
  }

  Staff get _staff => _controller.session.staves[widget.staffIndex];

  EditorLayout _ensureLayout(double width) {
    final existing = _layout;
    if (existing != null &&
        _layoutRevision == _controller.revision &&
        (_layoutWidth - width).abs() < 0.5) {
      return existing;
    }
    final engine = LayoutEngine(
      _staff,
      availableWidth: width,
      staffSpace: widget.staffSpace,
      metadata: _metadata,
    );
    final result = engine.layoutWithSignature();
    final topInset = engine.contentTopOverflow(result.elements);
    final layout = EditorLayout(
      engine: engine,
      elements: result.elements,
      staffSpace: widget.staffSpace,
      topInset: topInset,
      staffIndex: widget.staffIndex,
    );
    final height =
        math.max(
          engine.calculateTotalHeight(result.elements),
          widget.staffSpace * 12,
        ) +
        topInset;
    _contentSize = Size(width, height);
    _layout = layout;
    _layoutRevision = _controller.revision;
    _layoutWidth = width;
    _controller.attachView(layout, _scrollToY);
    return layout;
  }

  Future<void> _scrollToY(double y) async {
    if (!_vertical.hasClients) return;
    final target = (y - widget.staffSpace * 4 + widget.padding.top).clamp(
      0.0,
      _vertical.position.maxScrollExtent,
    );
    await _vertical.animateTo(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  // ---------------------------------------------------------------------------
  // Pointer
  // ---------------------------------------------------------------------------

  bool get _ctrl =>
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isMetaPressed;

  bool get _shift => HardwareKeyboard.instance.isShiftPressed;

  /// Handles a tap at [local] (content coordinates). Public for tests.
  void handleTap(Offset local, {bool? ctrl, bool? shift}) {
    final layout = _layout;
    if (layout == null) return;
    final session = _controller.session;
    if (session.input.isInserting) {
      final point = layout.pointAt(local, voice: session.input.voice);
      if (point == null) return;
      final ghost = _ghostAt(local, point);
      if (ghost == null) return;
      session.group('Enter ${ghost.pitch.step}${ghost.pitch.octave}', () {
        session.moveCursor(point);
        session.enterPitch(ghost.pitch);
      });
      return;
    }
    final ref = refAt(local);
    final withCtrl = ctrl ?? _ctrl;
    final withShift = shift ?? _shift;
    if (ref != null) {
      if (withCtrl) {
        session.toggleInSelection(ref);
      } else if (withShift &&
          session.selection is! RangeSelection &&
          session.selection is ElementSelection) {
        final from = (session.selection as ElementSelection).primary;
        final a = from.point.isBefore(ref.point) ? from : ref;
        final b = identical(a, from) ? ref : from;
        final end = session.elementAt(b.point, voice: b.voice);
        final endPoint = _endOf(b, end);
        session.selectRange(
          a.point,
          endPoint,
          firstStaff: a.staff,
          lastStaff: a.staff,
        );
      } else {
        session.select(ref);
      }
      return;
    }
    final measure = _measureAt(local);
    if (measure == null) {
      session.clearSelection();
      return;
    }
    final sel = session.selection;
    if (withShift && sel is RangeSelection) {
      final first = math.min(sel.firstMeasure, measure);
      final last = math.max(sel.lastMeasure, measure);
      session.selectMeasures(first, last, firstStaff: widget.staffIndex);
    } else {
      session.selectMeasures(measure, measure, firstStaff: widget.staffIndex);
    }
  }

  ScorePoint _endOf(ElementRef ref, ElementRef? resolved) {
    final session = _controller.session;
    final next = session.nextElement(ref);
    if (next != null && next.measure == ref.measure) return next.point;
    return ScorePoint(ref.staff, ref.measure + 1);
  }

  int? _measureAt(Offset local) {
    final layout = _layout;
    if (layout == null) return null;
    final engineY = local.dy - layout.topInset;
    final system = systemAtY(layout.elements, engineY);
    if (system == null) return null;
    final extent = layout.staffExtent(system);
    if (extent == null ||
        local.dy < extent.top - widget.staffSpace * 2 ||
        local.dy > extent.bottom + widget.staffSpace * 2) {
      return null;
    }
    return measureIndexAtX(
      layout.elements.where((e) => e.system == system),
      local.dx,
      engine: layout.engine,
    );
  }

  /// The element under [local] (content coordinates), as a session
  /// reference, or null.
  ElementRef? refAt(Offset local) {
    final layout = _layout;
    if (layout == null) return null;
    final engineLocal = local - Offset(0, layout.topInset);
    final hit = layout.tester.hitTest(
      engineLocal,
      tolerance: widget.staffSpace * 0.4,
    );
    if (hit == null) return null;
    final element = hit.element;
    if (element is! Note &&
        element is! Rest &&
        element is! Chord &&
        element is! Tuplet) {
      return null;
    }
    final session = _controller.session;
    final note = noteForHit(hit, layout.engine, engineLocal);
    final target = note ?? element;
    final ref = session.refFor(
      target,
      staff: widget.staffIndex,
      measure: hit.measureIndex,
    );
    if (ref != null) {
      // A plain note is selected as itself, not as a chord tone.
      return ref.element is Chord ? ref : ref.copyWith(clearNote: true);
    }
    // A rest inside a tuplet: find it by time.
    final point = layout.pointAt(local, voice: hit.voiceNumber ?? 1);
    return point == null
        ? null
        : session.elementAt(point, voice: hit.voiceNumber ?? 1);
  }

  GhostNote? _ghostAt(Offset local, ScorePoint point) {
    final layout = _layout;
    if (layout == null) return null;
    final system = layout.systemOf(point.measure);
    if (system == null) return null;
    final position = layout.staffPositionAt(local.dy, system).clamp(-14, 14);
    final session = _controller.session;
    final pitch = EditorLayout.pitchFor(
      position,
      session.clefAt(point),
      keyCount: session.keyAt(point.staff, point.measure),
    );
    return GhostNote(point: point, pitch: pitch, staffPosition: position);
  }

  void _onHover(Offset local) {
    final layout = _layout;
    final session = _controller.session;
    if (layout == null || !session.input.isInserting) {
      _controller.ghost = null;
      return;
    }
    final point = layout.pointAt(local, voice: session.input.voice);
    _controller.ghost = point == null ? null : _ghostAt(local, point);
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _metadataFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Text('Failed to load metadata: ${snapshot.error}'),
          );
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            final outer = constraints.hasBoundedWidth
                ? constraints.maxWidth
                : MediaQuery.sizeOf(context).width;
            final width = math.max(
              widget.staffSpace * 20,
              outer - widget.padding.horizontal,
            );
            final layout = _ensureLayout(width);
            final viewport = Size(
              width,
              constraints.hasBoundedHeight
                  ? constraints.maxHeight
                  : _contentSize.height,
            );
            final scoreSize = _contentSize;
            return SingleChildScrollView(
              controller: _vertical,
              padding: widget.padding,
              child: MouseRegion(
                onHover: (e) {
                  if (e.kind == PointerDeviceKind.mouse) {
                    _onHover(e.localPosition);
                  }
                },
                onExit: (_) => _controller.ghost = null,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => handleTap(d.localPosition),
                  child: SizedBox(
                    width: scoreSize.width,
                    height: scoreSize.height,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: MusicScorePainter(
                                positionedElements: layout.elements,
                                metadata: _metadata,
                                theme: widget.theme,
                                staffSpace: widget.staffSpace,
                                layoutEngine: layout.engine,
                                topInset: layout.topInset,
                                viewportSize: viewport,
                                horizontalController: _horizontal,
                                verticalController: _vertical,
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: CustomPaint(
                            painter: ScoreEditorOverlayPainter(
                              layout: layout,
                              controller: _controller,
                              style: widget.style,
                              metadata: _metadata,
                              theme: widget.theme,
                              voice: _controller.input.voice,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
