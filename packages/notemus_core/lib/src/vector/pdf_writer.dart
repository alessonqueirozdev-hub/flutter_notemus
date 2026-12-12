// packages/notemus_core/lib/src/vector/pdf_writer.dart
//
// Writes display lists as the pages of a vector PDF (PDF 1.6). Pure Dart.
//
// Glyphs and words are real text: every font used is embedded as a subset
// (`/FontFile3 /Type1C`, a bare CFF written by FontSubset) in chunks of up to
// 255 glyphs, each a simple font whose character code is the subset glyph id,
// with a `/ToUnicode` map so text can be selected and searched. Text whose
// font is not available falls back to a standard 14 font (Times or
// Helvetica), not embedded, still selectable.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show ZLibEncoder;

import 'display_list.dart';
import 'font/font_subsetter.dart';
import 'font/sfnt_font.dart';
import 'font/vector_font_set.dart';

/// Document-level options of [PdfVectorWriter].
class PdfVectorOptions {
  final String? title;
  final String? author;
  final String? subject;
  final String creator;

  /// Deflate the content streams and fonts.
  final bool compress;

  /// Background colour (0xAARRGGBB) painted on every page, or null.
  final int? background;

  const PdfVectorOptions({
    this.title,
    this.author,
    this.subject,
    this.creator = 'Notemus',
    this.compress = true,
    this.background,
  });
}

/// One page to write: a display list and the factor from its user units to
/// PDF points.
class PdfVectorPage {
  final DisplayList content;

  /// User units per PDF point (1 when the display list is already in points).
  final double unitsPerPoint;

  const PdfVectorPage(this.content, {this.unitsPerPoint = 1});
}

/// Writes display lists as a vector PDF.
class PdfVectorWriter {
  final VectorFontSet fonts;
  final PdfVectorOptions options;

  PdfVectorWriter({
    VectorFontSet? fonts,
    this.options = const PdfVectorOptions(),
  }) : fonts = fonts ?? VectorFontSet();

  /// The PDF bytes for [pages].
  Uint8List write(List<PdfVectorPage> pages) => _PdfDocument(this).build(pages);
}

// -----------------------------------------------------------------------------

class _Obj {
  final int id;
  List<int> bytes = const [];
  _Obj(this.id);
}

class _FontChunk {
  final int sourceIndex;
  final SfntFont font;
  final FontSubset subset;
  final String resourceName;
  final _Obj fontObj;
  _FontChunk(
    this.sourceIndex,
    this.font,
    this.subset,
    this.resourceName,
    this.fontObj,
  );
  bool get full => subset.length >= 256;
}

class _Base14 {
  final String baseFont;
  final String resourceName;
  final _Obj obj;
  _Base14(this.baseFont, this.resourceName, this.obj);
}

class _PdfDocument {
  final PdfVectorWriter w;
  final List<_Obj> objects = [];
  final Map<SfntFont, List<_FontChunk>> chunks = {};
  final List<_FontChunk> allChunks = [];
  final Map<String, _Base14> base14 = {};
  final Map<int, String> alphaStates = {}; // alpha*1000 -> /GSn
  final List<_Obj> gsObjs = [];

  _PdfDocument(this.w);

  _Obj newObj() {
    final o = _Obj(objects.length + 1);
    objects.add(o);
    return o;
  }

  Uint8List build(List<PdfVectorPage> pages) {
    final catalog = newObj();
    final pagesObj = newObj();
    final info = newObj();
    final pageObjs = <_Obj>[];
    final contents = <_Obj>[];
    for (var i = 0; i < pages.length; i++) {
      pageObjs.add(newObj());
      contents.add(newObj());
    }
    final usedOnPage = <Set<String>>[];
    final gsOnPage = <Set<String>>[];
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      final fontsUsed = <String>{};
      final gsUsed = <String>{};
      final content = _PageContent(this, page, fontsUsed, gsUsed).build();
      contents[i].bytes = _stream(content, const {});
      usedOnPage.add(fontsUsed);
      gsOnPage.add(gsUsed);
    }
    // Fonts are written once every page has added its glyphs.
    for (final c in allChunks) {
      _writeFont(c);
    }
    for (final b in base14.values) {
      b.obj.bytes = ascii.encode(
        '<< /Type /Font /Subtype /Type1 /BaseFont /${b.baseFont} '
        '/Encoding /WinAnsiEncoding >>',
      );
    }
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      final wPt = page.content.size.width / page.unitsPerPoint;
      final hPt = page.content.size.height / page.unitsPerPoint;
      final fontRes = StringBuffer();
      for (final name in usedOnPage[i]) {
        fontRes.write('/$name ${_fontObjFor(name).id} 0 R ');
      }
      final gsRes = StringBuffer();
      for (final name in gsOnPage[i]) {
        final o = gsObjs[int.parse(name.substring(2))];
        gsRes.write('/$name ${o.id} 0 R ');
      }
      pageObjs[i].bytes = ascii.encode(
        '<< /Type /Page /Parent ${pagesObj.id} 0 R '
        '/MediaBox [0 0 ${_n(wPt)} ${_n(hPt)}] '
        '/Resources << /ProcSet [/PDF /Text] '
        '/Font << $fontRes>> /ExtGState << $gsRes>> >> '
        '/Contents ${contents[i].id} 0 R >>',
      );
    }
    pagesObj.bytes = ascii.encode(
      '<< /Type /Pages /Kids [${pageObjs.map((o) => '${o.id} 0 R').join(' ')}] '
      '/Count ${pageObjs.length} >>',
    );
    catalog.bytes = ascii.encode(
      '<< /Type /Catalog /Pages ${pagesObj.id} 0 R >>',
    );
    final o = w.options;
    info.bytes = ascii.encode(
      '<< /Producer ${_textString('Notemus vector PDF writer')} '
      '/Creator ${_textString(o.creator)}'
      '${o.title != null ? ' /Title ${_textString(o.title!)}' : ''}'
      '${o.author != null ? ' /Author ${_textString(o.author!)}' : ''}'
      '${o.subject != null ? ' /Subject ${_textString(o.subject!)}' : ''}'
      ' >>',
    );

    final out = BytesBuilder();
    out.add(ascii.encode('%PDF-1.6\n'));
    out.add([0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);
    final offsets = <int>[];
    for (final obj in objects) {
      offsets.add(out.length);
      out.add(ascii.encode('${obj.id} 0 obj\n'));
      out.add(obj.bytes);
      out.add(ascii.encode('\nendobj\n'));
    }
    final xref = out.length;
    final sb = StringBuffer()
      ..write('xref\n0 ${objects.length + 1}\n')
      ..write('0000000000 65535 f \n');
    for (final off in offsets) {
      sb.write('${off.toString().padLeft(10, '0')} 00000 n \n');
    }
    sb
      ..write('trailer\n<< /Size ${objects.length + 1} ')
      ..write('/Root ${catalog.id} 0 R /Info ${info.id} 0 R >>\n')
      ..write('startxref\n$xref\n%%EOF\n');
    out.add(ascii.encode(sb.toString()));
    return out.takeBytes();
  }

  _Obj _fontObjFor(String resourceName) {
    for (final c in allChunks) {
      if (c.resourceName == resourceName) return c.fontObj;
    }
    return base14.values.firstWhere((b) => b.resourceName == resourceName).obj;
  }

  List<int> _stream(List<int> data, Map<String, String> extra) {
    final compress = w.options.compress;
    final body = compress ? const ZLibEncoder().encodeBytes(data) : data;
    final dict = StringBuffer('<< /Length ${body.length}');
    if (compress) dict.write(' /Filter /FlateDecode');
    extra.forEach((k, v) => dict.write(' /$k $v'));
    dict.write(' >>\nstream\n');
    return [
      ...ascii.encode(dict.toString()),
      ...body,
      ...ascii.encode('\nendstream'),
    ];
  }

  /// The chunk that holds [codepoint] of [font] (adding it when needed) and
  /// its character code there; null when the font lacks the code point.
  (_FontChunk, int)? codeFor(SfntFont font, int codepoint) {
    if (font.glyphIdFor(codepoint) == 0) return null;
    final list = chunks.putIfAbsent(font, () => []);
    for (final c in list) {
      final g = c.subset.glyphFor(codepoint);
      if (g != null) return (c, g);
    }
    if (list.isEmpty || list.last.full) {
      final sourceIndex = chunks.keys.toList().indexOf(font);
      final name = 'F${allChunks.length + 1}';
      final c = _FontChunk(
        sourceIndex,
        font,
        FontSubset(
          font,
          familyName: 'NotemusFont${sourceIndex}x${list.length}',
        ),
        name,
        newObj(),
      );
      list.add(c);
      allChunks.add(c);
    }
    final c = list.last;
    return (c, c.subset.addCodepoint(codepoint));
  }

  /// A standard 14 font for a text run without an embeddable font.
  _Base14 base14For(DlText r) {
    final families = [r.fontFamily, ...r.fontFallback].join(' ').toLowerCase();
    final sans =
        families.contains('sans') ||
        families.contains('arial') ||
        families.contains('helvetica');
    final bold = r.fontWeight >= 600;
    String name;
    if (sans) {
      name =
          'Helvetica${bold || r.italic ? '-' : ''}'
          '${bold ? 'Bold' : ''}${r.italic ? 'Oblique' : ''}';
    } else {
      name = bold && r.italic
          ? 'Times-BoldItalic'
          : bold
          ? 'Times-Bold'
          : r.italic
          ? 'Times-Italic'
          : 'Times-Roman';
    }
    return base14.putIfAbsent(
      name,
      () => _Base14(name, 'B${base14.length + 1}', newObj()),
    );
  }

  String alphaState(int alpha) {
    final key = (alpha * 1000 ~/ 255);
    return alphaStates.putIfAbsent(key, () {
      final o = newObj();
      o.bytes = ascii.encode(
        '<< /Type /ExtGState /ca ${_n(key / 1000)} /CA ${_n(key / 1000)} >>',
      );
      gsObjs.add(o);
      return 'GS${gsObjs.length - 1}';
    });
  }

  void _writeFont(_FontChunk c) {
    final s = c.subset;
    final upem = c.font.unitsPerEm;
    final tag = _subsetTag(allChunks.indexOf(c));
    final baseFont = '$tag+${s.familyName}';
    final cff = s.toCff(builtInEncoding: true);
    final file = newObj()..bytes = _stream(cff, const {'Subtype': '/Type1C'});
    final box = [for (final v in s.bbox) (v * 1000 / upem).round()];
    final bbox = box.join(' ');
    // The subset's ink box: hhea values of music fonts (Bravura: +-2012) are
    // line spacing, not glyph extents, and viewers flag them as bogus.
    final ascent = box[3];
    final descent = box[1];
    final descriptor = newObj()
      ..bytes = ascii.encode(
        '<< /Type /FontDescriptor /FontName /$baseFont /Flags 4 '
        '/FontBBox [$bbox] /ItalicAngle 0 /Ascent $ascent /Descent $descent '
        '/CapHeight $ascent /StemV 80 /FontFile3 ${file.id} 0 R >>',
      );
    final n = s.length - 1;
    final widths = [
      for (var g = 1; g <= n; g++) _n(s.advanceOf(g) * 1000 / upem),
    ].join(' ');
    final names = [
      for (var g = 1; g <= n; g++) '/${s.glyphNameOf(g)}',
    ].join(' ');
    final toUnicode = newObj()
      ..bytes = _stream(ascii.encode(_toUnicodeCMap(s)), const {});
    c.fontObj.bytes = ascii.encode(
      '<< /Type /Font /Subtype /Type1 /BaseFont /$baseFont '
      '/FirstChar 1 /LastChar ${n < 1 ? 1 : n} /Widths [${n < 1 ? '0' : widths}] '
      '/Encoding << /Type /Encoding /Differences [1 $names] >> '
      '/FontDescriptor ${descriptor.id} 0 R /ToUnicode ${toUnicode.id} 0 R >>',
    );
  }

  static String _subsetTag(int i) {
    final chars = List.filled(6, 'A');
    var v = i;
    for (var k = 5; k >= 0 && v > 0; k--) {
      chars[k] = String.fromCharCode(0x41 + v % 26);
      v ~/= 26;
    }
    return chars.join();
  }

  static String _toUnicodeCMap(FontSubset s) {
    final entries = <String>[];
    for (var g = 1; g < s.length; g++) {
      final cp = s.codepointOfGlyph(g);
      if (cp == null) continue;
      entries.add(
        '<${g.toRadixString(16).padLeft(2, '0').toUpperCase()}> '
        '<${_utf16Hex(cp)}>',
      );
    }
    final sb = StringBuffer()
      ..writeln('/CIDInit /ProcSet findresource begin')
      ..writeln('12 dict begin')
      ..writeln('begincmap')
      ..writeln(
        '/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) '
        '/Supplement 0 >> def',
      )
      ..writeln('/CMapName /Adobe-Identity-UCS def')
      ..writeln('/CMapType 2 def')
      ..writeln('1 begincodespacerange')
      ..writeln('<00> <FF>')
      ..writeln('endcodespacerange');
    for (var i = 0; i < entries.length; i += 100) {
      final part = entries.sublist(
        i,
        i + 100 > entries.length ? entries.length : i + 100,
      );
      sb.writeln('${part.length} beginbfchar');
      part.forEach(sb.writeln);
      sb.writeln('endbfchar');
    }
    sb
      ..writeln('endcmap')
      ..writeln('CMapName currentdict /CMap defineresource pop')
      ..writeln('end')
      ..writeln('end');
    return sb.toString();
  }

  static String _utf16Hex(int cp) {
    if (cp <= 0xFFFF) return cp.toRadixString(16).padLeft(4, '0').toUpperCase();
    final v = cp - 0x10000;
    final hi = 0xD800 + (v >> 10), lo = 0xDC00 + (v & 0x3FF);
    return '${hi.toRadixString(16)}${lo.toRadixString(16)}'.toUpperCase();
  }

  static String _textString(String s) {
    final asciiOnly = s.codeUnits.every((c) => c >= 0x20 && c < 0x7F);
    if (asciiOnly) {
      return '(${s.replaceAll(r'\', r'\\').replaceAll('(', r'\(').replaceAll(')', r'\)')})';
    }
    final hex = StringBuffer('<FEFF');
    for (final u in s.codeUnits) {
      hex.write(u.toRadixString(16).padLeft(4, '0').toUpperCase());
    }
    hex.write('>');
    return hex.toString();
  }
}

String _n(double v) {
  if (v.isNaN || v.isInfinite) return '0';
  var s = v.toStringAsFixed(4);
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '');
    if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  }
  if (s == '-0') s = '0';
  return s;
}

/// Writes the content stream of one page.
class _PageContent {
  final _PdfDocument doc;
  final PdfVectorPage page;
  final Set<String> fontsUsed;
  final Set<String> gsUsed;
  final StringBuffer sb = StringBuffer();
  int currentClip = -1;

  _PageContent(this.doc, this.page, this.fontsUsed, this.gsUsed);

  DisplayList get list => page.content;

  List<int> build() {
    final h = list.size.height / page.unitsPerPoint;
    final k = 1 / page.unitsPerPoint;
    // User space: y down, in display-list units.
    sb.writeln('${_n(k)} 0 0 ${_n(-k)} 0 ${_n(h)} cm');
    if (doc.w.options.background case final bg?) {
      _fillColor(bg);
      sb.writeln('0 0 ${_n(list.size.width)} ${_n(list.size.height)} re f');
    }
    for (final c in list.commands) {
      _command(c);
    }
    if (currentClip >= 0) sb.writeln('Q');
    return latin1.encode(sb.toString());
  }

  void _setClip(int clip) {
    if (clip == currentClip) return;
    if (currentClip >= 0) sb.writeln('Q');
    currentClip = clip;
    if (clip < 0) return;
    sb.writeln('q');
    final chain = <int>[];
    for (var i = clip; i >= 0; i = list.clips[i].parent) {
      chain.add(i);
    }
    for (final i in chain.reversed) {
      final c = list.clips[i];
      final r = c.rect;
      if (r != null) {
        sb.write(
          '${_n(r.left)} ${_n(r.top)} ${_n(r.width)} ${_n(r.height)} re ',
        );
      } else {
        _path(c.path);
      }
      sb.writeln(c.path.evenOdd ? 'W* n' : 'W n');
    }
  }

  void _fillColor(int color) {
    sb.writeln(
      '${_n(((color >> 16) & 0xFF) / 255)} ${_n(((color >> 8) & 0xFF) / 255)} '
      '${_n((color & 0xFF) / 255)} rg',
    );
  }

  void _strokeColor(int color) {
    sb.writeln(
      '${_n(((color >> 16) & 0xFF) / 255)} ${_n(((color >> 8) & 0xFF) / 255)} '
      '${_n((color & 0xFF) / 255)} RG',
    );
  }

  void _alpha(int color) {
    final a = (color >> 24) & 0xFF;
    if (a == 255) return;
    final name = doc.alphaState(a);
    gsUsed.add(name);
    sb.writeln('/$name gs');
  }

  void _paint(DlPaint p) {
    _alpha(p.color);
    if (p.stroke) {
      _strokeColor(p.color);
      sb.writeln('${_n(p.strokeWidth)} w');
      if (p.cap != DlStrokeCap.butt) sb.writeln('${p.cap.index} J');
      if (p.join != DlStrokeJoin.miter) sb.writeln('${p.join.index} j');
      if (p.miterLimit != 10) sb.writeln('${_n(p.miterLimit)} M');
    } else {
      _fillColor(p.color);
    }
  }

  void _path(DlPath path) {
    var cx = 0.0, cy = 0.0;
    for (final s in path.segments) {
      switch (s) {
        case DlMoveTo():
          sb.write('${_n(s.x)} ${_n(s.y)} m ');
          cx = s.x;
          cy = s.y;
        case DlLineTo():
          sb.write('${_n(s.x)} ${_n(s.y)} l ');
          cx = s.x;
          cy = s.y;
        case DlQuadTo():
          final x1 = cx + 2 / 3 * (s.x1 - cx), y1 = cy + 2 / 3 * (s.y1 - cy);
          final x2 = s.x + 2 / 3 * (s.x1 - s.x);
          final y2 = s.y + 2 / 3 * (s.y1 - s.y);
          sb.write(
            '${_n(x1)} ${_n(y1)} ${_n(x2)} ${_n(y2)} ${_n(s.x)} ${_n(s.y)} c ',
          );
          cx = s.x;
          cy = s.y;
        case DlCubicTo():
          sb.write(
            '${_n(s.x1)} ${_n(s.y1)} ${_n(s.x2)} ${_n(s.y2)} '
            '${_n(s.x)} ${_n(s.y)} c ',
          );
          cx = s.x;
          cy = s.y;
        case DlClose():
          sb.write('h ');
      }
    }
  }

  void _command(DlCommand c) {
    final color = switch (c) {
      DlLine(:final paint) => paint.color,
      DlRect(:final paint) => paint.color,
      DlOval(:final paint) => paint.color,
      DlPathCommand(:final paint) => paint.color,
      DlGlyph(:final color) => color,
      DlText(:final color) => color,
    };
    if ((color >> 24) & 0xFF == 0) return;
    _setClip(c.clip);
    sb.writeln('q');
    final t = c.transform;
    if (!t.isIdentity) {
      sb.writeln(
        '${_n(t.a)} ${_n(t.b)} ${_n(t.c)} ${_n(t.d)} ${_n(t.e)} ${_n(t.f)} cm',
      );
    }
    switch (c) {
      case DlLine(:final p1, :final p2, :final paint):
        _paint(
          DlPaint(
            color: paint.color,
            stroke: true,
            strokeWidth: paint.strokeWidth,
            cap: paint.cap,
            join: paint.join,
            miterLimit: paint.miterLimit,
          ),
        );
        sb.writeln('${_n(p1.dx)} ${_n(p1.dy)} m ${_n(p2.dx)} ${_n(p2.dy)} l S');
      case DlRect(:final rect, :final paint):
        _paint(paint);
        sb.writeln(
          '${_n(rect.left)} ${_n(rect.top)} ${_n(rect.width)} '
          '${_n(rect.height)} re ${paint.stroke ? 'S' : 'f'}',
        );
      case DlOval(:final rect, :final paint):
        _paint(paint);
        _path(DlPath.oval(rect));
        sb.writeln(paint.stroke ? 'S' : 'f');
      case DlPathCommand(:final path, :final paint):
        _paint(paint);
        _path(path);
        sb.writeln(
          paint.stroke
              ? 'S'
              : path.evenOdd
              ? 'f*'
              : 'f',
        );
      case DlGlyph():
        _glyph(c);
      case DlText():
        _text(c);
    }
    sb.writeln('Q');
  }

  void _glyph(DlGlyph g) {
    final font = doc.w.fonts.resolve(g.fontFamily);
    if (font == null) return;
    final hit = doc.codeFor(font, g.codepoint);
    if (hit == null) return;
    final (chunk, code) = hit;
    fontsUsed.add(chunk.resourceName);
    _alpha(g.color);
    _fillColor(g.color);
    sb.writeln(
      'BT /${chunk.resourceName} ${_n(g.fontSize)} Tf '
      '1 0 0 -1 ${_n(g.origin.dx)} ${_n(g.origin.dy)} Tm '
      '<${code.toRadixString(16).padLeft(2, '0')}> Tj ET',
    );
  }

  void _text(DlText r) {
    _alpha(r.color);
    _fillColor(r.color);
    final font = doc.w.fonts.resolve(
      r.fontFamily,
      r.fontFallback,
      r.fontWeight,
      r.italic,
    );
    final runes = <(int, int)>[]; // (code point, utf16 index)
    final units = r.text.codeUnits;
    for (var i = 0; i < units.length; i++) {
      var cp = units[i];
      if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < units.length) {
        cp = 0x10000 + ((cp - 0xD800) << 10) + (units[i + 1] - 0xDC00);
        runes.add((cp, i));
        i++;
        continue;
      }
      runes.add((cp, i));
    }
    final charX = r.charX;
    double xOf(int unitIndex) =>
        charX != null && unitIndex < charX.length ? charX[unitIndex] : 0;

    if (font == null) {
      final b = doc.base14For(r);
      fontsUsed.add(b.resourceName);
      sb.write('BT /${b.resourceName} ${_n(r.fontSize)} Tf ');
      if (charX == null) {
        sb.write(
          '1 0 0 -1 ${_n(r.origin.dx)} ${_n(r.origin.dy)} Tm '
          '(${_winAnsi(r.text)}) Tj ',
        );
      } else {
        for (final (cp, i) in runes) {
          sb.write(
            '1 0 0 -1 ${_n(r.origin.dx + xOf(i))} ${_n(r.origin.dy)} Tm '
            '(${_winAnsi(String.fromCharCode(cp))}) Tj ',
          );
        }
      }
      sb.writeln('ET');
      return;
    }

    // Split the run where the font chunk changes; place each piece at the
    // recorded x of its first character and adjust inside it with TJ so every
    // character lands where the screen put it.
    final synth = SyntheticStyle.of(
      font,
      weight: r.fontWeight,
      italic: r.italic,
      fontSize: r.fontSize,
    );
    if (synth.strokeWidth > 0) {
      // Fill and stroke the glyphs, as the engine's synthetic bold does.
      _strokeColor(r.color);
      sb.writeln('${_n(synth.strokeWidth)} w 1 j');
    }
    sb.write('BT ');
    if (synth.strokeWidth > 0) sb.write('2 Tr ');
    _FontChunk? current;
    final pieces = <({_FontChunk chunk, List<(int code, int index)> codes})>[];
    for (final (cp, i) in runes) {
      final hit = doc.codeFor(font, cp);
      if (hit == null) continue;
      final (chunk, code) = hit;
      if (current != chunk || pieces.isEmpty) {
        pieces.add((chunk: chunk, codes: []));
        current = chunk;
      }
      pieces.last.codes.add((code, i));
    }
    final upem = font.unitsPerEm;
    for (final piece in pieces) {
      fontsUsed.add(piece.chunk.resourceName);
      final first = piece.codes.first;
      sb.write(
        '/${piece.chunk.resourceName} ${_n(r.fontSize)} Tf '
        '1 0 ${_n(synth.skew)} -1 ${_n(r.origin.dx + xOf(first.$2))} '
        '${_n(r.origin.dy)} Tm [',
      );
      for (var k = 0; k < piece.codes.length; k++) {
        final (code, idx) = piece.codes[k];
        sb.write('<${code.toRadixString(16).padLeft(2, '0')}>');
        if (charX != null && k + 1 < piece.codes.length) {
          final advance =
              piece.chunk.subset.advanceOf(code) * r.fontSize / upem;
          final gap = xOf(piece.codes[k + 1].$2) - xOf(idx) - advance;
          if (gap.abs() > 1e-4) sb.write(' ${_n(-gap * 1000 / r.fontSize)} ');
        }
      }
      sb.write('] TJ ');
    }
    sb.writeln('ET');
  }

  static String _winAnsi(String s) {
    final sb = StringBuffer();
    for (final c in s.runes) {
      final ch = c < 256 ? c : 0x3F; // '?'
      if (ch == 0x28 || ch == 0x29 || ch == 0x5C) {
        sb.write('\\${String.fromCharCode(ch)}');
      } else if (ch < 0x20 || ch > 0x7E) {
        sb.write('\\${ch.toRadixString(8).padLeft(3, '0')}');
      } else {
        sb.writeCharCode(ch);
      }
    }
    return sb.toString();
  }
}
