// The Flutter side of an editing session: view state, marks and scrolling.

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Color;
import 'package:notemus_core/notemus_core.dart'
    show
        EditSelection,
        EditSession,
        ElementRef,
        NoteInputState,
        Pitch,
        ScoreChange,
        ScorePoint,
        Score,
        Staff;

import '../../core/core.dart' show MusicalElement;
import 'editor_layout.dart';

/// The preview of the note a click would write, drawn under the pointer in
/// insertion mode.
@immutable
class GhostNote {
  /// Where it would be written.
  final ScorePoint point;

  /// What it would be.
  final Pitch pitch;

  /// Its staff position (0 on the middle line, + up), where it is drawn.
  final int staffPosition;

  const GhostNote({
    required this.point,
    required this.pitch,
    required this.staffPosition,
  });

  @override
  bool operator ==(Object other) =>
      other is GhostNote &&
      other.point == point &&
      other.pitch == pitch &&
      other.staffPosition == staffPosition;

  @override
  int get hashCode => Object.hash(point, pitch, staffPosition);
}

/// A note being dragged to another pitch: the original and where it would go.
@immutable
class PitchDragPreview {
  /// The element being dragged.
  final ElementRef ref;

  /// The pitch it would get.
  final Pitch pitch;

  /// Its staff position.
  final int staffPosition;

  const PitchDragPreview({
    required this.ref,
    required this.pitch,
    required this.staffPosition,
  });
}

/// A time band drawn over the score: a selection being dragged, or a loop.
@immutable
class ScoreBand {
  final ScorePoint start;
  final ScorePoint end;
  const ScoreBand(this.start, this.end);

  @override
  bool operator ==(Object other) =>
      other is ScoreBand && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}

/// Drives an [EditableScore]: owns the [EditSession] and the view state
/// around it.
///
/// - [session] is where every edit goes (commands, undo/redo, selection,
///   note input); this controller notifies its listeners after each change.
/// - [colors] colours individual elements (#23): playback progress, analysis,
///   a teacher's marks. A colour stays on the element object it was given
///   for; an edit that replaces the element drops it.
/// - [loop] is a band drawn across the score, e.g. a playback loop.
/// - [ghost] and [drag] are the previews the widget sets while the pointer
///   moves; [scrollTo] asks the attached widget to bring an element into view.
///
/// Nothing here draws unless an [EditableScore] is built with this
/// controller: the plain `MusicScore` widget is unaffected.
class ScoreEditorController extends ChangeNotifier {
  /// The editing session.
  final EditSession session;

  final bool _ownsSession;
  int _revision = 0;
  final Map<MusicalElement, Color> _colors =
      Map<MusicalElement, Color>.identity();
  ScoreBand? _loop;
  GhostNote? _ghost;
  PitchDragPreview? _drag;
  EditorLayout? _layout;
  Future<void> Function(double y)? _scroller;

  /// A controller over an existing [session].
  ScoreEditorController.fromSession(this.session) : _ownsSession = false {
    session.addListener(_onSessionChange);
  }

  /// A controller over a new session editing [score].
  ScoreEditorController(Score score) : this._owned(EditSession(score));

  /// A controller over a new session editing a score of just [staff].
  ScoreEditorController.forStaff(Staff staff)
    : this._owned(EditSession.forStaff(staff));

  ScoreEditorController._owned(this.session) : _ownsSession = true {
    session.addListener(_onSessionChange);
  }

  void _onSessionChange(ScoreChange change) {
    if (change.changesScore) {
      _revision++;
      _ghost = null;
      _drag = null;
    }
    notifyListeners();
  }

  /// Increases every time the score's content changes; the widget lays the
  /// score out again when it moves.
  int get revision => _revision;

  /// The session's selection.
  EditSelection get selection => session.selection;

  /// The session's input state.
  NoteInputState get input => session.input;

  // ---------------------------------------------------------------------------
  // Colours and highlights
  // ---------------------------------------------------------------------------

  /// The elements coloured with [setColor], by identity.
  Map<MusicalElement, Color> get colors => Map.unmodifiable(_colors);

  /// Colours [element] (a note, chord, rest, …) with [color], or removes its
  /// colour when [color] is null.
  void setColor(MusicalElement element, Color? color) {
    if (color == null) {
      if (_colors.remove(element) == null) return;
    } else {
      if (_colors[element] == color) return;
      _colors[element] = color;
    }
    notifyListeners();
  }

  /// Colours every element of [elements] with [color] (null removes it), with
  /// one notification.
  void highlight(Iterable<MusicalElement> elements, Color? color) {
    var changed = false;
    for (final e in elements) {
      if (color == null) {
        changed |= _colors.remove(e) != null;
      } else if (_colors[e] != color) {
        _colors[e] = color;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// Removes every colour.
  void clearColors() {
    if (_colors.isEmpty) return;
    _colors.clear();
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Bands
  // ---------------------------------------------------------------------------

  /// The loop band, or null.
  ScoreBand? get loop => _loop;

  /// Draws a loop band from [start] to [end].
  void setLoop(ScorePoint start, ScorePoint end) {
    final band = start.isBefore(end)
        ? ScoreBand(start, end)
        : ScoreBand(end, start);
    if (band == _loop) return;
    _loop = band;
    notifyListeners();
  }

  /// Removes the loop band.
  void clearLoop() {
    if (_loop == null) return;
    _loop = null;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Previews
  // ---------------------------------------------------------------------------

  /// The note a click would write, shown under the pointer in insertion
  /// mode.
  GhostNote? get ghost => _ghost;

  set ghost(GhostNote? value) {
    if (value == _ghost) return;
    _ghost = value;
    notifyListeners();
  }

  /// The note being dragged to another pitch, or null.
  PitchDragPreview? get drag => _drag;

  set drag(PitchDragPreview? value) {
    if (value == null && _drag == null) return;
    _drag = value;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // The attached view
  // ---------------------------------------------------------------------------

  /// The geometry of the last layout of the attached [EditableScore], or
  /// null before it is laid out.
  EditorLayout? get layout => _layout;

  /// Called by [EditableScore]; not for application code.
  void attachView(
    EditorLayout? layout,
    Future<void> Function(double y)? scroller,
  ) {
    _layout = layout;
    _scroller = scroller;
  }

  /// Scrolls the attached view to [element]'s system. Returns false when it
  /// is not laid out.
  Future<bool> scrollTo(MusicalElement element) async {
    final layout = _layout;
    final scroller = _scroller;
    if (layout == null || scroller == null) return false;
    final box = layout.boundsOf(element);
    final p = layout.positionedOf(element);
    final y = p == null ? box?.top : layout.topOfMeasure(p.measureIndex);
    if (y == null) return false;
    await scroller(y);
    return true;
  }

  /// Scrolls the attached view to measure [measure].
  Future<bool> scrollToMeasure(int measure) async {
    final layout = _layout;
    final scroller = _scroller;
    if (layout == null || scroller == null) return false;
    final y = layout.topOfMeasure(measure);
    if (y == null) return false;
    await scroller(y);
    return true;
  }

  @override
  void dispose() {
    session.removeListener(_onSessionChange);
    if (_ownsSession) session.dispose();
    super.dispose();
  }
}
