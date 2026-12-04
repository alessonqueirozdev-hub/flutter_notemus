// lib/src/layout/positioned_element_bridge.dart
//
// The link between the core's PositionedElement (Offset2D) and the facade's
// (Offset). Not exported: it is how the facade in layout_engine.dart keeps
// ONE facade instance per core instance, so the renderer, the hit-tester and
// the measurement methods of one layout all see the same objects. A separate
// library so the test that proves it can reach it.

// ignore: implementation_imports
import 'package:notemus_core/src/layout/layout_engine.dart' as core;

import '../geometry/flutter_geometry.dart';
import 'layout_engine.dart';

final Expando<core.PositionedElement> _coreTwin = Expando(
  'PositionedElement.core',
);
final Expando<PositionedElement> _facadeTwin = Expando(
  'PositionedElement.facade',
);

/// The core element [e] stands for, created once and then reused.
core.PositionedElement toCore(PositionedElement e) =>
    _coreTwin[e] ??= core.PositionedElement(
      e.element,
      e.position.toOffset2D(),
      system: e.system,
      voiceNumber: e.voiceNumber,
      onset: e.onset,
      measureIndex: e.measureIndex,
      staffBaselineY: e.staffBaselineY,
    );

/// The facade element standing for [c], created once and then reused; it is
/// linked back, so `toCore(fromCore(c))` is [c] itself.
PositionedElement fromCore(core.PositionedElement c) {
  final existing = _facadeTwin[c];
  if (existing != null) return existing;
  final e = PositionedElement(
    c.element,
    c.position.toOffset(),
    system: c.system,
    voiceNumber: c.voiceNumber,
    onset: c.onset,
    measureIndex: c.measureIndex,
    staffBaselineY: c.staffBaselineY,
  );
  _facadeTwin[c] = e;
  _coreTwin[e] = c;
  return e;
}

/// [toCore] over a list.
List<core.PositionedElement> allToCore(List<PositionedElement> elements) => [
  for (final e in elements) toCore(e),
];
