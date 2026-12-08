// The fuzz targets: every public import entry point of notemus_core, plus the
// MIDI pipeline run over whatever an importer accepted.
//
// A target takes one input (a String, or bytes for the `.mxl` entry points)
// and returns the size of what it built, so the harness can tell a bounded
// result from an amplification (a few bytes of input turning into millions of
// model objects or MIDI events).

import 'dart:typed_data';

import 'package:notemus_core/notemus_core.dart';
import 'package:notemus_core/src/parsers/simple_json_parser.dart';

/// The kind of input a target reads; mutators and generators are per kind.
enum InputKind {
  musicXml('musicxml'),
  mei('mei'),
  json('json'),
  simpleJson('simple.json'),
  gabc('gabc'),
  mxl('mxl'),
  guitarPro('gp5'),
  gpx('gpx'),
  gp('gp'),
  abc('abc'),
  museScore('mscx'),
  mscz('mscz'),
  kern('krn'),
  lilyPond('ly');

  const InputKind(this.extension);

  /// File extension used for corpus files and regression fixtures.
  final String extension;

  /// Whether inputs of this kind are bytes rather than text.
  bool get isBinary =>
      this == InputKind.mxl ||
      this == InputKind.guitarPro ||
      this == InputKind.gpx ||
      this == InputKind.gp ||
      this == InputKind.mscz;

  /// Whether inputs of this kind are XML text.
  bool get isXml =>
      this == InputKind.musicXml ||
      this == InputKind.mei ||
      this == InputKind.museScore;
}

/// What one run of a target built.
class TargetOutput {
  TargetOutput(this.modelSize, [this.downstream]);

  /// Number of model objects the importer produced (measures + elements).
  final int modelSize;

  /// The MIDI stage over the imported model, run separately so a failure
  /// there is told apart from an import failure. Returns the number of MIDI
  /// events (plus written bytes / 4) it produced.
  final int Function()? downstream;
}

/// One public entry point under test.
class FuzzTarget {
  const FuzzTarget(this.name, this.kind, this.run);

  final String name;
  final InputKind kind;
  final TargetOutput Function(Object input) run;
}

int staffSize(Staff staff) {
  var size = 1;
  for (final measure in staff.measures) {
    size += 1 + measure.allElements.length;
  }
  return size;
}

int scoreSize(Score score) {
  var size = 1;
  for (final staff in score.allStaves) {
    size += staffSize(staff);
  }
  return size;
}

int sequenceSize(MidiSequence sequence) {
  var events = 0;
  for (final track in sequence.tracks) {
    events += track.events.length;
  }
  final bytes = MidiFileWriter.write(sequence);
  return events + bytes.length ~/ 4;
}

TargetOutput _staff(Staff staff) => TargetOutput(
  staffSize(staff),
  () => sequenceSize(MidiMapper.fromStaff(staff)),
);

TargetOutput _score(Score score) => TargetOutput(
  scoreSize(score),
  () => sequenceSize(MidiMapper.fromScore(score)),
);

String _text(Object input) => input as String;
Uint8List _bytes(Object input) => input as Uint8List;

/// Every target. Names are stable: they key regression fixtures and the
/// signatures in reports.
final List<FuzzTarget> allTargets = <FuzzTarget>[
  // MusicXML (text).
  FuzzTarget(
    'musicxml.parseMusicXML',
    InputKind.musicXml,
    (i) => _staff(MusicXMLParser.parseMusicXML(_text(i))),
  ),
  FuzzTarget(
    'musicxml.parseMusicXML[part=2]',
    InputKind.musicXml,
    (i) => _staff(MusicXMLParser.parseMusicXML(_text(i), partIndex: 2)),
  ),
  FuzzTarget(
    'musicxml.scoreFromMusicXML',
    InputKind.musicXml,
    (i) => _score(MusicXMLParser.scoreFromMusicXML(_text(i))),
  ),
  FuzzTarget(
    'musicxml.convertPartwiseToTimewise',
    InputKind.musicXml,
    (i) => TargetOutput(
      MusicXMLParser.convertPartwiseToTimewise(_text(i)).length ~/ 64,
    ),
  ),
  FuzzTarget('musicxml.extractMetadata', InputKind.musicXml, (i) {
    MusicXMLParser.validateMusicXML(_text(i));
    return TargetOutput(MusicXMLParser.extractMetadata(_text(i)).length);
  }),
  FuzzTarget(
    'notation.parseStaff',
    InputKind.musicXml,
    (i) => _staff(NotationParser.parseStaff(_text(i))),
  ),

  // MusicXML (bytes: `.mxl` container or plain text).
  FuzzTarget(
    'mxl.scoreFromBytes',
    InputKind.mxl,
    (i) => _score(MusicXMLParser.scoreFromBytes(_bytes(i))),
  ),
  FuzzTarget(
    'mxl.parseMusicXMLBytes',
    InputKind.mxl,
    (i) => _staff(MusicXMLParser.parseMusicXMLBytes(_bytes(i))),
  ),
  FuzzTarget(
    'mxl.decodeBytes',
    InputKind.mxl,
    (i) => TargetOutput(MusicXMLParser.decodeBytes(_bytes(i)).length ~/ 64),
  ),

  // MEI.
  FuzzTarget(
    'mei.parseMEI',
    InputKind.mei,
    (i) => _staff(MEIParser.parseMEI(_text(i))),
  ),
  FuzzTarget(
    'mei.parseMEI[staff=1]',
    InputKind.mei,
    (i) => _staff(MEIParser.parseMEI(_text(i), staffIndex: 1)),
  ),
  FuzzTarget(
    'mei.scoreFromMei',
    InputKind.mei,
    (i) => _score(MEIParser.scoreFromMei(_text(i))),
  ),
  FuzzTarget(
    'mei.headerFromMei',
    InputKind.mei,
    (i) => TargetOutput(MEIParser.headerFromMei(_text(i)) == null ? 0 : 1),
  ),
  FuzzTarget(
    'notation.parseStaff(mei)',
    InputKind.mei,
    (i) => _staff(NotationParser.parseStaff(_text(i))),
  ),

  // MuseScore (text).
  FuzzTarget(
    'musescore.scoreFromMscx',
    InputKind.museScore,
    (i) => _score(MuseScoreParser.scoreFromMscx(_text(i))),
  ),
  FuzzTarget(
    'notation.parseStaff(mscx)',
    InputKind.museScore,
    (i) => _staff(NotationParser.parseStaff(_text(i))),
  ),
  // Whatever the importer accepts, the exporter writes and the importer
  // reads back.
  FuzzTarget('musescore.export', InputKind.museScore, (i) {
    final score = MuseScoreParser.scoreFromMscx(_text(i));
    final back = MuseScoreParser.scoreFromMscx(
      MuseScoreExporter.scoreToMscx(score),
    );
    return TargetOutput(scoreSize(score) + scoreSize(back));
  }),

  // MuseScore (bytes: `.mscz` container or plain text).
  FuzzTarget(
    'mscz.scoreFromBytes',
    InputKind.mscz,
    (i) => _score(MuseScoreParser.scoreFromBytes(_bytes(i))),
  ),
  FuzzTarget(
    'mscz.decodeBytes',
    InputKind.mscz,
    (i) => TargetOutput(MuseScoreParser.decodeBytes(_bytes(i)).length ~/ 64),
  ),

  // JSON.
  FuzzTarget(
    'json.parseStaff',
    InputKind.json,
    (i) => _staff(JsonMusicParser.parseStaff(_text(i))),
  ),
  FuzzTarget(
    'json.parseStaff[staff=1]',
    InputKind.json,
    (i) => _staff(JsonMusicParser.parseStaff(_text(i), staffIndex: 1)),
  ),
  FuzzTarget(
    'notation.parseStaff(json)',
    InputKind.json,
    (i) => _staff(NotationParser.parseStaff(_text(i))),
  ),

  // Simple JSON.
  FuzzTarget(
    'simplejson.parseSimpleNotes',
    InputKind.simpleJson,
    (i) => _staff(SimpleJsonParser.parseSimpleNotes(_text(i))),
  ),
  FuzzTarget(
    'simplejson.parseSingleElement',
    InputKind.simpleJson,
    (i) => TargetOutput(
      SimpleJsonParser.parseSingleElement(_text(i)) == null ? 0 : 1,
    ),
  ),

  // ABC.
  FuzzTarget(
    'abc.scoreFromAbc',
    InputKind.abc,
    (i) => _score(AbcParser.scoreFromAbc(_text(i))),
  ),
  FuzzTarget('abc.parseTunes', InputKind.abc, (i) {
    final tunes = AbcParser.parseTunes(_text(i));
    var size = 1;
    for (final t in tunes) {
      size += scoreSize(t.score);
    }
    return TargetOutput(size, () {
      var events = 0;
      for (final t in tunes) {
        events += sequenceSize(MidiMapper.fromScore(t.score));
      }
      return events;
    });
  }),
  FuzzTarget('abc.roundTrip', InputKind.abc, (i) {
    // Whatever the importer accepts, the exporter writes and the importer
    // reads back.
    final score = AbcParser.scoreFromAbc(_text(i));
    final again = AbcParser.scoreFromAbc(AbcExporter.scoreToAbc(score));
    return TargetOutput(scoreSize(score) + scoreSize(again));
  }),
  FuzzTarget(
    'notation.parseStaff(abc)',
    InputKind.abc,
    (i) => _staff(NotationParser.parseStaff(_text(i))),
  ),

  // Guitar Pro (bytes: GP3, GP4, GP5).
  FuzzTarget(
    'guitarpro.scoreFromBytes',
    InputKind.guitarPro,
    (i) => _score(GuitarProParser.scoreFromBytes(_bytes(i))),
  ),
  FuzzTarget(
    'guitarpro.scoreFromBytes[notation]',
    InputKind.guitarPro,
    (i) =>
        _score(GuitarProParser.scoreFromBytes(_bytes(i), withNotation: true)),
  ),
  FuzzTarget(
    'guitarpro.parseStaff[track=1]',
    InputKind.guitarPro,
    (i) => _staff(GuitarProParser.parseStaff(_bytes(i), trackIndex: 1)),
  ),
  FuzzTarget(
    'notation.parseStaffBytes(gp)',
    InputKind.guitarPro,
    (i) => _staff(NotationParser.parseStaffBytes(_bytes(i))),
  ),

  // Guitar Pro 6 (.gpx: BCFZ/BCFS container) and 7/8 (.gp: ZIP), GPIF.
  FuzzTarget(
    'guitarpro.gpx.scoreFromBytes',
    InputKind.gpx,
    (i) => _score(GuitarProParser.scoreFromBytes(_bytes(i))),
  ),
  FuzzTarget(
    'guitarpro.gp.scoreFromBytes',
    InputKind.gp,
    (i) => _score(GuitarProParser.scoreFromBytes(_bytes(i))),
  ),
  FuzzTarget(
    'guitarpro.gp.scoreFromBytes[notation]',
    InputKind.gp,
    (i) =>
        _score(GuitarProParser.scoreFromBytes(_bytes(i), withNotation: true)),
  ),
  // The writer over whatever the reader accepted, and the result read back.
  FuzzTarget('guitarpro.gp.reexport', InputKind.gp, (i) {
    final score = GuitarProParser.scoreFromBytes(_bytes(i));
    final back = GuitarProParser.scoreFromBytes(
      GuitarProExporter.scoreToGp(score),
    );
    return _score(back);
  }),
  FuzzTarget('guitarpro.reexport(gp5)', InputKind.guitarPro, (i) {
    final score = GuitarProParser.scoreFromBytes(_bytes(i));
    return _score(
      GuitarProParser.scoreFromBytes(GuitarProExporter.scoreToGp(score)),
    );
  }),
  // Humdrum **kern.
  FuzzTarget(
    'kern.scoreFromKern',
    InputKind.kern,
    (i) => _score(KernParser.scoreFromKern(_text(i))),
  ),
  FuzzTarget(
    'kern.parseKern[staff=1]',
    InputKind.kern,
    (i) => _staff(KernParser.parseKern(_text(i), staffIndex: 1)),
  ),
  FuzzTarget(
    'notation.parseStaff(kern)',
    InputKind.kern,
    (i) => _staff(NotationParser.parseStaff(_text(i))),
  ),
  // Export what was imported and read it back: the exporter must accept
  // every model the importer builds.
  FuzzTarget('kern.roundTrip', InputKind.kern, (i) {
    final score = KernParser.scoreFromKern(_text(i));
    final again = KernParser.scoreFromKern(KernExporter.scoreToKern(score));
    return TargetOutput(scoreSize(score) + scoreSize(again));
  }),
  // LilyPond.
  FuzzTarget(
    'lilypond.scoreFromLilyPond',
    InputKind.lilyPond,
    (i) => _score(LilyPondParser.scoreFromLilyPond(_text(i))),
  ),
  FuzzTarget(
    'notation.parseStaff(ly)',
    InputKind.lilyPond,
    (i) => _staff(NotationParser.parseStaff(_text(i))),
  ),
  FuzzTarget('lilypond.roundTrip', InputKind.lilyPond, (i) {
    final score = LilyPondParser.scoreFromLilyPond(_text(i));
    final again = LilyPondParser.scoreFromLilyPond(
      LilyPondExporter.scoreToLilyPond(score),
    );
    return TargetOutput(scoreSize(score) + scoreSize(again));
  }),

  // GABC.
  FuzzTarget('gabc.parse', InputKind.gabc, (i) {
    final result = GabcParser.parse(_text(i));
    return TargetOutput(
      1 + result.elements.length + result.headers.length,
      () => sequenceSize(
        ChantMidiMapper.fromChant(result.elements, softB: result.clef.flat),
      ),
    );
  }),
];

FuzzTarget targetNamed(String name) =>
    allTargets.firstWhere((target) => target.name == name);

List<FuzzTarget> targetsOf(InputKind kind) => <FuzzTarget>[
  for (final target in allTargets)
    if (target.kind == kind) target,
];
