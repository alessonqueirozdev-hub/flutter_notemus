// lib/src/layout/bounding_box.dart
//
// The hierarchical bounding box moved to package:notemus_core, which has no
// Flutter dependency, so it no longer converts to Flutter's geometry types by
// itself. The conversions live here, at the Flutter boundary, as extensions:
//
//   point.toOffset()           offset.toPointF2D()   (was PointF2D.fromOffset)
//   size.toSize()              size.toSizeF2D()      (was SizeF2D.fromSize)
//   box.toRect()               rect.toBoundingBox()  (was BoundingBox.fromRect)
//   box.toRectWithMargin()
//   box.setFromRect(rect)
//
// The instance calls are unchanged for any library that imports this one.

import 'package:flutter/widgets.dart';
// ignore: implementation_imports
import 'package:notemus_core/src/layout/bounding_box.dart';

// ignore: implementation_imports
export 'package:notemus_core/src/layout/bounding_box.dart';

/// Converts a [PointF2D] to Flutter's [Offset].
extension PointF2DFlutter on PointF2D {
  /// Converts for Offset
  Offset toOffset() => Offset(x, y);
}

/// Converts a Flutter [Offset] to a [PointF2D].
extension OffsetToPointF2D on Offset {
  /// Creates a [PointF2D] from this offset (was `PointF2D.fromOffset`).
  PointF2D toPointF2D() => PointF2D(dx, dy);
}

/// Converts a [SizeF2D] to Flutter's [Size].
extension SizeF2DFlutter on SizeF2D {
  /// Converts for Size
  Size toSize() => Size(width, height);
}

/// Converts a Flutter [Size] to a [SizeF2D].
extension SizeToSizeF2D on Size {
  /// Creates a [SizeF2D] from this size (was `SizeF2D.fromSize`).
  SizeF2D toSizeF2D() => SizeF2D(width, height);
}

/// Flutter [Rect] conversions for [BoundingBox].
extension BoundingBoxFlutter on BoundingBox {
  /// Converts for Rect (absoluto)
  Rect toRect() {
    return Rect.fromLTRB(
      absolutePosition.x + borderLeft,
      absolutePosition.y + borderTop,
      absolutePosition.x + borderRight,
      absolutePosition.y + borderBottom,
    );
  }

  /// Converts for Rect with margin (absoluto)
  Rect toRectWithMargin() {
    return Rect.fromLTRB(
      absolutePosition.x + borderMarginLeft,
      absolutePosition.y + borderMarginTop,
      absolutePosition.x + borderMarginRight,
      absolutePosition.y + borderMarginBottom,
    );
  }

  /// Define o bounding box from a Rect
  void setFromRect(Rect rect) {
    borderLeft = rect.left;
    borderRight = rect.right;
    borderTop = rect.top;
    borderBottom = rect.bottom;
    size.width = rect.width;
    size.height = rect.height;
  }
}

/// Converts a Flutter [Rect] to a [BoundingBox].
extension RectToBoundingBox on Rect {
  /// Creates a [BoundingBox] from this rect (was `BoundingBox.fromRect`).
  BoundingBox toBoundingBox() {
    final box = BoundingBox();
    box.relativePosition = PointF2D(left, top);
    box.size = SizeF2D(width, height);
    box.borderLeft = 0;
    box.borderRight = width;
    box.borderTop = 0;
    box.borderBottom = height;
    return box;
  }
}
