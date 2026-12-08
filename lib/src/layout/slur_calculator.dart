// lib/src/layout/slur_calculator.dart
//
// Moved to package:notemus_core, which has no Flutter dependency. Re-exported
// here so existing imports of this path keep working. The calculator now works
// in the core's Offset2D; the Flutter conversions come with this import (see
// lib/src/geometry/flutter_geometry.dart), and so does the one member that
// needs dart:ui, `CubicBezierCurve.toPath()`, as an extension.

import 'dart:ui' show Path;

// ignore: implementation_imports
import 'package:notemus_core/src/layout/slur_calculator.dart';
import '../export/display_list_canvas.dart';

export '../geometry/flutter_geometry.dart';
// ignore: implementation_imports
export 'package:notemus_core/src/layout/slur_calculator.dart';

/// Flutter [Path] for a [CubicBezierCurve].
extension CubicBezierCurveToPath on CubicBezierCurve {
  /// Converts for Path of the Flutter (for Rendering)
  Path toPath() {
    final path = newPath();
    path.moveTo(p0.dx, p0.dy);
    path.cubicTo(p1.dx, p1.dy, p2.dx, p2.dy, p3.dx, p3.dy);
    return path;
  }
}
