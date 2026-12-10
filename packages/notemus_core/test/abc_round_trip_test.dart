// ABC export, read back: ABC -> model -> ABC -> model must give the same model
// for every ABC fixture, the export must be a fixed point after one round, and
// models read from other formats must keep what ABC can say.

import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

import 'support/model_signature.dart';

List<File> _files(String dir, String extension) =>
    Directory(dir)
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith(extension))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));

String _name(File f) => f.uri.pathSegments.last;

Score _reimport(Score score, {List<String>? warnings}) =>
    AbcParser.scoreFromAbc(AbcExporter.scoreToAbc(score, warnings: warnings));

void main() {
  final fixtures = _files('test/fixtures/abc', '.abc');

  group('ABC -> model -> ABC -> model', () {
    test('finds the fixtures', () => expect(fixtures.length, greaterThan(6)));

    for (final file in fixtures) {
      test(_name(file), () {
        final warnings = <String>[];
        final first = AbcParser.scoreFromAbc(
          file.readAsStringSync(),
          warnings: warnings,
        );
        expect(warnings, isEmpty, reason: warnings.join('\n'));
        final exportWarnings = <String>[];
        final second = _reimport(first, warnings: exportWarnings);
        expect(exportWarnings, isEmpty, reason: exportWarnings.join('\n'));
        final diff = SigDiff(first, second);
        expect(diff.isEqual, isTrue, reason: diff.toString());
      });
    }

    test('export is a fixed point after one round', () {
      for (final file in fixtures) {
        final once = AbcExporter.scoreToAbc(
          AbcParser.scoreFromAbc(file.readAsStringSync()),
        );
        final twice = AbcExporter.scoreToAbc(AbcParser.scoreFromAbc(once));
        expect(twice, once, reason: _name(file));
      }
    });
  });

  group('other formats -> ABC -> model', () {
    test('the MEI fixtures keep what ABC can say', () {
      var total = 0;
      var matched = 0;
      final meiFiles = _files('test/fixtures/mei', '.mei');
      expect(meiFiles, isNotEmpty);
      for (final file in meiFiles) {
        final score = MEIParser.scoreFromMei(file.readAsStringSync());
        final back = _reimport(score);
        expect(
          back.allStaves.length,
          score.allStaves.length,
          reason: _name(file),
        );
        // By rank: ABC numbers a staff's voices by position, so a staff whose
        // only layer is n="3" comes back as voice 1. That used to be hidden
        // by an empty voice 1 the MEI importer created for the bar's clef and
        // barlines, which kept the staff multi-voice.
        final diff = SigDiff(score, back, rankedVoices: true);
        total += diff.total;
        matched += diff.matched;
      }
      // What ABC cannot hold is listed in AbcExporter.notExported (ties
      // between different pitches, slur numbers, ...); the rest survives.
      expect(matched / total, greaterThan(0.9));
    });
  });

  group('kitchen sink fixture', () {
    late Score score;
    setUpAll(
      () => score = AbcParser.scoreFromAbc(
        File('test/fixtures/abc/kitchen_sink.abc').readAsStringSync(),
      ),
    );

    List<MusicalElement> flat(int measure) {
      final out = <MusicalElement>[];
      void walk(List<MusicalElement> list) {
        for (final e in list) {
          e is Tuplet ? walk(e.elements) : out.add(e);
        }
      }

      walk(score.allStaves.first.measures[measure].elements);
      return out;
    }

    test('header', () {
      expect(score.title, 'Kitchen Sink');
      expect(score.subtitle, 'Every construct, once');
      expect(score.composer, 'A. Composer\nB. Composer');
      expect(score.copyright, 'CC0');
      expect(score.metadata['abc.X'], 7);
      expect(score.metadata['abc.O'], 'Nowhere');
    });

    test('opening elements', () {
      final e = flat(0);
      expect(e.whereType<KeySignature>().single.count, -3);
      expect(e.whereType<KeySignature>().single.mode, KeyMode.mixolydian);
      expect(e.whereType<TimeSignature>().single.numerator, 4);
      expect(e.whereType<TempoMark>().single.text, 'Moderato');
      expect(e.whereType<Barline>().first.type, BarlineType.repeatForward);
    });

    test('tuplets', () {
      final tuplets = score.allStaves.first.measures[5].elements
          .whereType<Tuplet>()
          .toList();
      expect(tuplets.map((t) => '${t.actualNotes}:${t.normalNotes}'), [
        '3:2',
        '3:2',
        '5:4',
      ]);
      expect(tuplets.map((t) => t.elements.length), [3, 2, 5]);
    });

    test('endings and the last bars', () {
      final measures = score.allStaves.first.measures;
      expect(measures, hasLength(16));
      expect(measures[11].elements.whereType<VoltaBracket>().first.number, 1);
      expect(
        measures[12].elements.whereType<Rest>().single.duration.type,
        DurationType.whole,
      );
      expect(flat(13).whereType<KeySignature>().single.count, -6);
      expect(flat(13).whereType<TimeSignature>().single.numerator, 3);
      expect(
        measures.last.elements.whereType<Clef>().single.clefType,
        ClefType.bass,
      );
    });
  });

  group('API', () {
    test('several scores in one file', () {
      final a = AbcParser.scoreFromAbc('X:1\nT:A\nK:C\nCDEF|\n');
      final b = AbcParser.scoreFromAbc('X:1\nT:B\nK:G\nGABc|\n');
      final file = AbcExporter.scoresToAbc([a, b]);
      expect(AbcParser.tuneNumbers(file), [1, 2]);
      final tunes = AbcParser.parseTunes(file);
      expect(tunes.map((t) => t.title), ['A', 'B']);
      expect(SigDiff(b, tunes[1].score).isEqual, isTrue);
    });

    test('a staff built in code', () {
      final staff = Staff(
        measures: [
          Measure()
            ..add(Clef(clefType: ClefType.bass))
            ..add(KeySignature(-1))
            ..add(TimeSignature(numerator: 3, denominator: 4))
            ..add(
              Note(
                pitch: const Pitch(step: 'B', octave: 2, alter: -1),
                duration: const MusicDuration(DurationType.half, dots: 1),
              ),
            ),
        ],
      )..measures.first.number = 1;
      final abc = AbcExporter.staffToAbc(staff);
      expect(abc, contains('clef=bass'));
      expect(abc, contains('B,,6'));
      final back = AbcParser.parseStaff(abc);
      expect(
        SigDiff(Score.singleStaff(staff), Score.singleStaff(back)).isEqual,
        isTrue,
      );
    });

    test('every warning names a staff and a bar', () {
      final staff = Staff(
        measures: [
          Measure()
            ..add(TimeSignature(numerator: 4, denominator: 4))
            ..add(FiguredBass(figures: const []))
            ..add(
              Note(
                pitch: const Pitch(step: 'C', octave: 4),
                duration: const MusicDuration(DurationType.whole),
              ),
            ),
        ],
      );
      final warnings = <String>[];
      AbcExporter.staffToAbc(staff, warnings: warnings);
      expect(warnings.single, startsWith('Staff 1, measure 1: '));
    });
  });
}
