// A grand staff shapes its ties and slurs on the first paint and keeps them:
// a second paint of the same painter must draw exactly the same thing, without
// recording ink or shaping again.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_notemus/flutter_notemus.dart';

Note _n(String step, int octave, {SlurType? slur, TieType? tie}) => Note(
  pitch: Pitch(step: step, octave: octave),
  duration: const MusicDuration(DurationType.eighth),
  slur: slur,
  tie: tie,
);

Staff _staff(Clef clef, List<Note> notes) => Staff(
  measures: [
    Measure()
      ..elements.addAll([
        clef,
        TimeSignature(numerator: 4, denominator: 4),
        ...notes,
      ]),
    Measure()..elements.addAll([...notes]),
  ],
);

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

  test('a repaint draws the same curves from the cache', () {
    final treble = _staff(Clef(clefType: ClefType.treble), [
      _n('E', 4, slur: SlurType.start),
      _n('A', 5),
      _n('F', 5),
      _n('G', 4, slur: SlurType.end),
      _n('C', 5, tie: TieType.start),
      _n('C', 5, tie: TieType.end),
      _n('B', 4, slur: SlurType.start),
      _n('D', 4, slur: SlurType.end),
    ]);
    final bass = _staff(Clef(clefType: ClefType.bass), [
      _n('C', 3, slur: SlurType.start),
      _n('G', 3),
      _n('E', 3),
      _n('C', 3, slur: SlurType.end),
      _n('G', 2, tie: TieType.start),
      _n('G', 2, tie: TieType.end),
      _n('A', 2, slur: SlurType.start),
      _n('B', 2, slur: SlurType.end),
    ]);
    final painter = GrandStaffPainter(
      groups: [
        StaffGroup(staves: [treble, bass], bracket: BracketType.brace),
      ],
      staffSpace: 10,
      metadata: metadata,
      theme: const MusicScoreTheme(),
      availableWidth: 400,
    );
    final size = Size(500, painter.totalHeight);
    String svg() => SvgWriter().write(
      DisplayListCanvas.record(size, (canvas) => painter.paint(canvas, size)),
    );

    final first = svg();
    final second = svg();
    expect(first.contains('slur'), isTrue);
    expect(first.contains('tie'), isTrue);
    expect(second, first);
  });
}
