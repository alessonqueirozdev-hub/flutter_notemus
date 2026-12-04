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
// * parse / layout outcome and timings;
// * what the importer READ (per-measure pitch/duration tokens), so the Python
//   side can diff it against Verovio's reading;
// * per-system horizontal positions of every rhythmic event (spacing metric);
// * one PNG mask per ink category ("layer"), painted with a theme in which
//   only that category is opaque, so collisions can be measured on ink.
//
// Only the public API (`package:flutter_notemus/flutter_notemus.dart`) is
// used. The one exception is `GrandStaffPainter.alignedSystem`, which is
// public but annotated `@visibleForTesting`; there is no other public route to
// the positions of a multi-staff layout. See README.md, "Follow-ups".
//
// A line `{"event":"start","id":...}` is written and flushed before each file,
// so the driver can tell which file hung when it kills a run that exceeds the
// per-file timeout.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_test/flutter_test.dart';

const String _configPath = String.fromEnvironment('BENCH_CONFIG');

/// Family the benchmark registers the shared text face under. The Python
/// rasterizer draws Verovio's text with the same file.
const String _textFamily = 'BenchSerif';

const Color _ink = Color(0xFF000000);
// Hidden layers are transparent WHITE, not transparent black: some renderers
// derive a colour from a theme colour with `withValues(alpha: ...)` (the
// melisma line does it from `noteheadColor`), which turns a transparent black
// into visible black ink. A derived white is light and is not counted as ink.
const Color _none = Color(0x00FFFFFF);

/// Ink categories. Each one is painted on its own transparent layer by giving
/// every theme colour except its own [_none]. Staff lines, measure numbers,
/// tuplets, octave lines, breath marks and similar are never painted: they
/// are not part of the collision rule.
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
];

TextStyle _text(Color color) =>
    TextStyle(color: color, fontFamily: _textFamily);

/// Theme in which only [layer] is opaque. `null` gives the plain black theme
/// used for the timed layout pass. Only colours change between layers, so the
/// layout is identical in every pass.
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
    chordTextStyle: _text(c('text')),
    rehearsalTextStyle: _text(c('text')),
    repeatTextStyle: _text(c('text')),
    octaveTextStyle: _text(layer == null ? _ink : _none),
    metronomeTextStyle: _text(c('text')),
    measureNumberTextStyle: _text(layer == null ? _ink : _none),
    textFontFamily: _textFamily,
  );
}

Future<void> _loadFonts(String textFontPath) async {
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

/// Horizontal position of every rhythmic event, per system, in staff spaces
/// from the left edge of the painted score. Rows are
/// `[system, staff, measureIndex, onsetInQuarters, x, kind]` where kind is
/// 0 note, 1 chord, 2 rest.
List<List<num>> spacingRows(GrandStaffPainter painter, double staffSpace) {
  final rows = <List<num>>[];
  for (var s = 0; s < painter.systemCount; s++) {
    // ignore: invalid_use_of_visible_for_testing_member
    final staves = painter.alignedSystem(s);
    for (var staffIndex = 0; staffIndex < staves.length; staffIndex++) {
      for (final positioned in staves[staffIndex]) {
        final element = positioned.element;
        final int kind;
        if (element is Note && !element.isGraceNote) {
          kind = 0;
        } else if (element is Chord) {
          kind = 1;
        } else if (element is Rest) {
          kind = 2;
        } else {
          continue;
        }
        rows.add([
          s,
          staffIndex,
          positioned.measureIndex,
          // Onsets are in whole notes; quarters read better and match
          // Verovio's `qstamp`.
          double.parse((positioned.onset * 4).toStringAsFixed(6)),
          double.parse(
            (positioned.position.dx / staffSpace).toStringAsFixed(4),
          ),
          kind,
        ]);
      }
    }
  }
  return rows;
}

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

Future<Map<String, Object?>> benchOne(
  Map<String, Object?> entry,
  Map<String, Object?> config,
  SmuflMetadata metadata,
) async {
  final id = entry['id']! as String;
  final staffSpace = (config['staffSpace']! as num).toDouble();
  final width = (config['pageWidthSp']! as num).toDouble() * staffSpace;
  final pixelsPerSpace = (config['pixelsPerSpace']! as num).toDouble();
  final masksDir = config['masksDir'] as String?;
  final result = <String, Object?>{'event': 'done', 'id': id};

  final bytes = await File(entry['path']! as String).readAsBytes();
  final warnings = <String>[];
  final watch = Stopwatch()..start();
  final Score score;
  try {
    score = MusicXMLParser.scoreFromBytes(bytes, warnings: warnings);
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
    painter = GrandStaffPainter(
      groups: score.staffGroups,
      staffSpace: staffSpace,
      metadata: metadata,
      theme: themeFor(null),
      availableWidth: width,
    );
    contentWidth = painter.contentWidth;
    totalHeight = painter.totalHeight;
  } catch (error, stack) {
    result['status'] = 'layout_error';
    result['error'] = _describe(error, stack);
    return result;
  }
  result['layoutMs'] = watch.elapsedMicroseconds / 1000.0;
  result['systems'] = painter.systemCount;
  result['geometry'] = {
    'staffSpace': staffSpace,
    'pixelsPerSpace': pixelsPerSpace,
    'width': contentWidth / staffSpace,
    'height': totalHeight / staffSpace,
    'topInset': painter.contentTopInset / staffSpace,
    'systemBlock': painter.systemBlockHeight / staffSpace,
    'staffGap': painter.staffGap / staffSpace,
    'staves': score.allStaves.length,
    // `_bracePad` in GrandStaffPainter: the paint pass shifts every system
    // right by this much, and `alignedSystem` positions do not include it.
    'bracePad': 2.2,
  };
  try {
    result['spacing'] = spacingRows(painter, staffSpace);
  } catch (error, stack) {
    result['status'] = 'layout_error';
    result['error'] = _describe(error, stack);
    return result;
  }

  if (masksDir != null) {
    final pixelRatio = pixelsPerSpace / staffSpace;
    final layers = <String, String>{};
    watch
      ..reset()
      ..start();
    try {
      for (final layer in kLayers) {
        final layerPainter = GrandStaffPainter(
          groups: score.staffGroups,
          staffSpace: staffSpace,
          metadata: metadata,
          theme: themeFor(layer),
          availableWidth: width,
        );
        layers[layer] = await paintLayer(
          painter: layerPainter,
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
      await _loadFonts(config['textFont']! as String);
      final metadata = SmuflMetadata();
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
          result = await benchOne(entry, config, metadata);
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
