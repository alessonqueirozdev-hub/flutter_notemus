import 'dart:convert';
import 'dart:io';

import 'package:notemus_cli/src/formats.dart';
import 'package:notemus_core/notemus_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('convert matrix: every readable format to every writable one', () {
    // One input per format the core both reads and writes, made from the same
    // MusicXML fixture by the core's own writer. A format added to
    // NotationFileFormat joins the matrix with no change here.
    late Directory dir;
    final inputs = <NotationFileFormat, String>{};

    setUpAll(() {
      dir = Directory.systemTemp.createTempSync('notemus_cli_matrix_');
      final score = NotationConverter.read(
        File(fixture('repeats.musicxml')).readAsBytesSync(),
        NotationFileFormat.musicXml,
      );
      for (final format in NotationFileFormat.values) {
        if (!format.canRead || !format.canWrite) continue;
        final path = p.join(dir.path, 'input.${format.extensions.first}');
        File(path).writeAsBytesSync(NotationConverter.write(score, format));
        inputs[format] = path;
      }
    });
    tearDownAll(() => dir.deleteSync(recursive: true));

    for (final from in NotationFileFormat.values.where((f) => f.canRead)) {
      for (final to in NotationFileFormat.values.where((f) => f.canWrite)) {
        test('${from.name} -> ${to.name}', () async {
          final input = inputs[from];
          if (input == null) {
            markTestSkipped('${from.name} cannot be written, so no input');
            return;
          }
          final output = p.join(
            dir.path,
            'out_${from.name}.${to.extensions.first}',
          );
          final r = await notemus(['convert', '-q', input, output]);
          expect(r.exitCode, 0, reason: '$r');
          expect(File(output).lengthSync(), greaterThan(0));
          expect(r.stderr, isNot(contains('internal error')));
        });
      }
    }
  });

  test('stdin to stdout with --from and --to', () async {
    final bytes = File(fixture('tunes.abc')).readAsBytesSync();
    final r = await notemus([
      'convert',
      '-',
      '-',
      '--from',
      'abc',
      '--to',
      'musicxml',
    ], stdin: bytes);
    expect(r.exitCode, 0, reason: '$r');
    expect(r.stdout, contains('<score-partwise'));
    expect(r.stdout, contains('First Tune'));
    expect(r.stderr, isEmpty);
  });

  test('binary output to stdout is written byte for byte', () async {
    final r = await notemus([
      'convert',
      fixture('repeats.musicxml'),
      '-',
      '--to',
      'mid',
    ]);
    expect(r.exitCode, 0, reason: '$r');
    expect(ascii.decode(r.console.stdoutBytes.sublist(0, 4)), 'MThd');
  });

  test('stdout without --to is a usage error', () async {
    final r = await notemus(['convert', fixture('tunes.abc'), '-']);
    expect(r.exitCode, 64);
    expect(r.stderr, contains('--to'));
  });

  test(
    'an unknown output extension is a usage error listing formats',
    () async {
      final dir = tempDir();
      final r = await notemus([
        'convert',
        fixture('tunes.abc'),
        p.join(dir.path, 'x.what'),
      ]);
      expect(r.exitCode, 64);
      expect(r.stderr, contains('musicXml'));
    },
  );

  test('MIDI cannot be read', () async {
    final dir = tempDir();
    final mid = p.join(dir.path, 'a.mid');
    expect(
      (await notemus(['convert', '-q', fixture('tunes.abc'), mid])).exitCode,
      0,
    );
    final r = await notemus(['convert', mid, p.join(dir.path, 'b.abc')]);
    expect(r.exitCode, 65);
    expect(r.stderr, contains('midi files can be written but not read'));
  });

  test('--tune and --part pick what is converted', () async {
    final tune = await notemus([
      'convert',
      fixture('tunes.abc'),
      '-',
      '--tune',
      '2',
      '--to',
      'abc',
    ]);
    expect(tune.stdout, contains('T:Second Tune'));
    expect(tune.stdout, isNot(contains('First Tune')));

    final part = await notemus([
      'convert',
      fixture('repeats.musicxml'),
      '-',
      '--track',
      '2',
      '--to',
      'musicxml',
    ]);
    expect(part.exitCode, 0, reason: '$part');
    expect(part.stdout, isNot(contains('Clarinet')));
    expect(part.stdout, contains('Piano'));
  });

  test('exporter warnings go to stderr, and --quiet hides them', () async {
    final dir = tempDir();
    final out = p.join(dir.path, 'tab.gp');
    final loud = await notemus(['convert', fixture('tab.musicxml'), out]);
    expect(loud.exitCode, 0);
    expect(loud.stderr, contains('warning: '));
    expect(loud.stderr, contains('Wrote '));
    final quiet = await notemus([
      'convert',
      '-q',
      fixture('tab.musicxml'),
      out,
    ]);
    expect(quiet.stderr, isEmpty);
  });

  test('a missing output directory exits 73', () async {
    final dir = tempDir();
    final r = await notemus([
      'convert',
      fixture('tunes.abc'),
      p.join(dir.path, 'no', 'such', 'dir', 'x.mei'),
    ]);
    expect(r.exitCode, 73);
  });

  group('format names and sniffing', () {
    test('every enum name and extension resolves', () {
      for (final format in NotationFileFormat.values) {
        expect(formatNamed(format.name), format);
        expect(formatNamed(format.name.toUpperCase()), format);
        for (final extension in format.extensions) {
          expect(formatNamed(extension), format);
          expect(formatNamed('.$extension'), format);
        }
      }
      expect(formatNamed('kern'), NotationFileFormat.humdrum);
      expect(formatNamed('nope'), isNull);
    });

    test('content sniffing recognizes what the core writes', () {
      final score = NotationConverter.read(
        File(fixture('repeats.musicxml')).readAsBytesSync(),
        NotationFileFormat.musicXml,
      );
      // Formats the CLI can read must be recognized from their content. A
      // write-only format needs no detection, beyond MIDI's magic number.
      for (final format in NotationFileFormat.values) {
        if (!format.canWrite || !format.canRead) continue;
        final bytes = NotationConverter.write(score, format);
        expect(sniffFormat(bytes), format, reason: format.name);
      }
      expect(
        sniffFormat(NotationConverter.write(score, NotationFileFormat.midi)),
        NotationFileFormat.midi,
      );
    });
  });
}
