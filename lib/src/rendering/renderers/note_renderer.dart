// lib/src/rendering/renderers/note_renderer.dart
// Refactored implementation: uses StaffPositionCalculator and BaseGlyphRenderer.
//
// What this buys us:
//  * one unified StaffPositionCalculator for every position computation;
//  * BaseGlyphRenderer.drawGlyphWithBBox for consistent SMuFL rendering — it
//    also caches TextPainters, so no glyph allocates a painter per frame;
//  * no duplicated staff-position code and no ad-hoc, inconsistent use of
//    centerVertically / centerHorizontally.

import 'package:flutter/widgets.dart';
import '../../../core/core.dart';
import '../../smufl/smufl_metadata_loader.dart';
import '../../theme/music_score_theme.dart';
import '../accidental_resolver.dart';
import '../smufl_positioning_engine.dart';
import '../staff_coordinate_system.dart';
import '../staff_position_calculator.dart';
import 'articulation_renderer.dart';
import 'base_glyph_renderer.dart';
import 'ornament_renderer.dart';
import 'primitives/accidental_renderer.dart';
import 'primitives/dot_renderer.dart';
import 'primitives/flag_renderer.dart';
import 'primitives/ledger_line_renderer.dart';
import 'primitives/stem_renderer.dart';
import 'symbol_and_text_renderer.dart';
import '../text_font.dart';
import '../lyric_layout.dart';
import '../deferred_marks.dart';
import '../stem_decision.dart';
import 'package:notemus_core/notemus_core.dart'
    as core
    show MarkKind, MarkSide, LyricPainter, NotePainter, Offset2D;
import '../flutter_music_font_face.dart';
import '../flutter_notation_canvas.dart';
import '../flutter_text_face.dart';

class NoteRenderer extends BaseGlyphRenderer {
  final MusicScoreTheme theme;
  final ArticulationRenderer articulationRenderer;
  final OrnamentRenderer ornamentRenderer;
  final SMuFLPositioningEngine positioningEngine;

  // Specialized sub-renderers (single-responsibility split).
  late final DotRenderer dotRenderer;
  late final LedgerLineRenderer ledgerLineRenderer;
  late final StemRenderer stemRenderer;
  late final FlagRenderer flagRenderer;
  late final AccidentalRenderer accidentalRenderer;
  late final SymbolAndTextRenderer symbolAndTextRenderer;

  NoteRenderer({
    required StaffCoordinateSystem coordinates,
    required SmuflMetadata metadata,
    required this.theme,
    required double glyphSize,
    required double staffLineThickness,
    required double stemThickness,
    required this.articulationRenderer,
    required this.ornamentRenderer,
    required this.positioningEngine,
  }) : super(
         coordinates: coordinates,
         metadata: metadata,
         glyphSize: glyphSize,
       ) {
    // Initialise the specialized sub-renderers.
    dotRenderer = DotRenderer(
      metadata: metadata,
      theme: theme,
      coordinates: coordinates,
      glyphSize: glyphSize,
    );

    ledgerLineRenderer = LedgerLineRenderer(
      metadata: metadata,
      theme: theme,
      coordinates: coordinates,
      glyphSize: glyphSize,
      staffLineThickness: staffLineThickness,
    );

    stemRenderer = StemRenderer(
      metadata: metadata,
      theme: theme,
      coordinates: coordinates,
      glyphSize: glyphSize,
      stemThickness: stemThickness,
      positioningEngine: positioningEngine,
    );

    flagRenderer = FlagRenderer(
      metadata: metadata,
      theme: theme,
      coordinates: coordinates,
      glyphSize: glyphSize,
      positioningEngine: positioningEngine,
    );

    accidentalRenderer = AccidentalRenderer(
      metadata: metadata,
      theme: theme,
      coordinates: coordinates,
      glyphSize: glyphSize,
      positioningEngine: positioningEngine,
    );

    symbolAndTextRenderer = SymbolAndTextRenderer(
      coordinates: coordinates,
      metadata: metadata,
      theme: theme,
      glyphSize: glyphSize,
    );
  }

  /// Called with every note this renderer draws and the position it was
  /// drawn at. `StaffRenderer` uses it to find the notes a [Tuplet] draws,
  /// which are not elements of the staff's own list, for slurs and ties.
  void Function(Note note, Offset position)? onRendered;

  /// The layout's stem decision for an element (`LayoutEngine.stemDirectionOf`),
  /// set by `StaffRenderer` for the staff it draws. When it answers, it wins
  /// over the voice number; see [stemVoiceFor].
  StemDirection? Function(MusicalElement element)? stemDirectionOf;

  /// The note, assembled by the core from the same parts this renderer's
  /// sub-renderers draw with; [stemDirectionOf] is read at paint time
  /// (`StaffRenderer` sets it after construction).
  late final core.NotePainter _notePainter = core.NotePainter(
    face: FlutterMusicFontFace.of(metadata),
    staffSpace: coordinates.staffSpace,
    glyphSize: glyphSize,
    staffMiddleY: coordinates.staffBaseline.dy,
    noteheadColor: theme.noteheadColor.toARGB32(),
    showLedgerLines: theme.showLedgerLines,
    ledgerLines: ledgerLineRenderer.corePainter,
    accidentals: accidentalRenderer.corePainter,
    stems: stemRenderer.corePainter,
    flags: flagRenderer.corePainter,
    dots: dotRenderer.corePainter,
    articulations: articulationRenderer.corePainter,
    ornaments: ornamentRenderer.corePainter,
    stemDirectionOf: (element) => stemDirectionOf?.call(element),
  );

  /// The core painter of notes.
  core.NotePainter get corePainter => _notePainter;

  /// Draws [note]: the core's [core.NotePainter], with every glyph
  /// registered with the collision detectors as before, and the note's
  /// dynamic and lyrics drawn here, at the same point of the drawing order.
  void render(
    Canvas canvas,
    Note note,
    Offset basePosition,
    Clef currentClef, {
    bool renderOnlyNotehead = false,
    int? voiceNumber,
    AccidentalDisplay accidentalDisplay = AccidentalDisplay.show,
    int extraOctaveShift = 0,
    double? dynamicLengthOverride,
  }) {
    onRendered?.call(note, basePosition);
    _dynamicLengthOverride = dynamicLengthOverride;
    _notePainter.paint(
      notationCanvasOf(canvas),
      note,
      core.Offset2D(basePosition.dx, basePosition.dy),
      currentClef,
      renderOnlyNotehead: renderOnlyNotehead,
      voiceNumber: voiceNumber,
      accidentalDisplay: accidentalDisplay,
      extraOctaveShift: extraOctaveShift,
      paintDynamic: () => _renderDynamic(
        canvas,
        note.dynamicElement!,
        basePosition,
        StaffPositionCalculator.calculate(
          note.pitch,
          currentClef,
          extraOctaveShift: extraOctaveShift,
        ),
      ),
      paintLyrics: (centerX) =>
          _renderSyllables(canvas, note.syllables!, centerX),
      onNoteheadGlyph: (placed, requested) => registerPlacedGlyph(
        placed,
        requested,
        GlyphDrawOptions.noteheadDefault,
      ),
      onTremoloGlyph: (placed, requested) => registerPlacedGlyph(
        placed,
        requested,
        const GlyphDrawOptions(
          centerHorizontally: true,
          centerVertically: true,
        ),
      ),
      onAccidentalGlyph: accidentalRenderer.coreGlyphDrawn,
      onFlagGlyph: flagRenderer.coreGlyphDrawn,
      onArticulationGlyph: articulationRenderer.coreGlyphDrawn,
      onOrnamentGlyph: ornamentRenderer.coreGlyphDrawn,
    );
  }

  /// Renders the dynamic marking attached to the note.
  void _renderDynamic(
    Canvas canvas,
    Dynamic dynamic,
    Offset basePosition,
    int staffPosition,
  ) {
    symbolAndTextRenderer.renderDynamic(
      canvas,
      dynamic,
      basePosition,
      // A hairpin attached to a note spans to the next dynamic or barline just
      // as a standalone one does. It used to get nothing here and fall back to
      // a fixed `staffSpace * 6` stub.
      lengthOverride: _dynamicLengthOverride,
    );
  }

  /// Renders lyric syllables below the staff, centered at [centerX].
  ///
  /// Placement: 1.5 staff spaces below the bottom staff line; each verse gets
  /// its own line (line height = 1.3 * font size).
  ///
  /// Typographic conventions:
  /// - [SyllableType.initial] / [SyllableType.middle]: the connecting hyphen is
  ///   drawn centered BETWEEN syllables by StaffRenderer's post-layout pass,
  ///   not glued to the text here;
  /// - [SyllableType.hyphen]: draws just "-";
  /// - melismas get a horizontal extension line, also drawn post-layout so it
  ///   can reach the actual end of the melisma.
  ///
  /// Public so that
  /// ChordRenderer can render `Note.syllables` for chords (issue #12),
  /// reusing the same typographic rules as single notes.
  void renderSyllables(
    Canvas canvas,
    List<Syllable> syllables,
    double centerX,
  ) {
    _renderSyllables(canvas, syllables, centerX);
  }

  /// Y of the first lyric line, when the caller has measured one.
  ///
  /// `StaffRenderer` sets this per SYSTEM before drawing, because the lyric
  /// line has to clear the lowest note in the system and has to sit at ONE
  /// height across it — syllables that stepped up and down with their notes
  /// would be unreadable as a line of text.
  ///
  /// Null falls back to the fixed offset below, which is what every caller
  /// used to get and is why a note below the staff sat on top of its own
  /// syllable.
  double? lyricFirstLineY;

  /// Musical span for a hairpin attached to the note being drawn, measured by
  /// `StaffRenderer` (which is the only object that can see what comes next).
  double? _dynamicLengthOverride;

  void _renderSyllables(Canvas canvas, List<Syllable> syllables, double noteX) {
    final fontSize = coordinates.staffSpace * 0.85;
    final lineHeight = fontSize * 1.3;
    final firstLineY =
        lyricFirstLineY ??
        LyricLayout.fallbackFirstLineY(
          staffBaselineY: coordinates.staffBaseline.dy,
          staffSpace: coordinates.staffSpace,
        );

    // Collected by the staff when it places marks against its ink: the lyric
    // line is common to the whole system, so it can only be fixed once every
    // note, beam, slur and dynamic of the system is known.
    final marks = DeferredMarks.current;
    final defer = marks != null && marks.collects(canvas);
    for (int verseIndex = 0; verseIndex < syllables.length; verseIndex++) {
      final syllable = syllables[verseIndex];
      final lyricY = firstLineY + verseIndex * lineHeight;
      if (defer) {
        marks.add(
          DeferredMark(
            kind: core.MarkKind.lyric,
            side: core.MarkSide.below,
            scope: (
              kind: 'lyric',
              source: syllable,
              data: {'verse': '${verseIndex + 1}'},
            ),
            painter: (canvas, dy) =>
                _renderSyllable(canvas, syllable, noteX, lyricY + dy, fontSize),
          ),
        );
      } else {
        _renderSyllable(canvas, syllable, noteX, lyricY, fontSize);
      }
    }
  }

  static const core.LyricPainter _lyricPainter = core.LyricPainter(
    FlutterTextFace.instance,
  );

  void _renderSyllable(
    Canvas canvas,
    Syllable syllable,
    double noteX,
    double y,
    double fontSize,
  ) {
    final color = theme.noteheadColor.withValues(alpha: 0.85);

    // Respect theme.lyricTextStyle (font family/weight/etc.) when provided,
    // falling back to size-aware defaults.
    final base = theme.lyricTextStyle ?? const TextStyle();
    final textStyle = base.copyWith(
      fontSize: base.fontSize ?? fontSize,
      color: base.color ?? color,
      fontStyle: syllable.italic
          ? FontStyle.italic
          : (base.fontStyle ?? FontStyle.normal),
      height: 1.0,
    );

    // Laid out by the engine and placed by the core's LyricPainter: centred
    // on the note's x and on the lyric line.
    _lyricPainter.paint(
      notationCanvasOf(canvas),
      core.LyricPainter.displayText(syllable),
      noteX,
      y,
      textRunStyleOf(textStyle.withMusicTextFallback()),
    );

    // Melisma extension lines are drawn by StaffRenderer's post-layout pass
    // (_renderMelismaLines, #13), which has the X of the following notes and can
    // extend the line to the actual end of the melisma instead of a fixed stub.
  }
}
