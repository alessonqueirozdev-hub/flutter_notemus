// An editable view of one staff of a score.

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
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

import 'editor_shortcuts.dart';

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
/// Dragging a note up or down moves it to another line or space, with a
/// preview while dragging; dragging from an empty place draws a marquee that
/// selects the range it covers. With [keyboard], the widget handles the
/// editor's shortcuts when focused ([ScoreEditorShortcuts]).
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

  /// Whether the widget takes keyboard focus and handles the editor's
  /// shortcuts (see [ScoreEditorShortcuts]).
  final bool keyboard;

  /// Whether the widget asks for focus when first built.
  final bool autofocus;

  /// The focus node, or null to make one.
  final FocusNode? focusNode;

  const EditableScore({
    super.key,
    required this.controller,
    this.staffIndex = 0,
    this.theme = const MusicScoreTheme(),
    this.staffSpace = 12.0,
    this.style = const EditorOverlayStyle(),
    this.padding = const EdgeInsets.all(8),
    this.keyboard = true,
    this.autofocus = false,
    this.focusNode,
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
  late ScoreEditorShortcuts _shortcuts = ScoreEditorShortcuts(_controller);
  FocusNode? _ownFocus;

  // Pan state.
  _Pan _pan = _Pan.none;
  Offset? _panStart;
  Rect? _marquee;
  ElementRef? _dragRef;
  GhostNote? _dragTarget;

  /// The keyboard handler.
  ScoreEditorShortcuts get shortcuts => _shortcuts;

  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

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
      _shortcuts = ScoreEditorShortcuts(widget.controller);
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
    _ownFocus?.dispose();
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

  /// Starts a drag at [local]: on a note in selection mode it drags the
  /// note's pitch, elsewhere it draws a marquee. Public for tests.
  void handlePanStart(Offset local) {
    final layout = _layout;
    _pan = _Pan.none;
    if (layout == null || _controller.session.input.isInserting) return;
    final ref = refAt(local);
    final note =
        ref?.targetNote ??
        (ref?.element is Chord
            ? (ref!.element as Chord).notes.reduce(
                (a, b) =>
                    (a.pitch.octave * 7 + a.pitch.step.codeUnitAt(0)) >=
                        (b.pitch.octave * 7 + b.pitch.step.codeUnitAt(0))
                    ? a
                    : b,
              )
            : null);
    if (ref != null && note != null && !ref.isGrace) {
      _pan = _Pan.pitch;
      _dragRef = ref.element is Chord ? ref.copyWith(note: note) : ref;
      _dragTarget = null;
      _controller.session.select(_dragRef!);
      return;
    }
    _pan = _Pan.marquee;
    _panStart = local;
    setState(() => _marquee = Rect.fromPoints(local, local));
  }

  /// Continues a drag at [local]. Public for tests.
  void handlePanUpdate(Offset local) {
    final layout = _layout;
    if (layout == null) return;
    switch (_pan) {
      case _Pan.none:
        return;
      case _Pan.pitch:
        final ref = _dragRef!;
        final p = layout.positionedOf(ref.element);
        if (p == null) return;
        final position = layout
            .staffPositionAt(local.dy, p.system)
            .clamp(-14, 14);
        final session = _controller.session;
        final pitch = EditorLayout.pitchFor(
          position,
          session.clefAt(ref.point),
          keyCount: session.keyAt(ref.staff, ref.measure),
        );
        _dragTarget = GhostNote(
          point: ref.point,
          pitch: pitch,
          staffPosition: position,
        );
        _controller.drag = PitchDragPreview(
          ref: ref,
          pitch: pitch,
          staffPosition: position,
        );
      case _Pan.marquee:
        setState(() => _marquee = Rect.fromPoints(_panStart!, local));
    }
  }

  /// Ends a drag. Public for tests.
  void handlePanEnd() {
    final layout = _layout;
    final session = _controller.session;
    switch (_pan) {
      case _Pan.none:
        break;
      case _Pan.pitch:
        final target = _dragTarget;
        final ref = _dragRef;
        _controller.drag = null;
        if (target != null &&
            ref != null &&
            target.pitch != ref.targetNote?.pitch) {
          session.setPitch(ref, target.pitch);
        }
      case _Pan.marquee:
        final rect = _marquee;
        setState(() => _marquee = null);
        if (rect == null || layout == null) break;
        _selectInRect(rect, layout);
    }
    _pan = _Pan.none;
    _dragRef = null;
    _dragTarget = null;
  }

  void _selectInRect(Rect rect, EditorLayout layout) {
    final session = _controller.session;
    final hits = layout.tester.elementsInRect(
      rect.shift(Offset(0, -layout.topInset)),
    );
    final refs = <ElementRef>[];
    for (final h in hits) {
      final e = h.element;
      if (e is! Note && e is! Rest && e is! Chord && e is! Tuplet) continue;
      final ref = e is Tuplet
          ? null
          : session.refFor(
              e,
              staff: widget.staffIndex,
              measure: h.measureIndex,
            );
      if (ref != null) {
        refs.add(ref);
      } else if (e is Tuplet) {
        for (final c in e.elements) {
          final r = session.refFor(
            c,
            staff: widget.staffIndex,
            measure: h.measureIndex,
          );
          if (r != null) refs.add(r);
        }
      }
    }
    if (refs.isEmpty) {
      session.clearSelection();
      return;
    }
    refs.sort((a, b) => a.point.compareTo(b.point));
    final last = refs.last;
    session.selectRange(
      refs.first.point,
      _endOf(last, null),
      firstStaff: widget.staffIndex,
      lastStaff: widget.staffIndex,
    );
  }

  // A mouse press may become a tap, a pitch drag or a marquee. The drag
  // recognizer claims a mouse pointer at once, so the page around the editor
  // does not scroll under a marquee; it then turns into a tap if the pointer
  // barely moves. Touch keeps the usual arena, so a finger still scrolls the
  // page, and a touch tap goes to the tap recognizer.
  Offset? _downAt;
  bool _dragging = false;
  final GlobalKey _contentKey = GlobalKey();

  /// [global] in content coordinates, or null before the first layout.
  Offset? _toContent(Offset global) {
    final box = _contentKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached) return null;
    return box.globalToLocal(global);
  }

  Map<Type, GestureRecognizerFactory> _gestures() => {
    TapGestureRecognizer:
        GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
          () => TapGestureRecognizer(),
          (t) {
            t
              ..onTapDown = (_) {
                if (widget.keyboard) _focus.requestFocus();
              }
              ..onTapUp = (d) {
                final p = _toContent(d.globalPosition);
                if (p != null) handleTap(p);
              };
          },
        ),
    _EditorDragRecognizer:
        GestureRecognizerFactoryWithHandlers<_EditorDragRecognizer>(
          () => _EditorDragRecognizer(),
          (r) {
            r
              ..dragStartBehavior = DragStartBehavior.down
              ..onStart = (d) {
                if (widget.keyboard) _focus.requestFocus();
                _downAt = d.localPosition;
                _dragging = false;
              }
              ..onUpdate = (d) {
                final down = _downAt;
                if (down == null) return;
                if (!_dragging) {
                  if ((d.localPosition - down).distance < 4) return;
                  _dragging = true;
                  handlePanStart(down);
                }
                handlePanUpdate(d.localPosition);
              }
              ..onEnd = (_) {
                final down = _downAt;
                _downAt = null;
                if (_dragging) {
                  _dragging = false;
                  handlePanEnd();
                } else if (down != null) {
                  handleTap(down);
                }
              }
              ..onCancel = () {
                _downAt = null;
                if (_dragging) handlePanEnd();
                _dragging = false;
              };
          },
        ),
  };

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!widget.keyboard) return KeyEventResult.ignored;
    return _shortcuts.handle(event);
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
            return Focus(
              focusNode: _focus,
              autofocus: widget.autofocus,
              canRequestFocus: widget.keyboard,
              onKeyEvent: _onKey,
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (_) {
                  if (widget.keyboard) _focus.requestFocus();
                },
                child: RawGestureDetector(
                  behavior: HitTestBehavior.opaque,
                  gestures: _gestures(),
                  child: SingleChildScrollView(
                    controller: _vertical,
                    padding: widget.padding,
                    child: MouseRegion(
                      onHover: (e) {
                        if (e.kind == PointerDeviceKind.mouse) {
                          _onHover(e.localPosition);
                        }
                      },
                      onExit: (_) => _controller.ghost = null,
                      child: SizedBox(
                        key: _contentKey,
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
                                  marquee: _marquee,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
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

enum _Pan { none, pitch, marquee }

/// A pan recognizer that wins at once for a mouse or stylus, so a drag on the
/// score draws a marquee or moves a note instead of scrolling what is around
/// it.
class _EditorDragRecognizer extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    if (event.kind == PointerDeviceKind.mouse ||
        event.kind == PointerDeviceKind.stylus) {
      resolve(GestureDisposition.accepted);
    }
  }
}
