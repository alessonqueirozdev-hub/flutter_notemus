// lib/src/parsers/guitarpro/guitar_pro_parser.dart
//
// Public entry point of the Guitar Pro importer.

import 'dart:convert';
import 'dart:typed_data';

import '../../../core/core.dart';
import '../import_guard.dart';
import '../musicxml_container.dart';
import 'gp_binary_reader.dart';
import 'gp_song.dart';
import 'gp_to_score.dart';
import 'gpif_reader.dart';
import 'gpx_container.dart';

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
    // A ZIP is a `.gp` when it holds Content/score.gpif (an `.mxl` does not).
    if (isCompressedMusicXml(data) && _contains(data, _gpifEntryName)) {
      return GuitarProFormat.gp;
    }
    return null;
  }

  static final List<int> _gpifEntryName = ascii.encode('Content/score.gpif');

  static bool _contains(Uint8List data, List<int> needle) {
    final first = needle.first;
    for (var i = data.indexOf(first); i >= 0; i = data.indexOf(first, i + 1)) {
      if (i + needle.length > data.length) return false;
      var match = true;
      for (var k = 1; k < needle.length; k++) {
        if (data[i + k] != needle[k]) {
          match = false;
          break;
        }
      }
      if (match) return true;
    }
    return false;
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
      final gpif = readGpxFiles(data, limits: limits)['score.gpif'];
      if (gpif == null) {
        throw const FormatException('GPX file holds no score.gpif.');
      }
      return readGpif(
        _utf8(gpif),
        kind: GpFileKind.gpx,
        warnings: warnings,
        limits: limits,
      );
    case GuitarProFormat.gp:
      final gpif = readZipEntry(
        data,
        'Content/score.gpif',
        limits: limits,
        format: 'Guitar Pro .gp',
      );
      if (gpif == null) {
        throw const FormatException('.gp archive holds no Content/score.gpif.');
      }
      return readGpif(
        _utf8(gpif),
        kind: GpFileKind.gp,
        warnings: warnings,
        limits: limits,
      );
    case null:
      throw const FormatException(
        'Not a Guitar Pro file: expected a GP3-GP5 header, a GPX container '
        'or a .gp archive.',
      );
  }
}

String _utf8(Uint8List bytes) {
  final start =
      bytes.length >= 3 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF
      ? 3
      : 0;
  // GPIF is UTF-8; a stray invalid byte should not lose the whole song.
  return utf8.decode(Uint8List.sublistView(bytes, start), allowMalformed: true);
}
