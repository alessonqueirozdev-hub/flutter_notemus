// lib/src/parsers/abc_parser.dart
// Public entry points for ABC 2.1 import and export.

import '../../core/core.dart';
import 'abc_exporter.dart';
import 'abc_reader.dart';
import 'import_guard.dart';

export 'abc_reader.dart' show AbcTune;

/// Entry points for ABC notation (version 2.1,
/// abcnotation.com/wiki/abc:standard:v2.1).
///
/// An ABC file holds any number of tunes, each starting with an `X:` line.
/// [parseTunes] reads them all; [scoreFromAbc] reads one, picked by its `X:`
/// number (the first by default); [tuneNumbers] lists the numbers without
/// parsing anything.
///
/// Every voice (`V:`) becomes a staff, or several voices share a staff when
/// `%%score`/`%%staves` group them in parentheses; braces and brackets in
/// `%%score` become [StaffGroup]s. Lyrics (`w:`), chord symbols
/// ([HarmonicLabel]), annotations ([MusicText]), decorations, tuplets, grace
/// notes, repeats and endings are read into the model.
///
/// Like every importer of this package, these methods either return or throw
/// a [FormatException] (see [ImportLimits]); [warnings] receives what had to
/// be dropped or guessed.
class AbcParser {
  AbcParser._();

  /// Reads every tune of [source].
  static List<AbcTune> parseTunes(
    String source, {
    List<String>? warnings,
    ImportLimits limits = ImportLimits.defaults,
  }) => guardImport(
    'ABC',
    () => readAbcTunes(source, warnings: warnings, limits: limits),
  );

  /// The `X:` reference numbers of the tunes in [source], in file order
  /// (null for a tune whose `X:` has no number).
  static List<int?> tuneNumbers(String source) => guardImport('ABC', () {
    checkInputLength(source.length, 'ABC');
    return abcTuneNumbers(source);
  });

  /// Reads one tune: the one numbered [referenceNumber], or the first.
  ///
  /// Throws a [FormatException] when no tune has that number.
  static Score scoreFromAbc(
    String source, {
    int? referenceNumber,
    List<String>? warnings,
    ImportLimits limits = ImportLimits.defaults,
  }) => tuneFromAbc(
    source,
    referenceNumber: referenceNumber,
    warnings: warnings,
    limits: limits,
  ).score;

  /// Like [scoreFromAbc], with the tune's reference number.
  static AbcTune tuneFromAbc(
    String source, {
    int? referenceNumber,
    List<String>? warnings,
    ImportLimits limits = ImportLimits.defaults,
  }) => guardImport('ABC', () {
    var picked = false;
    final tunes = readAbcTunes(
      source,
      warnings: warnings,
      limits: limits,
      select: (number) {
        if (picked) return false;
        if (referenceNumber == null || number == referenceNumber) {
          picked = true;
          return true;
        }
        return false;
      },
    );
    if (tunes.isEmpty) {
      throw FormatException(
        referenceNumber == null
            ? 'ABC source holds no tune.'
            : 'ABC source holds no tune X:$referenceNumber.',
      );
    }
    return tunes.first;
  });

  /// Reads one staff (default: the first) of a tune.
  static Staff parseStaff(
    String source, {
    int staffIndex = 0,
    int? referenceNumber,
    List<String>? warnings,
  }) => guardImport('ABC', () {
    final score = scoreFromAbc(
      source,
      referenceNumber: referenceNumber,
      warnings: warnings,
    );
    final staves = score.allStaves;
    if (staffIndex < 0 || staffIndex >= staves.length) {
      throw FormatException(
        'ABC tune has ${staves.length} staves; staff $staffIndex requested.',
      );
    }
    return staves[staffIndex];
  });

  /// Writes [score] as ABC 2.1; see [AbcExporter.scoreToAbc].
  static String scoreToAbc(
    Score score, {
    int referenceNumber = 1,
    List<String>? warnings,
  }) => AbcExporter.scoreToAbc(
    score,
    referenceNumber: referenceNumber,
    warnings: warnings,
  );
}
