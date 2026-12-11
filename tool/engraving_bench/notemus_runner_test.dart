// tool/engraving_bench/notemus_runner_test.dart
//
// The flutter_notemus half of the engraving benchmark. It is a `flutter test`
// file only because that is the cheapest way to get a live Flutter engine
// (fonts, `Picture.toImage`, PNG encoding) without a device. It is NOT part of
// the package test suite: it lives outside `test/`, and it skips itself unless
// `--dart-define=BENCH_CONFIG=<path>` points at a config file written by
// `tool/engraving_bench/bench/run.py`.
//
// For every MusicXML file in the config it records, as one JSON line:
//
// * parse / layout outcome and timings (layout split by stage);
// * what the importer READ (per-measure pitch/duration tokens), so the Python
//   side can diff it against Verovio's reading;
// * the score painted ONCE through `DisplayListCanvas`: every drawn item with
//   its ink layer, owning score element (system, staff, measure, onset) and
//   exact shape (glyph outline, filled polygon or stroked polyline), written
//   to `<itemsDir>/<id>.json` for the exact collision rule (method `exact`);
// * per-system horizontal positions of every rhythmic event (spacing metric),
//   read from the same recording;
// * with method `raster` (kept for one release), one ink mask per category,
//   painted with a theme in which only that category is opaque.
//
// With `"mode": "crops"` it instead paints the listed regions of the listed
// files to PNG, with the two colliding items outlined: the "where to look"
// pictures of the report.
//
// Only the public API is used (`package:flutter_notemus/flutter_notemus.dart`
// and `package:notemus_core/notemus_core.dart`).
//
// A line `{"event":"start","id":...}` is written and flushed before each file,
// so the driver can tell which file hung when it kills a run that exceeds the
// per-file timeout.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_test/flutter_test.dart';
import 'package:notemus_core/notemus_core.dart' as core;

const String _configPath = String.fromEnvironment('BENCH_CONFIG');

/// Family the benchmark registers the shared text face under. The Python
/// side draws Verovio's text with the same file.
const String _textFamily = 'BenchSerif';

const Color _ink = Color(0xFF000000);
// Hidden layers are transparent WHITE, not transparent black: some renderers
// derive a colour from a theme colour with `withValues(alpha: ...)` (the
// melisma line does it from `noteheadColor`), which turns a transparent black
// into visible black ink. A derived white is light and is not counted as ink.
const Color _none = Color(0x00FFFFFF);

/// Ink categories ("layers") of the collision rule. Staff lines, ledger
/// lines, measure numbers, tuplets, octave lines, breath marks and similar
/// are not part of it.
const List<String> kLayers = [
  'notehead',
  'stem',
  'beam',
  'accidental',
  'rest',
  'articulation',
  'dynamic',
  'slur',
  'text',
  'clefkey',
  'barline',
  'harmony',
];

TextStyle _text(Color color) =>
    TextStyle(color: color, fontFamily: _textFamily);

/// Theme in which only [layer] is opaque. `null` gives the plain black theme
/// used for the timed layout pass and the display-list recording. Only
/// colours change between layers, so the layout is identical in every pass.
MusicScoreTheme themeFor(String? layer) {
  Color c(String category) => layer == null || layer == category ? _ink : _none;
  return MusicScoreTheme(
    staffLineColor: layer == null ? _ink : _none,
    noteheadColor: c('notehead'),
    stemColor: c('stem'),
    beamColor: c('beam'),
    accidentalColor: c('accidental'),
    restColor: c('rest'),
    articulationColor: c('articulation'),
    ornamentColor: c('articulation'),
    dynamicColor: c('dynamic'),
    slurColor: c('slur'),
    tieColor: c('slur'),
    textColor: c('text'),
    metronomeColor: c('text'),
    clefColor: c('clefkey'),
    keySignatureColor: c('clefkey'),
    timeSignatureColor: c('clefkey'),
    barlineColor: c('barline'),
    repeatColor: c('barline'),
    tupletColor: layer == null ? _ink : _none,
    breathColor: layer == null ? _ink : _none,
    caesuraColor: layer == null ? _ink : _none,
    octaveColor: layer == null ? _ink : _none,
    clusterColor: c('notehead'),
    harmonicColor: c('notehead'),
    textStyle: _text(c('text')),
    dynamicTextStyle: _text(c('dynamic')),
    tupletTextStyle: _text(layer == null ? _ink : _none),
    tempoTextStyle: _text(c('text')),
    expressionTextStyle: _text(c('text')),
    lyricTextStyle: _text(c('text')),
    chordTextStyle: _text(c('harmony')),
    rehearsalTextStyle: _text(c('text')),
    repeatTextStyle: _text(c('text')),
    octaveTextStyle: _text(layer == null ? _ink : _none),
    metronomeTextStyle: _text(c('text')),
    measureNumberTextStyle: _text(layer == null ? _ink : _none),
    textFontFamily: _textFamily,
  );
}

Future<core.VectorFontSet> _loadFonts(String textFontPath) async {
  final bravura = await File('assets/smufl/Bravura.otf').readAsBytes();
  for (final family in const ['packages/flutter_notemus/Bravura', 'Bravura']) {
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.view(bravura.buffer)))).load();
  }
  final text = await File(textFontPath).readAsBytes();
  await (FontLoader(
    _textFamily,
  )..addFont(Future.value(ByteData.view(text.buffer)))).load();
  MusicTextFont.use(_textFamily);
  await SmuflMetadata().load();
  // Outlines for the exact method: the music font and the bench text face.
  return core.VectorFontSet()
    ..addBytes('Bravura', bravura)
    ..addBytes(_textFamily, text);
}

/// What the importer read, per measure index, summed over every staff.
///
/// Notes become `"<midi>:<mei dur>:<dots>"`; grace notes are counted apart
/// because engines disagree on whether they belong to the measure's content.
Map<String, Object?> readModel(Score score) {
  final staves = score.allStaves;
  var measureCount = 0;
  for (final staff in staves) {
    if (staff.measures.length > measureCount) {
      measureCount = staff.measures.length;
    }
  }
  final perMeasure = List.generate(
    measureCount,
    (_) => <String, Object?>{'n': <String>[], 'r': 0, 'g': 0},
  );
  var notes = 0;
  var rests = 0;
  var graces = 0;

  void visit(MusicalElement element, Map<String, Object?> bucket) {
    if (element is Note) {
      if (element.isGraceNote) {
        graces++;
        bucket['g'] = (bucket['g']! as int) + 1;
        return;
      }
      notes++;
      (bucket['n']! as List<String>).add(
        '${element.pitch.midiNumber}:${element.duration.type.meiDurValue}'
        ':${element.duration.dots}',
      );
    } else if (element is Chord) {
      for (final note in element.notes) {
        if (note.isGraceNote) {
          graces++;
          bucket['g'] = (bucket['g']! as int) + 1;
          continue;
        }
        notes++;
        (bucket['n']! as List<String>).add(
          '${note.pitch.midiNumber}:${element.duration.type.meiDurValue}'
          ':${element.duration.dots}',
        );
      }
    } else if (element is Rest) {
      rests++;
      bucket['r'] = (bucket['r']! as int) + 1;
    } else if (element is Tuplet) {
      for (final inner in element.elements) {
        visit(inner, bucket);
      }
    }
  }

  for (final staff in staves) {
    for (var i = 0; i < staff.measures.length; i++) {
      for (final element in staff.measures[i].allElements) {
        visit(element, perMeasure[i]);
      }
    }
  }
  return {
    'measures': measureCount,
    'staves': staves.length,
    'notes': notes,
    'rests': rests,
    'graces': graces,
    'perMeasure': perMeasure,
  };
}

// ---------------------------------------------------------------------------
// Exact method: the display list
// ---------------------------------------------------------------------------

/// Bench layer of a display-list item, or null when the collision rule does
/// not count it. The same grouping the raster method's themes paint: dots
/// with noteheads, flags with stems, ornaments with articulations, ties with
/// slurs, lyrics with text, braces and brackets with barlines.
String? layerOf(core.DlItem item) {
  final name = item.glyphName ?? '';
  return switch (item.category) {
    core.DlCategory.notehead || core.DlCategory.dot => 'notehead',
    core.DlCategory.stem || core.DlCategory.flag => 'stem',
    core.DlCategory.beam => 'beam',
    core.DlCategory.accidental => 'accidental',
    core.DlCategory.rest => 'rest',
    // Breath marks and caesuras are never painted by the raster method and
    // are unclassified on Verovio's side.
    core.DlCategory.articulation
        when name.startsWith('breathMark') || name.startsWith('caesura') =>
      null,
    core.DlCategory.articulation || core.DlCategory.ornament => 'articulation',
    core.DlCategory.dynamic => 'dynamic',
    core.DlCategory.slur => 'slur',
    core.DlCategory.text || core.DlCategory.lyric => 'text',
    core.DlCategory.chordSymbol => 'harmony',
    core.DlCategory.clefkey => 'clefkey',
    core.DlCategory.barline || core.DlCategory.bracket => 'barline',
    _ => null,
  };
}

/// Scopes that group elements but are not score elements themselves.
const Set<String> _structural = {'system', 'staff', 'lines'};

/// Colour of a command, as 0xAARRGGBB.
int _colorOf(core.DlCommand c) => switch (c) {
  core.DlGlyph(:final color) => color,
  core.DlText(:final color) => color,
  core.DlLine(:final paint) => paint.color,
  core.DlRect(:final paint) => paint.color,
  core.DlOval(:final paint) => paint.color,
  core.DlPathCommand(:final paint) => paint.color,
};

/// Ink is opaque AND dark, the same rule the raster masks apply (a white
/// knock-out behind a tuplet number is not ink).
bool _isInk(int argb) => (argb >>> 24) >= 128 && ((argb >> 16) & 0xFF) < 128;

double _r3(double v) => (v * 1000).roundToDouble() / 1000;

/// Flattens [segments] into closed polygons, `[x0, y0, x1, y1, ...]` each,
/// mapping every point through [map].
List<List<double>> _flatten(
  List<core.DlPathSegment> segments,
  core.Offset2D Function(double x, double y) map, {
  double round = 1000,
}) {
  final out = <List<double>>[];
  var pts = <double>[];
  var x = 0.0, y = 0.0;
  void add(double px, double py) {
    final p = map(px, py);
    pts
      ..add((p.dx * round).roundToDouble() / round)
      ..add((p.dy * round).roundToDouble() / round);
  }

  void flush() {
    if (pts.length >= 4) out.add(pts);
    pts = <double>[];
  }

  for (final s in segments) {
    switch (s) {
      case core.DlMoveTo():
        flush();
        add(s.x, s.y);
        x = s.x;
        y = s.y;
      case core.DlLineTo():
        if (pts.isEmpty) add(x, y);
        add(s.x, s.y);
        x = s.x;
        y = s.y;
      case core.DlQuadTo():
        if (pts.isEmpty) add(x, y);
        for (var i = 1; i <= 6; i++) {
          final t = i / 6, u = 1 - t;
          add(
            u * u * x + 2 * u * t * s.x1 + t * t * s.x,
            u * u * y + 2 * u * t * s.y1 + t * t * s.y,
          );
        }
        x = s.x;
        y = s.y;
      case core.DlCubicTo():
        if (pts.isEmpty) add(x, y);
        for (var i = 1; i <= 8; i++) {
          final t = i / 8, u = 1 - t;
          add(
            u * u * u * x +
                3 * u * u * t * s.x1 +
                3 * u * t * t * s.x2 +
                t * t * t * s.x,
            u * u * u * y +
                3 * u * u * t * s.y1 +
                3 * u * t * t * s.y2 +
                t * t * t * s.y,
          );
        }
        x = s.x;
        y = s.y;
      case core.DlClose():
        flush();
    }
  }
  flush();
  return out;
}

/// Everything the exact collision rule needs from one recording, in staff
/// spaces, plus the spacing rows read from it.
class ExactExport {
  ExactExport(
    this.list,
    this.fonts,
    this.metadata,
    this.staffSpace,
    this.systemRanges,
  );

  final core.DisplayList list;
  final core.VectorFontSet fonts;
  final SmuflMetadata metadata;
  final double staffSpace;

  /// First and last score measure of each system: the layout numbers
  /// measures (and counts onsets) from the start of the system.
  final List<({int start, int end})> systemRanges;

  /// Glyph outlines used, by `<family>:<codepoint>`, in em units (y up).
  final Map<String, List<List<double>>?> outlines = {};
  final Map<int, int> _ownerIndex = {};
  final List<List<Object?>> owners = [];
  final List<Map<String, Object?>> items = [];
  final Map<int, core.Rect2D> _staffLines = {};
  final Map<int, (int, int)> _staffLinesAt = {};

  /// Leftmost notehead/rest glyph origin of each event owner (page x, sp).
  final Map<int, double> _eventX = {};
  int unshaped = 0;

  core.Offset2D Function(double, double) _toSp(core.Affine2D t) {
    final k = 1 / staffSpace;
    return (x, y) {
      final p = t.applyXY(x, y);
      return core.Offset2D(p.dx * k, p.dy * k);
    };
  }

  /// `(system, staff)` of the scopes around element [index].
  (int, int) _place(int index) {
    var system = -1, staff = -1;
    var i = index;
    while (i >= 0) {
      final e = list.elements[i];
      if (staff < 0 && e.kind == 'staff') {
        staff = int.tryParse(e.data['staff'] ?? '') ?? -1;
      }
      if (system < 0 && e.kind == 'system') {
        system = int.tryParse(e.data['system'] ?? '') ?? -1;
      }
      i = e.parent;
    }
    return (system, staff);
  }

  /// The score element that owns element scope [index]: the innermost
  /// non-structural scope, a chord rather than a note inside it.
  int _owner(int index) {
    var i = index;
    while (i >= 0 && _structural.contains(list.elements[i].kind)) {
      i = list.elements[i].parent;
    }
    if (i < 0) return -1;
    if (list.elements[i].kind == 'note') {
      var j = list.elements[i].parent;
      while (j >= 0) {
        final kind = list.elements[j].kind;
        if (kind == 'chord') return j;
        if (!_structural.contains(kind) && kind != 'beam') break;
        j = list.elements[j].parent;
      }
    }
    return i;
  }

  int _ownerRow(int element) {
    final known = _ownerIndex[element];
    if (known != null) return known;
    final e = list.elements[element];
    final (system, staff) = _place(element);
    // Measure and onset: from the element, else the nearest scope that has
    // them (an articulation inside a note).
    String? measure, onset, voice;
    var i = element;
    while (i >= 0 && measure == null) {
      final d = list.elements[i].data;
      measure = d['measure'];
      onset ??= d['onset'];
      voice ??= d['voice'];
      i = list.elements[i].parent;
    }
    final source = e.source;
    final grace = switch (source) {
      Note(:final isGraceNote) => isGraceNote,
      Chord(:final notes) => notes.isNotEmpty && notes.first.isGraceNote,
      _ => false,
    };
    final onsetWhole = onset == null ? null : double.tryParse(onset);
    final row = <Object?>[
      e.kind,
      e.id,
      system,
      staff,
      // 0-based score measure index: the data attribute is 1-based and
      // counts from the first measure of the system. Made score-wide here;
      // the onset (whole notes from the start of the system) is made
      // measure-relative in [build].
      measure == null || system < 0 || system >= systemRanges.length
          ? -1
          : systemRanges[system].start + (int.tryParse(measure) ?? 1) - 1,
      onsetWhole == null ? null : onsetWhole * 4,
      voice == null ? null : int.tryParse(voice),
      grace ? 1 : 0,
      // Beams carry their group: stems drawn by a beam painter belong to the
      // notes of that group, found again by x on the Python side.
      e.kind == 'beam' && source != null ? 1 : 0,
    ];
    owners.add(row);
    return _ownerIndex[element] = owners.length - 1;
  }

  String? _outlineKey(String family, int codepoint) {
    final normalized = core.VectorFontSet.normalizeFamily(family);
    final key = '$normalized:$codepoint';
    if (!outlines.containsKey(key)) {
      final font = fonts.resolve(family);
      final outline = font?.outlineForCodepoint(codepoint);
      if (font == null || outline == null) {
        outlines[key] = null;
      } else {
        final upem = font.unitsPerEm.toDouble();
        outlines[key] = _flatten(
          outline.segments,
          (x, y) => core.Offset2D(x / upem, y / upem),
          round: 10000,
        );
      }
    }
    return outlines[key] == null ? null : key;
  }

  /// Maps em units (y up) of a glyph drawn at [origin] with [fontSize] under
  /// [t] to staff spaces, as `[a, b, c, d, e, f]`.
  List<double> _glyphMatrix(
    core.Affine2D t,
    core.Offset2D origin,
    double fontSize, {
    bool italic = false,
  }) {
    // Flutter's synthetic oblique for a face with no italic: skew x by 1/4
    // of the height above the baseline.
    final g = core.Affine2D(
      fontSize,
      0,
      italic ? fontSize * 0.25 : 0,
      -fontSize,
      origin.dx,
      origin.dy,
    );
    final m = core.Affine2D.scaling(1 / staffSpace).multiply(t).multiply(g);
    return [
      for (final v in [m.a, m.b, m.c, m.d, m.e, m.f])
        (v * 100000).roundToDouble() / 100000,
    ];
  }

  void _box(String layer, int owner, core.Rect2D r) {
    items.add({
      'l': layer,
      'o': owner,
      'p': [
        [
          _r3(r.left / staffSpace),
          _r3(r.top / staffSpace),
          _r3(r.right / staffSpace),
          _r3(r.top / staffSpace),
          _r3(r.right / staffSpace),
          _r3(r.bottom / staffSpace),
          _r3(r.left / staffSpace),
          _r3(r.bottom / staffSpace),
        ],
      ],
    });
  }

  void _glyph(
    String layer,
    int owner,
    core.DlCommand c,
    String family,
    int codepoint,
    core.Offset2D origin,
    double fontSize, {
    String? name,
    bool italic = false,
  }) {
    final key = _outlineKey(family, codepoint);
    if (key != null) {
      items.add({
        'l': layer,
        'o': owner,
        'g': [
          key,
          ..._glyphMatrix(c.transform, origin, fontSize, italic: italic),
        ],
      });
      return;
    }
    // No outline: the SMuFL bounding box from the font metadata (staff
    // spaces, y up; one em is four staff spaces).
    final bbox = name == null ? null : metadata.getGlyphBBox(name);
    final ne = bbox?['bBoxNE'], sw = bbox?['bBoxSW'];
    if (ne == null || sw == null) {
      unshaped++;
      return;
    }
    final s = fontSize / 4;
    _box(
      layer,
      owner,
      c.transform.applyRect(
        core.Rect2D.fromLTRB(
          origin.dx + sw[0] * s,
          origin.dy - ne[1] * s,
          origin.dx + ne[0] * s,
          origin.dy - sw[1] * s,
        ),
      ),
    );
  }

  void _stroke(
    String layer,
    int owner,
    List<double> pts,
    double width,
    bool closed,
  ) {
    items.add({
      'l': layer,
      'o': owner,
      's': [_r3(width / staffSpace), closed ? 1 : 0, pts],
    });
  }

  /// Hairlines are one device pixel wide; at the bench's 10 units per staff
  /// space that is a tenth of a space.
  double _width(core.DlPaint p, core.Affine2D t) =>
      (p.strokeWidth == 0 ? 1.0 : p.strokeWidth * t.meanScale);

  void _shape(String layer, int owner, core.DlItem item) {
    final c = item.command;
    final toSp = _toSp(c.transform);
    switch (c) {
      case core.DlGlyph():
        _glyph(
          layer,
          owner,
          c,
          c.fontFamily,
          c.codepoint,
          c.origin,
          c.fontSize,
          name: c.name,
        );
      case core.DlText():
        final xs = c.charX;
        var k = 0;
        for (final cp in c.text.runes) {
          final dx = xs != null && k < xs.length ? xs[k] : null;
          k += cp > 0xFFFF ? 2 : 1;
          if (dx == null || cp == 0x20) continue;
          final font = fonts.resolve(c.fontFamily, c.fontFallback);
          _glyph(
            layer,
            owner,
            c,
            font == null ? c.fontFamily : _textFamily,
            cp,
            core.Offset2D(c.origin.dx + dx, c.origin.dy),
            c.fontSize,
            italic: c.italic,
          );
        }
      case core.DlLine(:final p1, :final p2, :final paint):
        final w = _width(paint, c.transform);
        final a = c.transform.apply(p1), b = c.transform.apply(p2);
        var dx = b.dx - a.dx, dy = b.dy - a.dy;
        final len = math.sqrt(dx * dx + dy * dy);
        if (len == 0) return;
        dx /= len;
        dy /= len;
        final ext = paint.cap == core.DlStrokeCap.butt ? 0.0 : w / 2;
        final nx = -dy * w / 2, ny = dx * w / 2;
        final x1 = a.dx - dx * ext, y1 = a.dy - dy * ext;
        final x2 = b.dx + dx * ext, y2 = b.dy + dy * ext;
        final k = 1 / staffSpace;
        items.add({
          'l': layer,
          'o': owner,
          'p': [
            [
              for (final v in [
                x1 + nx,
                y1 + ny,
                x2 + nx,
                y2 + ny,
                x2 - nx,
                y2 - ny,
                x1 - nx,
                y1 - ny,
              ])
                _r3(v * k),
            ],
          ],
        });
      case core.DlRect(:final rect, :final paint):
        final path = core.DlPath.rect(rect);
        if (paint.stroke) {
          for (final p in _flatten(path.segments, toSp)) {
            _stroke(layer, owner, p, _width(paint, c.transform), true);
          }
        } else {
          items.add({
            'l': layer,
            'o': owner,
            'p': _flatten(path.segments, toSp),
          });
        }
      case core.DlOval(:final rect, :final paint):
        final path = core.DlPath.oval(rect);
        if (paint.stroke) {
          for (final p in _flatten(path.segments, toSp)) {
            _stroke(layer, owner, p, _width(paint, c.transform), true);
          }
        } else {
          items.add({
            'l': layer,
            'o': owner,
            'p': _flatten(path.segments, toSp),
          });
        }
      case core.DlPathCommand(:final path, :final paint):
        if (paint.stroke) {
          var closed = false;
          for (final s in path.segments) {
            if (s is core.DlClose) closed = true;
          }
          for (final p in _flatten(path.segments, toSp)) {
            _stroke(layer, owner, p, _width(paint, c.transform), closed);
          }
        } else {
          items.add({
            'l': layer,
            'o': owner,
            'p': _flatten(path.segments, toSp),
          });
        }
    }
  }

  void build() {
    for (final item in list.items) {
      final c = item.command;
      if (c.element < 0) continue;
      if (item.category == core.DlCategory.staffLine) {
        // Per-system staff rectangles, from the staff lines themselves.
        final b = c.bounds;
        if (b != null) {
          _staffLines[c.element] =
              _staffLines[c.element]?.expandToInclude(b) ?? b;
          _staffLinesAt[c.element] = _place(c.element);
        }
        continue;
      }
      if (!_isInk(_colorOf(c))) continue;
      final ownerElement = _owner(c.element);
      if (ownerElement < 0) continue;
      final layer = layerOf(item);
      if (layer == null) continue;
      final owner = _ownerRow(ownerElement);
      final kind = list.elements[ownerElement].kind;
      if (c is core.DlGlyph &&
          (kind == 'note' || kind == 'chord' || kind == 'rest') &&
          (item.category == core.DlCategory.notehead ||
              item.category == core.DlCategory.rest)) {
        final x = c.transform.apply(c.origin).dx / staffSpace;
        final known = _eventX[owner];
        if (known == null || x < known) _eventX[owner] = x;
      }
      _shape(layer, owner, item);
    }
    // Onsets from the start of each measure: the earliest event of the
    // measure (in any staff) is its downbeat.
    final starts = <(int, int), double>{};
    for (final o in owners) {
      final onset = o[5] as double?;
      final measure = o[4]! as int;
      if (onset == null || measure < 0) continue;
      if (o[0] != 'note' && o[0] != 'chord' && o[0] != 'rest') continue;
      final key = (o[2]! as int, measure);
      final known = starts[key];
      if (known == null || onset < known) starts[key] = onset;
    }
    for (final o in owners) {
      final onset = o[5] as double?;
      if (onset == null) continue;
      final start = starts[(o[2]! as int, o[4]! as int)];
      o[5] = start == null ? null : _r3(onset - start);
    }
  }

  /// `[system, staff, x0, y0, x1, y1]` per drawn five-line staff, in sp.
  List<List<num>> get staves => [
    for (final e in _staffLines.entries)
      [
        _staffLinesAt[e.key]!.$1,
        _staffLinesAt[e.key]!.$2,
        _r3(e.value.left / staffSpace),
        _r3(e.value.top / staffSpace),
        _r3(e.value.right / staffSpace),
        _r3(e.value.bottom / staffSpace),
      ],
  ];

  /// Rows `[system, staff, measureIndex, onsetInQuarters, x, kind]` for the
  /// spacing metric (kind 0 note, 1 chord, 2 rest), from the leftmost
  /// notehead or rest glyph of every non-grace event: the same point the
  /// Verovio side reads (the notehead's glyph origin).
  List<List<num>> get spacing => [
    for (final e in _eventX.entries)
      if (owners[e.key][7] == 0 &&
          (owners[e.key][4]! as int) >= 0 &&
          owners[e.key][5] != null)
        [
          owners[e.key][2]! as int,
          owners[e.key][3]! as int,
          owners[e.key][4]! as int,
          owners[e.key][5]! as double,
          double.parse(e.value.toStringAsFixed(4)),
          switch (owners[e.key][0]) {
            'chord' => 1,
            'rest' => 2,
            _ => 0,
          },
        ],
  ];
}

// ---------------------------------------------------------------------------
// Raster method (kept for one release)
// ---------------------------------------------------------------------------

/// Paints [painter] in horizontal bands of at most [maxBand] pixels and writes
/// the ink mask (opaque and dark) of the whole score to `<prefix>.mask`: the
/// ASCII magic `NMSK`, width and height as little-endian uint32, then one
/// bit per pixel, rows padded to whole bytes, most significant bit first
/// (the layout of numpy's `packbits(axis=1)`). Returns the file name.
///
/// Raw bits instead of PNG: encoding a PNG per band was most of the run time.
Future<String> paintLayer({
  required GrandStaffPainter painter,
  required double width,
  required double height,
  required double pixelRatio,
  required int maxBand,
  required String prefix,
}) async {
  final pxWidth = (width * pixelRatio).ceil();
  final pxHeight = (height * pixelRatio).ceil();
  final rowBytes = (pxWidth + 7) >> 3;
  final out = BytesBuilder(copy: false);
  final header = ByteData(12)
    ..setUint8(0, 0x4E)
    ..setUint8(1, 0x4D)
    ..setUint8(2, 0x53)
    ..setUint8(3, 0x4B)
    ..setUint32(4, pxWidth, Endian.little)
    ..setUint32(8, pxHeight, Endian.little);
  out.add(header.buffer.asUint8List());
  for (var top = 0; top < pxHeight; top += maxBand) {
    final bandHeight = (pxHeight - top) < maxBand ? pxHeight - top : maxBand;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.clipRect(
      Rect.fromLTWH(0, 0, pxWidth.toDouble(), bandHeight.toDouble()),
    );
    canvas.translate(0, -top.toDouble());
    canvas.scale(pixelRatio);
    painter.paint(canvas, Size(width, height));
    final picture = recorder.endRecording();
    final image = await picture.toImage(pxWidth, bandHeight);
    picture.dispose();
    final rgba = (await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!.buffer.asUint8List();
    image.dispose();
    final bits = Uint8List(rowBytes * bandHeight);
    for (var y = 0; y < bandHeight; y++) {
      final row = y * pxWidth * 4;
      final dst = y * rowBytes;
      for (var x = 0; x < pxWidth; x++) {
        // Ink is dark AND opaque: the tuplet renderer paints an opaque WHITE
        // knock-out behind its number, which is not ink in any layer.
        final i = row + x * 4;
        if (rgba[i + 3] >= 128 && rgba[i] < 128) {
          bits[dst + (x >> 3)] |= 0x80 >> (x & 7);
        }
      }
    }
    out.add(bits);
  }
  final name = '$prefix.mask';
  await File(name).writeAsBytes(out.takeBytes());
  return name;
}

// ---------------------------------------------------------------------------

class _Bench {
  _Bench(this.config, this.metadata, this.fonts);

  final Map<String, Object?> config;
  final SmuflMetadata metadata;
  final core.VectorFontSet fonts;

  double get staffSpace => (config['staffSpace']! as num).toDouble();
  double get width => (config['pageWidthSp']! as num).toDouble() * staffSpace;

  Score parse(String path, List<String> warnings) =>
      MusicXMLParser.scoreFromBytes(
        File(path).readAsBytesSync(),
        warnings: warnings,
      );

  GrandStaffPainter layout(Score score, {String? layer}) => GrandStaffPainter(
    groups: score.staffGroups,
    staffSpace: staffSpace,
    metadata: metadata,
    theme: themeFor(layer),
    availableWidth: width,
    // BENCH_SPACING=legacy measures the 3.x spacing law.
    spacingPreferences: Platform.environment['BENCH_SPACING'] == 'legacy'
        ? SpacingPreferences.legacy
        : null,
    verticalSpacing: config['verticalSpacing'] == 'fixed'
        ? const core.VerticalSpacing.fixed()
        : null,
  );

  /// Pages the systems of [painter] fill at the bench's page height with the
  /// default `PageFormat` gaps, stacked as `ScorePages` stacks them.
  int pageCount(GrandStaffPainter painter) {
    final height = (config['pageHeightSp'] as num?)?.toDouble() ?? 159.4;
    final systems = <core.SystemExtent>[];
    for (var i = 0; i < painter.systemCount; i++) {
      final extent = painter.systemExtent(i);
      final contours = painter.systemContours(i);
      systems.add(
        core.SystemExtent(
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
        ),
      );
    }
    return core.PagePlanner.plan(
      systems,
      const core.PageFormat(),
      pageHeight: height,
    ).pageCount;
  }

  /// Top line of the first system to the bottom line of the last, in staff
  /// spaces.
  double musicHeight(GrandStaffPainter painter) {
    final n = painter.systemCount;
    if (n == 0) return 0.0;
    return (painter.systemTopLineY(n - 1) +
            painter.systemExtent(n - 1).staffSpan -
            painter.systemTopLineY(0)) /
        staffSpace;
  }

  Future<Map<String, Object?>> benchOne(Map<String, Object?> entry) async {
    final id = entry['id']! as String;
    final method = (config['method'] as String?) ?? 'exact';
    final exact = method == 'exact' || method == 'both';
    final raster = method == 'raster' || method == 'both';
    final pixelsPerSpace = (config['pixelsPerSpace']! as num).toDouble();
    final masksDir = config['masksDir'] as String?;
    final itemsDir = config['itemsDir'] as String?;
    final result = <String, Object?>{'event': 'done', 'id': id};

    final warnings = <String>[];
    final watch = Stopwatch()..start();
    final Score score;
    try {
      score = parse(entry['path']! as String, warnings);
    } catch (error, stack) {
      result['status'] = 'parse_error';
      result['error'] = _describe(error, stack);
      return result;
    }
    result['parseMs'] = watch.elapsedMicroseconds / 1000.0;
    result['warnings'] = warnings.length;
    result['reading'] = readModel(score);

    if (score.staffGroups.isEmpty || score.allStaves.isEmpty) {
      result['status'] = 'empty';
      return result;
    }

    watch
      ..reset()
      ..start();
    final GrandStaffPainter painter;
    final double contentWidth;
    final double totalHeight;
    try {
      painter = layout(score);
      contentWidth = painter.contentWidth;
      totalHeight = painter.totalHeight;
    } catch (error, stack) {
      result['status'] = 'layout_error';
      result['error'] = _describe(error, stack);
      return result;
    }
    result['layoutMs'] = watch.elapsedMicroseconds / 1000.0;
    final t = painter.layoutTimings;
    result['layoutStagesMs'] = {
      'measuring': t.measuringMs,
      'breaking': t.breakingMs,
      'fitting': t.fittingMs,
      'finishing': t.finishingMs,
      'hidingEmptyStaves': t.hidingEmptyStavesMs,
      'verticalSpacing': t.verticalSpacingMs,
    };
    result['systems'] = painter.systemCount;
    if (painter.systemCount > 0) {
      final last = painter.systemRanges.last;
      result['lastSystemMeasures'] = last.end - last.start + 1;
    }
    result['pages'] = pageCount(painter);
    result['musicHeightSp'] = musicHeight(painter);
    // Part (staff group) and staff within it of every score-wide staff.
    final staffParts = <List<int>>[];
    for (var g = 0; g < score.staffGroups.length; g++) {
      for (var s = 0; s < score.staffGroups[g].staves.length; s++) {
        staffParts.add([g, s]);
      }
    }
    result['staffParts'] = staffParts;
    result['geometry'] = {
      'staffSpace': staffSpace,
      'pixelsPerSpace': pixelsPerSpace,
      'width': contentWidth / staffSpace,
      'height': totalHeight / staffSpace,
      'topInset': painter.contentTopInset / staffSpace,
      'systemBlock': painter.systemBlockHeight / staffSpace,
      'staffGap': painter.staffGap / staffSpace,
      'staves': score.allStaves.length,
      // The brace gutter every system is shifted right by (public through
      // `staffOrigin`); display-list coordinates already include it.
      'bracePad': painter.staffOrigin(0, 0).dx / staffSpace,
    };

    // One recording of the whole score: spacing always, shapes for `exact`.
    watch
      ..reset()
      ..start();
    try {
      final size = Size(contentWidth, totalHeight);
      final list = DisplayListCanvas.record(
        size,
        (canvas) => painter.paint(canvas, size),
        fonts: fonts,
        // Names glyphs a painter drew without one (the brace), as the SVG
        // exporter does; the category of a glyph comes from its name.
        glyphNameOf: metadata.glyphNameForCodepoint,
      );
      final export = ExactExport(
        list,
        fonts,
        metadata,
        staffSpace,
        painter.systemRanges,
      )..build();
      result['recordMs'] = watch.elapsedMicroseconds / 1000.0;
      result['spacing'] = export.spacing;
      result['staffRects'] = export.staves;
      result['recordWarnings'] = list.warnings.length;
      if (exact && itemsDir != null) {
        final name = '$itemsDir/$id.json';
        await File(name).writeAsString(
          jsonEncode({
            'staffSpace': staffSpace,
            'outlines': {
              for (final e in export.outlines.entries)
                if (e.value != null) e.key: e.value,
            },
            'owners': export.owners,
            'items': export.items,
            'staves': export.staves,
          }),
        );
        result['items'] = name;
        result['itemCount'] = export.items.length;
        result['unshaped'] = export.unshaped;
      }
    } catch (error, stack) {
      result['status'] = 'paint_error';
      result['error'] = _describe(error, stack);
      return result;
    }

    if (raster && masksDir != null) {
      final pixelRatio = pixelsPerSpace / staffSpace;
      final layers = <String, String>{};
      watch
        ..reset()
        ..start();
      try {
        for (final layer in kLayers) {
          layers[layer] = await paintLayer(
            painter: layout(score, layer: layer),
            width: contentWidth,
            height: totalHeight,
            pixelRatio: pixelRatio,
            maxBand: (config['maxBandPx'] as num?)?.toInt() ?? 4096,
            prefix: '$masksDir/${id}__$layer',
          );
        }
      } catch (error, stack) {
        result['status'] = 'paint_error';
        result['error'] = _describe(error, stack);
        return result;
      }
      result['paintMs'] = watch.elapsedMicroseconds / 1000.0;
      result['layers'] = layers;
    }
    result['status'] = 'ok';
    return result;
  }

  /// Paints each crop of [entry] to PNG: the score's ink in black on white,
  /// the first colliding item outlined in red, the second in blue.
  Future<Map<String, Object?>> cropsOne(Map<String, Object?> entry) async {
    final id = entry['id']! as String;
    final score = parse(entry['path']! as String, []);
    final painter = layout(score);
    final size = Size(painter.contentWidth, painter.totalHeight);
    final ratio =
        (config['cropPixelsPerSpace'] as num? ?? 8).toDouble() / staffSpace;
    var written = 0;
    for (final raw in entry['crops']! as List<Object?>) {
      final crop = raw! as Map<String, Object?>;
      final r = [
        for (final v in crop['rect']! as List<Object?>)
          (v! as num).toDouble() * staffSpace,
      ];
      final rect = Rect.fromLTRB(r[0], r[1], r[2], r[3]);
      final pw = (rect.width * ratio).ceil(), ph = (rect.height * ratio).ceil();
      if (pw <= 0 || ph <= 0) continue;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)
        ..drawRect(
          Rect.fromLTWH(0, 0, pw.toDouble(), ph.toDouble()),
          Paint()..color = const Color(0xFFFFFFFF),
        )
        ..scale(ratio)
        ..translate(-rect.left, -rect.top)
        ..clipRect(rect)
        // `paint` leaves its own translation on the canvas.
        ..save();
      painter.paint(canvas, size);
      canvas.restore();
      const colors = [Color(0xFFE0262B), Color(0xFF1F5FD6)];
      final marks = crop['marks']! as List<Object?>;
      for (var i = 0; i < marks.length && i < 2; i++) {
        final m = [
          for (final v in marks[i]! as List<Object?>)
            (v! as num).toDouble() * staffSpace,
        ];
        final box = Rect.fromLTRB(m[0], m[1], m[2], m[3]).inflate(1.5);
        canvas
          ..drawRect(box, Paint()..color = colors[i].withValues(alpha: 0.16))
          ..drawRect(
            box,
            Paint()
              ..color = colors[i]
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2 / ratio,
          );
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(pw, ph);
      picture.dispose();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await File(
        crop['out']! as String,
      ).writeAsBytes(png!.buffer.asUint8List());
      written++;
    }
    return {'event': 'done', 'id': id, 'status': 'ok', 'crops': written};
  }
}

String _describe(Object error, StackTrace stack) {
  final frames = stack
      .toString()
      .split('\n')
      .where((line) => line.contains('flutter_notemus'))
      .take(4)
      .join(' | ');
  final text = '${error.runtimeType}: $error';
  return '${text.length > 400 ? text.substring(0, 400) : text} @ $frames';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'engraving bench (flutter_notemus side)',
    () async {
      final config =
          jsonDecode(await File(_configPath).readAsString())
              as Map<String, Object?>;
      final fonts = await _loadFonts(config['textFont']! as String);
      final bench = _Bench(config, SmuflMetadata(), fonts);
      final crops = config['mode'] == 'crops';
      final out = File(
        config['out']! as String,
      ).openSync(mode: FileMode.append);
      void emit(Map<String, Object?> line) {
        out
          ..writeStringSync('${jsonEncode(line)}\n')
          ..flushSync();
      }

      for (final raw in config['files']! as List<Object?>) {
        final entry = raw! as Map<String, Object?>;
        emit({'event': 'start', 'id': entry['id']});
        Map<String, Object?> result;
        try {
          result = crops
              ? await bench.cropsOne(entry)
              : await bench.benchOne(entry);
        } catch (error, stack) {
          result = {
            'event': 'done',
            'id': entry['id'],
            'status': 'harness_error',
            'error': _describe(error, stack),
          };
        }
        emit(result);
      }
      out.closeSync();
    },
    skip: _configPath.isEmpty
        ? 'Run through tool/engraving_bench/bench/run.py'
        : false,
    timeout: Timeout.none,
  );
}
