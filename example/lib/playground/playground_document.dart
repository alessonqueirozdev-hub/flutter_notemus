// What the playground has open, and the names it shows for formats. Kept free
// of the importers, which load on demand (formats.dart), so that the first
// screen does not wait for them.
import 'dart:typed_data';

// `hide Duration`: the package exports its rhythmic duration under that
// legacy alias, which would shadow dart:core's.
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;

/// A score, or a chant, opened in the playground.
class PlaygroundDocument {
  PlaygroundDocument({
    required this.name,
    required this.bytes,
    required this.formatName,
    this.format,
    this.score,
    this.gabc,
    this.chantHeaders = const {},
    this.warnings = const [],
    this.tuneTitles = const [],
    this.tuneIndex = 0,
  }) : assert((score == null) != (gabc == null));

  /// The file name it was opened from (or "Pasted text").
  final String name;

  /// The bytes it was read from, kept to re-read another ABC tune or Guitar
  /// Pro view.
  final Uint8List bytes;

  /// The format it was read as; null for a GABC chant, which is not a
  /// [NotationFileFormat] (chant has its own model and widget).
  final NotationFileFormat? format;

  /// What the info panel calls the format.
  final String formatName;

  /// The score, for common Western notation (null for chant).
  Score? score;

  /// The GABC source of a chant.
  final String? gabc;

  /// The `name: value;` header lines of a GABC document.
  final Map<String, String> chantHeaders;

  /// What the importer had to guess, clamp or drop.
  final List<String> warnings;

  /// The titles of the tunes of a multi-tune ABC file (empty otherwise).
  final List<String> tuneTitles;

  /// Which of [tuneTitles] is open.
  final int tuneIndex;

  bool get isChant => gabc != null;

  bool get isGuitarPro => format?.name == 'guitarPro';

  /// The title to show: the score's, the chant's, or the file name.
  String get title {
    final scoreTitle = score?.title?.trim();
    if (scoreTitle != null && scoreTitle.isNotEmpty) return scoreTitle;
    final chantName = chantHeaders['name']?.trim();
    if (chantName != null && chantName.isNotEmpty) return chantName;
    return name;
  }
}

/// A file that could not be opened, said in words a visitor understands.
class PlaygroundOpenException implements Exception {
  const PlaygroundOpenException(this.message, {this.detail});

  /// One sentence for the error banner.
  final String message;

  /// The importer's own message, for the curious.
  final String? detail;

  @override
  String toString() => detail == null ? message : '$message ($detail)';
}

/// Display names of the formats. A format missing here (one added to the
/// enum after this was written) still appears, under its enum name, so the
/// open and export menus never need editing for a new format.
const Map<String, String> _formatLabels = {
  'musicXml': 'MusicXML',
  'mxl': 'Compressed MusicXML',
  'mei': 'MEI',
  'mscx': 'MuseScore',
  'mscz': 'Compressed MuseScore',
  'json': 'Notemus JSON',
  'abc': 'ABC',
  'humdrum': 'Humdrum **kern',
  'midi': 'MIDI',
  'guitarPro': 'Guitar Pro',
  'lilyPond': 'LilyPond',
};

/// The display name of [format].
String formatLabel(NotationFileFormat format) =>
    _formatLabels[format.name] ?? _humanize(format.name);

String _humanize(String name) {
  final spaced = name.replaceAllMapped(
    RegExp('([a-z0-9])([A-Z])'),
    (m) => '${m[1]} ${m[2]}',
  );
  return spaced.isEmpty ? name : spaced[0].toUpperCase() + spaced.substring(1);
}

/// The extension a file of [format] is saved with.
String formatExtension(NotationFileFormat format) => format.extensions.first;

/// Counts the info panel shows.
class ScoreStats {
  ScoreStats._({
    required this.parts,
    required this.staves,
    required this.measures,
    required this.notes,
    required this.rests,
    required this.chords,
    required this.syllables,
    required this.tabStaves,
  });

  factory ScoreStats.of(Score score) {
    var measures = 0;
    var notes = 0;
    var rests = 0;
    var chords = 0;
    var syllables = 0;
    var tab = 0;
    void visit(MusicalElement element) {
      if (element is Note) {
        notes++;
        syllables += element.syllables?.length ?? 0;
      } else if (element is Chord) {
        chords++;
        notes += element.notes.length;
      } else if (element is Rest) {
        rests++;
      } else if (element is Tuplet) {
        element.elements.forEach(visit);
      }
    }

    for (final staff in score.allStaves) {
      if (staff.isTablature) tab++;
      if (staff.measures.length > measures) measures = staff.measures.length;
      for (final measure in staff.measures) {
        measure.elements.forEach(visit);
      }
    }
    return ScoreStats._(
      parts: score.staffGroups.length,
      staves: score.staffCount,
      measures: measures,
      notes: notes,
      rests: rests,
      chords: chords,
      syllables: syllables,
      tabStaves: tab,
    );
  }

  final int parts;
  final int staves;
  final int measures;
  final int notes;
  final int rests;
  final int chords;
  final int syllables;
  final int tabStaves;
}
