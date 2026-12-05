// Where the editor's model positions are on screen, and the reverse.

import 'dart:ui' show Offset, Rect;

import 'package:notemus_core/notemus_core.dart'
    show PitchMath, ScorePoint, ScoreTime;

import '../../core/core.dart';
import '../interaction/score_hit_tester.dart';
import '../interaction/score_taps.dart' show measureIndexAtX, systemAtY;
import '../layout/layout_engine.dart';

/// One timed event of a laid-out measure: where it starts in the bar and the
/// x of its glyph.
class EditorEvent {
  /// The positioned element (a note, rest, chord or tuplet).
  final PositionedElement positioned;

  /// The voice it belongs to.
  final int voice;

  /// Its onset from the start of the bar.
  final ScoreTime offset;

  const EditorEvent(this.positioned, this.voice, this.offset);

  /// Its x in content coordinates.
  double get x => positioned.position.dx;
}

/// The geometry of one laid-out staff as the editor needs it: rhythmic
/// positions to x, y to pitch, model elements to boxes.
///
/// Built on the layout's own [PositionedElement]s, which carry the model
/// element each glyph belongs to, and on [ScoreHitTester] for element boxes,
/// so the editor and the hit tester agree on what is where. All coordinates
/// are content coordinates: the layout's, shifted down by [topInset] (the room
/// the painter leaves above the first system).
class EditorLayout {
  /// The engine that laid the staff out.
  final LayoutEngine engine;

  /// Its output.
  final List<PositionedElement> elements;

  /// The staff space, in pixels.
  final double staffSpace;

  /// The vertical shift between layout and content coordinates.
  final double topInset;

  /// The session's index of the staff laid out.
  final int staffIndex;

  /// The hit tester over [elements].
  final ScoreHitTester tester;

  final Map<int, List<EditorEvent>> _events = {};
  final Map<int, int> _systemOfMeasure = {};
  final Map<int, double> _baselineOfSystem = {};
  final Map<int, ({double start, double end})> _measureX = {};
  final Map<MusicalElement, PositionedElement> _byElement =
      Map<MusicalElement, PositionedElement>.identity();

  EditorLayout({
    required this.engine,
    required this.elements,
    required this.staffSpace,
    required this.topInset,
    this.staffIndex = 0,
  }) : tester = ScoreHitTester(
         elements: elements,
         staffSpace: staffSpace,
         engine: engine,
       ) {
    final starts = <int, double>{};
    for (final p in elements) {
      _byElement[p.element] = p;
      final m = p.measureIndex;
      if (m < 0) continue;
      _systemOfMeasure.putIfAbsent(m, () => p.system);
      _baselineOfSystem.putIfAbsent(p.system, () => p.staffBaselineY);
      final e = p.element;
      final timed =
          (e is Note && !e.isGraceNote) ||
          e is Rest ||
          e is Chord ||
          e is Tuplet;
      if (timed) {
        (_events[m] ??= []).add(
          EditorEvent(p, p.voiceNumber ?? 1, ScoreTime.zero),
        );
        final s = starts[m];
        if (s == null || p.onset < s) starts[m] = p.onset;
      }
    }
    // Offsets from the start of each bar, from the layout's global onsets.
    _events.forEach((m, list) {
      final start = starts[m]!;
      for (var i = 0; i < list.length; i++) {
        final e = list[i];
        list[i] = EditorEvent(
          e.positioned,
          e.voice,
          ScoreTime.fromDouble(e.positioned.onset - start),
        );
      }
      list.sort((a, b) => a.offset.compareTo(b.offset));
    });
    // Horizontal extent of each bar: from its first element to its barline.
    final byMeasure = <int, List<PositionedElement>>{};
    for (final p in elements) {
      if (p.measureIndex >= 0) (byMeasure[p.measureIndex] ??= []).add(p);
    }
    byMeasure.forEach((m, list) {
      var lo = double.infinity;
      double? close;
      for (final p in list) {
        final x = p.position.dx;
        if (x < lo) lo = x;
        if (p.element is Barline && (close == null || x > close)) close = x;
      }
      final events = _events[m];
      final last = events == null || events.isEmpty
          ? lo
          : events.map((e) => e.x).reduce((a, b) => a > b ? a : b);
      _measureX[m] = (
        start: events == null || events.isEmpty
            ? lo
            : events.map((e) => e.x).reduce((a, b) => a < b ? a : b),
        end: close ?? last + staffSpace * 2,
      );
    });
  }

  /// The number of laid-out measures.
  int get measureCount => _measureX.length;

  /// The system measure [measure] is on, or null.
  int? systemOf(int measure) => _systemOfMeasure[measure];

  /// The y of the middle line of [system], in content coordinates.
  double? middleLineY(int system) {
    final y = _baselineOfSystem[system];
    return y == null ? null : y + topInset;
  }

  /// The top and bottom of the five-line staff of [system].
  ({double top, double bottom})? staffExtent(int system) {
    final mid = middleLineY(system);
    if (mid == null) return null;
    return (top: mid - staffSpace * 2, bottom: mid + staffSpace * 2);
  }

  /// The timed events of [measure], in time order.
  List<EditorEvent> eventsOf(int measure, {int? voice}) => [
    for (final e in _events[measure] ?? const <EditorEvent>[])
      if (voice == null || e.voice == voice) e,
  ];

  /// The x where something written at [point] in [voice] would stand, or
  /// null when its measure is not laid out. A point at the end of the score
  /// is after the last barline.
  double? xFor(ScorePoint point, {int voice = 1}) {
    final m = point.measure;
    final extent = _measureX[m];
    if (extent == null) {
      final previous = _measureX[m - 1];
      return previous == null ? null : previous.end + staffSpace;
    }
    final events = eventsOf(m, voice: voice);
    final all = events.isEmpty ? eventsOf(m) : events;
    EditorEvent? before;
    EditorEvent? after;
    for (final e in all) {
      if (e.offset == point.offset) return e.x;
      if (e.offset < point.offset) before = e;
      if (e.offset > point.offset && after == null) after = e;
    }
    // Between two events, or after the last one: interpolate by time.
    final x0 = before?.x ?? extent.start;
    final t0 = before?.offset ?? ScoreTime.zero;
    final x1 = after?.x ?? extent.end - staffSpace;
    final t1 = after?.offset ?? (before == null ? point.offset : point.offset);
    if (t1 == t0) return x0;
    final f = (point.offset - t0).toDouble() / (t1 - t0).toDouble();
    return x0 + (x1 - x0) * f.clamp(0.0, 1.0);
  }

  /// The rhythmic position a tap or hover at [local] stands for: the start
  /// of the event of [voice] nearest it in the measure under it, or null off
  /// the staff.
  ScorePoint? pointAt(Offset local, {int voice = 1}) {
    final engineY = local.dy - topInset;
    final system = systemAtY(elements, engineY);
    if (system == null) return null;
    final m = measureIndexAtX(
      elements.where((e) => e.system == system),
      local.dx,
      engine: engine,
    );
    if (m == null) return null;
    final events = eventsOf(m, voice: voice);
    final candidates = events.isEmpty ? eventsOf(m, voice: 1) : events;
    if (candidates.isEmpty) return ScorePoint(staffIndex, m);
    var best = candidates.first;
    for (final e in candidates) {
      if ((e.x - local.dx).abs() < (best.x - local.dx).abs()) best = e;
    }
    return ScorePoint(staffIndex, m, best.offset);
  }

  /// The staff position under [y] on [system]: 0 on the middle line, +1 a
  /// step up (the space above it), -1 a step down. Snaps to the nearest line
  /// or space.
  int staffPositionAt(double y, int system) {
    final mid = middleLineY(system) ?? y;
    return ((mid - y) / (staffSpace / 2)).round();
  }

  /// The y of [staffPosition] on [system].
  double yForStaffPosition(int staffPosition, int system) =>
      (middleLineY(system) ?? 0) - staffPosition * staffSpace / 2;

  /// The written pitch on [staffPosition] under [clef], with [keyCount]'s
  /// alteration.
  static Pitch pitchFor(int staffPosition, Clef? clef, {int keyCount = 0}) {
    final middle = PitchMath.middleLinePitch(clef);
    final n = PitchMath.diatonicNumber(middle) + staffPosition;
    final probe = PitchMath.fromDiatonic(n);
    return PitchMath.fromDiatonic(
      n,
      alter: PitchMath.keyAlter(probe.step, keyCount),
    );
  }

  /// The staff position of [pitch] under [clef] (the inverse of [pitchFor]).
  static int staffPositionFor(Pitch pitch, Clef? clef) =>
      PitchMath.diatonicNumber(pitch) -
      PitchMath.diatonicNumber(PitchMath.middleLinePitch(clef));

  /// The positioned element drawing [element], or the tuplet holding it.
  PositionedElement? positionedOf(MusicalElement element) {
    final direct = _byElement[element];
    if (direct != null) return direct;
    for (final p in elements) {
      final e = p.element;
      if (e is Tuplet && _holds(e, element)) return p;
      if (e is Chord && e.notes.any((n) => identical(n, element))) return p;
    }
    return null;
  }

  static bool _holds(Tuplet t, MusicalElement element) {
    for (final c in t.elements) {
      if (identical(c, element)) return true;
      if (c is Chord && c.notes.any((n) => identical(n, element))) return true;
      if (c is Tuplet && _holds(c, element)) return true;
    }
    return false;
  }

  /// The box around [element] (for a note of a chord, [note] alone), in
  /// content coordinates, or null when it is not laid out.
  Rect? boundsOf(MusicalElement element, {Note? note}) {
    final noteX = engine.noteXPositions;
    final noteY = engine.noteYPositions;
    Rect noteBox(Note n) {
      final x = noteX[n]!;
      final y = noteY[n]! + topInset;
      return Rect.fromLTRB(
        x - staffSpace * 0.3,
        y - staffSpace * 0.7,
        x + staffSpace * 1.5,
        y + staffSpace * 0.7,
      );
    }

    if (note != null && noteX[note] != null && noteY[note] != null) {
      return noteBox(note);
    }
    final p = _byElement[element];
    if (p != null) return tester.boundsOf(p).shift(Offset(0, topInset));
    if (element is Note && noteX[element] != null && noteY[element] != null) {
      return noteBox(element);
    }
    if (element is Chord) {
      Rect? box;
      for (final n in element.notes) {
        if (noteX[n] == null || noteY[n] == null) continue;
        final b = noteBox(n);
        box = box == null ? b : box.expandToInclude(b);
      }
      if (box != null) return box;
    }
    final holder = positionedOf(element);
    return holder == null
        ? null
        : tester.boundsOf(holder).shift(Offset(0, topInset));
  }

  /// The bands covering the time from [start] to [end] (exclusive), one per
  /// system crossed, each the height of the staff plus [margin] staff spaces
  /// above and below.
  List<Rect> bandsFor(ScorePoint start, ScorePoint end, {double margin = 1.0}) {
    final out = <Rect>[];
    final bySystem = <int, ({double left, double right})>{};
    final last = end.offset.isZero ? end.measure - 1 : end.measure;
    for (var m = start.measure; m <= last; m++) {
      final system = _systemOfMeasure[m];
      final extent = _measureX[m];
      if (system == null || extent == null) continue;
      final left = m == start.measure
          ? (xFor(start) ?? extent.start) - staffSpace * 0.4
          : extent.start - staffSpace * 0.6;
      final right = m == end.measure && !end.offset.isZero
          ? (xFor(end) ?? extent.end) - staffSpace * 0.4
          : extent.end;
      final now = bySystem[system];
      bySystem[system] = now == null
          ? (left: left, right: right)
          : (
              left: left < now.left ? left : now.left,
              right: right > now.right ? right : now.right,
            );
    }
    bySystem.forEach((system, span) {
      final extent = staffExtent(system);
      if (extent == null) return;
      out.add(
        Rect.fromLTRB(
          span.left,
          extent.top - staffSpace * margin,
          span.right,
          extent.bottom + staffSpace * margin,
        ),
      );
    });
    return out;
  }

  /// The y of the top of [system]'s staff, to scroll to.
  double? topOfMeasure(int measure) {
    final system = _systemOfMeasure[measure];
    if (system == null) return null;
    return staffExtent(system)?.top;
  }
}
