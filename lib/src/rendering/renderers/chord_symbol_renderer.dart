// lib/src/rendering/renderers/chord_symbol_renderer.dart
//
// Draws a chord symbol above the staff: the runs `ChordSymbolTypesetter`
// spells (letters in the text font, accidentals and quality signs as SMuFL
// `csym*` glyphs, the extension smaller and raised), and the chord diagram
// over it when the symbol carries a fretted shape. Like the other floating
// marks it is handed to `DeferredMarks` and placed by `MarkPlacer` against
// the staff's ink.

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../../../core/core.dart';
import '../../export/display_list_canvas.dart';
import '../../smufl/smufl_metadata_loader.dart';
import '../../theme/music_score_theme.dart';
import '../../widgets/chord_diagram.dart';
import '../deferred_marks.dart';
import '../staff_coordinate_system.dart';
import '../text_font.dart';

/// One measured piece of a chord symbol.
class _Piece {
  _Piece(this.painter, this.x, this.rise, this.baseline, this.glyphName);
  final TextPainter painter;
  final double x;
  final double rise;
  final double baseline;
  final String? glyphName;
}

class ChordSymbolRenderer {
  ChordSymbolRenderer({
    required this.coordinates,
    required this.metadata,
    required this.theme,
  });

  final StaffCoordinateSystem coordinates;
  final SmuflMetadata metadata;
  final MusicScoreTheme theme;

  double get _sp => coordinates.staffSpace;

  /// Draws [symbol] with its left edge at [x]: handed to the mark collector
  /// when there is one, else painted at its nominal height.
  void render(Canvas canvas, ChordSymbol symbol, double x) {
    if (!symbol.visible) return;
    final marks = DeferredMarks.current;
    if (marks != null && marks.collects(canvas)) {
      marks.add(
        DeferredMark(
          kind: core.MarkKind.chordSymbol,
          side: symbol.placement == TextPlacement.below
              ? core.MarkSide.below
              : core.MarkSide.above,
          scope: marks.scopeFor('chordSymbol', symbol),
          painter: (canvas, dy) => paint(canvas, symbol, x, dy),
        ),
      );
      return;
    }
    paint(canvas, symbol, x, 0.0);
  }

  /// The nominal baseline: a little over two staff spaces above the top line
  /// (Gould: chord symbols sit clear above the staff, over any expression
  /// text), or below the staff when the source puts them there.
  double _baseline(ChordSymbol symbol) =>
      symbol.placement == TextPlacement.below
      ? coordinates.getStaffLineY(1) + _sp * 3.4
      : coordinates.getStaffLineY(5) - _sp * 2.2;

  TextStyle _textStyle(ChordSymbol symbol) {
    final style = theme.chordSymbols;
    final color = theme.textColor ?? theme.noteheadColor;
    final base = TextStyle(
      fontSize: style.fontSize * _sp,
      fontWeight: FontWeight.w500,
      color: color,
    ).merge(theme.chordTextStyle);
    return base
        .copyWith(
          fontFamily: symbol.fontFamily ?? style.fontFamily ?? base.fontFamily,
          fontSize: symbol.fontSize ?? base.fontSize,
          color: base.color ?? color,
        )
        .withMusicTextFallback();
  }

  /// Lays out the runs of [symbol] from x = 0, baseline 0.
  List<_Piece> _layout(ChordSymbol symbol) {
    final style = theme.chordSymbols;
    final text = _textStyle(symbol);
    final size = text.fontSize ?? _sp * 1.6;
    final runs = core.ChordSymbolTypesetter.runs(symbol, style);
    final pieces = <_Piece>[];
    var x = 0.0;
    for (final r in runs) {
      final scale = r.superscript ? 0.7 : 1.0;
      final rise = r.superscript ? size * 0.42 : 0.0;
      final TextPainter painter;
      var glyphRise = 0.0;
      final glyph = r.glyph;
      if (glyph != null) {
        final cp = metadata.getCodepoint(glyph);
        if (cp.isEmpty) continue;
        painter = TextPainter(
          text: TextSpan(
            text: cp,
            style: TextStyle(
              fontFamily: metadata.font.fontFamily,
              package: metadata.font.fontPackage,
              fontSize: size * scale * 0.85,
              color: text.color,
              height: 1.0,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        // The root's accidental is set level with the top of the letter.
        if (r.rootAccidental) glyphRise = size * 0.1;
        x += size * 0.03;
      } else {
        painter = TextPainter(
          text: TextSpan(
            text: r.text,
            style: text.copyWith(fontSize: size * scale),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
      }
      final baseline = painter.computeDistanceToActualBaseline(
        TextBaseline.alphabetic,
      );
      pieces.add(_Piece(painter, x, rise + glyphRise, baseline, glyph));
      x += painter.width + (glyph != null ? size * 0.03 : 0.0);
    }
    return pieces;
  }

  /// Paints [symbol] with its left edge at [x], moved down by [dy].
  void paint(Canvas canvas, ChordSymbol symbol, double x, double dy) {
    final baseline = _baseline(symbol) + dy;
    final pieces = _layout(symbol);
    for (final p in pieces) {
      paintTextPainter(
        canvas,
        p.painter,
        Offset(x + p.x, baseline - p.rise - p.baseline),
        glyphName: p.glyphName,
      );
    }
    final shape = symbol.chordShape;
    if (shape != null &&
        theme.chordSymbols.showDiagrams &&
        symbol.placement != TextPlacement.below &&
        pieces.isNotEmpty) {
      final width = theme.chordSymbols.diagramWidth * _sp;
      const fretCount = 4;
      final height = ChordDiagram.heightFor(
        width: width,
        stringCount: shape.stringCount,
        fretCount: fretCount,
        showName: false,
      );
      final textWidth = pieces.last.x + pieces.last.painter.width;
      final size = _textStyle(symbol).fontSize ?? _sp * 1.6;
      // Over the symbol, centred on it, clear of its capitals.
      final top = baseline - size * 0.8 - _sp * 0.5 - height;
      final left = x + textWidth / 2 - width / 2;
      canvas.save();
      canvas.translate(left, top);
      ChordDiagramPainter(
        shape: shape,
        fretCount: fretCount,
        showFingers: false,
        showName: false,
        color: theme.textColor ?? theme.noteheadColor,
        textStyle: _textStyle(symbol).copyWith(fontWeight: FontWeight.w400),
      ).paint(canvas, Size(width, height));
      canvas.restore();
    }
  }

  /// Width of [symbol] as drawn (no diagram), for the spacing.
  double widthOf(ChordSymbol symbol) {
    final pieces = _layout(symbol);
    if (pieces.isEmpty) return 0.0;
    return pieces.last.x + pieces.last.painter.width;
  }
}
