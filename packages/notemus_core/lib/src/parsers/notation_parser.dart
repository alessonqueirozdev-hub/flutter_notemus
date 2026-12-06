import 'dart:convert';
import 'dart:typed_data';

import '../../core/core.dart';
import 'guitarpro/guitar_pro_parser.dart';
import 'import_guard.dart';
import 'notation_format.dart';
import 'parser_support.dart';

class NotationParser {
  static NotationFormat detectFormat(String source) {
    return detectNotationFormat(source);
  }

  /// Imports one staff from JSON, MusicXML, MEI or Guitar Pro (as Latin-1
  /// text), detecting the format when [format] is omitted.
  ///
  /// Pass [warnings] to receive the importer's diagnostics; see
  /// `MusicXMLParser.parseMusicXML`.
  static Staff parseStaff(
    String source, {
    NotationFormat? format,
    int partIndex = 0,
    int staffIndex = 0,
    List<String>? warnings,
  }) {
    return parseNotationStaff(
      source,
      format: format,
      partIndex: partIndex,
      staffIndex: staffIndex,
      warnings: warnings,
    );
  }

  /// Imports one staff from the bytes of a file in any format the parser
  /// reads: Guitar Pro (binary) is detected from its header, anything else
  /// is decoded as UTF-8 and read like [parseStaff].
  ///
  /// For Guitar Pro, [partIndex] picks the track.
  static Staff parseStaffBytes(
    List<int> bytes, {
    NotationFormat? format,
    int partIndex = 0,
    int staffIndex = 0,
    List<String>? warnings,
  }) => guardImport('notation', () {
    if (format == NotationFormat.guitarPro ||
        (format == null && GuitarProParser.detectFormat(bytes) != null)) {
      return GuitarProParser.parseStaff(
        bytes,
        trackIndex: partIndex,
        warnings: warnings,
      );
    }
    final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    final start =
        data.length >= 3 &&
            data[0] == 0xEF &&
            data[1] == 0xBB &&
            data[2] == 0xBF
        ? 3
        : 0;
    return parseStaff(
      utf8.decode(Uint8List.sublistView(data, start), allowMalformed: true),
      format: format,
      partIndex: partIndex,
      staffIndex: staffIndex,
      warnings: warnings,
    );
  });
}
