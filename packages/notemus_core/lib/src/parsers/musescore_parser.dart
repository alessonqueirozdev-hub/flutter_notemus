// lib/src/parsers/musescore_parser.dart
// MuseScore import: `.mscx` (XML) and `.mscz` (ZIP) from MuseScore 2, 3 and 4.

import 'package:xml/xml.dart';

import '../../core/core.dart';
import 'import_guard.dart';
import 'musicxml_container.dart';
import 'notation_format.dart';
import 'notation_parser.dart';
import 'parser_support.dart';

/// Reads MuseScore files into the Notemus model.
///
/// MuseScore 3 (`<museScore version="3.01">`, `"3.02"`) and 4 (`"4.xx"`) are
/// read in full; MuseScore 2 (`"2.06"`) on a best-effort basis; MuseScore 1
/// is refused with a [FormatException]. A `.mscz` is the ZIP container
/// MuseScore saves by default: its `META-INF/container.xml` names the
/// `.mscx` inside, which is read the same way (through `readZipEntry`, under
/// the same zip-bomb limits as `.mxl`).
///
/// ```dart
/// final score = MuseScoreParser.scoreFromBytes(File('song.mscz').readAsBytesSync());
/// ```
///
/// Like every importer of the core, the entry points either return a result
/// or throw a [FormatException] (an [ImportLimitException] beyond
/// [ImportLimits]). Pass `warnings` to collect what could not be imported.
///
/// ## What is read
///
/// Title, subtitle, composer, lyricist, arranger and copyright (from the
/// `metaTag`s and the title frame); parts, staves, instrument names,
/// transposition, brackets and tablature tuning; bars with pickups, irregular
/// lengths, repeats, voltas, jumps, markers and line/page breaks; up to four
/// voices per staff; chords, rests, grace notes, tuplets (nested too), ties,
/// slurs, beams set by hand, articulations, ornaments, fermatas, arpeggios,
/// single-chord tremolos, cross-staff notes, fret and string on tablature
/// staves; clefs, keys and meters with their changes; dynamics, hairpins,
/// tempo marks, staff, system and expression text, rehearsal marks, chord
/// symbols, octave lines, breath marks and caesuras; lyrics with syllables
/// and verses.
///
/// The model keeps the written pitch: MuseScore stores concert pitch, so a
/// transposing instrument's notes are transposed back (spelled with `tpc2`).
///
/// Not read (the model has nowhere to keep them): pedal lines, two-chord
/// tremolos, fingering, lyric extenders, layout (positions, spacing, styles),
/// sound settings, linked parts.
class MuseScoreParser {
  MuseScoreParser._();

  /// Reads an uncompressed MuseScore document (`.mscx`).
  static Score scoreFromMscx(
    String source, {
    List<String>? warnings,
    ImportLimits limits = ImportLimits.defaults,
  }) => parseMuseScoreScore(source, warnings: warnings, limits: limits);

  /// Reads a compressed MuseScore file (`.mscz`).
  static Score scoreFromMscz(
    List<int> bytes, {
    List<String>? warnings,
    ImportLimits limits = ImportLimits.defaults,
  }) => guardImport(
    'MuseScore bytes',
    () => scoreFromMscx(
      _extract(bytes, limits),
      warnings: warnings,
      limits: limits,
    ),
  );

  /// Reads either form: a ZIP signature selects `.mscz`, anything else is
  /// decoded as `.mscx` text.
  static Score scoreFromBytes(
    List<int> bytes, {
    List<String>? warnings,
    ImportLimits limits = ImportLimits.defaults,
  }) => scoreFromMscx(
    decodeBytes(bytes, limits: limits),
    warnings: warnings,
    limits: limits,
  );

  /// The `.mscx` text of a `.mscz` or `.mscx` file.
  static String decodeBytes(
    List<int> bytes, {
    ImportLimits limits = ImportLimits.defaults,
  }) => guardImport('MuseScore bytes', () {
    checkInputLength(bytes.length, 'MuseScore file', limits);
    if (isCompressedMusicXml(bytes)) return _extract(bytes, limits);
    return decodeMusicXmlBytes(bytes, limits: limits);
  });

  /// Whether [bytes] are a ZIP container (`.mscz`) rather than `.mscx` text.
  static bool isMscz(List<int> bytes) => isCompressedMusicXml(bytes);

  /// One staff of a `.mscx` document, counting every staff of every part
  /// from 0; an empty staff when the score has fewer.
  static Staff parseStaff(
    String source, {
    int staffIndex = 0,
    List<String>? warnings,
  }) => NotationParser.parseStaff(
    source,
    format: NotationFormat.museScore,
    staffIndex: staffIndex,
    warnings: warnings,
  );

  static String _extract(List<int> input, ImportLimits limits) {
    checkInputLength(input.length, 'MuseScore file', limits);
    final container = readZipEntry(
      input,
      'META-INF/container.xml',
      limits: limits,
      format: 'MSCZ',
    );
    if (container == null) {
      throw const FormatException(
        'MSCZ archive has no META-INF/container.xml.',
      );
    }
    final List<String> roots;
    try {
      roots = [
        for (final rootfile in parseXmlForImport(
          decodeMusicXmlBytes(container, limits: limits),
          'MSCZ container.xml',
          limits,
        ).findAllElements('rootfile'))
          ?rootfile.getAttribute('full-path')?.trim(),
      ];
    } on ImportLimitException {
      rethrow;
    } on FormatException catch (error) {
      throw FormatException('Invalid MSCZ container.xml: ${error.message}');
    }
    // MuseScore 3 and 4 list the style sheet, thumbnail and settings too.
    final path = roots
        .where((p) => p.toLowerCase().endsWith('.mscx'))
        .firstOrNull;
    if (path == null) {
      throw const FormatException(
        'MSCZ container.xml names no .mscx rootfile.',
      );
    }
    final score = readZipEntry(input, path, limits: limits, format: 'MSCZ');
    if (score == null) {
      throw FormatException(
        'MSCZ rootfile does not exist in the archive: $path',
      );
    }
    return decodeMusicXmlBytes(score, limits: limits);
  }
}
