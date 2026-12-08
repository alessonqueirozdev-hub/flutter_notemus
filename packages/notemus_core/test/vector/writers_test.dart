// Structure tests of the SVG and PDF writers on a hand-built display list.
// The Flutter package compares the rasterized output with the PNG export.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show ZLibDecoder;
import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

Uint8List _asset(String path) => File('../../assets/$path').readAsBytesSync();

/// A staff line, a notehead glyph inside a note element, a slur path, a
/// rotated glyph, a lyric and a clipped rectangle.
DisplayList _sample() {
  const id = Affine2D.identity;
  return DisplayList(
    size: const Size2D(200, 100),
    clips: [
      DlClip(
        parent: -1,
        path: DlPath.rect(const Rect2D.fromLTWH(0, 0, 150, 100)),
        rect: const Rect2D.fromLTWH(0, 0, 150, 100),
      ),
    ],
    elements: const [
      DlElement(index: 0, parent: -1, kind: 'staffLines', id: 'staffLines-1'),
      DlElement(
        index: 1,
        parent: -1,
        kind: 'note',
        id: 'n1',
        data: {'pitch': 'C5', 'measure': '1'},
      ),
      DlElement(index: 2, parent: -1, kind: 'slur', id: 'slur-1'),
    ],
    commands: [
      const DlLine(
        Offset2D(10, 40),
        Offset2D(190, 40),
        DlPaint(stroke: true, strokeWidth: 1.2),
        transform: id,
        clip: -1,
        element: 0,
      ),
      const DlGlyph(
        name: 'noteheadBlack',
        codepoint: 0xE0A4,
        fontFamily: 'packages/flutter_notemus/Bravura',
        fontSize: 48,
        origin: Offset2D(50, 40),
        color: 0xFF000000,
        transform: Affine2D.translation(5, 0),
        clip: -1,
        element: 1,
      ),
      const DlLine(
        Offset2D(63, 40),
        Offset2D(63, 10),
        DlPaint(stroke: true, strokeWidth: 1.5),
        transform: Affine2D.translation(5, 0),
        clip: -1,
        element: 1,
      ),
      DlPathCommand(
        const DlPath([
          DlMoveTo(40, 60),
          DlCubicTo(60, 75, 100, 75, 120, 60),
          DlQuadTo(80, 70, 40, 60),
          DlClose(),
        ]),
        const DlPaint(color: 0xFF203040),
        transform: id,
        clip: -1,
        element: 2,
      ),
      DlGlyph(
        name: 'gClef',
        codepoint: 0xE050,
        fontFamily: 'Bravura',
        fontSize: 48,
        origin: const Offset2D(0, 0),
        color: 0x80000000,
        transform: const Affine2D.translation(
          20,
          40,
        ).multiply(Affine2D.rotation(0.1)),
        clip: -1,
        element: -1,
      ),
      const DlText(
        text: 'Ave <&> Ma',
        fontFamily: 'Roboto',
        fontFallback: ['serif'],
        fontSize: 12,
        color: 0xFF000000,
        origin: Offset2D(30, 90),
        charX: [0, 7, 14, 17, 24, 31, 38, 45, 48, 57],
        width: 64,
        transform: id,
        clip: -1,
        element: -1,
      ),
      const DlRect(
        Rect2D.fromLTWH(140, 20, 40, 20),
        DlPaint(color: 0xFFFF0000),
        transform: id,
        clip: 0,
        element: -1,
      ),
    ],
  );
}

VectorFontSet _fonts() =>
    VectorFontSet()..addBytes('Bravura', _asset('smufl/Bravura.otf'));

void main() {
  group('SvgWriter', () {
    test('writes well-formed SVG 1.1 with element groups', () {
      final svg = SvgWriter(
        fonts: _fonts(),
        options: const SvgOptions(title: 'Sample'),
      ).write(_sample());
      final doc = XmlDocument.parse(svg);
      final root = doc.rootElement;
      expect(root.name.local, 'svg');
      expect(root.getAttribute('version'), '1.1');
      expect(root.getAttribute('viewBox'), '0 0 200 100');
      expect(root.getAttribute('xmlns'), 'http://www.w3.org/2000/svg');

      final note = doc
          .findAllElements('g')
          .firstWhere((g) => g.getAttribute('id') == 'n1');
      expect(note.getAttribute('class'), 'nm-note');
      expect(note.getAttribute('data-pitch'), 'C5');
      expect(note.getAttribute('data-measure'), '1');
      // The notehead keeps its identity and its translated origin.
      final head = note.findElements('text').single;
      expect(head.getAttribute('data-glyph'), 'noteheadBlack');
      expect(head.getAttribute('x'), '55');
      expect(head.innerText, '');
      expect(head.getAttribute('font-family'), startsWith('NotemusFont0'));

      // The font subset is embedded once, with the OFL notice.
      final style = doc.findAllElements('style').single.innerText;
      expect(RegExp('@font-face').allMatches(style).length, 1);
      expect(style, contains('data:font/otf;base64,'));
      expect(
        doc.findAllElements('desc').single.innerText,
        contains('Open Font License'),
      );

      // A rotated glyph keeps its matrix; alpha becomes fill-opacity.
      final clef = doc
          .findAllElements('text')
          .firstWhere((t) => t.getAttribute('data-glyph') == 'gClef');
      expect(clef.getAttribute('transform'), startsWith('matrix('));
      expect(clef.getAttribute('fill-opacity'), '0.502');

      // Text is escaped and placed character by character.
      final lyric = doc
          .findAllElements('text')
          .firstWhere((t) => t.innerText.startsWith('Ave'));
      expect(lyric.innerText, 'Ave <&> Ma');
      expect(lyric.getAttribute('x')!.split(' '), hasLength(10));
      expect(lyric.getAttribute('font-family'), 'Roboto, serif');

      // The clipped rectangle references a defined clip path.
      final rect = doc
          .findAllElements('rect')
          .firstWhere((r) => r.getAttribute('fill') == '#ff0000');
      expect(rect.getAttribute('clip-path'), 'url(#nm-clip0)');
      expect(
        doc.findAllElements('clipPath').single.getAttribute('id'),
        'nm-clip0',
      );

      // Curves stay curves.
      final slur = doc.findAllElements('path').single.getAttribute('d')!;
      expect(slur, contains('C'));
      expect(slur, contains('Q'));
    });

    test(
      'glyphsAsPaths defines each outline once and places it with <use>',
      () {
        final svg = SvgWriter(
          fonts: _fonts(),
          options: const SvgOptions(glyphsAsPaths: true),
        ).write(_sample());
        final doc = XmlDocument.parse(svg);
        expect(doc.findAllElements('style'), isEmpty);
        final uses = doc.findAllElements('use').toList();
        expect(uses, hasLength(2));
        final defs = {
          for (final p in doc.findAllElements('path'))
            if (p.getAttribute('id') != null) p.getAttribute('id')!: p,
        };
        for (final u in uses) {
          final href = u.getAttribute('xlink:href')!;
          expect(defs.containsKey(href.substring(1)), isTrue);
        }
        expect(uses.first.getAttribute('data-glyph'), 'noteheadBlack');
        // 48 / 1000 units per em, at (55, 40).
        expect(
          uses.first.getAttribute('transform'),
          'matrix(0.048 0 0 0.048 55 40)',
        );
      },
    );

    test('without fonts, glyphs fall back to the named family', () {
      final svg = SvgWriter().write(_sample());
      final doc = XmlDocument.parse(svg);
      expect(doc.findAllElements('style'), isEmpty);
      final head = doc.findAllElements('text').first;
      expect(head.getAttribute('font-family'), 'Bravura');
    });

    test('a scope drawn twice writes its id once', () {
      final list = DisplayList(
        size: const Size2D(10, 10),
        elements: const [
          DlElement(index: 0, parent: -1, kind: 'note', id: 'x'),
          DlElement(index: 1, parent: -1, kind: 'beam', id: 'b'),
          DlElement(index: 2, parent: -1, kind: 'note', id: 'x'),
        ],
        commands: [
          for (final e in [0, 1, 2])
            DlRect(
              const Rect2D.fromLTWH(0, 0, 1, 1),
              const DlPaint(),
              transform: Affine2D.identity,
              clip: -1,
              element: e,
            ),
        ],
      );
      final doc = XmlDocument.parse(SvgWriter().write(list));
      final ids = [
        for (final g in doc.findAllElements('g'))
          if (g.getAttribute('id') != null) g.getAttribute('id'),
      ];
      expect(ids, ['x', 'b']);
      expect(
        doc.findAllElements('g').where((g) => g.getAttribute('data-id') == 'x'),
        hasLength(2),
      );
    });
  });

  group('element map', () {
    test('classifies items for the engraving bench', () {
      final items = _sample().items;
      expect(items.map((i) => i.category).toList(), [
        DlCategory.staffLine,
        DlCategory.notehead,
        DlCategory.stem,
        DlCategory.slur,
        DlCategory.clefkey,
        DlCategory.text,
        DlCategory.other,
      ]);
      expect(items[1].glyphName, 'noteheadBlack');
      // Inside a beam scope a line is a stem, a polygon is the beam.
      final beamed = DisplayList(
        size: const Size2D(10, 10),
        elements: const [
          DlElement(index: 0, parent: -1, kind: 'beam', id: 'beam-1'),
        ],
        commands: [
          const DlLine(
            Offset2D(1, 1),
            Offset2D(1, 9),
            DlPaint(stroke: true),
            transform: Affine2D.identity,
            clip: -1,
            element: 0,
          ),
          DlPathCommand(
            DlPath.rect(const Rect2D.fromLTWH(1, 1, 8, 1)),
            const DlPaint(),
            transform: Affine2D.identity,
            clip: -1,
            element: 0,
          ),
        ],
      );
      expect(beamed.items.map((i) => i.category), [
        DlCategory.stem,
        DlCategory.beam,
      ]);
      expect(items[1].element!.id, 'n1');
      expect(items[2].bounds!.left, closeTo(67.25, 1e-9));
    });
  });

  group('PdfVectorWriter', () {
    test('writes a valid xref and embeds the glyphs as a CFF subset', () {
      final bytes = PdfVectorWriter(
        fonts: _fonts(),
        options: const PdfVectorOptions(title: 'Sample'),
      ).write([PdfVectorPage(_sample())]);
      final text = latin1.decode(bytes);
      expect(text, startsWith('%PDF-1.6'));
      expect(text, contains('/MediaBox [0 0 200 100]'));
      expect(text, contains('/Subtype /Type1C'));
      expect(text, contains('/ToUnicode'));
      expect(text, contains('/Title (Sample)'));
      // The text without an embeddable face falls back to a standard font.
      expect(text, contains('/BaseFont /Times-Roman'));

      // Every xref offset points at its object.
      final start = int.parse(
        RegExp(r'startxref\n(\d+)').firstMatch(text)!.group(1)!,
      );
      final lines = text.substring(start).split('\n');
      final count = int.parse(lines[1].split(' ')[1]);
      for (var i = 1; i < count; i++) {
        final offset = int.parse(lines[2 + i].substring(0, 10));
        expect(text.substring(offset), startsWith('$i 0 obj'));
      }

      // The page content draws the glyph as text, the slur as a curve.
      final streams = RegExp(
        r'stream\n',
      ).allMatches(text).map((m) => m.end).toList();
      final contents = <String>[];
      for (final s in streams) {
        final end = text.indexOf('\nendstream', s);
        try {
          contents.add(
            latin1.decode(
              const ZLibDecoder().decodeBytes(bytes.sublist(s, end)),
            ),
          );
        } catch (_) {}
      }
      final page = contents.firstWhere((c) => c.contains(' cm'));
      expect(page, contains(' Tj ET'));
      expect(page, contains(' c '));
      expect(page, contains('W n'));
      expect(page, contains('/GS0 gs'));
    });
  });
}
