// packages/notemus_core/lib/src/vector/font/sfnt_font.dart
//
// A small OpenType reader: the tables a vector writer needs (head, hhea, hmtx,
// maxp, cmap, name, OS/2, post) and glyph outlines from either CFF
// charstrings (with global and local subroutines, CID-keyed or not) or
// TrueType `glyf` (simple and composite glyphs). Outlines come back as
// [DlPathSegment]s in font units, y up, as the font stores them.
//
// Written from the OpenType and CFF/Type 2 charstring specifications
// (Adobe TN #5176 and #5177, Microsoft OpenType 1.9).

import 'dart:convert';
import 'dart:typed_data';

import '../display_list.dart';

/// Thrown when font bytes cannot be read.
class FontFormatException extends FormatException {
  FontFormatException(super.message);
}

/// A glyph outline in font units (y up), plus its advance width.
class GlyphOutline {
  final List<DlPathSegment> segments;
  final int advance;

  const GlyphOutline(this.segments, this.advance);

  /// Bounding box of the control points, as `[xMin, yMin, xMax, yMax]`, or
  /// null for an empty glyph.
  List<double>? get controlBox {
    final b = DlPath(segments).controlBounds;
    if (b == null) return null;
    return [b.left, b.top, b.right, b.bottom];
  }
}

/// A parsed OpenType or TrueType font.
class SfntFont {
  /// The raw font file.
  final Uint8List bytes;
  final ByteData _data;
  final Map<String, ({int offset, int length})> _tables;

  /// Font units per em.
  late final int unitsPerEm;

  /// Number of glyphs (`maxp.numGlyphs`).
  late final int numGlyphs;

  /// `hhea` ascender, descender (negative) and line gap, in font units.
  late final int ascender, descender, lineGap;

  /// Font bounding box `[xMin, yMin, xMax, yMax]` from `head`.
  late final List<int> fontBox;

  late final List<int> _advances;
  late final List<int> _lsbs;
  late final Map<int, int> _cmap;

  /// True when the outlines are CFF (an `OTTO` font).
  late final bool isCff;

  _Cff? _cff;
  int _locFormat = 0;

  final Map<int, GlyphOutline> _outlineCache = {};

  SfntFont._(this.bytes) : _data = ByteData.sublistView(bytes), _tables = {} {
    _parse();
  }

  /// Parses [bytes] (an `.otf` or `.ttf` file). Throws [FontFormatException]
  /// when the bytes are not a font this reader understands.
  factory SfntFont.parse(Uint8List bytes) => SfntFont._(bytes);

  /// True when the font has table [tag].
  bool hasTable(String tag) => _tables.containsKey(tag);

  /// The raw bytes of table [tag], or null.
  Uint8List? table(String tag) {
    final t = _tables[tag];
    if (t == null) return null;
    return Uint8List.sublistView(bytes, t.offset, t.offset + t.length);
  }

  void _parse() {
    if (bytes.length < 12) throw FontFormatException('Font file too short');
    final version = _data.getUint32(0);
    if (version != 0x00010000 &&
        version != 0x4F54544F /* OTTO */ &&
        version != 0x74727565 /* true */ ) {
      throw FontFormatException(
        'Not an OpenType/TrueType font (0x${version.toRadixString(16)})',
      );
    }
    final numTables = _data.getUint16(4);
    for (var i = 0; i < numTables; i++) {
      final rec = 12 + i * 16;
      if (rec + 16 > bytes.length) throw FontFormatException('Truncated font');
      final tag = String.fromCharCodes(bytes, rec, rec + 4);
      final offset = _data.getUint32(rec + 8);
      final length = _data.getUint32(rec + 12);
      if (offset + length > bytes.length) {
        throw FontFormatException('Table $tag runs past the end of the file');
      }
      _tables[tag] = (offset: offset, length: length);
    }
    final head = _req('head');
    unitsPerEm = _data.getUint16(head + 18);
    fontBox = [
      _data.getInt16(head + 36),
      _data.getInt16(head + 38),
      _data.getInt16(head + 40),
      _data.getInt16(head + 42),
    ];
    _locFormat = _data.getInt16(head + 50);
    numGlyphs = _data.getUint16(_req('maxp') + 4);
    final hhea = _req('hhea');
    ascender = _data.getInt16(hhea + 4);
    descender = _data.getInt16(hhea + 6);
    lineGap = _data.getInt16(hhea + 8);
    final numberOfHMetrics = _data.getUint16(hhea + 34);
    final hmtx = _req('hmtx');
    _advances = List.filled(numGlyphs, 0);
    _lsbs = List.filled(numGlyphs, 0);
    var lastAdvance = 0;
    for (var g = 0; g < numGlyphs; g++) {
      if (g < numberOfHMetrics) {
        lastAdvance = _data.getUint16(hmtx + g * 4);
        _advances[g] = lastAdvance;
        _lsbs[g] = _data.getInt16(hmtx + g * 4 + 2);
      } else {
        _advances[g] = lastAdvance;
        final off = hmtx + numberOfHMetrics * 4 + (g - numberOfHMetrics) * 2;
        if (off + 2 <= bytes.length) _lsbs[g] = _data.getInt16(off);
      }
    }
    _cmap = _parseCmap();
    if (_tables.containsKey('CFF ')) {
      isCff = true;
      final t = _tables['CFF ']!;
      _cff = _Cff(Uint8List.sublistView(bytes, t.offset, t.offset + t.length));
    } else if (_tables.containsKey('glyf') && _tables.containsKey('loca')) {
      isCff = false;
    } else {
      throw FontFormatException('Font has neither CFF nor glyf outlines');
    }
  }

  int _req(String tag) {
    final t = _tables[tag];
    if (t == null) throw FontFormatException('Missing required table $tag');
    return t.offset;
  }

  /// Advance width of [glyphId], in font units.
  int advanceOf(int glyphId) =>
      glyphId >= 0 && glyphId < numGlyphs ? _advances[glyphId] : 0;

  /// Left side bearing of [glyphId], in font units.
  int lsbOf(int glyphId) =>
      glyphId >= 0 && glyphId < numGlyphs ? _lsbs[glyphId] : 0;

  /// Glyph id for [codepoint], or 0 (`.notdef`) when the font lacks it.
  int glyphIdFor(int codepoint) => _cmap[codepoint] ?? 0;

  /// Every mapped code point.
  Iterable<int> get codepoints => _cmap.keys;

  /// The glyph name from CFF `charset`, or null for TrueType fonts.
  String? glyphName(int glyphId) => _cff?.glyphName(glyphId);

  /// The outline of [glyphId] in font units, y up.
  GlyphOutline outline(int glyphId) {
    if (glyphId < 0 || glyphId >= numGlyphs) {
      return const GlyphOutline([], 0);
    }
    return _outlineCache.putIfAbsent(glyphId, () {
      final segs = isCff ? _cff!.outline(glyphId) : _glyfOutline(glyphId, 0);
      return GlyphOutline(segs, advanceOf(glyphId));
    });
  }

  /// The outline drawing [codepoint], or null when the font lacks it.
  GlyphOutline? outlineForCodepoint(int codepoint) {
    final g = _cmap[codepoint];
    return g == null ? null : outline(g);
  }

  /// `OS/2.usWeightClass` (400 when the table is missing).
  int get weightClass {
    final t = _tables['OS/2'];
    if (t == null || t.length < 6) return 400;
    return _data.getUint16(t.offset + 4);
  }

  /// True when `OS/2.fsSelection` or `head.macStyle` marks the face italic.
  bool get isItalic {
    final os2 = _tables['OS/2'];
    if (os2 != null && os2.length >= 64) {
      if (_data.getUint16(os2.offset + 62) & 1 != 0) return true;
    }
    final head = _tables['head']!;
    return _data.getUint16(head.offset + 44) & 2 != 0;
  }

  /// Family name (`name` ID 16, else 1), or null.
  String? get familyName => _name(16) ?? _name(1);

  /// PostScript name (`name` ID 6), or null.
  String? get postScriptName => _name(6);

  /// A `name` table string.
  String? _name(int nameId) {
    final t = _tables['name'];
    if (t == null) return null;
    final base = t.offset;
    final count = _data.getUint16(base + 2);
    final strings = base + _data.getUint16(base + 4);
    String? mac;
    for (var i = 0; i < count; i++) {
      final r = base + 6 + i * 12;
      final platform = _data.getUint16(r);
      final encoding = _data.getUint16(r + 2);
      final id = _data.getUint16(r + 6);
      final length = _data.getUint16(r + 8);
      final offset = _data.getUint16(r + 10);
      if (id != nameId) continue;
      final start = strings + offset;
      if (start + length > bytes.length) continue;
      if (platform == 3 || platform == 0) {
        final units = <int>[];
        for (var k = 0; k + 1 < length; k += 2) {
          units.add(_data.getUint16(start + k));
        }
        return String.fromCharCodes(units);
      }
      if (platform == 1 && encoding == 0) {
        mac = latin1.decode(bytes.sublist(start, start + length));
      }
    }
    return mac;
  }

  // ---------------------------------------------------------------------------
  // cmap

  Map<int, int> _parseCmap() {
    final t = _tables['cmap'];
    final map = <int, int>{};
    if (t == null) return map;
    final base = t.offset;
    final n = _data.getUint16(base + 2);
    int? best;
    var bestScore = -1;
    for (var i = 0; i < n; i++) {
      final r = base + 4 + i * 8;
      final platform = _data.getUint16(r);
      final encoding = _data.getUint16(r + 2);
      final offset = base + _data.getUint32(r + 4);
      final format = _data.getUint16(offset);
      var score = -1;
      if (format == 12 && (platform == 3 && encoding == 10 || platform == 0)) {
        score = 4;
      } else if (format == 4 && platform == 3 && encoding == 1) {
        score = 3;
      } else if (format == 4 && platform == 0) {
        score = 2;
      } else if (format == 4 && platform == 3 && encoding == 0) {
        score = 1; // symbol fonts
      }
      if (score > bestScore) {
        bestScore = score;
        best = offset;
      }
    }
    if (best == null) return map;
    final format = _data.getUint16(best);
    if (format == 4) {
      final segX2 = _data.getUint16(best + 6);
      final ends = best + 14;
      final starts = ends + segX2 + 2;
      final deltas = starts + segX2;
      final ranges = deltas + segX2;
      for (var s = 0; s < segX2 ~/ 2; s++) {
        final end = _data.getUint16(ends + s * 2);
        final start = _data.getUint16(starts + s * 2);
        final delta = _data.getInt16(deltas + s * 2);
        final rangeOffset = _data.getUint16(ranges + s * 2);
        for (var c = start; c <= end && c != 0xFFFF; c++) {
          int g;
          if (rangeOffset == 0) {
            g = (c + delta) & 0xFFFF;
          } else {
            final addr = ranges + s * 2 + rangeOffset + (c - start) * 2;
            if (addr + 2 > bytes.length) continue;
            g = _data.getUint16(addr);
            if (g != 0) g = (g + delta) & 0xFFFF;
          }
          if (g != 0) map[c] = g;
        }
      }
    } else if (format == 12) {
      final groups = _data.getUint32(best + 12);
      for (var i = 0; i < groups; i++) {
        final r = best + 16 + i * 12;
        final start = _data.getUint32(r);
        final end = _data.getUint32(r + 4);
        final glyph = _data.getUint32(r + 8);
        for (var c = start; c <= end; c++) {
          map[c] = glyph + (c - start);
        }
      }
    }
    return map;
  }

  // ---------------------------------------------------------------------------
  // glyf

  List<DlPathSegment> _glyfOutline(int glyphId, int depth) {
    if (depth > 8) return const [];
    final loca = _req('loca');
    final glyf = _req('glyf');
    int start, end;
    if (_locFormat == 0) {
      start = _data.getUint16(loca + glyphId * 2) * 2;
      end = _data.getUint16(loca + glyphId * 2 + 2) * 2;
    } else {
      start = _data.getUint32(loca + glyphId * 4);
      end = _data.getUint32(loca + glyphId * 4 + 4);
    }
    if (end <= start) return const [];
    var p = glyf + start;
    final numContours = _data.getInt16(p);
    p += 10;
    if (numContours >= 0) return _simpleGlyph(p, numContours);
    return _compositeGlyph(p, depth);
  }

  List<DlPathSegment> _simpleGlyph(int p, int numContours) {
    final endPts = <int>[];
    for (var i = 0; i < numContours; i++) {
      endPts.add(_data.getUint16(p));
      p += 2;
    }
    if (endPts.isEmpty) return const [];
    final numPoints = endPts.last + 1;
    final instrLen = _data.getUint16(p);
    p += 2 + instrLen;
    final flags = Uint8List(numPoints);
    for (var i = 0; i < numPoints;) {
      final f = bytes[p++];
      flags[i++] = f;
      if (f & 8 != 0) {
        var repeat = bytes[p++];
        while (repeat-- > 0 && i < numPoints) {
          flags[i++] = f;
        }
      }
    }
    final xs = List<int>.filled(numPoints, 0);
    final ys = List<int>.filled(numPoints, 0);
    var v = 0;
    for (var i = 0; i < numPoints; i++) {
      final f = flags[i];
      if (f & 2 != 0) {
        final d = bytes[p++];
        v += (f & 16 != 0) ? d : -d;
      } else if (f & 16 == 0) {
        v += _data.getInt16(p);
        p += 2;
      }
      xs[i] = v;
    }
    v = 0;
    for (var i = 0; i < numPoints; i++) {
      final f = flags[i];
      if (f & 4 != 0) {
        final d = bytes[p++];
        v += (f & 32 != 0) ? d : -d;
      } else if (f & 32 == 0) {
        v += _data.getInt16(p);
        p += 2;
      }
      ys[i] = v;
    }
    final out = <DlPathSegment>[];
    var first = 0;
    for (final last in endPts) {
      _emitQuadContour(out, xs, ys, flags, first, last);
      first = last + 1;
    }
    return out;
  }

  /// Converts one TrueType contour (on/off-curve points, implied midpoints)
  /// into move/line/quad segments.
  void _emitQuadContour(
    List<DlPathSegment> out,
    List<int> xs,
    List<int> ys,
    Uint8List flags,
    int first,
    int last,
  ) {
    final n = last - first + 1;
    if (n <= 0) return;
    final pts = <(double, double, bool)>[
      for (var i = first; i <= last; i++)
        (xs[i].toDouble(), ys[i].toDouble(), flags[i] & 1 != 0),
    ];
    // Start the walk on an on-curve point; when there is none, on the implied
    // midpoint of the last and the first (both off-curve).
    final s = pts.indexWhere((p) => p.$3);
    final List<(double, double, bool)> walk;
    if (s >= 0) {
      walk = [...pts.sublist(s), ...pts.sublist(0, s)];
    } else {
      walk = [
        (
          (pts.last.$1 + pts.first.$1) / 2,
          (pts.last.$2 + pts.first.$2) / 2,
          true,
        ),
        ...pts,
      ];
    }
    out.add(DlMoveTo(walk[0].$1, walk[0].$2));
    (double, double)? ctrl;
    for (var i = 1; i <= walk.length; i++) {
      final p = i < walk.length ? walk[i] : walk[0];
      if (p.$3) {
        if (ctrl != null) {
          out.add(DlQuadTo(ctrl.$1, ctrl.$2, p.$1, p.$2));
        } else {
          out.add(DlLineTo(p.$1, p.$2));
        }
        ctrl = null;
      } else {
        if (ctrl != null) {
          out.add(
            DlQuadTo(
              ctrl.$1,
              ctrl.$2,
              (ctrl.$1 + p.$1) / 2,
              (ctrl.$2 + p.$2) / 2,
            ),
          );
        }
        ctrl = (p.$1, p.$2);
      }
    }
    out.add(const DlClose());
  }

  List<DlPathSegment> _compositeGlyph(int p, int depth) {
    final out = <DlPathSegment>[];
    while (true) {
      final flags = _data.getUint16(p);
      final glyphIndex = _data.getUint16(p + 2);
      p += 4;
      double dx, dy;
      if (flags & 1 != 0) {
        dx = _data.getInt16(p).toDouble();
        dy = _data.getInt16(p + 2).toDouble();
        p += 4;
      } else {
        dx = _data.getInt8(p).toDouble();
        dy = _data.getInt8(p + 1).toDouble();
        p += 2;
      }
      double a = 1, b = 0, c = 0, d = 1;
      double f2dot14(int at) => _data.getInt16(at) / 16384.0;
      if (flags & 8 != 0) {
        a = d = f2dot14(p);
        p += 2;
      } else if (flags & 0x40 != 0) {
        a = f2dot14(p);
        d = f2dot14(p + 2);
        p += 4;
      } else if (flags & 0x80 != 0) {
        a = f2dot14(p);
        b = f2dot14(p + 2);
        c = f2dot14(p + 4);
        d = f2dot14(p + 6);
        p += 8;
      }
      // ARGS_ARE_XY_VALUES (bit 1) is the common case; point matching is
      // treated as a zero offset.
      if (flags & 2 == 0) {
        dx = 0;
        dy = 0;
      }
      final t = Affine2D(a, b, c, d, dx, dy);
      out.addAll(
        DlPath(_glyfOutline(glyphIndex, depth + 1)).transformed(t).segments,
      );
      if (flags & 0x20 == 0) break; // MORE_COMPONENTS
    }
    return out;
  }
}

// -----------------------------------------------------------------------------
// CFF

/// One CFF INDEX: offsets to its items.
class _CffIndex {
  final List<int> starts;
  final List<int> ends;
  final int endOffset;
  _CffIndex(this.starts, this.ends, this.endOffset);

  int get count => starts.length;
}

class _Cff {
  final Uint8List b;
  late final ByteData _d = ByteData.sublistView(b);
  late final _CffIndex _strings;
  late final _CffIndex _gsubrs;
  late final _CffIndex _charStrings;
  late final List<int> _charset; // SID (or CID) per glyph
  late final bool _isCid;

  // Per-font-DICT private data: local subrs, default and nominal widths.
  final List<_CffPrivate> _privates = [];
  List<int>? _fdSelect;

  _Cff(this.b) {
    final hdrSize = b[2];
    final names = _index(hdrSize);
    final topDicts = _index(names.endOffset);
    _strings = _index(topDicts.endOffset);
    _gsubrs = _index(_strings.endOffset);
    final top = _dict(topDicts.starts[0], topDicts.ends[0]);
    final csOffset = top[17]!.first.toInt();
    _charStrings = _index(csOffset);
    _isCid = top.containsKey(1230); // ROS (12 30)
    final charsetOffset = (top[15]?.first ?? 0).toInt();
    _charset = _parseCharset(charsetOffset, _charStrings.count);
    if (_isCid && top.containsKey(1236)) {
      final fdArray = _index(top[1236]!.first.toInt());
      for (var i = 0; i < fdArray.count; i++) {
        final fd = _dict(fdArray.starts[i], fdArray.ends[i]);
        _privates.add(_private(fd));
      }
      _fdSelect = _parseFdSelect(top[1237]!.first.toInt(), _charStrings.count);
    } else {
      _privates.add(_private(top));
    }
  }

  _CffPrivate _private(Map<int, List<num>> dict) {
    final priv = dict[18];
    if (priv == null || priv.length < 2) {
      return _CffPrivate(null, 0, 0);
    }
    final size = priv[0].toInt();
    final offset = priv[1].toInt();
    final pd = _dict(offset, offset + size);
    _CffIndex? subrs;
    if (pd.containsKey(19)) subrs = _index(offset + pd[19]!.first.toInt());
    return _CffPrivate(
      subrs,
      (pd[20]?.first ?? 0).toDouble(),
      (pd[21]?.first ?? 0).toDouble(),
    );
  }

  _CffIndex _index(int at) {
    final count = _d.getUint16(at);
    if (count == 0) return _CffIndex(const [], const [], at + 2);
    final offSize = b[at + 2];
    int off(int i) {
      var v = 0;
      final p = at + 3 + i * offSize;
      for (var k = 0; k < offSize; k++) {
        v = (v << 8) | b[p + k];
      }
      return v;
    }

    final dataBase = at + 3 + (count + 1) * offSize - 1;
    final starts = <int>[];
    final ends = <int>[];
    for (var i = 0; i < count; i++) {
      starts.add(dataBase + off(i));
      ends.add(dataBase + off(i + 1));
    }
    return _CffIndex(starts, ends, dataBase + off(count));
  }

  /// Parses a DICT into operator -> operands. Two-byte operators are keyed
  /// as 1200 + second byte.
  Map<int, List<num>> _dict(int start, int end) {
    final out = <int, List<num>>{};
    final operands = <num>[];
    var p = start;
    while (p < end) {
      final b0 = b[p];
      if (b0 <= 21) {
        var op = b0;
        p++;
        if (b0 == 12) op = 1200 + b[p++];
        out[op] = List.of(operands);
        operands.clear();
      } else if (b0 == 28) {
        operands.add(_d.getInt16(p + 1));
        p += 3;
      } else if (b0 == 29) {
        operands.add(_d.getInt32(p + 1));
        p += 5;
      } else if (b0 == 30) {
        p++;
        final sb = StringBuffer();
        var done = false;
        while (!done) {
          final byte = b[p++];
          for (final nib in [byte >> 4, byte & 0xF]) {
            if (nib <= 9) {
              sb.write(nib);
            } else if (nib == 0xA) {
              sb.write('.');
            } else if (nib == 0xB) {
              sb.write('E');
            } else if (nib == 0xC) {
              sb.write('E-');
            } else if (nib == 0xE) {
              sb.write('-');
            } else if (nib == 0xF) {
              done = true;
              break;
            }
          }
        }
        operands.add(double.tryParse(sb.toString()) ?? 0);
      } else if (b0 >= 32 && b0 <= 246) {
        operands.add(b0 - 139);
        p++;
      } else if (b0 >= 247 && b0 <= 250) {
        operands.add((b0 - 247) * 256 + b[p + 1] + 108);
        p += 2;
      } else if (b0 >= 251 && b0 <= 254) {
        operands.add(-(b0 - 251) * 256 - b[p + 1] - 108);
        p += 2;
      } else {
        p++; // reserved
      }
    }
    return out;
  }

  List<int> _parseCharset(int offset, int nGlyphs) {
    final out = List<int>.filled(nGlyphs, 0);
    if (offset <= 2) {
      // Predefined ISOAdobe/Expert charsets: identity SIDs are good enough
      // for names we only use as labels.
      for (var i = 0; i < nGlyphs; i++) {
        out[i] = i;
      }
      return out;
    }
    final format = b[offset];
    var p = offset + 1;
    var g = 1;
    if (format == 0) {
      while (g < nGlyphs) {
        out[g++] = _d.getUint16(p);
        p += 2;
      }
    } else {
      while (g < nGlyphs) {
        final first = _d.getUint16(p);
        final nLeft = format == 1 ? b[p + 2] : _d.getUint16(p + 2);
        p += format == 1 ? 3 : 4;
        for (var k = 0; k <= nLeft && g < nGlyphs; k++) {
          out[g++] = first + k;
        }
      }
    }
    return out;
  }

  List<int> _parseFdSelect(int offset, int nGlyphs) {
    final out = List<int>.filled(nGlyphs, 0);
    final format = b[offset];
    if (format == 0) {
      for (var g = 0; g < nGlyphs; g++) {
        out[g] = b[offset + 1 + g];
      }
    } else if (format == 3) {
      final nRanges = _d.getUint16(offset + 1);
      for (var r = 0; r < nRanges; r++) {
        final first = _d.getUint16(offset + 3 + r * 3);
        final fd = b[offset + 5 + r * 3];
        final next = _d.getUint16(offset + 3 + (r + 1) * 3);
        for (var g = first; g < next && g < nGlyphs; g++) {
          out[g] = fd;
        }
      }
    }
    return out;
  }

  String? glyphName(int gid) {
    if (_isCid || gid >= _charset.length) return null;
    final sid = _charset[gid];
    if (sid < _standardStrings.length) return _standardStrings[sid];
    final i = sid - _standardStrings.length;
    if (i >= _strings.count) return null;
    return latin1.decode(b.sublist(_strings.starts[i], _strings.ends[i]));
  }

  static int _bias(int count) => count < 1240
      ? 107
      : count < 33900
      ? 1131
      : 32768;

  List<DlPathSegment> outline(int gid) {
    if (gid >= _charStrings.count) return const [];
    final priv = _privates[_fdSelect == null ? 0 : _fdSelect![gid]];
    final interp = _Type2Interpreter(
      b,
      _gsubrs,
      priv.subrs,
      _bias(_gsubrs.count),
      priv.subrs == null ? 0 : _bias(priv.subrs!.count),
    );
    interp.run(_charStrings.starts[gid], _charStrings.ends[gid]);
    interp.closeContour();
    return interp.out;
  }

  // Only the first entries matter for name lookup of real fonts' custom
  // glyphs (which have SIDs >= 391); the standard strings are listed so that
  // standard SIDs resolve to their names.
  static const List<String> _standardStrings = _cffStandardStrings;
}

class _CffPrivate {
  final _CffIndex? subrs;
  final double defaultWidthX;
  final double nominalWidthX;
  _CffPrivate(this.subrs, this.defaultWidthX, this.nominalWidthX);
}

/// A Type 2 charstring interpreter that only keeps the outline.
class _Type2Interpreter {
  final Uint8List b;
  final _CffIndex gsubrs;
  final _CffIndex? lsubrs;
  final int gbias, lbias;

  final List<DlPathSegment> out = [];
  final List<double> stack = [];
  final List<double> transient = List.filled(32, 0);
  double x = 0, y = 0;
  int nStems = 0;
  bool open = false;
  bool widthParsed = false;
  bool ended = false;
  int depth = 0;

  _Type2Interpreter(this.b, this.gsubrs, this.lsubrs, this.gbias, this.lbias);

  void closeContour() {
    if (open) {
      out.add(const DlClose());
      open = false;
    }
  }

  void moveTo(double dx, double dy) {
    closeContour();
    x += dx;
    y += dy;
    out.add(DlMoveTo(x, y));
    open = true;
  }

  void lineTo(double dx, double dy) {
    x += dx;
    y += dy;
    out.add(DlLineTo(x, y));
  }

  void curveTo(
    double dxa,
    double dya,
    double dxb,
    double dyb,
    double dxc,
    double dyc,
  ) {
    final x1 = x + dxa, y1 = y + dya;
    final x2 = x1 + dxb, y2 = y1 + dyb;
    x = x2 + dxc;
    y = y2 + dyc;
    out.add(DlCubicTo(x1, y1, x2, y2, x, y));
  }

  /// Drops the optional width argument the first stack-clearing operator may
  /// carry: present when the operand count differs from the expected parity.
  void _width(bool hasWidthWhenOdd) {
    if (widthParsed) return;
    widthParsed = true;
    if (hasWidthWhenOdd && stack.isNotEmpty) stack.removeAt(0);
  }

  void _stems() {
    _width(stack.length.isOdd);
    nStems += stack.length ~/ 2;
    stack.clear();
  }

  void run(int start, int end) {
    if (++depth > 10) return;
    var p = start;
    while (p < end && !ended) {
      final v = b[p];
      if (v >= 32) {
        if (v <= 246) {
          stack.add((v - 139).toDouble());
          p++;
        } else if (v <= 250) {
          stack.add(((v - 247) * 256 + b[p + 1] + 108).toDouble());
          p += 2;
        } else if (v <= 254) {
          stack.add((-(v - 251) * 256 - b[p + 1] - 108).toDouble());
          p += 2;
        } else {
          final raw =
              (b[p + 1] << 24) | (b[p + 2] << 16) | (b[p + 3] << 8) | b[p + 4];
          stack.add(raw.toSigned(32) / 65536.0);
          p += 5;
        }
        continue;
      }
      if (v == 28) {
        stack.add(((b[p + 1] << 8) | b[p + 2]).toSigned(16).toDouble());
        p += 3;
        continue;
      }
      p++;
      switch (v) {
        case 1: // hstem
        case 3: // vstem
        case 18: // hstemhm
        case 23: // vstemhm
          _stems();
        case 19: // hintmask
        case 20: // cntrmask
          // Pending operands are implicit vstem hints.
          if (stack.isNotEmpty) _stems();
          _width(false);
          p += (nStems + 7) >> 3;
        case 21: // rmoveto
          _width(stack.length > 2);
          moveTo(stack[stack.length - 2], stack[stack.length - 1]);
          stack.clear();
        case 22: // hmoveto
          _width(stack.length > 1);
          moveTo(stack.last, 0);
          stack.clear();
        case 4: // vmoveto
          _width(stack.length > 1);
          moveTo(0, stack.last);
          stack.clear();
        case 5: // rlineto
          for (var i = 0; i + 1 < stack.length; i += 2) {
            lineTo(stack[i], stack[i + 1]);
          }
          stack.clear();
        case 6: // hlineto
        case 7: // vlineto
          var horizontal = v == 6;
          for (final d in stack) {
            if (horizontal) {
              lineTo(d, 0);
            } else {
              lineTo(0, d);
            }
            horizontal = !horizontal;
          }
          stack.clear();
        case 8: // rrcurveto
          for (var i = 0; i + 5 < stack.length; i += 6) {
            curveTo(
              stack[i],
              stack[i + 1],
              stack[i + 2],
              stack[i + 3],
              stack[i + 4],
              stack[i + 5],
            );
          }
          stack.clear();
        case 24: // rcurveline
          var i = 0;
          for (; i + 6 < stack.length; i += 6) {
            curveTo(
              stack[i],
              stack[i + 1],
              stack[i + 2],
              stack[i + 3],
              stack[i + 4],
              stack[i + 5],
            );
          }
          if (i + 1 < stack.length) lineTo(stack[i], stack[i + 1]);
          stack.clear();
        case 25: // rlinecurve
          var i = 0;
          for (; i + 7 < stack.length; i += 2) {
            lineTo(stack[i], stack[i + 1]);
          }
          if (i + 5 < stack.length) {
            curveTo(
              stack[i],
              stack[i + 1],
              stack[i + 2],
              stack[i + 3],
              stack[i + 4],
              stack[i + 5],
            );
          }
          stack.clear();
        case 26: // vvcurveto
          var i = 0;
          var dx1 = 0.0;
          if (stack.length.isOdd) {
            dx1 = stack[0];
            i = 1;
          }
          for (; i + 3 < stack.length; i += 4) {
            curveTo(dx1, stack[i], stack[i + 1], stack[i + 2], 0, stack[i + 3]);
            dx1 = 0;
          }
          stack.clear();
        case 27: // hhcurveto
          var i = 0;
          var dy1 = 0.0;
          if (stack.length.isOdd) {
            dy1 = stack[0];
            i = 1;
          }
          for (; i + 3 < stack.length; i += 4) {
            curveTo(stack[i], dy1, stack[i + 1], stack[i + 2], stack[i + 3], 0);
            dy1 = 0;
          }
          stack.clear();
        case 30: // vhcurveto
        case 31: // hvcurveto
          var horizontal = v == 31;
          var i = 0;
          while (i + 3 < stack.length) {
            final last = stack.length - i == 5;
            final extra = last ? stack[i + 4] : 0.0;
            if (horizontal) {
              curveTo(
                stack[i],
                0,
                stack[i + 1],
                stack[i + 2],
                extra,
                stack[i + 3],
              );
            } else {
              curveTo(
                0,
                stack[i],
                stack[i + 1],
                stack[i + 2],
                stack[i + 3],
                extra,
              );
            }
            i += last ? 5 : 4;
            horizontal = !horizontal;
          }
          stack.clear();
        case 10: // callsubr
        case 29: // callgsubr
          if (stack.isEmpty) break;
          final local = v == 10;
          final index = stack.removeLast().toInt() + (local ? lbias : gbias);
          final subrs = local ? lsubrs : gsubrs;
          if (subrs != null && index >= 0 && index < subrs.count) {
            run(subrs.starts[index], subrs.ends[index]);
          }
        case 11: // return
          depth--;
          return;
        case 14: // endchar
          _width(stack.length == 1 || stack.length == 5);
          closeContour();
          ended = true;
          stack.clear();
        case 12:
          final op = b[p++];
          _escape(op);
        default:
          stack.clear();
      }
    }
    depth--;
  }

  void _escape(int op) {
    double pop() => stack.isEmpty ? 0 : stack.removeLast();
    switch (op) {
      case 35: // flex
        if (stack.length >= 12) {
          curveTo(stack[0], stack[1], stack[2], stack[3], stack[4], stack[5]);
          curveTo(stack[6], stack[7], stack[8], stack[9], stack[10], stack[11]);
        }
        stack.clear();
      case 34: // hflex
        if (stack.length >= 7) {
          final s = stack;
          final y0 = y;
          curveTo(s[0], 0, s[1], s[2], s[3], 0);
          curveTo(s[4], 0, s[5], y0 - y, s[6], 0);
        }
        stack.clear();
      case 36: // hflex1
        if (stack.length >= 9) {
          final s = stack;
          final y0 = y;
          curveTo(s[0], s[1], s[2], s[3], s[4], 0);
          curveTo(s[5], 0, s[6], s[7], s[8], y0 - (y + s[7]));
        }
        stack.clear();
      case 37: // flex1
        if (stack.length >= 11) {
          final s = stack;
          var dx = 0.0, dy = 0.0;
          for (var i = 0; i < 10; i += 2) {
            dx += s[i];
            dy += s[i + 1];
          }
          final horizontal = dx.abs() > dy.abs();
          curveTo(s[0], s[1], s[2], s[3], s[4], s[5]);
          curveTo(
            s[6],
            s[7],
            s[8],
            s[9],
            horizontal ? s[10] : -dx,
            horizontal ? -dy : s[10],
          );
        }
        stack.clear();
      // Arithmetic and storage operators (rare in real fonts).
      case 3: // and
        final b2 = pop(), a2 = pop();
        stack.add((a2 != 0 && b2 != 0) ? 1 : 0);
      case 4: // or
        final b2 = pop(), a2 = pop();
        stack.add((a2 != 0 || b2 != 0) ? 1 : 0);
      case 5: // not
        stack.add(pop() == 0 ? 1 : 0);
      case 9: // abs
        stack.add(pop().abs());
      case 10: // add
        final b2 = pop(), a2 = pop();
        stack.add(a2 + b2);
      case 11: // sub
        final b2 = pop(), a2 = pop();
        stack.add(a2 - b2);
      case 12: // div
        final b2 = pop(), a2 = pop();
        stack.add(b2 == 0 ? 0 : a2 / b2);
      case 14: // neg
        stack.add(-pop());
      case 15: // eq
        final b2 = pop(), a2 = pop();
        stack.add(a2 == b2 ? 1 : 0);
      case 18: // drop
        pop();
      case 20: // put
        final i = pop().toInt(), val = pop();
        if (i >= 0 && i < transient.length) transient[i] = val;
      case 21: // get
        final i = pop().toInt();
        stack.add(i >= 0 && i < transient.length ? transient[i] : 0);
      case 22: // ifelse
        final v2 = pop(), v1 = pop(), s2 = pop(), s1 = pop();
        stack.add(v1 <= v2 ? s1 : s2);
      case 23: // random
        stack.add(0.5);
      case 24: // mul
        final b2 = pop(), a2 = pop();
        stack.add(a2 * b2);
      case 26: // sqrt
        final a2 = pop();
        stack.add(a2 <= 0 ? 0 : _sqrt(a2));
      case 27: // dup
        final a2 = pop();
        stack
          ..add(a2)
          ..add(a2);
      case 28: // exch
        final b2 = pop(), a2 = pop();
        stack
          ..add(b2)
          ..add(a2);
      case 29: // index
        final i = pop().toInt();
        final at = stack.length - 1 - (i < 0 ? 0 : i);
        stack.add(at >= 0 ? stack[at] : 0);
      case 30: // roll
        final j = pop().toInt(), n = pop().toInt();
        if (n > 0 && n <= stack.length) {
          final part = stack.sublist(stack.length - n);
          stack.removeRange(stack.length - n, stack.length);
          final shift = ((j % n) + n) % n;
          stack.addAll([
            ...part.sublist(n - shift),
            ...part.sublist(0, n - shift),
          ]);
        }
      default:
        stack.clear();
    }
  }

  static double _sqrt(double v) {
    var r = v;
    for (var i = 0; i < 30; i++) {
      r = (r + v / r) / 2;
    }
    return r;
  }
}

/// The 391 CFF standard strings (Adobe TN #5176, Appendix A).
const List<String> _cffStandardStrings = [
  '.notdef', 'space', 'exclam', 'quotedbl', 'numbersign', 'dollar', //
  'percent', 'ampersand', 'quoteright', 'parenleft', 'parenright',
  'asterisk', 'plus', 'comma', 'hyphen', 'period', 'slash', 'zero', 'one',
  'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'colon',
  'semicolon', 'less', 'equal', 'greater', 'question', 'at', 'A', 'B', 'C',
  'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', 'N', 'O', 'P', 'Q', 'R',
  'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', 'bracketleft', 'backslash',
  'bracketright', 'asciicircum', 'underscore', 'quoteleft', 'a', 'b', 'c',
  'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'l', 'm', 'n', 'o', 'p', 'q', 'r',
  's', 't', 'u', 'v', 'w', 'x', 'y', 'z', 'braceleft', 'bar', 'braceright',
  'asciitilde', 'exclamdown', 'cent', 'sterling', 'fraction', 'yen',
  'florin', 'section', 'currency', 'quotesingle', 'quotedblleft',
  'guillemotleft', 'guilsinglleft', 'guilsinglright', 'fi', 'fl', 'endash',
  'dagger', 'daggerdbl', 'periodcentered', 'paragraph', 'bullet',
  'quotesinglbase', 'quotedblbase', 'quotedblright', 'guillemotright',
  'ellipsis', 'perthousand', 'questiondown', 'grave', 'acute', 'circumflex',
  'tilde', 'macron', 'breve', 'dotaccent', 'dieresis', 'ring', 'cedilla',
  'hungarumlaut', 'ogonek', 'caron', 'emdash', 'AE', 'ordfeminine', 'Lslash',
  'Oslash', 'OE', 'ordmasculine', 'ae', 'dotlessi', 'lslash', 'oslash', 'oe',
  'germandbls', 'onesuperior', 'logicalnot', 'mu', 'trademark', 'Eth',
  'onehalf', 'plusminus', 'Thorn', 'onequarter', 'divide', 'brokenbar',
  'degree', 'thorn', 'threequarters', 'twosuperior', 'registered', 'minus',
  'eth', 'multiply', 'threesuperior', 'copyright', 'Aacute', 'Acircumflex',
  'Adieresis', 'Agrave', 'Aring', 'Atilde', 'Ccedilla', 'Eacute',
  'Ecircumflex', 'Edieresis', 'Egrave', 'Iacute', 'Icircumflex', 'Idieresis',
  'Igrave', 'Ntilde', 'Oacute', 'Ocircumflex', 'Odieresis', 'Ograve',
  'Otilde', 'Scaron', 'Uacute', 'Ucircumflex', 'Udieresis', 'Ugrave',
  'Yacute', 'Ydieresis', 'Zcaron', 'aacute', 'acircumflex', 'adieresis',
  'agrave', 'aring', 'atilde', 'ccedilla', 'eacute', 'ecircumflex',
  'edieresis', 'egrave', 'iacute', 'icircumflex', 'idieresis', 'igrave',
  'ntilde', 'oacute', 'ocircumflex', 'odieresis', 'ograve', 'otilde',
  'scaron', 'uacute', 'ucircumflex', 'udieresis', 'ugrave', 'yacute',
  'ydieresis', 'zcaron', 'exclamsmall', 'Hungarumlautsmall',
  'dollaroldstyle', 'dollarsuperior', 'ampersandsmall', 'Acutesmall',
  'parenleftsuperior', 'parenrightsuperior', 'twodotenleader',
  'onedotenleader', 'zerooldstyle', 'oneoldstyle', 'twooldstyle',
  'threeoldstyle', 'fouroldstyle', 'fiveoldstyle', 'sixoldstyle',
  'sevenoldstyle', 'eightoldstyle', 'nineoldstyle', 'commasuperior',
  'threequartersemdash', 'periodsuperior', 'questionsmall', 'asuperior',
  'bsuperior', 'centsuperior', 'dsuperior', 'esuperior', 'isuperior',
  'lsuperior', 'msuperior', 'nsuperior', 'osuperior', 'rsuperior',
  'ssuperior', 'tsuperior', 'ff', 'ffi', 'ffl', 'parenleftinferior',
  'parenrightinferior', 'Circumflexsmall', 'hyphensuperior', 'Gravesmall',
  'Asmall', 'Bsmall', 'Csmall', 'Dsmall', 'Esmall', 'Fsmall', 'Gsmall',
  'Hsmall', 'Ismall', 'Jsmall', 'Ksmall', 'Lsmall', 'Msmall', 'Nsmall',
  'Osmall', 'Psmall', 'Qsmall', 'Rsmall', 'Ssmall', 'Tsmall', 'Usmall',
  'Vsmall', 'Wsmall', 'Xsmall', 'Ysmall', 'Zsmall', 'colonmonetary',
  'onefitted', 'rupiah', 'Tildesmall', 'exclamdownsmall', 'centoldstyle',
  'Lslashsmall', 'Scaronsmall', 'Zcaronsmall', 'Dieresissmall', 'Brevesmall',
  'Caronsmall', 'Gravesmall', 'Macronsmall', 'figuredash', 'hypheninferior',
  'Ogoneksmall', 'Ringsmall', 'Cedillasmall', 'questiondownsmall',
  'oneeighth', 'threeeighths', 'fiveeighths', 'seveneighths', 'onethird',
  'twothirds', 'zerosuperior', 'foursuperior', 'fivesuperior',
  'sixsuperior', 'sevensuperior', 'eightsuperior', 'ninesuperior',
  'zeroinferior', 'oneinferior', 'twoinferior', 'threeinferior',
  'fourinferior', 'fiveinferior', 'sixinferior', 'seveninferior',
  'eightinferior', 'nineinferior', 'centinferior', 'dollarinferior',
  'periodinferior', 'commainferior', 'Agravesmall', 'Aacutesmall',
  'Acircumflexsmall', 'Atildesmall', 'Adieresissmall', 'Aringsmall',
  'AEsmall', 'Ccedillasmall', 'Egravesmall', 'Eacutesmall',
  'Ecircumflexsmall', 'Edieresissmall', 'Igravesmall', 'Iacutesmall',
  'Icircumflexsmall', 'Idieresissmall', 'Ethsmall', 'Ntildesmall',
  'Ogravesmall', 'Oacutesmall', 'Ocircumflexsmall', 'Otildesmall',
  'Odieresissmall', 'OEsmall', 'Oslashsmall', 'Ugravesmall', 'Uacutesmall',
  'Ucircumflexsmall', 'Udieresissmall', 'Yacutesmall', 'Thornsmall',
  'Ydieresissmall', '001.000', '001.001', '001.002', '001.003', 'Black',
  'Bold', 'Book', 'Light', 'Medium', 'Regular', 'Roman', 'Semibold',
];

/// Synthetic bold and oblique, as Flutter's engine (Skia) applies them when a
/// style asks for a weight or slant the face does not have: the outline is
/// stroked (filled and stroked) by a width that falls from 1/24 of the font
/// size at 9 units to 1/32 at 36, and slanted by a skew of 0.25.
class SyntheticStyle {
  /// Stroke width to add for bold, 0 when not needed.
  final double strokeWidth;

  /// Horizontal skew (x += skew * -y in a y-up frame), 0 when not needed.
  final double skew;

  const SyntheticStyle(this.strokeWidth, this.skew);

  static const none = SyntheticStyle(0, 0);

  bool get isNone => strokeWidth == 0 && skew == 0;

  /// What [font] needs to show [weight] and [italic] at [fontSize].
  factory SyntheticStyle.of(
    SfntFont font, {
    required int weight,
    required bool italic,
    required double fontSize,
  }) {
    var stroke = 0.0;
    if (weight >= 600 && font.weightClass < 600) {
      final t = ((fontSize - 9) / (36 - 9)).clamp(0.0, 1.0);
      stroke = fontSize * (1 / 24 + (1 / 32 - 1 / 24) * t);
    }
    final skew = italic && !font.isItalic ? 0.25 : 0.0;
    return SyntheticStyle(stroke, skew);
  }
}
