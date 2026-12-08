// Format names, extensions and content sniffing, read off NotationFileFormat
// so that a format added to notemus_core shows up here with no CLI change.

import 'dart:convert';
import 'dart:typed_data';

import 'package:notemus_core/notemus_core.dart';
import 'package:path/path.dart' as p;

import 'errors.dart';

/// How the format of an input was decided.
enum FormatSource {
  /// `--from` / `--to` on the command line.
  option,

  /// The file name's extension.
  extension,

  /// The bytes themselves (stdin, or a file with an unknown extension).
  content,
}

/// Every format the core knows, with what the CLI can do with it.
List<NotationFileFormat> get allFormats => NotationFileFormat.values;

/// The formats `convert` and the other commands can read.
List<NotationFileFormat> get readableFormats => [
  for (final f in NotationFileFormat.values)
    if (f.canRead) f,
];

/// The formats `convert` can write.
List<NotationFileFormat> get writableFormats => [
  for (final f in NotationFileFormat.values)
    if (f.canWrite) f,
];

/// The format called [name]: an enum name (`musicXml`, `guitarPro`, any case)
/// or one of its extensions (`xml`, `krn`, `gp5`, with or without the dot).
NotationFileFormat? formatNamed(String name) {
  final key = name.trim().toLowerCase();
  final bare = key.startsWith('.') ? key.substring(1) : key;
  for (final format in NotationFileFormat.values) {
    if (format.name.toLowerCase() == bare) return format;
  }
  for (final format in NotationFileFormat.values) {
    if (format.extensions.contains(bare)) return format;
  }
  return null;
}

/// Like [formatNamed], throwing a usage error that lists the names.
NotationFileFormat parseFormatOption(String option, String value) {
  final format = formatNamed(value);
  if (format == null) {
    throw CliException.usage(
      'Unknown format "$value" for --$option. Known formats: '
      '${NotationFileFormat.values.map(formatName).join(', ')}.',
    );
  }
  return format;
}

/// The name users type for [format]: its enum name.
String formatName(NotationFileFormat format) => format.name;

/// The format of [filePath] from its extension, or null.
NotationFileFormat? formatOfPath(String filePath) {
  final extension = p.extension(filePath);
  if (extension.isEmpty) return null;
  return NotationFileFormat.fromExtension(extension);
}

/// The preferred extension of [format] (its first one), without the dot.
String preferredExtension(NotationFileFormat format) => format.extensions.first;

/// The format of [bytes], decided from their content, or null.
///
/// Binary containers are told apart by their magic numbers; text is handed to
/// the core's `NotationParser.detectFormat`, whose answer is matched to a
/// [NotationFileFormat] by name.
NotationFileFormat? sniffFormat(Uint8List bytes) {
  if (bytes.isEmpty) return null;
  if (GuitarProParser.detectFormat(bytes) != null) {
    return NotationFileFormat.guitarPro;
  }
  if (_startsWith(bytes, const [0x4D, 0x54, 0x68, 0x64])) {
    return formatNamed('mid'); // MThd: a Standard MIDI File.
  }
  if (_startsWith(bytes, const [0x50, 0x4B, 0x03, 0x04])) {
    // A ZIP: .mxl names META-INF/container.xml, .mscz holds a .mscx.
    final names = latin1.decode(bytes, allowInvalid: true);
    if (names.contains('.mscx')) return formatNamed('mscz');
    if (names.contains('META-INF/container.xml')) return formatNamed('mxl');
    return null;
  }
  final text = _decodeText(bytes);
  if (text == null) return null;
  try {
    final detected = NotationParser.detectFormat(text);
    return _fileFormatOf(detected);
  } on FormatException {
    return null;
  }
}

/// The [NotationFileFormat] that reads what [format] names: same enum name,
/// except MuseScore, whose text form is `.mscx`.
NotationFileFormat? _fileFormatOf(NotationFormat format) {
  for (final candidate in NotationFileFormat.values) {
    if (candidate.name == format.name) return candidate;
  }
  if (format.name == 'museScore') return formatNamed('mscx');
  return null;
}

bool _startsWith(Uint8List bytes, List<int> magic) {
  if (bytes.length < magic.length) return false;
  for (var i = 0; i < magic.length; i++) {
    if (bytes[i] != magic[i]) return false;
  }
  return true;
}

String? _decodeText(Uint8List bytes) {
  final start =
      bytes.length >= 3 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF
      ? 3
      : 0;
  try {
    return utf8.decode(Uint8List.sublistView(bytes, start));
  } on FormatException {
    return null;
  }
}
