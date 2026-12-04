// lib/src/geometry/flutter_geometry.dart
//
// The Flutter boundary for the core's geometry. package:notemus_core computes
// with Offset2D, Size2D and Rect2D because it cannot see dart:ui; this file
// converts them to and from Flutter's Offset, Size and Rect. A conversion
// copies the doubles, so nothing is rounded on the way across.

import 'dart:ui' show Offset, Rect, Size;

// ignore: implementation_imports
import 'package:notemus_core/src/geometry/geometry.dart';

// ignore: implementation_imports
export 'package:notemus_core/src/geometry/geometry.dart';

/// [Offset2D] → Flutter [Offset].
extension Offset2DToFlutter on Offset2D {
  /// The same offset as a Flutter [Offset].
  Offset toOffset() => Offset(dx, dy);
}

/// Flutter [Offset] → [Offset2D].
extension OffsetToOffset2D on Offset {
  /// The same offset as a core [Offset2D].
  Offset2D toOffset2D() => Offset2D(dx, dy);
}

/// [Size2D] → Flutter [Size].
extension Size2DToFlutter on Size2D {
  /// The same size as a Flutter [Size].
  Size toSize() => Size(width, height);
}

/// Flutter [Size] → [Size2D].
extension SizeToSize2D on Size {
  /// The same size as a core [Size2D].
  Size2D toSize2D() => Size2D(width, height);
}

/// [Rect2D] → Flutter [Rect].
extension Rect2DToFlutter on Rect2D {
  /// The same rectangle as a Flutter [Rect].
  Rect toRect() => Rect.fromLTRB(left, top, right, bottom);
}

/// Flutter [Rect] → [Rect2D].
extension RectToRect2D on Rect {
  /// The same rectangle as a core [Rect2D].
  Rect2D toRect2D() => Rect2D.fromLTRB(left, top, right, bottom);
}
