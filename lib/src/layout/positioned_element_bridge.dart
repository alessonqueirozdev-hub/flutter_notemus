// lib/src/layout/positioned_element_bridge.dart
//
// The link between the core's PositionedElement (Offset2D) and the facade's
// (Offset). Not exported: it is how the facade in layout_engine.dart keeps
// ONE facade instance per core instance, so the renderer, the hit-tester and
// the measurement methods of one layout all see the same objects. A separate
// library so the test that proves it can reach it.
//
// The links are owned by one engine, in a private field of it:
// an Expando per element cost 0.41 µs against 0.02-0.05 µs for building the
// element itself, identity maps filled per element still 0.28 µs, and even an
// Expando per ENGINE showed up (+4.7 % of layout time on a Lied, from the weak
// reference each of GrandStaffPainter's many engines left behind). See
// LayoutTwins for how the common path avoids per-element bookkeeping.

import 'dart:collection';

// ignore: implementation_imports
import 'package:notemus_core/src/layout/layout_engine.dart' as core;

import '../geometry/flutter_geometry.dart';
import 'layout_engine.dart';

LayoutTwins Function(Object owner)? _lookup;

/// Called once by layout_engine.dart, whose engines keep their [LayoutTwins]
/// in a private field (an Expando keyed by engine cost a weak
/// reference per engine, and GrandStaffPainter makes hundreds of engines).
void registerTwinsLookup(LayoutTwins Function(Object owner) lookup) =>
    _lookup = lookup;

/// The links kept by [owner], a facade LayoutEngine.
LayoutTwins twinsOf(Object owner) => _lookup!(owner);

/// Facade <-> core element links for one engine.
///
/// Converting a layout builds the facade elements and records three lists
/// side by side: the core list, the list handed out, and a fixed copy of what
/// was handed out. Consumers almost always give the engine back the very list
/// it returned, unchanged; [allToCore] answers that with the recorded core
/// list, after checking element by element (identity only, no hashing) that
/// the list still holds what it held. A list that was changed since, a
/// sublist, or a single element goes through identity maps built from the
/// fixed copies the first time they are needed.
///
/// Elements that did not come from a layout converted here (built by the
/// caller, or moved with `movedTo`) are converted on every request and never
/// stored, so asking about them cannot grow these links.
class LayoutTwins {
  final List<List<core.PositionedElement>> _coreLists = [];
  final List<List<PositionedElement>> _handedOut = [];
  final List<List<PositionedElement>> _snapshots = [];
  Map<core.PositionedElement, PositionedElement>? _facadeOf;
  Map<PositionedElement, core.PositionedElement>? _coreOf;

  static PositionedElement _build(core.PositionedElement c) =>
      PositionedElement(
        c.element,
        c.position.toOffset(),
        system: c.system,
        voiceNumber: c.voiceNumber,
        onset: c.onset,
        measureIndex: c.measureIndex,
        staffBaselineY: c.staffBaselineY,
        stemDirection: c.stemDirection,
      );

  static core.PositionedElement _buildCore(PositionedElement e) =>
      core.PositionedElement(
        e.element,
        e.position.toOffset2D(),
        system: e.system,
        voiceNumber: e.voiceNumber,
        onset: e.onset,
        measureIndex: e.measureIndex,
        staffBaselineY: e.staffBaselineY,
        stemDirection: e.stemDirection,
      );

  /// Converts [elements] without recording anything: for a caller that never
  /// hands the elements back (the facade LayoutCursor only appends).
  static List<PositionedElement> convertAll(
    List<core.PositionedElement> elements,
  ) => [for (final c in elements) _build(c)];

  /// Converts [elements] and records the pair.
  List<PositionedElement> allFromCore(List<core.PositionedElement> elements) {
    final snapshot = List<PositionedElement>.generate(
      elements.length,
      (i) => _build(elements[i]),
      growable: false,
    );
    _coreLists.add(elements);
    _snapshots.add(snapshot);
    final handedOut = List<PositionedElement>.of(snapshot);
    _handedOut.add(handedOut);
    final facadeOf = _facadeOf, coreOf = _coreOf;
    if (facadeOf != null && coreOf != null) {
      for (var i = 0; i < snapshot.length; i++) {
        facadeOf[elements[i]] = snapshot[i];
        coreOf[snapshot[i]] = elements[i];
      }
    }
    return handedOut;
  }

  void _index() {
    if (_facadeOf != null) return;
    final facadeOf =
        HashMap<core.PositionedElement, PositionedElement>.identity();
    final coreOf =
        HashMap<PositionedElement, core.PositionedElement>.identity();
    for (var l = 0; l < _coreLists.length; l++) {
      final cs = _coreLists[l], fs = _snapshots[l];
      for (var i = 0; i < cs.length; i++) {
        facadeOf[cs[i]] = fs[i];
        coreOf[fs[i]] = cs[i];
      }
    }
    _facadeOf = facadeOf;
    _coreOf = coreOf;
  }

  /// The facade element standing for [c]: the one made when [c]'s layout was
  /// converted here, else a fresh conversion (not stored).
  PositionedElement fromCore(core.PositionedElement c) {
    _index();
    return _facadeOf![c] ?? _build(c);
  }

  /// The core element [e] stands for: its twin when [e] came from a layout
  /// converted here, else a fresh conversion (not stored).
  core.PositionedElement toCore(PositionedElement e) {
    _index();
    return _coreOf![e] ?? _buildCore(e);
  }

  static bool _unchanged(
    List<PositionedElement> list,
    List<PositionedElement> snapshot,
  ) {
    if (list.length != snapshot.length) return false;
    for (var i = 0; i < list.length; i++) {
      if (!identical(list[i], snapshot[i])) return false;
    }
    return true;
  }

  /// The core elements for [elements]: the recorded core list itself when
  /// [elements] is a list this object handed out and it is unchanged, else
  /// [toCore] per element.
  List<core.PositionedElement> allToCore(List<PositionedElement> elements) {
    for (var l = _handedOut.length - 1; l >= 0; l--) {
      if (identical(_handedOut[l], elements) &&
          _unchanged(elements, _snapshots[l])) {
        return _coreLists[l];
      }
    }
    return [for (final e in elements) toCore(e)];
  }

  /// Forgets every link. Called before each new layout: a layout's elements
  /// are never asked for again once the engine has laid out anew, and the
  /// links must not keep every layout's elements alive.
  void clear() {
    _coreLists.clear();
    _handedOut.clear();
    _snapshots.clear();
    _facadeOf = null;
    _coreOf = null;
  }
}
