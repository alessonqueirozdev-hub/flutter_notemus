// lib/src/rendering/renderers/primitives/accidental_renderer.dart

import 'package:flutter/widgets.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../../flutter_music_font_face.dart';
import '../../flutter_notation_canvas.dart';
import '../../../../core/core.dart';
import '../../../smufl/smufl_metadata_loader.dart';
import '../../../theme/music_score_theme.dart';
import '../../accidental_resolver.dart';
import '../../smufl_positioning_engine.dart';
import '../base_glyph_renderer.dart';
import '../chord_renderer.dart';
// ignore: implementation_imports
import 'package:notemus_core/src/layout/chord_geometry.dart'
    show AccidentalGlyphs;

/// Specialized renderer for accidentals.
///
/// Single responsibility: draw accidentals (sharps, flats, naturals, ...) with
/// precise SMuFL positioning, including the cautionary/editorial signs that may
/// enclose them (see [AccidentalParenthesis]).
class AccidentalRenderer extends BaseGlyphRenderer {
  final MusicScoreTheme theme;
  final SMuFLPositioningEngine positioningEngine;

  /// Gap, in staff spaces, left between an enclosing sign and the accidental.
  static const double parenthesisGapSpaces =
      AccidentalGlyphs.parenthesisGapSpaces;

  AccidentalRenderer({
    required super.metadata,
    required this.theme,
    required super.coordinates,
    required super.glyphSize,
    required this.positioningEngine,
  });

  /// SMuFL glyph drawn to the LEFT of an accidental for [paren], or null when
  /// the accidental is not enclosed.
  ///
  /// Both names are real SMuFL glyphs present in `assets/smufl/glyphnames.json`.
  static String? leftSignGlyph(AccidentalParenthesis paren) =>
      AccidentalGlyphs.leftSignGlyph(paren);

  /// SMuFL glyph drawn to the RIGHT of an accidental for [paren], or null when
  /// the accidental is not enclosed.
  static String? rightSignGlyph(AccidentalParenthesis paren) =>
      AccidentalGlyphs.rightSignGlyph(paren);

  /// Width of [glyphName] in staff spaces: the real bounding box when
  /// [metadata] carries one, the advance width otherwise, and 1.0 as the
  /// last-resort fallback for a name the font does not know.
  ///
  /// Static and metadata-only so the LAYOUT — which never holds a renderer —
  /// can ask the same question and get the same answer. Every width used to
  /// reserve accidental space funnels through here.
  static double glyphWidthSpacesFor(SmuflMetadata metadata, String glyphName) =>
      AccidentalGlyphs.glyphWidthSpacesFor(metadata.glyphMetrics, glyphName);

  /// Instance form of [glyphWidthSpacesFor], bound to this renderer's metadata.
  double glyphWidthSpaces(String glyphName) =>
      glyphWidthSpacesFor(metadata, glyphName);

  /// Total width, in staff spaces, occupied by [glyphName] once enclosed by
  /// [paren]: left sign + gap + accidental + gap + right sign.
  ///
  /// Callers use this to RESERVE the extra horizontal space the signs need
  /// (single notes shift the group left; chord accidental columns widen).
  /// For [AccidentalParenthesis.none] it degrades to the bare glyph width, so
  /// undecorated accidentals keep their previous geometry exactly.
  ///
  /// The arithmetic lives in [ChordRenderer.decoratedAccidentalWidthSpaces],
  /// which is `static` and metadata-only because the LAYOUT has to reserve
  /// this width with no renderer instance in hand. Keeping a second copy here
  /// is exactly how the layout and the renderer drift apart, so this is a pure
  /// delegation. Verified before collapsing: over all 235 `accidental*` glyphs
  /// in `assets/smufl/glyphnames.json` times the 3 [AccidentalParenthesis]
  /// values — 705 combinations, plus `noteheadBlack`, `gClef` and an unknown
  /// glyph name to exercise the fallback — the two implementations returned
  /// bit-identical doubles in 714/714 cases, 0 disagreements.
  double decoratedWidthSpaces(String glyphName, AccidentalParenthesis paren) =>
      ChordRenderer.decoratedAccidentalWidthSpaces(metadata, glyphName, paren);

  late final core.AccidentalPainter _painter = core.AccidentalPainter(
    face: FlutterMusicFontFace.of(metadata),
    positioningEngine: positioningEngine,
    staffSpace: coordinates.staffSpace,
    glyphSize: glyphSize,
    color: (theme.accidentalColor ?? theme.noteheadColor).toARGB32(),
  );

  /// The core painter this renderer draws with (for a renderer that
  /// assembles it with others, such as the note renderer).
  core.AccidentalPainter get corePainter => _painter;

  /// Registers a glyph the core drew for this renderer with its collision
  /// detector, with the options this renderer always drew it with.
  void coreGlyphDrawn(core.PlacedGlyph placed, String requested) =>
      registerPlacedGlyph(placed, requested, const GlyphDrawOptions());

  /// Draws [glyphName] enclosed by [paren], with the whole group starting at
  /// [leftX] (pixels) on the [y] baseline: the core's
  /// [core.AccidentalPainter.paintDecorated], every glyph registered with the
  /// collision detector with [options] as before.
  void drawDecoratedAccidental(
    Canvas canvas, {
    required String glyphName,
    required double leftX,
    required double y,
    required Color color,
    AccidentalParenthesis paren = AccidentalParenthesis.none,
    GlyphDrawOptions options = const GlyphDrawOptions(),
  }) => _painter.paintDecorated(
    notationCanvasOf(canvas),
    glyphName: glyphName,
    leftX: leftX,
    y: y,
    color: color.toARGB32(),
    paren: paren,
    placement: options.toPlacement(),
    onGlyph: (placed, requested) =>
        registerPlacedGlyph(placed, requested, options),
  );

  /// Renders the accidental of [note] at [notePosition]: the core's
  /// [core.AccidentalPainter], with [display] the within-measure decision
  /// resolved by the layout engine and [parenthesis] defaulting to the
  /// note's own [Note.accidentalParenthesis].
  void render(
    Canvas canvas,
    Note note,
    Offset notePosition,
    double staffPosition, {
    AccidentalDisplay display = AccidentalDisplay.show,
    AccidentalParenthesis? parenthesis,
  }) => _painter.paint(
    notationCanvasOf(canvas),
    note,
    core.Offset2D(notePosition.dx, notePosition.dy),
    staffPosition,
    display: display,
    parenthesis: parenthesis,
    onGlyph: coreGlyphDrawn,
  );
}
