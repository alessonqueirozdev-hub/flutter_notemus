// packages/notemus_core/lib/src/text/opentype_layout.dart
//
// The part of OpenType layout that changes how wide a line of text is:
// ligatures (GSUB lookup types 1 and 4, behind the features a shaper turns on
// by default for horizontal text) and pair kerning (GPOS lookup type 2, or
// the legacy `kern` table when the font has no GPOS `kern` feature).
//
// Mark attachment, cursive attachment and contextual lookups do not change the
// advance of a run of Latin, Greek or Cyrillic text, so they are not read.
// Lookups run in lookup-list order over the whole glyph buffer, as the
// OpenType specification and HarfBuzz (the shaper inside Flutter's engine) do.
//
// Written from the Microsoft OpenType 1.9 specification (chapters "OpenType
// Layout Common Table Formats", "GSUB", "GPOS", "GDEF" and "kern").

import 'dart:typed_data';

import '../vector/font/sfnt_font.dart';

/// One glyph in a shaping buffer.
class ShapedGlyph {
  /// The glyph id in the font.
  int glyph;

  /// Index of the first UTF-16 code unit this glyph draws.
  int cluster;

  /// How many code points this glyph stands for (more than one after a
  /// ligature).
  int components;

  /// Advance in font units (`hmtx`), before kerning.
  int advance;

  /// Kerning added to [advance] by GPOS or `kern`, in font units.
  int kerning;

  /// Horizontal offset of the glyph from its pen position, in font units.
  int xOffset;

  ShapedGlyph(
    this.glyph,
    this.cluster, {
    this.components = 1,
    required this.advance,
    this.kerning = 0,
    this.xOffset = 0,
  });
}

/// The GSUB features a shaper applies to horizontal text by default (HarfBuzz
/// "common" plus "horizontal" features), restricted to the ones whose lookups
/// this reader understands.
const List<String> kDefaultGsubFeatures = [
  'ccmp',
  'locl',
  'rlig',
  'clig',
  'liga',
];

/// [kDefaultGsubFeatures] without the optional ligatures (`clig`, `liga`):
/// what a shaper applies to letter-spaced text.
const List<String> kSpacedGsubFeatures = ['ccmp', 'locl', 'rlig'];

/// The GPOS features read by default: pair kerning only.
const List<String> kDefaultGposFeatures = ['kern'];

/// GSUB ligatures and GPOS/`kern` pair adjustments of one [SfntFont].
class OpenTypeLayout {
  /// The font read.
  final SfntFont font;

  final _LayoutTable? _gsub;
  final _LayoutTable? _gpos;
  final _GlyphClasses? _gdef;
  final Map<int, int>? _kern;

  OpenTypeLayout._(this.font, this._gsub, this._gpos, this._gdef, this._kern);

  static final Expando<OpenTypeLayout> _cache = Expando('OpenTypeLayout');

  /// The layout tables of [font], read once and cached on the font.
  factory OpenTypeLayout.of(SfntFont font) =>
      _cache[font] ??= OpenTypeLayout._read(font);

  factory OpenTypeLayout._read(SfntFont font) {
    _LayoutTable? read(String tag) {
      final bytes = font.table(tag);
      if (bytes == null || bytes.length < 10) return null;
      try {
        return _LayoutTable(bytes, extensionType: tag == 'GPOS' ? 9 : 7);
      } on RangeError {
        return null;
      }
    }

    final gdefBytes = font.table('GDEF');
    _GlyphClasses? gdef;
    if (gdefBytes != null && gdefBytes.length >= 12) {
      final d = ByteData.sublistView(gdefBytes);
      final off = d.getUint16(4);
      if (off != 0) {
        try {
          gdef = _GlyphClasses(_ClassDef(d, off));
        } on RangeError {
          gdef = null;
        }
      }
    }
    final gpos = read('GPOS');
    Map<int, int>? kern;
    // The legacy table is only consulted when GPOS does not kern, as HarfBuzz
    // does.
    if (gpos == null || !gpos.hasFeature('kern')) {
      kern = _readKernTable(font.table('kern'));
    }
    return OpenTypeLayout._(font, read('GSUB'), gpos, gdef, kern);
  }

  /// True when the font has a GSUB table.
  bool get hasGsub => _gsub != null;

  /// True when the font kerns, through GPOS or the `kern` table.
  bool get hasKerning =>
      (_gpos?.hasFeature('kern') ?? false) || (_kern?.isNotEmpty ?? false);

  /// Applies the GSUB lookups of [features] for [script] to [glyphs].
  void substitute(
    List<ShapedGlyph> glyphs, {
    String script = 'latn',
    List<String> features = kDefaultGsubFeatures,
  }) {
    final table = _gsub;
    if (table == null || glyphs.isEmpty) return;
    for (final index in table.lookupsFor(script, features)) {
      final lookup = table.lookup(index);
      if (lookup == null) continue;
      _applySubstitution(table, lookup, glyphs);
    }
  }

  /// Applies pair kerning to [glyphs]: GPOS `kern` lookups for [script], or
  /// the `kern` table.
  void position(
    List<ShapedGlyph> glyphs, {
    String script = 'latn',
    List<String> features = kDefaultGposFeatures,
  }) {
    if (glyphs.length < 2) return;
    final table = _gpos;
    if (table != null && table.hasFeature('kern')) {
      for (final index in table.lookupsFor(script, features)) {
        final lookup = table.lookup(index);
        if (lookup == null) continue;
        _applyPositioning(table, lookup, glyphs);
      }
      return;
    }
    final kern = _kern;
    if (kern == null || kern.isEmpty) return;
    for (var i = 0; i + 1 < glyphs.length; i++) {
      final v = kern[(glyphs[i].glyph << 16) | glyphs[i + 1].glyph];
      if (v != null) glyphs[i].kerning += v;
    }
  }

  // ---------------------------------------------------------------------------
  // Skipping glyphs by lookup flag.

  bool _skip(int glyph, int flag) {
    if (flag & 0x0E == 0) return false;
    final gdef = _gdef;
    if (gdef == null) return false;
    final cls = gdef.classOf(glyph);
    if (cls == 1 && flag & 0x02 != 0) return true;
    if (cls == 2 && flag & 0x04 != 0) return true;
    if (cls == 3 && flag & 0x08 != 0) return true;
    return false;
  }

  int _next(List<ShapedGlyph> glyphs, int from, int flag) {
    var j = from;
    while (j < glyphs.length && _skip(glyphs[j].glyph, flag)) {
      j++;
    }
    return j;
  }

  // ---------------------------------------------------------------------------
  // GSUB

  void _applySubstitution(
    _LayoutTable table,
    _Lookup lookup,
    List<ShapedGlyph> glyphs,
  ) {
    for (var i = 0; i < glyphs.length; i++) {
      if (_skip(glyphs[i].glyph, lookup.flag)) continue;
      for (final sub in lookup.subtables) {
        if (sub.type == 1) {
          final g = _singleSubst(table.d, sub.offset, glyphs[i].glyph);
          if (g != null) {
            glyphs[i].glyph = g;
            glyphs[i].advance = font.advanceOf(g);
            break;
          }
        } else if (sub.type == 4 &&
            _ligature(table.d, sub.offset, glyphs, i, lookup.flag)) {
          break;
        }
      }
    }
  }

  int? _singleSubst(ByteData d, int st, int glyph) {
    final format = d.getUint16(st);
    final index = _coverage(d, st + d.getUint16(st + 2), glyph);
    if (index < 0) return null;
    if (format == 1) return (glyph + d.getInt16(st + 4)) & 0xFFFF;
    if (format == 2) {
      final count = d.getUint16(st + 4);
      if (index >= count) return null;
      return d.getUint16(st + 6 + index * 2);
    }
    return null;
  }

  bool _ligature(
    ByteData d,
    int st,
    List<ShapedGlyph> glyphs,
    int i,
    int flag,
  ) {
    if (d.getUint16(st) != 1) return false;
    final index = _coverage(d, st + d.getUint16(st + 2), glyphs[i].glyph);
    if (index < 0) return false;
    final setCount = d.getUint16(st + 4);
    if (index >= setCount) return false;
    final set = st + d.getUint16(st + 6 + index * 2);
    final ligCount = d.getUint16(set);
    for (var k = 0; k < ligCount; k++) {
      final lig = set + d.getUint16(set + 2 + k * 2);
      final ligGlyph = d.getUint16(lig);
      final compCount = d.getUint16(lig + 2);
      final positions = <int>[i];
      var j = i;
      var ok = true;
      for (var c = 1; c < compCount; c++) {
        j = _next(glyphs, j + 1, flag);
        if (j >= glyphs.length ||
            glyphs[j].glyph != d.getUint16(lig + 4 + (c - 1) * 2)) {
          ok = false;
          break;
        }
        positions.add(j);
      }
      if (!ok) continue;
      final first = glyphs[i];
      var components = first.components;
      for (final p in positions.skip(1)) {
        components += glyphs[p].components;
      }
      first
        ..glyph = ligGlyph
        ..components = components
        ..advance = font.advanceOf(ligGlyph);
      for (final p in positions.skip(1).toList().reversed) {
        glyphs.removeAt(p);
      }
      return true;
    }
    return false;
  }

  // ---------------------------------------------------------------------------
  // GPOS

  void _applyPositioning(
    _LayoutTable table,
    _Lookup lookup,
    List<ShapedGlyph> glyphs,
  ) {
    var i = 0;
    while (i < glyphs.length) {
      if (_skip(glyphs[i].glyph, lookup.flag)) {
        i++;
        continue;
      }
      final j = _next(glyphs, i + 1, lookup.flag);
      if (j >= glyphs.length) break;
      var advanceBy = 1;
      for (final sub in lookup.subtables) {
        if (sub.type != 2) continue;
        final r = _pair(table.d, sub.offset, glyphs[i].glyph, glyphs[j].glyph);
        if (r == null) continue;
        glyphs[i].kerning += r.first.xAdvance;
        glyphs[i].xOffset += r.first.xPlacement;
        glyphs[j].kerning += r.second.xAdvance;
        glyphs[j].xOffset += r.second.xPlacement;
        // A pair that also adjusts the second glyph consumes it.
        if (r.consumesSecond) advanceBy = j - i + 1;
        break;
      }
      i += advanceBy;
    }
  }

  ({_Value first, _Value second, bool consumesSecond})? _pair(
    ByteData d,
    int st,
    int left,
    int right,
  ) {
    final format = d.getUint16(st);
    final index = _coverage(d, st + d.getUint16(st + 2), left);
    if (index < 0) return null;
    final vf1 = d.getUint16(st + 4);
    final vf2 = d.getUint16(st + 6);
    final size1 = _valueSize(vf1);
    final size2 = _valueSize(vf2);
    if (format == 1) {
      final setCount = d.getUint16(st + 8);
      if (index >= setCount) return null;
      final set = st + d.getUint16(st + 10 + index * 2);
      final count = d.getUint16(set);
      final recordSize = 2 + size1 + size2;
      var lo = 0, hi = count - 1;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        final rec = set + 2 + mid * recordSize;
        final g = d.getUint16(rec);
        if (g < right) {
          lo = mid + 1;
        } else if (g > right) {
          hi = mid - 1;
        } else {
          return (
            first: _readValue(d, rec + 2, vf1),
            second: _readValue(d, rec + 2 + size1, vf2),
            consumesSecond: vf2 != 0,
          );
        }
      }
      return null;
    }
    if (format == 2) {
      final class1 = _ClassDef(d, st + d.getUint16(st + 8)).classOf(left);
      final class2 = _ClassDef(d, st + d.getUint16(st + 10)).classOf(right);
      final class1Count = d.getUint16(st + 12);
      final class2Count = d.getUint16(st + 14);
      if (class1 >= class1Count || class2 >= class2Count) return null;
      final rec = st + 16 + (class1 * class2Count + class2) * (size1 + size2);
      return (
        first: _readValue(d, rec, vf1),
        second: _readValue(d, rec + size1, vf2),
        consumesSecond: vf2 != 0,
      );
    }
    return null;
  }

  static int _valueSize(int format) {
    var n = 0;
    for (var bit = 0; bit < 8; bit++) {
      if (format & (1 << bit) != 0) n += 2;
    }
    return n;
  }

  static _Value _readValue(ByteData d, int p, int format) {
    var xPlacement = 0, xAdvance = 0;
    var q = p;
    if (format & 0x01 != 0) {
      xPlacement = d.getInt16(q);
      q += 2;
    }
    if (format & 0x02 != 0) q += 2;
    if (format & 0x04 != 0) xAdvance = d.getInt16(q);
    return _Value(xPlacement, xAdvance);
  }

  // ---------------------------------------------------------------------------
  // The legacy `kern` table (Microsoft version 0, format 0 subtables).

  static Map<int, int>? _readKernTable(Uint8List? bytes) {
    if (bytes == null || bytes.length < 4) return null;
    final d = ByteData.sublistView(bytes);
    if (d.getUint16(0) != 0) return null; // Apple's version 1 is not read.
    final pairs = <int, int>{};
    final nTables = d.getUint16(2);
    var p = 4;
    for (var t = 0; t < nTables && p + 6 <= bytes.length; t++) {
      final length = d.getUint16(p + 2);
      final coverage = d.getUint16(p + 4);
      final format = coverage >> 8;
      final horizontal = coverage & 0x1 != 0;
      final minimum = coverage & 0x2 != 0;
      final crossStream = coverage & 0x4 != 0;
      final override = coverage & 0x8 != 0;
      if (format == 0 && horizontal && !minimum && !crossStream) {
        final n = d.getUint16(p + 6);
        for (var k = 0; k < n; k++) {
          final r = p + 14 + k * 6;
          if (r + 6 > bytes.length) break;
          final key = (d.getUint16(r) << 16) | d.getUint16(r + 2);
          final v = d.getInt16(r + 4);
          pairs[key] = override ? v : (pairs[key] ?? 0) + v;
        }
      }
      if (length == 0) break;
      p += length;
    }
    return pairs;
  }
}

class _Value {
  final int xPlacement;
  final int xAdvance;
  const _Value(this.xPlacement, this.xAdvance);
}

/// Index of [glyph] in the coverage table at [p], or -1.
int _coverage(ByteData d, int p, int glyph) {
  final format = d.getUint16(p);
  if (format == 1) {
    final count = d.getUint16(p + 2);
    var lo = 0, hi = count - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final g = d.getUint16(p + 4 + mid * 2);
      if (g < glyph) {
        lo = mid + 1;
      } else if (g > glyph) {
        hi = mid - 1;
      } else {
        return mid;
      }
    }
    return -1;
  }
  if (format == 2) {
    final count = d.getUint16(p + 2);
    var lo = 0, hi = count - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final r = p + 4 + mid * 6;
      final start = d.getUint16(r);
      final end = d.getUint16(r + 2);
      if (glyph < start) {
        hi = mid - 1;
      } else if (glyph > end) {
        lo = mid + 1;
      } else {
        return d.getUint16(r + 4) + glyph - start;
      }
    }
  }
  return -1;
}

/// A class definition table.
class _ClassDef {
  final ByteData d;
  final int p;
  _ClassDef(this.d, this.p);

  int classOf(int glyph) {
    final format = d.getUint16(p);
    if (format == 1) {
      final start = d.getUint16(p + 2);
      final count = d.getUint16(p + 4);
      final i = glyph - start;
      return i >= 0 && i < count ? d.getUint16(p + 6 + i * 2) : 0;
    }
    if (format == 2) {
      final count = d.getUint16(p + 2);
      var lo = 0, hi = count - 1;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        final r = p + 4 + mid * 6;
        if (glyph < d.getUint16(r)) {
          hi = mid - 1;
        } else if (glyph > d.getUint16(r + 2)) {
          lo = mid + 1;
        } else {
          return d.getUint16(r + 4);
        }
      }
    }
    return 0;
  }
}

/// GDEF glyph classes (1 base, 2 ligature, 3 mark, 4 component), memoized.
class _GlyphClasses {
  final _ClassDef def;
  final Map<int, int> _memo = {};
  _GlyphClasses(this.def);
  int classOf(int glyph) => _memo[glyph] ??= def.classOf(glyph);
}

class _Subtable {
  final int type;
  final int offset;
  const _Subtable(this.type, this.offset);
}

class _Lookup {
  final int flag;
  final List<_Subtable> subtables;
  const _Lookup(this.flag, this.subtables);
}

/// A GSUB or GPOS table: script list, feature list and lookup list.
class _LayoutTable {
  final ByteData d;

  /// The lookup type of extension subtables: 7 in GSUB, 9 in GPOS.
  final int extensionType;
  late final int _scripts, _features, _lookups;
  final Map<String, List<int>> _lookupsMemo = {};
  final Map<int, _Lookup?> _lookupMemo = {};

  _LayoutTable(Uint8List bytes, {required this.extensionType})
    : d = ByteData.sublistView(bytes) {
    _scripts = d.getUint16(4);
    _features = d.getUint16(6);
    _lookups = d.getUint16(8);
  }

  String _tag(int p) => String.fromCharCodes([
    d.getUint8(p),
    d.getUint8(p + 1),
    d.getUint8(p + 2),
    d.getUint8(p + 3),
  ]);

  bool hasFeature(String tag) {
    if (_features == 0) return false;
    final count = d.getUint16(_features);
    for (var i = 0; i < count; i++) {
      if (_tag(_features + 2 + i * 6) == tag) return true;
    }
    return false;
  }

  /// The default language system of [script] (else `DFLT`, `dflt`, `latn`,
  /// else the first script), or -1.
  int _langSys(String script) {
    if (_scripts == 0) return -1;
    final count = d.getUint16(_scripts);
    int? find(String tag) {
      for (var i = 0; i < count; i++) {
        final r = _scripts + 2 + i * 6;
        if (_tag(r) == tag) return _scripts + d.getUint16(r + 4);
      }
      return null;
    }

    final s =
        find(script) ??
        find('DFLT') ??
        find('dflt') ??
        find('latn') ??
        (count > 0 ? _scripts + d.getUint16(_scripts + 6) : null);
    if (s == null) return -1;
    final def = d.getUint16(s);
    if (def != 0) return s + def;
    // No default language system: take the first one.
    if (d.getUint16(s + 2) > 0) return s + d.getUint16(s + 8);
    return -1;
  }

  /// Lookup indices, ascending, behind [features] in [script].
  List<int> lookupsFor(String script, List<String> features) {
    final key = '$script|${features.join(',')}';
    return _lookupsMemo.putIfAbsent(key, () {
      final ls = _langSys(script);
      if (ls < 0 || _features == 0) return const [];
      final indices = <int>{};
      final required = d.getUint16(ls + 2);
      final featureCount = d.getUint16(_features);
      void addFeature(int fi) {
        if (fi >= featureCount) return;
        final r = _features + 2 + fi * 6;
        final f = _features + d.getUint16(r + 4);
        final n = d.getUint16(f + 2);
        for (var k = 0; k < n; k++) {
          indices.add(d.getUint16(f + 4 + k * 2));
        }
      }

      if (required != 0xFFFF) addFeature(required);
      final n = d.getUint16(ls + 4);
      for (var k = 0; k < n; k++) {
        final fi = d.getUint16(ls + 6 + k * 2);
        if (fi >= featureCount) continue;
        if (features.contains(_tag(_features + 2 + fi * 6))) addFeature(fi);
      }
      return indices.toList()..sort();
    });
  }

  /// The lookup at [index], extension subtables resolved.
  _Lookup? lookup(int index) => _lookupMemo.putIfAbsent(index, () {
    if (_lookups == 0) return null;
    final count = d.getUint16(_lookups);
    if (index >= count) return null;
    final l = _lookups + d.getUint16(_lookups + 2 + index * 2);
    var type = d.getUint16(l);
    final flag = d.getUint16(l + 2);
    final n = d.getUint16(l + 4);
    final subs = <_Subtable>[];
    for (var k = 0; k < n; k++) {
      var st = l + d.getUint16(l + 6 + k * 2);
      var t = type;
      // Extension subtables: GSUB type 7, GPOS type 9 (both format 1).
      if (t == extensionType && d.getUint16(st) == 1) {
        t = d.getUint16(st + 2);
        st = st + d.getUint32(st + 4);
      }
      subs.add(_Subtable(t, st));
    }
    return _Lookup(flag, subs);
  });
}
