// Builds Guitar Pro 6 containers (BCFS file systems, BCFZ-compressed) and
// Guitar Pro 7 `.gp` archives, for tests and the fuzz generators.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// A BCFS file system holding [files]: the magic, an empty first sector, then
/// per file one entry sector and its data sectors.
Uint8List buildBcfs(Map<String, List<int>> files) {
  const sector = 0x1000;
  final body = BytesBuilder()..add(Uint8List(sector));
  var next = 1;
  for (final entry in files.entries) {
    final data = entry.value;
    final blocks = (data.length + sector - 1) ~/ sector;
    final header = Uint8List(sector);
    final view = ByteData.sublistView(header);
    view.setInt32(0, 2, Endian.little);
    final name = latin1.encode(entry.key);
    header.setRange(4, 4 + name.length.clamp(0, 126), name);
    view.setInt32(0x8C, data.length, Endian.little);
    for (var i = 0; i < blocks; i++) {
      view.setInt32(0x94 + 4 * i, next + 1 + i, Endian.little);
    }
    body.add(header);
    for (var i = 0; i < blocks; i++) {
      final chunk = Uint8List(sector);
      final end = (i + 1) * sector < data.length
          ? (i + 1) * sector
          : data.length;
      chunk.setRange(0, end - i * sector, data.sublist(i * sector, end));
      body.add(chunk);
    }
    next += 1 + blocks;
  }
  return Uint8List.fromList([...ascii.encode('BCFS'), ...body.takeBytes()]);
}

/// Writes bits most significant first.
class _BitWriter {
  final BytesBuilder _out = BytesBuilder();
  int _byte = 0;
  int _count = 0;

  void bit(int b) {
    _byte = (_byte << 1) | (b & 1);
    if (++_count == 8) {
      _out.addByte(_byte);
      _byte = 0;
      _count = 0;
    }
  }

  void bits(int value, int count) {
    for (var i = count - 1; i >= 0; i--) {
      bit(value >> i);
    }
  }

  void bitsReversed(int value, int count) {
    for (var i = 0; i < count; i++) {
      bit(value >> i);
    }
  }

  Uint8List take() {
    while (_count != 0) {
      bit(0);
    }
    return _out.takeBytes();
  }
}

/// [data] as a BCFZ stream. With [references], runs that repeat earlier
/// output are written as back references (of at most 255 bytes, 255 back).
Uint8List bcfzCompress(List<int> data, {bool references = true}) {
  final w = _BitWriter();
  var i = 0;
  while (i < data.length) {
    if (references && i >= 4) {
      // The longest match within the last 255 bytes.
      var bestLength = 0;
      var bestOffset = 0;
      final from = i - 255 < 0 ? 0 : i - 255;
      for (var start = from; start < i; start++) {
        final offset = i - start;
        var length = 0;
        while (length < offset &&
            length < 255 &&
            i + length < data.length &&
            data[start + length] == data[i + length]) {
          length++;
        }
        if (length > bestLength) {
          bestLength = length;
          bestOffset = offset;
        }
      }
      if (bestLength >= 4) {
        w.bit(1);
        w.bits(8, 4);
        w.bitsReversed(bestOffset, 8);
        w.bitsReversed(bestLength, 8);
        i += bestLength;
        continue;
      }
    }
    final n = data.length - i < 3 ? data.length - i : 3;
    w.bit(0);
    w.bitsReversed(n, 2);
    for (var k = 0; k < n; k++) {
      w.bits(data[i + k], 8);
    }
    i += n;
  }
  final header = ByteData(8)
    ..setUint8(0, 0x42)
    ..setUint8(1, 0x43)
    ..setUint8(2, 0x46)
    ..setUint8(3, 0x5A)
    ..setInt32(4, data.length, Endian.little);
  return Uint8List.fromList([...header.buffer.asUint8List(), ...w.take()]);
}

/// A `.gpx` file holding [gpif] as `score.gpif`.
Uint8List buildGpx(String gpif, {bool compress = true}) {
  final fs = buildBcfs({
    'score.gpif': utf8.encode(gpif),
    'misc.xml': utf8.encode('<misc/>'),
  });
  return compress ? bcfzCompress(fs) : fs;
}

/// A `.gp` archive holding [gpif] as `Content/score.gpif`.
Uint8List buildGp(String gpif, {List<ArchiveFile> extra = const []}) {
  final archive = Archive()
    ..addFile(ArchiveFile.string('VERSION', '7.0'))
    ..addFile(ArchiveFile.string('Content/score.gpif', gpif));
  for (final f in extra) {
    archive.addFile(f);
  }
  return ZipEncoder().encodeBytes(archive);
}
