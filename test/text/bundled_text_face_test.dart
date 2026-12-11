// The text face the package ships (Edwin, SIL OFL 1.1, issue #28): declared in
// pubspec.yaml, named by the text chain, and what every string resolves to
// on a host with none of the faces named before it.
//
// `flutter test` does not load package fonts, so this file registers the
// bundled family by hand under the name a Flutter app gets from its asset
// manifest, and nothing else: no `Academico`, no `Century Schoolbook`, no
// host `Edwin`. It does not import the golden harness, which registers a host
// face under those names.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_notemus/flutter_notemus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notemus_core/notemus_core.dart' as core;

const _faces = {
  'Edwin-Roman.otf': (FontWeight.w400, FontStyle.normal),
  'Edwin-Italic.otf': (FontWeight.w400, FontStyle.italic),
  'Edwin-Bold.otf': (FontWeight.w700, FontStyle.normal),
  'Edwin-BdIta.otf': (FontWeight.w700, FontStyle.italic),
};

/// Strings the painters draw: tempo and expression marks, titles, credits,
/// lyrics with accents, measure numbers, rehearsal letters.
const _samples = [
  'Allegro ma non troppo',
  'rit. e dim.',
  'cresc. poco a poco',
  'Sonatina in C major, Op. 36 No. 1',
  'Muzio Clementi (1752–1832)',
  'Kyrie eléison — ação, Grüß Gott, ñ, ç, œ',
  '© 2026 · 1 2 3 4 5 6 7 8 9 0 · A B C',
];

Future<void> _register(String family, Iterable<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(
      Future.value(
        ByteData.sublistView(File('assets/text/$f').readAsBytesSync()),
      ),
    );
  }
  await loader.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // What a Flutter app registers from the package's font manifest.
    await _register(kBundledTextFontFamily, _faces.keys);
    // The same files under a name only this test uses, to compare against.
    await _register('EdwinDirect', _faces.keys);
  });

  tearDown(MusicTextFont.reset);

  test('pubspec.yaml declares the four Edwin faces, and they ship', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('- family: Edwin'));
    for (final f in _faces.keys) {
      expect(pubspec, contains('asset: assets/text/$f'));
      final bytes = File('assets/text/$f').readAsBytesSync();
      // An OpenType font with CFF outlines.
      expect(String.fromCharCodes(bytes.sublist(0, 4)), 'OTTO');
    }
    expect(
      File('assets/text/OFL.txt').readAsStringSync(),
      contains('SIL OPEN FONT LICENSE'),
    );
    expect(
      File('THIRD_PARTY_LICENSES.md').readAsStringSync(),
      contains('Edwin'),
    );
  });

  test('the text chain starts with the bundled face', () {
    expect(kBundledTextFontFamily, 'packages/flutter_notemus/Edwin');
    expect(kMusicTextFontFallback.first, kBundledTextFontFamily);
    expect(kMusicTextFontFallback.last, 'serif');
    final plain = const TextStyle(fontSize: 12).withMusicTextFallback();
    expect(plain.fontFamily, kBundledTextFontFamily);
  });

  test('every character of the samples is in every Edwin face', () {
    for (final f in _faces.keys) {
      final font = core.SfntFont.parse(
        File('assets/text/$f').readAsBytesSync(),
      );
      for (final s in _samples) {
        for (final r in s.runes) {
          expect(
            font.glyphIdFor(r),
            isNot(0),
            reason: '$f lacks U+${r.toRadixString(16)} of "$s"',
          );
        }
      }
    }
  });

  double width(String text, TextStyle style) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final w = tp.width;
    tp.dispose();
    return w;
  }

  test('with no host face, the chain draws every string in Edwin', () {
    for (final face in _faces.values) {
      for (final s in _samples) {
        final base = TextStyle(
          fontSize: 17,
          fontWeight: face.$1,
          fontStyle: face.$2,
        );
        final viaChain = width(s, base.withMusicTextFallback());
        final direct = width(s, base.copyWith(fontFamily: 'EdwinDirect'));
        // The test binary's default face draws every character one em wide;
        // Edwin is proportional.
        final fallback = width(s, base.copyWith(fontFamily: 'NoSuchFace'));
        expect(viaChain, direct, reason: '"$s" $face');
        expect(viaChain, isNot(fallback), reason: '"$s" $face');
      }
    }
  });

  test(
    'the bundled face beats a host Academico; MusicTextFont.use beats both',
    () async {
      final host = const [
        '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
        '/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf',
        r'C:\Windows\Fonts\arial.ttf',
        '/Library/Fonts/Arial.ttf',
        '/System/Library/Fonts/Supplemental/Arial.ttf',
      ].map(File.new).where((f) => f.existsSync()).firstOrNull;
      if (host == null) {
        markTestSkipped('no host face to inject');
        return;
      }
      // The host face also stands in for a host 'Academico': the bundled face
      // still wins over it.
      for (final family in const ['InjectedFace', 'Academico']) {
        final loader = FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(host.readAsBytesSync())));
        await loader.load();
      }
      const base = TextStyle(fontSize: 17);
      final bundled = width('Allegro', base.withMusicTextFallback());
      expect(
        bundled,
        width('Allegro', base.copyWith(fontFamily: 'EdwinDirect')),
      );
      MusicTextFont.use('InjectedFace');
      final injected = width('Allegro', base.withMusicTextFallback());
      expect(injected, isNot(bundled));
      expect(
        injected,
        width('Allegro', base.copyWith(fontFamily: 'InjectedFace')),
      );
    },
  );
}
