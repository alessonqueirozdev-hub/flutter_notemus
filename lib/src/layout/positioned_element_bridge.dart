// lib/src/layout/positioned_element_bridge.dart
//
// The link between the core's PositionedElement (Offset2D) and the facade's
// (Offset). Not exported: it is how the facade in layout_engine.dart keeps
// ONE facade instance per core instance, so the renderer, the hit-tester and
// the measurement methods of one layout all see the same objects. A separate
// library so the test that proves it can reach it.
//
// The links are owned by one engine (or one cursor), in a private field of it:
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

/// Called once by layout_engine.dart, whose engines and cursors keep their
/// [LayoutTwins] in a private field (an Expando keyed by engine cost a weak
/// reference per engine, and GrandStaffPainter makes hundreds of engines).
void registerTwinsLookup(LayoutTwins Function(Object owner) lookup) =>
    _lookup = lookup;

/// The links kept by [owner], a facade LayoutEngine or LayoutCursor.
LayoutTwins twinsOf(Object owner) => _lookup!(owner);

/// Facade <-> core element links for one engine or cursor.
///
/// Converting a layout builds the facade elements and records the two lists
/// side by side; nothing per element beyond the element itself. Consumers
/// almost always hand the engine back the very list it returned, which
/// [allToCore] answers with the recorded core list. Per-element lookups (a
/// sublist, a single element) build identity maps from the recorded pairs the
/// first time they are needed.
class LayoutTwins {
  final List<List<core.PositionedElement>> _coreLists = [];
  final List<List<PositionedElement>> _facadeLists = [];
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
      );

  /// Converts [elements] and records the pair.
  List<PositionedElement> allFromCore(List<core.PositionedElement> elements) {
    final facade = [for (final c in elements) _build(c)];
    _coreLists.add(elements);
    _facadeLists.add(facade);
    final facadeOf = _facadeOf, coreOf = _coreOf;
    if (facadeOf != null && coreOf != null) {
      for (var i = 0; i < facade.length; i++) {
        facadeOf[elements[i]] = facade[i];
        coreOf[facade[i]] = elements[i];
      }
    }
    return facade;
  }

  void _index() {
    if (_facadeOf != null) return;
    final facadeOf =
        HashMap<core.PositionedElement, PositionedElement>.identity();
    final coreOf =
        HashMap<PositionedElement, core.PositionedElement>.identity();
    for (var l = 0; l < _coreLists.length; l++) {
      final cs = _coreLists[l], fs = _facadeLists[l];
      for (var i = 0; i < cs.length; i++) {
        facadeOf[cs[i]] = fs[i];
        coreOf[fs[i]] = cs[i];
      }
    }
    _facadeOf = facadeOf;
    _coreOf = coreOf;
  }

  /// The facade element standing for [c]: the one made when [c]'s layout was
  /// converted, else one made now and kept, so `toCore(fromCore(c))` is [c].
  PositionedElement fromCore(core.PositionedElement c) {
    _index();
    final existing = _facadeOf![c];
    if (existing != null) return existing;
    final e = _build(c);
    _facadeOf![c] = e;
    _coreOf![e] = c;
    return e;
  }

  /// The core element [e] stands for: its twin when [e] came from a layout
  /// converted here, else a core copy made once and kept.
  core.PositionedElement toCore(PositionedElement e) {
    _index();
    return _coreOf![e] ??= core.PositionedElement(
      e.element,
      e.position.toOffset2D(),
      system: e.system,
      voiceNumber: e.voiceNumber,
      onset: e.onset,
      measureIndex: e.measureIndex,
      staffBaselineY: e.staffBaselineY,
    );
  }

  /// The core elements for [elements]: the recorded core list itself when
  /// [elements] is a list this object returned, else [toCore] per element.
  List<core.PositionedElement> allToCore(List<PositionedElement> elements) {
    for (var l = _facadeLists.length - 1; l >= 0; l--) {
      if (identical(_facadeLists[l], elements)) return _coreLists[l];
    }
    return [for (final e in elements) toCore(e)];
  }

  /// Forgets every link. Called before each new layout: a layout's elements
  /// are never asked for again once the engine has laid out anew, and the
  /// links must not keep every layout's elements alive.
  void clear() {
    _coreLists.clear();
    _facadeLists.clear();
    _facadeOf = null;
    _coreOf = null;
  }
}
