// lib/src/parsers/notation_converter.dart
// One entry point that converts between every format the core reads/writes.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../core/core.dart';
import '../midi/midi_file_writer.dart';
import '../midi/midi_mapper.dart';
import 'abc_exporter.dart';
import 'abc_parser.dart';
import 'guitarpro/guitar_pro_exporter.dart';
import 'guitarpro/guitar_pro_parser.dart';
import 'json_parser.dart';
import 'kern_exporter.dart';
import 'kern_parser.dart';
import 'lilypond_exporter.dart';
import 'lilypond_parser.dart';
import 'mei_exporter.dart';
import 'mei_parser.dart';
import 'musescore_exporter.dart';
import 'musescore_parser.dart';
import 'musicxml_parser.dart';

/// A file format [NotationConverter] can read, write, or both.
enum NotationFileFormat {
  /// Uncompressed MusicXML (`.musicxml`, `.xml`). Read and written.
  musicXml(canRead: true, canWrite: true, extensions: ['musicxml', 'xml']),

  /// Compressed MusicXML (`.mxl`). Read and written.
  mxl(canRead: true, canWrite: true, extensions: ['mxl']),

  /// MEI 5 (`.mei`). Read and written.
  mei(canRead: true, canWrite: true, extensions: ['mei']),

  /// Uncompressed MuseScore (`.mscx`): read from MuseScore 2, 3 and 4,
  /// written as MuseScore 4. Read and written.
  mscx(canRead: true, canWrite: true, extensions: ['mscx']),

  /// Compressed MuseScore (`.mscz`), MuseScore's own file format. Read and
  /// written.
  mscz(canRead: true, canWrite: true, extensions: ['mscz']),

  /// The Notemus JSON format (`.json`). Read and written.
  json(canRead: true, canWrite: true, extensions: ['json']),

  /// ABC 2.1 (`.abc`). Read (the first tune) and written.
  abc(canRead: true, canWrite: true, extensions: ['abc']),

  /// Humdrum `**kern` (`.krn`). Read and written.
  humdrum(canRead: true, canWrite: true, extensions: ['krn', 'kern']),

  /// LilyPond input (`.ly`): a documented subset is read, every model
  /// element LilyPond can hold is written.
  lilyPond(canRead: true, canWrite: true, extensions: ['ly', 'ily']),

  /// Standard MIDI file (`.mid`, `.midi`). Written only.
  midi(canRead: false, canWrite: true, extensions: ['mid', 'midi']),

  /// Guitar Pro: `.gp3`, `.gp4`, `.gp5`, `.gpx` and `.gp` are read (the
  /// version is detected from the file); written as `.gp` (Guitar Pro 7/8).
  guitarPro(
    canRead: true,
    canWrite: true,
    extensions: ['gp', 'gp3', 'gp4', 'gp5', 'gpx'],
  );

  const NotationFileFormat({
    required this.canRead,
    required this.canWrite,
    required this.extensions,
  });

  /// Whether [NotationConverter.read] accepts this format.
  final bool canRead;

  /// Whether [NotationConverter.write] produces this format.
  final bool canWrite;

  /// File extensions, without the dot, lower case.
  final List<String> extensions;

  /// The format of a file name or extension (`score.mxl`, `.mei`, `mid`), or
  /// null when it is not one of these.
  static NotationFileFormat? fromExtension(String nameOrExtension) {
    final dot = nameOrExtension.lastIndexOf('.');
    final extension =
        (dot < 0 ? nameOrExtension : nameOrExtension.substring(dot + 1))
            .toLowerCase();
    for (final format in values) {
      if (format.extensions.contains(extension)) return format;
    }
    return null;
  }
}

/// Converts scores between the formats the core reads and writes: MusicXML,
/// `.mxl`, MEI, MuseScore (`.mscx`, `.mscz`), ABC, Humdrum `**kern`, JSON
/// and Guitar Pro in both directions, and MIDI out.
///
/// Pure Dart and byte based, with no file system access, so the same call
/// backs a command-line tool, a server or a web worker:
///
/// ```dart
/// final mei = NotationConverter.convert(
///   mxlBytes,
///   NotationFileFormat.mxl,
///   NotationFileFormat.mei,
/// );
/// ```
class NotationConverter {
  NotationConverter._();

  /// Reads [input] as [inputFormat] and writes it as [outputFormat].
  ///
  /// Throws [UnsupportedError] when [inputFormat] cannot be read or
  /// [outputFormat] cannot be written, and [FormatException] when the input
  /// is malformed. Pass [warnings] to collect what the importer and the
  /// exporter had to drop.
  static Uint8List convert(
    List<int> input,
    NotationFileFormat inputFormat,
    NotationFileFormat outputFormat, {
    List<String>? warnings,
  }) => write(
    read(input, inputFormat, warnings: warnings),
    outputFormat,
    warnings: warnings,
  );

  /// Reads a whole [Score] from [input].
  static Score read(
    List<int> input,
    NotationFileFormat format, {
    List<String>? warnings,
  }) {
    final bytes = input is Uint8List ? input : Uint8List.fromList(input);
    switch (format) {
      case NotationFileFormat.musicXml:
      case NotationFileFormat.mxl:
        return MusicXMLParser.scoreFromBytes(bytes, warnings: warnings);
      case NotationFileFormat.mei:
        return MEIParser.scoreFromMei(_text(bytes), warnings: warnings);
      case NotationFileFormat.mscx:
      case NotationFileFormat.mscz:
        return MuseScoreParser.scoreFromBytes(bytes, warnings: warnings);
      case NotationFileFormat.json:
        return _scoreFromJson(_text(bytes), warnings);
      case NotationFileFormat.abc:
        return AbcParser.scoreFromAbc(_text(bytes), warnings: warnings);
      case NotationFileFormat.humdrum:
        return KernParser.scoreFromKern(_text(bytes), warnings: warnings);
      case NotationFileFormat.lilyPond:
        return LilyPondParser.scoreFromLilyPond(
          _text(bytes),
          warnings: warnings,
        );
      case NotationFileFormat.midi:
        throw UnsupportedError('MIDI files cannot be read, only written.');
      case NotationFileFormat.guitarPro:
        return GuitarProParser.scoreFromBytes(bytes, warnings: warnings);
    }
  }

  /// Writes [score] as [format].
  static Uint8List write(
    Score score,
    NotationFileFormat format, {
    List<String>? warnings,
  }) {
    switch (format) {
      case NotationFileFormat.musicXml:
        return _utf8(MusicXMLParser.scoreToMusicXML(score));
      case NotationFileFormat.mxl:
        return _mxl(MusicXMLParser.scoreToMusicXML(score));
      case NotationFileFormat.mei:
        return _utf8(MeiExporter.scoreToMei(score, warnings: warnings));
      case NotationFileFormat.mscx:
        return _utf8(MuseScoreExporter.scoreToMscx(score, warnings: warnings));
      case NotationFileFormat.mscz:
        return MuseScoreExporter.scoreToMscz(score, warnings: warnings);
      case NotationFileFormat.json:
        return _utf8(JsonMusicParser.scoreToJson(score));
      case NotationFileFormat.abc:
        return _utf8(AbcExporter.scoreToAbc(score, warnings: warnings));
      case NotationFileFormat.humdrum:
        return _utf8(KernExporter.scoreToKern(score, warnings: warnings));
      case NotationFileFormat.lilyPond:
        return _utf8(
          LilyPondExporter.scoreToLilyPond(score, warnings: warnings),
        );
      case NotationFileFormat.midi:
        final sequence = MidiMapper.fromScore(score);
        warnings?.addAll(sequence.warnings);
        return MidiFileWriter.write(sequence);
      case NotationFileFormat.guitarPro:
        return GuitarProExporter.scoreToGp(score, warnings: warnings);
    }
  }

  static String _text(Uint8List bytes) {
    // A UTF-8 byte-order mark is not part of the document.
    final start =
        bytes.length >= 3 &&
            bytes[0] == 0xEF &&
            bytes[1] == 0xBB &&
            bytes[2] == 0xBF
        ? 3
        : 0;
    return utf8.decode(bytes.sublist(start));
  }

  static Uint8List _utf8(String text) => Uint8List.fromList(utf8.encode(text));

  /// A `.mxl` archive: the `mimetype` entry first and stored, then the
  /// container and the score.
  static Uint8List _mxl(String musicXml) {
    final archive = Archive()
      ..addFile(
        ArchiveFile.string('mimetype', 'application/vnd.recordare.musicxml')
          ..compression = CompressionType.none,
      )
      ..addFile(
        ArchiveFile.string(
          'META-INF/container.xml',
          '<?xml version="1.0" encoding="UTF-8"?>\n'
              '<container><rootfiles>'
              '<rootfile full-path="score.musicxml" '
              'media-type="application/vnd.recordare.musicxml+xml"/>'
              '</rootfiles></container>\n',
        ),
      )
      ..addFile(ArchiveFile.string('score.musicxml', musicXml));
    return ZipEncoder().encodeBytes(archive);
  }

  /// Every staff of a JSON document, in the layout `scoreToJson` writes
  /// (`{"title", "composer", "staves": [...]}`) or any single-staff layout
  /// `JsonMusicParser.parseStaff` accepts.
  static Score _scoreFromJson(String source, List<String>? warnings) {
    final decoded = jsonDecode(source);
    var count = 1;
    String? title;
    String? composer;
    if (decoded is Map) {
      final staves = decoded['staves'];
      if (staves is List && staves.isNotEmpty) count = staves.length;
      title = decoded['title'] is String ? decoded['title'] as String : null;
      composer = decoded['composer'] is String
          ? decoded['composer'] as String
          : null;
    }
    final staves = <Staff>[
      for (var i = 0; i < count; i++)
        JsonMusicParser.parseStaff(source, staffIndex: i, warnings: warnings),
    ];
    return Score(
      title: title,
      composer: composer,
      // JSON keeps no grouping, so the staves come back as one plain group.
      staffGroups: [StaffGroup(staves: staves)],
    );
  }
}
