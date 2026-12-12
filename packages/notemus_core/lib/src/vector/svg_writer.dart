// packages/notemus_core/lib/src/vector/svg_writer.dart
//
// Writes a DisplayList as an SVG 1.1 document. Pure Dart.

import 'dart:convert';

import '../geometry/geometry.dart';
import 'display_list.dart';
import 'font/font_subsetter.dart';
import 'font/sfnt_font.dart';
import 'font/vector_font_set.dart';

/// Options of [SvgWriter].
class SvgOptions {
  /// Draw music glyphs as `<path>` outlines (defined once in `<defs>` and
  /// placed with `<use>`) instead of `<text>` in an embedded font.
  final bool glyphsAsPaths;

  /// Draw text runs (lyrics, titles, tempo marks) as outlines too. Needs the
  /// text font in [SvgWriter.fonts]; runs whose font is missing stay text.
  final bool textAsPaths;

  /// Embed a subset of every font used by `<text>` as an `@font-face` with a
  /// `data:` URL. Without it, the SVG names the families and relies on the
  /// viewer having them.
  final bool embedFonts;

  /// Background colour (0xAARRGGBB) painted under everything, or null for a
  /// transparent document.
  final int? background;

  /// Stroke width used for hairlines (a stroke width of 0, which Flutter
  /// draws one device pixel wide).
  final double hairlineWidth;

  /// Decimal places kept in coordinates.
  final int precision;

  /// Document title (`<title>`).
  final String? title;

  /// Prefix of every generated id, so several SVGs can share one HTML page.
  final String idPrefix;

  /// Write `<g>` groups (with `id`, `class` and `data-*`) for the elements.
  final bool elementGroups;

  const SvgOptions({
    this.glyphsAsPaths = false,
    this.textAsPaths = false,
    this.embedFonts = true,
    this.background = 0xFFFFFFFF,
    this.hairlineWidth = 0.5,
    this.precision = 3,
    this.title,
    this.idPrefix = 'nm-',
    this.elementGroups = true,
  });

  /// These options with [background] replaced (null: transparent).
  SvgOptions withBackground(int? background) => SvgOptions(
    glyphsAsPaths: glyphsAsPaths,
    textAsPaths: textAsPaths,
    embedFonts: embedFonts,
    background: background,
    hairlineWidth: hairlineWidth,
    precision: precision,
    title: title,
    idPrefix: idPrefix,
    elementGroups: elementGroups,
  );
}

/// Turns a [DisplayList] into SVG 1.1 text.
///
/// ```dart
/// final fonts = VectorFontSet()..addBytes('Bravura', bravuraBytes);
/// final svg = SvgWriter(fonts: fonts).write(displayList);
/// ```
class SvgWriter {
  /// Fonts available for embedding and for outlines.
  final VectorFontSet fonts;
  final SvgOptions options;

  SvgWriter({VectorFontSet? fonts, this.options = const SvgOptions()})
    : fonts = fonts ?? VectorFontSet();

  /// Serializes [list].
  String write(DisplayList list) => _SvgDocument(this, list).build();
}

class _SvgDocument {
  final SvgWriter w;
  final DisplayList list;
  SvgOptions get o => w.options;

  final StringBuffer body = StringBuffer();
  final FontSubsetPool pool = FontSubsetPool();

  /// Fonts referenced by `<text>` (need an @font-face).
  final Set<FontSubset> textFonts = {};

  /// Glyph outlines referenced by `<use>`: id -> path data.
  final Map<String, String> glyphDefs = {};

  /// Clip ids used (to emit only those, with their ancestors).
  final Set<int> usedClips = {};

  _SvgDocument(this.w, this.list);

  String get p => o.idPrefix;

  String n(double v) {
    var s = v.toStringAsFixed(o.precision);
    if (s.contains('.')) {
      s = s.replaceFirst(RegExp(r'0+$'), '');
      if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    }
    if (s == '-0') s = '0';
    return s;
  }

  String build() {
    final size = list.size;
    _writeBody();

    final out = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8" standalone="no"?>')
      ..write(
        '<svg xmlns="http://www.w3.org/2000/svg" '
        'xmlns:xlink="http://www.w3.org/1999/xlink" version="1.1" '
        'width="${n(size.width)}" height="${n(size.height)}" '
        'viewBox="0 0 ${n(size.width)} ${n(size.height)}" '
        'class="${p}score">\n',
      );
    if (o.title != null) out.writeln('<title>${_esc(o.title!)}</title>');
    final notices = <String>{
      for (final s in pool.subsets)
        if (s.sourceNotice.isNotEmpty)
          'Glyph outlines from ${VectorFontSet.displayFamily(s.font.familyName ?? s.familyName)}: ${s.sourceNotice}',
    };
    if (notices.isNotEmpty) {
      out.writeln('<desc>${_esc(notices.join('\n'))}</desc>');
    }
    final defs = StringBuffer();
    if (textFonts.isNotEmpty && o.embedFonts) {
      defs.writeln('<style type="text/css"><![CDATA[');
      for (final s in pool.subsets) {
        if (!textFonts.contains(s)) continue;
        final data = base64.encode(s.toOpenType());
        defs.writeln(
          "@font-face{font-family:'${s.familyName}';"
          "src:url(data:font/otf;base64,$data) format('opentype');}",
        );
      }
      defs.writeln(']]></style>');
    }
    glyphDefs.forEach((id, d) {
      defs.writeln('<path id="$id" d="$d"/>');
    });
    final clips = <int>{};
    for (final c in usedClips) {
      var i = c;
      while (i >= 0 && clips.add(i)) {
        i = list.clips[i].parent;
      }
    }
    for (final i in clips.toList()..sort()) {
      final clip = list.clips[i];
      final parent = clip.parent >= 0
          ? ' clip-path="url(#${p}clip${clip.parent})"'
          : '';
      final r = clip.rect;
      final shape = r != null
          ? '<rect x="${n(r.left)}" y="${n(r.top)}" width="${n(r.width)}" '
                'height="${n(r.height)}"/>'
          : '<path d="${_pathData(clip.path, Affine2D.identity)}"'
                '${clip.path.evenOdd ? ' clip-rule="evenodd"' : ''}/>';
      defs.writeln(
        '<clipPath id="${p}clip$i" clipPathUnits="userSpaceOnUse"$parent>'
        '$shape</clipPath>',
      );
    }
    if (defs.isNotEmpty) {
      out
        ..writeln('<defs>')
        ..write(defs)
        ..writeln('</defs>');
    }
    if (o.background case final bg?) {
      out.writeln(
        '<rect x="0" y="0" width="${n(size.width)}" '
        'height="${n(size.height)}"${_fill(bg)}/>',
      );
    }
    out
      ..write(body)
      ..writeln('</svg>');
    return out.toString();
  }

  // ---------------------------------------------------------------------------

  void _writeBody() {
    final open = <int>[]; // element indices of the open <g> chain
    final seen = <String>{};
    for (final c in list.commands) {
      if (o.elementGroups) {
        final path = c.element >= 0
            ? [for (final e in list.elementPath(c.element)) e.index]
            : const <int>[];
        var common = 0;
        while (common < open.length &&
            common < path.length &&
            open[common] == path[common]) {
          common++;
        }
        while (open.length > common) {
          open.removeLast();
          body.writeln('</g>');
        }
        for (var k = common; k < path.length; k++) {
          final e = list.elements[path[k]];
          body.writeln(_groupTag(e, first: seen.add(e.id)));
          open.add(e.index);
        }
      }
      _command(c);
    }
    while (open.isNotEmpty) {
      open.removeLast();
      body.writeln('</g>');
    }
  }

  String _groupTag(DlElement e, {required bool first}) {
    final sb = StringBuffer('<g');
    if (first) sb.write(' id="${_esc(e.id)}"');
    sb.write(' class="$p${_esc(e.kind)}" data-id="${_esc(e.id)}"');
    e.data.forEach((k, v) {
      final key = k.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '-').toLowerCase();
      sb.write(' data-$key="${_esc(v)}"');
    });
    sb.write('>');
    return sb.toString();
  }

  /// Wraps [element] (an SVG tag without its clip) for [c]'s clip.
  void _emit(DlCommand c, String element, {bool baked = true}) {
    if (c.clip < 0) {
      body.writeln(element);
      return;
    }
    usedClips.add(c.clip);
    final ref = 'clip-path="url(#${p}clip${c.clip})"';
    if (baked) {
      // Coordinates are in page space: the clip can sit on the element.
      final i = element.indexOf(' ');
      body.writeln('${element.substring(0, i)} $ref${element.substring(i)}');
    } else {
      body.writeln('<g $ref>$element</g>');
    }
  }

  String _hex(int color) =>
      '#${(color & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  String _fill(int color) {
    final a = (color >> 24) & 0xFF;
    final hex = '#${(color & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    return a == 255
        ? ' fill="$hex"'
        : ' fill="$hex" fill-opacity="${n(a / 255)}"';
  }

  String _paintAttrs(DlPaint paint) {
    if (!paint.stroke) return _fill(paint.color);
    final a = paint.alpha;
    final hex = paint.hexRgb;
    final width = paint.strokeWidth <= 0 ? o.hairlineWidth : paint.strokeWidth;
    final sb = StringBuffer(' fill="none" stroke="$hex"');
    if (a != 255) sb.write(' stroke-opacity="${n(a / 255)}"');
    sb.write(' stroke-width="${n(width)}"');
    if (paint.cap != DlStrokeCap.butt) {
      sb.write(' stroke-linecap="${paint.cap.name}"');
    }
    if (paint.join != DlStrokeJoin.miter) {
      sb.write(' stroke-linejoin="${paint.join.name}"');
    }
    if (paint.join == DlStrokeJoin.miter && paint.miterLimit != 4) {
      sb.write(' stroke-miterlimit="${n(paint.miterLimit)}"');
    }
    return sb.toString();
  }

  String _matrix(Affine2D t) =>
      'matrix(${n(t.a)} ${n(t.b)} ${n(t.c)} ${n(t.d)} ${n(t.e)} ${n(t.f)})';

  void _command(DlCommand c) {
    final t = c.transform;
    final baked = t.isTranslation;
    final tx = baked ? t.e : 0.0, ty = baked ? t.f : 0.0;
    final tAttr = baked ? '' : ' transform="${_matrix(t)}"';
    switch (c) {
      case DlLine(:final p1, :final p2, :final paint):
        if (paint.isInvisible) return;
        final stroke = paint.stroke
            ? paint
            : DlPaint(
                color: paint.color,
                stroke: true,
                strokeWidth: paint.strokeWidth,
                cap: paint.cap,
                join: paint.join,
                miterLimit: paint.miterLimit,
              );
        _emit(
          c,
          '<line x1="${n(p1.dx + tx)}" y1="${n(p1.dy + ty)}" '
          'x2="${n(p2.dx + tx)}" y2="${n(p2.dy + ty)}"'
          '${_paintAttrs(stroke)}$tAttr/>',
          baked: baked,
        );
      case DlRect(:final rect, :final paint):
        if (paint.isInvisible) return;
        _emit(
          c,
          '<rect x="${n(rect.left + tx)}" y="${n(rect.top + ty)}" '
          'width="${n(rect.width)}" height="${n(rect.height)}"'
          '${_paintAttrs(paint)}$tAttr/>',
          baked: baked,
        );
      case DlOval(:final rect, :final paint):
        if (paint.isInvisible) return;
        final cx = (rect.left + rect.right) / 2 + tx;
        final cy = (rect.top + rect.bottom) / 2 + ty;
        _emit(
          c,
          '<ellipse cx="${n(cx)}" cy="${n(cy)}" rx="${n(rect.width / 2)}" '
          'ry="${n(rect.height / 2)}"${_paintAttrs(paint)}$tAttr/>',
          baked: baked,
        );
      case DlPathCommand(:final path, :final paint):
        if (paint.isInvisible || path.isEmpty) return;
        final rule = path.evenOdd && !paint.stroke
            ? ' fill-rule="evenodd"'
            : '';
        _emit(
          c,
          '<path d="${_pathData(path, baked ? Affine2D.translation(tx, ty) : Affine2D.identity)}"'
          '$rule${_paintAttrs(paint)}$tAttr/>',
          baked: baked,
        );
      case DlGlyph():
        _glyph(c, baked: baked);
      case DlText():
        _text(c, baked: baked);
    }
  }

  void _glyph(DlGlyph g, {required bool baked}) {
    if (((g.color >> 24) & 0xFF) == 0) return;
    final font = w.fonts.resolve(g.fontFamily);
    final t = g.transform;
    final origin = baked
        ? Offset2D(g.origin.dx + t.e, g.origin.dy + t.f)
        : g.origin;
    final nameAttr = g.name == null ? '' : ' data-glyph="${_esc(g.name!)}"';
    if (font != null && o.glyphsAsPaths) {
      final id = _glyphDef(font, font.glyphIdFor(g.codepoint));
      if (id != null) {
        final s = g.fontSize / font.unitsPerEm;
        var m = Affine2D(s, 0, 0, s, origin.dx, origin.dy);
        if (!baked) m = t.multiply(m);
        _emit(
          g,
          '<use xlink:href="#$id" transform="${_matrix(m)}"'
          '${_fill(g.color)}$nameAttr/>',
          baked: baked,
        );
        return;
      }
    }
    final family = _familyFor(
      font,
      g.fontFamily,
      const [],
      text: String.fromCharCode(g.codepoint),
    );
    final tAttr = baked ? '' : ' transform="${_matrix(t)}"';
    _emit(
      g,
      '<text x="${n(origin.dx)}" y="${n(origin.dy)}" font-family="$family" '
      'font-size="${n(g.fontSize)}"${_fill(g.color)}$nameAttr$tAttr>'
      '${_charRef(g.codepoint)}</text>',
      baked: baked,
    );
  }

  void _text(DlText r, {required bool baked}) {
    if (((r.color >> 24) & 0xFF) == 0 || r.text.isEmpty) return;
    final t = r.transform;
    final origin = baked
        ? Offset2D(r.origin.dx + t.e, r.origin.dy + t.f)
        : r.origin;
    final font = w.fonts.resolve(
      r.fontFamily,
      r.fontFallback,
      r.fontWeight,
      r.italic,
    );
    final charX = r.charX;
    final synth = font == null
        ? SyntheticStyle.none
        : SyntheticStyle.of(
            font,
            weight: r.fontWeight,
            italic: r.italic,
            fontSize: r.fontSize,
          );
    if (o.textAsPaths && font != null && charX != null) {
      final s = r.fontSize / font.unitsPerEm;
      final uses = StringBuffer();
      final units = r.text.codeUnits;
      for (var i = 0; i < units.length && i < charX.length; i++) {
        var cp = units[i];
        if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < units.length) {
          cp = 0x10000 + ((cp - 0xD800) << 10) + (units[i + 1] - 0xDC00);
        } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
          continue;
        }
        final gid = font.glyphIdFor(cp);
        if (gid == 0) continue;
        final id = _glyphDef(font, gid);
        if (id == null) continue;
        var m = Affine2D(
          s,
          0,
          -synth.skew * s,
          s,
          origin.dx + charX[i],
          origin.dy,
        );
        if (!baked) m = t.multiply(m);
        uses.write('<use xlink:href="#$id" transform="${_matrix(m)}"/>');
      }
      final bold = synth.strokeWidth > 0
          ? ' stroke="${_hex(r.color)}" stroke-width="${n(synth.strokeWidth / s)}"'
                ' stroke-linejoin="round"'
          : '';
      _emit(
        r,
        '<g${_fill(r.color)}$bold data-text="${_esc(r.text)}">$uses</g>',
        baked: false,
      );
      return;
    }
    final family = _familyFor(font, r.fontFamily, r.fontFallback, text: r.text);
    final xs = charX != null && charX.length == r.text.length
        ? [for (final x in charX) n(origin.dx + x)].join(' ')
        : n(origin.dx);
    final sb = StringBuffer(
      '<text x="$xs" y="${n(origin.dy)}" font-family="$family" '
      'font-size="${n(r.fontSize)}"',
    );
    final embedded = font != null && o.embedFonts;
    if (r.fontWeight != 400 && !embedded) {
      sb.write(' font-weight="${r.fontWeight}"');
    }
    if (r.italic && !embedded) sb.write(' font-style="italic"');
    if (embedded && synth.strokeWidth > 0) {
      // The embedded subset is the face the painter used; reproduce the
      // engine's synthetic bold instead of letting the viewer pick another.
      sb.write(
        ' stroke="${_hex(r.color)}" stroke-width="${n(synth.strokeWidth)}"'
        ' stroke-linejoin="round"',
      );
    }
    if (charX == null && r.letterSpacing != 0) {
      sb.write(' letter-spacing="${n(r.letterSpacing)}"');
    }
    sb.write(_fill(r.color));
    var textTransform = baked ? null : t;
    if (embedded && synth.skew != 0) {
      final skew = Affine2D(1, 0, -synth.skew, 1, synth.skew * origin.dy, 0);
      textTransform = textTransform == null
          ? skew
          : textTransform.multiply(skew);
    }
    if (textTransform != null) {
      sb.write(' transform="${_matrix(textTransform)}"');
    }
    sb.write(' xml:space="preserve">${_esc(r.text)}</text>');
    _emit(r, sb.toString(), baked: textTransform == null);
  }

  /// The `font-family` attribute value: the embedded subset first (when the
  /// font is available and embedding is on), then the painter's family and
  /// fallbacks as the viewer may know them.
  String _familyFor(
    SfntFont? font,
    String family,
    List<String> fallback, {
    String? text,
  }) {
    final names = <String>[];
    if (font != null && o.embedFonts) {
      final subset = pool.subsetOf(font);
      textFonts.add(subset);
      if (text != null) {
        for (final r in text.runes) {
          subset.addCodepoint(r);
        }
      }
      names.add(subset.familyName);
    }
    names.add(VectorFontSet.displayFamily(family));
    for (final f in fallback) {
      final d = VectorFontSet.displayFamily(f);
      if (!names.contains(d)) names.add(d);
    }
    return names
        .map((s) => s.contains(RegExp(r'[^A-Za-z0-9-]')) ? "'$s'" : s)
        .join(', ')
        .replaceAll('"', '');
  }

  String _charRef(int cp) {
    if (cp >= 0x20 && cp < 0x7F) return _esc(String.fromCharCode(cp));
    return '&#x${cp.toRadixString(16).toUpperCase()};';
  }

  /// Defines (once) the outline of [glyphId] of [font] in `<defs>`, y flipped
  /// so that the glyph's baseline origin sits at (0, 0). Also records the
  /// glyph in the font's subset so that `<text>` users share numbering.
  String? _glyphDef(SfntFont font, int glyphId) {
    if (glyphId == 0) return null;
    final subset = pool.subsetOf(font);
    final local = subset.addGlyph(glyphId);
    final fontIndex = pool.indexOf(font);
    final id = '${p}g$fontIndex-$local';
    glyphDefs.putIfAbsent(id, () {
      final outline = font.outline(glyphId);
      return _pathData(
        DlPath(outline.segments),
        const Affine2D(1, 0, 0, -1, 0, 0),
      );
    });
    return id;
  }

  String _pathData(DlPath path, Affine2D t) {
    final sb = StringBuffer();
    for (final s in path.segments) {
      switch (s) {
        case DlMoveTo():
          final q = t.applyXY(s.x, s.y);
          sb.write('M${n(q.dx)} ${n(q.dy)}');
        case DlLineTo():
          final q = t.applyXY(s.x, s.y);
          sb.write('L${n(q.dx)} ${n(q.dy)}');
        case DlQuadTo():
          final c = t.applyXY(s.x1, s.y1);
          final q = t.applyXY(s.x, s.y);
          sb.write('Q${n(c.dx)} ${n(c.dy)} ${n(q.dx)} ${n(q.dy)}');
        case DlCubicTo():
          final c1 = t.applyXY(s.x1, s.y1);
          final c2 = t.applyXY(s.x2, s.y2);
          final q = t.applyXY(s.x, s.y);
          sb.write(
            'C${n(c1.dx)} ${n(c1.dy)} ${n(c2.dx)} ${n(c2.dy)} '
            '${n(q.dx)} ${n(q.dy)}',
          );
        case DlClose():
          sb.write('Z');
      }
    }
    return sb.toString();
  }

  static String _esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}
