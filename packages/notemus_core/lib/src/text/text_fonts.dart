// packages/notemus_core/lib/src/text/text_fonts.dart
//
// Fonts for pure-Dart text, by family and style: which face draws a string in
// a given family, weight and slant, chosen the way Flutter's engine chooses
// (CSS Fonts Level 3 matching, as Skia's `SkFontStyleSet::matchStyleCSS3`
// does), and which faces of a fallback chain cover each character.

import 'dart:typed_data';

import '../vector/font/sfnt_font.dart';
import '../vector/font/vector_font_set.dart';

/// The faces of one family (regular, italic, bold, ...).
class TextFontFamily {
  /// The family name as registered.
  final String name;

  final List<SfntFont> _faces = [];

  /// Creates an empty family.
  TextFontFamily(this.name);

  /// The registered faces, in registration order.
  List<SfntFont> get faces => List.unmodifiable(_faces);

  /// Adds [font] to the family. A face with the same weight and slant as an
  /// earlier one replaces it.
  void add(SfntFont font) {
    _faces.removeWhere(
      (f) => f.weightClass == font.weightClass && f.isItalic == font.isItalic,
    );
    _faces.add(font);
  }

  /// The face that draws [weight] (100-900) and [italic], by the CSS Fonts
  /// Level 3 rules: slant first (an italic request takes an italic face when
  /// there is one), then weight (400 tries 500 next, 500 tries 400 next,
  /// lighter requests look lighter first, bolder ones bolder first).
  SfntFont? match({int weight = 400, bool italic = false}) {
    if (_faces.isEmpty) return null;
    var pool = _faces.where((f) => f.isItalic == italic).toList();
    if (pool.isEmpty) pool = _faces;
    return _closestWeight(pool, weight);
  }

  static SfntFont _closestWeight(List<SfntFont> pool, int weight) {
    SfntFont? exact;
    for (final f in pool) {
      if (f.weightClass == weight) exact = f;
    }
    if (exact != null) return exact;
    final lighter = pool.where((f) => f.weightClass < weight).toList()
      ..sort((a, b) => b.weightClass.compareTo(a.weightClass));
    final heavier = pool.where((f) => f.weightClass > weight).toList()
      ..sort((a, b) => a.weightClass.compareTo(b.weightClass));
    if (weight >= 400 && weight <= 500) {
      // 400 and 500 look between themselves first, up to 500.
      final upTo500 = heavier.where((f) => f.weightClass <= 500).toList();
      if (upTo500.isNotEmpty) return upTo500.first;
      if (lighter.isNotEmpty) return lighter.first;
      return heavier.first;
    }
    if (weight < 400) {
      return lighter.isNotEmpty ? lighter.first : heavier.first;
    }
    return heavier.isNotEmpty ? heavier.first : lighter.first;
  }
}

/// Every font pure-Dart text can use, by family.
///
/// Family names are matched like [VectorFontSet] matches them: case ignored
/// and any `packages/<package>/` prefix removed, so `Bravura` serves
/// `packages/flutter_notemus/Bravura` too.
class TextFontCollection {
  final Map<String, TextFontFamily> _families = {};

  /// Creates an empty collection.
  TextFontCollection();

  /// Registers [font] as a face of [family].
  void add(String family, SfntFont font) {
    _families
        .putIfAbsent(
          VectorFontSet.normalizeFamily(family),
          () => TextFontFamily(VectorFontSet.displayFamily(family)),
        )
        .add(font);
  }

  /// Parses [bytes] and registers the font as a face of [family].
  void addBytes(String family, Uint8List bytes) =>
      add(family, SfntFont.parse(bytes));

  /// The family registered as [family], or null.
  TextFontFamily? family(String family) =>
      _families[VectorFontSet.normalizeFamily(family)];

  /// True when no font is registered.
  bool get isEmpty => _families.isEmpty;

  /// The faces that [families] (a family and its fallbacks, in order) resolve
  /// to for [weight] and [italic]. Families that are not registered are
  /// skipped, as Flutter's engine skips them.
  List<SfntFont> resolve(
    List<String> families, {
    int weight = 400,
    bool italic = false,
  }) {
    final out = <SfntFont>[];
    for (final name in families) {
      final face = family(name)?.match(weight: weight, italic: italic);
      if (face != null && !out.contains(face)) out.add(face);
    }
    return out;
  }

  /// Every registered face, family by family.
  Iterable<SfntFont> get faces sync* {
    for (final f in _families.values) {
      yield* f.faces;
    }
  }

  /// A [VectorFontSet] with one face per family (the regular one when there
  /// is one), for the vector writers.
  VectorFontSet toVectorFontSet() {
    final set = VectorFontSet();
    for (final entry in _families.entries) {
      final face = entry.value.match();
      if (face != null) set.add(entry.key, face);
    }
    return set;
  }
}
