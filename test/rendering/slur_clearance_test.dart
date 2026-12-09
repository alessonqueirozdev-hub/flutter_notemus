// End-to-end: a slur or tie drawn by the real renderer stays clear of the
// noteheads, stems, beams, accidentals and articulations between its ends.
//
// Each case is rasterised twice with themes that show one category of ink
// only (the slur layer, then the music under it), the way the engraving
// bench measures collisions, and the two rasters must not share a dark pixel.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_notemus/flutter_notemus.dart';

import '../support/ink_probe.dart';

const _ink = Color(0xFF000000);
const _none = Color(0x00FFFFFF);

MusicScoreTheme _layer({required bool curves}) => MusicScoreTheme(
  staffLineColor: _none,
  barlineColor: _none,
  noteheadColor: curves ? _none : _ink,
  stemColor: curves ? _none : _ink,
  beamColor: curves ? _none : _ink,
  accidentalColor: curves ? _none : _ink,
  restColor: curves ? _none : _ink,
  articulationColor: curves ? _none : _ink,
  ornamentColor: curves ? _none : _ink,
  slurColor: curves ? _ink : _none,
  tieColor: curves ? _ink : _none,
  clefColor: _none,
  keySignatureColor: _none,
  timeSignatureColor: _none,
  dynamicColor: _none,
  textColor: _none,
);

Note _n(
  String step,
  int octave, {
  DurationType type = DurationType.eighth,
  SlurType? slur,
  TieType? tie,
  int alter = 0,
  List<ArticulationType> articulations = const [],
  int dots = 0,
}) => Note(
  pitch: Pitch(step: step, octave: octave, alter: alter.toDouble()),
  duration: MusicDuration(type, dots: dots),
  slur: slur,
  tie: tie,
  articulations: articulations,
);

Staff _staff(List<MusicalElement> music) => Staff(
  measures: [
    Measure()
      ..elements.addAll([
        Clef(clefType: ClefType.treble),
        TimeSignature(numerator: 4, denominator: 4),
        ...music,
      ]),
  ],
);

/// Dark pixels shared by the curve layer and the music layer.
Future<int> _overlap(Staff staff, SmuflMetadata metadata) async {
  final curves = await rasterise(
    staff,
    metadata,
    theme: _layer(curves: true),
    pixelRatio: 2,
  );
  final music = await rasterise(
    staff,
    metadata,
    theme: _layer(curves: false),
    pixelRatio: 2,
  );
  expect(curves.width, music.width);
  expect(curves.height, music.height);
  var curveInk = 0;
  var shared = 0;
  for (var y = 0; y < curves.height; y++) {
    for (var x = 0; x < curves.width; x++) {
      if (!curves.dark(x, y)) continue;
      curveInk++;
      if (music.dark(x, y)) shared++;
    }
  }
  expect(curveInk, greaterThan(50), reason: 'the curve was not drawn');
  return shared;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SmuflMetadata metadata;
  setUpAll(() async {
    metadata = SmuflMetadata();
    await metadata.load();
    final bytes = await File('assets/smufl/Bravura.otf').readAsBytes();
    await (FontLoader(
      'packages/flutter_notemus/Bravura',
    )..addFont(Future.value(ByteData.view(bytes.buffer)))).load();
  });

  test('a slur arches over a high note between low ends', () async {
    final staff = _staff([
      _n('E', 4, type: DurationType.quarter, slur: SlurType.start),
      _n('A', 5, type: DurationType.quarter),
      _n('F', 5, type: DurationType.quarter),
      _n('E', 4, type: DurationType.quarter, slur: SlurType.end),
    ]);
    expect(await _overlap(staff, metadata), 0);
  });

  test('a slur over a beamed run clears the beam and stems', () async {
    final staff = _staff([
      _n('B', 4, slur: SlurType.start),
      _n('D', 5),
      _n('G', 5),
      _n('E', 5),
      _n('C', 5),
      _n('A', 4),
      _n('F', 4),
      _n('D', 4, slur: SlurType.end),
    ]);
    expect(await _overlap(staff, metadata), 0);
  });

  test('a slur clears accidentals and staccatos under it', () async {
    final staff = _staff([
      _n('A', 4, type: DurationType.quarter, slur: SlurType.start),
      _n('F', 5, type: DurationType.quarter, alter: 1),
      _n(
        'G',
        5,
        type: DurationType.quarter,
        articulations: const [ArticulationType.staccato],
      ),
      _n('B', 4, type: DurationType.quarter, slur: SlurType.end, alter: -1),
    ]);
    expect(await _overlap(staff, metadata), 0);
  });

  test('a tie from a dotted note clears the dot', () async {
    final staff = _staff([
      _n('G', 4, type: DurationType.half, dots: 1, tie: TieType.start),
      _n('G', 4, type: DurationType.quarter, tie: TieType.end),
    ]);
    expect(await _overlap(staff, metadata), 0);
  });

  test('ties of a chord clear the heads of the chord', () async {
    Chord chord(TieType tie) => Chord(
      notes: [
        _n('C', 4, type: DurationType.half, tie: tie),
        _n('E', 4, type: DurationType.half, tie: tie),
        _n('G', 4, type: DurationType.half, tie: tie),
      ],
      duration: const MusicDuration(DurationType.half),
    );
    final staff = _staff([chord(TieType.start), chord(TieType.end)]);
    expect(await _overlap(staff, metadata), 0);
  });
}
