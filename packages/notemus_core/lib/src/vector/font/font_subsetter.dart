// packages/notemus_core/lib/src/vector/font/font_subsetter.dart
//
// Writes a subset of a font as a fresh, CFF-flavoured OpenType file (for an
// SVG `@font-face`) or as a bare CFF program (for a PDF `/FontFile3
// /Type1C`). Outlines are read through [SfntFont], so a CFF source (Bravura)
// and a TrueType source (Greciliae, most text faces) are subset by the same
// code: quadratic segments convert exactly to cubic ones.
//
// The subset is desubroutinized and carries no hints. It is renamed (see
// [FontSubset.familyName]): the SIL OFL forbids a modified font from using a
// Reserved Font Name, and Greciliae reserves its name.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../display_list.dart';
import 'sfnt_font.dart';

/// A chosen set of glyphs of one font, in subset order.
///
/// Glyph 0 of the subset is always the source font's `.notdef`; the glyphs
/// added through [addCodepoint] or [addGlyph] follow in first-use order.
class FontSubset {
  /// The source font.
  final SfntFont font;

  /// Family name the subset is written under (never the source's name).
  final String familyName;

  final List<int> _glyphs = [0];
  final Map<int, int> _bySource = {0: 0};
  final Map<int, int> _codepointOf = {};

  FontSubset(this.font, {required this.familyName});

  /// Source glyph ids in subset order (index = subset glyph id).
  List<int> get sourceGlyphs => List.unmodifiable(_glyphs);

  /// Number of glyphs, `.notdef` included.
  int get length => _glyphs.length;

  /// Adds the glyph for [codepoint]; returns its subset glyph id, or 0 when
  /// the font lacks it.
  int addCodepoint(int codepoint) {
    final source = font.glyphIdFor(codepoint);
    if (source == 0) return 0;
    final id = addGlyph(source);
    _codepointOf.putIfAbsent(id, () => codepoint);
    return id;
  }

  /// Adds source glyph [sourceGlyph]; returns its subset glyph id.
  int addGlyph(int sourceGlyph) {
    final existing = _bySource[sourceGlyph];
    if (existing != null) return existing;
    final id = _glyphs.length;
    _glyphs.add(sourceGlyph);
    _bySource[sourceGlyph] = id;
    return id;
  }

  /// Subset glyph id of [codepoint], or null when it was not added.
  int? glyphFor(int codepoint) {
    final source = font.glyphIdFor(codepoint);
    if (source == 0) return null;
    return _bySource[source];
  }

  /// The code point a subset glyph was added for, or null.
  int? codepointOfGlyph(int subsetGlyph) => _codepointOf[subsetGlyph];

  /// The PostScript glyph name the subset gives [subsetGlyph].
  String glyphNameOf(int subsetGlyph) {
    if (subsetGlyph == 0) return '.notdef';
    final cp = _codepointOf[subsetGlyph];
    if (cp != null) {
      return cp <= 0xFFFF
          ? 'uni${cp.toRadixString(16).toUpperCase().padLeft(4, '0')}'
          : 'u${cp.toRadixString(16).toUpperCase().padLeft(5, '0')}';
    }
    return 'g$subsetGlyph';
  }

  /// Advance width of [subsetGlyph] in source font units.
  int advanceOf(int subsetGlyph) => font.advanceOf(_glyphs[subsetGlyph]);

  /// Copyright notice and licence URL of the source font (`name` IDs 0 and
  /// 14).
  String get sourceNotice {
    // Some fonts (Bravura) put the whole licence text in ID 0: keep its first
    // paragraph, which is the copyright line.
    final copyright = _nameOf(0)?.split(RegExp(r'\r?\n\s*\r?\n')).first.trim();
    final licence = '${_nameOf(0) ?? ''} ${_nameOf(13) ?? ''}';
    final ofl = licence.contains('Open Font License');
    final parts = <String>[
      if (copyright != null && copyright.isNotEmpty) copyright,
      if (ofl) 'Licensed under the SIL Open Font License, Version 1.1.',
      ?_nameOf(14),
    ];
    return parts.join(' ');
  }

  /// True when the source font says it is under the SIL Open Font License.
  bool get isOfl =>
      '${_nameOf(0) ?? ''} ${_nameOf(13) ?? ''}'.contains('Open Font License');

  String? _nameOf(int id) {
    try {
      return _SfntNames(font).get(id);
    } catch (_) {
      return null;
    }
  }

  /// The subset as an OpenType font with CFF outlines.
  Uint8List toOpenType() => _OpenTypeWriter(this).write();

  /// The subset as a bare CFF program (for a PDF `/FontFile3 /Type1C`).
  ///
  /// With [builtInEncoding], the CFF carries a custom encoding in which code
  /// `i` selects subset glyph `i` (1 to 255), so a PDF simple font can use
  /// the subset glyph id as its character code.
  Uint8List toCff({bool builtInEncoding = false}) {
    if (builtInEncoding && _glyphs.length > 256) {
      throw StateError('A CFF built-in encoding holds at most 255 glyphs');
    }
    return _CffWriter(this, builtInEncoding: builtInEncoding).write();
  }

  /// Ink box of the subset (font units, y up) as `[xMin, yMin, xMax, yMax]`.
  List<int> get bbox {
    var xMin = 0, yMin = 0, xMax = 0, yMax = 0;
    var any = false;
    for (final g in _glyphs) {
      final b = font.outline(g).controlBox;
      if (b == null) continue;
      if (!any) {
        xMin = b[0].floor();
        yMin = b[1].floor();
        xMax = b[2].ceil();
        yMax = b[3].ceil();
        any = true;
      } else {
        xMin = math.min(xMin, b[0].floor());
        yMin = math.min(yMin, b[1].floor());
        xMax = math.max(xMax, b[2].ceil());
        yMax = math.max(yMax, b[3].ceil());
      }
    }
    return [xMin, yMin, xMax, yMax];
  }
}

/// Reads `name` strings (the reader keeps its helper private).
class _SfntNames {
  final SfntFont font;
  _SfntNames(this.font);

  String? get(int nameId) {
    final t = font.table('name');
    if (t == null) return null;
    final d = ByteData.sublistView(t);
    final count = d.getUint16(2);
    final strings = d.getUint16(4);
    for (var i = 0; i < count; i++) {
      final r = 6 + i * 12;
      final platform = d.getUint16(r);
      final id = d.getUint16(r + 6);
      final length = d.getUint16(r + 8);
      final offset = d.getUint16(r + 10);
      if (id != nameId || (platform != 3 && platform != 0)) continue;
      final units = <int>[];
      for (var k = 0; k + 1 < length; k += 2) {
        units.add(d.getUint16(strings + offset + k));
      }
      return String.fromCharCodes(units);
    }
    return null;
  }
}

// -----------------------------------------------------------------------------
// CFF writer

class _Bytes {
  final BytesBuilder b = BytesBuilder();
  void u8(int v) => b.addByte(v & 0xFF);
  void u16(int v) {
    u8(v >> 8);
    u8(v);
  }

  void u32(int v) {
    u16(v >> 16);
    u16(v);
  }

  void i16(int v) => u16(v & 0xFFFF);
  void add(List<int> bytes) => b.add(bytes);
  int get length => b.length;
  Uint8List take() => b.takeBytes();
}

Uint8List _cffIndex(List<List<int>> items) {
  final out = _Bytes();
  out.u16(items.length);
  if (items.isEmpty) return out.take();
  var total = 1;
  for (final it in items) {
    total += it.length;
  }
  final offSize = total < 0x100
      ? 1
      : total < 0x10000
      ? 2
      : total < 0x1000000
      ? 3
      : 4;
  out.u8(offSize);
  void off(int v) {
    for (var k = offSize - 1; k >= 0; k--) {
      out.u8(v >> (8 * k));
    }
  }

  var o = 1;
  off(o);
  for (final it in items) {
    o += it.length;
    off(o);
  }
  for (final it in items) {
    out.add(it);
  }
  return out.take();
}

/// DICT integer operand, always in the 5-byte form so sizes stay stable.
List<int> _dictInt5(int v) => [
  29,
  (v >> 24) & 0xFF,
  (v >> 16) & 0xFF,
  (v >> 8) & 0xFF,
  v & 0xFF,
];

List<int> _dictInt(int v) {
  if (v >= -107 && v <= 107) return [v + 139];
  if (v >= 108 && v <= 1131) {
    final w = v - 108;
    return [(w >> 8) + 247, w & 0xFF];
  }
  if (v >= -1131 && v <= -108) {
    final w = -v - 108;
    return [(w >> 8) + 251, w & 0xFF];
  }
  if (v >= -32768 && v <= 32767) return [28, (v >> 8) & 0xFF, v & 0xFF];
  return _dictInt5(v);
}

/// DICT real operand (nibble-encoded).
List<int> _dictReal(double v) {
  var s = v.toString().toUpperCase();
  if (s.contains('E')) {
    // Dart writes 4.8828125E-4; CFF wants E- as its own nibble.
  } else if (s.endsWith('.0')) {
    s = s.substring(0, s.length - 2);
  }
  final nibbles = <int>[];
  for (var i = 0; i < s.length; i++) {
    final ch = s[i];
    if (ch == '.') {
      nibbles.add(0xA);
    } else if (ch == '-') {
      nibbles.add(0xE);
    } else if (ch == 'E') {
      if (i + 1 < s.length && s[i + 1] == '-') {
        nibbles.add(0xC);
        i++;
      } else {
        if (i + 1 < s.length && s[i + 1] == '+') i++;
        nibbles.add(0xB);
      }
    } else {
      nibbles.add(int.parse(ch));
    }
  }
  nibbles.add(0xF);
  if (nibbles.length.isOdd) nibbles.add(0xF);
  return [
    30,
    for (var i = 0; i < nibbles.length; i += 2)
      (nibbles[i] << 4) | nibbles[i + 1],
  ];
}

/// Type 2 charstring number.
void _csNum(List<int> out, double v) {
  final r = v.roundToDouble();
  if ((v - r).abs() < 1e-9) {
    final i = r.toInt();
    if (i >= -107 && i <= 107) {
      out.add(i + 139);
    } else if (i >= 108 && i <= 1131) {
      final w = i - 108;
      out
        ..add((w >> 8) + 247)
        ..add(w & 0xFF);
    } else if (i >= -1131 && i <= -108) {
      final w = -i - 108;
      out
        ..add((w >> 8) + 251)
        ..add(w & 0xFF);
    } else if (i >= -32768 && i <= 32767) {
      out
        ..add(28)
        ..add((i >> 8) & 0xFF)
        ..add(i & 0xFF);
    } else {
      _csFixed(out, v);
    }
    return;
  }
  _csFixed(out, v);
}

void _csFixed(List<int> out, double v) {
  final f = (v * 65536).round() & 0xFFFFFFFF;
  out
    ..add(255)
    ..add((f >> 24) & 0xFF)
    ..add((f >> 16) & 0xFF)
    ..add((f >> 8) & 0xFF)
    ..add(f & 0xFF);
}

/// Encodes an outline as a Type 2 charstring (width first, nominalWidthX 0).
List<int> _charstring(GlyphOutline outline) {
  final out = <int>[];
  _csNum(out, outline.advance.toDouble());
  // Quantize to 1/65536 and track the quantized pen so deltas never drift.
  double q(double v) => (v * 65536).round() / 65536;
  var cx = 0.0, cy = 0.0;
  var startX = 0.0, startY = 0.0;
  var first = true;
  void move(double x, double y) {
    x = q(x);
    y = q(y);
    _csNum(out, x - cx);
    _csNum(out, y - cy);
    out.add(21); // rmoveto
    if (first) first = false;
    cx = x;
    cy = y;
    startX = x;
    startY = y;
  }

  void line(double x, double y) {
    x = q(x);
    y = q(y);
    _csNum(out, x - cx);
    _csNum(out, y - cy);
    out.add(5); // rlineto
    cx = x;
    cy = y;
  }

  void curve(double x1, double y1, double x2, double y2, double x, double y) {
    x1 = q(x1);
    y1 = q(y1);
    x2 = q(x2);
    y2 = q(y2);
    x = q(x);
    y = q(y);
    _csNum(out, x1 - cx);
    _csNum(out, y1 - cy);
    _csNum(out, x2 - x1);
    _csNum(out, y2 - y1);
    _csNum(out, x - x2);
    _csNum(out, y - y2);
    out.add(8); // rrcurveto
    cx = x;
    cy = y;
  }

  for (final s in outline.segments) {
    switch (s) {
      case DlMoveTo():
        move(s.x, s.y);
      case DlLineTo():
        line(s.x, s.y);
      case DlQuadTo():
        // Exact degree elevation of a quadratic Bézier.
        final x1 = cx + 2 / 3 * (s.x1 - cx), y1 = cy + 2 / 3 * (s.y1 - cy);
        final x2 = s.x + 2 / 3 * (s.x1 - s.x), y2 = s.y + 2 / 3 * (s.y1 - s.y);
        curve(x1, y1, x2, y2, s.x, s.y);
      case DlCubicTo():
        curve(s.x1, s.y1, s.x2, s.y2, s.x, s.y);
      case DlClose():
        // CFF closes contours implicitly; a closing segment back to the start
        // is only needed when the pen is elsewhere, and rlineto adds it.
        if (cx != startX || cy != startY) line(startX, startY);
    }
  }
  out.add(14); // endchar
  return out;
}

class _CffWriter {
  final FontSubset subset;
  final bool builtInEncoding;
  _CffWriter(this.subset, {required this.builtInEncoding});

  Uint8List write() {
    final font = subset.font;
    final n = subset.length;
    final strings = <String>[];
    int sid(String s) {
      strings.add(s);
      return 391 + strings.length - 1;
    }

    final psName = subset.familyName.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
    final fullSid = sid(subset.familyName);
    final familySid = sid(subset.familyName);
    final glyphSids = <int>[
      for (var g = 1; g < n; g++) sid(subset.glyphNameOf(g)),
    ];

    final charStrings = <List<int>>[
      for (final g in subset.sourceGlyphs) _charstring(font.outline(g)),
    ];
    final bbox = subset.bbox;

    // Private DICT: widths are always written explicitly.
    final private = <int>[..._dictInt(0), 20, ..._dictInt(0), 21];

    // Top DICT with fixed-size offsets, filled in once the layout is known.
    List<int> topDict(int charset, int encoding, int charStringsOff, int priv) {
      final d = <int>[
        ..._dictInt(fullSid), 2, // FullName
        ..._dictInt(familySid), 3, // FamilyName
        ..._dictInt(bbox[0]), ..._dictInt(bbox[1]), //
        ..._dictInt(bbox[2]), ..._dictInt(bbox[3]), 5, // FontBBox
      ];
      if (font.unitsPerEm != 1000) {
        final s = 1 / font.unitsPerEm;
        d.addAll([
          ..._dictReal(s), ..._dictReal(0), ..._dictReal(0), //
          ..._dictReal(s), ..._dictReal(0), ..._dictReal(0), 12, 7,
        ]);
      }
      d.addAll([..._dictInt5(charset), 15]);
      if (builtInEncoding) d.addAll([..._dictInt5(encoding), 16]);
      d.addAll([..._dictInt5(charStringsOff), 17]);
      d.addAll([..._dictInt5(private.length), ..._dictInt5(priv), 18]);
      return d;
    }

    final header = [1, 0, 4, 4];
    final nameIndex = _cffIndex([ascii.encode(psName.isEmpty ? 'F' : psName)]);
    final stringIndex = _cffIndex([for (final s in strings) latin1.encode(s)]);
    final gsubrIndex = _cffIndex(const []);
    final encoding = <int>[
      if (builtInEncoding) ...[0, n - 1, for (var g = 1; g < n; g++) g],
    ];
    final charset = <int>[
      0,
      for (final s in glyphSids) ...[(s >> 8) & 0xFF, s & 0xFF],
    ];
    final charStringsIndex = _cffIndex(charStrings);

    final topLen = _cffIndex([topDict(0, 0, 0, 0)]).length;
    var off = header.length + nameIndex.length + topLen;
    off += stringIndex.length + gsubrIndex.length;
    final encodingOff = off;
    off += encoding.length;
    final charsetOff = off;
    off += charset.length;
    final charStringsOff = off;
    off += charStringsIndex.length;
    final privateOff = off;

    final top = _cffIndex([
      topDict(charsetOff, encodingOff, charStringsOff, privateOff),
    ]);
    assert(top.length == topLen);
    final out = _Bytes()
      ..add(header)
      ..add(nameIndex)
      ..add(top)
      ..add(stringIndex)
      ..add(gsubrIndex)
      ..add(encoding)
      ..add(charset)
      ..add(charStringsIndex)
      ..add(private);
    return out.take();
  }
}

// -----------------------------------------------------------------------------
// OpenType writer

class _OpenTypeWriter {
  final FontSubset subset;
  _OpenTypeWriter(this.subset);

  Uint8List write() {
    final n = subset.length;
    final bbox = subset.bbox;
    final tables = <String, Uint8List>{
      'CFF ': subset.toCff(),
      'OS/2': _os2(),
      'cmap': _cmap(),
      'head': _head(bbox),
      'hhea': _hhea(bbox),
      'hmtx': _hmtx(),
      'maxp':
          (_Bytes()
                ..u32(0x00005000)
                ..u16(n))
              .take(),
      'name': _name(),
      'post':
          (_Bytes()
                ..u32(0x00030000)
                ..u32(0)
                ..i16(-100)
                ..i16(50)
                ..u32(0)
                ..u32(0)
                ..u32(0)
                ..u32(0)
                ..u32(0))
              .take(),
    };
    final tags = tables.keys.toList()..sort();
    final numTables = tags.length;
    var entrySelector = 0;
    while ((1 << (entrySelector + 1)) <= numTables) {
      entrySelector++;
    }
    final searchRange = (1 << entrySelector) * 16;
    final out = _Bytes()
      ..u32(0x4F54544F) // OTTO
      ..u16(numTables)
      ..u16(searchRange)
      ..u16(entrySelector)
      ..u16(numTables * 16 - searchRange);
    var offset = 12 + numTables * 16;
    final headOffsetHolder = <int>[];
    for (final tag in tags) {
      final data = tables[tag]!;
      if (tag == 'head') headOffsetHolder.add(offset);
      out
        ..add(ascii.encode(tag))
        ..u32(_checksum(data))
        ..u32(offset)
        ..u32(data.length);
      offset += (data.length + 3) & ~3;
    }
    for (final tag in tags) {
      final data = tables[tag]!;
      out.add(data);
      for (var k = data.length; k % 4 != 0; k++) {
        out.u8(0);
      }
    }
    final bytes = out.take();
    final adjust = (0xB1B0AFBA - _checksum(bytes)) & 0xFFFFFFFF;
    ByteData.sublistView(bytes).setUint32(headOffsetHolder.first + 8, adjust);
    return bytes;
  }

  static int _checksum(Uint8List data) {
    var sum = 0;
    for (var i = 0; i < data.length; i += 4) {
      var v = 0;
      for (var k = 0; k < 4; k++) {
        v = (v << 8) | (i + k < data.length ? data[i + k] : 0);
      }
      sum = (sum + v) & 0xFFFFFFFF;
    }
    return sum;
  }

  Uint8List _head(List<int> bbox) =>
      (_Bytes()
            ..u32(0x00010000)
            ..u32(0x00010000)
            ..u32(0) // checkSumAdjustment, patched later
            ..u32(0x5F0F3CF5)
            ..u16(0x000B)
            ..u16(subset.font.unitsPerEm)
            // created and modified: a fixed date (2026-01-01), so the same subset
            // is always the same bytes.
            ..u32(0)
            ..u32(3850070400)
            ..u32(0)
            ..u32(3850070400)
            ..i16(bbox[0])
            ..i16(bbox[1])
            ..i16(bbox[2])
            ..i16(bbox[3])
            ..u16(0)
            ..u16(8)
            ..i16(2)
            ..i16(0)
            ..i16(0))
          .take();

  Uint8List _hhea(List<int> bbox) {
    final font = subset.font;
    var maxAdvance = 0, minLsb = 0, minRsb = 0, maxExtent = 0;
    for (var g = 0; g < subset.length; g++) {
      final adv = subset.advanceOf(g);
      maxAdvance = math.max(maxAdvance, adv);
      final b = font.outline(subset.sourceGlyphs[g]).controlBox;
      if (b == null) continue;
      minLsb = math.min(minLsb, b[0].floor());
      minRsb = math.min(minRsb, adv - b[2].ceil());
      maxExtent = math.max(maxExtent, b[2].ceil());
    }
    return (_Bytes()
          ..u32(0x00010000)
          ..i16(font.ascender)
          ..i16(font.descender)
          ..i16(font.lineGap)
          ..u16(maxAdvance)
          ..i16(minLsb)
          ..i16(minRsb)
          ..i16(maxExtent)
          ..i16(1)
          ..i16(0)
          ..i16(0)
          ..i16(0)
          ..i16(0)
          ..i16(0)
          ..i16(0)
          ..i16(0)
          ..u16(subset.length))
        .take();
  }

  Uint8List _hmtx() {
    final out = _Bytes();
    for (var g = 0; g < subset.length; g++) {
      final b = subset.font.outline(subset.sourceGlyphs[g]).controlBox;
      out
        ..u16(subset.advanceOf(g))
        ..i16(b == null ? 0 : b[0].floor());
    }
    return out.take();
  }

  Uint8List _os2() {
    final font = subset.font;
    final src = font.table('OS/2');
    final d = src == null ? null : ByteData.sublistView(src);
    int s16(int off, int fallback) =>
        d != null && src!.length >= off + 2 ? d.getInt16(off) : fallback;
    int u16(int off, int fallback) =>
        d != null && src!.length >= off + 2 ? d.getUint16(off) : fallback;
    final cps = [
      for (var g = 1; g < subset.length; g++) ?subset.codepointOfGlyph(g),
    ];
    final first = cps.isEmpty ? 0 : cps.reduce(math.min);
    final last = cps.isEmpty ? 0 : cps.reduce(math.max);
    var avg = 0;
    for (var g = 0; g < subset.length; g++) {
      avg += subset.advanceOf(g);
    }
    avg = subset.length == 0 ? 0 : avg ~/ subset.length;
    return (_Bytes()
          ..u16(4)
          ..i16(avg)
          ..u16(u16(4, 400))
          ..u16(u16(6, 5))
          ..u16(0) // fsType: installable embedding
          ..i16(s16(10, 650))
          ..i16(s16(12, 600))
          ..i16(s16(14, 0))
          ..i16(s16(16, 75))
          ..i16(s16(18, 650))
          ..i16(s16(20, 600))
          ..i16(s16(22, 0))
          ..i16(s16(24, 350))
          ..i16(s16(26, 50))
          ..i16(s16(28, 250))
          ..i16(0) // sFamilyClass
          ..add(List.filled(10, 0)) // panose
          ..u32(1) // ulUnicodeRange1: Basic Latin
          ..u32(0)
          ..u32(first >= 0xE000 && first <= 0xF8FF ? 0x10000000 : 0)
          ..u32(0)
          ..add(ascii.encode('NTMS'))
          ..u16(u16(62, 0x40) & 0x03FF)
          ..u16(math.min(first, 0xFFFF))
          ..u16(math.min(last, 0xFFFF))
          ..i16(s16(68, font.ascender))
          ..i16(s16(70, font.descender))
          ..i16(s16(72, font.lineGap))
          ..u16(u16(74, font.ascender.abs()))
          ..u16(u16(76, font.descender.abs()))
          ..u32(1) // ulCodePageRange1: Latin 1
          ..u32(0)
          ..i16(s16(86, 0))
          ..i16(s16(88, 0))
          ..u16(0)
          ..u16(32)
          ..u16(1))
        .take();
  }

  Uint8List _cmap() {
    final map = <int, int>{};
    for (var g = 1; g < subset.length; g++) {
      final cp = subset.codepointOfGlyph(g);
      if (cp != null) map[cp] = g;
    }
    final bmp = map.keys.where((c) => c <= 0xFFFF).toList()..sort();
    final astral = map.keys.where((c) => c > 0xFFFF).toList()..sort();

    // Format 4: one segment per code point, plus the 0xFFFF terminator.
    final segCount = bmp.length + 1;
    final f4 = _Bytes();
    var entrySelector = 0;
    while ((1 << (entrySelector + 1)) <= segCount) {
      entrySelector++;
    }
    final searchRange = 2 * (1 << entrySelector);
    final length = 16 + segCount * 8;
    f4
      ..u16(4)
      ..u16(length)
      ..u16(0)
      ..u16(segCount * 2)
      ..u16(searchRange)
      ..u16(entrySelector)
      ..u16(segCount * 2 - searchRange);
    for (final c in bmp) {
      f4.u16(c);
    }
    f4
      ..u16(0xFFFF)
      ..u16(0);
    for (final c in bmp) {
      f4.u16(c);
    }
    f4.u16(0xFFFF);
    for (final c in bmp) {
      f4.u16((map[c]! - c) & 0xFFFF);
    }
    f4.u16(1);
    for (var i = 0; i < segCount; i++) {
      f4.u16(0);
    }
    final format4 = f4.take();

    Uint8List? format12;
    if (astral.isNotEmpty) {
      final all = [...bmp, ...astral];
      final f12 = _Bytes()
        ..u16(12)
        ..u16(0)
        ..u32(16 + all.length * 12)
        ..u32(0)
        ..u32(all.length);
      for (final c in all) {
        f12
          ..u32(c)
          ..u32(c)
          ..u32(map[c]!);
      }
      format12 = f12.take();
    }
    final numSub = format12 == null ? 1 : 2;
    final out = _Bytes()
      ..u16(0)
      ..u16(numSub)
      ..u16(3)
      ..u16(1)
      ..u32(4 + numSub * 8);
    if (format12 != null) {
      out
        ..u16(3)
        ..u16(10)
        ..u32(4 + numSub * 8 + format4.length);
    }
    out.add(format4);
    if (format12 != null) out.add(format12);
    return out.take();
  }

  Uint8List _name() {
    final family = subset.familyName;
    final ps = family.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
    final records = <int, String>{
      0: subset.sourceNotice.isEmpty
          ? 'Subset generated by Notemus'
          : subset.sourceNotice,
      1: family,
      2: 'Regular',
      3: '$ps-subset',
      4: family,
      5: 'Version 1.000',
      6: ps.isEmpty ? 'NotemusSubset' : ps,
    };
    final encoded = <int, List<int>>{
      for (final e in records.entries)
        e.key: [
          for (final u in e.value.codeUnits) ...[(u >> 8) & 0xFF, u & 0xFF],
        ],
    };
    final out = _Bytes()
      ..u16(0)
      ..u16(records.length)
      ..u16(6 + records.length * 12);
    var offset = 0;
    for (final id in encoded.keys) {
      final len = encoded[id]!.length;
      out
        ..u16(3)
        ..u16(1)
        ..u16(0x409)
        ..u16(id)
        ..u16(len)
        ..u16(offset);
      offset += len;
    }
    for (final id in encoded.keys) {
      out.add(encoded[id]!);
    }
    return out.take();
  }
}
