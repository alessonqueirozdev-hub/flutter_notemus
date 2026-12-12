// lib/src/export/score_svg_exporter.dart
//
// SVG export (ADR-006): the painters draw onto a DisplayListCanvas, and the
// pure-Dart SvgWriter of notemus_core serializes what they drew.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:notemus_core/notemus_core.dart' as core;

import '../../core/core.dart';
import '../rendering/grand_staff_painter.dart';
import '../rendering/score_pages.dart';
import '../smufl/smufl_metadata_loader.dart';
import '../theme/music_score_theme.dart';
import 'band_painting.dart';
import 'display_list_canvas.dart';
import 'score_rasterizer.dart';

/// The fonts the vector exporters embed: the bundled music fonts (Bravura,
/// Greciliae), the bundled text face (Edwin, in its four styles) and any text
/// faces the app supplies.
class NotemusVectorFonts {
  NotemusVectorFonts._();

  static core.SfntFont? _bravura;
  static core.SfntFont? _greciliae;
  static List<core.SfntFont>? _edwin;

  /// Asset keys tried for the bundled fonts: the key a dependent app sees,
  /// then the key this package's own tests see.
  static const List<String> _bravuraKeys = [
    'packages/flutter_notemus/assets/smufl/Bravura.otf',
    'assets/smufl/Bravura.otf',
  ];
  static const List<String> _greciliaeKeys = [
    'packages/flutter_notemus/assets/gregorian/greciliae.ttf',
    'assets/gregorian/greciliae.ttf',
  ];

  /// The bundled Edwin faces. Every string is laid out in Edwin unless the
  /// app supplies a face named before it in `kMusicTextFontFallback`, so the
  /// vector pages embed it too: without it, text fell back to a standard PDF
  /// font (Times) whose letters are narrower or wider than the positions the
  /// layout measured, so words came apart ("Jes u Christ") or ran together.
  static const List<String> _edwinFiles = [
    'Edwin-Roman.otf',
    'Edwin-Italic.otf',
    'Edwin-Bold.otf',
    'Edwin-BdIta.otf',
  ];

  static Future<core.SfntFont?> _load(List<String> keys) async {
    for (final key in keys) {
      try {
        final data = await rootBundle.load(key);
        return core.SfntFont.parse(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      } catch (_) {
        // Try the next key.
      }
    }
    return null;
  }

  /// A font set with the bundled Bravura (registered under [metadata]'s
  /// family when that is the bundled font), Greciliae and Edwin, plus
  /// [textFonts]
  /// (family name -> `.ttf`/`.otf` bytes) and [musicFont] (the bytes of a
  /// non-bundled SMuFL font named by [metadata]).
  static Future<core.VectorFontSet> load({
    SmuflMetadata? metadata,
    Map<String, Uint8List> textFonts = const {},
    Uint8List? musicFont,
  }) async {
    final set = core.VectorFontSet();
    _bravura ??= await _load(_bravuraKeys);
    _greciliae ??= await _load(_greciliaeKeys);
    _edwin ??= [
      for (final file in _edwinFiles)
        ?await _load([
          'packages/flutter_notemus/assets/text/$file',
          'assets/text/$file',
        ]),
    ];
    if (_bravura != null) set.add('Bravura', _bravura!);
    if (_greciliae != null) set.add('Greciliae', _greciliae!);
    // A face the app supplies for Edwin stands for the whole family (the
    // layout measured with it), so the bundled faces are left out then.
    final appEdwin = textFonts.keys.any(
      (f) => core.VectorFontSet.normalizeFamily(f) == 'edwin',
    );
    if (!appEdwin) {
      for (final face in _edwin!) {
        set.add('Edwin', face);
      }
    }
    final family = metadata?.font.fontFamily;
    if (musicFont != null && family != null) {
      set.addBytes(family, musicFont);
    }
    textFonts.forEach(set.addBytes);
    return set;
  }
}

/// Exports engraved music as SVG.
///
/// Every method paints through the same code as the screen and the PNG
/// export ([ScoreRasterizer], [ScorePages], [GrandStaffPainter]), recorded by
/// a [DisplayListCanvas] instead of a raster canvas, and written by the
/// pure-Dart [core.SvgWriter]. The result is SVG 1.1 with the music glyphs
/// as `<text>` in an embedded subset of the music font (or as `<path>`
/// outlines with `SvgOptions(glyphsAsPaths: true)`), and every score element
/// in a `<g id class data-*>` group.
///
/// ```dart
/// final exporter = ScoreSvgExporter(metadata: metadata);
/// final svg = await exporter.staffToSvg(staff, width: 800);
/// ```
///
/// Text (lyrics, titles, tempo marks) is written as `<text>` naming the
/// families the painters used. To embed a text face, pass its bytes in
/// [textFonts] under the family name the score uses (see `MusicTextFont`).
class ScoreSvgExporter {
  ScoreSvgExporter({
    required this.metadata,
    this.theme = const MusicScoreTheme(),
    this.options = const core.SvgOptions(),
    this.textFonts = const {},
    this.musicFont,
    core.VectorFontSet? fonts,
  }) : _fonts = fonts;

  /// Loaded SMuFL metadata of the music font.
  final SmuflMetadata metadata;

  final MusicScoreTheme theme;
  final core.SvgOptions options;

  /// Text faces to embed, by family name.
  final Map<String, Uint8List> textFonts;

  /// Bytes of the music font when it is not the bundled Bravura.
  final Uint8List? musicFont;

  core.VectorFontSet? _fonts;

  /// The fonts used for embedding and outlines.
  Future<core.VectorFontSet> resolveFonts() async =>
      _fonts ??= await NotemusVectorFonts.load(
        metadata: metadata,
        textFonts: textFonts,
        musicFont: musicFont,
      );

  Set<String> get _glyphFamilies => {
    metadata.font.fontFamily,
    'Bravura',
    'Greciliae',
  };

  /// Records whatever [paint] draws on a surface of [size].
  Future<core.DisplayList> recordPainter(
    Size size,
    void Function(Canvas canvas) paint,
  ) async {
    final fonts = await resolveFonts();
    return DisplayListCanvas.record(
      size,
      paint,
      glyphFamilies: _glyphFamilies,
      glyphNameOf: metadata.glyphNameForCodepoint,
      fonts: fonts,
    );
  }

  /// Records one staff laid out [width] wide, exactly as
  /// [ScoreRasterizer.renderStaffToImage] paints it.
  Future<core.DisplayList> recordStaff(
    Staff staff, {
    required double width,
    double staffSpace = 12.0,
    Color background = const Color(0xFFFFFFFF),
  }) async {
    if (staff.isTablature) {
      return recordGroup(
        StaffGroup(staves: [staff]),
        width: width,
        staffSpace: staffSpace,
        background: background,
      );
    }
    final layout = ScoreRasterizer.layoutStaff(
      staff: staff,
      metadata: metadata,
      width: width,
      staffSpace: staffSpace,
    );
    final height = math.max(1.0, layout.logicalHeight);
    return recordPainter(
      Size(layout.logicalWidth, height),
      (canvas) => paintStaffBand(
        canvas,
        layout: layout,
        metadata: metadata,
        theme: theme,
        firstSystem: 0,
        systemCount: math.max(1, layout.systemCount),
        topLogicalY: -layout.engine.contentTopOverflow(layout.elements),
        width: layout.logicalWidth,
        height: height,
        background: background,
      ),
    );
  }

  /// Records a multi-staff [group] as a braced grand staff.
  Future<core.DisplayList> recordGroup(
    StaffGroup group, {
    required double width,
    double staffSpace = 12.0,
    Color background = const Color(0xFFFFFFFF),
  }) async {
    final layout = ScoreRasterizer.layoutGroup(
      group: group,
      metadata: metadata,
      width: width,
      staffSpace: staffSpace,
      theme: theme,
    );
    final height = math.max(1.0, layout.logicalHeight);
    return recordPainter(
      Size(layout.logicalWidth, height),
      (canvas) => paintGroupBand(
        canvas,
        layout: layout,
        topLogicalY: 0,
        width: layout.logicalWidth,
        height: height,
        background: background,
      ),
    );
  }

  /// Records every staff group of [score], stacked as on screen.
  Future<core.DisplayList> recordScore(
    Score score, {
    required double width,
    double staffSpace = 12.0,
    Color background = const Color(0xFFFFFFFF),
  }) async {
    final painter = GrandStaffPainter(
      groups: score.staffGroups,
      staffSpace: staffSpace,
      metadata: metadata,
      theme: theme,
      availableWidth: width,
    );
    final w = math.max(
      width,
      painter.systemCount == 0 ? 0.0 : painter.contentWidth,
    );
    final h = math.max(1.0, painter.totalHeight);
    return recordPainter(Size(w, h), (canvas) {
      canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = background);
      painter.paint(canvas, Size(w, h));
    });
  }

  /// Records page [index] of [pages], in the pages' units (points by
  /// default).
  Future<core.DisplayList> recordPage(ScorePages pages, int index) =>
      recordPainter(pages.pageSize, (canvas) => pages.paintPage(canvas, index));

  /// Writes [list] as SVG with this exporter's fonts and options.
  Future<String> toSvg(core.DisplayList list) async {
    final fonts = await resolveFonts();
    // The recordings paint their own background.
    return core.SvgWriter(
      fonts: fonts,
      options: options.withBackground(null),
    ).write(list);
  }

  /// One staff as SVG (see [recordStaff]).
  Future<String> staffToSvg(
    Staff staff, {
    required double width,
    double staffSpace = 12.0,
  }) async => toSvg(
    await recordStaff(
      staff,
      width: width,
      staffSpace: staffSpace,
      background: _background,
    ),
  );

  /// A braced group as SVG (see [recordGroup]).
  Future<String> groupToSvg(
    StaffGroup group, {
    required double width,
    double staffSpace = 12.0,
  }) async => toSvg(
    await recordGroup(
      group,
      width: width,
      staffSpace: staffSpace,
      background: _background,
    ),
  );

  /// The whole score as one SVG (see [recordScore]).
  Future<String> scoreToSvg(
    Score score, {
    required double width,
    double staffSpace = 12.0,
  }) async => toSvg(
    await recordScore(
      score,
      width: width,
      staffSpace: staffSpace,
      background: _background,
    ),
  );

  /// Page [index] of [pages] as SVG.
  Future<String> pageToSvg(ScorePages pages, int index) async =>
      toSvg(await recordPage(pages, index));

  /// Every page of [pages] as SVG.
  Future<List<String>> pagesToSvg(ScorePages pages) async => [
    for (var i = 0; i < pages.pageCount; i++) await pageToSvg(pages, i),
  ];

  Color get _background => Color(options.background ?? 0x00000000);
}

/// Engraves [score] as one SVG document: every staff group stacked in
/// systems [width] logical pixels wide, as the `GrandStaff` widget shows it.
///
/// Loads the SMuFL metadata when [metadata] is not given. See
/// [ScoreSvgExporter] for the options.
Future<String> exportScoreToSvg(
  Score score, {
  SmuflMetadata? metadata,
  double width = 800,
  double staffSpace = 12.0,
  MusicScoreTheme theme = const MusicScoreTheme(),
  core.SvgOptions options = const core.SvgOptions(),
  Map<String, Uint8List> textFonts = const {},
}) async {
  final m = metadata ?? SmuflMetadata();
  if (m.isNotLoaded) await m.load();
  return ScoreSvgExporter(
    metadata: m,
    theme: theme,
    options: options,
    textFonts: textFonts,
  ).scoreToSvg(score, width: width, staffSpace: staffSpace);
}

/// Engraves [score] on pages of [format] and returns one SVG per page, in
/// points, page for page the same as `ScorePages` and the PDF export.
Future<List<String>> exportScorePagesToSvg(
  Score score, {
  SmuflMetadata? metadata,
  core.PageFormat format = const core.PageFormat(),
  MusicScoreTheme theme = const MusicScoreTheme(),
  core.SvgOptions options = const core.SvgOptions(),
  Map<String, Uint8List> textFonts = const {},
}) async {
  final m = metadata ?? SmuflMetadata();
  if (m.isNotLoaded) await m.load();
  final pages = ScorePages(
    score: score,
    metadata: m,
    format: format,
    theme: theme,
  );
  return ScoreSvgExporter(
    metadata: m,
    theme: theme,
    options: options,
    textFonts: textFonts,
  ).pagesToSvg(pages);
}
