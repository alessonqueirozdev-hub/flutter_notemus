// lib/src/parsers/musicxml_container.dart
//
// Compressed MusicXML (`.mxl`) is the format MuseScore, Finale, Sibelius and
// Dorico save and share by default: a ZIP archive whose
// `META-INF/container.xml` names the score file inside it. Every importer here
// took a String, so a `.mxl` could not be opened at all without unpacking it by
// hand first.
//
// Ported from @zamvar's fork (`codex/note-tap`, `NotemusDocument.fromBytes`).

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'import_guard.dart';

/// Decodes the bytes of a MusicXML file — compressed `.mxl` or plain
/// `.musicxml` / `.xml` — into the MusicXML text the importers read.
///
/// A ZIP signature selects the `.mxl` path: the score is the `rootfile` named
/// by `META-INF/container.xml`, or, only when an archive has no container at
/// all, its first `.xml` / `.musicxml` entry outside `META-INF/`. Plain bytes are
/// decoded as UTF-8, or as UTF-16 when they start with a UTF-16 byte-order
/// mark; a leading UTF-8 BOM is dropped.
///
/// Throws a [FormatException] for a corrupt archive, a container that names no
/// rootfile or one the archive does not hold, an archive with no score, or
/// text that is not valid UTF-8/UTF-16; an [ImportLimitException] for input
/// beyond [limits] (a zip bomb among them).
String decodeMusicXmlBytes(
  List<int> bytes, {
  ImportLimits limits = ImportLimits.defaults,
}) => guardImport('MusicXML bytes', () {
  checkInputLength(bytes.length, 'MusicXML file', limits);
  if (isCompressedMusicXml(bytes)) return _extractScore(bytes, limits);
  return _decodeText(bytes);
});

/// Whether [bytes] start with a ZIP signature, i.e. are a `.mxl` container
/// rather than plain MusicXML text.
bool isCompressedMusicXml(List<int> bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x50 &&
    bytes[1] == 0x4b &&
    ((bytes[2] == 0x03 && bytes[3] == 0x04) ||
        (bytes[2] == 0x05 && bytes[3] == 0x06) ||
        (bytes[2] == 0x07 && bytes[3] == 0x08));

/// A ZIP container opened for import under [ImportLimits]: the entry count
/// is checked when it is opened, and each entry is inflated only when it is
/// read, by the same size- and ratio-capped inflater the `.mxl` importer uses
/// (see [_readEntry]). Shared by every container format the core reads
/// (`.mxl`, MuseScore `.mscz`), so none of them carries its own unzip code.
class GuardedZipArchive {
  GuardedZipArchive._(this._files, this._limits, this._label);

  /// Opens [bytes] as a ZIP archive. [label] names the format in messages
  /// (`MXL`, `MSCZ`).
  ///
  /// Throws a [FormatException] for bytes that are not a readable archive,
  /// and an [ImportLimitException] for one with more entries than
  /// [ImportLimits.maxArchiveEntries].
  factory GuardedZipArchive.open(
    List<int> bytes, {
    required String label,
    ImportLimits limits = ImportLimits.defaults,
  }) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } on Object catch (error) {
      throw FormatException('Invalid $label archive: $error');
    }
    if (archive.length > limits.maxArchiveEntries) {
      throw ImportLimitException(
        'maxArchiveEntries',
        archive.length,
        limits.maxArchiveEntries,
        '$label archive entry count',
      );
    }
    final files = <String, ArchiveFile>{};
    for (final file in archive.where((entry) => entry.isFile)) {
      files[_normalizePath(file.name)] = file;
    }
    return GuardedZipArchive._(files, limits, label);
  }

  final Map<String, ArchiveFile> _files;
  final ImportLimits _limits;
  final String _label;

  /// The normalised paths of the files in the archive, in archive order.
  Iterable<String> get paths => _files.keys;

  /// The stored path matching [path] (normalised, ASCII case-insensitive), or
  /// null when the archive has no such file.
  String? find(String path) {
    final wanted = _normalizePath(path);
    if (_files.containsKey(wanted)) return wanted;
    final lower = wanted.toLowerCase();
    for (final key in _files.keys) {
      if (key.toLowerCase() == lower) return key;
    }
    return null;
  }

  /// The bytes of the file at [path] (as returned by [paths] or [find]).
  Uint8List read(String path) {
    final file = _files[path];
    if (file == null) {
      throw FormatException('$_label archive has no entry "$path".');
    }
    return _readEntry(file, _limits, _label);
  }

  /// The file at [path] decoded as UTF-8 (or UTF-16 with a byte-order mark).
  String readText(String path) => _decodeText(read(path));

  /// The `full-path` of every `<rootfile>` in `META-INF/container.xml`, in
  /// order, or null when the archive has no container.
  List<String>? rootfiles() {
    final container = find('META-INF/container.xml');
    if (container == null) return null;
    try {
      return [
        for (final rootfile in parseXmlForImport(
          readText(container),
          '$_label container.xml',
          _limits,
        ).findAllElements('rootfile'))
          ?rootfile.getAttribute('full-path')?.trim(),
      ].where((path) => path.isNotEmpty).toList();
    } on ImportLimitException {
      rethrow;
    } on FormatException catch (error) {
      throw FormatException('Invalid $_label container.xml: ${error.message}');
    }
  }
}

String _extractScore(List<int> bytes, ImportLimits limits) {
  final Archive archive;
  try {
    // Reads the central directory only; no entry is inflated here. (The
    // `verify: true` this used to pass is ignored by archive 4.x.)
    archive = ZipDecoder().decodeBytes(bytes);
  } on Object catch (error) {
    throw FormatException('Invalid compressed MusicXML archive: $error');
  }
  if (archive.length > limits.maxArchiveEntries) {
    throw ImportLimitException(
      'maxArchiveEntries',
      archive.length,
      limits.maxArchiveEntries,
      'MXL archive entry count',
    );
  }

  final files = <String, ArchiveFile>{
    for (final file in archive.where((entry) => entry.isFile))
      _normalizePath(file.name): file,
  };

  String? rootPath;
  final container = files.entries
      .where((entry) => entry.key.toLowerCase() == 'meta-inf/container.xml')
      .firstOrNull
      ?.value;
  if (container != null) {
    try {
      rootPath = parseXmlForImport(
        _decodeText(_readEntry(container, limits)),
        'MXL container.xml',
        limits,
      ).findAllElements('rootfile').firstOrNull?.getAttribute('full-path');
    } on ImportLimitException {
      rethrow;
    } on FormatException catch (error) {
      throw FormatException('Invalid MXL container.xml: ${error.message}');
    }
  }

  // A container that exists but names no score is malformed, not absent:
  // guessing "the first .xml" there could import a decoy instead.
  if (container != null && (rootPath == null || rootPath.trim().isEmpty)) {
    throw const FormatException(
      'MXL container.xml names no rootfile with a full-path.',
    );
  }

  ArchiveFile? score;
  if (rootPath != null) {
    score = files[_normalizePath(rootPath)];
    if (score == null) {
      throw FormatException(
        'MXL rootfile does not exist in the archive: $rootPath',
      );
    }
  } else {
    score = files.entries
        .where((entry) {
          final path = entry.key.toLowerCase();
          return !path.startsWith('meta-inf/') &&
              (path.endsWith('.xml') || path.endsWith('.musicxml'));
        })
        .firstOrNull
        ?.value;
  }
  if (score == null) {
    throw const FormatException(
      'MXL archive does not contain a MusicXML score.',
    );
  }
  return _decodeText(_readEntry(score, limits));
}

/// Entries above this size must also respect
/// [ImportLimits.maxCompressionRatio].
const int _ratioCheckThreshold = 1024 * 1024;

/// Inflates one archive entry under [limits].
///
/// `ArchiveFile.content` inflates the whole entry at once, and on the Dart VM
/// it does so with `dart:io`'s zlib, which collects every chunk before handing
/// any over: a 40 KB entry that inflates to 4 GiB was allocated in full before
/// a single check could run. Here the declared sizes are checked first, then
/// the entry is inflated by archive's pure-Dart [Inflate] into a sink that
/// stops at [ImportLimits.maxEntryBytes], so an entry whose header lies about
/// its size is cut off at the limit too.
Uint8List _readEntry(
  ArchiveFile file,
  ImportLimits limits, [
  String label = 'MXL',
]) {
  final raw = file.rawContent;
  if (raw is! ZipFile) return file.content;
  if (raw.flags & 0x1 != 0) {
    throw FormatException('$label entry "${file.name}" is encrypted.');
  }
  final compressed = raw.compressedSize;
  _checkEntrySize(file.name, raw.uncompressedSize, compressed, limits, label);

  final input = raw.getRawContent();
  switch (raw.compressionMethod) {
    case CompressionType.none:
      _checkEntrySize(file.name, input.length, compressed, limits, label);
      return input;
    case CompressionType.deflate:
      final output = _CappedOutput(
        (size) => _checkEntrySize(file.name, size, compressed, limits, label),
      );
      try {
        Inflate(input, output: output);
      } on FormatException {
        rethrow;
      } on Object catch (error) {
        throw FormatException(
          '$label entry "${file.name}" is not valid deflate data: $error',
        );
      }
      final bytes = output.getBytes();
      _checkEntrySize(file.name, bytes.length, compressed, limits, label);
      if (getCrc32(bytes) != raw.crc32) {
        throw FormatException(
          '$label entry "${file.name}" is corrupt (CRC-32 mismatch).',
        );
      }
      return bytes;
    default:
      throw FormatException(
        '$label entry "${file.name}" uses compression method '
        '${raw.compressionMethod}; only stored and deflate are read.',
      );
  }
}

void _checkEntrySize(
  String name,
  int uncompressed,
  int compressed,
  ImportLimits limits, [
  String label = 'MXL',
]) {
  if (uncompressed > limits.maxEntryBytes) {
    throw ImportLimitException(
      'maxEntryBytes',
      uncompressed,
      limits.maxEntryBytes,
      '$label entry "$name" uncompressed size',
    );
  }
  if (uncompressed > _ratioCheckThreshold) {
    final ratio = uncompressed ~/ (compressed < 1 ? 1 : compressed);
    if (ratio > limits.maxCompressionRatio) {
      throw ImportLimitException(
        'maxCompressionRatio',
        ratio,
        limits.maxCompressionRatio,
        '$label entry "$name" compression ratio',
      );
    }
  }
}

/// The inflate sink: an [OutputMemoryStream] (whose `subset` [Inflate] reads
/// back for LZ77 matches) that reports its size to [_onGrow] at least every
/// 64 KiB, so a limit stops the inflater within 64 KiB of being crossed.
class _CappedOutput extends OutputMemoryStream {
  _CappedOutput(this._onGrow) : super(size: 64 * 1024);

  static const int _stride = 64 * 1024;

  final void Function(int size) _onGrow;
  int _nextCheck = _stride;

  void _grow(int size) {
    if (size < _nextCheck) return;
    _onGrow(size);
    _nextCheck = size + _stride;
  }

  @override
  void writeByte(int value) {
    _grow(length + 1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _grow(this.length + (length ?? bytes.length));
    super.writeBytes(bytes, length: length);
  }

  @override
  void writeStream(InputStream stream) {
    _grow(length + stream.length);
    super.writeStream(stream);
  }
}

/// Normalises an archive entry name so `container.xml`'s `full-path` matches
/// it: forward slashes, no `.` segments, and `..` resolved — refusing one that
/// climbs out of the archive root.
String _normalizePath(String path) {
  final segments = <String>[];
  for (final segment in path.replaceAll(r'\', '/').split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (segments.isEmpty) {
        throw FormatException('Archive path escapes its root: $path');
      }
      segments.removeLast();
      continue;
    }
    segments.add(segment);
  }
  return segments.join('/');
}

String _decodeText(List<int> bytes) {
  final bool littleEndian =
      bytes.length >= 2 && bytes[0] == 0xff && bytes[1] == 0xfe;
  final bool bigEndian =
      bytes.length >= 2 && bytes[0] == 0xfe && bytes[1] == 0xff;
  if (littleEndian || bigEndian) {
    final codeUnits = <int>[
      for (var i = 2; i + 1 < bytes.length; i += 2)
        littleEndian
            ? bytes[i] | (bytes[i + 1] << 8)
            : (bytes[i] << 8) | bytes[i + 1],
    ];
    return String.fromCharCodes(codeUnits);
  }
  final text = utf8.decode(bytes);
  return text.startsWith('\uFEFF') ? text.substring(1) : text;
}
