// An editing session over a Score: commands, undo/redo, selection and input.

import 'dart:async';

import '../../core/barline.dart';
import '../../core/chord.dart';
import '../../core/clef.dart';
import '../../core/duration.dart';
import '../../core/dynamic.dart';
import '../../core/key_signature.dart';
import '../../core/measure.dart';
import '../../core/musical_element.dart';
import '../../core/note.dart';
import '../../core/ornament.dart';
import '../../core/pitch.dart';
import '../../core/rest.dart';
import '../../core/score.dart';
import '../../core/space.dart';
import '../../core/staff.dart';
import '../../core/text.dart';
import '../../core/time_signature.dart';
import '../../core/tuplet.dart';
import '../../core/voice.dart';
import 'durations.dart';
import 'element_copy.dart';
import 'measure_tools.dart';
import 'note_input.dart';
import 'pitch_math.dart';
import 'rebar.dart';
import 'score_time.dart';
import 'selection.dart';
import 'staff_voices.dart';
import 'voice_content.dart';

part 'edit_context.dart';
part 'commands_entry.dart';
part 'commands_marks.dart';
part 'commands_structure.dart';
part 'commands_meter.dart';
part 'clipboard.dart';

/// What kind of event a [ScoreChange] reports.
enum ScoreChangeKind {
  /// A command changed the score.
  edit,

  /// [EditSession.undo] restored an earlier state.
  undo,

  /// [EditSession.redo] re-applied an undone change.
  redo,

  /// Only the selection or the input state changed; the score did not.
  state,
}

/// A measure of a staff, by index.
class MeasureLocation {
  final int staff;
  final int measure;
  const MeasureLocation(this.staff, this.measure);

  @override
  bool operator ==(Object other) =>
      other is MeasureLocation &&
      other.staff == staff &&
      other.measure == measure;

  @override
  int get hashCode => Object.hash(staff, measure);

  @override
  String toString() => 'MeasureLocation(staff $staff, bar $measure)';
}

/// What changed, sent to [EditSession] listeners after every command, undo,
/// redo and selection or input change.
class ScoreChange {
  /// What happened.
  final ScoreChangeKind kind;

  /// The label of the command (the undo step's name), or null for
  /// [ScoreChangeKind.state].
  final String? label;

  /// The measures whose content changed, by their index after the change.
  /// A layout can re-engrave just these when [structural] is false.
  final Set<MeasureLocation> measures;

  /// Whether measures were added, removed or replaced, so indices after the
  /// first changed one may have moved and a full re-layout is needed.
  final bool structural;

  const ScoreChange({
    required this.kind,
    this.label,
    this.measures = const {},
    this.structural = false,
  });

  /// Whether the score's content changed.
  bool get changesScore => kind != ScoreChangeKind.state;

  /// The first changed measure index, or null.
  int? get firstMeasure => measures.isEmpty
      ? null
      : measures.map((m) => m.measure).reduce((a, b) => a < b ? a : b);

  @override
  String toString() =>
      'ScoreChange(${kind.name}${label == null ? '' : ' "$label"'}, '
      '${measures.length} measure(s)${structural ? ', structural' : ''})';
}

/// A command a caller defines and runs through [EditSession.execute].
///
/// [apply] edits the score through the [EditContext] it is given; the
/// session records the state before and after, so the command needs no undo
/// logic of its own.
abstract class ScoreCommand {
  /// The name shown for the undo step.
  String get label;

  /// Performs the edit.
  void apply(EditContext context);
}

/// Thrown when a command cannot run on the current selection or input, e.g.
/// entering a pitch outside insertion mode.
class EditException implements Exception {
  final String message;
  const EditException(this.message);
  @override
  String toString() => 'EditException: $message';
}

class _MeasureState {
  final List<MusicalElement> elements;
  final Map<Voice, List<MusicalElement>> voices;
  final bool autoBeaming;
  final BeamingMode beamingMode;
  final List<List<int>> manualBeamGroups;
  final TimeSignature? inheritedTimeSignature;
  final int? number;
  final bool isImplicit;
  final bool isIrregular;

  _MeasureState(Measure m)
    : elements = List.of(m.elements),
      voices = m is MultiVoiceMeasure
          ? Map.identity()
          : const <Voice, List<MusicalElement>>{},
      autoBeaming = m.autoBeaming,
      beamingMode = m.beamingMode,
      manualBeamGroups = m.manualBeamGroups,
      inheritedTimeSignature = m.inheritedTimeSignature,
      number = m.number,
      isImplicit = m.isImplicit,
      isIrregular = m.isIrregular {
    if (m is MultiVoiceMeasure) {
      for (final v in m.voices) {
        voices[v] = List.of(v.elements);
      }
    }
  }

  void restore(Measure m) {
    m.elements
      ..clear()
      ..addAll(elements);
    voices.forEach((voice, list) {
      voice.elements
        ..clear()
        ..addAll(list);
    });
    m
      ..autoBeaming = autoBeaming
      ..beamingMode = beamingMode
      ..manualBeamGroups = manualBeamGroups
      ..inheritedTimeSignature = inheritedTimeSignature
      ..number = number
      ..isImplicit = isImplicit
      ..isIrregular = isIrregular;
  }
}

class _UndoStep {
  final String label;
  final Map<Measure, _MeasureState> before = Map.identity();
  final Map<Measure, _MeasureState> after = Map.identity();
  final Map<Staff, List<Measure>> staffBefore = Map.identity();
  final Map<Staff, List<Measure>> staffAfter = Map.identity();
  final EditSelection selectionBefore;
  final NoteInputState inputBefore;
  EditSelection selectionAfter;
  NoteInputState inputAfter;
  Set<MeasureLocation> affected = const {};
  bool structural = false;

  _UndoStep(this.label, this.selectionBefore, this.inputBefore)
    : selectionAfter = selectionBefore,
      inputAfter = inputBefore;

  bool get changesScore => before.isNotEmpty || staffBefore.isNotEmpty;

  void restoreBefore() {
    staffBefore.forEach((staff, list) {
      staff.measures
        ..clear()
        ..addAll(list);
    });
    before.forEach((m, s) => s.restore(m));
  }

  void restoreAfter() {
    staffAfter.forEach((staff, list) {
      staff.measures
        ..clear()
        ..addAll(list);
    });
    after.forEach((m, s) => s.restore(m));
  }
}

/// An editing session over a [Score].
///
/// Every edit goes through the session, which keeps:
///
/// - **undo and redo**: each command (or [group] of commands) is one step.
///   A step records the measures it touched as they were before and after, so
///   undo puts back the very same element objects, not copies;
/// - **the selection** ([selection]): one element, a list, or a range of
///   staves × time;
/// - **the input state** ([input]): selection or insertion mode, the cursor,
///   the current duration and voice;
/// - **change notifications** ([addListener], [changes]) naming the measures
///   each change touched, so a layout can be redone incrementally.
///
/// The score is edited in place: the [Score], its staves and measures stay
/// the same objects, and the measures' element lists change. Elements
/// themselves are never mutated; an edited note is replaced by a copy.
///
/// The invariants every command keeps: no voice holds more than its meter
/// allows; voice 1 of an edited bar is complete (rests fill what is not
/// written); deleting leaves rests, not gaps; a tie joins two notes of the
/// same pitch or is removed.
class EditSession {
  /// The score being edited.
  final Score score;

  /// How many undo steps are kept; older ones are dropped.
  final int maxUndoSteps;

  EditSelection _selection = const EmptySelection();
  NoteInputState _input = const NoteInputState();

  final List<_UndoStep> _undo = <_UndoStep>[];
  final List<_UndoStep> _redo = <_UndoStep>[];
  final List<void Function(ScoreChange)> _listeners =
      <void Function(ScoreChange)>[];
  StreamController<ScoreChange>? _stream;

  EditContext? _context;

  /// Starts a session over [score].
  EditSession(this.score, {this.maxUndoSteps = 500});

  /// Starts a session over a score holding just [staff].
  factory EditSession.forStaff(Staff staff, {int maxUndoSteps = 500}) =>
      EditSession(Score.singleStaff(staff), maxUndoSteps: maxUndoSteps);

  /// The staves of the score, top to bottom.
  List<Staff> get staves => score.allStaves;

  /// The current selection.
  EditSelection get selection => _selection;

  /// The current input state.
  NoteInputState get input => _input;

  /// Whether there is a step to undo.
  bool get canUndo => _undo.isNotEmpty;

  /// Whether there is a step to redo.
  bool get canRedo => _redo.isNotEmpty;

  /// The label of the step [undo] would revert.
  String? get undoLabel => _undo.isEmpty ? null : _undo.last.label;

  /// The label of the step [redo] would re-apply.
  String? get redoLabel => _redo.isEmpty ? null : _redo.last.label;

  /// The labels of the undo history, oldest first.
  List<String> get undoHistory => [for (final s in _undo) s.label];

  // ---------------------------------------------------------------------------
  // Listeners
  // ---------------------------------------------------------------------------

  /// Calls [listener] after every change.
  void addListener(void Function(ScoreChange change) listener) =>
      _listeners.add(listener);

  /// Stops calling [listener].
  void removeListener(void Function(ScoreChange change) listener) =>
      _listeners.remove(listener);

  /// Every change, as a broadcast stream.
  Stream<ScoreChange> get changes =>
      (_stream ??= StreamController<ScoreChange>.broadcast(sync: true)).stream;

  void _notify(ScoreChange change) {
    for (final l in List.of(_listeners)) {
      l(change);
    }
    _stream?.add(change);
  }

  /// Releases the [changes] stream.
  void dispose() {
    _stream?.close();
    _stream = null;
    _listeners.clear();
  }

  // ---------------------------------------------------------------------------
  // Transactions, undo and redo
  // ---------------------------------------------------------------------------

  /// Runs [body] as one undo step named [label].
  ///
  /// Commands called inside join the step, so one user action that runs
  /// several commands is undone at once. Groups nest: an inner group joins the
  /// outer one. If [body] throws, everything it changed is rolled back.
  T group<T>(String label, T Function() body) =>
      _transact(label, (_) => body());

  /// Runs [command] as one undo step.
  void execute(ScoreCommand command) => _transact(command.label, command.apply);

  T _transact<T>(String label, T Function(EditContext context) body) {
    final outer = _context;
    if (outer != null) return body(outer);
    final step = _UndoStep(label, _selection, _input);
    final context = EditContext._(this, step);
    _context = context;
    T result;
    try {
      result = body(context);
      context._finish();
    } catch (_) {
      context._abort();
      step.restoreBefore();
      _selection = step.selectionBefore;
      _input = step.inputBefore;
      _context = null;
      rethrow;
    }
    _context = null;
    step.selectionAfter = _selection;
    step.inputAfter = _input;
    if (step.changesScore) {
      _undo.add(step);
      if (_undo.length > maxUndoSteps) _undo.removeAt(0);
      _redo.clear();
      _notify(
        ScoreChange(
          kind: ScoreChangeKind.edit,
          label: label,
          measures: step.affected,
          structural: step.structural,
        ),
      );
    } else if (step.selectionBefore != _selection ||
        step.inputBefore != _input) {
      _notify(const ScoreChange(kind: ScoreChangeKind.state));
    }
    return result;
  }

  /// Reverts the last step. Returns false when there is none.
  bool undo() {
    _guardIdle('undo');
    if (_undo.isEmpty) return false;
    final step = _undo.removeLast();
    step.restoreBefore();
    _selection = step.selectionBefore;
    _input = step.inputBefore;
    _redo.add(step);
    _notify(
      ScoreChange(
        kind: ScoreChangeKind.undo,
        label: step.label,
        measures: step.affected,
        structural: step.structural,
      ),
    );
    return true;
  }

  /// Re-applies the last undone step. Returns false when there is none.
  bool redo() {
    _guardIdle('redo');
    if (_redo.isEmpty) return false;
    final step = _redo.removeLast();
    step.restoreAfter();
    _selection = step.selectionAfter;
    _input = step.inputAfter;
    _undo.add(step);
    _notify(
      ScoreChange(
        kind: ScoreChangeKind.redo,
        label: step.label,
        measures: step.affected,
        structural: step.structural,
      ),
    );
    return true;
  }

  /// Forgets the undo and redo history.
  void clearHistory() {
    _undo.clear();
    _redo.clear();
  }

  void _guardIdle(String what) {
    if (_context != null) {
      throw StateError('$what cannot run inside a command or group');
    }
  }

  /// Sets the selection and input outside any command, notifying listeners.
  void _setState({EditSelection? selection, NoteInputState? input}) {
    final sel = selection ?? _selection;
    final inp = input ?? _input;
    if (_context != null) {
      _selection = sel;
      _input = inp;
      return;
    }
    if (sel == _selection && inp == _input) return;
    _selection = sel;
    _input = inp;
    _notify(const ScoreChange(kind: ScoreChangeKind.state));
  }

  // ---------------------------------------------------------------------------
  // Reading
  // ---------------------------------------------------------------------------

  StaffVoices _reader(int staff) =>
      _context?._voices(staff) ?? StaffVoices(staves[staff]);

  /// The events of voice [voice] of measure [measure] on [staff], in time
  /// order. A tuplet's children are listed one by one with their real
  /// onsets; grace notes come right before the note they lead to.
  List<ElementRef> eventsIn(int staff, int measure, {int voice = 1}) {
    final mv = _reader(staff).voice(measure, voice, forWrite: false);
    return _refsOf(staff, measure, voice, mv);
  }

  static List<ElementRef> _refsOf(
    int staff,
    int measure,
    int voice,
    MeasureVoice mv,
  ) {
    final out = <ElementRef>[];
    ElementRef ref(MusicalElement e, ScoreTime t) => ElementRef(
      staff: staff,
      measure: measure,
      voice: voice,
      offset: t,
      element: e,
    );
    for (final item in mv.items) {
      for (final g in item.graces) {
        out.add(ref(g, item.onset));
      }
      switch (item) {
        case VoiceLeaf l:
          out.add(ref(l.element, l.onset));
        case VoiceTupletGroup g:
          for (final c in g.children) {
            final t = g.onset + c.onset.times(g.ratio);
            for (final gr in c.graces) {
              out.add(ref(gr, t));
            }
            out.add(ref(c.element, t));
          }
      }
    }
    return out;
  }

  /// The element of [voice] sounding at [point] (the one that starts at or
  /// covers it), or null. Grace notes are skipped.
  ElementRef? elementAt(ScorePoint point, {int voice = 1}) {
    if (point.staff < 0 || point.staff >= staves.length) return null;
    final staff = staves[point.staff];
    if (point.measure < 0 || point.measure >= staff.measures.length) {
      return null;
    }
    ElementRef? best;
    for (final r in eventsIn(point.staff, point.measure, voice: voice)) {
      if (r.isGrace) continue;
      if (r.offset <= point.offset) {
        best = r;
      } else {
        break;
      }
    }
    if (best == null) return null;
    final end = best.offset + _realLength(best);
    return point.offset < end ? best : null;
  }

  ScoreTime _realLength(ElementRef ref) {
    final mv = _reader(
      ref.staff,
    ).voice(ref.measure, ref.voice, forWrite: false);
    for (final item in mv.items) {
      if (item is VoiceTupletGroup) {
        for (final c in item.children) {
          if (identical(c.element, ref.element)) {
            return c.length.times(item.ratio);
          }
        }
      } else if (identical((item as VoiceLeaf).element, ref.element)) {
        return item.length;
      }
    }
    return DurationMath.ofElement(ref.element);
  }

  /// The exact length of measure [measure] on [staff]: its meter, or for a
  /// pickup or unmetered bar what its longest voice holds.
  ScoreTime measureLength(int staff, int measure) =>
      _reader(staff).lengthOf(measure);

  /// The meter in force at [measure] of [staff].
  TimeSignature? meterAt(int staff, int measure) =>
      meterInForce(staves[staff], measure);

  /// The clef in force at [point].
  Clef? clefAt(ScorePoint point) {
    final staff = staves[point.staff];
    for (
      var m = point.measure.clamp(0, staff.measures.length - 1);
      m >= 0;
      m--
    ) {
      final base = _reader(point.staff).base(m);
      Clef? found;
      for (final o in base.others) {
        if (o.element is Clef &&
            (m < point.measure || o.anchor <= point.offset)) {
          found = o.element as Clef;
        }
      }
      if (found != null) return found;
    }
    return null;
  }

  /// The number of sharps (positive) or flats (negative) of the key in force
  /// at [measure] of [staff].
  int keyAt(int staff, int measure) {
    final s = staves[staff];
    for (var m = measure.clamp(0, s.measures.length - 1); m >= 0; m--) {
      for (final e in s.measures[m].elements) {
        if (e is KeySignature) return e.count;
      }
    }
    return 0;
  }

  /// [ref] re-resolved against the current score: the element now at its
  /// position (an edit may have replaced it with a copy), or null if nothing
  /// starts there any more.
  ElementRef? resolve(ElementRef ref) {
    if (ref.staff >= staves.length) return null;
    if (ref.measure >= staves[ref.staff].measures.length) return null;
    final events = eventsIn(ref.staff, ref.measure, voice: ref.voice);
    ElementRef? match;
    for (final e in events) {
      if (identical(e.element, ref.element)) return _withNote(e, ref);
      if (e.offset == ref.offset && e.isGrace == ref.isGrace) {
        match ??= e;
      }
    }
    return match == null ? null : _withNote(match, ref);
  }

  static ElementRef _withNote(ElementRef found, ElementRef old) {
    final note = old.note;
    final e = found.element;
    if (note == null || e is! Chord) return found.copyWith(clearNote: true);
    for (final n in e.notes) {
      if (identical(n, note)) return found.copyWith(note: n);
    }
    for (final n in e.notes) {
      if (n.pitch == note.pitch) return found.copyWith(note: n);
    }
    return found.copyWith(note: e.notes.isEmpty ? null : e.notes.first);
  }

  /// The selected elements: those of an [ElementSelection], or every event
  /// inside a [RangeSelection].
  List<ElementRef> selectedElements() {
    final sel = _selection;
    switch (sel) {
      case EmptySelection():
        return const [];
      case ElementSelection(:final elements):
        return elements;
      case RangeSelection():
        final out = <ElementRef>[];
        for (var s = sel.firstStaff; s <= sel.lastStaff; s++) {
          if (s >= staves.length) break;
          for (var m = sel.firstMeasure; m <= sel.lastMeasure; m++) {
            if (m >= staves[s].measures.length) break;
            for (final v in _reader(s).voicesIn(m)) {
              for (final r in eventsIn(s, m, voice: v)) {
                final p = ScorePoint(s, m, r.offset);
                if (!p.isBefore(sel.start) && p.isBefore(sel.end)) out.add(r);
              }
            }
          }
        }
        return out;
    }
  }

  // ---------------------------------------------------------------------------
  // Selection
  // ---------------------------------------------------------------------------

  /// Selects [ref] alone.
  void select(ElementRef ref) =>
      _setState(selection: ElementSelection.single(ref));

  /// Adds [ref] to the selection, or removes it if already selected
  /// (Ctrl+click).
  void toggleInSelection(ElementRef ref) {
    final sel = _selection;
    if (sel is ElementSelection) {
      final rest = [
        for (final r in sel.elements)
          if (!(identical(r.element, ref.element) &&
              identical(r.note, ref.note)))
            r,
      ];
      if (rest.length < sel.elements.length) {
        _setState(
          selection: rest.isEmpty
              ? const EmptySelection()
              : ElementSelection(rest),
        );
      } else {
        _setState(selection: ElementSelection([...sel.elements, ref]));
      }
    } else {
      select(ref);
    }
  }

  /// Selects whole measures [first] to [last] on staves [firstStaff] to
  /// [lastStaff] (clicking an empty part of a bar).
  void selectMeasures(
    int first,
    int last, {
    int firstStaff = 0,
    int? lastStaff,
  }) => _setState(
    selection: RangeSelection.measures(
      first,
      last,
      firstStaff: firstStaff,
      lastStaff: lastStaff,
    ),
  );

  /// Selects the range from [start] to [end] on staves [firstStaff] to
  /// [lastStaff].
  void selectRange(
    ScorePoint start,
    ScorePoint end, {
    int? firstStaff,
    int? lastStaff,
  }) {
    final a = start.isBefore(end) ? start : end;
    final b = start.isBefore(end) ? end : start;
    final s0 =
        firstStaff ?? (start.staff < end.staff ? start.staff : end.staff);
    final s1 = lastStaff ?? (start.staff > end.staff ? start.staff : end.staff);
    _setState(
      selection: RangeSelection(
        firstStaff: s0,
        lastStaff: s1,
        start: a,
        end: b,
        anchor: start,
      ),
    );
  }

  /// Clears the selection.
  void clearSelection() => _setState(selection: const EmptySelection());

  /// Selects every measure of every staff.
  void selectAll() {
    if (staves.isEmpty) return;
    final count = staves.first.measures.length;
    if (count == 0) return;
    selectMeasures(0, count - 1, lastStaff: staves.length - 1);
  }

  // ---------------------------------------------------------------------------
  // Navigation
  // ---------------------------------------------------------------------------

  ElementRef? get _primary {
    final sel = _selection;
    if (sel is ElementSelection) return sel.primary;
    if (sel is RangeSelection) {
      return elementAt(sel.start.onStaff(sel.firstStaff));
    }
    return null;
  }

  /// The element after [ref] in its voice, crossing barlines, or null at
  /// the end. Grace notes are stepped through like any other element.
  ElementRef? nextElement(ElementRef ref) {
    final staff = staves[ref.staff];
    var events = eventsIn(ref.staff, ref.measure, voice: ref.voice);
    var i = events.indexWhere((e) => identical(e.element, ref.element));
    if (i >= 0 && i + 1 < events.length) return events[i + 1];
    for (var m = ref.measure + 1; m < staff.measures.length; m++) {
      events = eventsIn(ref.staff, m, voice: ref.voice);
      if (events.isNotEmpty) return events.first;
    }
    return null;
  }

  /// The element before [ref] in its voice, crossing barlines, or null at
  /// the start.
  ElementRef? previousElement(ElementRef ref) {
    var events = eventsIn(ref.staff, ref.measure, voice: ref.voice);
    final i = events.indexWhere((e) => identical(e.element, ref.element));
    if (i > 0) return events[i - 1];
    for (var m = ref.measure - 1; m >= 0; m--) {
      events = eventsIn(ref.staff, m, voice: ref.voice);
      if (events.isNotEmpty) return events.last;
    }
    return null;
  }

  /// Moves the selection to the next element (→). With [extend], grows a
  /// range instead (Shift+→). In insertion mode, moves the cursor instead.
  void selectNext({bool extend = false}) =>
      _step1(forward: true, extend: extend);

  /// Moves the selection to the previous element (←). With [extend], grows a
  /// range instead (Shift+←). In insertion mode, moves the cursor instead.
  void selectPrevious({bool extend = false}) =>
      _step1(forward: false, extend: extend);

  void _step1({required bool forward, required bool extend}) {
    if (_input.isInserting && !extend) {
      final c = _input.cursor;
      final here = elementAt(c, voice: _input.voice);
      ElementRef? target;
      if (forward) {
        target = here == null ? null : nextElement(here);
        if (target == null && here != null) {
          // Past the last event: the end of the bar.
          final end = here.offset + _realLength(here);
          _setState(
            input: _input.copyWith(cursor: _normalize(here.point, end)),
          );
          return;
        }
      } else {
        target = here != null && here.offset < c.offset
            ? here
            : (here == null ? _lastBefore(c) : previousElement(here));
      }
      if (target != null) {
        _setState(input: _input.copyWith(cursor: target.point));
      }
      return;
    }
    final current = _primary;
    if (current == null) return;
    ElementRef? skipGraces(ElementRef? r) {
      while (r != null && r.isGrace) {
        r = forward ? nextElement(r) : previousElement(r);
      }
      return r;
    }

    if (!extend) {
      var target = forward ? nextElement(current) : previousElement(current);
      if (!current.isGrace) target = skipGraces(target);
      if (target != null) select(target);
      return;
    }
    // Extending: the range runs from an anchor element to a moving edge.
    final sel = _selection;
    final staff = current.staff;
    final ScorePoint anchorStart;
    final ElementRef? edge;
    if (sel is RangeSelection) {
      anchorStart = (sel.anchor ?? sel.start).onStaff(staff);
      edge = sel.start.isBefore(anchorStart)
          ? elementAt(sel.start.onStaff(staff), voice: current.voice)
          : _lastBefore(sel.end.onStaff(staff), voice: current.voice);
    } else {
      anchorStart = current.point;
      edge = current;
    }
    if (edge == null) return;
    final anchorElement = elementAt(anchorStart, voice: current.voice);
    final anchorEnd = anchorElement == null
        ? anchorStart
        : _normalize(
            anchorElement.point,
            anchorElement.offset + _realLength(anchorElement),
          );
    final target = skipGraces(
      forward ? nextElement(edge) : previousElement(edge),
    );
    if (target == null) return;
    final targetEnd = _normalize(
      target.point,
      target.offset + _realLength(target),
    );
    final lastStaff = sel is RangeSelection ? sel.lastStaff : staff;
    final firstStaff = sel is RangeSelection ? sel.firstStaff : staff;
    _setState(
      selection: target.point.isBefore(anchorStart)
          ? RangeSelection(
              firstStaff: firstStaff,
              lastStaff: lastStaff,
              start: target.point,
              end: anchorEnd,
              anchor: anchorStart,
            )
          : RangeSelection(
              firstStaff: firstStaff,
              lastStaff: lastStaff,
              start: anchorStart,
              end: targetEnd,
              anchor: anchorStart,
            ),
    );
  }

  ElementRef? _lastBefore(ScorePoint p, {int? voice}) {
    for (
      var m = p.measure.clamp(0, staves[p.staff].measures.length - 1);
      m >= 0;
      m--
    ) {
      final events = eventsIn(p.staff, m, voice: voice ?? _input.voice)
          .where((e) => !e.isGrace && (m < p.measure || e.offset < p.offset))
          .toList();
      if (events.isNotEmpty) return events.last;
    }
    return null;
  }

  /// The position [offset] into measure [point.measure], moved to the start
  /// of the next bar when it reaches the end of this one.
  ScorePoint _normalize(ScorePoint point, ScoreTime offset) {
    var m = point.measure;
    var o = offset;
    while (m < staves[point.staff].measures.length) {
      final len = measureLength(point.staff, m);
      if (len.isZero || o < len) break;
      o -= len;
      m++;
    }
    return ScorePoint(point.staff, m, o);
  }

  /// Moves to the first element of the next measure (Ctrl+→), or the cursor
  /// to its start in insertion mode.
  void nextMeasure() => _measureStep(1);

  /// Moves to the first element of the previous measure (Ctrl+←).
  void previousMeasure() => _measureStep(-1);

  void _measureStep(int delta) {
    if (_input.isInserting) {
      final c = _input.cursor;
      final m = (c.measure + delta).clamp(0, staves[c.staff].measures.length);
      _setState(input: _input.copyWith(cursor: ScorePoint(c.staff, m)));
      return;
    }
    final current = _primary;
    if (current == null) return;
    final m = current.measure + delta;
    if (m < 0 || m >= staves[current.staff].measures.length) return;
    final events = eventsIn(
      current.staff,
      m,
      voice: current.voice,
    ).where((e) => !e.isGrace).toList();
    if (events.isNotEmpty) select(events.first);
  }

  /// Moves to the staff below ([delta] 1) or above (-1), at the same time.
  void moveStaff(int delta) {
    if (_input.isInserting) {
      final c = _input.cursor;
      final s = (c.staff + delta).clamp(0, staves.length - 1);
      _setState(input: _input.copyWith(cursor: c.onStaff(s)));
      return;
    }
    final current = _primary;
    if (current == null) return;
    final s = current.staff + delta;
    if (s < 0 || s >= staves.length) return;
    final target = elementAt(ScorePoint(s, current.measure, current.offset));
    if (target != null) select(target);
  }

  /// Moves within a chord to the note above ([delta] 1) or below (-1)
  /// (Alt+↑/↓). On a single note, selects it as the chord's only tone.
  void moveInChord(int delta) {
    final current = _primary;
    if (current == null) return;
    final e = current.element;
    if (e is! Chord || e.notes.isEmpty) return;
    final sorted = [...e.notes]
      ..sort(
        (a, b) =>
            PitchMath.midiOf(a.pitch).compareTo(PitchMath.midiOf(b.pitch)),
      );
    final now = current.note;
    var i = now == null
        ? (delta > 0 ? -1 : sorted.length)
        : sorted.indexWhere((n) => identical(n, now));
    i = (i + delta).clamp(0, sorted.length - 1);
    select(current.copyWith(note: sorted[i]));
  }

  // ---------------------------------------------------------------------------
  // Modes and input state
  // ---------------------------------------------------------------------------

  /// Enters insertion mode (key `N`). The cursor goes to [at], or to the
  /// start of the selection, or stays where it was.
  void enterInsertMode({ScorePoint? at}) {
    final sel = _selection;
    final where =
        at ??
        switch (sel) {
          ElementSelection(:final primary) => primary.point,
          RangeSelection(:final start, :final firstStaff) => start.onStaff(
            firstStaff,
          ),
          EmptySelection() => _input.cursor,
        };
    final voice = sel is ElementSelection ? sel.primary.voice : _input.voice;
    final cursor = _clampPoint(where);
    final previous = _pitchBefore(cursor, voice);
    _setState(
      input: _input.copyWith(
        mode: EditorMode.insertion,
        cursor: cursor,
        voice: voice,
        lastPitch: previous,
        clearLastPitch: previous == null,
        clearLastEntry: true,
      ),
    );
  }

  /// The pitch of the last note before [point] in [voice] (the top note of a
  /// chord), which a letter typed there stays close to; null if none.
  Pitch? _pitchBefore(ScorePoint point, int voice) {
    for (
      var m = point.measure.clamp(0, staves[point.staff].measures.length - 1);
      m >= 0;
      m--
    ) {
      final events = eventsIn(point.staff, m, voice: voice).reversed;
      for (final e in events) {
        if (m == point.measure && e.offset >= point.offset) continue;
        final el = e.element;
        if (el is Note && !el.isGraceNote) return el.pitch;
        if (el is Chord && el.notes.isNotEmpty) {
          return el.notes
              .reduce(
                (a, b) => PitchMath.midiOf(a.pitch) >= PitchMath.midiOf(b.pitch)
                    ? a
                    : b,
              )
              .pitch;
        }
      }
    }
    return null;
  }

  /// Leaves insertion mode (Esc). The last entered element becomes the
  /// selection, as in every notation editor.
  void exitInsertMode() {
    if (!_input.isInserting) {
      clearSelection();
      return;
    }
    final last = _input.lastEntry;
    final ref = last == null ? null : elementAt(last, voice: _input.voice);
    _setState(
      input: _input.copyWith(mode: EditorMode.selection),
      selection: ref == null
          ? const EmptySelection()
          : ElementSelection.single(ref),
    );
  }

  ScorePoint _clampPoint(ScorePoint p) {
    final s = p.staff.clamp(0, staves.length - 1);
    final m = p.measure.clamp(0, staves[s].measures.length);
    return ScorePoint(s, m, m == p.measure ? p.offset : ScoreTime.zero);
  }

  /// Moves the insertion cursor to [point].
  ///
  /// The next typed letter then stays close to the note before [point].
  void moveCursor(ScorePoint point) {
    final cursor = _clampPoint(point);
    final previous = _pitchBefore(cursor, _input.voice);
    _setState(
      input: _input.copyWith(
        cursor: cursor,
        lastPitch: previous,
        clearLastPitch: previous == null,
      ),
    );
  }

  /// Sets the voice notes are entered in (1–4).
  void setVoice(int voice) {
    if (voice < 1 || voice > 4) {
      throw ArgumentError.value(voice, 'voice', 'must be 1 to 4');
    }
    _setState(input: _input.copyWith(voice: voice));
  }

  /// Sets the input duration without touching the score.
  void setInputDuration(MusicDuration duration) =>
      _setState(input: _input.copyWith(duration: duration));
}
