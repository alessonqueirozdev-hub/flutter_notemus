// lib/src/parsers/lilypond_parser.dart
// Public entry points for LilyPond import and export.

import '../../core/core.dart';
import 'import_guard.dart';
import 'lilypond_exporter.dart';
import 'lilypond_reader.dart';

/// Entry points for LilyPond input files (`.ly`, LilyPond 2.24).
///
/// [scoreFromLilyPond] reads the subset of the input language listed in the
/// package README: note entry in absolute, `\relative` and `\fixed` mode
/// with duration carry-over and `q`, chords, ties, slurs, beams, tuplets,
/// grace notes, articulations, ornaments and dynamics, clefs, keys, meters,
/// `\partial`, `\bar`, repeats with alternatives, `\transpose`, variables,
/// contexts (`\new`/`\context` with Staff, Voice, PianoStaff, Lyrics...),
/// `<< >>` and `\\` voices, lyrics and `\header`.
///
/// `\include` is never followed and Scheme (`#(...)`) is never evaluated:
/// both are skipped with a warning. Anything outside the subset becomes a
/// message in [warnings] or a [FormatException]; like every importer of
/// this package, these methods return or throw a [FormatException] (see
/// [ImportLimits]).
class LilyPondParser {
  LilyPondParser._();

  /// Reads the first score of [source].
  static Score scoreFromLilyPond(
    String source, {
    List<String>? warnings,
    ImportLimits limits = ImportLimits.defaults,
  }) => guardImport(
    'LilyPond',
    () => readLilyPond(source, warnings: warnings, limits: limits),
  );

  /// Reads one staff of [source] (the first by default).
  static Staff parseStaff(
    String source, {
    int staffIndex = 0,
    List<String>? warnings,
  }) => guardImport('LilyPond', () {
    final staves = readLilyPond(source, warnings: warnings).allStaves;
    if (staves.isEmpty) {
      throw const FormatException('The LilyPond file holds no staff.');
    }
    if (staffIndex < 0 || staffIndex >= staves.length) {
      throw FormatException(
        'Staff $staffIndex does not exist (the file has ${staves.length}).',
      );
    }
    return staves[staffIndex];
  });

  /// Whether [source] looks like LilyPond input.
  static bool looksLikeLilyPond(String source) =>
      guardImport('LilyPond', () => looksLikeLilyPondSource(source));

  /// Writes [score] as LilyPond; see [LilyPondExporter].
  static String scoreToLilyPond(Score score, {List<String>? warnings}) =>
      LilyPondExporter.scoreToLilyPond(score, warnings: warnings);
}
