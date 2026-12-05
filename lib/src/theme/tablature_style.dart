// lib/src/theme/tablature_style.dart

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/painting.dart';

/// How a tablature staff is drawn. Part of `MusicScoreTheme.tablature`.
///
/// ```dart
/// MusicScore(
///   staff: tabStaff,
///   theme: const MusicScoreTheme(
///     tablature: TablatureStyle(showRhythm: false), // "tab only"
///   ),
/// )
/// ```
@immutable
class TablatureStyle {
  /// Distance between two string lines, in staff spaces of the score.
  ///
  /// 1.5 is the usual engraving value: wide enough for a two-digit fret to sit
  /// on its line with the line knocked out behind it.
  final double lineSpacing;

  /// Draw the rhythm (stems, flags and beams) below the staff. False gives
  /// "tab only": fret numbers and techniques, no durations.
  final bool showRhythm;

  /// Draw rests on the tablature staff. Ignored when [showRhythm] is false,
  /// since a rest without rhythm carries nothing.
  final bool showRests;

  /// Draw time signatures on the tablature staff.
  final bool showTimeSignature;

  /// Length of a rhythm stem below the staff, in staff spaces.
  final double stemLength;

  /// Height of the fret digits, as a fraction of [lineSpacing]. The default
  /// leaves a little air between a fret and the lines above and below it.
  final double fretSize;

  /// Base style for fret numbers and technique labels. Its family (when set)
  /// is used; size and colour are decided by the staff.
  final TextStyle? textStyle;

  const TablatureStyle({
    this.lineSpacing = 1.5,
    this.showRhythm = true,
    this.showRests = true,
    this.showTimeSignature = true,
    this.stemLength = 2.5,
    this.fretSize = 0.62,
    this.textStyle,
  }) : assert(lineSpacing > 0),
       assert(stemLength >= 0),
       assert(fretSize > 0);

  /// A copy with the given fields replaced.
  TablatureStyle copyWith({
    double? lineSpacing,
    bool? showRhythm,
    bool? showRests,
    bool? showTimeSignature,
    double? stemLength,
    double? fretSize,
    TextStyle? textStyle,
  }) => TablatureStyle(
    lineSpacing: lineSpacing ?? this.lineSpacing,
    showRhythm: showRhythm ?? this.showRhythm,
    showRests: showRests ?? this.showRests,
    showTimeSignature: showTimeSignature ?? this.showTimeSignature,
    stemLength: stemLength ?? this.stemLength,
    fretSize: fretSize ?? this.fretSize,
    textStyle: textStyle ?? this.textStyle,
  );

  @override
  bool operator ==(Object other) =>
      other is TablatureStyle &&
      other.lineSpacing == lineSpacing &&
      other.showRhythm == showRhythm &&
      other.showRests == showRests &&
      other.showTimeSignature == showTimeSignature &&
      other.stemLength == stemLength &&
      other.fretSize == fretSize &&
      other.textStyle == textStyle;

  @override
  int get hashCode => Object.hash(
    lineSpacing,
    showRhythm,
    showRests,
    showTimeSignature,
    stemLength,
    fretSize,
    textStyle,
  );
}
