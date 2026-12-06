// lib/src/parsers/guitarpro/gpx_container.dart
//
// The Guitar Pro 6 container (`.gpx`): a small sector file system ("BCFS"),
// usually compressed with a bitwise LZ scheme ("BCFZ"). Written from the
// public description of the format and checked against real files.
//
// BCFZ: the magic, a 32-bit little-endian decompressed length, then a bit
// stream read most-significant bit first. Each chunk starts with a flag bit:
//
//   0  literal run: a 2-bit length n (least-significant bit first), then n
//      bytes of 8 bits each;
//   1  back reference: a 4-bit word size w, then an offset and a length of
//      w bits each (least-significant bit first); copy min(offset, length)
//      bytes starting `offset` bytes back in the output.
//
// BCFS: the magic, then 4096-byte sectors. A sector starting with the 32-bit
// value 2 describes a file: its name (127 bytes, NUL-padded) at +4, its size
// at +0x8C, and from +0x94 the indices of the sectors holding its data,
// terminated by 0.
//
// Both layers are bounded: the declared length against ImportLimits (with the
// same compression-ratio rule as `.mxl`), every sector index and file size
// against the data actually present.

import 'dart:convert';
import 'dart:typed_data';

import '../import_guard.dart';

const int _sectorSize = 0x1000;

/// The files of a GPX container, by name.
Map<String, Uint8List> readGpxFiles(
  Uint8List bytes, {
  ImportLimits limits = ImportLimits.defaults,
}) {
  if (bytes.length < 4) {
    throw const FormatException('GPX file is too short.');
  }
  final magic = ascii.decode(bytes.sublist(0, 4), allowInvalid: true);
  final Uint8List fileSystem;
  if (magic == 'BCFZ') {
    fileSystem = bcfzDecompress(bytes, limits: limits);
  } else if (magic == 'BCFS') {
    fileSystem = bytes;
  } else {
    throw const FormatException('Not a GPX file: no BCFZ/BCFS header.');
  }
  return _readBcfs(fileSystem, limits);
}

/// Decompresses a BCFZ stream ([bytes] starts with the `BCFZ` magic).
Uint8List bcfzDecompress(
  Uint8List bytes, {
  ImportLimits limits = ImportLimits.defaults,
}) {
  if (bytes.length < 8) {
    throw const FormatException('BCFZ data is too short.');
  }
  final expected = ByteData.sublistView(bytes).getInt32(4, Endian.little);
  if (expected < 0) {
    throw FormatException('BCFZ declares a length of $expected bytes.');
  }
  if (expected > limits.maxEntryBytes) {
    throw ImportLimitException(
      'maxEntryBytes',
      expected,
      limits.maxEntryBytes,
      'GPX decompressed size',
    );
  }
  if (expected > 1 << 20 &&
      expected > bytes.length * limits.maxCompressionRatio) {
    throw ImportLimitException(
      'maxCompressionRatio',
      expected ~/ bytes.length,
      limits.maxCompressionRatio,
      'GPX compression ratio',
    );
  }
  final out = Uint8List(expected);
  var length = 0;
  final bits = _BitReader(bytes, 8);
  while (length < expected && bits.hasMore) {
    if (bits.bit() == 1) {
      final wordSize = bits.bits(4);
      final offset = bits.bitsReversed(wordSize);
      final size = bits.bitsReversed(wordSize);
      if (bits.overrun) break;
      final from = length - offset;
      if (offset == 0 || from < 0) {
        throw FormatException(
          'BCFZ back reference of $offset bytes at output byte $length.',
        );
      }
      var count = size < offset ? size : offset;
      if (count > expected - length) count = expected - length;
      for (var i = 0; i < count; i++) {
        out[length++] = out[from + i];
      }
    } else {
      final count = bits.bitsReversed(2);
      for (var i = 0; i < count && length < expected; i++) {
        final value = bits.bits(8);
        if (bits.overrun) break;
        out[length++] = value;
      }
      if (bits.overrun) break;
    }
  }
  // Guitar Pro's own files often end a byte or two short of the declared
  // length; the rest is padding and stays zero. The file system read below
  // checks every file against the data actually present.
  if (length == 0) {
    throw const FormatException('BCFZ data holds nothing.');
  }
  return out;
}

class _BitReader {
  _BitReader(this._data, int start) : _position = start * 8;

  final Uint8List _data;
  int _position;

  /// A read went past the end of the data.
  bool overrun = false;

  bool get hasMore => _position < _data.length * 8;

  int bit() {
    final byte = _position >> 3;
    if (byte >= _data.length) {
      overrun = true;
      return 0;
    }
    final value = (_data[byte] >> (7 - (_position & 7))) & 1;
    _position++;
    return value;
  }

  /// [count] bits, most significant first.
  int bits(int count) {
    var value = 0;
    for (var i = 0; i < count; i++) {
      value = (value << 1) | bit();
    }
    return value;
  }

  /// [count] bits, least significant first.
  int bitsReversed(int count) {
    var value = 0;
    for (var i = 0; i < count; i++) {
      value |= bit() << i;
    }
    return value;
  }
}

Map<String, Uint8List> _readBcfs(Uint8List data, ImportLimits limits) {
  if (data.length < 4 ||
      ascii.decode(data.sublist(0, 4), allowInvalid: true) != 'BCFS') {
    throw const FormatException('GPX file system has no BCFS header.');
  }
  final body = Uint8List.sublistView(data, 4);
  final view = ByteData.sublistView(body);
  int int32(int at) =>
      at + 4 <= body.length ? view.getInt32(at, Endian.little) : 0;

  final files = <String, Uint8List>{};
  for (
    var offset = _sectorSize;
    offset + 4 <= body.length;
    offset += _sectorSize
  ) {
    if (int32(offset) != 2) continue;
    if (files.length >= limits.maxArchiveEntries) {
      throw ImportLimitException(
        'maxArchiveEntries',
        files.length + 1,
        limits.maxArchiveEntries,
        'GPX file count',
      );
    }
    final nameEnd = offset + 4 + 127 < body.length
        ? offset + 4 + 127
        : body.length;
    final rawName = body.sublist(
      offset + 4 < nameEnd ? offset + 4 : nameEnd,
      nameEnd,
    );
    final nul = rawName.indexOf(0);
    final name = latin1.decode(nul < 0 ? rawName : rawName.sublist(0, nul));
    final size = int32(offset + 0x8C);
    if (size < 0 || size > limits.maxEntryBytes) {
      throw FormatException('GPX file "$name" declares $size bytes.');
    }
    final content = BytesBuilder(copy: false);
    var remaining = size;
    for (
      var at = offset + 0x94;
      at + 4 <= body.length && at < offset + _sectorSize && remaining > 0;
      at += 4
    ) {
      final block = int32(at);
      if (block == 0) break;
      final start = block * _sectorSize;
      if (block < 0 || start >= body.length) {
        throw FormatException('GPX file "$name": sector $block is missing.');
      }
      final take = remaining < _sectorSize ? remaining : _sectorSize;
      final end = start + take <= body.length ? start + take : body.length;
      content.add(Uint8List.sublistView(body, start, end));
      remaining -= end - start;
    }
    if (remaining > 0) {
      throw FormatException('GPX file "$name" is truncated.');
    }
    files[name] = content.takeBytes();
  }
  return files;
}
