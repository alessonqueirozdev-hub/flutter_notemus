// Grammar-aware generation: random documents with the SHAPE of the format.
//
// Mutating a few seeds mostly exercises the tokenizer and the first checks. A
// generated document is well-formed and schema-shaped, so it reaches the deep
// paths: voices that backup and forward past the barline, ties across voices,
// nested tuplets, divisions that change mid-part, staves that appear late.
// Values are drawn mostly from the legal range, sometimes from just outside
// it, and occasionally from the absurd.

import 'dart:math' as math;

import 'mutators.dart' show pick;

/// A value that is usually legal: [legal] with probability ~85%, [edge] ~10%,
/// [absurd] ~5%.
String _v(
  math.Random r,
  List<Object> legal,
  List<Object> edge,
  List<Object> absurd,
) {
  final roll = r.nextInt(100);
  if (roll < 85 || (edge.isEmpty && absurd.isEmpty)) return '${pick(r, legal)}';
  if (roll < 95 && edge.isNotEmpty) return '${pick(r, edge)}';
  return '${pick(r, absurd.isEmpty ? edge : absurd)}';
}

const _types = <String>[
  'maxima',
  'long',
  'breve',
  'whole',
  'half',
  'quarter',
  'eighth',
  '16th',
  '32nd',
  '64th',
  '128th',
  '256th',
  '512th',
  '1024th',
];

/// A random, schema-shaped MusicXML partwise (sometimes timewise) document.
String generateMusicXml(math.Random r) {
  final parts = 1 + r.nextInt(3);
  final measures = 1 + r.nextInt(8);
  final b = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>\n');
  final timewise = r.nextInt(8) == 0;
  b.write(
    timewise
        ? '<score-timewise version="4.0">'
        : '<score-partwise version="4.0">',
  );
  if (r.nextInt(3) == 0) {
    b.write(
      '<work><work-title>T${r.nextInt(9)}</work-title></work>'
      '<identification><creator type="composer">C</creator></identification>',
    );
  }
  b.write('<part-list>');
  if (parts > 1 && r.nextBool()) {
    b.write(
      '<part-group type="start" number="1"><group-symbol>'
      '${pick(r, ['brace', 'bracket', 'line', 'square', 'none', 'zzz'])}'
      '</group-symbol></part-group>',
    );
  }
  for (var p = 1; p <= parts; p++) {
    b.write('<score-part id="P$p"><part-name>Part $p</part-name></score-part>');
  }
  if (parts > 1 && r.nextBool()) {
    b.write('<part-group type="stop" number="1"/>');
  }
  b.write('</part-list>');

  final partStates = <_XmlPartState>[
    for (var p = 1; p <= parts; p++) _XmlPartState(r),
  ];
  if (timewise) {
    for (var m = 0; m < measures; m++) {
      b.write('<measure number="${m + 1}">');
      for (var p = 0; p < parts; p++) {
        b.write('<part id="P${p + 1}">');
        _musicXmlMeasureContent(b, r, partStates[p], m);
        b.write('</part>');
      }
      b.write('</measure>');
    }
    b.write('</score-timewise>');
  } else {
    for (var p = 0; p < parts; p++) {
      b.write('<part id="P${p + 1}">');
      for (var m = 0; m < measures; m++) {
        final number = _v(r, [m + 1], ['${m + 1}a', 'X1', 0], [-1, '']);
        final implicit = m == 0 && r.nextInt(4) == 0 ? ' implicit="yes"' : '';
        b.write('<measure number="$number"$implicit>');
        _musicXmlMeasureContent(b, r, partStates[p], m);
        b.write('</measure>');
      }
      b.write('</part>');
    }
    b.write('</score-partwise>');
  }
  return b.toString();
}

class _XmlPartState {
  _XmlPartState(math.Random r)
    : divisions =
          int.tryParse(
            _v(r, [1, 2, 4, 8, 12, 24, 480], [3, 7, 10080], [
              0,
              -4,
              1000000000,
            ]),
          ) ??
          1,
      staves = r.nextInt(3) == 0 ? 2 : 1;

  int divisions;
  int staves;
  int tupletNumber = 0;
}

void _musicXmlMeasureContent(
  StringBuffer b,
  math.Random r,
  _XmlPartState s,
  int index,
) {
  if (index == 0 || r.nextInt(4) == 0) {
    b.write('<attributes>');
    if (index == 0 || r.nextInt(3) == 0) {
      if (r.nextInt(6) == 0) {
        s.divisions = int.tryParse(_v(r, [2, 6, 96], [5], [0, -1])) ?? 1;
      }
      b.write('<divisions>${s.divisions}</divisions>');
    }
    if (r.nextBool()) {
      b.write(
        '<key><fifths>${_v(r, [-3, -1, 0, 1, 2, 5], [-7, 7], [-8, 9, 100])}'
        '</fifths>${r.nextBool() ? '<mode>${pick(r, ['major', 'minor', 'dorian', 'none'])}</mode>' : ''}</key>',
      );
    }
    if (r.nextBool()) {
      final symbol = r.nextInt(4) == 0
          ? ' symbol="${pick(r, ['common', 'cut', 'single-number', 'note'])}"'
          : '';
      b.write(
        '<time$symbol><beats>${_v(r, [2, 3, 4, 6, 12], ['3+2', '2+2+3', 1], [0, -3, 1000000, '+'])}</beats>'
        '<beat-type>${_v(r, [2, 4, 8, 16], [1, 32, 3], [0, -4, 1024])}</beat-type></time>',
      );
    }
    if (s.staves > 1 || r.nextInt(8) == 0) {
      b.write('<staves>${_v(r, [s.staves], [3], [0, -1, 100000])}</staves>');
    }
    if (r.nextBool()) {
      final number = s.staves > 1
          ? ' number="${1 + r.nextInt(s.staves + 1)}"'
          : '';
      b.write(
        '<clef$number><sign>${pick(r, ['G', 'G', 'F', 'C', 'percussion', 'TAB', 'none', 'jianpu', 'Q'])}</sign>'
        '<line>${_v(r, [1, 2, 3, 4, 5], [0, 6], [-1, 99])}</line>'
        '${r.nextInt(5) == 0 ? '<clef-octave-change>${_v(r, [-1, 1], [-2, 2], [99])}</clef-octave-change>' : ''}</clef>',
      );
    }
    if (r.nextInt(6) == 0) {
      b.write(
        '<transpose><diatonic>${_v(r, [-1, 0, 1], [-7], [99])}</diatonic>'
        '<chromatic>${_v(r, [-2, 0, 2], [-12], [1000])}</chromatic>'
        '${r.nextBool() ? '<octave-change>${_v(r, [-1, 1], [], [-99])}</octave-change>' : ''}</transpose>',
      );
    }
    if (r.nextInt(8) == 0) {
      b.write(
        '<staff-details><staff-lines>${_v(r, [1, 4, 5, 6], [0], [-1, 1000000])}</staff-lines></staff-details>',
      );
    }
    if (r.nextInt(8) == 0) {
      b.write(
        '<measure-style><multiple-rest>${_v(r, [2, 4, 10], [0], [-1, 999999999])}</multiple-rest></measure-style>',
      );
    }
    b.write('</attributes>');
  }

  final events = r.nextInt(14);
  for (var e = 0; e < events; e++) {
    final roll = r.nextInt(100);
    if (roll < 62) {
      _musicXmlNote(b, r, s);
    } else if (roll < 70) {
      b.write(
        '<backup><duration>${_v(r, [s.divisions, s.divisions * 2, s.divisions * 4], [s.divisions * 100], [0, -1, 999999999])}</duration></backup>',
      );
    } else if (roll < 75) {
      b.write(
        '<forward><duration>${_v(r, [s.divisions, s.divisions ~/ 2 + 1], [0], [-1, 999999999])}</duration>'
        '<voice>${1 + r.nextInt(4)}</voice></forward>',
      );
    } else if (roll < 88) {
      _musicXmlDirection(b, r);
    } else if (roll < 95) {
      _musicXmlBarline(b, r);
    } else {
      _musicXmlHarmony(b, r, s);
    }
  }
}

/// A `<harmony>`: root, kind (with or without its text), degrees, a bass, a
/// chord diagram and an offset, legal most of the time.
void _musicXmlHarmony(StringBuffer b, math.Random r, _XmlPartState s) {
  b.write('<harmony${r.nextInt(6) == 0 ? ' print-object="no"' : ''}>');
  if (r.nextInt(10) > 0) {
    b.write(
      '<root><root-step>${pick(r, ['C', 'D', 'B', 'H', ''])}</root-step>'
      '${r.nextBool() ? '<root-alter>${_v(r, [-1, 1, 0], [2, -2, 0.5], [99, 'x'])}</root-alter>' : ''}</root>',
    );
  }
  final text = r.nextInt(3) == 0
      ? ' text="${pick(r, ['m7', 'maj7', 'Δ', '7b9', '', 'weird', 'N.C.'])}"'
      : '';
  b.write(
    '<kind$text>${pick(r, ['major', 'minor', 'dominant', 'half-diminished', 'suspended-fourth', 'none', 'other', 'bogus', ''])}</kind>',
  );
  if (r.nextInt(4) == 0) {
    b.write('<bass><bass-step>${pick(r, ['E', 'G', 'Q'])}</bass-step></bass>');
  }
  for (var i = r.nextInt(3); i > 0; i--) {
    b.write(
      '<degree><degree-value>${_v(r, [9, 11, 13, 5, 7], [0, 1], [-3, 99999999999])}</degree-value>'
      '<degree-alter>${_v(r, [-1, 0, 1], [2], [7, 'z'])}</degree-alter>'
      '<degree-type>${pick(r, ['add', 'alter', 'subtract', 'x'])}</degree-type></degree>',
    );
  }
  if (r.nextInt(5) == 0) {
    b.write(
      '<frame><frame-strings>${_v(r, [6, 4], [1, 12], [0, -1, 100000])}</frame-strings>'
      '<frame-frets>4</frame-frets>',
    );
    for (var i = r.nextInt(7); i > 0; i--) {
      b.write(
        '<frame-note><string>${_v(r, [1, 2, 3, 6], [0, 7], [-1, 99])}</string>'
        '<fret>${_v(r, [0, 1, 3], [24], [-5, 999999])}</fret>'
        '${r.nextBool() ? '<barre type="${pick(r, ['start', 'stop'])}"/>' : ''}</frame-note>',
      );
    }
    b.write('</frame>');
  }
  if (r.nextInt(4) == 0) {
    b.write(
      '<offset>${_v(r, [s.divisions, -s.divisions], [0], [999999999, -999999999])}</offset>',
    );
  }
  b.write('</harmony>');
}

void _musicXmlNote(StringBuffer b, math.Random r, _XmlPartState s) {
  b.write('<note>');
  final grace = r.nextInt(10) == 0;
  if (grace) b.write(r.nextBool() ? '<grace/>' : '<grace slash="yes"/>');
  if (r.nextInt(12) == 0) b.write('<cue/>');
  if (r.nextInt(6) == 0) b.write('<chord/>');
  final kind = r.nextInt(10);
  if (kind < 7) {
    b.write(
      '<pitch><step>${_v(r, ['C', 'D', 'E', 'F', 'G', 'A', 'B'], ['c', 'H'], ['', 'CC'])}</step>',
    );
    if (r.nextInt(3) == 0) {
      b.write(
        '<alter>${_v(r, [-1, 1], [-2, 2, 0.5, -1.5], [3, 'NaN', 1e10])}</alter>',
      );
    }
    b.write(
      '<octave>${_v(r, [3, 4, 5], [0, 9, 10], [-1, 11, 999999])}</octave></pitch>',
    );
  } else if (kind < 9) {
    b.write(r.nextInt(3) == 0 ? '<rest measure="yes"/>' : '<rest/>');
  } else {
    b.write(
      '<unpitched><display-step>${pick(r, ['E', 'F', 'Z'])}</display-step>'
      '<display-octave>${_v(r, [4], [], [-5])}</display-octave></unpitched>',
    );
  }
  if (!grace) {
    final mult = pick(r, <num>[0.25, 0.5, 1, 1, 1.5, 2, 3, 4]);
    b.write(
      '<duration>${_v(r, [(s.divisions * mult).ceil()], [0, 1], [-1, 999999999, 'x'])}</duration>',
    );
  }
  if (r.nextInt(6) == 0) {
    b.write('<tie type="${pick(r, ['start', 'stop', 'continue'])}"/>');
  }
  b.write('<voice>${_v(r, [1, 2], [3, 4, 5], [0, -1, 100000])}</voice>');
  if (r.nextInt(5) > 0) b.write('<type>${pick(r, _types)}</type>');
  for (var d = 0, n = r.nextInt(8) == 0 ? 1 + r.nextInt(4) : 0; d < n; d++) {
    b.write('<dot/>');
  }
  if (r.nextInt(8) == 0) {
    b.write(
      '<accidental${r.nextBool() ? ' cautionary="yes"' : ''}${r.nextBool() ? ' parentheses="yes"' : ''}>'
      '${pick(r, ['sharp', 'flat', 'natural', 'double-sharp', 'flat-flat', 'quarter-sharp', 'weird'])}</accidental>',
    );
  }
  final tuplet = r.nextInt(7) == 0;
  if (tuplet) {
    b.write(
      '<time-modification><actual-notes>${_v(r, [3, 5, 6, 7], [2], [0, -1, 1000000])}</actual-notes>'
      '<normal-notes>${_v(r, [2, 4], [1], [0, -2])}</normal-notes>'
      '${r.nextInt(4) == 0 ? '<normal-type>${pick(r, _types)}</normal-type>' : ''}</time-modification>',
    );
  }
  if (r.nextInt(6) == 0) {
    b.write('<stem>${pick(r, ['up', 'down', 'none', 'double'])}</stem>');
  }
  if (r.nextInt(10) == 0) {
    b.write(
      '<notehead>${pick(r, ['x', 'diamond', 'slash', 'none'])}</notehead>',
    );
  }
  if (s.staves > 1 || r.nextInt(10) == 0) {
    b.write(
      '<staff>${_v(r, [1, s.staves], [s.staves + 1], [0, -1, 9999999])}</staff>',
    );
  }
  if (r.nextInt(4) == 0) {
    for (var level = 1, n = 1 + r.nextInt(3); level <= n; level++) {
      b.write(
        '<beam number="${_v(r, [level], [0, 9], [-1])}">'
        '${pick(r, ['begin', 'continue', 'end', 'forward hook', 'backward hook', 'x'])}</beam>',
      );
    }
  }
  if (r.nextInt(3) == 0) {
    b.write('<notations>');
    if (r.nextInt(3) == 0) {
      b.write(
        '<tied type="${pick(r, ['start', 'stop', 'continue', 'let-ring'])}"/>',
      );
    }
    if (r.nextInt(3) == 0) {
      b.write(
        '<slur type="${pick(r, ['start', 'stop', 'continue'])}" number="${_v(r, [1, 2], [6], [0, -1, 99999])}"/>',
      );
    }
    if (tuplet && r.nextBool()) {
      final type = r.nextBool() ? 'start' : 'stop';
      if (type == 'start') s.tupletNumber++;
      b.write(
        '<tuplet type="$type" number="${s.tupletNumber}"${r.nextBool() ? ' bracket="yes"' : ''}/>',
      );
    }
    if (r.nextInt(3) == 0) {
      b.write(
        '<articulations>${pick(r, ['<staccato/>', '<accent/>', '<tenuto/>', '<strong-accent/>', '<staccatissimo/>', '<breath-mark/>', '<caesura/>', '<weird/>'])}</articulations>',
      );
    }
    if (r.nextInt(4) == 0) {
      b.write(
        '<ornaments>${pick(r, [
          '<trill-mark/>',
          '<turn/>',
          '<mordent/>',
          '<inverted-mordent/>',
          '<tremolo type="single">${_v(r, [1, 2, 3], [0, 4], [-1, 99])}</tremolo>',
          '<wavy-line type="start"/>',
        ])}</ornaments>',
      );
    }
    if (r.nextInt(5) == 0) {
      b.write(
        '<technical>${pick(r, [
          '<up-bow/>',
          '<down-bow/>',
          '<harmonic/>',
          '<fingering>${_v(r, [1, 3], [], [-1])}</fingering>',
          '<fret>${_v(r, [0, 5], [], [-1, 99999])}</fret><string>${_v(r, [1, 6], [0], [-1, 99])}</string>',
        ])}</technical>',
      );
    }
    if (r.nextInt(8) == 0) {
      b.write('<fermata type="${pick(r, ['upright', 'inverted'])}"/>');
    }
    if (r.nextInt(10) == 0) b.write('<arpeggiate/>');
    if (r.nextInt(12) == 0) {
      b.write('<glissando type="${pick(r, ['start', 'stop'])}"/>');
    }
    b.write('</notations>');
  }
  if (r.nextInt(5) == 0) {
    b.write(
      '<lyric number="${_v(r, [1, 2], [0], [-1, 1000])}">'
      '<syllabic>${pick(r, ['single', 'begin', 'middle', 'end', 'bogus'])}</syllabic>'
      '<text>${pick(r, ['la', 'Ky', '', '&amp;'])}</text>${r.nextInt(4) == 0 ? '<extend/>' : ''}</lyric>',
    );
  }
  b.write('</note>');
}

void _musicXmlDirection(StringBuffer b, math.Random r) {
  b.write(
    '<direction${r.nextBool() ? ' placement="${pick(r, ['above', 'below'])}"' : ''}><direction-type>',
  );
  switch (r.nextInt(8)) {
    case 0:
      b.write(
        '<dynamics><${pick(r, ['p', 'pp', 'f', 'ff', 'mf', 'mp', 'sfz', 'fp', 'ppppp', 'other-dynamics'])}/></dynamics>',
      );
    case 1:
      b.write(
        '<wedge type="${pick(r, ['crescendo', 'diminuendo', 'stop', 'continue'])}"${r.nextBool() ? ' number="${_v(r, [1, 2], [], [-1])}"' : ''}/>',
      );
    case 2:
      b.write(
        '<metronome><beat-unit>${pick(r, _types)}</beat-unit>${r.nextInt(4) == 0 ? '<beat-unit-dot/>' : ''}'
        '<per-minute>${_v(r, [60, 96, 120], [1, 400], [0, -1, 1e300, 'fast'])}</per-minute></metronome>',
      );
    case 3:
      b.write(
        '<words>${pick(r, ['dolce', 'rit.', 'D.C. al Fine', ''])}</words>',
      );
    case 4:
      b.write(
        '<octave-shift type="${pick(r, ['up', 'down', 'stop', 'continue'])}" size="${_v(r, [8, 15], [22], [0, -8, 999])}"/>',
      );
    case 5:
      b.write('<pedal type="${pick(r, ['start', 'stop', 'change'])}"/>');
    case 6:
      b.write(pick(r, ['<segno/>', '<coda/>', '<rehearsal>A</rehearsal>']));
    default:
      b.write('<bracket type="start" line-end="down"/>');
  }
  b.write('</direction-type>');
  if (r.nextInt(4) == 0) {
    b.write('<staff>${_v(r, [1, 2], [], [0, 99])}</staff>');
  }
  if (r.nextInt(4) == 0) {
    b.write('<sound tempo="${_v(r, [80, 120], [1], [0, -5, 'NaN', 1e309])}"/>');
  }
  b.write('</direction>');
}

void _musicXmlBarline(StringBuffer b, math.Random r) {
  b.write(
    '<barline location="${pick(r, ['left', 'right', 'middle', 'nowhere'])}">',
  );
  b.write(
    '<bar-style>${pick(r, ['regular', 'light-light', 'light-heavy', 'heavy-light', 'heavy-heavy', 'dashed', 'dotted', 'none', 'tick', 'short', 'bogus'])}</bar-style>',
  );
  if (r.nextInt(3) == 0) {
    b.write(
      '<ending number="${pick(r, ['1', '2', '1, 2', '', '0', '-1', '99999999999'])}" type="${pick(r, ['start', 'stop', 'discontinue'])}"/>',
    );
  }
  if (r.nextInt(3) == 0) {
    b.write(
      '<repeat direction="${pick(r, ['forward', 'backward'])}"${r.nextBool() ? ' times="${_v(r, [2, 3], [0, 10], [-1, 999999999, 'x'])}"' : ''}/>',
    );
  }
  if (r.nextInt(10) == 0) {
    b.write(pick(r, ['<segno/>', '<coda/>', '<fermata/>']));
  }
  b.write('</barline>');
}

// ------------------------------------------------------------------ MEI ----

/// A random, schema-shaped MEI document.
String generateMei(math.Random r) {
  final staves = 1 + r.nextInt(3);
  final measures = 1 + r.nextInt(6);
  final b = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<mei xmlns="http://www.music-encoding.org/ns/mei" meiversion="${pick(r, ['5.0', '4.0.1', '3.0.0', ''])}">',
  );
  if (r.nextInt(3) > 0) _meiHead(b, r);
  b.write('<music><body><mdiv><score>');
  _meiScoreDef(b, r, staves);
  b.write('<section>');
  var id = 0;
  for (var m = 0; m < measures; m++) {
    if (r.nextInt(10) == 0) {
      b.write(
        '<scoreDef meter.count="${_v(r, [3, 6], [1], [0, -1])}" meter.unit="${_v(r, [4, 8], [2], [0, 3])}" key.sig="${pick(r, ['0', '2s', '3f', '8s', 'mixed', ''])}"/>',
      );
    }
    final ending = r.nextInt(8) == 0;
    if (ending) b.write('<ending n="${_v(r, [1, 2], [], [-1])}">');
    final left = r.nextInt(6) == 0
        ? ' left="${pick(r, ['rptstart', 'dbl', 'invis', 'bogus'])}"'
        : '';
    final right = r.nextInt(5) == 0
        ? ' right="${pick(r, ['rptend', 'end', 'rptboth', 'dashed', 'bogus'])}"'
        : '';
    b.write(
      '<measure n="${_v(r, [m + 1], ['${m + 1}a'], [-1, ''])}"$left$right>',
    );
    for (var s = 1; s <= staves + (r.nextInt(12) == 0 ? 1 : 0); s++) {
      b.write('<staff n="${_v(r, [s], [0], [-1, 99999])}">');
      final layers = r.nextInt(5) == 0 ? 2 : 1;
      for (var l = 1; l <= layers; l++) {
        b.write('<layer n="$l">');
        for (var e = 0, n = r.nextInt(8); e < n; e++) {
          id = _meiEvent(b, r, id, 0);
        }
        b.write('</layer>');
      }
      b.write('</staff>');
    }
    // Control events.
    for (var c = 0, n = r.nextInt(4); c < n; c++) {
      final start = id == 0 ? 'x' : 'e${r.nextInt(id + 1)}';
      final end = id == 0 ? 'y' : 'e${r.nextInt(id + 2)}';
      switch (r.nextInt(8)) {
        case 0:
          b.write('<tie startid="#$start" endid="#$end"/>');
        case 1:
          b.write('<slur startid="#$start" endid="#$end"/>');
        case 2:
          b.write(
            '<dynam staff="1" tstamp="${_v(r, [1, 2], [0], [-1, 'NaN'])}">${pick(r, ['p', 'ff', 'sfz', 'cresc.', ''])}</dynam>',
          );
        case 3:
          b.write(
            '<hairpin form="${pick(r, ['cres', 'dim', 'x'])}" staff="1" tstamp="1" tstamp2="${pick(r, ['0m+3', '1m+1', '99999m+1', 'x'])}"/>',
          );
        case 4:
          b.write(
            '<tempo staff="1" tstamp="1" mm="${_v(r, [60, 100], [1], [0, -1, 'x'])}" midi.bpm="${_v(r, [60], [], [0, -5, '1e999'])}">Lento</tempo>',
          );
        case 5:
          b.write(
            '<octave staff="1" dis="${_v(r, [8, 15], [22], [0, 7, -8])}" dis.place="${pick(r, ['above', 'below', 'x'])}" startid="#$start" endid="#$end"/>',
          );
        case 6:
          b.write('<dir staff="1" tstamp="1">${pick(r, ['dolce', ''])}</dir>');
        default:
          b.write(
            pick(r, [
              '<breath staff="1" tstamp="2"/>',
              '<caesura staff="1" tstamp="2"/>',
              '<repeatMark func="segno" staff="1" tstamp="1"/>',
            ]),
          );
      }
    }
    b.write('</measure>');
    if (ending) b.write('</ending>');
  }
  b.write('</section></score></mdiv></body></music></mei>');
  return b.toString();
}

void _meiHead(StringBuffer b, math.Random r) {
  b.write(
    '<meiHead><fileDesc><titleStmt><title>${pick(r, ['T', '', '&amp;'])}</title>',
  );
  if (r.nextBool()) b.write('<title type="subtitle">S</title>');
  if (r.nextBool()) {
    b.write(
      '<respStmt><persName role="${pick(r, ['composer', 'lyricist', 'arranger', 'editor', 'x', ''])}">P</persName></respStmt>',
    );
  }
  if (r.nextBool()) b.write('<composer><persName>C</persName></composer>');
  b.write('</titleStmt><pubStmt>');
  if (r.nextBool()) {
    b.write(
      '<date isodate="${pick(r, ['2026', '2026-13-45', 'x', ''])}">d</date>',
    );
  }
  b.write('</pubStmt></fileDesc>');
  if (r.nextBool()) {
    b.write(
      '<workList><work><title>W</title><key pname="${pick(r, ['c', 'd', 'h', ''])}" mode="${pick(r, ['major', 'minor', 'x'])}"/>'
      '<meter count="${_v(r, [3], [], [0, -1])}" unit="${_v(r, [4], [], [0])}"/></work></workList>',
    );
  }
  if (r.nextBool()) {
    b.write(
      '<revisionDesc><change><changeDesc><p>c</p></changeDesc></change></revisionDesc>',
    );
  }
  b.write('</meiHead>');
}

void _meiScoreDef(StringBuffer b, math.Random r, int staves) {
  b.write('<scoreDef');
  if (r.nextBool()) {
    b.write(
      ' key.sig="${pick(r, ['0', '1s', '2f', '7s', '8f', 'mixed', 'x', ''])}"',
    );
  }
  if (r.nextBool()) {
    b.write(
      ' meter.count="${_v(r, [2, 3, 4, 6], ['3+2'], [0, -1, '1e9'])}" meter.unit="${_v(r, [2, 4, 8], [1, 16], [0, 3, -4])}"',
    );
  }
  if (r.nextInt(5) == 0) {
    b.write(' meter.sym="${pick(r, ['common', 'cut', 'x'])}"');
  }
  b.write(
    '><staffGrp${r.nextBool() ? ' symbol="${pick(r, ['brace', 'bracket', 'bracketsq', 'line', 'none', 'x'])}"' : ''}>',
  );
  if (r.nextInt(4) == 0) b.write('<label>L</label><labelAbbr>L.</labelAbbr>');
  for (var s = 1; s <= staves; s++) {
    b.write(
      '<staffDef n="${_v(r, [s], [0], [-1, 999999])}" lines="${_v(r, [5], [1, 4, 6], [0, -1, 1000000])}"',
    );
    if (r.nextInt(4) > 0) {
      b.write(
        ' clef.shape="${pick(r, ['G', 'F', 'C', 'perc', 'TAB', 'GG', 'x'])}" clef.line="${_v(r, [1, 2, 3, 4, 5], [0], [-1, 99])}"',
      );
      if (r.nextInt(6) == 0) {
        b.write(
          ' clef.dis="${_v(r, [8, 15], [], [0, 7])}" clef.dis.place="${pick(r, ['above', 'below'])}"',
        );
      }
    }
    if (r.nextInt(5) == 0) {
      b.write(
        ' trans.diat="${_v(r, [-1], [], [99999])}" trans.semi="${_v(r, [-2], [], [-99999])}"',
      );
    }
    if (r.nextInt(6) == 0) {
      b.write(' notationtype="${pick(r, ['tab', 'cmn', 'mensural'])}"');
    }
    b.write('>');
    if (r.nextInt(5) == 0) {
      b.write(
        '<clef shape="${pick(r, ['G', 'F', 'C'])}" line="${_v(r, [2, 4], [], [0])}"/>',
      );
    }
    if (r.nextInt(6) == 0) {
      b.write(
        '<keySig sig="${pick(r, ['2s', '3f', 'x'])}" mode="${pick(r, ['minor', 'dorian', 'x'])}"/>',
      );
    }
    if (r.nextInt(6) == 0) {
      b.write(
        '<meterSigGrp><meterSig count="${_v(r, [3], [], [0])}" unit="${_v(r, [4], [], [0])}"/>'
        '<meterSig count="2" unit="8"/></meterSigGrp>',
      );
    }
    b.write('</staffDef>');
  }
  b.write('</staffGrp></scoreDef>');
}

const _meiDurs = <Object>[1, 2, 4, 8, 16, 32, 64];

int _meiEvent(StringBuffer b, math.Random r, int id, int depth) {
  final roll = r.nextInt(100);
  if (depth < 4 && roll < 10) {
    b.write('<beam>');
    for (var i = 0, n = 1 + r.nextInt(4); i < n; i++) {
      id = _meiEvent(b, r, id, depth + 1);
    }
    b.write('</beam>');
    return id;
  }
  if (depth < 4 && roll < 18) {
    b.write(
      '<tuplet num="${_v(r, [3, 5], [1, 2], [0, -1, 1000000])}" numbase="${_v(r, [2, 4], [3], [0, -2])}">',
    );
    for (var i = 0, n = 1 + r.nextInt(4); i < n; i++) {
      id = _meiEvent(b, r, id, depth + 1);
    }
    b.write('</tuplet>');
    return id;
  }
  if (roll < 28) {
    b.write(
      '<chord dur="${_v(r, _meiDurs, ['breve', 'long', 3], [0, -4, 'x'])}"${_dots(r)} xml:id="e${id++}">',
    );
    for (var i = 0, n = 1 + r.nextInt(3); i < n; i++) {
      b.write('<note pname="${_pname(r)}" oct="${_oct(r)}"${_accid(r)}/>');
    }
    b.write('</chord>');
    return id;
  }
  if (roll < 40) {
    b.write(
      pick(r, [
        '<rest dur="${_v(r, _meiDurs, [], [0, 'x'])}"${_dots(r)} xml:id="e${id++}"/>',
        '<mRest/>',
        '<multiRest num="${_v(r, [2, 4], [1], [0, -1, 999999999])}"/>',
        '<space dur="${_v(r, _meiDurs, [], [0])}"/>',
        '<clef shape="${pick(r, ['G', 'F', 'C'])}" line="${_v(r, [2, 4], [], [-1])}"/>',
        '<barLine form="${pick(r, ['dbl', 'end', 'rptend', 'x'])}"/>',
        '<keySig sig="${pick(r, ['1s', '2f', 'x'])}"/>',
        '<meterSig count="${_v(r, [3], [], [0])}" unit="${_v(r, [4], [], [0])}"/>',
      ]),
    );
    return id;
  }
  b.write(
    '<note xml:id="e${id++}" pname="${_pname(r)}" oct="${_oct(r)}" dur="${_v(r, _meiDurs, ['breve', 128, 3], [0, -4, 'x'])}"${_dots(r)}${_accid(r)}',
  );
  if (r.nextInt(6) == 0) b.write(' tie="${pick(r, ['i', 'm', 't', 'x'])}"');
  if (r.nextInt(8) == 0) {
    b.write(' slur="${pick(r, ['i1', 't1', 'm1', 'i', 'x'])}"');
  }
  if (r.nextInt(8) == 0) {
    b.write(' grace="${pick(r, ['acc', 'unacc', 'unknown'])}"');
  }
  if (r.nextInt(8) == 0) {
    b.write(
      ' artic="${pick(r, ['stacc', 'acc', 'ten', 'marc', 'stacc acc', 'x'])}"',
    );
  }
  if (r.nextInt(12) == 0) {
    b.write(
      ' tab.fret="${_v(r, [0, 3], [], [-1, 99999])}" tab.string="${_v(r, [1, 6], [], [0, -1])}"',
    );
  }
  if (r.nextInt(12) == 0) {
    b.write(
      ' beam="${pick(r, ['i1', 'm1', 't1'])}" tuplet="${pick(r, ['i1', 't1'])}"',
    );
  }
  if (r.nextInt(5) == 0) {
    b.write(
      '><verse n="${_v(r, [1, 2], [], [0, -1])}"><syl wordpos="${pick(r, ['i', 'm', 't', 's', 'x'])}"${r.nextBool() ? ' con="d"' : ''}>la</syl></verse></note>',
    );
  } else {
    b.write('/>');
  }
  return id;
}

String _dots(math.Random r) =>
    r.nextInt(5) == 0 ? ' dots="${_v(r, [1, 2], [3, 0], [-1, 1000000])}"' : '';

String _pname(math.Random r) =>
    _v(r, ['c', 'd', 'e', 'f', 'g', 'a', 'b'], ['C', 'h'], ['', 'cc']);

String _oct(math.Random r) => _v(r, [3, 4, 5], [0, 9], [-1, 10, 999999]);

String _accid(math.Random r) => r.nextInt(5) == 0
    ? ' accid="${pick(r, ['s', 'f', 'n', 'x', 'ff', 'ss', 'su', 'fd', 'bogus'])}"'
    : '';

// ------------------------------------------------------------------ ABC ----

/// A random, plausible ABC 2.1 tune (sometimes several, sometimes several
/// voices).
String generateAbc(math.Random r) {
  final b = StringBuffer();
  for (var t = 0, tunes = r.nextInt(6) == 0 ? 2 : 1; t < tunes; t++) {
    if (t > 0) b.write('\n');
    b.write('X:${t + 1}\nT:Tune ${r.nextInt(99)}\n');
    if (r.nextBool()) b.write('C:Someone\n');
    b.write(
      'M:${pick(r, ['4/4', '3/4', '6/8', 'C', 'C|', '2+3/8', 'none'])}\n',
    );
    if (r.nextInt(4) > 0) b.write('L:${pick(r, ['1/8', '1/4', '1/16'])}\n');
    if (r.nextBool()) {
      b.write('Q:${pick(r, ['1/4=100', '"Allegro" 1/4=132', '3/8=60'])}\n');
    }
    final voices = r.nextInt(4) == 0 ? 2 + r.nextInt(2) : 1;
    if (voices > 1 && r.nextBool()) {
      b.write('%%score ${pick(r, ['(1 2) 3', '{1 | 2} 3', '[1 2 3]'])}\n');
    }
    for (var v = 1; v < voices + 1 && voices > 1; v++) {
      b.write(
        'V:$v ${pick(r, ['clef=treble', 'clef=bass', 'name="V$v"', ''])}\n',
      );
    }
    b.write(
      'K:${pick(r, ['C', 'G', 'Dm', 'Bb', 'F#mix', 'Ador', 'none', 'D clef=bass'])}\n',
    );
    for (var v = 1; v <= voices; v++) {
      if (voices > 1) b.write('V:$v\n');
      for (var line = 0, lines = 1 + r.nextInt(3); line < lines; line++) {
        final syllables = <String>[];
        for (var bar = 0, bars = 1 + r.nextInt(4); bar < bars; bar++) {
          for (var e = 0, events = 1 + r.nextInt(6); e < events; e++) {
            if (r.nextInt(5) == 0) b.write(' ');
            final roll = r.nextInt(20);
            if (roll == 0) {
              b.write('(3');
            } else if (roll == 1) {
              b.write('{${pick(r, ['g', '/ag', 'fg'])}}');
            } else if (roll == 2) {
              b.write(
                pick(r, [
                  '!p!',
                  '!trill!',
                  '.',
                  '~',
                  '!<(!',
                  '"^x"',
                  '"Am"',
                  'T',
                  'H',
                ]),
              );
            } else if (roll == 3) {
              b.write('(');
            }
            if (r.nextInt(8) == 0) {
              b.write('[${pick(r, ['CEG', 'DF^A', 'c-e'])}]');
            } else if (r.nextInt(10) == 0) {
              b.write(pick(r, ['z', 'x', 'y']));
            } else {
              b.write(pick(r, ['', '', '', '^', '_', '=', '^^']));
              b.write('ABCDEFGabcdefg'[r.nextInt(14)]);
              b.write(pick(r, ['', '', ',', "'", ',,']));
              syllables.add(pick(r, ['la', 'ti-', 'do', '_', '*']));
            }
            b.write(pick(r, ['', '', '2', '/', '3', '3/2', '4']));
            if (r.nextInt(10) == 0) b.write(pick(r, ['-', ')', '>', '<']));
          }
          b.write(
            pick(r, [
              ' | ',
              '|',
              ' || ',
              ' :| ',
              ' |: ',
              ' |1 ',
              ' :|2 ',
              ' |] ',
              ' & ',
            ]),
          );
        }
        b.write(pick(r, ['', '', r'\\', r'$']));
        b.write('\n');
        if (r.nextInt(3) == 0) b.write('w:${syllables.join(' ')}\n');
      }
    }
  }
  return b.toString();
}

// ----------------------------------------------------------------- GABC ----

/// A random, plausible GABC document.
String generateGabc(math.Random r) {
  final b = StringBuffer();
  if (r.nextInt(4) > 0) {
    b.write(
      'name: G${r.nextInt(99)};\nmode: ${_v(r, [1, 8], [0], [-1, 'x'])};\n',
    );
    if (r.nextBool()) b.write('nabc-lines: 1;\n');
    b.write('%%\n');
  }
  b.write(
    '(${pick(r, ['c4', 'c3', 'f3', 'cb3', 'c1', 'f4', 'c3@c1', 'c5', 'x'])})',
  );
  const pitches = 'abcdefghijklm';
  for (var w = 0, n = 1 + r.nextInt(20); w < n; w++) {
    b.write(' ');
    for (var s = 0, k = 1 + r.nextInt(3); s < k; s++) {
      b.write(pick(r, ['Ky', 'ri', 'e', 'é', '<i>x</i>', '', '*', '{a}']));
      b.write('(');
      for (var g = 0, m = r.nextInt(6); g < m; g++) {
        b.write(pitches[r.nextInt(pitches.length)]);
        if (r.nextInt(4) == 0) {
          b.write(
            pick(r, [
              'v',
              'w',
              'o',
              's',
              '~',
              '<',
              '>',
              '.',
              '_',
              "'",
              'x',
              'y',
              '#',
              'V',
              'r',
              '-',
            ]),
          );
        }
        if (r.nextInt(8) == 0) b.write(pick(r, ['/', '//', '!', '@', ' ']));
        if (r.nextInt(12) == 0) {
          b.write(pitches.toUpperCase()[r.nextInt(pitches.length)]);
        }
      }
      if (r.nextInt(10) == 0) b.write('|${pick(r, ['vi', 'pe', 'ta'])}');
      if (r.nextInt(8) == 0) {
        b.write(pick(r, [',', ';', ':', '::', '`', 'z', 'Z', '[oh:h]']));
      }
      if (r.nextInt(12) == 0) b.write(pick(r, ['c4', 'f3', 'cb2']));
      b.write(')');
    }
  }
  return b.toString();
}

// ----------------------------------------------------------------- JSON ----

Object _jv(math.Random r, List<Object> legal, List<Object?> odd) =>
    r.nextInt(100) < 88 || odd.isEmpty
    ? pick(r, legal)
    : pick(r, odd) ?? 'null';

Map<String, Object?> _jsonPitch(math.Random r) => <String, Object?>{
  'step': _jv(r, ['C', 'D', 'E', 'F', 'G', 'A', 'B'], ['H', 'c', null, 1, '']),
  if (r.nextInt(3) == 0)
    'alter': _jv(r, [-1, 1, 0], [2, -2, 0.5, 3, 'NaN', null]),
  'octave': _jv(r, [3, 4, 5], [0, 9, 10, -1, 11, 999999, 'abc', null]),
};

Map<String, Object?> _jsonDuration(math.Random r) => <String, Object?>{
  'type': _jv(
    r,
    ['whole', 'half', 'quarter', 'eighth', '16th', '32nd'],
    ['breve', 'maxima', '1024th', 'zzz', null, 4],
  ),
  if (r.nextInt(4) == 0) 'dots': _jv(r, [1, 2], [0, 3, -1, 1000000, 'x']),
};

Map<String, Object?> _jsonElement(math.Random r, int depth) {
  final roll = r.nextInt(100);
  if (roll < 45) {
    return <String, Object?>{
      'type': 'note',
      'pitch': _jsonPitch(r),
      'duration': _jsonDuration(r),
      if (r.nextInt(5) == 0) 'tie': _jv(r, ['start', 'end', 'inner'], ['x', 1]),
      if (r.nextInt(5) == 0) 'slur': _jv(r, ['start', 'end'], ['x']),
      if (r.nextInt(5) == 0) 'beam': _jv(r, ['begin', 'inner', 'end'], ['x']),
      if (r.nextInt(6) == 0)
        'articulations': [
          _jv(r, ['staccato', 'accent', 'tenuto'], ['x', 1]),
        ],
      if (r.nextInt(6) == 0)
        'ornaments': [
          <String, Object?>{
            'type': _jv(r, ['trill', 'mordent'], ['x']),
          },
        ],
      if (r.nextInt(6) == 0)
        'lyrics': [
          <String, Object?>{
            'text': 'la',
            'type': _jv(r, ['begin', 'end', 'single'], ['x']),
          },
        ],
      if (r.nextInt(8) == 0) 'voice': _jv(r, [1, 2], [0, -1, 1000000]),
      if (r.nextInt(10) == 0) 'tremoloStrokes': _jv(r, [1, 3], [0, -1, 99]),
      if (r.nextInt(10) == 0) 'tabFret': _jv(r, [0, 5], [-1, 99999]),
      if (r.nextInt(10) == 0) 'tabString': _jv(r, [1, 6], [0, -1]),
      if (r.nextInt(10) == 0) 'isGraceNote': true,
      if (r.nextInt(10) == 0) 'crossStaffMove': _jv(r, [1, -1], [0, 99]),
      if (r.nextInt(10) == 0)
        'dynamicElement': <String, Object?>{
          'type': 'dynamic',
          'dynamicType': 'p',
        },
      if (r.nextInt(12) == 0) 'alternatePitch': _jsonPitch(r),
    };
  }
  if (roll < 55) {
    return <String, Object?>{
      'type': 'rest',
      'duration': _jsonDuration(r),
      if (r.nextInt(8) == 0) 'voice': _jv(r, [1, 2], [0, -1]),
    };
  }
  if (roll < 62) {
    return <String, Object?>{
      'type': 'chord',
      'notes': [
        for (var i = 0, n = r.nextInt(4); i < n; i++)
          <String, Object?>{'pitch': _jsonPitch(r)},
      ],
      'duration': _jsonDuration(r),
    };
  }
  if (roll < 68 && depth < 4) {
    return <String, Object?>{
      'type': 'tuplet',
      'actualNotes': _jv(r, [3, 5], [0, -1, 1000000, 1]),
      'normalNotes': _jv(r, [2, 4], [0, -2]),
      if (r.nextInt(4) == 0) 'isNested': true,
      'elements': [
        for (var i = 0, n = r.nextInt(5); i < n; i++)
          _jsonElement(r, depth + 1),
      ],
    };
  }
  return switch (r.nextInt(10)) {
    0 => <String, Object?>{
      'type': 'clef',
      'clefType': _jv(
        r,
        ['treble', 'bass', 'alto', 'tenor', 'percussion', 'tab6'],
        ['x', 1],
      ),
    },
    1 => <String, Object?>{
      'type': 'keySignature',
      'count': _jv(r, [-3, 0, 2, 7], [-8, 9, 1000]),
    },
    2 => <String, Object?>{
      'type': 'timeSignature',
      'numerator': _jv(r, [2, 3, 4, 6], [0, -1, 1000000]),
      'denominator': _jv(r, [2, 4, 8], [0, 3, -4, 1024]),
      if (r.nextInt(5) == 0)
        'additiveGroups': [
          _jv(r, [2, 3], [0, -1]),
        ],
    },
    3 => <String, Object?>{
      'type': 'barline',
      'barlineType': _jv(
        r,
        ['final', 'double', 'repeatForward', 'repeatBackward', 'single'],
        ['x'],
      ),
    },
    4 => <String, Object?>{
      'type': 'dynamic',
      'dynamicType': _jv(r, ['p', 'ff', 'mf', 'sfz'], ['x']),
      'isHairpin': r.nextBool(),
      if (r.nextBool()) 'length': _jv(r, [10, 100], [-1, 1e308]),
    },
    5 => <String, Object?>{
      'type': 'tempo',
      'bpm': _jv(r, [60, 120], [0, -1, 1e308]),
      'beatUnit': _jv(r, ['quarter', 'half'], ['x']),
    },
    6 => <String, Object?>{
      'type': 'text',
      'text': 'dolce',
      'textType': _jv(r, ['expression', 'tempo'], ['x']),
    },
    7 => <String, Object?>{
      'type': 'repeatMark',
      'repeatType': _jv(r, ['segno', 'coda', 'dcalfine'], ['x']),
    },
    8 => <String, Object?>{
      'type': 'octave',
      'octaveType': _jv(r, ['va8', 'vb8', 'ma15'], ['x']),
      'length': _jv(r, [1, 2], [-1, 1e308]),
    },
    _ => <String, Object?>{
      'type': _jv(r, ['breath', 'caesura', 'fermata'], ['x', null]),
    },
  };
}

/// A random, schema-shaped notation JSON document (the shape
/// `JsonMusicParser.parseStaff` reads).
Object generateJsonTree(math.Random r) {
  List<Object?> measures() => [
    for (var m = 0, n = 1 + r.nextInt(6); m < n; m++)
      <String, Object?>{
        'elements': [
          for (var e = 0, k = r.nextInt(10); e < k; e++) _jsonElement(r, 0),
        ],
        if (r.nextInt(6) == 0) 'number': _jv(r, [m + 1], [-1, 'x']),
      },
  ];
  return switch (r.nextInt(4)) {
    0 => <String, Object?>{'measures': measures()},
    1 => <String, Object?>{
      'staff': <String, Object?>{'measures': measures()},
    },
    2 => <String, Object?>{
      'staves': [
        for (var s = 0, n = 1 + r.nextInt(3); s < n; s++)
          <String, Object?>{'measures': measures()},
      ],
    },
    _ => <String, Object?>{
      'score': <String, Object?>{
        'staffGroups': [
          <String, Object?>{
            'bracket': _jv(r, ['brace', 'bracket', 'none'], ['x']),
            'staves': [
              for (var s = 0, n = 1 + r.nextInt(3); s < n; s++)
                <String, Object?>{'measures': measures()},
            ],
          },
        ],
      },
    },
  };
}

/// A random simple-notes JSON array (`SimpleJsonParser.parseSimpleNotes`).
Object generateSimpleJsonTree(math.Random r) {
  if (r.nextInt(5) == 0) {
    return <String, Object?>{
      'type': _jv(
        r,
        ['clef', 'keySignature', 'timeSignature', 'note', 'rest', 'barline'],
        ['x', null],
      ),
      'clefType': _jv(r, ['treble', 'bass', 'alto'], ['x', 1]),
      'fifths': _jv(r, [0, 2, -3], [99, -99, 'x']),
      'count': _jv(r, [0, 2], [99]),
      'numerator': _jv(r, [3, 4], [0, -1]),
      'denominator': _jv(r, [4, 8], [0, 3]),
      'note': _jv(
        r,
        ['C4', 'D#5', 'Bb3'],
        ['H4', 'C', 'C99999999999', '', 'rest'],
      ),
      'duration': _jv(r, ['quarter', 'half'], ['x', 1]),
      'barlineType': _jv(r, ['final', 'double'], ['x']),
    };
  }
  return [
    for (var i = 0, n = r.nextInt(24); i < n; i++)
      <String, Object?>{
        'note': _jv(
          r,
          ['C4', 'D#4', 'Eb5', 'F4', 'G3', 'A4', 'B4', 'rest'],
          [
            'H4',
            'C',
            'C-1',
            'C10',
            'C99999999999999999999',
            'Cb',
            '',
            '#4',
            1,
            null,
          ],
        ),
        'duration': _jv(
          r,
          ['whole', 'half', 'quarter', 'eighth', '16th', 'dotted-quarter'],
          ['x', null, 1, 'breve'],
        ),
        if (r.nextBool()) 'lyric': _jv(r, ['la', 'Dó'], ['', null, 1]),
      },
  ];
}

// ------------------------------------------------------------------- kern

const _kernSignifiers = <String>[
  '#',
  '-',
  'n',
  '##',
  '--',
  'X',
  'y',
  'yy',
  'q',
  'qq',
  '[',
  ']',
  '_',
  '(',
  ')',
  '&(',
  '&)',
  '{',
  '}',
  'L',
  'J',
  'K',
  'k',
  '/',
  '\\',
  "'",
  '`',
  '~',
  '^',
  '^^',
  '"',
  'v',
  'u',
  'o',
  'z',
  ',',
  ';',
  ';<',
  ':',
  'T',
  't',
  'M',
  'm',
  'W',
  'w',
  'S',
  r'$',
  'i',
  'j',
  '<',
  '>',
  'x',
  '@',
];

String _kernToken(math.Random r) {
  final b = StringBuffer();
  final notes = r.nextInt(8) == 0 ? 2 + r.nextInt(3) : 1;
  for (var n = 0; n < notes; n++) {
    if (n > 0) b.write(' ');
    if (r.nextInt(12) > 0) {
      b.write(
        _v(
          r,
          [1, 2, 4, 8, 16, 32, 3, 6, 12, 24, 5, 10, 20, 7],
          [0, '00', '000', '3%2', '1%3', 64, 128, 2048],
          ['999999', '0%0', '4%999999', '65537', '9999999999999', '1%0'],
        ),
      );
      for (var d = r.nextInt(6) == 0 ? r.nextInt(4) : 0; d > 0; d--) {
        b.write('.');
      }
    }
    if (r.nextInt(8) == 0) {
      b.write(pick(r, ['r', 'rr', 'ryy', 'ccr']));
    } else {
      final letter = pick(r, ['c', 'd', 'e', 'f', 'g', 'a', 'b']);
      final upper = r.nextBool();
      final count = _v(r, [1, 2, 3], [4, 5], [0, 12]);
      b.write((upper ? letter.toUpperCase() : letter) * int.parse(count));
    }
    for (var s = r.nextInt(4); s > 0; s--) {
      b.write(pick(r, _kernSignifiers));
    }
  }
  return b.toString();
}

String _kernInterpretation(math.Random r) => pick(r, <String>[
  '*clefG2',
  '*clefF4',
  '*clefC3',
  '*clefGv2',
  '*clefX',
  '*clefTAB',
  '*clefQ9',
  '*k[f#c#]',
  '*k[b-e-a-d-g-c-f-]',
  '*k[]',
  '*k[f#c#g#d#a#e#b#x]',
  '*G:',
  '*e-:',
  '*d:dor',
  '*M4/4',
  '*M3/8',
  '*M2+3/8',
  '*M0/0',
  '*MX',
  '*M99999/1',
  '*met(c)',
  '*met(c|)',
  '*MM120',
  '*MM0',
  '*MMNaN',
  '*MM1e308',
  '*I"Piano',
  "*I'Pno.",
  '*Ipiano',
  '*ITrd1c2',
  '*ITrd-99c999',
  '*staff1',
  '*staff2',
  '*staff99999',
  '*part1',
  '*part2',
  '*>A',
  '*>A1',
  '*>B2',
  '*>[A,A1,A,A2]',
  '*8va',
  '*X8va',
  '*8ba',
  '*15ma',
  '*above',
  '*below',
  '*Xbelow',
  '*voice2',
  '*voice999',
  '*stria6',
  '*',
  '*tuplet',
]);

String _kernBarline(math.Random r, int n) => pick(r, <String>[
  '=$n',
  '=$n-',
  '=',
  '==',
  '=$n||',
  '=$n:|!',
  '=$n!|:',
  '=$n:|!|:',
  '=$n.',
  "=$n'",
  '=-',
  '=99999999999',
  '=:!!:',
  '=$n|',
]);

/// A random Humdrum document: **kern spines with annotation spines, and a
/// grammar of spine manipulators that is usually balanced and sometimes
/// not (a lone `*v`, a `*x` with no partner, a `*+` with no `**` after it,
/// a split that never joins, a record with the wrong number of fields).
String generateKern(math.Random r) {
  final b = StringBuffer();
  if (r.nextInt(3) > 0) {
    b.writeln('!!!COM: Fuzz ${r.nextInt(99)}');
    b.writeln('!!!OTL: ${pick(r, ['T', '', 'x\\ny', ':::'])}');
  }
  if (r.nextInt(4) == 0) {
    b.writeln(
      '!!!system-decoration: ${pick(r, ['[(s1,s2)]', '{s1}s2', 's9[', '((((s1', ''])}',
    );
  }
  if (r.nextInt(6) == 0) {
    b.writeln('!!!RDF**kern: i = editorial accidental, paren');
  }
  // Spines: each kern spine maybe followed by annotation spines.
  final ex = <String>[];
  for (var k = 0, n = 1 + r.nextInt(3); k < n; k++) {
    ex.add('**kern');
    if (r.nextInt(3) == 0) ex.add('**dynam');
    if (r.nextInt(3) == 0) ex.add(pick(r, ['**text', '**silbe']));
    if (r.nextInt(8) == 0) {
      ex.add(pick(r, ['**mxhm', '**harm', '**recip', '**foo']));
    }
  }
  var columns = List<String>.of(ex);
  b.writeln(columns.join('\t'));
  String line(String Function(int c, String ex) f) =>
      [for (var c = 0; c < columns.length; c++) f(c, columns[c])].join('\t');
  for (var i = 0, n = r.nextInt(3); i < n; i++) {
    b.writeln(line((c, e) => e == '**kern' ? _kernInterpretation(r) : '*'));
  }
  var bar = 1;
  for (var record = 0, n = 4 + r.nextInt(40); record < n; record++) {
    if (columns.isEmpty) break;
    final roll = r.nextInt(100);
    if (roll < 10) {
      b.writeln(line((c, e) => _kernBarline(r, bar)));
      bar++;
    } else if (roll < 22) {
      // Manipulators: usually legal on one column, sometimes not.
      final c = r.nextInt(columns.length);
      final op = _v(r, ['*^', '*v', '*x', '*+'], ['*-'], ['*v*', '**kern']);
      final tokens = [for (var i = 0; i < columns.length; i++) '*'];
      final next = List<String>.of(columns);
      switch (op) {
        case '*^':
          tokens[c] = '*^';
          next.insert(c, columns[c]);
        case '*v':
          if (c + 1 < columns.length && r.nextInt(5) > 0) {
            tokens[c] = '*v';
            tokens[c + 1] = '*v';
            next.removeAt(c + 1);
          } else {
            tokens[c] = '*v'; // a lone join
          }
        case '*x':
          tokens[c] = '*x';
          if (c + 1 < columns.length && r.nextBool()) {
            tokens[c + 1] = '*x';
            final t = next[c];
            next[c] = next[c + 1];
            next[c + 1] = t;
          }
        case '*+':
          tokens[c] = '*+';
          next.insert(c + 1, '**kern');
        case '*-':
          tokens[c] = '*-';
          next.removeAt(c);
        default:
          tokens[c] = op;
      }
      b.writeln(tokens.join('\t'));
      columns = next;
      if (op == '*+' && r.nextInt(4) > 0) {
        b.writeln(
          [
            for (var i = 0; i < columns.length; i++)
              i == c + 1 ? pick(r, ['**kern', '**dynam', '**text']) : '*',
          ].join('\t'),
        );
      }
    } else if (roll < 28) {
      b.writeln(line((c, e) => e == '**kern' ? _kernInterpretation(r) : '*'));
    } else if (roll < 33) {
      b.writeln(
        line(
          (c, e) => pick(r, [
            '!',
            '!LO:TX:a:t=dolce',
            '!LO:NM:tup=${_v(r, [3, 6], [0], [999999])}/2:e=${_v(r, [3], [0], [99999999])}',
            '!LO:TX:t=',
          ]),
        ),
      );
    } else if (roll < 35) {
      b.writeln(pick(r, ['!! comment', '!!!OPR: x', '!!!:', '']));
    } else {
      b.writeln(
        line((c, e) {
          if (r.nextInt(3) == 0) return '.';
          return switch (e) {
            '**kern' => _kernToken(r),
            '**dynam' => pick(r, ['p', 'ff', '<', '>', '[', ']', 'sfz', 'x y']),
            '**text' ||
            '**silbe' => pick(r, ['la', 'la-', '-la', '-la-', '_', '\\*']),
            _ => pick(r, ['C', 'I', 'V7', '.']),
          };
        }),
      );
    }
    // Sometimes a record with the wrong number of fields.
    if (r.nextInt(40) == 0) {
      b.writeln(['.', '.', '.', '.', '.'].take(1 + r.nextInt(5)).join('\t'));
    }
  }
  if (r.nextInt(4) > 0) {
    b.writeln(line((c, e) => '=='));
    b.writeln(line((c, e) => '*-'));
  }
  return b.toString();
}

// --------------------------------------------------------------- lilypond

const _lyNotes = <String>[
  'c',
  'd',
  'e',
  'f',
  'g',
  'a',
  'b',
  'cis',
  'ees',
  'fis',
  'bes',
  'aes',
  'gisis',
  'deses',
  'eih',
  'beh',
  'r',
  's',
  'R',
  'q',
];

String _lyEvent(math.Random r) {
  final b = StringBuffer();
  if (r.nextInt(6) == 0) {
    b.write('<');
    for (var i = 0, n = 1 + r.nextInt(4); i < n; i++) {
      b.write(
        '${pick(r, _lyNotes.sublist(0, 15))}'
        "${pick(r, ['', "'", "''", ',', '!', '?'])} ",
      );
    }
    b.write('>');
  } else {
    b.write(pick(r, _lyNotes));
    b.write(pick(r, ['', '', "'", "''", ',', ',,', '!', '?', "='"]));
  }
  b.write(
    _v(
      r,
      ['', '', '4', '8', '16', '2', '4.', '8.', '1'],
      ['\\breve', '\\longa', '\\maxima', '2048', '4*3/2', '1*0'],
      ['3', '0', '4*99999', '8.........'],
    ),
  );
  for (var i = 0, n = r.nextInt(3); i < n; i++) {
    b.write(
      pick(r, [
        '~',
        '(',
        ')',
        '[',
        ']',
        '\\(',
        '\\)',
        '-.',
        '->',
        '^\\fermata',
        '_\\trill',
        '\\p',
        '\\ff',
        '\\<',
        '\\>',
        '\\!',
        ':32',
        '-"txt"',
        '^\\markup { \\italic "x" }',
        '\\=2(',
        '\\=2)',
        '\\5',
        '\\arpeggio',
      ]),
    );
  }
  return b.toString();
}

/// A random LilyPond file: nested `{ }` and `<< >>`, contexts, relative
/// and transposed music, repeats, tuplets, grace notes, lyrics and
/// variables, some of which refer to each other. Nesting is bounded so the
/// document stays small; the importer must bound the rest.
String generateLilyPond(math.Random r) {
  final b = StringBuffer('\\version "2.24.0"\n');
  if (r.nextBool()) b.writeln('\\header { title = "T" composer = "C" }');
  final names = <String>[];
  String music(int depth) {
    if (depth <= 0 || r.nextInt(4) == 0) {
      final m = StringBuffer('{ ');
      for (var i = 0, n = 1 + r.nextInt(8); i < n; i++) {
        m.write('${_lyEvent(r)} ');
        if (r.nextInt(6) == 0) m.write('| ');
      }
      m.write('}');
      return m.toString();
    }
    String inner() => music(depth - 1);
    return switch (r.nextInt(18)) {
      0 => '{ ${inner()} ${inner()} }',
      1 => '<< ${inner()} ${inner()} >>',
      2 => '<< ${inner()} \\\\ ${inner()} >>',
      3 => "\\relative ${pick(r, ["c'", 'c', "f''", ''])} ${inner()}",
      4 => '\\transpose c ${pick(r, ['d', 'bes,', "fis'"])} ${inner()}',
      5 => '\\fixed c\' ${inner()}',
      6 => '\\tuplet ${pick(r, ['3/2', '5/4', '2/3', '7/1'])} ${inner()}',
      7 => '\\grace ${inner()}',
      8 =>
        '\\repeat ${pick(r, ['volta', 'unfold', 'percent'])} '
            '${_v(r, [2, 3], [1, 0], [65536])} ${inner()}'
            '${r.nextBool() ? ' \\alternative { ${inner()} ${inner()} }' : ''}',
      9 => '\\new Staff ${inner()}',
      10 => '\\new Voice = "v${r.nextInt(3)}" ${inner()}',
      11 =>
        '<< \\new Voice = "w" ${inner()} \\new Lyrics \\lyricsto "w" '
            '{ la -- la __ _ "x" } >>',
      12 =>
        '\\new PianoStaff << \\new Staff ${inner()} \\new Staff ${inner()} >>',
      13 => names.isEmpty ? inner() : '{ \\${pick(r, names)} ${inner()} }',
      14 =>
        '{ \\clef ${pick(r, ['bass', '"treble_8"', 'alto', 'tab'])} '
            '\\key ${pick(r, ['g', 'bes', 'fis'])} \\${pick(r, ['major', 'minor', 'dorian'])} '
            '\\time ${_v(r, ['3/4', '6/8', '4/4'], ['1/1', '7/16'], ['0/4', '3/5'])} '
            '\\partial ${pick(r, ['4', '8.', '2'])} ${inner()} }',
      15 => '{ ${inner()} \\addlyrics { a b c d } }',
      16 => '\\new ChordNames \\chordmode { c2:m7 f:maj7/a g1:7 }',
      _ =>
        '{ \\tempo "Allegro" 4 = 120 \\mark \\default ${inner()} \\bar "|." }',
    };
  }

  for (var i = 0, n = r.nextInt(4); i < n; i++) {
    final name = 'var${String.fromCharCode(0x61 + i)}';
    b.writeln('$name = ${music(2)}');
    names.add(name);
    if (r.nextInt(5) == 0) {
      // A variable that refers to itself: its old value.
      b.writeln('$name = { \\$name \\$name }');
    }
  }
  b.writeln('\\score { ${music(4)} \\layout { } }');
  return b.toString();
}
