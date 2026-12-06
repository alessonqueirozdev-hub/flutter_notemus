// lib/src/parsers/guitarpro/guitar_pro_exporter.dart
//
// Public entry point of the Guitar Pro writer: `.gp` (Guitar Pro 7/8).

import 'dart:typed_data';

import '../../../core/core.dart';
import 'gpif_writer.dart';
import 'score_to_gp.dart';

/// Writes scores as Guitar Pro 7/8 files (`.gp`: GPIF XML in a ZIP archive).
///
/// Each tablature staff becomes a track with its tuning and capo; a staff
/// group's other staves are taken as the notation linked to its tab staff.
/// A staff that is not tablature becomes a track of its own, its notes placed
/// on strings by `TabFretting`. What GPIF cannot hold is reported through
/// [warnings] (see the README for the list).
///
/// `GuitarProParser.scoreFromBytes` reads the result back to the same model.
abstract final class GuitarProExporter {
  /// [score] as the bytes of a `.gp` file.
  static Uint8List scoreToGp(Score score, {List<String>? warnings}) {
    final song = scoreToGpSong(score, warnings: warnings);
    return gpArchive(gpifFromSong(song), song.tracks.length);
  }

  /// [score] as a GPIF document, the `Content/score.gpif` of a `.gp` file.
  static String scoreToGpif(Score score, {List<String>? warnings}) =>
      gpifFromSong(scoreToGpSong(score, warnings: warnings));
}
