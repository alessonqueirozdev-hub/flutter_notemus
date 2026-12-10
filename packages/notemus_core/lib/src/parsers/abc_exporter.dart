// lib/src/parsers/abc_exporter.dart
// ABC 2.1 export of the Notemus model.
//
// Written from the ABC 2.1 standard (abcnotation.com/wiki/abc:standard:v2.1).
// No code from any ABC implementation was used.

import '../../core/core.dart';
import 'abc_common.dart';

/// Writes the Notemus model as ABC 2.1.
///
/// `AbcParser.scoreFromAbc` reads the output back to the same model for
/// everything ABC can say (see [notExported]). Every staff becomes one ABC
/// voice per model voice, grouped on its staff with `%%score`; lyrics are
/// `w:` lines; system breaks are `$` with `I:linebreak $`, so lines can be
/// wrapped freely.
///
/// What ABC 2.1 has no syntax for and the round trip still needs is written
/// as stylesheet directives (`%%notemus-voice`, `%%notemus-group`, ...) and
/// `[I:notemus-bar ...]` instructions, which other ABC programs ignore as the
/// standard asks them to, plus a few decorations outside the standard list
/// (`!marcato!`, `!portato!`, `!sfp!`, ...), listed in [notExported].
///
/// ```dart
/// final abc = AbcExporter.scoreToAbc(score);
/// final back = AbcParser.scoreFromAbc(abc);
/// ```
class AbcExporter {
  AbcExporter._();

  /// The unit note length every exported tune declares.
  static final AbcFraction unitLength = AbcFraction(1, 8);

  /// What the model can hold and the exporter does not write, or writes in a
  /// form the importer reads back differently. Kept in sync with the code and
  /// with the README.
  static const List<String> notExported = <String>[
    'Barline elements in the middle of a bar, and bar lines in any voice but '
        'the first of a staff (bar lines ABC has no symbol for are kept with '
        '[I:notemus-bar left=... right=...])',
    'Volta ends: ABC ends an ending at the next repeat, double or final bar '
        'line, so an ending stopped elsewhere comes back stopped there',
    'Accidentals: an alteration that differs from the key and the bar without '
        'a printed accidental (a tie across voices, say) comes back with one',
    'Note.accidentalParenthesis, Note.alternatePitch, Note.dynamicElement, '
        'Note.techniques, tablature fields, and a chord whose notes sit on '
        'different staves (Note.crossStaffMove is written as !xstaff+1!)',
    'Slur numbers: ABC nests slurs, so they are numbered again on import',
    'Ties and accidentals between two voices: ABC keeps both per voice',
    'Beams that continue across a bar line',
    'Ornament.text, Ornament.alternatePitch and Ornament.above',
    'Overlapping (not nested) slurs, slurs on rests and slur numbers beyond '
        'the order ABC nests them in',
    'Beam types that do not form a group of two or more flagged notes',
    'Lyric syllables whose hyphenation disagrees with their neighbours, and '
        'Syllable.italic',
    'MusicText types other than expression, rehearsal and chord (written as '
        'an annotation), font settings, and rehearsal marks containing "]"',
    'ChordSymbol.offset (written at the start of the note), visible, '
        'kindText spellings ABC reads differently, and chordShape',
    'TempoMark.showMetronome, a dotted beat unit, MetronomeMark',
    'Dynamic.customText and DynamicType.custom; hairpin and octave-line ends',
    'Breath types other than the comma',
    'Clef.staffPosition and the tablature clefs (written as clef=tab)',
    'KeySignature.previousCount; keys beyond seven sharps or flats',
    'A staff with no opening key or meter while the first staff has one',
    'Staff.transposition.diatonic (ABC transpose= is in semitones), '
        'Staff.tabTuning and Staff.capo',
    'Voice.name, forcedStemDirection, horizontalOffset and color',
    'Measure.autoBeaming, beamingMode and manualBeamGroups',
    'Score.metadata (other than the abc.* entries the importer fills), '
        'pageLayout, meiHeader and scoreDefinition',
    'Score.subtitle without a title',
    'FiguredBass, Line, Cluster, AdvancedSlur, Beam, Articulation and '
        'Ornament elements standing on their own, and mensural, neume and '
        'tablature-only elements',
    'Nested tuplets are written, but other ABC programs may count their notes '
        'differently',
  ];

  /// Writes [score] as one ABC tune with reference number [referenceNumber].
  ///
  /// Pass [warnings] to receive a line for each element that could not be
  /// written.
  static String scoreToAbc(
    Score score, {
    int referenceNumber = 1,
    List<String>? warnings,
  }) => _AbcWriter(score, referenceNumber, warnings).write();

  /// Writes a single [Staff] as a one-staff tune.
  static String staffToAbc(
    Staff staff, {
    int referenceNumber = 1,
    List<String>? warnings,
  }) => scoreToAbc(
    Score.singleStaff(staff),
    referenceNumber: referenceNumber,
    warnings: warnings,
  );

  /// Writes several scores as one ABC file, numbered `X:1`, `X:2`, ...
  static String scoresToAbc(List<Score> scores, {List<String>? warnings}) {
    final tunes = <String>[
      for (var i = 0; i < scores.length; i++)
        scoreToAbc(scores[i], referenceNumber: i + 1, warnings: warnings),
    ];
    return tunes.join('\n');
  }
}

// ------------------------------------------------------------------ data

bool _isEvent(MusicalElement e) =>
    e is Note || e is Rest || e is Chord || e is Space;

bool _isGrace(MusicalElement e) =>
    (e is Note && e.isGraceNote) ||
    (e is Chord && e.notes.isNotEmpty && e.notes.every((n) => n.isGraceNote));

bool _isStaffElement(MusicalElement e) =>
    e is Clef || e is KeySignature || e is TimeSignature;

/// One ABC voice: a model voice number of one staff.
class _AbcVoice {
  _AbcVoice(this.staffIndex, this.number, this.id);
  final int staffIndex;
  final int number;
  final String id;
  bool primary = false;

  // Writing state.
  late Map<String, double> keyAlters;
  final Map<String, double> barAlters = {};
  List<(Pitch, bool)> lastTones = const [];
  bool hairpinOpen = false;
  OctaveType? octaveOpen;
  bool trillOpen = false;
  final Map<int, bool> verseHyphen = {};
}

class _AbcWriter {
  _AbcWriter(this.score, this.referenceNumber, this.warnings);

  final Score score;
  final int referenceNumber;
  final List<String>? warnings;

  late final List<Staff> staves = score.allStaves;
  final List<List<_AbcVoice>> voicesByStaff = [];
  final StringBuffer out = StringBuffer();

  int currentStaff = 0;
  int currentMeasure = 0;

  void warn(String message) => warnings?.add(
    'Staff ${currentStaff + 1}, measure ${currentMeasure + 1}: $message',
  );

  // ---------------------------------------------------------- structure

  /// The element list of each voice of [measure]: the measure's own
  /// elements lead the lowest voice, which is where importers hoist them
  /// from.
  static Map<int, List<MusicalElement>> voicesOf(Measure measure) {
    if (measure is MultiVoiceMeasure && measure.voices.isNotEmpty) {
      final voices = measure.sortedVoices;
      return {
        for (var i = 0; i < voices.length; i++)
          voices[i].number: [
            if (i == 0) ...measure.elements,
            ...voices[i].elements,
          ],
      };
    }
    return {1: List<MusicalElement>.of(measure.elements)};
  }

  String write() {
    if (staves.isEmpty) {
      return 'X:$referenceNumber\n${_titleLines()}L:1/8\nK:C\nx8|\n';
    }
    // Voices per staff.
    var total = 0;
    for (var s = 0; s < staves.length; s++) {
      final numbers = <int>{};
      for (final measure in staves[s].measures) {
        numbers.addAll(voicesOf(measure).keys);
      }
      if (numbers.isEmpty) numbers.add(1);
      final sorted = numbers.toList()..sort();
      total += sorted.length;
      voicesByStaff.add([
        for (final n in sorted)
          _AbcVoice(s, n, sorted.length == 1 ? 'S${s + 1}' : 'S${s + 1}V$n'),
      ]);
      voicesByStaff.last.first.primary = true;
    }
    final allVoices = [for (final l in voicesByStaff) ...l];
    final needsVoiceLines =
        total > 1 ||
        staves.any(
          (s) =>
              s.name != null ||
              s.abbreviation != null ||
              s.lineCount != 5 ||
              (s.transposition?.semitones ?? 0) != 0,
        );

    out.write('X:$referenceNumber\n');
    out.write(_titleLines());
    for (final line in (score.composer ?? '').split('\n')) {
      if (score.composer != null) out.write('C:${abcEscapeText(line)}\n');
    }
    if (score.lyricist != null) {
      out.write('%%notemus-lyricist ${abcEscapeText(score.lyricist!)}\n');
    }
    if (score.arranger != null) {
      out.write('%%notemus-arranger ${abcEscapeText(score.arranger!)}\n');
    }
    if (score.copyright != null) {
      for (final line in score.copyright!.split('\n')) {
        out.write('%%abc-copyright ${abcEscapeText(line)}\n');
      }
    }
    for (final entry in score.metadata.entries) {
      final m = RegExp(r'^abc\.([A-Za-z])$').firstMatch(entry.key);
      if (m == null || entry.value is! String) continue;
      final field = m.group(1)!;
      if (!'OABDFGHNRSZW'.contains(field)) continue;
      for (final line in (entry.value as String).split('\n')) {
        if (field != 'W') out.write('$field:${abcEscapeText(line)}\n');
      }
    }
    final allNull = staves.every(
      (s) => s.measures.every((m) => m.number == null),
    );
    if (allNull) out.write('%%notemus-unnumbered\n');
    if (total > 1) out.write('%%score ${_scoreSpec()}\n');
    for (final v in allVoices) {
      final position = voicesByStaff[v.staffIndex].indexOf(v) + 1;
      if (v.number != position) {
        out.write('%%notemus-voice ${v.id} ${v.number}\n');
      }
    }
    _groupDirectives(total > 1);
    out.write('I:linebreak \$\n');
    out.write('L:1/8\n');

    // Opening clef/key/meter of each staff.
    final openings = [for (var s = 0; s < staves.length; s++) _opening(s)];
    final firstMeter = openings.first.meter;
    if (firstMeter != null) out.write('M:${_meterToken(firstMeter)}\n');
    if (needsVoiceLines) {
      for (final v in allVoices) {
        out.write('V:${v.id}${_voiceParams(v, openings[v.staffIndex])}\n');
      }
    }
    final firstKey = openings.first.key;
    final firstClef = openings.first.clef?.clefType ?? ClefType.treble;
    final clef = needsVoiceLines || firstClef == ClefType.treble
        ? ''
        : ' clef=${abcClefFor(firstClef).name}';
    out.write('K:${firstKey == null ? 'none' : _keyToken(firstKey)}$clef\n');

    // The body, in chunks of bars that share a line.
    final measureCount = staves.fold<int>(
      0,
      (m, s) => s.measures.length > m ? s.measures.length : m,
    );
    for (final v in allVoices) {
      final opening = openings[v.staffIndex];
      v.keyAlters = abcKeyAlters(opening.key?.count ?? 0);
    }
    var start = 0;
    while (start < measureCount) {
      var end = start + 1;
      while (end < measureCount &&
          end - start < 6 &&
          !_breakBefore(end).isBreak) {
        end++;
      }
      final pageNext =
          end < measureCount && _breakBefore(end) == MeasureBreak.page;
      final systemNext = end < measureCount && _breakBefore(end).isBreak;
      for (final v in allVoices) {
        if (needsVoiceLines) out.write('V:${v.id}\n');
        final lyrics = <_LyricSlot>[];
        final line = StringBuffer();
        for (var m = start; m < end; m++) {
          _writeMeasure(line, v, m, openings, lyrics);
        }
        if (end == measureCount) _closeSpanners(line, v);
        if (systemNext) line.write(r'$');
        out.write('${_tidy(line.toString())}\n');
        _writeLyrics(v, lyrics);
      }
      if (pageNext) out.write('%%newpage\n');
      start = end;
    }
    return out.toString();
  }

  /// Collapses runs of spaces outside quoted strings: the reader treats any
  /// run as one beam break.
  static String _tidy(String line) {
    final b = StringBuffer();
    var quoted = false;
    var lastSpace = true;
    for (var i = 0; i < line.length; i++) {
      final c = line[i];
      if (c == '"' && (i == 0 || line[i - 1] != '\\')) quoted = !quoted;
      if (c == ' ' && !quoted) {
        if (lastSpace) continue;
        lastSpace = true;
      } else {
        lastSpace = false;
      }
      b.write(c);
    }
    return b.toString().trimRight();
  }

  String _titleLines() {
    final b = StringBuffer();
    if (score.title != null) {
      for (final line in score.title!.split('\n').take(1)) {
        b.write('T:${abcEscapeText(line)}\n');
      }
      if (score.subtitle != null) {
        b.write('T:${abcEscapeText(score.subtitle!)}\n');
      }
    } else {
      // An empty T: keeps ABC readers that want a title quiet; the importer
      // reads it as no title.
      b.write('T:\n');
      if (score.subtitle != null) {
        warnings?.add('Score: a subtitle without a title is not written.');
      }
    }
    return b.toString();
  }

  MeasureBreak _breakBefore(int m) {
    var result = MeasureBreak.none;
    for (final staff in staves) {
      if (m < staff.measures.length) {
        final b = staff.measures[m].breakBefore;
        if (b.index > result.index) result = b;
      }
    }
    return result;
  }

  String _scoreSpec() {
    final parts = <String>[];
    var staffIndex = 0;
    for (final group in score.staffGroups) {
      final tokens = <String>[];
      for (var i = 0; i < group.staves.length; i++) {
        final voices = voicesByStaff[staffIndex++];
        tokens.add(
          voices.length == 1
              ? voices.first.id
              : '(${voices.map((v) => v.id).join(' ')})',
        );
      }
      final joined = tokens.join(group.connectBarlines ? ' | ' : ' ');
      switch (group.bracket) {
        case BracketType.brace:
          parts.add('{$joined}');
        case BracketType.bracket || BracketType.line:
          parts.add('[$joined]');
        case BracketType.none:
          parts.add(group.staves.length == 1 ? joined : '[$joined]');
      }
    }
    return parts.join(' ');
  }

  void _groupDirectives(bool withScore) {
    for (var i = 0; i < score.staffGroups.length; i++) {
      final group = score.staffGroups[i];
      final params = <String>[];
      if (group.name != null) {
        params.add('name="${abcEscapeParam(group.name!)}"');
      }
      if (group.abbreviation != null) {
        params.add('abbr="${abcEscapeParam(group.abbreviation!)}"');
      }
      if (group.bracket == BracketType.line) params.add('bracket=line');
      if (group.bracket == BracketType.none && group.staves.length > 1) {
        params.add('bracket=none');
      }
      // What the importer infers: bars joined when the group writes "|",
      // which only braces and brackets do; a lone staff never.
      final inferred =
          withScore &&
          group.connectBarlines &&
          (group.bracket != BracketType.none || group.staves.length > 1);
      if (group.connectBarlines != inferred) {
        params.add('connect=${group.connectBarlines ? 'yes' : 'no'}');
      }
      if (params.isNotEmpty) {
        out.write('%%notemus-group ${i + 1} ${params.join(' ')}\n');
      }
    }
  }

  ({Clef? clef, KeySignature? key, TimeSignature? meter}) _opening(int s) {
    final staff = staves[s];
    if (staff.measures.isEmpty) return (clef: null, key: null, meter: null);
    final first = staff.measures.first;
    final elements = voicesOf(first).values.first;
    Clef? clef;
    KeySignature? key;
    TimeSignature? meter;
    for (final e in elements) {
      if (_isEvent(e) || e is Tuplet) break;
      if (e is Clef && clef == null) clef = e;
      if (e is KeySignature && key == null) key = e;
      if (e is TimeSignature && meter == null) meter = e;
    }
    return (clef: clef, key: key, meter: meter);
  }

  String _voiceParams(
    _AbcVoice v,
    ({Clef? clef, KeySignature? key, TimeSignature? meter}) opening,
  ) {
    final staff = staves[v.staffIndex];
    final clefType = opening.clef?.clefType ?? ClefType.treble;
    final params = <String>[
      if (clefType != ClefType.treble) 'clef=${abcClefFor(clefType).name}',
    ];
    if (v.primary) {
      if (staff.name != null) {
        params.add('name="${abcEscapeParam(staff.name!)}"');
      }
      if (staff.abbreviation != null) {
        params.add('snm="${abcEscapeParam(staff.abbreviation!)}"');
      }
      if (staff.lineCount != 5) params.add('stafflines=${staff.lineCount}');
      final t = staff.transposition;
      if (t != null && t.semitones != 0) {
        params.add('transpose=${t.semitones}');
      }
    }
    return params.isEmpty ? '' : ' ${params.join(' ')}';
  }

  // ------------------------------------------------------------ tokens

  static String _keyToken(KeySignature key) {
    if (key.mode == KeyMode.none && key.count == 0) return 'none';
    final mode = key.mode == KeyMode.none ? null : key.mode;
    return abcTonicFor(key.count.clamp(-7, 7), mode) + abcModeSuffix(mode);
  }

  static String _meterToken(TimeSignature t) {
    if (t.isFreeTime) return 'none';
    if (t.isAdditive) {
      return '${t.additiveGroups!.map((g) => g.numerator).join('+')}/${t.denominator}';
    }
    if (t.displayCommonTimeSignatureGlyphs) {
      if (t.numerator == 4 && t.denominator == 4) return 'C';
      if (t.numerator == 2 && t.denominator == 2) return 'C|';
    }
    return '${t.numerator}/${t.denominator}';
  }

  /// `2`, `/`, `3/2`: [length] whole notes in units of `L:1/8`.
  static String lengthToken(AbcFraction length) {
    final units = length / AbcExporter.unitLength;
    final n = units.numerator;
    final d = units.denominator;
    if (d == 1) return n == 1 ? '' : '$n';
    if (n == 1 && d == 2) return '/';
    if (n == 1) return '/$d';
    return '$n/$d';
  }

  static String _beatToken(DurationType type) {
    final l = abcTypeLength(type);
    return '${l.numerator}/${l.denominator}';
  }

  static String _accidentalToken(double alter) {
    if (alter == 0) return '=';
    if (alter == 1) return '^';
    if (alter == -1) return '_';
    if (alter == 2) return '^^';
    if (alter == -2) return '__';
    final sign = alter > 0 ? '^' : '_';
    final a = alter.abs();
    if (a == 0.5) return '$sign/';
    // Quarter-tone steps and other fractions, to the nearest 1/100.
    final hundredths = (a * 100).round();
    final f = AbcFraction(hundredths, 100);
    return '$sign${f.numerator}/${f.denominator}';
  }

  static String _letter(String step, int octave) {
    if (octave >= 5) return step.toLowerCase() + "'" * (octave - 5);
    return step + ',' * (4 - octave);
  }

  // ------------------------------------------------------------ measures

  void _writeMeasure(
    StringBuffer line,
    _AbcVoice v,
    int m,
    List<({Clef? clef, KeySignature? key, TimeSignature? meter})> openings,
    List<_LyricSlot> lyrics,
  ) {
    currentStaff = v.staffIndex;
    currentMeasure = m;
    final staff = staves[v.staffIndex];
    v.barAlters.clear();
    if (m >= staff.measures.length) {
      line.write('x8 | ');
      v.lastTones = const [];
      return;
    }
    final measure = staff.measures[m];
    final byVoice = voicesOf(measure);
    final mine = byVoice[v.number];
    final bars = _barsOf(measure, m, staff);

    // Left bar line of the first bar.
    if (m == 0 && bars.left == BarlineType.repeatForward) line.write('|: ');
    if (bars.volta != null) {
      final volta = bars.volta!;
      final label = volta.label;
      if (label == null) {
        line.write('[${volta.number} ');
      } else if (RegExp(r'^[0-9][0-9,\-]*$').hasMatch(label) &&
          label.startsWith('${volta.number}')) {
        line.write('[$label ');
      } else {
        line.write('["${abcEscapeText(label)}" ');
      }
    }
    if (v.primary) _barInstructions(line, staff, m);

    final opening = openings[v.staffIndex];
    var skipOpening = m == 0;
    // A voice that is not the lowest of the staff only mirrors the staff's
    // clef, key and meter changes, so that its notes are read right.
    final lowest = byVoice.keys.reduce((a, b) => a < b ? a : b);
    if (mine == null) {
      // The voice sits this bar out: mirror the staff changes, then an
      // invisible rest that keeps the voices aligned.
      for (final e in byVoice[lowest]!) {
        if (_isStaffElement(e) && !(m == 0 && _isOpening(e, opening))) {
          _writeStaffElement(line, v, e);
        }
      }
      line.write('x${lengthToken(_fillerLength(measure, byVoice))} ');
      v.lastTones = const [];
    } else {
      if (v.number != lowest) {
        for (final e in byVoice[lowest]!) {
          if (_isStaffElement(e) && !(m == 0 && _isOpening(e, opening))) {
            _writeStaffElement(line, v, e);
          }
        }
      }
      final elements = mine.where((e) {
        if (e is Barline) return false;
        if (e is VoltaBracket) return false;
        if (skipOpening && _isOpening(e, opening)) return false;
        return true;
      }).toList();
      final hasEvents = elements.any((e) => _isEvent(e) || e is Tuplet);
      _writeSequence(line, v, elements, lyrics);
      if (!hasEvents) line.write('y ');
      for (final e in mine) {
        if (e is Barline && !_isEdgeBarline(mine, e)) {
          warn('a bar line inside a bar (${e.type.name}) is not written.');
        }
      }
    }
    if (m == staff.measures.length - 1) _closeSpanners(line, v);
    line.write('${_separator(staff, m)} ');
  }

  bool _isOpening(
    MusicalElement e,
    ({Clef? clef, KeySignature? key, TimeSignature? meter}) opening,
  ) =>
      identical(e, opening.clef) ||
      identical(e, opening.key) ||
      identical(e, opening.meter);

  bool _isEdgeBarline(List<MusicalElement> list, Barline b) {
    final index = list.indexOf(b);
    final first = list.indexWhere((e) => _isEvent(e) || e is Tuplet);
    final last = list.lastIndexWhere((e) => _isEvent(e) || e is Tuplet);
    return first < 0 || index < first || index > last;
  }

  AbcFraction _fillerLength(
    Measure measure,
    Map<int, List<MusicalElement>> byVoice,
  ) {
    var best = AbcFraction.zero;
    for (final list in byVoice.values) {
      final l = _lengthOf(list);
      if (l > best) best = l;
    }
    if (best.isZero) {
      final meter = _meterOf(measure);
      if (meter != null && !meter.isFreeTime) {
        return AbcFraction(meter.numerator, meter.denominator);
      }
      return AbcExporter.unitLength;
    }
    // The filler is dropped on import, so its length only has to keep other
    // readers in step: rounded to 1/128, which every ABC reader accepts
    // (a tuplet-scaled 7/24 is not a length Verovio can read).
    final k = (best.toDouble() * 128).round();
    return AbcFraction(k < 1 ? 1 : k, 128);
  }

  TimeSignature? _meterOf(Measure measure) {
    for (final e in measure.allElements) {
      if (e is TimeSignature) return e;
    }
    return null;
  }

  AbcFraction _lengthOf(List<MusicalElement> list) {
    var total = AbcFraction.zero;
    for (final e in list) {
      if (e is Tuplet) {
        if (e.actualNotes > 0) {
          total =
              total +
              _lengthOf(e.elements) * AbcFraction(e.normalNotes, e.actualNotes);
        }
      } else if (_isEvent(e) && !_isGrace(e)) {
        total = total + abcDurationLength(_durationOf(e));
      }
    }
    return total;
  }

  MusicDuration _durationOf(MusicalElement e) => switch (e) {
    Note(:final duration) => duration,
    Rest(:final duration) => duration,
    Chord(:final duration) => duration,
    Space(:final duration) => duration,
    _ => const MusicDuration(DurationType.quarter),
  };

  /// The bar lines around bar [m] of [staff], from its voices.
  ({
    BarlineType? left,
    BarlineType? right,
    ({int number, String? label})? volta,
  })
  _barsOf(Measure measure, int m, Staff staff) {
    BarlineType? left;
    BarlineType? right;
    ({int number, String? label})? volta;
    for (final list in voicesOf(measure).values) {
      final first = list.indexWhere((e) => _isEvent(e) || e is Tuplet);
      final last = list.lastIndexWhere((e) => _isEvent(e) || e is Tuplet);
      var sawLeft = false;
      for (var i = 0; i < list.length; i++) {
        final e = list[i];
        final bool atStart;
        if (first < 0) {
          // A voice with no events: a forward repeat or an ending start opens
          // the bar, anything else closes it.
          atStart =
              (e is Barline && e.type == BarlineType.repeatForward) ||
              (e is VoltaBracket && (sawLeft || i == 0 || e.hasOpenEnd));
        } else {
          atStart = i < first;
          if (i > first && i < last) continue;
        }
        if (e is Barline) {
          if (atStart) {
            left ??= e.type;
            sawLeft = true;
          } else {
            right ??= e.type;
          }
        } else if (e is VoltaBracket && atStart) {
          volta ??= (number: e.number, label: e.label);
        }
      }
    }
    return (left: left, right: right, volta: volta);
  }

  String _separator(Staff staff, int m) {
    final here = _barsOf(staff.measures[m], m, staff);
    final next = m + 1 < staff.measures.length
        ? _barsOf(staff.measures[m + 1], m + 1, staff)
        : null;
    final r = here.right;
    final forward = next?.left == BarlineType.repeatForward;
    if (forward) {
      return switch (r) {
        BarlineType.repeatBackward || BarlineType.repeatBoth => ':|:',
        BarlineType.double || BarlineType.lightLight => '||:',
        BarlineType.heavyLight => '[|:',
        _ => '|:',
      };
    }
    return switch (r) {
      BarlineType.double || BarlineType.lightLight => '||',
      BarlineType.final_ || BarlineType.lightHeavy => '|]',
      BarlineType.heavyLight => '[|',
      BarlineType.dashed => '.|',
      BarlineType.none => '[|]',
      BarlineType.repeatBackward => ':|',
      BarlineType.repeatBoth => '::',
      BarlineType.repeatForward => '|',
      _ => '|',
    };
  }

  void _barInstructions(StringBuffer line, Staff staff, int m) {
    final measure = staff.measures[m];
    final flags = <String>[];
    // Implicit/irregular flags, against what the importer infers: only a
    // short first bar is a pickup.
    final inferredImplicit = m == 0 && _isShortFirstBar(staff);
    if (measure.isImplicit && !inferredImplicit) flags.add('implicit');
    if (!measure.isImplicit && measure.isIrregular) flags.add('irregular');
    if (!measure.isImplicit && !measure.isIrregular && inferredImplicit) {
      flags.add('regular');
    }
    final allNull = staves.every(
      (s) => s.measures.every((x) => x.number == null),
    );
    if (!allNull) {
      int? last = 0;
      for (var i = 0; i < m; i++) {
        final n = staff.measures[i].number;
        if (n != null) last = n;
      }
      final expected = measure.isImplicit ? last : (last ?? 0) + 1;
      if (measure.number == null) {
        flags.add('unnumbered');
      } else if (measure.number != expected) {
        line.write('[I:setbarnb ${measure.number}] ');
      }
    } else if (measure.number != null) {
      line.write('[I:setbarnb ${measure.number}] ');
    }
    // Bar lines the separators cannot spell.
    final bars = _barsOf(measure, m, staff);
    if (bars.left != null && bars.left != BarlineType.repeatForward) {
      flags.add('left=${bars.left!.name}');
    }
    const spelled = {
      BarlineType.double,
      BarlineType.lightLight,
      BarlineType.final_,
      BarlineType.lightHeavy,
      BarlineType.heavyLight,
      BarlineType.dashed,
      BarlineType.none,
      BarlineType.repeatBackward,
      BarlineType.repeatBoth,
    };
    if (bars.right != null && !spelled.contains(bars.right)) {
      flags.add('right=${bars.right!.name}');
    }
    if (flags.isNotEmpty) line.write('[I:notemus-bar ${flags.join(' ')}] ');
  }

  bool _isShortFirstBar(Staff staff) {
    if (staff.measures.isEmpty) return false;
    final measure = staff.measures.first;
    final meter = _opening(staves.indexOf(staff)).meter;
    if (meter == null || meter.isFreeTime) return false;
    final byVoice = voicesOf(measure);
    final lowestNumber = voicesByStaff[staves.indexOf(staff)].first.number;
    final list = byVoice[lowestNumber];
    final length = list == null
        ? _fillerLength(measure, byVoice)
        : _lengthOf(list);
    return length.toDouble() < meter.numerator / meter.denominator - 1e-9;
  }

  // ------------------------------------------------------------ sequence

  void _writeSequence(
    StringBuffer line,
    _AbcVoice v,
    List<MusicalElement> elements,
    List<_LyricSlot> lyrics,
  ) {
    final w = _SequenceWriter(this, v, line, lyrics);
    w.write(elements);
    w.flush();
  }

  void _writeStaffElement(StringBuffer line, _AbcVoice v, MusicalElement e) {
    if (e is Clef) {
      line.write('[K:clef=${abcClefFor(e.clefType).name}] ');
    } else if (e is KeySignature) {
      line.write('[K:${_keyToken(e)}] ');
      v.keyAlters = e.mode == KeyMode.none && e.count == 0
          ? abcKeyAlters(0)
          : abcKeyAlters(e.count.clamp(-7, 7));
    } else if (e is TimeSignature) {
      line.write('[M:${_meterToken(e)}] ');
    }
  }

  void _closeSpanners(StringBuffer line, _AbcVoice v) {
    if (v.hairpinOpen) {
      line.write('!<)!');
      v.hairpinOpen = false;
    }
    if (v.octaveOpen != null) {
      line.write('!${abcOctaveName(v.octaveOpen!)!.replaceAll('(', ')')}!');
      v.octaveOpen = null;
    }
  }

  void _writeLyrics(_AbcVoice v, List<_LyricSlot> slots) {
    var verses = 0;
    for (final slot in slots) {
      final n = slot.syllables?.length ?? 0;
      if (n > verses) verses = n;
    }
    for (var k = 0; k < verses; k++) {
      final b = StringBuffer('w:');
      for (final slot in slots) {
        final list = slot.syllables;
        final syllable = list != null && k < list.length ? list[k] : null;
        if (syllable == null || syllable.text.trim().isEmpty) {
          b.write('* ');
          continue;
        }
        final hyphen =
            syllable.type == SyllableType.initial ||
            syllable.type == SyllableType.middle;
        b.write(_lyricText(syllable.text));
        b.write(hyphen ? '-' : ' ');
      }
      out.write('${b.toString().trimRight()}\n');
    }
  }

  static String _lyricText(String text) {
    final b = StringBuffer();
    for (final c in text.split('')) {
      switch (c) {
        case ' ':
          b.write('~');
        case '-' || '_' || '*' || '~' || '|' || '%' || '\\':
          b.write('\\$c');
        case '\n' || '\t':
          b.write('~');
        default:
          b.write(c);
      }
    }
    return b.toString();
  }
}

/// Writes the elements of one voice in one bar.
class _SequenceWriter {
  _SequenceWriter(this.w, this.v, this.line, this.lyrics);

  final _AbcWriter w;
  final _AbcVoice v;
  final StringBuffer line;
  final List<_LyricSlot> lyrics;

  /// What was written since the last note: it goes in front of the next one,
  /// with or without the space that breaks a beam.
  final StringBuffer pending = StringBuffer();
  MusicalElement? previousMain;

  void flush() {
    if (pending.isNotEmpty) {
      line.write(' $pending');
      pending.clear();
    }
    line.write(' ');
  }

  void write(List<MusicalElement> elements) {
    // Breath marks right after a note ride on that note (`!breath!a` is
    // drawn after a).
    final attached = <int>{};
    final breaths = <int, List<MusicalElement>>{};
    for (var i = 0; i < elements.length; i++) {
      final e = elements[i];
      if (!_isEvent(e) || _isGrace(e)) continue;
      for (var j = i + 1; j < elements.length; j++) {
        final x = elements[j];
        if (_isEvent(x) || x is Tuplet) break;
        if (x is Breath || x is Caesura) {
          attached.add(j);
          (breaths[i] ??= []).add(x);
        }
      }
    }
    var i = 0;
    while (i < elements.length) {
      final e = elements[i];
      if (_isGrace(e)) {
        var j = i;
        final group = <MusicalElement>[];
        while (j < elements.length && _isGrace(elements[j])) {
          group.add(elements[j]);
          j++;
        }
        _grace(group);
        i = j;
        continue;
      }
      if (e is Tuplet) {
        _tuplet(e);
      } else if (_isEvent(e)) {
        _event(e, breaths[i] ?? const []);
      } else if (attached.contains(i)) {
        // written with its note
      } else {
        _control(e);
      }
      i++;
    }
  }

  // ------------------------------------------------------------ controls

  void _control(MusicalElement e) {
    switch (e) {
      case Clef() || KeySignature() || TimeSignature():
        final b = StringBuffer();
        w._writeStaffElement(b, v, e);
        pending.write(b.toString().trim());
      case TempoMark():
        final text = e.text == null ? '' : '"${abcEscapeText(e.text!)}" ';
        final bpm = e.bpm == null ? '' : '=${e.bpm}';
        pending.write('[Q:$text${_AbcWriter._beatToken(e.beatUnit)}$bpm]');
      case Dynamic():
        _closeHairpin();
        if (e.isHairpin &&
            (e.type == DynamicType.crescendo ||
                e.type == DynamicType.diminuendo)) {
          pending.write(e.type == DynamicType.crescendo ? '!<(!' : '!>(!');
          v.hairpinOpen = true;
        } else {
          final name = abcDynamicName(e.type);
          if (name == null) {
            w.warn('dynamic ${e.type.name} has no ABC decoration.');
          } else {
            pending.write('!$name!');
          }
        }
      case ChordSymbol():
        _chordSymbol(e);
      case MusicText() when e.type == TextType.chord:
        // Chord text without structure: ABC reads it back as a symbol.
        if (e.text.isNotEmpty && !_annotationPrefix(e.text)) {
          pending.write('"${abcEscapeText(e.text)}"');
        } else if (e.text.isNotEmpty) {
          pending.write('"^${abcEscapeText(e.text)}"');
        }
      case MusicText():
        if (e.type == TextType.rehearsal && !e.text.contains(']')) {
          pending.write('[P:${abcEscapeText(e.text)}]');
        } else {
          if (e.type != TextType.expression) {
            w.warn('text of type ${e.type.name} is written as an annotation.');
          }
          final prefix = switch (e.placement) {
            TextPlacement.above => '^',
            TextPlacement.below => '_',
            TextPlacement.inside => '@',
          };
          pending.write('"$prefix${abcEscapeText(e.text)}"');
        }
      case HarmonicLabel():
        final symbol = e.symbol;
        if (symbol == null || symbol.isEmpty) return;
        pending.write('"${abcEscapeText(symbol)}"');
      case RepeatMark():
        final label = e.label;
        if (label != null && _repeatFromWords(label) == e.type) {
          pending.write('"^${abcEscapeText(label)}"');
        } else {
          final name = abcRepeatName(e.type);
          if (name == null) {
            w.warn('repeat mark ${e.type.name} has no ABC decoration.');
          } else {
            if (label != null) {
              w.warn('the label of a ${e.type.name} mark is not written.');
            }
            pending.write('!$name!');
          }
        }
      case OctaveMark():
        _closeOctave();
        final name = abcOctaveName(e.type);
        if (name != null) {
          pending.write('!$name!');
          v.octaveOpen = e.type;
        }
      case Breath() || Caesura():
        // No note before it in this list: a spacer carries it.
        pending.write(e is Caesura ? '!caesura!y' : '!breath!y');
        if (e is Breath && e.type != BreathType.comma) {
          w.warn('breath mark ${e.type.name} is written as a comma.');
        }
      default:
        w.warn('${e.runtimeType} is not written.');
    }
  }

  /// A chord symbol, written in the standard text spelling ABC chord names
  /// use ([ChordSymbol.text]: "Cmaj7", "F#m7b5/E", "N.C.").
  ///
  /// ABC places a chord symbol on the note that follows it and has no way
  /// to stand one in the middle of a note, so a symbol whose [ChordSymbol.offset]
  /// falls inside the note is written at the note's onset.
  void _chordSymbol(ChordSymbol e) {
    if (!e.visible) {
      w.warn('a hidden chord symbol is written as a visible one.');
    }
    if (e.offset != null) {
      w.warn(
        'a chord symbol inside a note is written at the start of the note.',
      );
    }
    final text = e.text;
    if (text.isEmpty) return;
    if (_annotationPrefix(text)) {
      // Literal text that ABC would read as a placed annotation.
      w.warn('chord text "$text" is written as an annotation.');
      pending.write('"^${abcEscapeText(text)}"');
      return;
    }
    pending.write('"${abcEscapeText(text)}"');
  }

  /// Whether a quoted string starting with [text] would read as an
  /// annotation rather than a chord symbol.
  static bool _annotationPrefix(String text) =>
      text.isNotEmpty && '^_<>@'.contains(text[0]);

  void _closeHairpin() {
    if (v.hairpinOpen) {
      pending.write('!<)!');
      v.hairpinOpen = false;
    }
  }

  void _closeOctave() {
    final open = v.octaveOpen;
    if (open != null) {
      pending.write('!${abcOctaveName(open)!.replaceAll('(', ')')}!');
      v.octaveOpen = null;
    }
  }

  // ------------------------------------------------------------ tuplets

  int _count(List<MusicalElement> list) {
    var n = 0;
    for (final e in list) {
      if (e is Tuplet) {
        n += _count(e.elements);
      } else if (_isEvent(e) && !_isGrace(e)) {
        n++;
      }
    }
    return n;
  }

  void _tuplet(Tuplet t) {
    final r = _count(t.elements);
    if (r == 0 || t.actualNotes < 2 || t.normalNotes < 1) {
      if (r > 0) w.warn('tuplet ${t.actualNotes}:${t.normalNotes} dropped.');
      write(t.elements);
      return;
    }
    final p = t.actualNotes;
    final q = t.normalNotes;
    if (p > 64 || q > 64) {
      w.warn('tuplet $p:$q is outside what ABC readers accept; dropped.');
      write(t.elements);
      return;
    }
    pending.write(p == 3 && q == 2 && r == 3 ? '(3' : '($p:$q:$r');
    write(t.elements);
  }

  // ------------------------------------------------------------- events

  static bool _beamable(MusicalElement e) =>
      (e is Note || e is Chord) &&
      _durationOfEvent(e).type.value <= DurationType.eighth.value;

  static MusicDuration _durationOfEvent(MusicalElement e) => switch (e) {
    Note(:final duration) => duration,
    Rest(:final duration) => duration,
    Chord(:final duration) => duration,
    Space(:final duration) => duration,
    _ => const MusicDuration(DurationType.quarter),
  };

  static BeamType? _beamOf(MusicalElement e) => switch (e) {
    Note(:final beam) => beam,
    Chord(:final beam) => beam,
    _ => null,
  };

  bool _continuesBeam(MusicalElement e) {
    final prev = previousMain;
    if (prev == null || !_beamable(prev) || !_beamable(e)) return false;
    final a = _beamOf(prev);
    final b = _beamOf(e);
    return (a == BeamType.start || a == BeamType.inner) &&
        (b == BeamType.inner || b == BeamType.end);
  }

  void _event(MusicalElement e, List<MusicalElement> after) {
    final b = StringBuffer();
    // Slurs open first: "(." is a slur and a staccato, ".(" a dotted slur.
    final slurs = _slursOf(e);
    b.write('(' * slurs.starts);
    // Decorations.
    if (v.trillOpen) {
      b.write('!trill)!');
      v.trillOpen = false;
    }
    final articulations = switch (e) {
      Note(:final articulations) => articulations,
      Chord(:final articulations) => articulations,
      _ => const <ArticulationType>[],
    };
    for (final a in articulations) {
      b.write(
        a == ArticulationType.staccato ? '.' : '!${abcArticulationName(a)}!',
      );
    }
    final ornaments = switch (e) {
      Note(:final ornaments) => ornaments,
      Chord(:final ornaments) => ornaments,
      Rest(:final ornaments) => ornaments,
      _ => const <Ornament>[],
    };
    for (final o in ornaments) {
      if (o.type == OrnamentType.acciaccatura) continue;
      if (e is Rest &&
          o.type != OrnamentType.fermata &&
          o.type != OrnamentType.fermataBelow) {
        continue;
      }
      final name = abcOrnamentName(o.type);
      if (name == null) {
        w.warn('ornament ${o.type.name} has no ABC decoration.');
        continue;
      }
      b.write('!$name!');
      if (o.type == OrnamentType.wavyLine) v.trillOpen = true;
    }
    if (e is Note && e.tremoloStrokes > 0) {
      b.write('!${'/' * e.tremoloStrokes.clamp(1, 4)}!');
    }
    b.write(_crossStaff(e));
    for (final x in after) {
      b.write(x is Caesura ? '!caesura!' : '!breath!');
      if (x is Breath && x.type != BreathType.comma) {
        w.warn('breath mark ${x.type.name} is written as a comma.');
      }
    }
    // The note itself.
    b.write(_eventToken(e));
    b.write(')' * slurs.ends);

    final bool space;
    if (e is Rest || e is Space) {
      // Inside an open beam a rest is written without spaces and the beam
      // runs over it.
      final a = previousMain == null ? null : _beamOf(previousMain!);
      space =
          !(previousMain != null &&
              _beamable(previousMain!) &&
              (a == BeamType.start || a == BeamType.inner));
    } else {
      space = !_continuesBeam(e);
    }
    line.write(space ? ' ' : '');
    line.write(pending);
    pending.clear();
    line.write(b);
    if (e is Note || e is Chord) {
      previousMain = e;
    } else if (space) {
      previousMain = null;
    }
    if ((e is Note || e is Chord) && !_isGrace(e)) {
      lyrics.add(
        _LyricSlot(
          e is Note ? e.syllables : (e as Chord).notes.firstOrNull?.syllables,
        ),
      );
    }
  }

  /// `!xstaff+1!` for a note drawn on another staff.
  String _crossStaff(MusicalElement e) {
    int move;
    if (e is Note) {
      move = e.crossStaffMove;
    } else if (e is Chord && e.notes.isNotEmpty) {
      move = e.notes.first.crossStaffMove;
      if (e.notes.any((n) => n.crossStaffMove != move)) {
        w.warn('a chord split across staves is drawn on one staff.');
      }
    } else {
      return '';
    }
    if (move == 0) return '';
    final m = move.clamp(-4, 4);
    return '!xstaff${m > 0 ? '+' : ''}$m!';
  }

  ({int starts, int ends}) _slursOf(MusicalElement e) {
    List<SlurEvent> events;
    SlurType? field;
    if (e is Note) {
      events = e.slurs;
      field = e.slur;
    } else if (e is Chord) {
      events = [for (final n in e.notes) ...n.slurs];
      field =
          e.slur ??
          e.notes
              .map((n) => n.slur)
              .firstWhere((s) => s != null, orElse: () => null);
    } else {
      return (starts: 0, ends: 0);
    }
    if (events.isNotEmpty) {
      return (
        starts: events.where((x) => x.type == SlurType.start).length,
        ends: events.where((x) => x.type == SlurType.end).length,
      );
    }
    return (
      starts: field == SlurType.start ? 1 : 0,
      ends: field == SlurType.end ? 1 : 0,
    );
  }

  String _eventToken(MusicalElement e) {
    final length = _AbcWriter.lengthToken(
      abcDurationLength(_durationOfEvent(e)),
    );
    switch (e) {
      case Rest():
        v.lastTones = const [];
        return 'z$length';
      case Space():
        v.lastTones = const [];
        return 'x$length';
      case Note():
        final token = _pitch(e.pitch) + length;
        final tied = e.tie == TieType.start || e.tie == TieType.inner;
        v.lastTones = [(e.pitch, tied)];
        return tied ? '$token-' : token;
      case Chord():
        final allTied =
            e.notes.isNotEmpty &&
            e.notes.every(
              (n) => n.tie == TieType.start || n.tie == TieType.inner,
            );
        final b = StringBuffer('[');
        final tones = <(Pitch, bool)>[];
        // Pitches are spelled against the previous event's ties, so read
        // them all before this chord replaces it.
        final spelled = <String>[];
        for (final n in e.notes) {
          spelled.add(_pitch(n.pitch));
        }
        for (var i = 0; i < e.notes.length; i++) {
          final n = e.notes[i];
          final tied = n.tie == TieType.start || n.tie == TieType.inner;
          b.write(spelled[i]);
          if (tied && !allTied) b.write('-');
          tones.add((n.pitch, tied));
        }
        b.write(']$length');
        if (allTied) b.write('-');
        v.lastTones = tones;
        return b.toString();
    }
    return '';
  }

  /// Accidental (when the reader needs one), letter and octave marks,
  /// tracking what the importer tracks: the key, the bar's accidentals and
  /// the alteration carried by a tie.
  String _pitch(Pitch p) {
    var octave = p.octave;
    if (octave < -1 || octave > 9) octave = octave.clamp(-1, 9);
    final key = '${p.step}$octave';
    double? tied;
    for (final t in v.lastTones) {
      if (t.$2 && t.$1.step == p.step && t.$1.octave == p.octave) {
        tied = t.$1.alter;
      }
    }
    final implied = tied ?? v.barAlters[key] ?? v.keyAlters[p.step] ?? 0.0;
    final explicit = p.accidentalType != null || p.alter != implied;
    var prefix = '';
    if (explicit) {
      if (p.alter.abs() > 2) {
        w.warn('alteration ${p.alter} is beyond what ABC spells; clamped.');
      }
      final alter = p.alter.clamp(-2.0, 2.0);
      prefix = _AbcWriter._accidentalToken(alter);
      v.barAlters[key] = alter;
    }
    return prefix + _AbcWriter._letter(p.step, octave);
  }

  // ------------------------------------------------------------- graces

  void _grace(List<MusicalElement> group) {
    final b = StringBuffer('{');
    final first = group.first;
    final acciaccatura = switch (first) {
      Note(:final ornaments) => ornaments.any(
        (o) => o.type == OrnamentType.acciaccatura,
      ),
      Chord(:final ornaments) => ornaments.any(
        (o) => o.type == OrnamentType.acciaccatura,
      ),
      _ => false,
    };
    if (acciaccatura) b.write('/');
    MusicalElement? previous;
    for (final e in group) {
      if (previous != null) {
        final a = _beamOf(previous);
        final c = _beamOf(e);
        final joined =
            _beamable(previous) &&
            _beamable(e) &&
            (a == BeamType.start || a == BeamType.inner) &&
            (c == BeamType.inner || c == BeamType.end);
        if (!joined) b.write(' ');
      }
      final articulations = e is Note
          ? e.articulations
          : (e as Chord).articulations;
      for (final a in articulations) {
        b.write('!${abcArticulationName(a)}!');
      }
      final ornaments = e is Note ? e.ornaments : (e as Chord).ornaments;
      for (final o in ornaments) {
        if (o.type == OrnamentType.acciaccatura) continue;
        final name = abcOrnamentName(o.type);
        if (name != null) b.write('!$name!');
      }
      b.write(_crossStaff(e));
      final saved = v.lastTones;
      final length = _AbcWriter.lengthToken(
        abcDurationLength(_durationOfEvent(e)),
      );
      final slurs = _slursOf(e);
      b.write('(' * slurs.starts);
      if (e is Note) {
        b.write(_pitch(e.pitch) + length);
        if (e.tie == TieType.start) b.write('-');
      } else if (e is Chord) {
        b.write('[');
        for (final n in e.notes) {
          b.write(_pitch(n.pitch));
        }
        b.write(']$length');
      }
      b.write(')' * slurs.ends);
      // Grace notes do not carry ties for the importer.
      v.lastTones = saved;
      previous = e;
    }
    b.write('}');
    pending.write(b);
  }
}

/// A note or chord that takes a syllable, with its syllables.
class _LyricSlot {
  _LyricSlot(this.syllables);
  final List<Syllable>? syllables;
}

/// The jump [text] names, read as the importers read `<words>`.
RepeatType? _repeatFromWords(String text) {
  final normalized = text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
  if (normalized.isEmpty) return null;
  const aliases = <String, RepeatType>{
    'forward': RepeatType.start,
    'backward': RepeatType.end,
    'dalsegno': RepeatType.dalSegno,
    'dsalcoda': RepeatType.dalSegnoAlCoda,
    'dsalfine': RepeatType.dalSegnoAlFine,
    'dacapo': RepeatType.daCapo,
    'dcalcoda': RepeatType.daCapoAlCoda,
    'dcalfine': RepeatType.daCapoAlFine,
    'tocoda': RepeatType.toCoda,
  };
  final aliased = aliases[normalized];
  if (aliased != null) return aliased;
  for (final value in RepeatType.values) {
    if (value.name.toLowerCase() == normalized) return value;
  }
  return null;
}

extension on MeasureBreak {
  bool get isBreak => this != MeasureBreak.none;
}
