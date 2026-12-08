// Opening a file: format detection and the importers. Loaded on demand
// (`deferred as formats`), so the importers are not part of the first
// download of the web build.
//
// Nothing here names a format it does not have to: a format added to
// `NotationFileFormat` with an extension and `canRead` opens through
// `NotationConverter.read` with no change to this file. Only ABC (one tune
// of several), Guitar Pro (tab with notation) and GABC (chant, its own
// model) are read differently.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;

import 'playground_document.dart';

/// The extensions the file chooser offers.
List<String> readableExtensions() => [
      for (final format in NotationFileFormat.values)
        if (format.canRead) ...format.extensions,
      'gabc',
    ];

/// The formats a pasted text can be read as, by name, for the paste box's
/// format menu (the binary ones are left out).
List<NotationFileFormat> pasteFormats() => [
      for (final format in NotationFileFormat.values)
        if (format.canRead && !_binary.contains(format.name)) format,
    ];

const Set<String> _binary = {'mxl', 'mscz', 'guitarPro', 'midi'};

/// Generic extensions that say nothing about the dialect inside.
const Set<String> _generic = {'xml', 'txt', ''};

/// Reads [bytes], named [name], as a score or a chant.
///
/// [format] forces a format instead of detecting one; [tuneIndex] picks the
/// tune of a multi-tune ABC file. Throws [PlaygroundOpenException], and only
/// that, whatever the input.
PlaygroundDocument openDocument(
  String name,
  Uint8List bytes, {
  NotationFileFormat? format,
  bool chant = false,
  int tuneIndex = 0,
}) {
  if (bytes.isEmpty) {
    throw const PlaygroundOpenException('The file is empty.');
  }
  try {
    if (chant || (format == null && _looksLikeGabc(name, bytes))) {
      return _openChant(name, bytes);
    }
    final resolved = format ?? _detect(name, bytes);
    if (!resolved.canRead) {
      throw PlaygroundOpenException(
        '${formatLabel(resolved)} files can be exported from the playground '
        'but not opened.',
      );
    }
    return _openScore(name, bytes, resolved, tuneIndex);
  } on PlaygroundOpenException {
    rethrow;
  } on FormatException catch (e) {
    throw PlaygroundOpenException(
      'This file could not be read. It may be damaged, or not a score.',
      detail: e.message,
    );
  } on UnsupportedError catch (e) {
    throw PlaygroundOpenException(
      'This kind of file is not supported.',
      detail: e.message,
    );
  } catch (e) {
    // The importers promise FormatException only; anything else is a bug
    // worth reporting, but still not a crash of the page.
    throw PlaygroundOpenException(
      'Something went wrong while reading this file.',
      detail: '$e',
    );
  }
}

NotationFileFormat _detect(String name, Uint8List bytes) {
  final dot = name.lastIndexOf('.');
  final extension = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  if (!_generic.contains(extension)) {
    final byExtension = NotationFileFormat.fromExtension(extension);
    if (byExtension != null) return byExtension;
  }
  if (GuitarProParser.detectFormat(bytes) != null) {
    return _byName('guitarPro')!;
  }
  if (_isZip(bytes)) {
    // A MuseScore archive holds a .mscx; anything else zipped is taken as
    // compressed MusicXML, whose reader says so when it is not.
    return _contains(bytes, ascii.encode('.mscx'))
        ? _byName('mscz')!
        : _byName('mxl')!;
  }
  final detected = NotationParser.detectFormat(_text(bytes));
  final format = detected == NotationFormat.museScore
      ? _byName('mscx')
      : _byName(detected.name);
  if (format == null) {
    throw FormatException('No file format matches ${detected.name}.');
  }
  return format;
}

NotationFileFormat? _byName(String name) {
  for (final format in NotationFileFormat.values) {
    if (format.name == name) return format;
  }
  return null;
}

PlaygroundDocument _openScore(
  String name,
  Uint8List bytes,
  NotationFileFormat format,
  int tuneIndex,
) {
  final warnings = <String>[];
  var titles = const <String>[];
  var index = 0;
  final Score score;
  switch (format.name) {
    case 'abc':
      final tunes = AbcParser.parseTunes(_text(bytes), warnings: warnings);
      if (tunes.isEmpty) {
        throw const PlaygroundOpenException('This ABC file holds no tune.');
      }
      index = tuneIndex.clamp(0, tunes.length - 1);
      if (tunes.length > 1) {
        titles = [
          for (final tune in tunes)
            tune.title ??
                (tune.referenceNumber == null
                    ? 'Untitled tune'
                    : 'Tune X:${tune.referenceNumber}'),
        ];
      }
      score = tunes[index].score;
    case 'guitarPro':
      // Tab and notation for every track; the view filters them.
      score = GuitarProParser.scoreFromBytes(
        bytes,
        withNotation: true,
        warnings: warnings,
      );
    default:
      score = NotationConverter.read(bytes, format, warnings: warnings);
  }
  if (score.allStaves.isEmpty ||
      score.allStaves.every((staff) => staff.measures.isEmpty)) {
    throw const PlaygroundOpenException(
      'The file was read, but it holds no music.',
    );
  }
  return PlaygroundDocument(
    name: name,
    bytes: bytes,
    format: format,
    formatName: formatLabel(format),
    score: score,
    warnings: warnings,
    tuneTitles: titles,
    tuneIndex: index,
  );
}

PlaygroundDocument _openChant(String name, Uint8List bytes) {
  final text = _text(bytes);
  final result = GabcParser.parse(text);
  if (result.elements.isEmpty) {
    throw const PlaygroundOpenException('This GABC file holds no chant.');
  }
  return PlaygroundDocument(
    name: name,
    bytes: bytes,
    formatName: 'GABC (Gregorian chant)',
    gabc: text,
    chantHeaders: result.headers,
    warnings: result.unsupported,
  );
}

/// The chant of [gabc] as a MIDI sequence, for playback and MIDI export.
MidiSequence chantSequence(String gabc) => gabcToMidiSequence(gabc);

bool _looksLikeGabc(String name, Uint8List bytes) {
  if (name.toLowerCase().endsWith('.gabc')) return true;
  if (!name.toLowerCase().endsWith('.txt') && name.contains('.')) {
    return false;
  }
  if (_isZip(bytes)) return false;
  final head = utf8.decode(
    bytes.length > 4096 ? bytes.sublist(0, 4096) : bytes,
    allowMalformed: true,
  );
  return RegExp(r'^\s*%%\s*$', multiLine: true).hasMatch(head) &&
      RegExp(r'\((?:c|f)b?[1-4]\)').hasMatch(head);
}

bool _isZip(Uint8List bytes) =>
    bytes.length > 4 &&
    bytes[0] == 0x50 &&
    bytes[1] == 0x4B &&
    bytes[2] == 0x03 &&
    bytes[3] == 0x04;

bool _contains(Uint8List data, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= data.length; i++) {
    for (var k = 0; k < needle.length; k++) {
      if (data[i + k] != needle[k]) continue outer;
    }
    return true;
  }
  return false;
}

String _text(Uint8List bytes) {
  final start = bytes.length >= 3 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF
      ? 3
      : 0;
  return utf8.decode(bytes.sublist(start), allowMalformed: true);
}
