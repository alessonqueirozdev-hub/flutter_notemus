// The example pages by class name, for the gallery in main.dart. On the web
// this library is deferred (gallery_loader_web.dart), elsewhere imported
// directly (gallery_loader_io.dart).
import 'package:flutter/widgets.dart';

import '../gallery_pages.dart';

/// The page whose widget class is named [name].
Widget buildExamplePage(String name) => switch (name) {
      'ClefsExample' => const ClefsExample(),
      'KeySignaturesExample' => const KeySignaturesExample(),
      'RhythmicFiguresExample' => const RhythmicFiguresExample(),
      'DotsAndLedgersExample' => const DotsAndLedgersExample(),
      'AccidentalsExample' => const AccidentalsExample(),
      'CautionaryAccidentalsExample' => const CautionaryAccidentalsExample(),
      'ChordsExample' => const ChordsExample(),
      'BeamingShowcase' => const BeamingShowcase(),
      'CompoundMeterExample' => const CompoundMeterExample(),
      'TupletsExample' => const TupletsExample(),
      'ArticulationsExample' => const ArticulationsExample(),
      'OrnamentsExample' => const OrnamentsExample(),
      'GraceNotesExample' => const GraceNotesExample(),
      'SlursTiesExample' => const SlursTiesExample(),
      'DynamicsExample' => const DynamicsExample(),
      'TempoAgogicsExample' => const TempoAgogicsExample(),
      'LyricsTextExample' => const LyricsTextExample(),
      'RepeatsExample' => const RepeatsExample(),
      'PolyphonyExampleWidget' => const PolyphonyExampleWidget(),
      'GrandStaffExample' => const GrandStaffExample(),
      'CrossStaffAlignmentExample' => const CrossStaffAlignmentExample(),
      'OctaveMarksExample' => const OctaveMarksExample(),
      'VoltaBracketsExample' => const VoltaBracketsExample(),
      'CompleteMusicPieceExample' => const CompleteMusicPieceExample(),
      'ProfessionalJsonExample' => const ProfessionalJsonExample(),
      'JianpuExample' => const JianpuExample(),
      'GregorianChantExample' => const GregorianChantExample(),
      'EnsembleScoreExample' => const EnsembleScoreExample(),
      'LongScoreExportExample' => const LongScoreExportExample(),
      'ThemingExample' => const ThemingExample(),
      'ScoreEditorExample' => const ScoreEditorExample(),
      'LiveEditorExample' => const LiveEditorExample(),
      'MusicXmlInteropExample' => const MusicXmlInteropExample(),
      'MeiInteropExample' => const MeiInteropExample(),
      'MidiExportExample' => const MidiExportExample(),
      'TransposingAndTabExample' => const TransposingAndTabExample(),
      'DiagnosticsExample' => const DiagnosticsExample(),
      'SelectionHitTestExample' => const SelectionHitTestExample(),
      'VoicePlaybackExample' => const VoicePlaybackExample(),
      _ => throw ArgumentError.value(name, 'name', 'No such example page'),
    };
