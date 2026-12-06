// The Guitar Pro view of a score for round-trip tests: the generic signature
// of test/support/model_signature.dart plus what it leaves out and Guitar Pro
// keeps — tab techniques, tuning, capo, repeat counts, chord shapes, the
// grace flag of chord tones and tempo marks' positions.

import 'package:notemus_core/notemus_core.dart';

import '../../support/model_signature.dart';

/// Every item of [score] that a `.gp` file can hold, as comparable strings.
List<String> gpSignature(Score score) {
  final out = <String>[
    ...scoreHeader(score),
    'lyricist=${score.lyricist} copyright=${score.copyright}',
    for (final key in ['artist', 'album', 'tabber', 'instructions'])
      '$key=${score.metadata[key]}',
  ];
  final staves = score.allStaves;
  for (var s = 0; s < staves.length; s++) {
    final staff = staves[s];
    out.add(
      'staff${s + 1} tab=${staff.isTablature} tuning=${staff.tabTuning?.strings} '
      'capo=${staff.capo}',
    );
  }
  for (final item in scoreItems(score)) {
    out.add('${item.key} ${item.token}');
  }
  for (var s = 0; s < staves.length; s++) {
    var m = 0;
    for (final measure in staves[s].measures) {
      m++;
      var i = 0;
      void walk(Iterable<MusicalElement> elements) {
        for (final e in elements) {
          i++;
          if (e is Tuplet) {
            walk(e.elements);
            continue;
          }
          final notes = e is Note ? [e] : (e is Chord ? e.notes : <Note>[]);
          for (final n in notes) {
            final t = n.tabTechniques;
            if (t != null) out.add('${s + 1}/$m/$i s${n.tabString} $t');
            for (final o in n.ornaments) {
              out.add(
                '${s + 1}/$m/$i orn ${o.type.name} '
                '${o.alternatePitch?.midiNumber}',
              );
            }
          }
          if (e is Barline && e.repeatTimes != null) {
            out.add('${s + 1}/$m repeat x${e.repeatTimes}');
          }
          if (e is MusicText && e.chordShape != null) {
            out.add('${s + 1}/$m chord ${e.text} ${e.chordShape!.frets}');
          }
        }
      }

      walk(measure.allElements);
    }
  }
  return out;
}

/// Lines of [a] missing from [b] and lines of [b] missing from [a].
({List<String> missing, List<String> extra}) gpSignatureDiff(Score a, Score b) {
  final left = gpSignature(a);
  final right = gpSignature(b);
  final pool = <String, int>{};
  for (final line in right) {
    pool[line] = (pool[line] ?? 0) + 1;
  }
  final missing = <String>[];
  for (final line in left) {
    final n = pool[line] ?? 0;
    if (n > 0) {
      pool[line] = n - 1;
    } else {
      missing.add(line);
    }
  }
  final extra = [
    for (final e in pool.entries)
      for (var i = 0; i < e.value; i++) e.key,
  ];
  return (missing: missing, extra: extra);
}
