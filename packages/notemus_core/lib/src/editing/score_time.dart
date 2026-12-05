// An exact musical time: a rational number of whole notes.

/// An exact position or length in a score, measured in whole notes.
///
/// The music model stores durations as `double`s, which is exact for plain
/// and dotted values (they are dyadic fractions) but not for tuplets: a
/// triplet eighth is 1/12 of a whole note, and three of them added as doubles
/// do not come back to exactly 1/4. The editor compares positions constantly
/// ("does this note end on the barline?"), so it keeps time as a reduced
/// fraction and never rounds.
///
/// ```dart
/// final triplet = ScoreTime(1, 12);
/// assert(triplet * 3 == ScoreTime.quarter);
/// ```
class ScoreTime implements Comparable<ScoreTime> {
  /// The numerator of the reduced fraction. Carries the sign.
  final int numerator;

  /// The denominator of the reduced fraction. Always positive.
  final int denominator;

  const ScoreTime._(this.numerator, this.denominator);

  /// Creates the fraction [numerator]/[denominator], reduced.
  factory ScoreTime(int numerator, [int denominator = 1]) {
    if (denominator == 0) {
      throw ArgumentError.value(denominator, 'denominator', 'must not be 0');
    }
    if (denominator < 0) {
      numerator = -numerator;
      denominator = -denominator;
    }
    final g = _gcd(numerator.abs(), denominator);
    return ScoreTime._(numerator ~/ g, denominator ~/ g);
  }

  /// Zero.
  static const ScoreTime zero = ScoreTime._(0, 1);

  /// A whole note.
  static const ScoreTime whole = ScoreTime._(1, 1);

  /// A half note.
  static const ScoreTime half = ScoreTime._(1, 2);

  /// A quarter note.
  static const ScoreTime quarter = ScoreTime._(1, 4);

  /// An eighth note.
  static const ScoreTime eighth = ScoreTime._(1, 8);

  /// The closest fraction to [value] whose denominator divides
  /// [maxDenominator]. Used to read the `double` durations of the model;
  /// 3 × 2^10 covers every dyadic value down to 1/1024 and triplets of them.
  factory ScoreTime.fromDouble(double value, {int maxDenominator = 3072}) {
    return ScoreTime((value * maxDenominator).round(), maxDenominator);
  }

  static int _gcd(int a, int b) {
    while (b != 0) {
      final t = a % b;
      a = b;
      b = t;
    }
    return a == 0 ? 1 : a;
  }

  /// The value as a `double`, as the music model stores durations.
  double toDouble() => numerator / denominator;

  /// Whether this is exactly zero.
  bool get isZero => numerator == 0;

  /// Whether this is strictly greater than zero.
  bool get isPositive => numerator > 0;

  /// Whether this is strictly less than zero.
  bool get isNegative => numerator < 0;

  /// Whether the denominator is a power of two, i.e. the length can be
  /// written with plain and dotted note values, without a tuplet.
  bool get isDyadic => denominator & (denominator - 1) == 0;

  ScoreTime operator +(ScoreTime other) => ScoreTime(
    numerator * other.denominator + other.numerator * denominator,
    denominator * other.denominator,
  );

  ScoreTime operator -(ScoreTime other) => ScoreTime(
    numerator * other.denominator - other.numerator * denominator,
    denominator * other.denominator,
  );

  ScoreTime operator -() => ScoreTime._(-numerator, denominator);

  /// Multiplies by an integer.
  ScoreTime operator *(int factor) =>
      ScoreTime(numerator * factor, denominator);

  /// Multiplies by another fraction.
  ScoreTime times(ScoreTime other) =>
      ScoreTime(numerator * other.numerator, denominator * other.denominator);

  /// Divides by another fraction.
  ScoreTime dividedBy(ScoreTime other) {
    if (other.isZero) throw ArgumentError('division by zero');
    return ScoreTime(
      numerator * other.denominator,
      denominator * other.numerator,
    );
  }

  /// Whether this is a whole multiple of [unit].
  bool isMultipleOf(ScoreTime unit) {
    if (unit.isZero) return isZero;
    final q = dividedBy(unit);
    return q.denominator == 1;
  }

  bool operator <(ScoreTime other) => compareTo(other) < 0;
  bool operator <=(ScoreTime other) => compareTo(other) <= 0;
  bool operator >(ScoreTime other) => compareTo(other) > 0;
  bool operator >=(ScoreTime other) => compareTo(other) >= 0;

  /// The smaller of this and [other].
  ScoreTime min(ScoreTime other) => this <= other ? this : other;

  /// The larger of this and [other].
  ScoreTime max(ScoreTime other) => this >= other ? this : other;

  @override
  int compareTo(ScoreTime other) =>
      (numerator * other.denominator).compareTo(other.numerator * denominator);

  @override
  bool operator ==(Object other) =>
      other is ScoreTime &&
      other.numerator == numerator &&
      other.denominator == denominator;

  @override
  int get hashCode => Object.hash(numerator, denominator);

  @override
  String toString() =>
      denominator == 1 ? '$numerator' : '$numerator/$denominator';
}
