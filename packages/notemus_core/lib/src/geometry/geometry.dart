// lib/src/geometry/geometry.dart
//
// Pure-Dart 2D value types for the Flutter-free core. They stand in for
// Flutter's Offset, Size and Rect, which live in dart:ui and so cannot be used
// here. package:flutter_notemus converts at its boundary
// (lib/src/geometry/flutter_geometry.dart).
//
// Every member that exists on the Flutter type uses Flutter's own formula, in
// the same order of operations, so a value computed here and converted is the
// same double, bit for bit, as the one Flutter would have computed. That is
// what keeps the pixel goldens byte-identical across the move. Add a member
// only by copying its Flutter definition.

import 'dart:math' as math;

/// An immutable 2D offset (Flutter's `Offset`, without `dart:ui`).
class Offset2D {
  /// The x component.
  final double dx;

  /// The y component.
  final double dy;

  /// Creates an offset.
  const Offset2D(this.dx, this.dy);

  /// The zero offset.
  static const Offset2D zero = Offset2D(0.0, 0.0);

  /// The magnitude of the offset: `sqrt(dx * dx + dy * dy)`.
  double get distance => math.sqrt(dx * dx + dy * dy);

  /// The square of [distance].
  double get distanceSquared => dx * dx + dy * dy;

  /// The angle of this offset, in radians clockwise from the positive x-axis.
  double get direction => math.atan2(dy, dx);

  /// Returns a new offset translated by [translateX] and [translateY].
  Offset2D translate(double translateX, double translateY) =>
      Offset2D(dx + translateX, dy + translateY);

  /// Returns a new offset scaled by [scaleX] and [scaleY].
  Offset2D scale(double scaleX, double scaleY) =>
      Offset2D(dx * scaleX, dy * scaleY);

  /// Unary negation.
  Offset2D operator -() => Offset2D(-dx, -dy);

  /// Component-wise difference.
  Offset2D operator -(Offset2D other) => Offset2D(dx - other.dx, dy - other.dy);

  /// Component-wise sum.
  Offset2D operator +(Offset2D other) => Offset2D(dx + other.dx, dy + other.dy);

  /// Multiplies both components by [operand].
  Offset2D operator *(double operand) => Offset2D(dx * operand, dy * operand);

  /// Divides both components by [operand].
  Offset2D operator /(double operand) => Offset2D(dx / operand, dy / operand);

  @override
  bool operator ==(Object other) =>
      other is Offset2D && other.dx == dx && other.dy == dy;

  @override
  int get hashCode => Object.hash(dx, dy);

  @override
  String toString() =>
      'Offset2D(${dx.toStringAsFixed(1)}, ${dy.toStringAsFixed(1)})';
}

/// An immutable 2D size (Flutter's `Size`, without `dart:ui`).
class Size2D {
  /// The horizontal extent.
  final double width;

  /// The vertical extent.
  final double height;

  /// Creates a size.
  const Size2D(this.width, this.height);

  /// The empty size.
  static const Size2D zero = Size2D(0.0, 0.0);

  /// Whether this size encloses a non-zero area (negative areas are empty).
  bool get isEmpty => width <= 0.0 || height <= 0.0;

  @override
  bool operator ==(Object other) =>
      other is Size2D && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() =>
      'Size2D(${width.toStringAsFixed(1)}, ${height.toStringAsFixed(1)})';
}

/// An immutable axis-aligned rectangle (Flutter's `Rect`, without `dart:ui`).
class Rect2D {
  /// The offset of the left edge from the x-axis.
  final double left;

  /// The offset of the top edge from the y-axis.
  final double top;

  /// The offset of the right edge from the x-axis.
  final double right;

  /// The offset of the bottom edge from the y-axis.
  final double bottom;

  /// Constructs a rectangle from its left, top, right and bottom edges.
  const Rect2D.fromLTRB(this.left, this.top, this.right, this.bottom);

  /// Constructs a rectangle from its left and top edges, width and height.
  const Rect2D.fromLTWH(double left, double top, double width, double height)
    : this.fromLTRB(left, top, left + width, top + height);

  /// Constructs the smallest rectangle that encloses both points.
  Rect2D.fromPoints(Offset2D a, Offset2D b)
    : this.fromLTRB(
        math.min(a.dx, b.dx),
        math.min(a.dy, b.dy),
        math.max(a.dx, b.dx),
        math.max(a.dy, b.dy),
      );

  /// A rectangle with left, top, right and bottom edges all at zero.
  static const Rect2D zero = Rect2D.fromLTRB(0.0, 0.0, 0.0, 0.0);

  /// The distance between the left and right edges.
  double get width => right - left;

  /// The distance between the top and bottom edges.
  double get height => bottom - top;

  /// The distance between the upper-left corner and the lower-right corner.
  Size2D get size => Size2D(width, height);

  /// Whether this rectangle encloses a non-zero area.
  bool get isEmpty => left >= right || top >= bottom;

  /// The upper-left corner.
  Offset2D get topLeft => Offset2D(left, top);

  /// The lower-right corner.
  Offset2D get bottomRight => Offset2D(right, bottom);

  /// The center point.
  Offset2D get center => Offset2D(left + width / 2.0, top + height / 2.0);

  /// Returns a new rectangle translated by [offset].
  Rect2D shift(Offset2D offset) => Rect2D.fromLTRB(
    left + offset.dx,
    top + offset.dy,
    right + offset.dx,
    bottom + offset.dy,
  );

  /// Returns a new rectangle translated by [translateX] and [translateY].
  Rect2D translate(double translateX, double translateY) => Rect2D.fromLTRB(
    left + translateX,
    top + translateY,
    right + translateX,
    bottom + translateY,
  );

  /// Returns a new rectangle with edges moved outwards by [delta].
  Rect2D inflate(double delta) =>
      Rect2D.fromLTRB(left - delta, top - delta, right + delta, bottom + delta);

  /// Returns a new rectangle with edges moved inwards by [delta].
  Rect2D deflate(double delta) => inflate(-delta);

  /// The intersection of this rectangle and [other], which may be empty.
  Rect2D intersect(Rect2D other) => Rect2D.fromLTRB(
    math.max(left, other.left),
    math.max(top, other.top),
    math.min(right, other.right),
    math.min(bottom, other.bottom),
  );

  /// The smallest rectangle containing both this one and [other].
  Rect2D expandToInclude(Rect2D other) => Rect2D.fromLTRB(
    math.min(left, other.left),
    math.min(top, other.top),
    math.max(right, other.right),
    math.max(bottom, other.bottom),
  );

  /// Whether [other] has a non-zero area of overlap with this rectangle.
  bool overlaps(Rect2D other) {
    if (right <= other.left || other.right <= left) {
      return false;
    }
    if (bottom <= other.top || other.bottom <= top) {
      return false;
    }
    return true;
  }

  /// Whether [offset] lies inside this rectangle (left/top inclusive,
  /// right/bottom exclusive).
  bool contains(Offset2D offset) =>
      offset.dx >= left &&
      offset.dx < right &&
      offset.dy >= top &&
      offset.dy < bottom;

  @override
  bool operator ==(Object other) =>
      other is Rect2D &&
      other.left == left &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  @override
  String toString() =>
      'Rect2D.fromLTRB(${left.toStringAsFixed(1)}, ${top.toStringAsFixed(1)}, '
      '${right.toStringAsFixed(1)}, ${bottom.toStringAsFixed(1)})';
}
