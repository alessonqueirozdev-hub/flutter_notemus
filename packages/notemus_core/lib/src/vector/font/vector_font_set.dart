// packages/notemus_core/lib/src/vector/font/vector_font_set.dart

import 'dart:typed_data';

import 'font_subsetter.dart';
import 'sfnt_font.dart';

/// The fonts a vector writer may embed, by family name.
///
/// Family names are matched the way the painters write them, with any
/// `packages/<package>/` prefix removed and case ignored, so a font registered
/// as `Bravura` serves `packages/flutter_notemus/Bravura` too.
class VectorFontSet {
  final Map<String, SfntFont> _fonts = {};

  VectorFontSet();

  /// Registers [font] under [family].
  void add(String family, SfntFont font) {
    _fonts[normalizeFamily(family)] = font;
  }

  /// Parses [bytes] and registers the font under [family].
  void addBytes(String family, Uint8List bytes) =>
      add(family, SfntFont.parse(bytes));

  /// True when no font is registered.
  bool get isEmpty => _fonts.isEmpty;

  /// The registered families (normalized).
  Iterable<String> get families => _fonts.keys;

  /// The font for [family], else the first of [fallback] that is registered.
  SfntFont? resolve(String family, [List<String> fallback = const []]) {
    final direct = _fonts[normalizeFamily(family)];
    if (direct != null) return direct;
    for (final f in fallback) {
      final hit = _fonts[normalizeFamily(f)];
      if (hit != null) return hit;
    }
    return null;
  }

  /// `packages/flutter_notemus/Bravura` -> `bravura`.
  static String normalizeFamily(String family) {
    var f = family.trim();
    if (f.startsWith('packages/')) {
      final slash = f.indexOf('/', 'packages/'.length);
      if (slash > 0) f = f.substring(slash + 1);
    }
    return f.toLowerCase();
  }

  /// `packages/flutter_notemus/Bravura` -> `Bravura`.
  static String displayFamily(String family) {
    var f = family.trim();
    if (f.startsWith('packages/')) {
      final slash = f.indexOf('/', 'packages/'.length);
      if (slash > 0) f = f.substring(slash + 1);
    }
    return f;
  }
}

/// The subsets one document uses: one per source font, created on first use.
class FontSubsetPool {
  final String prefix;
  final Map<SfntFont, FontSubset> _subsets = {};
  final List<FontSubset> _order = [];

  FontSubsetPool({this.prefix = 'NotemusFont'});

  /// The subset of [font], created when first asked for.
  FontSubset subsetOf(SfntFont font) => _subsets.putIfAbsent(font, () {
    final s = FontSubset(font, familyName: '$prefix${_order.length}');
    _order.add(s);
    return s;
  });

  /// Index of [font]'s subset in creation order.
  int indexOf(SfntFont font) => _order.indexOf(subsetOf(font));

  /// Every subset, in creation order.
  List<FontSubset> get subsets => List.unmodifiable(_order);
}
