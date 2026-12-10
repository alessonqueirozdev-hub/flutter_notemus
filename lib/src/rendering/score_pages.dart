// lib/src/rendering/score_pages.dart
//
// A score engraved on real pages: the systems a GrandStaffPainter lays out
// for the printable width of a PageFormat, distributed onto pages by the
// core's PagePlanner, with the title block, running header, footer and page
// numbers around them. PagedScoreView, the PDF exporter and the PNG export
// all draw pages through this class, so the three agree page for page.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:notemus_core/notemus_core.dart'
    show
        PageFormat,
        PagePlan,
        PagePlanner,
        PlannedPage,
        SystemExtent,
        MeasureNumbering;

import '../../core/core.dart';
import '../playback/playback_plan.dart';
import '../smufl/smufl_metadata_loader.dart';
import '../theme/music_score_theme.dart';
import '../layout/spacing/spacing.dart' show SpacingPreferences;
import 'grand_staff_painter.dart';
import 'text_font.dart';
import '../export/display_list_canvas.dart';

/// A [Score] laid out on the pages of a [PageFormat].
///
/// Coordinates are in output units, [unitsPerMm] per millimetre: the default
/// is PDF points (72 per inch), which is also a sensible logical-pixel size
/// on screen. Every page is [pageSize] units; [paintPage] draws one with its
/// top-left corner at the canvas origin.
///
/// ```dart
/// final pages = ScorePages(
///   score: score,
///   metadata: metadata,
///   format: const PageFormat(pageNumbering: PageNumbering.skipFirst),
/// );
/// final png = await pages.toPng(0, pixelRatio: 3);
/// ```
class ScorePages {
  /// Lays out [score] on pages of [format].
  ScorePages({
    required this.score,
    required this.metadata,
    this.format = const PageFormat(),
    this.theme = const MusicScoreTheme(),
    this.unitsPerMm = pointsPerMm,
    this.spacingPreferences,
  }) : assert(unitsPerMm > 0);

  /// Horizontal spacing. Null is `SpacingPreferences.normal`;
  /// `SpacingPreferences.legacy` keeps the spacing of the 3.x releases.
  final SpacingPreferences? spacingPreferences;

  /// PDF points per millimetre (72 / 25.4).
  static const double pointsPerMm = 72.0 / 25.4;

  /// The score.
  final Score score;

  /// Glyph metrics for the music font.
  final SmuflMetadata metadata;

  /// Paper, margins, staff size and what is printed around the music.
  final PageFormat format;

  /// Colours and text styles.
  final MusicScoreTheme theme;

  /// Output units per millimetre.
  final double unitsPerMm;

  /// One staff space, in output units.
  late final double staffSpace = format.staffSpaceAt(unitsPerMm);

  /// Size of every page, in output units.
  late final Size pageSize = Size(
    format.widthMm * unitsPerMm,
    format.heightMm * unitsPerMm,
  );

  double _mm(double mm) => mm * unitsPerMm;

  /// The systems, laid out for the printable width.
  late final GrandStaffPainter painter = GrandStaffPainter(
    groups: score.staffGroups,
    staffSpace: staffSpace,
    metadata: metadata,
    theme: theme,
    availableWidth: _mm(format.contentWidthMm),
    hideEmptyStaves: format.hideEmptyStaves,
    showMeasureNumbers: format.measureNumbering != MeasureNumbering.none,
    spacingPreferences: spacingPreferences,
    verticalSpacing: format.verticalSpacing,
  );

  /// Where every system goes.
  late final PagePlan plan = PagePlanner.plan(
    [
      for (var i = 0; i < painter.systemCount; i++)
        () {
          final extent = painter.systemExtent(i);
          // With adaptive spacing the systems are stacked by their facing
          // outlines (marks included), not by their boxes.
          final contours = painter.systemContours(i);
          return SystemExtent(
            above: extent.above / staffSpace,
            staffSpan: extent.staffSpan / staffSpace,
            below: extent.below / staffSpace,
            pageBreakBefore: painter.systemStartsPage(i),
            topContour: contours == null
                ? null
                : [for (final v in contours.above) v / staffSpace],
            bottomContour: contours == null
                ? null
                : [for (final v in contours.below) v / staffSpace],
            contourResolution: contours == null
                ? 0.25
                : contours.resolution / staffSpace,
          );
        }(),
    ],
    format,
    firstPageReserve: _titleBlockHeight / staffSpace,
  );

  /// Number of pages.
  int get pageCount => plan.pageCount;

  /// The printed number of page [index] (0-based).
  int pageNumberOf(int index) => format.firstPageNumber + index;

  /// Index of the page that holds bar [measureIndex], or null.
  int? pageOfMeasure(int measureIndex) {
    final system = painter.systemOfMeasure(measureIndex);
    return system == null ? null : plan.pageOfSystem(system)?.index;
  }

  // --- Text ---------------------------------------------------------------

  /// A text style of [points] typographic points in the theme's text face.
  TextStyle _style(
    double points, {
    FontWeight? weight,
    bool italic = false,
  }) => (theme.textStyle ?? const TextStyle())
      .copyWith(
        color: theme.textColor ?? theme.textStyle?.color ?? theme.noteheadColor,
        fontSize: points * 25.4 / 72.0 * unitsPerMm,
        fontWeight: weight,
        fontStyle: italic ? FontStyle.italic : null,
        height: 1.0,
      )
      .withMusicTextFallback();

  TextPainter _text(String text, TextStyle style, {double? maxWidth}) =>
      TextPainter(
        // Already a fallback style; passing it through again is a no-op that
        // keeps the package's text-face rule visible at the TextPainter.
        text: TextSpan(text: text, style: style.withMusicTextFallback()),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
        maxLines: 3,
      )..layout(maxWidth: maxWidth ?? _mm(format.contentWidthMm));

  late final TextStyle _titleStyle = _style(22, weight: FontWeight.bold);
  late final TextStyle _subtitleStyle = _style(14);
  late final TextStyle _creditStyle = _style(11);
  late final TextStyle _smallStyle = _style(9);

  /// The title block's lines, laid out, with their y offsets inside the
  /// block and the block's height.
  late final ({
    List<({TextPainter text, double y, TextAlign align})> lines,
    double height,
  })
  _titleBlock = _layoutTitleBlock();

  ({List<({TextPainter text, double y, TextAlign align})> lines, double height})
  _layoutTitleBlock() {
    final lines = <({TextPainter text, double y, TextAlign align})>[];
    if (!format.titleBlock) return (lines: lines, height: 0.0);
    var y = 0.0;
    final title = score.title;
    if (title != null && title.trim().isNotEmpty) {
      final t = _text(title.trim(), _titleStyle);
      lines.add((text: t, y: y, align: TextAlign.center));
      y += t.height + _mm(2.5);
    }
    final subtitle = score.subtitle;
    if (subtitle != null && subtitle.trim().isNotEmpty) {
      final t = _text(subtitle.trim(), _subtitleStyle);
      lines.add((text: t, y: y, align: TextAlign.center));
      y += t.height + _mm(2.5);
    }
    // Lyricist on the left, composer (and arranger under it) on the right.
    final half = _mm(format.contentWidthMm) * 0.48;
    var left = y;
    var right = y;
    final lyricist = score.lyricist;
    if (lyricist != null && lyricist.trim().isNotEmpty) {
      final t = _text(lyricist.trim(), _creditStyle, maxWidth: half);
      lines.add((text: t, y: left, align: TextAlign.left));
      left += t.height + _mm(1.0);
    }
    final composer = score.composer;
    if (composer != null && composer.trim().isNotEmpty) {
      final t = _text(composer.trim(), _creditStyle, maxWidth: half);
      lines.add((text: t, y: right, align: TextAlign.right));
      right += t.height + _mm(1.0);
    }
    final arranger = score.arranger;
    if (arranger != null && arranger.trim().isNotEmpty) {
      final t = _text('arr. ${arranger.trim()}', _smallStyle, maxWidth: half);
      lines.add((text: t, y: right, align: TextAlign.right));
      right += t.height + _mm(1.0);
    }
    y = left > right ? left : right;
    if (lines.isEmpty) return (lines: lines, height: 0.0);
    return (lines: lines, height: y + _mm(6.0));
  }

  double get _titleBlockHeight => _titleBlock.height;

  // --- Painting -----------------------------------------------------------

  /// Paints page [index] with its top-left corner at the canvas origin. With
  /// [background], the page is first filled white (the paper).
  void paintPage(Canvas canvas, int index, {bool background = true}) {
    if (index < 0 || index >= pageCount) return;
    final page = plan.pages[index];
    if (background) {
      canvas.drawRect(
        Offset.zero & pageSize,
        Paint()..color = const Color(0xFFFFFFFF),
      );
    }
    final left = _mm(format.margins.left);
    final width = _mm(format.contentWidthMm);
    final headerTop = _mm(format.margins.top);
    final musicTop = headerTop + _mm(format.headerHeightMm);
    final footerTop =
        pageSize.height -
        _mm(format.margins.bottom) -
        _mm(format.footerHeightMm);

    final rec = DisplayListCanvas.of(canvas);
    // Title block on the first page.
    if (index == 0) {
      for (final line in _titleBlock.lines) {
        final dx = switch (line.align) {
          TextAlign.left => left,
          TextAlign.right => left + width - line.text.width,
          _ => left + (width - line.text.width) / 2,
        };
        rec?.beginElement('credit');
        paintTextPainter(canvas, line.text, Offset(dx, musicTop + line.y));
        rec?.endElement();
      }
    }

    // Running header.
    final header = format.headerText;
    if (header != null && index > 0 && format.headerHeightMm > 0) {
      final t = _text(_expand(header, index), _smallStyle);
      rec?.beginElement('header');
      paintTextPainter(
        canvas,
        t,
        Offset(left + (width - t.width) / 2, headerTop),
      );
      rec?.endElement();
    }

    // The systems.
    for (var k = 0; k < page.systemCount; k++) {
      final system = page.firstSystem + k;
      canvas.save();
      canvas.translate(left, musicTop + page.staffTops[k] * staffSpace);
      painter.paintSystem(canvas, pageSize, system);
      canvas.restore();
    }

    // Footer: copyright on the first page, the footer text, the page number.
    final footerY = footerTop + _mm(format.footerHeightMm) * 0.35;
    final copyright = score.copyright;
    if (index == 0 && copyright != null && copyright.trim().isNotEmpty) {
      final t = _text(copyright.trim(), _smallStyle);
      rec?.beginElement('copyright');
      paintTextPainter(
        canvas,
        t,
        Offset(left + (width - t.width) / 2, footerY),
      );
      rec?.endElement();
    }
    final footer = format.footerText;
    if (footer != null) {
      final t = _text(
        _expand(footer, index),
        _smallStyle,
        maxWidth: width * 0.7,
      );
      rec?.beginElement('footer');
      paintTextPainter(canvas, t, Offset(left, footerY));
      rec?.endElement();
    }
    if (format.showsNumberOn(index)) {
      final t = _text('${pageNumberOf(index)}', _creditStyle);
      rec?.beginElement('pageNumber');
      paintTextPainter(
        canvas,
        t,
        Offset(left + (width - t.width) / 2, footerY + _mm(1)),
      );
      rec?.endElement();
    }
  }

  String _expand(String template, int index) => PageFormat.expand(
    template,
    page: pageNumberOf(index),
    pages: format.firstPageNumber + pageCount - 1,
    title: score.title,
    composer: score.composer,
  );

  /// The [PlannedPage] for page [index].
  PlannedPage page(int index) => plan.pages[index];

  /// Y, on its page, of the top staff line of system [system].
  double _topLineOnPage(PlannedPage page, int system) =>
      _mm(format.margins.top) +
      _mm(format.headerHeightMm) +
      page.staffTops[system - page.firstSystem] * staffSpace;

  /// The system nearest [pagePoint] on page [pageIndex], and the point in
  /// [painter]'s canvas coordinates that [pagePoint] shows, for
  /// [GrandStaffPainter.noteTapAt] and [GrandStaffPainter.measureTapAt].
  ({int system, Offset canvasPoint})? canvasPointAt(
    int pageIndex,
    Offset pagePoint,
  ) {
    if (pageIndex < 0 || pageIndex >= pageCount) return null;
    final page = plan.pages[pageIndex];
    int? best;
    var bestDistance = double.infinity;
    for (var system = page.firstSystem; system < page.endSystem; system++) {
      final top = _topLineOnPage(page, system);
      final extent = painter.systemExtent(system);
      final upper = top - extent.above;
      final lower = top + extent.staffSpan + extent.below;
      final distance = pagePoint.dy < upper
          ? upper - pagePoint.dy
          : (pagePoint.dy > lower ? pagePoint.dy - lower : 0.0);
      if (distance < bestDistance) {
        bestDistance = distance;
        best = system;
      }
    }
    if (best == null) return null;
    final top = _topLineOnPage(page, best);
    return (
      system: best,
      canvasPoint: Offset(
        pagePoint.dx - _mm(format.margins.left),
        painter.systemTopLineY(best) + (pagePoint.dy - top),
      ),
    );
  }

  /// Where the playback cursor for [position] stands: its page, and its x,
  /// top and bottom on that page. Null when the position names no bar.
  ({int page, double x, double top, double bottom})? playheadAt(
    PlaybackPosition position,
  ) {
    final at = painter.playheadAt(position);
    final system = painter.systemOfMeasure(position.measureIndex);
    if (at == null || system == null) return null;
    final page = plan.pageOfSystem(system);
    if (page == null) return null;
    final shift = _topLineOnPage(page, system) - painter.systemTopLineY(system);
    return (
      page: page.index,
      x: at.x + _mm(format.margins.left),
      top: at.top + shift,
      bottom: at.bottom + shift,
    );
  }

  /// Page [index] as an image, [pixelRatio] pixels per output unit.
  Future<ui.Image> toImage(int index, {double pixelRatio = 1.0}) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(pixelRatio);
    paintPage(canvas, index);
    final picture = recorder.endRecording();
    return picture
        .toImage(
          (pageSize.width * pixelRatio).ceil(),
          (pageSize.height * pixelRatio).ceil(),
        )
        .whenComplete(picture.dispose);
  }

  /// Page [index] encoded as PNG, [pixelRatio] pixels per output unit (at the
  /// default units, 300 dpi is a ratio of 300 / 72).
  Future<Uint8List> toPng(int index, {double pixelRatio = 1.0}) async {
    final image = await toImage(index, pixelRatio: pixelRatio);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }
}
