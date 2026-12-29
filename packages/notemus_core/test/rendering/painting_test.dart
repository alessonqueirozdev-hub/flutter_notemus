// The core's score painters, drawn in pure Dart from the Bravura file and its
// metadata into a display list.
import 'dart:convert';
import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

const _family = 'packages/flutter_notemus/Bravura';
const _black = 0xFF000000;

void main() {
  late SfntMusicFontFace face;
  const ss = 12.0;

  setUpAll(() {
    final metadata = File(
      '../../assets/smufl/bravura_metadata.json',
    ).readAsStringSync();
    final names = File('../../assets/smufl/glyphnames.json').readAsStringSync();
    face = SfntMusicFontFace(
      fontFamily: _family,
      font: SfntFont.parse(
        File('../../assets/smufl/Bravura.otf').readAsBytesSync(),
      ),
      metrics: SmuflJsonGlyphMetrics.fromJson(metadata, names),
      glyphnames: json.decode(names) as Map<String, dynamic>,
    );
  });

  List<DlGlyph> glyphs(void Function(DisplayListBuilder b) paint) {
    final b = DisplayListBuilder(size: const Size2D(400, 200));
    paint(b);
    return b.finish().commands.whereType<DlGlyph>().toList();
  }

  test('the face maps glyph names to code points and measures the line', () {
    expect(face.codepointOf('noteheadBlack'), 0xE0A4);
    expect(face.codepointOf('noSuchGlyph'), isNull);
    // Bravura's ascent and descent are equal: at height 1.0 the line is one
    // em tall and the baseline is half-way down.
    final m = face.measure(0xE0A4, 32);
    expect(m.height, 32);
    expect(m.alphabeticBaseline, 16);
  });

  test('a barline is one glyph four staff spaces tall from the top line', () {
    final g = glyphs(
      (b) => BarlinePainter(
        face: face,
        staffSpace: ss,
        color: _black,
      ).paint(b, Barline(type: BarlineType.final_), 100, 50),
    ).single;
    expect(g.name, 'barlineFinal');
    expect(g.fontFamily, _family);
    expect(g.fontSize, 48);
    // Top of the glyph's line box two staff spaces above the top line, its
    // baseline half the 48 px line below that.
    expect(g.origin, const Offset2D(100, 50 - 24 + 24));
  });

  test('a repeat on both sides is composed when the font lacks the glyph', () {
    // Bravura's metadata has no `repeatLeftRight`: the end repeat, then the
    // start repeat its advance plus `barlineSeparation` to the right.
    expect(face.metrics.hasGlyph('repeatLeftRight'), isFalse);
    final g = glyphs(
      (b) => BarlinePainter(
        face: face,
        staffSpace: ss,
        color: _black,
      ).paint(b, Barline(type: BarlineType.repeatBoth), 0, 0),
    );
    expect(g.map((e) => e.name), ['repeatRight', 'repeatLeft']);
    final advance = face.metrics.glyphAdvanceWidth('repeatRight')!;
    final separation = face.metrics.engravingDefaultValue('barlineSeparation')!;
    expect(g[1].origin.dx, closeTo((advance + separation) * ss, 1e-9));
  });

  test('a dotted rest draws its glyph and its dots to the right', () {
    final painter = RestPainter(
      face: face,
      staffSpace: ss,
      glyphSize: 4 * ss,
      color: _black,
    );
    late Offset2D placed;
    final g = glyphs(
      (b) => placed = painter.paint(
        b,
        Rest(duration: const Duration(DurationType.quarter, dots: 2)),
        const Offset2D(100, 0),
        staffMiddleY: 60,
      ),
    );
    expect(g.map((e) => e.name), [
      'restQuarter',
      'augmentationDot',
      'augmentationDot',
    ]);
    expect(placed, const Offset2D(100, 60));
    expect(g[2].origin.dx - g[1].origin.dx, closeTo(ss * 0.45, 1e-9));
    expect(g[1].origin.dx, greaterThan(g[0].origin.dx));
  });

  test('articulations stack outward from the notehead, opposite the stem', () {
    final painter = ArticulationPainter(
      face: face,
      staffSpace: ss,
      glyphSize: 4 * ss,
      color: _black,
    );
    final drawn = <String>[];
    final g = glyphs(
      (b) => painter.paint(
        b,
        [ArticulationType.accent, ArticulationType.staccato],
        const Offset2D(100, 100),
        stemUp: true,
        onGlyph: (placed, requested) => drawn.add(requested),
      ),
    );
    // Stem up: below the note, the staccato dot closest.
    expect(g.map((e) => e.name), ['augmentationDot', 'articAccentBelow']);
    expect(drawn, ['augmentationDot', 'articAccentBelow']);
    expect(g[1].origin.dy, greaterThan(g[0].origin.dy));
    expect(g[0].fontSize, quantizeGlyphFontSize(4 * ss * 0.8));
  });

  test('a marcato goes above whatever the stem', () {
    final g = glyphs(
      (b) =>
          ArticulationPainter(
            face: face,
            staffSpace: ss,
            glyphSize: 48,
            color: _black,
          ).paint(
            b,
            [ArticulationType.marcato],
            const Offset2D(0, 100),
            stemUp: false,
          ),
    );
    expect(g.single.name, 'articMarcatoAbove');
  });

  test('a breath mark sits two and a half staff spaces up', () {
    final g = glyphs(
      (b) => BreathPainter(
        face: face,
        staffSpace: ss,
        glyphSize: 48,
        color: _black,
      ).paint(b, Breath(type: BreathType.comma), const Offset2D(10, 100)),
    ).single;
    expect(g.name, 'breathMarkComma');
    expect(g.origin, const Offset2D(10, 100 - 30 + 24));
  });

  test('a missing glyph falls back, or draws nothing', () {
    expect(
      glyphs(
        (b) => drawSmuflGlyphWithBBox(
          b,
          face,
          glyphName: 'noSuchGlyph',
          position: Offset2D.zero,
          color: _black,
          staffSpace: ss,
          defaultSize: 48,
          placement: const GlyphPlacement(fallbackGlyph: 'noteheadBlack'),
        ),
      ).single.name,
      'noteheadBlack',
    );
    expect(
      glyphs(
        (b) => drawSmuflGlyphWithBBox(
          b,
          face,
          glyphName: 'noSuchGlyph',
          position: Offset2D.zero,
          color: _black,
          staffSpace: ss,
          defaultSize: 48,
        ),
      ),
      isEmpty,
    );
  });

  test('font sizes are quantized before layout', () {
    expect(quantizeGlyphFontSize(12.000000000000002), 12);
    final g = glyphs(
      (b) => drawSmuflGlyphWithBBox(
        b,
        face,
        glyphName: 'noteheadBlack',
        position: Offset2D.zero,
        color: _black,
        staffSpace: ss,
        defaultSize: 47.99999999999999,
      ),
    ).single;
    expect(g.fontSize, 48);
  });

  OrnamentPainter ornaments() => OrnamentPainter(
    face: face,
    staffSpace: ss,
    glyphSize: 4 * ss,
    color: _black,
    staffMiddleY: 100,
  );

  Note note(String step, int octave, List<Ornament> ornaments) => Note(
    pitch: Pitch(step: step, octave: octave),
    duration: const Duration(DurationType.quarter),
    ornaments: ornaments,
  );

  test('a trill sits above the staff on its optical centre', () {
    final drawn = <String>[];
    final g = glyphs(
      (b) => ornaments().paintForNote(
        b,
        note('C', 5, [Ornament(type: OrnamentType.trill)]),
        const Offset2D(50, 94),
        1,
        voiceNumber: 1,
        onGlyph: (placed, requested) => drawn.add(requested),
      ),
    ).single;
    expect(g.name, 'ornamentTrill');
    expect(drawn, ['ornamentTrill']);
    // Above the top line (y = 100 - 2 * 12 = 76).
    expect(g.origin.dy, lessThan(76));
    expect(g.fontSize, quantizeGlyphFontSize(48 * 0.85));
  });

  test('a grace note is drawn before the note, with a slur to it', () {
    final b = DisplayListBuilder(size: const Size2D(400, 200));
    ornaments().paintForNote(
      b,
      note('A', 4, [Ornament(type: OrnamentType.acciaccatura)]),
      const Offset2D(200, 106),
      -1,
    );
    final list = b.finish();
    final grace = list.commands.whereType<DlGlyph>().single;
    expect(grace.name, 'graceNoteAcciaccaturaStemUp');
    expect(grace.origin.dx, lessThan(200));
    final slur = list.commands.whereType<DlPathCommand>().single;
    expect(slur.path.segments.first, isA<DlMoveTo>());
    expect(slur.path.segments.last, isA<DlClose>());
    // 31 points forward, 31 back, and the close.
    expect(slur.path.segments, hasLength(63));
  });

  test('an arpeggio is a column of rotated tiles left of the chord', () {
    final b = DisplayListBuilder(size: const Size2D(400, 300));
    final chord = Chord(
      notes: [note('C', 4, const []), note('C', 5, const [])],
      duration: const Duration(DurationType.half),
      ornaments: [Ornament(type: OrnamentType.arpeggio)],
    );
    ornaments().paintForChord(b, chord, const Offset2D(200, 100), 5, -2);
    final tiles = b.finish().commands.whereType<DlGlyph>().toList();
    expect(tiles.length, greaterThan(1));
    for (final t in tiles) {
      expect(t.name, 'wiggleArpeggiatoUp');
      // Rotated a quarter turn, translated left of the chord's edge.
      expect(t.transform.b, closeTo(-1, 1e-12));
      expect(t.transform.e, lessThan(200));
    }
  });

  test('a tuplet bracket is interrupted for its numeral', () {
    final painter = TupletBracketPainter(
      face: face,
      staffSpace: ss,
      glyphSize: 48,
      staffMiddleY: 100,
      color: _black,
    );
    final notes = [
      const Offset2D(100, 94),
      const Offset2D(130, 88),
      const Offset2D(160, 82),
    ];
    final b = DisplayListBuilder(size: const Size2D(400, 200));
    painter
      ..paintBracket(
        b,
        startX: 95,
        endX: 170,
        anchorPositions: notes,
        notePositions: notes,
        numberText: '3',
        beamCount: 0,
      )
      ..paintNumber(
        b,
        startX: 95,
        endX: 170,
        anchorPositions: notes,
        notePositions: notes,
        numberText: '3',
        beamCount: 0,
      );
    final list = b.finish();
    final lines = list.commands.whereType<DlLine>().toList();
    // Two halves and two hooks, at the bracket thickness.
    expect(lines, hasLength(4));
    expect(lines.first.paint.strokeWidth, closeTo(0.16 * ss, 1e-9));
    // Ascending notes, stems down below the middle line... above it here:
    // the line rises with them.
    final line = painter.bracketLine(notes, 95, 170, beamCount: 0);
    expect(line.endY, lessThan(line.startY));
    // A white mask, then the digit on the line.
    final mask = list.commands.whereType<DlPathCommand>().single;
    expect(mask.paint.color, 0xFFFFFFFF);
    final digit = list.commands.whereType<DlGlyph>().single;
    expect(digit.name, 'tuplet3');
    expect(digit.fontSize, quantizeGlyphFontSize(ss * 2.2));
    expect(lines[0].p2.dx, lessThan(digit.origin.dx));
    expect(lines[1].p1.dx, greaterThan(digit.origin.dx));
  });

  test('the numeral mask takes the page colour, not white', () {
    // Issue #127: in dark mode the numeral was bright on a white patch,
    // because the mask behind it was hard-coded white. The painter now
    // takes the page colour; the default stays white (asserted above).
    const page = 0xFF121212;
    final painter = TupletBracketPainter(
      face: face,
      staffSpace: ss,
      glyphSize: 48,
      staffMiddleY: 100,
      color: 0xFFE0E0E0,
      maskColor: page,
    );
    final notes = [
      const Offset2D(100, 94),
      const Offset2D(130, 88),
      const Offset2D(160, 82),
    ];
    final b = DisplayListBuilder(size: const Size2D(400, 200));
    painter.paintNumber(
      b,
      startX: 95,
      endX: 170,
      anchorPositions: notes,
      notePositions: notes,
      numberText: '3',
      beamCount: 0,
    );
    final mask = b.finish().commands.whereType<DlPathCommand>().single;
    expect(mask.paint.color, page);
  });

  test('a ratio draws its colon as two dots', () {
    final painter = TupletBracketPainter(
      face: face,
      staffSpace: ss,
      glyphSize: 48,
      staffMiddleY: 100,
      color: _black,
    );
    final notes = [const Offset2D(100, 90), const Offset2D(200, 90)];
    final b = DisplayListBuilder(size: const Size2D(400, 200));
    painter.paintNumber(
      b,
      startX: 95,
      endX: 205,
      anchorPositions: notes,
      notePositions: notes,
      numberText: '5:4',
      beamCount: 1,
    );
    final list = b.finish();
    expect(list.commands.whereType<DlGlyph>().map((g) => g.name), [
      'tuplet5',
      'tuplet4',
    ]);
    expect(list.commands.whereType<DlOval>(), hasLength(2));
  });

  test('drawRoundRect records a rounded rectangle path', () {
    final b = DisplayListBuilder(size: const Size2D(100, 100))
      ..drawRoundRect(
        Rect2D.fromLTRB(10, 10, 50, 30),
        4,
        4,
        const DlPaint(color: 0xFFFFFFFF),
      );
    final cmd = b.finish().commands.single as DlPathCommand;
    expect(cmd.approximated, isFalse);
    expect(cmd.path.controlBounds, Rect2D.fromLTRB(10, 10, 50, 30));
  });

  group('note primitives', () {
    late SMuFLPositioningEngine engine;
    setUpAll(
      () => engine = SMuFLPositioningEngine(metadataLoader: face.metrics),
    );

    test('a stem starts at the notehead anchor and returns its end', () {
      final b = DisplayListBuilder(size: const Size2D(200, 200));
      final end = StemPainter(
        positioningEngine: engine,
        staffSpace: ss,
        stemThickness: 1.5,
        color: _black,
      ).paint(b, const Offset2D(50, 100), 'noteheadBlack', 0, true, 0);
      final line = b.finish().commands.whereType<DlLine>().single;
      expect(line.p2, end);
      expect(line.p1.dx, end.dx);
      expect(end.dy, lessThan(100));
      expect(line.paint.strokeWidth, 1.5);
    });

    test('an eighth has a flag, a quarter none', () {
      final painter = FlagPainter(
        face: face,
        positioningEngine: engine,
        staffSpace: ss,
        glyphSize: 48,
        color: _black,
      );
      expect(
        glyphs(
          (b) => painter.paint(
            b,
            const Offset2D(60, 60),
            DurationType.eighth,
            true,
          ),
        ).single.name,
        'flag8thUp',
      );
      expect(
        glyphs(
          (b) => painter.paint(
            b,
            const Offset2D(60, 60),
            DurationType.quarter,
            true,
          ),
        ),
        isEmpty,
      );
    });

    test('dots of a note on a line go in the space above', () {
      expect(AugmentationDotPainter.dotStaffPosition(0), 1);
      expect(AugmentationDotPainter.dotStaffPosition(1), 1);
      final g = glyphs(
        (b) =>
            AugmentationDotPainter(
              face: face,
              staffSpace: ss,
              glyphSize: 48,
              staffMiddleY: 100,
              color: _black,
            ).paint(
              b,
              Note(
                pitch: const Pitch(step: 'B', octave: 4),
                duration: const Duration(DurationType.quarter, dots: 2),
              ),
              const Offset2D(50, 100),
              0,
            ),
      );
      expect(g, hasLength(2));
      expect(g[1].origin.dx - g[0].origin.dx, closeTo(ss * 0.6, 1e-9));
    });

    test('ledger lines are centred on the notehead, beyond it', () {
      final b = DisplayListBuilder(size: const Size2D(200, 300));
      LedgerLinePainter(
        face: face,
        staffSpace: ss,
        staffMiddleY: 100,
        color: _black,
      ).paint(b, 50, 9, 'noteheadBlack');
      final lines = b.finish().commands.whereType<DlLine>().toList();
      // Position 9 (D6): ledger lines at 6 and 8.
      expect(lines, hasLength(2));
      final box = face.metrics.glyphBox('noteheadBlack')!;
      final center = 50 + (box.southWest.dx + box.northEast.dx) / 2 * ss;
      for (final l in lines) {
        expect((l.p1.dx + l.p2.dx) / 2, closeTo(center, 1e-9));
        expect(
          l.p2.dx - l.p1.dx,
          greaterThan((box.northEast.dx - box.southWest.dx) * ss),
        );
      }
    });

    test('a cautionary accidental is drawn between parentheses', () {
      final drawn = <String>[];
      glyphs(
        (b) =>
            AccidentalPainter(
              face: face,
              positioningEngine: engine,
              staffSpace: ss,
              glyphSize: 48,
              color: _black,
            ).paint(
              b,
              Note(
                pitch: const Pitch(step: 'F', octave: 5, alter: 1),
                duration: const Duration(DurationType.quarter),
                accidentalParenthesis: AccidentalParenthesis.parentheses,
              ),
              const Offset2D(100, 70),
              5,
              onGlyph: (placed, requested) => drawn.add(requested),
            ),
      );
      expect(drawn, [
        'accidentalParensLeft',
        'accidentalSharp',
        'accidentalParensRight',
      ]);
    });
  });

  group('notes', () {
    late SMuFLPositioningEngine engine;
    late NotePainter notes;
    setUpAll(() {
      engine = SMuFLPositioningEngine(metadataLoader: face.metrics);
      notes = NotePainter(
        face: face,
        staffSpace: ss,
        glyphSize: 4 * ss,
        staffMiddleY: 100,
        noteheadColor: _black,
        ledgerLines: LedgerLinePainter(
          face: face,
          staffSpace: ss,
          staffMiddleY: 100,
          color: _black,
        ),
        accidentals: AccidentalPainter(
          face: face,
          positioningEngine: engine,
          staffSpace: ss,
          glyphSize: 4 * ss,
          color: _black,
        ),
        stems: StemPainter(
          positioningEngine: engine,
          staffSpace: ss,
          stemThickness: 1.5,
          color: _black,
        ),
        flags: FlagPainter(
          face: face,
          positioningEngine: engine,
          staffSpace: ss,
          glyphSize: 4 * ss,
          color: _black,
        ),
        dots: AugmentationDotPainter(
          face: face,
          staffSpace: ss,
          glyphSize: 4 * ss,
          staffMiddleY: 100,
          color: _black,
        ),
        articulations: ArticulationPainter(
          face: face,
          staffSpace: ss,
          glyphSize: 4 * ss,
          color: _black,
        ),
        ornaments: OrnamentPainter(
          face: face,
          staffSpace: ss,
          glyphSize: 4 * ss,
          color: _black,
          staffMiddleY: 100,
        ),
      );
    });

    test('a dotted, sharpened eighth above the staff, in pure Dart', () {
      final b = DisplayListBuilder(size: const Size2D(300, 200));
      var dynamics = 0;
      double? lyricX;
      notes.paint(
        b,
        Note(
          pitch: const Pitch(step: 'C', octave: 6, alter: 1),
          duration: const Duration(DurationType.eighth, dots: 1),
          articulations: const [ArticulationType.staccato],
          syllables: [Syllable(text: 'la', type: SyllableType.single)],
        ),
        const Offset2D(100, 0),
        Clef(clefType: ClefType.treble),
        paintDynamic: () => dynamics++,
        paintLyrics: (x) => lyricX = x,
      );
      final list = b.finish();
      final names = list.commands.whereType<DlGlyph>().map((g) => g.name);
      expect(names, [
        'accidentalSharp',
        'noteheadBlack',
        'flag8thDown',
        'augmentationDot',
        'augmentationDot',
      ]);
      // C6 sits on the second ledger line above: two ledger lines, and the
      // stem.
      expect(list.commands.whereType<DlLine>(), hasLength(3));
      expect(dynamics, 0);
      expect(lyricX, greaterThan(100));
    });

    test('a beamed note draws no stem; a whole note none either', () {
      for (final duration in [DurationType.whole]) {
        final b = DisplayListBuilder(size: const Size2D(300, 200));
        notes.paint(
          b,
          Note(
            pitch: const Pitch(step: 'B', octave: 4),
            duration: Duration(duration),
          ),
          const Offset2D(100, 0),
          Clef(clefType: ClefType.treble),
        );
        expect(b.finish().commands.whereType<DlLine>(), isEmpty);
      }
      final b = DisplayListBuilder(size: const Size2D(300, 200));
      notes.paint(
        b,
        Note(
          pitch: const Pitch(step: 'B', octave: 4),
          duration: const Duration(DurationType.quarter),
        ),
        const Offset2D(100, 0),
        Clef(clefType: ClefType.treble),
        renderOnlyNotehead: true,
      );
      expect(b.finish().commands.whereType<DlLine>(), isEmpty);
    });

    test('the stem follows the voice, then the staff position', () {
      final b4 = Note(
        pitch: const Pitch(step: 'B', octave: 4),
        duration: const Duration(DurationType.quarter),
      );
      expect(notes.stemUpFor(b4, 0, null), isFalse);
      expect(notes.stemUpFor(b4, -2, null), isTrue);
      expect(notes.stemUpFor(b4, 0, 1), isTrue);
      expect(notes.stemUpFor(b4, -2, 2), isFalse);
    });
  });

  group('chords', () {
    late ChordPainter chords;
    setUpAll(() {
      final engine = SMuFLPositioningEngine(metadataLoader: face.metrics);
      chords = ChordPainter(
        face: face,
        positioningEngine: engine,
        staffSpace: ss,
        glyphSize: 4 * ss,
        staffMiddleY: 100,
        noteheadColor: _black,
        accidentalColor: _black,
        stemColor: _black,
        stemThickness: 1.5,
        ledgerLines: LedgerLinePainter(
          face: face,
          staffSpace: ss,
          staffMiddleY: 100,
          color: _black,
        ),
        accidentals: AccidentalPainter(
          face: face,
          positioningEngine: engine,
          staffSpace: ss,
          glyphSize: 4 * ss,
          color: _black,
        ),
        flags: FlagPainter(
          face: face,
          positioningEngine: engine,
          staffSpace: ss,
          glyphSize: 4 * ss,
          color: _black,
        ),
        dots: AugmentationDotPainter(
          face: face,
          staffSpace: ss,
          glyphSize: 4 * ss,
          staffMiddleY: 100,
          color: _black,
        ),
        articulations: ArticulationPainter(
          face: face,
          staffSpace: ss,
          glyphSize: 4 * ss,
          color: _black,
        ),
        ornaments: OrnamentPainter(
          face: face,
          staffSpace: ss,
          glyphSize: 4 * ss,
          color: _black,
          staffMiddleY: 100,
        ),
      );
    });

    Note n(String step, int octave, {double alter = 0}) => Note(
      pitch: Pitch(step: step, octave: octave, alter: alter),
      duration: const Duration(DurationType.eighth, dots: 1),
    );

    test('a dotted eighth chord with a second and a ledger line, in pure '
        'Dart', () {
      final b = DisplayListBuilder(size: const Size2D(300, 200));
      double? dynamicX;
      Note? lyricNote;
      final top = Note(
        pitch: const Pitch(step: 'C', octave: 6, alter: 1),
        duration: const Duration(DurationType.eighth, dots: 1),
        syllables: [Syllable(text: 'la', type: SyllableType.single)],
      );
      chords.paint(
        b,
        Chord(
          notes: [n('F', 4, alter: 1), n('G', 4), top],
          duration: const Duration(DurationType.eighth, dots: 1),
          articulations: const [ArticulationType.accent],
          dynamic: Dynamic(type: DynamicType.forte),
        ),
        const Offset2D(100, 0),
        Clef(clefType: ClefType.treble),
        paintDynamic: (x) => dynamicX = x,
        paintLyrics: (note, x) => lyricNote = note,
      );
      final list = b.finish();
      final glyphs = list.commands.whereType<DlGlyph>().toList();
      int count(String name) => glyphs.where((g) => g.name == name).length;
      expect(count('accidentalSharp'), 2);
      expect(count('noteheadBlack'), 3);
      // One dot per notehead: F4 in its own space, G4 (on a line) in the
      // space above it, C6 in the space above its ledger line.
      expect(count('augmentationDot'), 3);
      expect(
        glyphs.where((g) => (g.name ?? '').startsWith('flag')),
        hasLength(1),
      );
      expect(
        glyphs.where((g) => (g.name ?? '').startsWith('artic')),
        hasLength(1),
      );
      // C6: two ledger lines above the staff; then the one stem.
      expect(list.commands.whereType<DlLine>(), hasLength(3));
      // The second: F4 and G4 sit on either side of the stem.
      final heads = glyphs.where((g) => g.name == 'noteheadBlack').toList();
      expect(heads.map((g) => g.origin.dx).toSet(), hasLength(2));
      // Stem down, so the displaced notehead of the second goes left: the
      // chord's centre is between the two columns of noteheads.
      expect(dynamicX, inInclusiveRange(90, 110));
      expect(lyricNote, same(top));
    });

    test('a beamed caller suppresses the stem and the flag', () {
      final b = DisplayListBuilder(size: const Size2D(300, 200));
      final chord = Chord(
        notes: [n('C', 4), n('E', 4), n('G', 4)],
        duration: const Duration(DurationType.eighth),
      );
      chords.paint(
        b,
        chord,
        const Offset2D(100, 0),
        Clef(clefType: ClefType.treble),
        suppressStem: true,
      );
      final list = b.finish();
      // C4's ledger line only.
      expect(list.commands.whereType<DlLine>(), hasLength(1));
      expect(
        list.commands.whereType<DlGlyph>().where(
          (g) => (g.name ?? '').startsWith('flag'),
        ),
        isEmpty,
      );
      final anchor = chords.stemAnchor(
        chord,
        const Offset2D(100, 0),
        Clef(clefType: ClefType.treble),
        stemUp: false,
      )!;
      // Stem down: it starts on the top notehead (G4) and the beam must
      // clear the bottom one (C4).
      expect(anchor.farY, greaterThan(anchor.nearY));
      expect(anchor.farY, 100 + 6 * ss / 2);
    });
  });
}
