// notemus_core's engines read font metrics through GlyphMetrics. In a Flutter
// app the answers come from SmuflMetadata (asset bundle) through
// SmuflMetadataGlyphMetrics; without Flutter they come from
// SmuflJsonGlyphMetrics, which parses the same two JSON files itself.
//
// For layout to be the same either way, the two must agree on every question
// the engines can ask. This asks all of them, for every glyph Bravura
// describes anywhere in its metadata (including the 517 with a bounding box
// but no glyphnames.json entry, which both must report as box-less), with
// exact equality.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_notemus/flutter_notemus.dart';
import 'package:flutter_notemus/src/smufl/smufl_glyph_metrics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GlyphMetrics flutter;
  late GlyphMetrics pure;
  late Map<String, dynamic> raw;

  setUpAll(() async {
    final metadata = SmuflMetadata();
    await metadata.load();
    flutter = metadata.glyphMetrics;

    final metadataJson = File(
      'assets/smufl/bravura_metadata.json',
    ).readAsStringSync();
    pure = SmuflJsonGlyphMetrics.fromJson(
      metadataJson,
      File('assets/smufl/glyphnames.json').readAsStringSync(),
    );
    raw = (await _decode(metadataJson));
  });

  test('every glyph: presence, box, width and height agree', () {
    final names = <String>{
      ...(raw['glyphBBoxes'] as Map).keys.cast<String>(),
      ...(raw['glyphsWithAnchors'] as Map).keys.cast<String>(),
      ...(raw['glyphAdvanceWidths'] as Map).keys.cast<String>(),
      'noteheadBlack',
      'notAGlyphAtAll',
    };
    var boxes = 0;
    for (final name in names) {
      expect(pure.hasGlyph(name), flutter.hasGlyph(name), reason: name);
      expect(pure.glyphBox(name), flutter.glyphBox(name), reason: name);
      expect(pure.glyphWidth(name), flutter.glyphWidth(name), reason: name);
      expect(
        pure.glyphAdvanceWidth(name),
        flutter.glyphAdvanceWidth(name),
        reason: name,
      );
      expect(pure.glyphHeight(name), flutter.glyphHeight(name), reason: name);
      if (flutter.glyphBox(name) != null) boxes++;
    }
    // A floor, so an empty metadata file cannot pass vacuously.
    expect(names.length, greaterThan(3000));
    expect(boxes, greaterThan(2800));
  });

  test('every anchor of every glyph agrees', () {
    final anchored = (raw['glyphsWithAnchors'] as Map).cast<String, dynamic>();
    final anchorNames = <String>{
      for (final anchors in anchored.values)
        ...(anchors as Map).keys.cast<String>(),
      'noSuchAnchor',
    };
    var found = 0;
    for (final glyph in [...anchored.keys, 'notAGlyphAtAll']) {
      for (final anchor in anchorNames) {
        final expected = flutter.glyphAnchor(glyph, anchor);
        expect(
          pure.glyphAnchor(glyph, anchor),
          expected,
          reason: '$glyph.$anchor',
        );
        if (expected != null) found++;
      }
    }
    expect(found, greaterThan(1000));
  });

  test('every engraving default agrees', () {
    final keys = (raw['engravingDefaults'] as Map).keys.cast<String>();
    for (final key in [...keys, 'noSuchKey']) {
      expect(
        pure.engravingDefaultValue(key),
        flutter.engravingDefaultValue(key),
        reason: key,
      );
    }
  });
}

Future<Map<String, dynamic>> _decode(String source) async =>
    (const JsonDecoder().convert(source) as Map).cast<String, dynamic>();
