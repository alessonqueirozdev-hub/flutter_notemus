// lib/notemus_core.dart
// Public entry point of the pure-Dart core of Notemus.

/// Notemus core: the music model, the importers and exporters, and the MIDI
/// mapping of [flutter_notemus](https://pub.dev/packages/flutter_notemus),
/// with no Flutter dependency.
///
/// It runs anywhere Dart runs: a server, a CLI, `dart test`, a web worker, or
/// a WasmGC module. `package:flutter_notemus` depends on this package and
/// re-exports everything here, so Flutter apps keep importing
/// `package:flutter_notemus/flutter_notemus.dart` and need not import this
/// library as well.
///
/// ```dart
/// import 'package:notemus_core/notemus_core.dart';
///
/// final staff = MusicXMLParser.parseMusicXML(xml);
/// final midi = MidiMapper.fromStaff(staff);
/// final bytes = MidiFileWriter.write(midi);
/// ```
///
/// It also exports the layout engine on pure-Dart types (`LayoutEngine`,
/// `PositionedElement`, `LayoutResult`, `LayoutCursor`, `Offset2D`,
/// `GlyphMetrics`, `TextMeasurer`, ...). `flutter_notemus` hides those and
/// keeps its own Flutter-typed `LayoutEngine` and friends, so a library that
/// imports both packages must prefix one of them.
library;

// The music model.
export 'core/core.dart';

// MIDI mapping, the MIDI file writer and the playback plan. The method-channel
// backend that talks to the native audio plugins stays in flutter_notemus.
export 'src/midi/chant_midi_mapper.dart';
export 'src/midi/midi_file_writer.dart';
export 'src/midi/midi_mapper.dart';
export 'src/midi/midi_models.dart';
export 'src/midi/midi_native_sequence_bridge.dart';
export 'src/midi/native_audio_contract.dart';
export 'src/playback/playback_plan.dart';
// Playing order: repeats, endings, D.C./D.S./Fine/Coda unfolded into a linear
// score (MidiGenerationOptions.followJumps uses it).
export 'src/playback/score_unfolder.dart'
    show PlayedBar, UnfoldedScore, unfoldScore;

// The editing layer: EditSession (commands, undo/redo, selection, note
// input), exact ScoreTime, pitch arithmetic.
export 'src/editing/editing.dart';

// Importers and exporters.
//
// Every importer either returns a result or throws a FormatException (see
// `ImportLimits`, `ImportLimitException` and `NotationImportError`).
export 'src/parsers/abc_exporter.dart' show AbcExporter;
export 'src/parsers/abc_parser.dart';
export 'src/parsers/import_guard.dart'
    show ImportGuard, ImportLimitException, ImportLimits, NotationImportError;
export 'src/parsers/guitarpro/guitar_pro_exporter.dart' show GuitarProExporter;
export 'src/parsers/guitarpro/guitar_pro_parser.dart'
    show GuitarProFormat, GuitarProParser;
export 'src/parsers/json_parser.dart';
export 'src/parsers/kern_exporter.dart' show KernExporter;
export 'src/parsers/kern_parser.dart' show KernParser;
export 'src/parsers/lilypond_exporter.dart' show LilyPondExporter;
export 'src/parsers/lilypond_parser.dart';
export 'src/parsers/mei_exporter.dart' show MeiExporter;
export 'src/parsers/mei_parser.dart';
export 'src/parsers/musescore_exporter.dart' show MuseScoreExporter;
export 'src/parsers/musescore_parser.dart';
export 'src/parsers/musicxml_parser.dart';
export 'src/parsers/notation_converter.dart';
export 'src/parsers/notation_format.dart';
export 'src/parsers/notation_parser.dart';
export 'src/rendering/gregorian/gabc_parser.dart' show GabcParser, GabcResult;

// Gregorian chant clefs, needed to read what the GABC parser returns.
export 'src/rendering/gregorian/chant_clef.dart'
    show ChantClef, ChantClefType, ChantClefChange;

// Spelling and staff positions: pure theory, no drawing.
// `LayoutEngine.accidentalDecisions` returns a Map<Note, AccidentalDisplay>, so
// the enum is part of the public surface.
export 'src/rendering/accidental_resolver.dart'
    show AccidentalDisplay, AccidentalResolver;
export 'src/rendering/jianpu/jianpu_pitch_mapper.dart';
export 'src/rendering/staff_position_calculator.dart';

// SMuFL glyph categories.
export 'src/smufl/glyph_categories.dart';

// Layout, without Flutter. The engine reads font metrics through GlyphMetrics
// (SmuflJsonGlyphMetrics parses a SMuFL font's metadata JSON) and measures
// text through a TextMeasurer, and it places elements in Offset2D.
//
// package:flutter_notemus hides these names and exports its own LayoutEngine,
// PositionedElement, LayoutResult and LayoutCursor, a facade on Flutter's
// Offset and SmuflMetadata. A library importing both packages sees two of
// each: import one of them with a prefix (see README).
export 'src/geometry/geometry.dart' show Offset2D, Rect2D, Size2D;
export 'src/layout/layout_engine.dart'
    show LayoutEngine, PositionedElement, LayoutResult, LayoutCursor;
// How a chord symbol is printed (runs of text and SMuFL csym glyphs).
export 'src/layout/chord_symbol_typesetter.dart';
// Line breaking: an optimal-fit (Knuth–Plass style) system breaker over
// measure widths, used by the score painters and the page model.
export 'src/layout/mark_placement.dart';
export 'src/layout/page_format.dart';
export 'src/layout/page_planner.dart'
    show PagePlan, PagePlanner, PlannedPage, SystemExtent;
export 'src/layout/system_breaker.dart'
    show MeasureSpan, SystemBreaker, SystemBreakerOptions, SystemLine;
// Horizontal spacing: the rhythmic law and its preferences
// (doc/engraving/horizontal-spacing.md).
export 'src/layout/spacing/spacing.dart'
    show SpacingPreferences, SpacingLaw, SpacingModel, IntelligentSpacingEngine;
export 'src/layout/vertical_spacing.dart' show VerticalSpacing, VerticalContour;
export 'src/layout/text_measurer.dart'
    show TextMeasurer, ApproximateTextMeasurer;
export 'src/smufl/glyph_metrics.dart'
    show GlyphMetrics, GlyphBox, SmuflJsonGlyphMetrics;

// Pure-Dart text: lines of text and SMuFL glyphs laid out from the font files
// (cmap, hmtx, GSUB ligatures, GPOS/kern kerning), the way Flutter's engine
// lays them out, and a TextMeasurer on top. Step 1 of the road to pure-Dart
// rendering in ADR-006.
export 'src/text/glyph_measurer.dart' show GlyphMeasure, SfntGlyphMeasurer;
export 'src/text/sfnt_text_measurer.dart'
    show SfntTextMeasurer, kNotemusTextFamilies;
export 'src/text/text_fonts.dart' show TextFontCollection, TextFontFamily;
export 'src/text/text_face.dart'
    show TextFace, TextRun, TextRunLine, TextRunStyle, SfntTextFace;
export 'src/text/text_shaper.dart'
    show
        AdvanceScaling,
        ShapedText,
        ShapedTextGlyph,
        TextLayoutStyle,
        TextShaper;

// Vector output: the display list a painter records (drawing commands with
// glyph identity and an element map), the OpenType reader and subsetter, and
// the pure-Dart SVG and PDF writers that serialize a display list. See
// doc/adr/ADR-006-vector-output-through-a-display-list.md.
export 'src/vector/display_list.dart';
export 'src/vector/notation_canvas.dart'
    show NotationCanvas, DisplayListBuilder;
// Score painters in pure Dart (ADR-006, the painters' move): the music font
// as they draw with it, and the painters moved so far.
export 'src/rendering/painting/music_font_face.dart'
    show MusicFontFace, SfntMusicFontFace;
export 'src/rendering/painting/glyph_painting.dart'
    show
        drawSmuflGlyph,
        drawSmuflGlyphWithBBox,
        drawSmuflGlyphAlignedToAnchor,
        GlyphPlacement,
        PlacedGlyph,
        quantizeGlyphFontSize;
export 'src/rendering/painting/barline_painter.dart' show BarlinePainter;
export 'src/rendering/painting/articulation_painter.dart'
    show ArticulationPainter, GlyphDrawn;
export 'src/rendering/painting/breath_painter.dart' show BreathPainter;
export 'src/rendering/painting/rest_painter.dart' show RestPainter;
export 'src/rendering/painting/ornament_painter.dart' show OrnamentPainter;
export 'src/rendering/painting/chord_painter.dart' show ChordPainter;
export 'src/rendering/painting/note_painter.dart' show NotePainter;
export 'src/rendering/painting/lyric_painter.dart'
    show LyricPainter, LyricPlacement;
export 'src/rendering/smufl_positioning_engine.dart'
    show SMuFLPositioningEngine;
export 'src/rendering/painting/note_primitives_painter.dart'
    show
        StemPainter,
        FlagPainter,
        AugmentationDotPainter,
        LedgerLinePainter,
        AccidentalPainter;
export 'src/rendering/stem_decision.dart' show stemVoiceFor;
export 'src/rendering/painting/tuplet_bracket_painter.dart'
    show TupletBracketPainter, TupletBeamLine;
export 'src/vector/font/font_subsetter.dart' show FontSubset;
export 'src/vector/font/sfnt_font.dart'
    show SfntFont, GlyphOutline, FontFormatException, SyntheticStyle;
export 'src/vector/font/vector_font_set.dart';
export 'src/vector/pdf_writer.dart';
export 'src/vector/svg_writer.dart';
