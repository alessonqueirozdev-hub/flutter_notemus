// The core's score painters, drawn in pure Dart from the Bravura file and its
// metadata into a display list.
import 'dart:convert';
import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

const _family = 'packages/flutter_notemus/Bravura';
const _black = 0xFF000000;

void main() {
  late SfntMusicFontFace face;
  const ss = 12.0;

  setUpAll(() {
    final metadata = File(
      '../../assets/smufl/bravura_metadata.json',
    ).readAsStringSync();
    final names = File('../../assets/smufl/glyphnames.json').readAsStringSync();
    face = SfntMusicFontFace(
      fontFamily: _family,
      font: SfntFont.parse(
        File('../../assets/smufl/Bravura.otf').readAsBytesSync(),
      ),
      metrics: SmuflJsonGlyphMetrics.fromJson(metadata, names),
      glyphnames: json.decode(names) as Map<String, dynamic>,
    );
  });

  List<DlGlyph> glyphs(void Function(DisplayListBuilder b) paint) {
    final b = DisplayListBuilder(size: const Size2D(400, 200));
    paint(b);
    return b.finish().commands.whereType<DlGlyph>().toList();
  }

  test('the face maps glyph names to code points and measures the line', () {
    expect(face.codepointOf('noteheadBlack'), 0xE0A4);
    expect(face.codepointOf('noSuchGlyph'), isNull);
    // Bravura's ascent and descent are equal: at height 1.0 the line is one
    // em tall and the baseline is half-way down.
    final m = face.measure(0xE0A4, 32);
    expect(m.height, 32);
    expect(m.alphabeticBaseline, 16);
  });

  test('a barline is one glyph four staff spaces tall from the top line', () {
    final g = glyphs(
      (b) => BarlinePainter(
        face: face,
        staffSpace: ss,
        color: _black,
      ).paint(b, Barline(type: BarlineType.final_), 100, 50),
    ).single;
    expect(g.name, 'barlineFinal');
    expect(g.fontFamily, _family);
    expect(g.fontSize, 48);
    // Top of the glyph's line box two staff spaces above the top line, its
    // baseline half the 48 px line below that.
    expect(g.origin, const Offset2D(100, 50 - 24 + 24));
  });

  test('a repeat on both sides is composed when the font lacks the glyph', () {
    // Bravura's metadata has no `repeatLeftRight`: the end repeat, then the
    // start repeat its advance plus `barlineSeparation` to the right.
    expect(face.metrics.hasGlyph('repeatLeftRight'), isFalse);
    final g = glyphs(
      (b) => BarlinePainter(
        face: face,
        staffSpace: ss,
        color: _black,
      ).paint(b, Barline(type: BarlineType.repeatBoth), 0, 0),
    );
    expect(g.map((e) => e.name), ['repeatRight', 'repeatLeft']);
    final advance = face.metrics.glyphAdvanceWidth('repeatRight')!;
    final separation = face.metrics.engravingDefaultValue('barlineSeparation')!;
    expect(g[1].origin.dx, closeTo((advance + separation) * ss, 1e-9));
  });

  test('a dotted rest draws its glyph and its dots to the right', () {
    final painter = RestPainter(
      face: face,
      staffSpace: ss,
      glyphSize: 4 * ss,
      color: _black,
    );
    late Offset2D placed;
    final g = glyphs(
      (b) => placed = painter.paint(
        b,
        Rest(duration: const Duration(DurationType.quarter, dots: 2)),
        const Offset2D(100, 0),
        staffMiddleY: 60,
      ),
    );
    expect(g.map((e) => e.name), [
      'restQuarter',
      'augmentationDot',
      'augmentationDot',
    ]);
    expect(placed, const Offset2D(100, 60));
    expect(g[2].origin.dx - g[1].origin.dx, closeTo(ss * 0.45, 1e-9));
    expect(g[1].origin.dx, greaterThan(g[0].origin.dx));
  });

  test('articulations stack outward from the notehead, opposite the stem', () {
    final painter = ArticulationPainter(
      face: face,
      staffSpace: ss,
      glyphSize: 4 * ss,
      color: _black,
    );
    final drawn = <String>[];
    final g = glyphs(
      (b) => painter.paint(
        b,
        [ArticulationType.accent, ArticulationType.staccato],
        const Offset2D(100, 100),
        stemUp: true,
        onGlyph: (placed, requested) => drawn.add(requested),
      ),
    );
    // Stem up: below the note, the staccato dot closest.
    expect(g.map((e) => e.name), ['augmentationDot', 'articAccentBelow']);
    expect(drawn, ['augmentationDot', 'articAccentBelow']);
    expect(g[1].origin.dy, greaterThan(g[0].origin.dy));
    expect(g[0].fontSize, quantizeGlyphFontSize(4 * ss * 0.8));
  });

  test('a marcato goes above whatever the stem', () {
    final g = glyphs(
      (b) =>
          ArticulationPainter(
            face: face,
            staffSpace: ss,
            glyphSize: 48,
            color: _black,
          ).paint(
            b,
            [ArticulationType.marcato],
            const Offset2D(0, 100),
            stemUp: false,
          ),
    );
    expect(g.single.name, 'articMarcatoAbove');
  });

  test('a breath mark sits two and a half staff spaces up', () {
    final g = glyphs(
      (b) => BreathPainter(
        face: face,
        staffSpace: ss,
        glyphSize: 48,
        color: _black,
      ).paint(b, Breath(type: BreathType.comma), const Offset2D(10, 100)),
    ).single;
    expect(g.name, 'breathMarkComma');
    expect(g.origin, const Offset2D(10, 100 - 30 + 24));
  });

  test('a missing glyph falls back, or draws nothing', () {
    expect(
      glyphs(
        (b) => drawSmuflGlyphWithBBox(
          b,
          face,
          glyphName: 'noSuchGlyph',
          position: Offset2D.zero,
          color: _black,
          staffSpace: ss,
          defaultSize: 48,
          placement: const GlyphPlacement(fallbackGlyph: 'noteheadBlack'),
        ),
      ).single.name,
      'noteheadBlack',
    );
    expect(
      glyphs(
        (b) => drawSmuflGlyphWithBBox(
          b,
          face,
          glyphName: 'noSuchGlyph',
          position: Offset2D.zero,
          color: _black,
          staffSpace: ss,
          defaultSize: 48,
        ),
      ),
      isEmpty,
    );
  });

  test('font sizes are quantized before layout', () {
    expect(quantizeGlyphFontSize(12.000000000000002), 12);
    final g = glyphs(
      (b) => drawSmuflGlyphWithBBox(
        b,
        face,
        glyphName: 'noteheadBlack',
        position: Offset2D.zero,
        color: _black,
        staffSpace: ss,
        defaultSize: 47.99999999999999,
      ),
    ).single;
    expect(g.fontSize, 48);
  });
}
