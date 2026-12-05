// Every MEI document MeiExporter writes must validate against the official
// MEI 5.1 schema.
//
// The schema is `mei-all.rng` of MEI 5.1, from the music-encoding/schema
// repository, pinned to a commit and checked against its SHA-256. It is
// downloaded on first use into .dart_tool/ (never committed: it is 1.4 MB)
// and validated with xmllint (libxml2). MEI is licensed under the Educational
// Community License 2.0; the schema is used here as a test tool only and is
// not part of the package. `mei-all` rather than `mei-CMN`, because
// DurationType.maxima has only the mensural spelling `dur="maxima"`.
//
// Without xmllint (Windows) or without network, the test is skipped locally.
// On CI (CI=true) a missing tool or a failed download is a failure, so the
// check cannot silently stop running.

import 'dart:io';

import 'package:notemus_core/notemus_core.dart' hide Duration;
import 'package:test/test.dart';

const _commit = '57a31a831a1acac8e9e36228df13ae48fdad03de';
const _url =
    'https://raw.githubusercontent.com/music-encoding/schema/$_commit/5.1/mei-all.rng';
const _sha256 =
    '24f0d6e53eebdaf6e85f91f38fccc479bf91a200e15177d5284070cafd3b29bc';

final _onCi = Platform.environment['CI'] == 'true';

Future<String?> _sha256Of(File file) async {
  final ProcessResult result;
  try {
    result = Platform.isMacOS
        ? await Process.run('shasum', ['-a', '256', file.path])
        : await Process.run('sha256sum', [file.path]);
  } on ProcessException {
    return null;
  }
  if (result.exitCode != 0) return null;
  return (result.stdout as String).split(RegExp(r'\s+')).first;
}

/// The pinned schema, downloading it when it is not cached yet. Returns the
/// reason when it cannot be had.
Future<(File?, String?)> _schema() async {
  final override = Platform.environment['MEI_RNG'];
  if (override != null) return (File(override), null);
  final cached = File('.dart_tool/mei_schema/$_commit/mei-all.rng');
  if (!cached.existsSync()) {
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 30);
      final response = await (await client.getUrl(Uri.parse(_url))).close();
      if (response.statusCode != 200) {
        return (null, 'HTTP ${response.statusCode} for $_url');
      }
      cached.parent.createSync(recursive: true);
      await response.pipe(cached.openWrite());
      client.close();
    } on Object catch (e) {
      return (null, 'download failed: $e');
    }
  }
  final digest = await _sha256Of(cached);
  if (digest != _sha256) {
    cached.deleteSync();
    return (null, 'mei-all.rng checksum is $digest, expected $_sha256');
  }
  return (cached, null);
}

/// The documents to validate: every MEI fixture exported again, a MusicXML
/// file exported to MEI, and a score using every exported element.
Map<String, String> _documents() {
  final documents = <String, String>{};
  for (final file in Directory(
    'test/fixtures/mei',
  ).listSync().whereType<File>()) {
    if (!file.path.endsWith('.mei')) continue;
    documents[file.uri.pathSegments.last] = MeiExporter.scoreToMei(
      MEIParser.scoreFromMei(file.readAsStringSync()),
    );
  }
  const musicXml =
      '../../test/parsers/fixtures/musescore_4_7_4/notemus_reference.musicxml';
  documents['notemus_reference.mei'] = MeiExporter.scoreToMei(
    MusicXMLParser.scoreFromMusicXML(File(musicXml).readAsStringSync()),
  );
  documents['every_element.mei'] = MeiExporter.scoreToMei(_everyElement());
  return documents;
}

Score _everyElement() {
  Note note(String step, {List<Ornament> ornaments = const []}) => Note(
    pitch: Pitch(step: step, octave: 4),
    duration: const MusicDuration(DurationType.quarter),
    ornaments: ornaments,
  );
  final measure = Measure(number: 1)
    ..elements.addAll([
      Clef(clefType: ClefType.c8vb),
      KeySignature(4, mode: KeyMode.dorian),
      TimeSignature(numerator: 4, denominator: 4),
      for (final type in DynamicType.values) Dynamic(type: type),
      Dynamic(type: DynamicType.diminuendo, isHairpin: true),
      for (final type in TextType.values)
        MusicText(text: type.name, type: type),
      TempoMark(beatUnit: DurationType.quarter, bpm: 80, text: 'Lento'),
      MetronomeMark(beatUnit: DurationType.half, bpm: 40),
      for (final type in RepeatType.values) RepeatMark(type: type),
      for (final type in BreathType.values) Breath(type: type),
      Caesura(type: BreathType.longCaesura),
      for (final type in OctaveType.values)
        OctaveMark(type: type, startMeasure: 0, endMeasure: 0),
      FiguredBass(figures: const [FigureElement(numeral: '6')]),
      HarmonicLabel(symbol: 'V7'),
      note(
        'C',
        ornaments: [for (final t in OrnamentType.values) Ornament(type: t)],
      ),
      Note(
        pitch: const Pitch(
          step: 'D',
          octave: 4,
          accidentalType: AccidentalType.komaSharp,
          alter: 0.25,
        ),
        duration: const MusicDuration(DurationType.quarter),
        articulations: ArticulationType.values,
        techniques: [PlayingTechnique(type: TechniqueType.colLegno)],
        dynamicElement: Dynamic(type: DynamicType.sforzando),
        tremoloStrokes: 2,
        isGraceNote: true,
      ),
      Chord(
        notes: [note('E'), note('G')],
        duration: const MusicDuration(DurationType.half),
        ornaments: [Ornament(type: OrnamentType.arpeggio)],
      ),
      // Mensural, neume and tablature-only elements.
      for (final sign in MensurSign.values)
        Mensur(tempus: 3, prolatio: 2, sign: sign),
      ProportMark(num: 3, numbase: 2),
      for (final d in MensuralDuration.values)
        MensuralNote(
          pitchName: 'G',
          octave: 4,
          duration: d,
          plica: PlicaDirection.up,
          alter: -1,
          isColored: true,
        ),
      MensuralRest(duration: MensuralDuration.breve),
      for (final form in LigatureForm.values)
        Ligature(
          form: form,
          notes: [
            MensuralNote(
              pitchName: 'A',
              octave: 4,
              duration: MensuralDuration.breve,
            ),
          ],
        ),
      Neume(
        type: NeumeType.pes,
        syllable: 'Al',
        hyphenAfter: true,
        components: const [
          NeumeComponent(pitchName: 'F', octave: 3),
          NeumeComponent(pitchName: 'G', octave: 3, form: NcForm.virga),
        ],
      ),
      for (final type in NeumeDivisionType.values) NeumeDivision(type: type),
      TabNote(string: 1, fret: 3, isMuted: true),
      TabGrp(
        notes: [TabNote(string: 2, fret: 0, isHarmonic: true)],
        duration: const MusicDuration(DurationType.eighth),
      ),
      TabDurSym(duration: const MusicDuration(DurationType.half), above: false),
      for (final type in BarlineType.values) Barline(type: type),
      Space(duration: const MusicDuration(DurationType.quarter)),
    ]);
  return Score(
    title: 'Every element',
    staffGroups: [
      StaffGroup(
        staves: [
          Staff(measures: [measure]),
        ],
      ),
    ],
  );
}

void main() {
  test(
    'exported MEI validates against the MEI 5.1 schema (mei-all.rng)',
    () async {
      ProcessResult probe;
      try {
        probe = await Process.run('xmllint', ['--version']);
      } on ProcessException {
        if (_onCi) fail('xmllint is not installed on this CI runner');
        markTestSkipped('xmllint is not installed');
        return;
      }
      expect(probe.exitCode, 0);

      final (schema, problem) = await _schema();
      if (schema == null) {
        if (_onCi) fail(problem!);
        markTestSkipped(problem!);
        return;
      }

      final dir = Directory.systemTemp.createTempSync('mei_schema_test');
      try {
        final documents = _documents();
        final paths = <String>[];
        documents.forEach((name, mei) {
          final file = File('${dir.path}/$name')..writeAsStringSync(mei);
          paths.add(file.path);
        });
        final result = await Process.run('xmllint', [
          '--noout',
          '--relaxng',
          schema.path,
          ...paths,
        ]);
        expect(
          result.exitCode,
          0,
          reason: '${result.stderr}'.split('\n').take(40).join('\n'),
        );
        expect(documents.length, greaterThan(20));
      } finally {
        dir.deleteSync(recursive: true);
      }
    },
    testOn: '!windows',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
