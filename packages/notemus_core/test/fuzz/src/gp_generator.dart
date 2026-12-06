// Random binary Guitar Pro 3/4/5 files for the fuzzers.
//
// Byte-level mutation of the seed files mostly trips the first bounds check.
// A generated file is structurally valid, so it reaches the deep paths: voice 2,
// ties across bars and voices, grace notes on every string, tuplets left open,
// chord diagrams, lyrics over rests, tempo changes. Values are mostly legal,
// sometimes at the edge (fret 99, a 13-tuplet, a 24-semitone bend), and the
// result is sometimes mutated or truncated afterwards.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:notemus_core/notemus_core.dart';

import '../../guitarpro/support/gp_binary_builder.dart';
import 'mutators.dart' show pick;

Uint8List generateGuitarPro(math.Random r) {
  final major = pick(r, [3, 4, 5, 5]);
  final minor = r.nextInt(3) == 0 ? 0 : 10;
  final measures = 1 + r.nextInt(r.nextInt(8) == 0 ? 40 : 5);
  final trackCount = 1 + r.nextInt(r.nextInt(6) == 0 ? 6 : 2);
  final tracks = [
    for (var t = 0; t < trackCount; t++)
      GpbTrack(
        name: 'T$t',
        tuning: [
          for (var s = 0, n = 1 + r.nextInt(7); s < n; s++)
            r.nextInt(20) == 0 ? r.nextInt(128) : 64 - 5 * s,
        ],
        capo: r.nextInt(8) == 0 ? r.nextInt(25) : 0,
        channel: r.nextInt(10) == 0 ? 10 : 1 + r.nextInt(16),
        percussion: r.nextInt(12) == 0,
      ),
  ];
  final headers = [
    for (var m = 0; m < measures; m++)
      GpbHeader(
        numerator: m == 0 || r.nextInt(6) == 0 ? 1 + r.nextInt(12) : null,
        denominator: m == 0 || r.nextInt(6) == 0
            ? pick(r, [1, 2, 4, 8, 16, 32])
            : null,
        repeatStart: r.nextInt(8) == 0,
        repeatClose: r.nextInt(8) == 0 ? pick(r, [1, 2, 3, 99, 127]) : 0,
        alternate: r.nextInt(10) == 0 ? 1 + r.nextInt(major >= 5 ? 255 : 8) : 0,
        marker: r.nextInt(10) == 0 ? 'M$m' : null,
        key: r.nextInt(8) == 0 ? -7 + r.nextInt(15) : null,
        minor: r.nextBool(),
        doubleBar: r.nextInt(10) == 0,
      ),
  ];
  GpbNote note(int strings) {
    final string = 1 + r.nextInt(strings);
    final effects = r.nextInt(3) == 0;
    return GpbNote(
      string,
      r.nextInt(20) == 0 ? 99 : r.nextInt(25),
      tie: r.nextInt(8) == 0,
      dead: r.nextInt(15) == 0,
      ghost: r.nextInt(15) == 0,
      accent: r.nextInt(15) == 0,
      heavyAccent: major >= 5 && r.nextInt(15) == 0,
      dynamic: r.nextInt(5) == 0 ? 1 + r.nextInt(8) : null,
      bend: effects && r.nextInt(4) == 0
          ? GpbBend(pick(r, [0, 1, 2, 3, 4, 5, 6]), [
              for (var p = 0, n = r.nextInt(6); p < n; p++)
                (r.nextInt(61), pick(r, [0, 25, 50, 100, 300, 1200])),
            ])
          : null,
      hammer: effects && r.nextInt(3) == 0,
      letRing: effects && r.nextInt(5) == 0,
      staccato: major >= 4 && effects && r.nextInt(5) == 0,
      palmMute: major >= 4 && effects && r.nextInt(5) == 0,
      vibrato: major >= 4 && effects && r.nextInt(5) == 0,
      slide: !effects || r.nextInt(3) != 0
          ? 0
          : (major >= 5
                ? 1 << r.nextInt(6)
                : (major == 4 ? pick(r, [-2, -1, 1, 2, 3, 4]) : 1)),
      harmonic: major >= 4 && effects && r.nextInt(5) == 0
          ? (major >= 5 ? 1 + r.nextInt(5) : pick(r, [1, 3, 4, 5, 15, 17, 22]))
          : 0,
      trill: major >= 4 && effects && r.nextInt(6) == 0 ? r.nextInt(25) : null,
      tremolo: major >= 4 && effects && r.nextInt(6) == 0
          ? 1 + r.nextInt(3)
          : 0,
      grace: effects && r.nextInt(5) == 0
          ? GpbGrace(
              fret: r.nextInt(25),
              transition: r.nextInt(4),
              duration: 1 + r.nextInt(3),
              flags: r.nextInt(4),
            )
          : null,
      swap: r.nextInt(10) == 0,
    );
  }

  List<GpbBeat> voice(GpbTrack track) {
    final out = <GpbBeat>[];
    for (var b = 0, n = r.nextInt(r.nextInt(10) == 0 ? 40 : 7); b < n; b++) {
      final rest = r.nextInt(6) == 0;
      final empty = !rest && r.nextInt(12) == 0;
      final notes = <int, GpbNote>{};
      if (!rest && !empty) {
        for (var k = 0, c = 1 + r.nextInt(3); k < c; k++) {
          final n = note(track.tuning.length + (r.nextInt(20) == 0 ? 1 : 0));
          if (n.string <= 7) notes[n.string] = n;
        }
      }
      out.add(
        GpbBeat(
          duration: r.nextInt(20) == 0 ? 4 : -2 + r.nextInt(6),
          dotted: r.nextInt(6) == 0,
          tuplet: r.nextInt(6) == 0
              ? pick(r, [3, 5, 6, 7, 9, 10, 11, 12, 13, 2, 0, 4])
              : null,
          rest: rest,
          empty: empty,
          text: r.nextInt(15) == 0 ? 'txt' : null,
          chord: r.nextInt(15) == 0
              ? GpbChord('C${r.nextInt(9)}', [
                  for (var s = 0; s < 7; s++) r.nextInt(6) - 1,
                ], firstFret: r.nextInt(3))
              : null,
          tempo: r.nextInt(15) == 0 ? pick(r, [1, 60, 120, 999, 2000]) : null,
          tempoName: r.nextBool() ? 'Fast' : '',
          vibrato: r.nextInt(12) == 0,
          slap: r.nextInt(12) == 0 ? 1 + r.nextInt(3) : 0,
          pickStroke: major >= 4 && r.nextInt(12) == 0 ? 1 + r.nextInt(2) : 0,
          notes: notes.values.toList(),
        ),
      );
    }
    return out;
  }

  final song = GpbSong(
    title: r.nextBool() ? 'Song' : '',
    words: 'w',
    music: 'm',
    tempo: pick(r, [120, 60, 1, 400]),
    tempoName: r.nextBool() ? 'Moderate' : '',
    key: -7 + r.nextInt(15),
    lyricsTrack: r.nextInt(4) == 0 ? r.nextInt(trackCount + 2) : 0,
    lyrics: [
      for (var i = 0, n = r.nextInt(3); i < n; i++)
        (r.nextInt(measures + 2), 'la-la li lo-o ${'x ' * r.nextInt(20)}'),
    ],
    headers: headers,
    tracks: tracks,
    bars: [
      for (var m = 0; m < measures; m++)
        [
          for (final t in tracks) [voice(t), if (major >= 5) voice(t)],
        ],
    ],
  );
  return GpBinaryBuilder(major, minor: minor).build(song);
}

/// A random GPIF document: a generated binary song, imported and written by
/// the exporter. Falls back to a tiny document when the generated song is
/// one the importer refuses.
String generateGpif(math.Random r) {
  try {
    final score = GuitarProParser.scoreFromBytes(generateGuitarPro(r));
    return GuitarProExporter.scoreToGpif(score);
  } on FormatException {
    return '<GPIF><Tracks><Track id="0"><Name>t</Name></Track></Tracks>'
        '<MasterBars><MasterBar><Time>4/4</Time><Bars>0</Bars></MasterBar>'
        '</MasterBars><Bars><Bar id="0"><Voices>-1 -1 -1 -1</Voices></Bar>'
        '</Bars></GPIF>';
  }
}
