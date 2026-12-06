// A canonical, comparable view of a Score, for round-trip tests.
//
// Two scores are "equal" here when every staff, bar and voice holds the same
// rhythmic events in the same order, with the same fields, and the same
// non-rhythmic elements (clefs, dynamics, text, ...) at the same rhythmic
// position. The order of non-rhythmic elements that sit at the same position
// is not compared, and spellings the model keeps twice for one thing
// (BarlineType.lightLight and double, DynamicType.piano and p, ...) are
// compared as one.
//
// What is compared, per element, is spelled out in the token builders below;
// anything not named there (xmlId, Voice.name, layout hints) is not.

import 'package:notemus_core/notemus_core.dart';

/// One comparable item: [key] locates it, [token] is its content.
class SigItem {
  SigItem(this.key, this.token);

  /// `staff/measure/voice/position`.
  final String key;
  final String token;

  /// The element kind, used to group losses: the token up to its first `(`.
  String get kind {
    final i = token.indexOf('(');
    return i < 0 ? token : token.substring(0, i);
  }
}

/// Header-level facts of a score: groups, staff labels, transposition.
List<String> scoreHeader(Score score) {
  final lines = <String>[
    'title=${score.title} subtitle=${score.subtitle} composer=${score.composer}',
  ];
  var index = 0;
  for (final group in score.staffGroups) {
    lines.add(
      'group(${group.staves.length},${group.bracket.name},${group.name},'
      '${group.abbreviation},${group.connectBarlines})',
    );
    for (final staff in group.staves) {
      index++;
      final t = staff.transposition;
      lines.add(
        'staff$index(${staff.lineCount},${staff.name},${staff.abbreviation},'
        '${t == null ? '-' : '${t.semitones}/${t.diatonic + 7 * t.octaveChange}'})',
      );
    }
  }
  return lines;
}

/// Every element of every staff, keyed by its rhythmic position.
List<SigItem> scoreItems(Score score) {
  final items = <SigItem>[];
  final staves = score.allStaves;
  for (var s = 0; s < staves.length; s++) {
    final staff = staves[s];
    for (var m = 0; m < staff.measures.length; m++) {
      final measure = staff.measures[m];
      items.add(
        SigItem(
          '${s + 1}/${m + 1}/-/-',
          'bar(${measure.number},${measure.isImplicit},${measure.isIrregular})',
        ),
      );
      for (final voice in _voices(measure)) {
        _sequence(items, '${s + 1}/${m + 1}/${voice.$1}', voice.$2);
      }
    }
  }
  return items;
}

List<(int, List<MusicalElement>)> _voices(Measure measure) {
  if (measure is MultiVoiceMeasure && measure.voices.isNotEmpty) {
    final voices = measure.sortedVoices;
    return [
      for (var i = 0; i < voices.length; i++)
        (
          voices[i].number,
          [if (i == 0) ...measure.elements, ...voices[i].elements],
        ),
    ];
  }
  return [(1, measure.elements)];
}

void _sequence(List<SigItem> out, String prefix, List<MusicalElement> list) {
  var position = 0;
  void walk(List<MusicalElement> elements, String path) {
    for (final e in elements) {
      if (e is Tuplet) {
        out.add(
          SigItem(
            '$prefix/$position',
            'tuplet(${e.actualNotes}:${e.normalNotes})',
          ),
        );
        walk(e.elements, '$path>');
        continue;
      }
      final token = elementToken(e);
      if (token == null) continue;
      final rhythmic = e is Note || e is Rest || e is Chord || e is Space;
      out.add(SigItem('$prefix/$position$path', token));
      if (rhythmic) position++;
    }
  }

  walk(list, '');
}

String _dur(MusicDuration d) => '${d.type.name}${'.' * d.dots}';

String _pitch(Pitch p) =>
    '${p.step}${p.octave}${_alter(p.alter)}${p.accidentalType == null ? '' : '[${p.accidentalType!.name}]'}';

String _alter(double alter) =>
    alter == 0 ? '' : (alter > 0 ? '+$alter' : '$alter');

String _orn(Ornament o) => '${o.type.name}${o.above ? '' : '_'}';

String _syl(List<Syllable>? s) => s == null
    ? ''
    : s.map((x) => '${x.text}:${x.type.name}${x.italic ? 'i' : ''}').join('|');

// The order of a note's slur boundaries carries no meaning; Note.slur does.
String _slurs(Note n) =>
    '${n.slur?.name ?? ''}{${(n.slurs.map((e) => '${e.number}${e.type.name}').toList()..sort()).join(',')}}';

/// The content of one element, or null for elements that are not compared.
String? elementToken(MusicalElement e) {
  if (e is Note) {
    return 'note(${_pitch(e.pitch)},${_dur(e.duration)},'
        'g${e.isGraceNote ? 1 : 0},tie:${e.tie?.name},slur:${_slurs(e)},'
        'beam:${e.beam?.name},art:${e.articulations.map((a) => a.name).join('+')},'
        'orn:${e.ornaments.map(_orn).join('+')},lyr:${_syl(e.syllables)},'
        'par:${e.accidentalParenthesis.name},x:${e.crossStaffMove},'
        'trem:${e.tremoloStrokes},tab:${e.tabFret}/${e.tabString})';
  }
  if (e is Chord) {
    final notes = [
      for (final n in e.notes)
        '${_pitch(n.pitch)}'
            ' par:${n.accidentalParenthesis.name}'
            ' tie:${n.tie?.name}'
            ' slur:${_slurs(n)}'
            ' g${n.isGraceNote ? 1 : 0}'
            ' tab:${n.tabFret}/${n.tabString}'
            ' art:${n.articulations.where((a) => !e.articulations.contains(a)).map((a) => a.name).join('+')}'
            ' orn:${n.ornaments.where((o) => !e.ornaments.any((c) => c.type == o.type)).map(_orn).join('+')}'
            ' x:${n.crossStaffMove}',
    ];
    return 'chord(${_dur(e.duration)},tie:${e.tie?.name},slur:${e.slur?.name},'
        'beam:${e.beam?.name},art:${e.articulations.map((a) => a.name).join('+')},'
        'orn:${e.ornaments.map(_orn).join('+')},'
        'lyr:${_syl(e.notes.firstOrNull?.syllables)},[${notes.join(';')}])';
  }
  if (e is Rest) {
    return 'rest(${_dur(e.duration)},orn:${e.ornaments.map(_orn).join('+')})';
  }
  if (e is Space) return 'space(${_dur(e.duration)})';
  if (e is Clef) return 'clef(${e.actualClefType.name})';
  if (e is KeySignature) {
    final mode = e.mode == KeyMode.none ? null : e.mode;
    return 'key(${e.count},${mode?.name})';
  }
  if (e is TimeSignature) {
    final groups = e.additiveGroups?.map((g) => g.numerator).join('+');
    final sym =
        e.displayCommonTimeSignatureGlyphs &&
        ((e.numerator == 4 && e.denominator == 4) ||
            (e.numerator == 2 && e.denominator == 2));
    return 'time(${e.numerator}/${e.denominator},${groups ?? ''},'
        '${sym ? 'sym' : ''},${e.isFreeTime ? 'free' : ''})';
  }
  if (e is Barline) return 'barline(${_barline(e.type)})';
  if (e is VoltaBracket) return 'volta(${e.number},${e.label})';
  if (e is Dynamic) {
    return 'dynamic(${_dynamic(e.type)},${e.isHairpin ? 'hairpin' : ''},'
        '${e.customText ?? ''})';
  }
  if (e is MusicText) {
    return 'text(${e.type.name},${e.text},${e.placement.name})';
  }
  if (e is TempoMark) return 'tempo(${e.beatUnit.name},${e.bpm},${e.text})';
  if (e is RepeatMark) return 'repeat(${e.type.name},${e.label})';
  if (e is Caesura) return 'caesura(${e.type.name})';
  if (e is Breath) return 'breath(${e.type.name})';
  if (e is OctaveMark) return 'octave(${e.type.name})';
  if (e is FiguredBass) {
    return 'fb(${e.figures.map((f) => '${f.accidental.name}${f.numeral}${f.suffix.name}').join(' ')})';
  }
  if (e is HarmonicLabel) return 'harm(${e.symbol})';
  return 'other(${e.runtimeType})';
}

String _barline(BarlineType t) => switch (t) {
  BarlineType.lightLight => BarlineType.double.name,
  BarlineType.lightHeavy => BarlineType.final_.name,
  _ => t.name,
};

String _dynamic(DynamicType t) => switch (t) {
  DynamicType.pianississimo => 'ppp',
  DynamicType.pianissimo => 'pp',
  DynamicType.piano => 'p',
  DynamicType.mezzoPiano => 'mp',
  DynamicType.mezzoForte => 'mf',
  DynamicType.forte => 'f',
  DynamicType.fortissimo => 'ff',
  DynamicType.fortississimo => 'fff',
  _ => t.name,
};

/// [items] with the voices of each bar of each staff numbered by rank (1, 2,
/// ... in order of their numbers), for formats that keep no voice numbers of
/// their own (MuseScore has voices 1-4 on every staff, where a MusicXML
/// import numbers a piano's lower staff from 5). A voice with no rhythmic
/// event only carries annotations and ranks with the first voice.
List<SigItem> rankVoices(List<SigItem> items) {
  const rhythmic = {'note', 'chord', 'rest', 'space', 'tuplet'};
  final voices = <String, Set<int>>{};
  for (final item in items) {
    final parts = item.key.split('/');
    final voice = int.tryParse(parts[2]);
    if (voice != null && rhythmic.contains(item.kind)) {
      (voices['${parts[0]}/${parts[1]}'] ??= {}).add(voice);
    }
  }
  final rank = <String, Map<int, int>>{
    for (final entry in voices.entries)
      entry.key: {
        for (final (i, v) in (entry.value.toList()..sort()).indexed) v: i + 1,
      },
  };
  return [
    for (final item in items)
      () {
        final parts = item.key.split('/');
        final voice = int.tryParse(parts[2]);
        if (voice != null) {
          parts[2] = '${rank['${parts[0]}/${parts[1]}']?[voice] ?? 1}';
        }
        return SigItem(parts.join('/'), item.token);
      }(),
  ];
}

/// The difference between two scores, as missing and extra items.
class SigDiff {
  /// Compares [expected] with [actual]; with [rankedVoices], voices are
  /// compared by rank within each bar (see [rankVoices]).
  SigDiff(Score expected, Score actual, {bool rankedVoices = false}) {
    headerExpected = scoreHeader(expected);
    headerActual = scoreHeader(actual);
    final a = rankedVoices
        ? rankVoices(scoreItems(expected))
        : scoreItems(expected);
    final b = rankedVoices
        ? rankVoices(scoreItems(actual))
        : scoreItems(actual);
    total = a.length;
    final pool = <String, List<SigItem>>{};
    for (final item in b) {
      (pool['${item.key}\u0000${item.token}'] ??= []).add(item);
    }
    for (final item in a) {
      final bucket = pool['${item.key}\u0000${item.token}'];
      if (bucket != null && bucket.isNotEmpty) {
        bucket.removeLast();
        matched++;
      } else {
        missing.add(item);
      }
    }
    for (final bucket in pool.values) {
      extra.addAll(bucket);
    }
  }

  late final List<String> headerExpected;
  late final List<String> headerActual;
  int total = 0;
  int matched = 0;
  final List<SigItem> missing = [];
  final List<SigItem> extra = [];

  bool get headerEqual =>
      headerExpected.length == headerActual.length &&
      [
        for (var i = 0; i < headerExpected.length; i++)
          headerExpected[i] == headerActual[i],
      ].every((x) => x);

  bool get isEqual => headerEqual && missing.isEmpty && extra.isEmpty;

  double get agreement => total == 0 ? 1 : matched / total;

  @override
  String toString() {
    final lines = <String>[
      if (!headerEqual) ...[
        'header expected: ${headerExpected.join(' | ')}',
        'header actual:   ${headerActual.join(' | ')}',
      ],
      for (final m in missing.take(20)) '- ${m.key} ${m.token}',
      for (final x in extra.take(20)) '+ ${x.key} ${x.token}',
    ];
    return lines.join('\n');
  }
}
