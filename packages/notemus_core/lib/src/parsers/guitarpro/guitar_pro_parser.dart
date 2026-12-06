// lib/src/parsers/guitarpro/guitar_pro_parser.dart
//
// Public entry point of the Guitar Pro importer.

import 'dart:typed_data';

import '../../../core/core.dart';
import '../import_guard.dart';
import 'gp_binary_reader.dart';
import 'gp_song.dart';
import 'gp_to_score.dart';

/// The Guitar Pro file formats.
enum GuitarProFormat {
  /// Guitar Pro 3 (`.gp3`), binary.
  gp3,

  /// Guitar Pro 4 (`.gp4`), binary.
  gp4,

  /// Guitar Pro 5 (`.gp5`), binary.
  gp5,

  /// Guitar Pro 6 (`.gpx`): GPIF XML in a BCFZ/BCFS container.
  gpx,

  /// Guitar Pro 7 and 8 (`.gp`): GPIF XML in a ZIP archive.
  gp,
}

/// Reads Guitar Pro files into the notemus model.
///
/// Every track becomes a tablature staff with its tuning and capo; pass
/// `withNotation: true` to get, per track, a notation staff and the
/// tablature staff linked to it (`Staff.toTablature`), grouped together.
///
/// ```dart
/// final score = GuitarProParser.scoreFromBytes(File('song.gp5').readAsBytesSync());
/// final tab = score.allStaves.first; // tab.tabTuning, tab.capo, frets...
/// ```
///
/// Like every importer in the package it returns a result or throws a
/// [FormatException]; see `ImportLimits`.
abstract final class GuitarProParser {
  /// The Guitar Pro format of [bytes], or null when they are not one.
  static GuitarProFormat? detectFormat(List<int> bytes) {
    final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    final version = gpBinaryVersionString(data);
    if (version != null) {
      final match = RegExp(r'[vL](\d)\.').firstMatch(version);
      return switch (match?.group(1)) {
        '3' => GuitarProFormat.gp3,
        '4' => GuitarProFormat.gp4,
        '5' => GuitarProFormat.gp5,
        _ => null,
      };
    }
    if (data.length >= 4) {
      final magic = String.fromCharCodes(data.sublist(0, 4));
      if (magic == 'BCFZ' || magic == 'BCFS') return GuitarProFormat.gpx;
    }
    return null;
  }

  /// Reads every track of a Guitar Pro file.
  static Score scoreFromBytes(
    List<int> bytes, {
    bool withNotation = false,
    List<String>? warnings,
    ImportLimits limits = ImportLimits.defaults,
  }) => guardImport('Guitar Pro', () {
    final song = readGpSong(bytes, warnings: warnings, limits: limits);
    return gpSongToScore(song, withNotation: withNotation, warnings: warnings);
  });

  /// One track of a Guitar Pro file as a single staff: its tablature staff,
  /// or its notation staff with `withNotation: true`.
  static Staff parseStaff(
    List<int> bytes, {
    int trackIndex = 0,
    bool withNotation = false,
    List<String>? warnings,
  }) => guardImport('Guitar Pro', () {
    final score = scoreFromBytes(
      bytes,
      withNotation: withNotation,
      warnings: warnings,
    );
    final groups = score.staffGroups;
    final index = trackIndex.clamp(0, groups.length - 1);
    return groups[index].staves.first;
  });
}

/// The intermediate reading of [bytes]. Not exported from the package.
GpSong readGpSong(
  List<int> bytes, {
  List<String>? warnings,
  ImportLimits limits = ImportLimits.defaults,
}) {
  final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  checkInputLength(data.length, 'Guitar Pro', limits);
  final format = GuitarProParser.detectFormat(data);
  switch (format) {
    case GuitarProFormat.gp3:
    case GuitarProFormat.gp4:
    case GuitarProFormat.gp5:
      return GpBinaryReader(data, warnings: warnings).read();
    case GuitarProFormat.gpx:
    case GuitarProFormat.gp:
      throw const FormatException(
        'Guitar Pro 6-8 files (.gpx, .gp) are not supported yet.',
      );
    case null:
      throw const FormatException(
        'Not a Guitar Pro file: expected a GP3-GP5 header.',
      );
  }
}
