// lib/core/chord.dart

import 'musical_element.dart';
import 'note.dart';
import 'duration.dart';
import 'ornament.dart';
import 'dynamic.dart';
import '../src/music_model/bounding_box_support.dart';

/// Representa a chord (conjunto de notes tocadas simultaneamente)
class Chord extends MusicalElement with BoundingBoxSupport {
  final List<Note> notes;
  final Duration duration;
  final List<ArticulationType> articulations;
  final TieType? tie;
  final SlurType? slur;
  final BeamType? beam;
  final List<Ornament> ornaments;
  final Dynamic? dynamic;

  /// Number of the voice for notação polifônica (1 = soprano, 2 = contralto, etc.)
  /// null = voice única (default)
  final int? voice;

  Chord({
    required this.notes,
    required this.duration,
    this.articulations = const [],
    this.tie,
    this.slur,
    this.beam,
    this.ornaments = const [],
    this.dynamic,
    this.voice,
  });

  /// Whether this is a grace chord: every note in it is a grace note.
  ///
  /// A grace chord, like a grace note, takes no time of its own: it is
  /// stolen from a neighbouring note ([Measure.musicalValueOf] counts it as
  /// zero, and MIDI plays it before the beat). It used to count its full
  /// written value, so a bar opening with a two-note eighth grace chord in
  /// 2/4 measured 0.625 whole notes, and every note after it in the bar was
  /// laid out and played an eighth late.
  bool get isGraceChord =>
      notes.isNotEmpty && notes.every((note) => note.isGraceNote);

  Note get highestNote {
    return notes.reduce(
      (a, b) => a.pitch.midiNumber > b.pitch.midiNumber ? a : b,
    );
  }

  Note get lowestNote {
    return notes.reduce(
      (a, b) => a.pitch.midiNumber < b.pitch.midiNumber ? a : b,
    );
  }
}
