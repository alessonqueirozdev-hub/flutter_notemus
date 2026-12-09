// lib/core/tempo.dart

import 'musical_element.dart';
import 'duration.dart';

/// Representa a indicação de tempo/tempo
class TempoMark extends MusicalElement {
  final DurationType beatUnit;
  final int? bpm;
  final String? text;
  final bool showMetronome;

  /// False for a tempo that is part of the music but not printed: a MusicXML
  /// `<metronome print-object="no">`, or a bare `<sound tempo>` (a playback
  /// instruction with no notation at all). Playback still reads it; the
  /// renderers never draw it.
  final bool visible;

  TempoMark({
    required this.beatUnit,
    this.bpm,
    this.text,
    this.showMetronome = true,
    this.visible = true,
  });
}

/// Marca de metrônomo
class MetronomeMark extends MusicalElement {
  final DurationType? beatUnit;
  final DurationType? secondBeatUnit;
  final int? bpm;
  final String? text;

  MetronomeMark({this.beatUnit, this.secondBeatUnit, this.bpm, this.text});
}
