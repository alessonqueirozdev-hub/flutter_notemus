// Tests of the OpenType reader and the subsetter, against the fonts the
// repository ships. Expected numbers were measured with fontTools 4.62
// (ControlBoundsPen) on the same files.

import 'dart:io';
import 'dart:typed_data';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

Uint8List _asset(String path) => File('../../assets/$path').readAsBytesSync();

List<double> _box(GlyphOutline o) => o.controlBox!;

void main() {
  late SfntFont bravura;
  late SfntFont greciliae;

  setUpAll(() {
    bravura = SfntFont.parse(_asset('smufl/Bravura.otf'));
    greciliae = SfntFont.parse(_asset('gregorian/greciliae.ttf'));
  });

  group('SfntFont', () {
    test('reads the tables of a CFF font (Bravura)', () {
      expect(bravura.isCff, isTrue);
      expect(bravura.unitsPerEm, 1000);
      expect(bravura.numGlyphs, 3693);
      expect(bravura.familyName, 'Bravura');
      expect(bravura.ascender, 2012);
      expect(bravura.descender, -2012);
    });

    test('decodes CFF charstrings with subroutines exactly', () {
      final cases = <int, (int, List<double>)>{
        0xE050: (671, [0, -658, 671, 1098]), // gClef
        0xE0A3: (295, [0, -125, 295, 125]), // noteheadHalf
        0xE0A4: (295, [0, -125, 295, 125]), // noteheadBlack
        0xE240: (264, [0, -813, 264, 9]), // flag8thUp
        0xE062: (684, [-5, -635, 684, 262]), // fClef
        0xE522: (364, [-141, -152, 364, 444]), // dynamicForte
      };
      cases.forEach((cp, expected) {
        final o = bravura.outlineForCodepoint(cp)!;
        expect(o.advance, expected.$1, reason: cp.toRadixString(16));
        expect(_box(o), expected.$2, reason: cp.toRadixString(16));
      });
      expect(bravura.glyphName(bravura.glyphIdFor(0xE0A4)), 'uniE0A4');
    });

    test('decodes TrueType glyf outlines (Greciliae)', () {
      expect(greciliae.isCff, isFalse);
      final cases = <int, (int, List<double>)>{
        0xE000: (6, [0, -56, 133, 95]),
        0xE001: (6, [-127, -56, 6, 95]),
        0xE002: (166, [0, -55, 166, 190]),
      };
      cases.forEach((cp, expected) {
        final o = greciliae.outlineForCodepoint(cp)!;
        expect(o.advance, expected.$1);
        expect(_box(o), expected.$2);
      });
    });

    test('rejects bytes that are not a font', () {
      expect(
        () => SfntFont.parse(Uint8List.fromList(List.filled(64, 7))),
        throwsA(isA<FontFormatException>()),
      );
    });
  });

  group('FontSubset', () {
    test('an OpenType subset keeps outlines, advances and the cmap', () {
      final subset = FontSubset(bravura, familyName: 'NotemusFont0');
      const cps = [0xE050, 0xE0A4, 0xE240, 0xE522];
      for (final cp in cps) {
        subset.addCodepoint(cp);
      }
      final bytes = subset.toOpenType();
      expect(String.fromCharCodes(bytes.sublist(0, 4)), 'OTTO');
      // A handful of glyphs, not the 513 KB font.
      expect(bytes.length, lessThan(8000));

      final back = SfntFont.parse(bytes);
      expect(back.numGlyphs, cps.length + 1);
      expect(back.familyName, 'NotemusFont0');
      expect(back.unitsPerEm, 1000);
      for (final cp in cps) {
        final a = bravura.outlineForCodepoint(cp)!;
        final b = back.outlineForCodepoint(cp)!;
        expect(b.advance, a.advance);
        expect(_box(b), _box(a));
      }
      // The licence notice of the source travels with the subset.
      expect(subset.sourceNotice, contains('Open Font License'));
      expect(subset.isOfl, isTrue);
    });

    test('a TrueType source becomes a CFF subset with the same shapes', () {
      final subset = FontSubset(greciliae, familyName: 'NotemusFont1');
      for (final cp in const [0xE000, 0xE002]) {
        subset.addCodepoint(cp);
      }
      final back = SfntFont.parse(subset.toOpenType());
      expect(back.isCff, isTrue);
      for (final cp in const [0xE000, 0xE002]) {
        final a = _box(greciliae.outlineForCodepoint(cp)!);
        final b = _box(back.outlineForCodepoint(cp)!);
        for (var i = 0; i < 4; i++) {
          expect(b[i], closeTo(a[i], 1e-3));
        }
      }
    });

    test('a bare CFF with a built-in encoding maps code i to glyph i', () {
      final subset = FontSubset(bravura, familyName: 'NotemusFont0x0');
      final g = subset.addCodepoint(0xE0A4);
      expect(g, 1);
      final cff = subset.toCff(builtInEncoding: true);
      expect(cff[0], 1); // CFF major version
      expect(subset.glyphNameOf(g), 'uniE0A4');
    });

    test('the same subset is always the same bytes', () {
      Uint8List build() {
        final s = FontSubset(bravura, familyName: 'NotemusFont0');
        s.addCodepoint(0xE050);
        s.addCodepoint(0xE0A4);
        return s.toOpenType();
      }

      expect(build(), build());
    });
  });

  group('VectorFontSet', () {
    test('a family holds its styles and resolves the closest face', () {
      SfntFont edwin(String f) => SfntFont.parse(_asset('text/Edwin-$f.otf'));
      final roman = edwin('Roman');
      final italic = edwin('Italic');
      final bold = edwin('Bold');
      final boldItalic = edwin('BdIta');
      final set = VectorFontSet()
        ..add('Edwin', roman)
        ..add('Edwin', italic)
        ..add('Edwin', bold)
        ..add('Edwin', boldItalic);
      const family = 'packages/flutter_notemus/Edwin';
      expect(set.resolve(family), same(roman));
      expect(set.resolve(family, const [], 700), same(bold));
      expect(set.resolve(family, const [], 400, true), same(italic));
      expect(set.resolve(family, const [], 700, true), same(boldItalic));
      // Through the fallback chain, in the same style.
      expect(set.resolve('Academico', const ['Edwin'], 700), same(bold));
      // A face with the same weight and slant replaces the earlier one.
      set.add('Edwin', SfntFont.parse(_asset('text/Edwin-Roman.otf')));
      expect(set.resolve('Edwin'), isNot(same(roman)));
      expect(set.resolve('Edwin', const [], 700), same(bold));
    });
  });
}
