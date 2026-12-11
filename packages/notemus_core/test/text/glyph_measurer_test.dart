// The pure-Dart glyph measurer against the font's own SMuFL metadata: the
// boxes in `glyphBBoxes` and the advances in `glyphAdvanceWidths` of
// bravura_metadata.json must come back from Bravura.otf itself.
//
// They do, to within 2 font units, for every glyph but a few Sagittal
// accidentals: there the shipped metadata (1.392) describes other glyphs than
// the font draws at those code points (Up/Down and Tina/Mina swapped), so the
// font is the one to trust.

import 'dart:convert';
import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

/// Glyphs whose metadata entry does not describe the outline at its code
/// point.
bool _sagittal(String glyph) => glyph.startsWith('accSagittal');

void main() {
  late SfntFont bravura;
  late Map<String, dynamic> metadata;
  late Map<String, dynamic> names;

  setUpAll(() {
    bravura = SfntFont.parse(
      File('../../assets/smufl/Bravura.otf').readAsBytesSync(),
    );
    metadata =
        json.decode(
              File(
                '../../assets/smufl/bravura_metadata.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    names =
        json.decode(
              File('../../assets/smufl/glyphnames.json').readAsStringSync(),
            )
            as Map<String, dynamic>;
  });

  int? codepointOf(String glyph) {
    final entry = names[glyph] as Map<String, dynamic>?;
    final code = entry?['codepoint'] as String?;
    if (code == null) return null;
    return int.parse(code.substring(2), radix: 16);
  }

  test('ink boxes match glyphBBoxes (within 2 font units)', () {
    final measurer = SfntGlyphMeasurer(bravura);
    final boxes = metadata['glyphBBoxes'] as Map<String, dynamic>;
    // One staff space is a quarter of the em.
    final unitsPerSpace = bravura.unitsPerEm / 4;
    var checked = 0;
    var worst = 0.0;
    String? worstGlyph;
    for (final MapEntry(:key, :value) in boxes.entries) {
      final cp = codepointOf(key);
      if (cp == null) continue;
      final gid = bravura.glyphIdFor(cp);
      if (gid == 0 || _sagittal(key)) continue;
      final b = measurer.unitInkBounds(gid);
      final box = value as Map<String, dynamic>;
      final sw = (box['bBoxSW'] as List).cast<num>();
      final ne = (box['bBoxNE'] as List).cast<num>();
      if (b == null) {
        // A blank glyph: the metadata gives it an empty box.
        expect(sw[0] == ne[0] || sw[1] == ne[1], isTrue, reason: key);
        continue;
      }
      final d = [
        b.left / unitsPerSpace - sw[0],
        b.top / unitsPerSpace - sw[1],
        b.right / unitsPerSpace - ne[0],
        b.bottom / unitsPerSpace - ne[1],
      ].map((v) => v.abs() * unitsPerSpace).reduce((a, c) => a > c ? a : c);
      if (d > worst) {
        worst = d;
        worstGlyph = key;
      }
      checked++;
    }
    expect(checked, greaterThan(2500));
    expect(worst, lessThanOrEqualTo(2.0), reason: 'worst: $worstGlyph');
  });

  test('advances match glyphAdvanceWidths for every glyph', () {
    final widths = metadata['glyphAdvanceWidths'] as Map<String, dynamic>;
    final unitsPerSpace = bravura.unitsPerEm / 4;
    var checked = 0;
    for (final MapEntry(:key, :value) in widths.entries) {
      final cp = codepointOf(key);
      if (cp == null) continue;
      final gid = bravura.glyphIdFor(cp);
      if (gid == 0 || _sagittal(key)) continue;
      expect(
        (bravura.advanceOf(gid) / unitsPerSpace - (value as num)).abs() *
            unitsPerSpace,
        lessThanOrEqualTo(1.0),
        reason: key,
      );
      checked++;
    }
    expect(checked, greaterThan(2500));
  });

  test('a glyph line at height 1.0 is one em tall, baseline mid-way', () {
    // Bravura's hhea ascender and descender are both 2012 units.
    final m = SfntGlyphMeasurer(bravura).measure(0xE050, 32);
    expect(m.height, closeTo(32, 1e-9));
    expect(m.alphabeticBaseline, closeTo(16, 1e-9));
    expect(m.width, closeTo(671 * 32 / 1000, 1e-9));
    // gClef ink: x 0..671, y -658..1098 units, so y down -35.1..21.1 px.
    expect(m.inkBounds!.left, closeTo(0, 1e-9));
    expect(m.inkBounds!.right, closeTo(671 * 0.032, 0.04));
    expect(m.inkBounds!.top, closeTo(-1098 * 0.032, 0.04));
    expect(m.inkBounds!.bottom, closeTo(658 * 0.032, 0.04));
  });
}
