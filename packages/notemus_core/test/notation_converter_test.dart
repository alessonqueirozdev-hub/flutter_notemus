// NotationConverter: one call between every format pair the core supports.

import 'dart:convert';
import 'dart:io';

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

import 'support/model_signature.dart';

void main() {
  final musicXml = File(
    '../../test/parsers/fixtures/musescore_4_7_4/notemus_reference.musicxml',
  ).readAsBytesSync();
  final mxl = File(
    '../../test/parsers/fixtures/musescore_4_7_4/notemus_reference.mxl',
  ).readAsBytesSync();
  final reference = NotationConverter.read(
    musicXml,
    NotationFileFormat.musicXml,
  );

  test('formats are told from file names', () {
    expect(
      NotationFileFormat.fromExtension('a/b/song.MXL'),
      NotationFileFormat.mxl,
    );
    expect(NotationFileFormat.fromExtension('.mei'), NotationFileFormat.mei);
    expect(
      NotationFileFormat.fromExtension('xml'),
      NotationFileFormat.musicXml,
    );
    expect(NotationFileFormat.fromExtension('x.midi'), NotationFileFormat.midi);
    expect(NotationFileFormat.fromExtension('x.pdf'), isNull);
    expect(NotationFileFormat.midi.canRead, isFalse);
  });

  test('.mxl and plain MusicXML read to the same score', () {
    final fromMxl = NotationConverter.read(mxl, NotationFileFormat.mxl);
    expect(SigDiff(reference, fromMxl).isEqual, isTrue);
  });

  for (final output in NotationFileFormat.values.where((f) => f.canWrite)) {
    test('MusicXML -> ${output.name}', () {
      final warnings = <String>[];
      final bytes = NotationConverter.convert(
        musicXml,
        NotationFileFormat.musicXml,
        output,
        warnings: warnings,
      );
      expect(bytes, isNotEmpty);
      switch (output) {
        case NotationFileFormat.midi:
          expect(ascii.decode(bytes.sublist(0, 4)), 'MThd');
        case NotationFileFormat.mxl:
          expect(bytes.sublist(0, 2), [0x50, 0x4B]); // "PK"
          final back = NotationConverter.read(bytes, NotationFileFormat.mxl);
          expect(back.allStaves.length, reference.allStaves.length);
        case NotationFileFormat.mei:
          final back = NotationConverter.read(bytes, NotationFileFormat.mei);
          expect(SigDiff(reference, back).agreement, greaterThan(0.99));
        case NotationFileFormat.mscx:
        case NotationFileFormat.mscz:
          final back = NotationConverter.read(bytes, output);
          expect(
            SigDiff(reference, back, rankedVoices: true).agreement,
            greaterThan(0.9),
          );
        case NotationFileFormat.json:
          final back = NotationConverter.read(bytes, NotationFileFormat.json);
          expect(back.allStaves.length, reference.allStaves.length);
        case NotationFileFormat.abc:
          final back = NotationConverter.read(bytes, NotationFileFormat.abc);
          expect(SigDiff(reference, back).agreement, greaterThan(0.95));
        case NotationFileFormat.guitarPro:
          expect(bytes.sublist(0, 2), [0x50, 0x4B]); // "PK"
          final back = NotationConverter.read(
            bytes,
            NotationFileFormat.guitarPro,
          );
          expect(back.allStaves.length, reference.allStaves.length);
        case NotationFileFormat.humdrum:
          final back = NotationConverter.read(
            bytes,
            NotationFileFormat.humdrum,
          );
          expect(SigDiff(reference, back).agreement, greaterThan(0.99));
        case NotationFileFormat.lilyPond:
          final back = NotationConverter.read(
            bytes,
            NotationFileFormat.lilyPond,
          );
          expect(SigDiff(reference, back).agreement, greaterThan(0.99));
        case NotationFileFormat.musicXml:
          final back = NotationConverter.read(
            bytes,
            NotationFileFormat.musicXml,
          );
          expect(back.allStaves.length, reference.allStaves.length);
      }
    });
  }

  test('MEI -> MusicXML -> MEI keeps the notes', () {
    final mei = NotationConverter.convert(
      musicXml,
      NotationFileFormat.musicXml,
      NotationFileFormat.mei,
    );
    final viaMusicXml = NotationConverter.convert(
      mei,
      NotationFileFormat.mei,
      NotationFileFormat.musicXml,
    );
    final back = NotationConverter.read(
      viaMusicXml,
      NotationFileFormat.musicXml,
    );
    final notes = [
      for (final s in back.allStaves)
        for (final m in s.measures) ...m.allElements.whereType<Note>(),
    ];
    final expected = [
      for (final s in reference.allStaves)
        for (final m in s.measures) ...m.allElements.whereType<Note>(),
    ];
    expect(
      notes.map((n) => n.pitch.midiNumber),
      expected.map((n) => n.pitch.midiNumber),
    );
  });

  test('a UTF-8 byte-order mark before MEI is ignored', () {
    final mei = utf8.encode(MeiExporter.scoreToMei(reference));
    final score = NotationConverter.read([
      0xEF,
      0xBB,
      0xBF,
      ...mei,
    ], NotationFileFormat.mei);
    expect(score.allStaves.length, reference.allStaves.length);
  });

  test('MIDI cannot be read', () {
    expect(
      () => NotationConverter.read([0], NotationFileFormat.midi),
      throwsUnsupportedError,
    );
  });
}
