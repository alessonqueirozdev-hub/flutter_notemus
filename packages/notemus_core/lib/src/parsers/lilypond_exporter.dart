// lib/src/parsers/lilypond_exporter.dart
// LilyPond (.ly) export.
//
// Written from the LilyPond Notation Reference (the documented input
// language) and checked by compiling the output with the `lilypond` binary,
// used only as an external validator. No LilyPond source code was read,
// translated or ported.

import '../../core/core.dart';
import 'lilypond_syntax.dart';
import 'parser_support.dart' show repeatTypeFromText;

/// Writes a [Score] as a self-contained LilyPond 2.24 file.
///
/// Every voice of every staff is a variable holding absolute pitches (no
/// `\relative`, so nothing depends on the previous note), one bar per line
/// with a bar check. A voice that is silent in a bar is filled with an
/// invisible `s1*n/d` spacer, so all voices stay aligned; LilyPond voices
/// run from the first bar to the last. The score itself is a `music`
/// variable with `\new StaffGroup`/`PianoStaff`/`GrandStaff`/`ChoirStaff`,
/// `Staff` or `TabStaff`, one `Voice` per model voice, `Lyrics` with
/// `\lyricsto`, `ChordNames` and `FiguredBass`, written twice: once for
/// `\layout` and once, with `\unfoldRepeats`, for `\midi`.
///
/// Repeats become `\repeat volta` with `\alternative` where the barlines and
/// endings nest; otherwise repeat barlines are `\bar` strings and endings
/// `repeatCommands`. What LilyPond has no syntax for but the model needs to
/// come back unchanged is written as `%{notemus:...%}` comments, which
/// LilyPond ignores and `LilyPondParser` reads (bar flags, the numbers of
/// tempo marks and rehearsal marks repeated on several staves, which
/// LilyPond would reject as clashing events, text kinds).
///
/// What LilyPond cannot hold is dropped with a message in [warnings].
class LilyPondExporter {
  LilyPondExporter._();

  /// The `\version` written.
  static const String version = lilyPondVersion;

  /// Writes the whole [score].
  static String scoreToLilyPond(Score score, {List<String>? warnings}) =>
      _LyWriter(score, warnings).write();

  /// Writes one [staff] as a one-staff score.
  static String staffToLilyPond(Staff staff, {List<String>? warnings}) =>
      scoreToLilyPond(Score.singleStaff(staff), warnings: warnings);
}

/// A string, or a `\markup \column` when [text] has several lines.
String _lyText(String text) {
  final lines = text.split(RegExp(r'\r?\n'));
  if (lines.length == 1) return lyString(text);
  return '\\markup \\column { ${lines.map(lyString).join(' ')} }';
}

/// The author's beam hint of a note or chord: the one read of the model's
/// beam field here (ADR-005: an exporter serialises the hint).
BeamType? _authorBeam(MusicalElement e) => switch (e) {
  Note n => n.beam,
  Chord c => c.beam ?? c.notes.firstOrNull?.beam,
  _ => null,
};

bool _rhythmic(MusicalElement e) =>
    e is Note || e is Rest || e is Chord || e is Space;

bool _isGrace(MusicalElement e) {
  if (e is Note) return e.isGraceNote;
  if (e is Chord) {
    return e.notes.isNotEmpty && e.notes.every((n) => n.isGraceNote);
  }
  return false;
}

MusicDuration? _durationOf(MusicalElement e) => switch (e) {
  Note n => n.duration,
  Chord c => c.duration,
  Rest r => r.duration,
  Space s => s.duration,
  _ => null,
};

/// One rhythmic event of a voice, flattened out of its tuplets, in order.
class _Event {
  _Event(this.element, this.measure, this.onset, this.end);

  final MusicalElement element;
  final int measure;

  /// Onset and end from the start of the piece, whole notes.
  final LyFraction onset;
  final LyFraction end;

  bool get isGrace => _isGrace(element);

  List<Note> get notes => switch (element) {
    Note n => [n],
    Chord c => c.notes,
    _ => const [],
  };
}

/// A voice of a staff across the whole piece.
class _VoiceStream {
  _VoiceStream(this.staff, this.number, this.rank);

  final int staff;
  final int number;

  /// 0-based rank among the staff's voices: names the variable.
  final int rank;

  final List<_Event> events = [];

  /// Measures where the voice has a list of elements.
  final Map<int, List<MusicalElement>> bars = {};

  String get contextId => 's${staff + 1}v$number';
  String get variable => 'staff${lyLetters(staff)}voice${lyLetters(rank)}';
}

/// What a note writes besides its pitch and duration, decided over the
/// whole voice so every spanner LilyPond reads is closed.
class _Marks {
  bool tie = false;
  final List<String> slurs = [];
  String? bracket;
}

/// One repeat or ending boundary, as the plan writes it.
class _Section {
  _Section(
    this.kind,
    this.start,
    this.end, {
    this.times = 2,
    this.last = false,
    this.hasAlternatives = false,
  });

  /// 'repeat': [start]..[end] is a repeat body; 'alt': an ending.
  final String kind;
  final int start;
  final int end;
  final int times;

  /// An ending: the first and the last of its repeat, and its place.
  bool first = false;
  int index = 0;
  final bool last;

  /// A repeat body followed by endings.
  final bool hasAlternatives;
}

class _LyWriter {
  _LyWriter(this.score, this.warnings);

  final Score score;
  final List<String>? warnings;
  late final List<Staff> staves = score.allStaves;
  late final int measureCount = staves.fold<int>(
    0,
    (m, s) => s.measures.length > m ? s.measures.length : m,
  );

  final Set<String> _warned = {};
  void _warn(String message) {
    if (_warned.add(message)) warnings?.add(message);
  }

  /// Per measure: the length its time signature gives, and its real length.
  late final List<LyFraction> nominal;
  late final List<LyFraction> actual;

  /// Per measure: whether its single-rest voices are written as `R`.
  late final List<bool> fullRests;

  /// Per measure: the time signature in force.
  late final List<TimeSignature?> meters;

  /// Per measure: where it starts.
  late final List<LyFraction> starts;

  late final List<List<_VoiceStream>> streams;

  final Map<MusicalElement, _Marks> _marks = Map.identity();

  /// Repeat barlines and endings the repeat plan writes, so the voices do
  /// not write them again.
  final Set<MusicalElement> _consumed = Set.identity();

  /// The repeat plan: sections opening and closing at each measure.
  final Map<int, List<_Section>> _opens = {};
  final Map<int, List<_Section>> _closes = {};

  /// Endings written as `repeatCommands` when no plan fits.
  bool _fallbackRepeats = false;

  /// Moments where a `repeatCommands` ending stops.
  final Set<LyFraction> _voltaStops = {};

  /// Score-level events already written: a second copy is a comment.
  final Set<String> _scoreEvents = {};

  String write() {
    if (staves.isEmpty) {
      _warn('The score has no staves; an empty score was written.');
    }
    _measureLengths();
    _collect();
    _planRepeats();
    for (final voices in streams) {
      for (final v in voices) {
        _decideMarks(v);
      }
    }
    final out = StringBuffer()
      ..writeln('\\version ${lyString(LilyPondExporter.version)}')
      ..writeln();
    _header(out);
    final body = StringBuffer();
    for (var s = 0; s < staves.length; s++) {
      for (final v in streams[s]) {
        body.writeln('${v.variable} = {');
        _voice(body, v);
        body.writeln('}');
        body.writeln();
      }
      _lyrics(body, s);
      _chordNames(body, s);
      _figures(body, s);
    }
    out.write(body);
    _music(out);
    out
      ..writeln('\\score {')
      ..writeln('  \\music')
      ..writeln('  \\layout { }')
      ..writeln('}')
      ..writeln()
      ..writeln('\\score {')
      ..writeln('  \\unfoldRepeats \\music')
      ..writeln('  \\midi {')
      ..writeln('    % One channel per instrument: never more than 16.')
      ..writeln("    \\context { \\Score midiChannelMapping = #'instrument }")
      ..writeln('  }')
      ..writeln('}');
    return out.toString();
  }

  // ---------------------------------------------------------------- header

  void _header(StringBuffer out) {
    final fields = <(String, String?)>[
      ('title', score.title),
      ('subtitle', score.subtitle),
      ('composer', score.composer),
      ('poet', score.lyricist),
      ('arranger', score.arranger),
      ('copyright', score.copyright),
    ];
    out.writeln('\\header {');
    for (final (key, value) in fields) {
      if (value == null || value.trim().isEmpty) continue;
      out.writeln('  $key = ${lyString(value)}');
    }
    out
      ..writeln('  tagline = ##f')
      ..writeln('}')
      ..writeln();
  }

  // ------------------------------------------------------------- measures

  /// The elements of voice [number] of [measure], or null when it has none.
  /// The bar's own elements go with its first voice.
  List<MusicalElement>? _voiceList(Measure measure, int number) {
    if (measure is MultiVoiceMeasure && measure.voices.isNotEmpty) {
      final sorted = measure.sortedVoices;
      for (var i = 0; i < sorted.length; i++) {
        if (sorted[i].number == number) {
          return [if (i == 0) ...measure.elements, ...sorted[i].elements];
        }
      }
      return null;
    }
    return number == 1 ? measure.elements : null;
  }

  List<int> _voiceNumbers(Measure measure) {
    if (measure is MultiVoiceMeasure && measure.voices.isNotEmpty) {
      return measure.voiceNumbers;
    }
    return const [1];
  }

  LyFraction _length(List<MusicalElement> list, [LyFraction? scale]) {
    final k = scale ?? LyFraction.one;
    var total = LyFraction.zero;
    for (final e in list) {
      if (e is Tuplet) {
        total = total + _length(e.elements, k * _ratio(e));
        continue;
      }
      if (!_rhythmic(e) || _isGrace(e)) continue;
      total = total + lyDurationValue(_durationOf(e)!) * k;
    }
    return total;
  }

  LyFraction _ratio(Tuplet t) => t.actualNotes > 0 && t.normalNotes > 0
      ? LyFraction(t.normalNotes, t.actualNotes)
      : LyFraction.one;

  /// The single rest of a voice that fills its bar, or null.
  Rest? _soleRest(List<MusicalElement> list) {
    Rest? rest;
    for (final e in list) {
      if (e is Tuplet) return null;
      if (!_rhythmic(e)) continue;
      if (e is! Rest || rest != null) return null;
      rest = e;
    }
    return rest;
  }

  /// The rest written `R`: the single rest of a voice that fills a bar
  /// whose real length is its meter's.
  Rest? _barRest(int m, List<MusicalElement>? list) {
    if (list == null || !fullRests[m]) return null;
    final rest = _soleRest(list);
    if (rest == null) return null;
    final e = nominal[m];
    final own = lyDurationValue(rest.duration);
    final whole =
        rest.duration.type == DurationType.whole && rest.duration.dots == 0;
    return own == e || whole ? rest : null;
  }

  LyFraction _meterLength(TimeSignature? ts) {
    if (ts == null) return LyFraction.one;
    if (ts.isFreeTime || ts.numerator <= 0 || ts.denominator <= 0) {
      return LyFraction.zero; // no constraint
    }
    return LyFraction(ts.numerator, ts.denominator);
  }

  void _measureLengths() {
    nominal = [];
    actual = [];
    fullRests = [];
    meters = [];
    starts = [];
    TimeSignature? meter;
    var start = LyFraction.zero;
    for (var m = 0; m < measureCount; m++) {
      // The meter in force: the first one any staff sets in this bar.
      for (final staff in staves) {
        if (m >= staff.measures.length) continue;
        final measure = staff.measures[m];
        TimeSignature? found;
        for (final number in _voiceNumbers(measure)) {
          for (final e in _voiceList(measure, number) ?? const []) {
            if (e is TimeSignature) {
              found = e;
              break;
            }
          }
          if (found != null) break;
        }
        if (found != null) {
          meter = found;
          break;
        }
      }
      meters.add(meter);
      final e = _meterLength(meter);
      var withRests = LyFraction.zero;
      var plain = LyFraction.zero;
      for (final staff in staves) {
        if (m >= staff.measures.length) continue;
        final measure = staff.measures[m];
        for (final number in _voiceNumbers(measure)) {
          final list = _voiceList(measure, number);
          if (list == null) continue;
          final length = _length(list);
          plain = plain.max(length);
          final rest = _soleRest(list);
          final asBar =
              rest != null &&
              e.isPositive &&
              (length == e ||
                  (rest.duration.type == DurationType.whole &&
                      rest.duration.dots == 0));
          withRests = withRests.max(asBar ? e : length);
        }
      }
      final full = e.isPositive && withRests == e;
      var length = full ? e : plain;
      if (length.isZero) length = e.isPositive ? e : LyFraction.one;
      nominal.add(e.isPositive ? e : length);
      actual.add(length);
      fullRests.add(full);
      starts.add(start);
      start = start + length;
    }
  }

  void _collect() {
    streams = [];
    for (var s = 0; s < staves.length; s++) {
      final staff = staves[s];
      final numbers = <int>{};
      for (final measure in staff.measures) {
        numbers.addAll(_voiceNumbers(measure));
      }
      if (numbers.isEmpty) numbers.add(1);
      final sorted = numbers.toList()..sort();
      final voices = [
        for (var i = 0; i < sorted.length; i++) _VoiceStream(s, sorted[i], i),
      ];
      for (final v in voices) {
        for (var m = 0; m < measureCount; m++) {
          if (m >= staff.measures.length) continue;
          final list = _voiceList(staff.measures[m], v.number);
          if (list == null) continue;
          v.bars[m] = list;
          var time = starts[m];
          void walk(List<MusicalElement> elements, LyFraction scale) {
            for (final e in elements) {
              if (e is Tuplet) {
                walk(e.elements, scale * _ratio(e));
                continue;
              }
              if (!_rhythmic(e)) continue;
              var length = _isGrace(e)
                  ? LyFraction.zero
                  : lyDurationValue(_durationOf(e)!) * scale;
              if (e is Rest && _barRest(m, list) == e) {
                length = actual[m];
              }
              v.events.add(_Event(e, m, time, time + length));
              time = time + length;
            }
          }

          walk(list, LyFraction.one);
        }
      }
      streams.add(voices);
    }
  }

  // --------------------------------------------------------------- repeats

  /// Leading elements of a voice's bar: those before its first event.
  /// Trailing: after its last. In a voice with no event an ending's start is
  /// told from its stop by order, and closing barlines trail.
  ({List<MusicalElement> lead, List<MusicalElement> trail}) _edges(
    List<MusicalElement> list,
  ) {
    final first = list.indexWhere((e) => _rhythmic(e) || e is Tuplet);
    if (first < 0) {
      final lead = <MusicalElement>[];
      final trail = <MusicalElement>[];
      final seen = <int>{};
      var closed = false;
      for (final e in list) {
        if (e is Barline &&
            e.type != BarlineType.repeatForward &&
            e.type != BarlineType.single) {
          closed = true;
        }
        if (e is VoltaBracket && (closed || !seen.add(e.number))) {
          trail.add(e);
        } else if (e is Barline && e.type != BarlineType.repeatForward) {
          trail.add(e);
        } else {
          lead.add(e);
        }
      }
      return (lead: lead, trail: trail);
    }
    final last = list.lastIndexWhere((e) => _rhythmic(e) || e is Tuplet);
    return (lead: list.sublist(0, first), trail: list.sublist(last + 1));
  }

  static bool _isRepeatBarline(MusicalElement e) =>
      e is Barline &&
      (e.type == BarlineType.repeatForward ||
          e.type == BarlineType.repeatBackward ||
          e.type == BarlineType.repeatBoth);

  /// Builds `\repeat volta` sections from the repeat barlines and endings of
  /// the first staff. When they do not nest, repeat barlines stay `\bar`
  /// strings and endings become `repeatCommands`.
  void _planRepeats() {
    if (staves.isEmpty || measureCount == 0) return;
    final staff = staves.first;
    final startRepeat = List.filled(measureCount, false);
    final endRepeat = List<int?>.filled(measureCount, null);
    final voltaStart = List<VoltaBracket?>.filled(measureCount, null);
    final voltaStop = List<VoltaBracket?>.filled(measureCount, null);
    var found = false;
    var midBar = false;
    for (var m = 0; m < staff.measures.length && m < measureCount; m++) {
      final measure = staff.measures[m];
      for (final number in _voiceNumbers(measure)) {
        final list = _voiceList(measure, number) ?? const [];
        final edges = _edges(list);
        final lead = Set<MusicalElement>.identity()..addAll(edges.lead);
        final trail = Set<MusicalElement>.identity()..addAll(edges.trail);
        for (final e in list) {
          if (e is! VoltaBracket && !_isRepeatBarline(e)) continue;
          found = true;
          if (!lead.contains(e) && !trail.contains(e)) {
            midBar = true;
            continue;
          }
          if (lead.contains(e)) {
            if (e is VoltaBracket) {
              voltaStart[m] ??= e;
            } else if ((e as Barline).type == BarlineType.repeatBackward) {
              midBar = true; // a closing repeat before the bar's music
            } else {
              startRepeat[m] = true;
              if (e.type == BarlineType.repeatBoth && m > 0) {
                endRepeat[m - 1] ??= 2;
              }
            }
          } else {
            if (e is VoltaBracket) {
              voltaStop[m] ??= e;
            } else if ((e as Barline).type == BarlineType.repeatForward) {
              midBar = true;
            } else {
              endRepeat[m] = e.repeatTimes ?? 2;
              if (e.type == BarlineType.repeatBoth && m + 1 < measureCount) {
                startRepeat[m + 1] = true;
              }
            }
          }
        }
      }
    }
    if (!found) return;
    final sections = _sections(startRepeat, endRepeat, voltaStart, voltaStop);
    if (midBar || sections == null) {
      _fallbackRepeats = true;
      _warn(
        'Repeat barlines and endings that do not nest as \\repeat volta '
        'with \\alternative were written as \\bar and repeatCommands.',
      );
      return;
    }
    for (final section in sections) {
      (_opens[section.start] ??= []).add(section);
      (_closes[section.end] ??= []).add(section);
    }
    // The plan writes these on every staff.
    for (var s = 0; s < staves.length; s++) {
      for (var m = 0; m < staves[s].measures.length; m++) {
        final measure = staves[s].measures[m];
        for (final number in _voiceNumbers(measure)) {
          final edges = _edges(_voiceList(measure, number) ?? const []);
          for (final e in edges.lead) {
            if (e is VoltaBracket && _opensAlt(m)) _consumed.add(e);
            // At the very start LilyPond draws no repeat sign of its own,
            // so an explicit one stays a \bar.
            if (e is Barline &&
                m > 0 &&
                (e.type == BarlineType.repeatForward ||
                    e.type == BarlineType.repeatBoth) &&
                _opensRepeat(m)) {
              _consumed.add(e);
            }
          }
          for (final e in edges.trail) {
            if (e is VoltaBracket && _closesAlt(m)) _consumed.add(e);
            if (e is Barline &&
                (e.type == BarlineType.repeatBackward ||
                    e.type == BarlineType.repeatBoth) &&
                _closesRepeatBarline(m)) {
              _consumed.add(e);
            }
          }
        }
      }
    }
  }

  /// The sections of the plan, or null when the marks do not nest.
  List<_Section>? _sections(
    List<bool> startRepeat,
    List<int?> endRepeat,
    List<VoltaBracket?> voltaStart,
    List<VoltaBracket?> voltaStop,
  ) {
    final count = measureCount;
    final sections = <_Section>[];
    var m = 0;
    var implicitStart = 0;
    while (m < count) {
      if (!startRepeat[m] && endRepeat[m] == null && voltaStart[m] == null) {
        if (voltaStop[m] != null) return null;
        m++;
        continue;
      }
      final bodyStart = startRepeat[m] ? m : implicitStart;
      var j = m;
      int? firstVolta;
      while (j < count) {
        if (j > m && startRepeat[j]) return null;
        if (voltaStart[j] != null) {
          firstVolta = j;
          break;
        }
        if (endRepeat[j] != null) break;
        if (voltaStop[j] != null) return null;
        j++;
      }
      if (j >= count) return null; // a start with no end
      if (firstVolta == null) {
        sections.add(
          _Section('repeat', bodyStart, j, times: endRepeat[j] ?? 2),
        );
        m = j + 1;
        implicitStart = m;
        continue;
      }
      if (firstVolta == bodyStart || voltaStart[firstVolta]!.number != 1) {
        return null;
      }
      final alts = <_Section>[];
      var a = firstVolta;
      var times = 2;
      int next;
      while (true) {
        var b = a;
        var open = false;
        while (true) {
          if (b >= count ||
              (b > a && (voltaStart[b] != null || startRepeat[b]))) {
            open = true;
            break;
          }
          if (endRepeat[b] != null || voltaStop[b] != null) break;
          b++;
        }
        if (open) {
          // An ending with no stop runs to the next section: only the last
          // one may.
          if (alts.isEmpty) return null;
          alts.add(_Section('alt', a, b - 1, last: true));
          next = b;
          break;
        }
        if (endRepeat[b] != null) {
          alts.add(_Section('alt', a, b));
          times = endRepeat[b]! > times ? endRepeat[b]! : times;
          final following = b + 1 < count ? voltaStart[b + 1] : null;
          if (following == null || following.number <= voltaStart[a]!.number) {
            return null; // the last ending repeats back
          }
          a = b + 1;
          continue;
        }
        alts.add(_Section('alt', a, b, last: true));
        next = b + 1;
        break;
      }
      if (alts.length < 2) return null;
      sections.add(
        _Section(
          'repeat',
          bodyStart,
          firstVolta - 1,
          times: times < alts.length ? alts.length : times,
          hasAlternatives: true,
        ),
      );
      alts.first.first = true;
      for (var i = 0; i < alts.length; i++) {
        alts[i].index = i + 1;
      }
      sections.addAll(alts);
      m = next;
      implicitStart = m;
    }
    return sections;
  }

  bool _opensRepeat(int m) =>
      _opens[m]?.any((s) => s.kind == 'repeat') ?? false;
  bool _opensAlt(int m) => _opens[m]?.any((s) => s.kind == 'alt') ?? false;
  bool _closesAlt(int m) => _closes[m]?.any((s) => s.kind == 'alt') ?? false;

  /// Whether the plan draws a closing repeat barline after bar [m]: the end
  /// of a body with no endings, or of an ending but the last.
  bool _closesRepeatBarline(int m) {
    for (final s in _closes[m] ?? const <_Section>[]) {
      if (s.kind == 'repeat' && !s.hasAlternatives) return true;
      if (s.kind == 'alt' && !s.last) return true;
    }
    return false;
  }

  // ----------------------------------------------------------------- marks

  /// Ties, slurs and beams, kept only where LilyPond can close them.
  void _decideMarks(_VoiceStream v) {
    final events = v.events;
    for (final e in events) {
      for (final n in e.notes) {
        _marks.putIfAbsent(n, _Marks.new);
      }
      _marks.putIfAbsent(e.element, _Marks.new);
    }
    // Ties: the next event must start where this one ends and hold the
    // pitch.
    for (var i = 0; i < events.length; i++) {
      final e = events[i];
      if (e.isGrace) continue;
      _Event? next;
      for (var j = i + 1; j < events.length; j++) {
        if (!events[j].isGrace) {
          next = events[j];
          break;
        }
      }
      for (final n in e.notes) {
        final wants = n.tie == TieType.start || n.tie == TieType.inner;
        if (!wants) continue;
        final ok =
            next != null &&
            next.onset == e.end &&
            next.notes.any((x) => x.pitch.midiNumber == n.pitch.midiNumber);
        if (ok) {
          _marks[n]!.tie = true;
        } else {
          _warn(
            'A tie with no following note of the same pitch was dropped '
            '(LilyPond cannot end it).',
          );
        }
      }
      final chord = e.element;
      if (chord is Chord &&
          (chord.tie == TieType.start || chord.tie == TieType.inner) &&
          chord.notes.every((n) => n.tie == null)) {
        final ok =
            next != null &&
            next.onset == e.end &&
            chord.notes.every(
              (n) => next!.notes.any(
                (x) => x.pitch.midiNumber == n.pitch.midiNumber,
              ),
            );
        if (ok) _marks[chord]!.tie = true;
      }
    }
    // Slurs, per number: starts and stops that pair up.
    final open = <int, int>{}; // number -> event index of the start
    final starts = <(int, int)>{}; // (event, number)
    final stops = <(int, int)>{};
    for (var i = 0; i < events.length; i++) {
      final list = _slurEvents(events[i].element);
      // Stops first: a note can end one slur and start the next.
      for (final ev in list) {
        if (ev.type != SlurType.end) continue;
        final at = open[ev.number];
        if (at == null || at == i) continue;
        starts.add((at, ev.number));
        stops.add((i, ev.number));
        open.remove(ev.number);
      }
      for (final ev in list) {
        if (ev.type != SlurType.start) continue;
        if (open.containsKey(ev.number)) continue;
        open[ev.number] = i;
      }
    }
    var dropped = open.isNotEmpty;
    for (var i = 0; i < events.length; i++) {
      final list = _slurEvents(events[i].element);
      final tokens = _marks[events[i].element]!.slurs;
      for (final ev in list) {
        if (ev.type == SlurType.end && stops.contains((i, ev.number))) {
          tokens.add(_slurToken(ev.number, false));
        }
      }
      for (final ev in list) {
        if (ev.type == SlurType.start && starts.contains((i, ev.number))) {
          tokens.add(_slurToken(ev.number, true));
        } else if (ev.type != SlurType.inner &&
            !starts.contains((i, ev.number)) &&
            !stops.contains((i, ev.number))) {
          dropped = true;
        }
      }
    }
    if (dropped) {
      _warn('Slurs with no matching start or end were dropped.');
    }
    // Beams: main notes and each grace group on their own. A group that
    // starts again before it ends, or meets an unbeamed note, ends at its
    // last beamed note.
    final pairs = <(int, int)>[];
    var beamDropped = false;
    for (final grace in [false, true]) {
      int? open;
      int? last;
      void close() {
        if (open != null && last != null && last != open) {
          pairs.add((open!, last!));
        } else if (open != null) {
          beamDropped = true;
        }
        open = null;
        last = null;
      }

      for (var i = 0; i < events.length; i++) {
        final e = events[i];
        final element = e.element;
        if (element is! Note && element is! Chord) continue;
        if (e.isGrace != grace) {
          // A main note ends a grace group; graces do not end a main one.
          if (grace) close();
          continue;
        }
        final beam = _authorBeam(element);
        switch (beam) {
          case BeamType.start:
            if (open != null) {
              beamDropped = true;
              close();
            }
            open = i;
            last = i;
          case BeamType.end:
            if (open == null) {
              beamDropped = true;
            } else {
              last = i;
              close();
            }
          case BeamType.inner:
            if (open == null) {
              beamDropped = true;
            } else {
              last = i;
            }
          case null:
            if (open != null) {
              beamDropped = true;
              close();
            }
        }
      }
      close();
    }
    for (final (a, b) in pairs) {
      // LilyPond cannot beam a quarter or longer.
      var short = true;
      for (var i = a; i <= b; i++) {
        final e = events[i];
        if (e.isGrace != events[a].isGrace || e.notes.isEmpty) continue;
        final d = _durationOf(e.element)!;
        if (lyTypeValue(d.type) > LyFraction(1, 8)) short = false;
      }
      if (!short) {
        beamDropped = true;
        continue;
      }
      _marks[events[a].element]!.bracket = '[';
      _marks[events[b].element]!.bracket = ']';
    }
    if (beamDropped) {
      _warn('Beams with no matching start or end were left to LilyPond.');
    }
  }

  List<SlurEvent> _slurEvents(MusicalElement e) {
    List<SlurEvent> of(Note n) => n.slurs.isNotEmpty
        ? n.slurs
        : (n.slur == SlurType.start || n.slur == SlurType.end
              ? [SlurEvent(number: 1, type: n.slur!)]
              : const []);
    if (e is Note) return of(e);
    if (e is Chord) {
      final all = <SlurEvent>[];
      final seen = <String>{};
      for (final n in e.notes) {
        for (final ev in of(n)) {
          if (seen.add('${ev.number}/${ev.type}')) all.add(ev);
        }
      }
      if (all.isEmpty && (e.slur == SlurType.start || e.slur == SlurType.end)) {
        all.add(SlurEvent(number: 1, type: e.slur!));
      }
      return all;
    }
    return const [];
  }

  /// Slur numbers from 101 are phrasing slurs (as the Humdrum importer
  /// numbers them); other numbers above 1 need a spanner id.
  String _slurToken(int number, bool start) {
    final phrase = number >= 101;
    final id = phrase ? number - 100 : number;
    final prefix = id == 1 ? '' : '\\=$id';
    if (phrase) return '$prefix${start ? '\\(' : '\\)'}';
    return '$prefix${start ? '(' : ')'}';
  }

  // ----------------------------------------------------------------- voice

  void _voice(StringBuffer out, _VoiceStream v) {
    final w = _VoiceWriter(this, v, out);
    w.write();
  }

  // ----------------------------------------------------------------- music

  void _music(StringBuffer out) {
    out.writeln('music = <<');
    final groups = score.staffGroups;
    var index = 0;
    for (final g in groups) {
      final indices = [for (var i = 0; i < g.staves.length; i++) index + i];
      index += g.staves.length;
      final single =
          g.staves.length == 1 &&
          g.bracket == BracketType.none &&
          g.name == null &&
          g.abbreviation == null &&
          !g.connectBarlines;
      if (single) {
        _staff(out, indices.first, '  ');
        continue;
      }
      final (context, extra) = _groupContext(g);
      final with_ = <String>[
        ...extra,
        if (g.name != null) 'instrumentName = ${_lyText(g.name!)}',
        if (g.abbreviation != null)
          'shortInstrumentName = ${_lyText(g.abbreviation!)}',
      ];
      out.write('  \\new $context');
      if (with_.isNotEmpty) {
        out.write(' \\with {\n');
        for (final line in with_) {
          out.writeln('    $line');
        }
        out.write('  }');
      }
      out.writeln(' <<');
      for (final s in indices) {
        _staff(out, s, '    ');
      }
      out.writeln('  >>');
    }
    out.writeln('>>');
    out.writeln();
  }

  (String, List<String>) _groupContext(StaffGroup g) {
    switch (g.bracket) {
      case BracketType.brace:
        if (!g.connectBarlines) {
          _warn(
            'A brace whose barlines are not joined was written as a '
            'GrandStaff.',
          );
        }
        return (g.name != null ? 'PianoStaff' : 'GrandStaff', const []);
      case BracketType.bracket:
        return (g.connectBarlines ? 'StaffGroup' : 'ChoirStaff', const []);
      case BracketType.line:
        return (
          g.connectBarlines ? 'StaffGroup' : 'ChoirStaff',
          const ["systemStartDelimiter = #'SystemStartBar"],
        );
      case BracketType.none:
        return (
          g.connectBarlines ? 'StaffGroup' : 'ChoirStaff',
          const [r'\remove "System_start_delimiter_engraver"'],
        );
    }
  }

  void _staff(StringBuffer out, int s, String indent) {
    final staff = staves[s];
    if (_hasHarmony(s)) {
      out.writeln('$indent\\new ChordNames \\staff${lyLetters(s)}chords');
    }
    final tab = staff.isTablature;
    final context = tab ? 'TabStaff' : 'Staff';
    final with_ = <String>[
      if (staff.name != null) 'instrumentName = ${_lyText(staff.name!)}',
      if (staff.abbreviation != null)
        'shortInstrumentName = ${_lyText(staff.abbreviation!)}',
      if (tab) 'stringTunings = ${_tuning(staff)}',
      if (!tab && staff.lineCount != 5 && staff.lineCount > 0)
        "\\override StaffSymbol.line-count = #${staff.lineCount}",
    ];
    if (staff.capo != 0) {
      _warn('A capo has no LilyPond tablature setting here; dropped.');
    }
    out.write('$indent\\new $context = "s${s + 1}"');
    if (with_.isNotEmpty) {
      out.write(' \\with {\n');
      for (final line in with_) {
        out.writeln('$indent  $line');
      }
      out.write('$indent}');
    }
    out.writeln(' <<');
    for (final v in streams[s]) {
      out.writeln('$indent  \\new Voice = "${v.contextId}" \\${v.variable}');
    }
    out.writeln('$indent>>');
    for (final v in streams[s]) {
      final verses = _verseCount(v);
      for (var k = 0; k < verses; k++) {
        out.writeln(
          '$indent\\new Lyrics \\lyricsto "${v.contextId}" '
          '\\${v.variable}vers${lyLetters(k)}',
        );
      }
    }
    if (_hasFigures(s)) {
      out.writeln('$indent\\new FiguredBass \\staff${lyLetters(s)}figures');
    }
  }

  String _tuning(Staff staff) {
    final strings = [...staff.effectiveTabTuning.strings]
      ..sort((a, b) => a.midiNumber.compareTo(b.midiNumber));
    final pitches = [
      for (final s in strings)
        lyPitch(s.pitch) ??
            lyPitch(Pitch(step: s.pitch.step, octave: s.pitch.octave))!,
    ];
    return '\\stringTuning <${pitches.join(' ')}>';
  }

  // ---------------------------------------------------------------- lyrics

  int _verseCount(_VoiceStream v) {
    var count = 0;
    for (final e in v.events) {
      final note = e.notes.firstOrNull;
      final n = note?.syllables?.length ?? 0;
      if (n > count) count = n;
    }
    return count;
  }

  void _lyrics(StringBuffer out, int s) {
    for (final v in streams[s]) {
      final verses = _verseCount(v);
      for (var k = 0; k < verses; k++) {
        out.writeln('${v.variable}vers${lyLetters(k)} = \\lyricmode {');
        final items = <String>[];
        final sung = [
          for (final e in v.events)
            if (!e.isGrace && e.notes.isNotEmpty) e,
        ];
        for (final e in v.events) {
          if (e.isGrace && (e.notes.firstOrNull?.syllables?.length ?? 0) > k) {
            _warn('Lyrics under grace notes were dropped.');
          }
        }
        var hyphenBefore = false;
        for (var i = 0; i < sung.length; i++) {
          final syllables = sung[i].notes.first.syllables;
          final syl = syllables != null && k < syllables.length
              ? syllables[k]
              : null;
          if (syl == null) {
            items.add('_');
            continue;
          }
          var token = syl.italic
              ? '\\markup { \\italic ${lyString(syl.text)} }'
              : lyString(syl.text);
          if (syl.type == SyllableType.initial ||
              syl.type == SyllableType.middle) {
            // A hyphen needs a syllable after it.
            var later = false;
            for (var j = i + 1; j < sung.length && !later; j++) {
              final next = sung[j].notes.first.syllables;
              later = next != null && k < next.length;
            }
            token = later
                ? '$token --'
                : '$token $lyMagicPrefix--$lyMagicSuffix';
            final derived = hyphenBefore
                ? SyllableType.middle
                : SyllableType.initial;
            if (derived != syl.type) {
              token =
                  '$token ${lyMagicPrefix}syl=${syl.type.name}$lyMagicSuffix';
            }
            hyphenBefore = true;
          } else {
            final derived = hyphenBefore
                ? SyllableType.terminal
                : SyllableType.single;
            hyphenBefore = false;
            // A word held over notes with no syllable: an extender.
            var j = i + 1;
            var held = 0;
            while (j < sung.length) {
              final next = sung[j].notes.first.syllables;
              if (next != null && k < next.length) break;
              held++;
              j++;
            }
            if (held > 0 && j < sung.length) token = '$token __';
            if (derived != syl.type) {
              token =
                  '$token ${lyMagicPrefix}syl=${syl.type.name}$lyMagicSuffix';
            }
          }
          items.add(token);
        }
        // Twelve syllables to a line.
        for (var i = 0; i < items.length; i += 12) {
          final end = i + 12 < items.length ? i + 12 : items.length;
          out.writeln('  ${items.sublist(i, end).join(' ')}');
        }
        out.writeln('}');
        out.writeln();
      }
    }
  }

  // ----------------------------------------------- chord names and figures

  /// Elements of a lane (chord names, figures) on staff [s]: each with its
  /// onset.
  List<(LyFraction, MusicalElement)> _lane(
    int s,
    bool Function(MusicalElement) take,
  ) {
    final result = <(LyFraction, MusicalElement)>[];
    final staff = staves[s];
    for (var m = 0; m < staff.measures.length && m < measureCount; m++) {
      final measure = staff.measures[m];
      for (final number in _voiceNumbers(measure)) {
        var time = starts[m];
        void walk(List<MusicalElement> list, LyFraction scale) {
          for (final e in list) {
            if (e is Tuplet) {
              walk(e.elements, scale * _ratio(e));
              continue;
            }
            if (take(e)) result.add((_laneTime(e, m) ?? time, e));
            if (_rhythmic(e) && !_isGrace(e)) {
              time = time + lyDurationValue(_durationOf(e)!) * scale;
            }
          }
        }

        walk(_voiceList(measure, number) ?? const [], LyFraction.one);
      }
    }
    result.sort((a, b) => a.$1.compareTo(b.$1));
    return result;
  }

  /// Where a chord symbol with an [ChordSymbol.offset] stands: that far
  /// into bar [m]. Null for anything else, which stands where it is
  /// written.
  LyFraction? _laneTime(MusicalElement e, int m) {
    if (e is! ChordSymbol) return null;
    final offset = e.offset;
    if (offset == null || offset < 0 || offset.isNaN) return null;
    final f = _fraction(offset);
    if (f == null) return null;
    return starts[m] + f;
  }

  /// [value] as an exact fraction, for the note values and tuplets music
  /// uses; null for anything finer.
  static LyFraction? _fraction(double value) {
    const den = (1 << 10) * 3 * 3 * 5 * 7;
    final n = (value * den).round();
    if ((n / den - value).abs() > 1e-9) return null;
    return LyFraction(n, den);
  }

  bool _isHarmony(MusicalElement e) =>
      e is ChordSymbol ||
      (e is HarmonicLabel && (e.symbol ?? '').trim().isNotEmpty);

  bool _hasHarmony(int s) => _lane(s, _isHarmony).isNotEmpty;

  bool _hasFigures(int s) =>
      _lane(s, (e) => e is FiguredBass && e.figures.isNotEmpty).isNotEmpty;

  LyFraction get _end => measureCount == 0
      ? LyFraction.zero
      : starts[measureCount - 1] + actual[measureCount - 1];

  /// Writes a lane: each item lasts until the next; spacers fill gaps.
  void _writeLane(
    StringBuffer out,
    List<(LyFraction, MusicalElement)> items,
    String Function(MusicalElement e, String duration) token,
  ) {
    var time = LyFraction.zero;
    final parts = <String>[];
    for (var i = 0; i < items.length; i++) {
      final (at, e) = items[i];
      if (at < time) {
        _warn(
          'Two chord names or figures at one moment; the second was '
          'dropped.',
        );
        continue;
      }
      if (at > time) parts.add('s${_spacer(at - time)}');
      var next = i + 1 < items.length ? items[i + 1].$1 : _end;
      if (next <= at) {
        // A clashing next item, or the last one at the very end.
        next = at + LyFraction(1, 4);
      }
      parts.add(token(e, _spacer(next - at)));
      time = next;
    }
    for (var i = 0; i < parts.length; i += 8) {
      final end = i + 8 < parts.length ? i + 8 : parts.length;
      out.writeln('  ${parts.sublist(i, end).join(' ')}');
    }
  }

  String _spacer(LyFraction length) {
    final single = lyDurationFor(length);
    if (single != null) return lyDurationToken(single);
    return '1*${length.numerator}/${length.denominator}';
  }

  void _chordNames(StringBuffer out, int s) {
    final items = _lane(s, _isHarmony);
    if (items.isEmpty) return;
    out.writeln('staff${lyLetters(s)}chords = \\chordmode {');
    _writeLane(out, items, (e, duration) {
      if (e is ChordSymbol) return _chordSymbol(e, duration);
      // An analysis label (a Roman numeral, mostly) shares the lane; the
      // marker tells the importer it is not a chord symbol.
      final symbol = (e as HarmonicLabel).symbol!.trim();
      const marker = '${lyMagicPrefix}harm$lyMagicSuffix ';
      final chord = lyChordFromSymbol(symbol);
      if (chord == null) {
        return '$marker\\once \\override ChordName.text = ${lyString(symbol)} '
            'c$duration';
      }
      final back = lySymbolFromChord(chord.root, chord.modifiers, chord.bass);
      final body =
          '${chord.root}$duration${chord.modifiers.isEmpty ? '' : ':${chord.modifiers}'}${chord.bass == null ? '' : '/${chord.bass}'}';
      if (back != symbol) {
        return '$marker\\once \\override ChordName.text = ${lyString(symbol)} $body';
      }
      return '$marker$body';
    });
    out.writeln('}');
    out.writeln();
  }

  /// A chord symbol in chord mode: `fis2:m7.5-/e`, built from its root,
  /// kind, degrees and bass; `r` for "no chord", which ChordNames prints as
  /// N.C. What chord mode cannot spell (a literal, a quality given as text,
  /// a Neapolitan or augmented sixth) prints its text in place of a chord
  /// on its root (C for a literal), and the importer reads that text back.
  String _chordSymbol(ChordSymbol e, String duration) {
    if (e.isNoChord) return 'r$duration';
    final root = e.root;
    final rootName = root == null
        ? null
        : lyPitchName(root.step, root.alter.toDouble());
    final bass = e.bass;
    final bassName = bass == null
        ? null
        : lyPitchName(bass.step, bass.alter.toDouble());
    final modifiers = rootName == null || (bass != null && bassName == null)
        ? null
        : lyChordModeModifiers(e);
    if (modifiers == null) {
      return '\\once \\override ChordName.text = ${lyString(e.text)} '
          '${rootName ?? 'c'}$duration';
    }
    return '$rootName$duration'
        '${modifiers.isEmpty ? '' : ':$modifiers'}'
        '${bassName == null ? '' : '/$bassName'}';
  }

  void _figures(StringBuffer out, int s) {
    final items = _lane(s, (e) => e is FiguredBass && e.figures.isNotEmpty);
    if (items.isEmpty) return;
    out.writeln('staff${lyLetters(s)}figures = \\figuremode {');
    _writeLane(out, items, (e, duration) {
      final fb = e as FiguredBass;
      final figures = [for (final f in fb.figures) _figure(f)];
      return '<${figures.join(' ')}>$duration';
    });
    out.writeln('}');
    out.writeln();
  }

  String _figure(FigureElement f) {
    final numeral = f.numeral == null || f.numeral!.trim().isEmpty
        ? '_'
        : f.numeral!.trim().replaceAll(RegExp(r'[^0-9]'), '');
    final accidental = switch (f.accidental) {
      FigureAccidental.none => '',
      FigureAccidental.sharp => '+',
      FigureAccidental.flat => '-',
      FigureAccidental.natural => '!',
      FigureAccidental.doubleSharp => '++',
      FigureAccidental.doubleFlat => '--',
    };
    final suffix = switch (f.suffix) {
      FigureSuffix.slash => '/',
      FigureSuffix.tick => r'\\',
      FigureSuffix.extender || FigureSuffix.none => '',
    };
    if (f.suffix == FigureSuffix.extender) {
      _warn('Figured bass extenders were dropped.');
    }
    return '${numeral.isEmpty ? '_' : numeral}$accidental$suffix';
  }
}

/// Writes one voice across the whole piece.
class _VoiceWriter {
  _VoiceWriter(this.w, this.v, this.out);

  final _LyWriter w;
  final _VoiceStream v;
  final StringBuffer out;

  late final Staff staff = w.staves[v.staff];

  /// The duration written last (LilyPond carries it to the next note).
  String? _lastDuration;

  /// The staff the voice is drawn on now, relative to its own.
  int _cross = 0;

  /// `\voiceOne`... or `\oneVoice` in force, and the one for this bar
  /// on the voice's own staff.
  String _stems = 'oneVoice';

  /// The measure an open `\ottava` ends with.
  int? _ottavaEnd;

  /// A `repeatCommands` ending is open in this voice.
  bool _voltaOpen = false;

  /// Post-events waiting for the next event of the list.
  final List<String> _pending = [];

  /// `%{notemus:...%}` comments for the next element written.
  final List<String> _magicPending = [];

  /// A hairpin or text crescendo is open; whether time passed since it
  /// started (an end at the same moment would be empty), and where it
  /// started.
  bool _hairpinOpen = false;
  bool _hairpinTimed = false;
  LyFraction? _hairpinAt;

  /// Whether a dynamic close enough after the open hairpin ends it.
  bool _hairpinEndsItself = false;

  /// The last moments an absolute dynamic and a hairpin were written: one
  /// of each per moment.
  LyFraction? _dynamicAt;
  LyFraction? _spanAt;

  /// Dynamics of the voice in order, with their bars and moments, to look
  /// ahead.
  late final List<(int, LyFraction, Dynamic)> _dynamics = () {
    final result = <(int, LyFraction, Dynamic)>[];
    for (final m in v.bars.keys.toList()..sort()) {
      final waiting = <Dynamic>[];
      var time = w.starts[m];
      void walk(List<MusicalElement> list, LyFraction scale) {
        for (final e in list) {
          if (e is Tuplet) {
            walk(e.elements, scale * w._ratio(e));
          } else if (e is Dynamic) {
            waiting.add(e);
          } else if (_rhythmic(e)) {
            for (final d in waiting) {
              result.add((m, time, d));
            }
            waiting.clear();
            if (!_isGrace(e)) {
              time = time + lyDurationValue(_durationOf(e)!) * scale;
            }
          }
        }
      }

      walk(v.bars[m]!, LyFraction.one);
      for (final d in waiting) {
        result.add((m, w.starts[m] + w.actual[m], d));
      }
    }
    return result;
  }();

  /// The bar number LilyPond counts for the bar being written.
  int _barNumber = 1;

  /// A staff whose bars carry no numbers at all says so once.
  late final bool _unnumbered =
      staff.measures.isNotEmpty &&
      staff.measures.every((m) => m.number == null);
  int _measure = 0;

  /// Index in [v.events] of the next event written.
  int _next = 0;

  final StringBuffer _line = StringBuffer();

  void _emit(String token) {
    if (token.isEmpty) return;
    if (_line.isNotEmpty) _line.write(' ');
    _line.write(token);
  }

  void _flushLine() {
    if (_line.isEmpty) return;
    out.writeln('  $_line');
    _line.clear();
  }

  void write() {
    final usesBeams = v.events.any((e) => _authorBeam(e.element) != null);
    final head = <String>[];
    final t = staff.transposition;
    if (t != null && !t.isConcertPitch) {
      final name = _transposition(t);
      if (name != null) head.add('\\transposition $name');
    }
    if (usesBeams) head.add('\\autoBeamOff');
    if (_unnumbered && v.rank == 0) {
      head.add('${lyMagicPrefix}nonumbers$lyMagicSuffix');
    }
    if (w._verseCount(v) > 0) head.add("\\set melismaBusyProperties = #'()");
    if (head.isNotEmpty) out.writeln('  ${head.join(' ')}');
    for (var m = 0; m < w.measureCount; m++) {
      _measure = m;
      _bar(m);
    }
    if (_hairpinOpen) {
      w._warn('A hairpin at the very end of the music was dropped.');
    }
  }

  /// The sounding pitch of a written middle C, as `\transposition` takes it.
  String? _transposition(Transposition t) {
    final steps = t.diatonic + 7 * t.octaveChange;
    final semis = t.semitones;
    final octave = 4 + (steps >= 0 ? steps ~/ 7 : -((-steps + 6) ~/ 7));
    final step = ((steps % 7) + 7) % 7;
    const natural = [0, 2, 4, 5, 7, 9, 11];
    final naturalSemis = natural[step] + 12 * (octave - 4);
    final name = lyPitchName(lySteps[step], (semis - naturalSemis).toDouble());
    if (name == null || octave < -1 || octave > 9) {
      w._warn('An instrument transposition LilyPond cannot name was dropped.');
      return null;
    }
    return '$name${lyOctaveMarks(octave)}';
  }

  void _bar(int m) {
    final list = v.bars[m];
    final measure = m < staff.measures.length ? staff.measures[m] : null;
    // Repeat sections opening here.
    for (final section in w._opens[m] ?? const <_Section>[]) {
      _flushLine();
      if (section.kind == 'repeat') {
        out.writeln('  \\repeat volta ${section.times} {');
      } else {
        if (section.first) out.writeln('  \\alternative {');
        out.writeln('  {');
      }
    }
    _lastDuration = null;
    _barTime = w.starts[m];
    // Timing: pickup, irregular bars, bar numbers, breaks.
    final timing = <String>[];
    final e = w.nominal[m];
    final l = w.actual[m];
    final pickup = m == 0 && l < e;
    if (pickup) {
      timing.add('\\partial ${lyLengthToken(l)}');
      _barNumber = 0;
    } else if (m > 0) {
      _barNumber++;
    }
    if (!pickup && l != e) {
      timing.add(
        '\\set Timing.measureLength = #(ly:make-moment '
        '${l.numerator}/${l.denominator})',
      );
    } else if ((m > 0 &&
            w.actual[m - 1] != w.nominal[m - 1] &&
            !(m == 1 && w.actual[0] < w.nominal[0])) ||
        w._opensAlt(m)) {
      // Back to the meter after an irregular bar; and at every ending,
      // where LilyPond rewinds the timing to the first ending's start.
      timing.add(
        '\\set Timing.measureLength = #(ly:make-moment '
        '${e.numerator}/${e.denominator})',
      );
    }
    final first = w.staves.first;
    final scoreNumber = m < first.measures.length
        ? first.measures[m].number
        : null;
    if (scoreNumber != null && scoreNumber != _barNumber) {
      timing.add('\\set Score.currentBarNumber = #$scoreNumber');
      _barNumber = scoreNumber;
    }
    if (v.rank == 0 && measure != null) {
      if (measure.number == null && !_unnumbered) {
        timing.add('${lyMagicPrefix}nonumber$lyMagicSuffix');
      } else if (measure.number != _barNumber) {
        timing.add('${lyMagicPrefix}number=${measure.number}$lyMagicSuffix');
      }
      if (measure.isImplicit != pickup) {
        timing.add(
          '$lyMagicPrefix${measure.isImplicit ? 'implicit' : 'counted'}'
          '$lyMagicSuffix',
        );
      }
      if (measure.isIrregular) {
        timing.add('${lyMagicPrefix}irregular$lyMagicSuffix');
      }
    }
    if (v.staff == 0 && v.rank == 0 && m > 0 && measure != null) {
      if (measure.breakBefore == MeasureBreak.page) {
        // LilyPond picks its own pages: a forced page break would
        // overfill them. The bar still starts a system.
        timing.add('\\break ${lyMagicPrefix}pagebreak$lyMagicSuffix');
      } else if (measure.breakBefore == MeasureBreak.system) {
        timing.add('\\break');
      }
    }
    if (list == null) {
      // Silent in this bar: it only waits.
      for (final t in timing) {
        _emit(t);
      }
      _emit('s1*${l.numerator}/${l.denominator}');
      _barTime = w.starts[m] + l;
      _hairpinTimed = _hairpinTimed || _hairpinOpen;
      _endBar(m);
      return;
    }
    // Stems: one voice or several in this bar.
    final present = measure == null ? const <int>[] : _present(measure);
    final stems = present.length <= 1
        ? 'oneVoice'
        : switch (present.indexOf(v.number)) {
            0 => 'voiceOne',
            1 => 'voiceTwo',
            2 => 'voiceThree',
            3 => 'voiceFour',
            final i => i.isEven ? 'voiceThree' : 'voiceFour',
          };
    final edges = w._edges(list);
    final leading = Set<MusicalElement>.identity()..addAll(edges.lead);
    final trailing = Set<MusicalElement>.identity()..addAll(edges.trail);
    // A meter goes before the timing commands, which it would reset.
    for (final x in list) {
      if (x is TimeSignature && leading.contains(x)) {
        _element(x, trailing: false);
      }
    }
    for (final t in timing) {
      _emit(t);
    }
    if (stems != _stems) {
      _emit('\\$stems');
      _stems = stems;
    }
    if (!list.any((x) => _rhythmic(x) || x is Tuplet)) {
      // Present but silent: the voice still holds this bar.
      _emit('${lyMagicPrefix}keep$lyMagicSuffix');
    }
    final main = <MusicalElement>[
      for (final x in list)
        if (!(x is TimeSignature && leading.contains(x)) &&
            !trailing.contains(x))
          x,
    ];
    _list(main);
    _flushPending();
    // Fill a short voice to the bar's length.
    final length = w._barRest(m, list) != null ? l : w._length(list);
    if (length < l) {
      final gap = l - length;
      _emit('s1*${gap.numerator}/${gap.denominator}');
      _barTime = w.starts[m] + l;
      if (_hairpinOpen) _hairpinTimed = true;
    } else if (length > l) {
      w._warn('A voice longer than its bar was written as it is.');
    }
    // Barlines last: what trails a bar's music is drawn before its line.
    for (final x in list) {
      if (trailing.contains(x) && x is! Barline) _element(x, trailing: true);
    }
    _flushPending();
    for (final x in list) {
      if (trailing.contains(x) && x is Barline) _element(x, trailing: true);
    }
    _flushPending();
    _endBar(m);
  }

  List<int> _present(Measure measure) => [
    for (final n in w._voiceNumbers(measure))
      if (w._voiceList(measure, n)?.any((e) => _rhythmic(e) || e is Tuplet) ??
          false)
        n,
  ];

  void _endBar(int m) {
    // A hairpin that no dynamic ends soon ends at the barline, unless it
    // started right there; then at the next one.
    final end = w.starts[m] + w.actual[m];
    final tooShort =
        _hairpinAt != null &&
        end - _hairpinAt! < LyFraction(1, 4) &&
        m + 1 < w.measureCount;
    final last = m == w.measureCount - 1;
    if (_hairpinOpen &&
        _hairpinTimed &&
        (last || (!_hairpinEndsItself && !tooShort))) {
      _emit('<>\\!');
      _hairpinOpen = false;
    }
    if (_ottavaEnd != null && _ottavaEnd! <= m) {
      _emit('\\ottava #0');
      _ottavaEnd = null;
    }
    _emit('|');
    _line.write(' % ${m + 1}');
    _flushLine();
    for (final section in w._closes[m] ?? const <_Section>[]) {
      out.writeln('  }');
      if (section.kind == 'alt' && section.last) out.writeln('  }');
    }
  }

  // -------------------------------------------------------------- elements

  void _list(List<MusicalElement> list) {
    var i = 0;
    while (i < list.length) {
      final e = list[i];
      if (e is Tuplet) {
        if (e.actualNotes <= 0 ||
            e.normalNotes <= 0 ||
            e.actualNotes == e.normalNotes) {
          _list(e.elements);
        } else {
          _flushPending();
          _emit('\\tuplet ${e.actualNotes}/${e.normalNotes} {');
          _lastDuration = null;
          _list(e.elements);
          _flushPending();
          _emit('}');
          _lastDuration = null;
        }
        i++;
        continue;
      }
      if (_isGrace(e)) {
        // A run of grace notes, with the dynamics and texts between them,
        // is one \grace group.
        var j = i;
        final group = <MusicalElement>[];
        final between = <MusicalElement>[];
        while (j < list.length) {
          final x = list[j];
          if (_isGrace(x)) {
            group
              ..addAll(between)
              ..add(x);
            between.clear();
          } else if (!_rhythmic(x) && x is! Tuplet && _attachable(x)) {
            between.add(x);
          } else {
            break;
          }
          j++;
        }
        _graceGroup(group);
        i = j - between.length;
        continue;
      }
      _element(e, trailing: false);
      i++;
    }
  }

  bool _attachable(MusicalElement e) =>
      e is Dynamic ||
      (e is MusicText &&
          e is! ChordSymbol &&
          e.type != TextType.rehearsal &&
          e.text.trim().isNotEmpty);

  void _graceGroup(List<MusicalElement> group) {
    final notes = [
      for (final e in group)
        if (_rhythmic(e)) e,
    ];
    bool all(OrnamentType t) =>
        notes.isNotEmpty &&
        notes.every((e) {
          final o = e is Note ? e.ornaments : (e as Chord).ornaments;
          return o.any((x) => x.type == t);
        });
    var command = 'grace';
    OrnamentType? consumed;
    if (all(OrnamentType.acciaccatura)) {
      command = 'acciaccatura';
      consumed = OrnamentType.acciaccatura;
    } else if (all(OrnamentType.appoggiaturaUp)) {
      command = 'appoggiatura';
      consumed = OrnamentType.appoggiaturaUp;
    }
    _emit('\\$command {');
    _lastDuration = null;
    for (final e in group) {
      _element(e, trailing: false, skipOrnament: consumed);
    }
    _flushPending();
    _emit('}');
    _lastDuration = null;
  }

  /// Post-events with no event to ride on: an empty chord carries them.
  void _flushPending() {
    if (_pending.isEmpty && _magicPending.isEmpty) return;
    final post = _takePending();
    if (post.isNotEmpty) _emit('<>$post');
  }

  /// The pending post-events, after writing the pending comments. One
  /// moment takes one absolute dynamic and one hairpin: LilyPond rejects a
  /// second, so the others become comments the importer reads. [at] is the
  /// moment they are written at.
  String _takePending([LyFraction? at]) {
    final now = at ?? _now();
    final kept = <String>[];
    for (final p in _pending) {
      final isSpan = _spanTokens.contains(p);
      final isDynamic = !isSpan && _absoluteDynamic(p);
      if ((isSpan && _spanAt == now) || (isDynamic && _dynamicAt == now)) {
        _magic('<>$p');
        continue;
      }
      if (isSpan) _spanAt = now;
      if (isDynamic) _dynamicAt = now;
      kept.add(p);
    }
    _pending.clear();
    for (final m in _magicPending) {
      _emit(m);
    }
    _magicPending.clear();
    return kept.join();
  }

  static const _spanTokens = {'\\<', '\\>', '\\cresc', '\\dim'};

  static bool _absoluteDynamic(String p) =>
      p.startsWith('\\') && lyDynamicTypes.containsKey(p.substring(1)) ||
      p.startsWith('_\\markup { \\dynamic');

  void _element(
    MusicalElement e, {
    required bool trailing,
    OrnamentType? skipOrnament,
  }) {
    switch (e) {
      case Note():
        _note(e, skipOrnament: skipOrnament);
      case Chord():
        _chord(e, skipOrnament: skipOrnament);
      case Rest():
        _rest(e);
      case Space():
        _event(e);
        _crossTo(0);
        _emit('s${_duration(e.duration)}${_takePending(_eventAt)}');
        _afterEvent();
      case Clef():
        final clef = '\\clef ${lyString(lyClefName(e.clefType))}';
        // A TabStaff draws its own clef, and LilyPond has no glyph for a
        // tablature clef written out: the importer reads the comment.
        final tab = e.clefType == ClefType.tab6 || e.clefType == ClefType.tab4;
        _emit(
          tab
              ? '$lyMagicPrefix\\clef "${e.clefType.name}"$lyMagicSuffix'
              : clef,
        );
      case KeySignature():
        _key(e);
      case TimeSignature():
        _time(e);
      case Barline():
        if (w._consumed.contains(e)) return;
        _emit('\\bar ${lyString(lyBarString(e.type))}');
      case VoltaBracket():
        _volta(e, trailing);
      case Dynamic():
        _dynamic(e, trailing);
      case ChordSymbol():
        break; // written in the ChordNames lane
      case MusicText():
        _text(e, trailing);
      case TempoMark():
        _tempo(e.beatUnit, e.bpm, e.text);
      case MetronomeMark():
        _tempo(e.beatUnit ?? DurationType.quarter, e.bpm, e.text);
      case RepeatMark():
        _repeatMark(e, trailing);
      case OctaveMark():
        _ottava(e);
      case Breath():
        _flushPending();
        _emit(switch (e.type) {
          BreathType.tick =>
            "\\once \\set breathMarkType = #'tickmark \\breathe",
          BreathType.upbow => "\\once \\set breathMarkType = #'upbow \\breathe",
          _ => '\\breathe',
        });
      case Caesura():
        _flushPending();
        _emit('\\caesura');
      case HarmonicLabel():
      case FiguredBass():
        break; // written in their own lanes
      default:
        w._warn('${e.runtimeType} has no LilyPond spelling; dropped.');
    }
  }

  void _key(KeySignature k) {
    final mode = k.mode == KeyMode.none ? null : k.mode;
    final shift = lyModeFifths[mode ?? KeyMode.major] ?? 0;
    final tonic = lyMajorTonic(k.count + shift);
    final name = lyPitchName(tonic.step, tonic.alter) ?? 'c';
    _emit('\\key $name \\${lyModeCommand(mode)}');
  }

  void _time(TimeSignature t) {
    if (t.isFreeTime) {
      w._warn('Free time (no meter) was dropped; the meter in force stays.');
      return;
    }
    if (t.numerator <= 0 || t.denominator <= 0) return;
    final groups = t.additiveGroups;
    final common =
        (t.numerator == 4 && t.denominator == 4) ||
        (t.numerator == 2 && t.denominator == 2);
    if (common) {
      _emit(
        t.displayCommonTimeSignatureGlyphs
            ? '\\defaultTimeSignature'
            : '\\numericTimeSignature',
      );
    }
    if (groups != null && groups.length > 1) {
      _emit(
        "\\compoundMeter #'((${groups.map((g) => g.numerator).join(' ')} "
        "${t.denominator}))",
      );
    } else {
      _emit('\\time ${t.numerator}/${t.denominator}');
    }
  }

  void _volta(VoltaBracket e, bool trailing) {
    if (w._consumed.contains(e)) {
      // Written by the plan: only a label LilyPond would not draw itself
      // needs a word.
      final label = e.label;
      final sections = trailing ? w._closes[_measure] : w._opens[_measure];
      final index =
          sections?.where((s) => s.kind == 'alt').firstOrNull?.index ??
          e.number;
      final wanted = trailing ? null : '$index.';
      if ((label != wanted || e.number != index) &&
          !(label ?? '').contains(lyMagicSuffix)) {
        _magic(
          '${trailing ? 'voltastop' : 'voltastart'}:${e.number}'
          '${label == null ? '' : '=$label'}',
        );
        _flushPending();
      }
      return;
    }
    if (!w._fallbackRepeats) {
      w._warn(
        'An ending on a staff whose repeats differ from the first staff '
        'was dropped.',
      );
      return;
    }
    final label = lyString(e.label ?? '${e.number}.');
    final now = _now();
    if (trailing && !_voltaOpen) {
      // An ending that stops without starting: LilyPond would warn, the
      // importer still reads it.
      _emit(
        "$lyMagicPrefix\\set Score.repeatCommands = #'((volta #f))"
        '$lyMagicSuffix',
      );
      return;
    }
    _voltaOpen = !trailing;
    if (trailing) w._voltaStops.add(now);
    // A start at the moment an ending stops says both in one command: two
    // settings at one moment would keep only the second.
    final command = trailing
        ? "#'((volta #f))"
        : w._voltaStops.contains(now)
        ? "#'((volta #f) (volta $label))"
        : "#'((volta $label))";
    _scoreEvent('\\set Score.repeatCommands = $command');
  }

  void _dynamic(Dynamic d, bool trailing) {
    final last = trailing && _measure == w.measureCount - 1;
    if (d.type == DynamicType.crescendo || d.type == DynamicType.diminuendo) {
      final up = d.type == DynamicType.crescendo;
      final token = d.isHairpin
          ? (up ? '\\<' : '\\>')
          : (up ? '\\cresc' : '\\dim');
      if (last) {
        // Nothing left to draw it over.
        _magic('<>$token');
        return;
      }
      _pending.add(token);
      _hairpinOpen = true;
      _hairpinTimed = false;
      _hairpinAt = _now();
      // A later dynamic in this bar or the next ends it; else the barline
      // does.
      final i = _dynamics.indexWhere((x) => identical(x.$3, d));
      _hairpinEndsItself = false;
      if (i >= 0) {
        final start = _dynamics[i].$2;
        for (var j = i + 1; j < _dynamics.length; j++) {
          final (bar, at, next) = _dynamics[j];
          if (bar > _measure + 1) break;
          if (at <= start) continue;
          _hairpinEndsItself =
              next.customText == null &&
              (lyDynamicNames.containsKey(next.type) ||
                  next.type == DynamicType.crescendo ||
                  next.type == DynamicType.diminuendo);
          break;
        }
      }
      return;
    }
    final name = d.customText == null ? lyDynamicNames[d.type] : null;
    if (name != null) {
      if (last) {
        _magic('<>\\$name');
        return;
      }
      _pending.add('\\$name');
      // It ends an open hairpin, unless both start at the same moment.
      if (_hairpinOpen && _hairpinAt != _now()) _hairpinOpen = false;
      return;
    }
    final text =
        d.customText ??
        switch (d.type) {
          DynamicType.subito => 'subito',
          DynamicType.possibile => 'possibile',
          DynamicType.menoMosso => 'meno mosso',
          DynamicType.piuMosso => 'più mosso',
          _ => null,
        };
    if (text == null || text.trim().isEmpty) {
      w._warn('A dynamic of type ${d.type.name} with no text was dropped.');
      return;
    }
    _pending.add('_\\markup { \\dynamic ${lyString(text)} }');
  }

  void _text(MusicText t, bool trailing) {
    if (t.text.trim().isEmpty) return;
    if (trailing &&
        _measure == w.measureCount - 1 &&
        t.type != TextType.rehearsal) {
      // After the last note LilyPond has nothing to hang a text on.
      final dir = t.placement == TextPlacement.below ? '_' : '^';
      _magic('<>$dir\\markup { ${lyString(t.text)} }');
      if (t.type != TextType.expression || repeatTypeFromText(t.text) != null) {
        _magicPending.insert(
          _magicPending.length - 1,
          '${lyMagicPrefix}text=${t.type.name}$lyMagicSuffix',
        );
      }
      return;
    }
    if (t.type == TextType.rehearsal) {
      _scoreEvent('\\mark \\markup { \\box ${lyString(t.text)} }');
      return;
    }
    var markup = lyString(t.text);
    if (t.italic == true) markup = '\\italic $markup';
    if (t.bold == true) markup = '\\bold $markup';
    final dir = switch (t.placement) {
      TextPlacement.above => '^',
      TextPlacement.below => '_',
      TextPlacement.inside => '-',
    };
    if (t.type != TextType.expression || repeatTypeFromText(t.text) != null) {
      _magic('text=${t.type.name}');
    }
    _pending.add('$dir\\markup { $markup }');
  }

  void _tempo(DurationType unit, int? bpm, String? text) {
    final words = text != null && text.trim().isNotEmpty
        ? lyString(text)
        : null;
    if (words == null && (bpm == null || bpm <= 0)) {
      w._warn('A tempo mark with neither words nor beats was dropped.');
      return;
    }
    final parts = <String>['\\tempo'];
    if (words != null) parts.add(words);
    if (bpm != null && bpm > 0) parts.add('${lyTypeToken(unit)} = $bpm');
    _scoreEvent(parts.join(' '));
  }

  void _repeatMark(RepeatMark r, bool trailing) {
    final label = r.label;
    if (label == null &&
        (r.type == RepeatType.segno || r.type == RepeatType.coda)) {
      _scoreEvent(
        r.type == RepeatType.segno
            ? '\\segnoMark \\default'
            : '\\codaMark \\default',
      );
      return;
    }
    final text = label != null && label.trim().isNotEmpty
        ? label
        : _repeatText(r.type);
    if (label == null) {
      _magic('repeat=${r.type.name}');
    } else if (repeatTypeFromText(text) != r.type) {
      _magic('repeat=${r.type.name}:labeled');
    }
    _scoreEvent(
      '${trailing ? '\\textEndMark' : '\\textMark'} ${lyString(text)}',
    );
  }

  String _repeatText(RepeatType t) => switch (t) {
    RepeatType.segno => 'Segno',
    RepeatType.coda => 'Coda',
    RepeatType.dalSegno => 'D.S.',
    RepeatType.dalSegnoAlCoda => 'D.S. al Coda',
    RepeatType.dalSegnoAlFine => 'D.S. al Fine',
    RepeatType.daCapo => 'D.C.',
    RepeatType.daCapoAlCoda => 'D.C. al Coda',
    RepeatType.daCapoAlFine => 'D.C. al Fine',
    RepeatType.fine => 'Fine',
    RepeatType.toCoda => 'To Coda',
    _ => t.name,
  };

  void _ottava(OctaveMark o) {
    _flushPending();
    _emit('\\ottava #${o.octaveShift}');
    _ottavaEnd = o.endMeasure > o.startMeasure ? o.endMeasure : _measure;
  }

  void _magic(String directive) {
    _magicPending.add('$lyMagicPrefix$directive$lyMagicSuffix');
  }

  /// A Score-level event (tempo, marks): written once per moment; a copy on
  /// another staff or voice is a comment LilyPond skips, since LilyPond
  /// would reject two at one moment.
  void _scoreEvent(String code) {
    for (final m in _magicPending) {
      _emit(m);
    }
    _magicPending.clear();
    // One tempo, one rehearsal mark, one segno and one coda per moment;
    // text marks may stack, but not twice the same.
    final kind = switch (code.split(' ').first) {
      '\\tempo' => 'tempo',
      '\\mark' => 'mark',
      '\\segnoMark' => 'segno',
      '\\codaMark' => 'coda',
      _ => code,
    };
    final key = '${_now()}@$kind';
    if (!w._scoreEvents.add(key)) {
      if (code.contains(lyMagicSuffix)) {
        w._warn('A repeated score mark was dropped.');
        return;
      }
      _emit('$lyMagicPrefix$code$lyMagicSuffix');
      return;
    }
    _emit(code);
  }

  /// The moment the next element sits at.
  LyFraction _now() {
    if (_next < v.events.length && v.events[_next].measure == _measure) {
      return v.events[_next].onset;
    }
    return _barTime;
  }

  /// Where the voice is in the bar being written, past its last event.
  LyFraction _barTime = LyFraction.zero;

  /// Marks the next event as written.
  void _event(MusicalElement e) {
    if (_next < v.events.length && identical(v.events[_next].element, e)) {
      final ev = v.events[_next];
      _eventAt = ev.onset;
      _barTime = ev.end;
      _pendingTimed = ev.end > ev.onset;
      _next++;
    } else {
      _eventAt = _now();
      _pendingTimed = false;
    }
  }

  /// The onset of the event being written, and whether it lasts.
  LyFraction? _eventAt;
  bool _pendingTimed = false;

  /// After an event is written: an open hairpin has now covered time.
  void _afterEvent() {
    if (_hairpinOpen && _pendingTimed) _hairpinTimed = true;
  }

  String _duration(MusicDuration d) {
    final token = lyDurationToken(d);
    if (token == _lastDuration) return '';
    _lastDuration = token;
    return token;
  }

  void _crossTo(int move) {
    var target = v.staff + move;
    if (move != 0 && !_sameGroup(v.staff, target)) {
      w._warn(
        'A note on another staff outside its group was kept on its own '
        'staff.',
      );
      target = v.staff;
      move = 0;
    }
    if (move == _cross) return;
    // A hairpin cannot run from one staff to another: it ends here.
    if (_hairpinOpen && _hairpinTimed) {
      _flushPending();
      _emit('<>\\!');
      _hairpinOpen = false;
    }
    _emit('\\change Staff = "s${target + 1}"');
    _cross = move;
    // On another staff the voice meets that staff's own music: its note
    // columns shift aside (turning its stems would break its beams).
    _emit(move == 0 ? '\\shiftOff' : '\\shiftOn');
  }

  bool _sameGroup(int a, int b) {
    if (b < 0 || b >= w.staves.length) return false;
    var index = 0;
    for (final g in w.score.staffGroups) {
      final end = index + g.staves.length;
      if (a >= index && a < end) return b >= index && b < end;
      index = end;
    }
    return false;
  }

  String _ornaments(List<Ornament> ornaments, {OrnamentType? skip}) {
    final out = StringBuffer();
    for (final o in ornaments) {
      if (o.type == skip ||
          o.type == OrnamentType.arpeggio ||
          o.type == OrnamentType.glissando) {
        continue;
      }
      final script = lyOrnamentScripts[o.type];
      if (script == null) {
        w._warn('Ornament ${o.type.name} has no LilyPond script; dropped.');
        continue;
      }
      final below =
          !o.above ||
          o.type == OrnamentType.fermataBelow ||
          o.type == OrnamentType.fermataBelowInverted;
      out.write('${below ? '_' : ''}\\$script');
    }
    return out.toString();
  }

  String _articulations(List<ArticulationType> list) {
    final out = StringBuffer();
    for (final a in list) {
      final script = lyArticulationScripts[a];
      if (script == null) {
        w._warn('Articulation ${a.name} has no LilyPond script; dropped.');
        continue;
      }
      out.write(script);
    }
    return out.toString();
  }

  void _rest(Rest r) {
    _event(r);
    _crossTo(0);
    final ornaments = _ornaments(r.ornaments);
    final m = _measure;
    final isBar = w._barRest(m, v.bars[m]) == r;
    if (isBar) {
      final length = w.actual[m];
      final own = lyDurationValue(r.duration);
      final ratio = length / own;
      final d = own == length
          ? lyDurationToken(r.duration)
          : '${lyDurationToken(r.duration)}*${ratio.numerator}'
                '${ratio.denominator == 1 ? '' : '/${ratio.denominator}'}';
      _emit('R$d${_takePending(_eventAt)}$ornaments');
      _lastDuration = null;
      _afterEvent();
      return;
    }
    _emit('r${_duration(r.duration)}${_takePending(_eventAt)}$ornaments');
    _afterEvent();
  }

  String? _pitch(Note n) {
    final p = n.pitch;
    var name = lyPitch(p);
    if (name == null) {
      w._warn('Microtonal alterations LilyPond has no name for were rounded.');
      name = lyPitch(
        Pitch(step: p.step, octave: p.octave, alter: p.alter.roundToDouble()),
      );
      if (name == null) return null;
    }
    switch (n.accidentalParenthesis) {
      case AccidentalParenthesis.parentheses:
        return '$name?';
      case AccidentalParenthesis.brackets:
        w._warn(
          'Bracketed (editorial) accidentals were written as cautionary '
          'ones.',
        );
        return '$name?';
      case AccidentalParenthesis.none:
        return p.accidentalType != null ? '$name!' : name;
    }
  }

  String _tremolo(int strokes, DurationType type) =>
      strokes > 0 ? ':${lyTremoloNumber(strokes, type)}' : '';

  String _string(Note n) => n.tabString != null ? '\\${n.tabString}' : '';

  void _note(Note n, {OrnamentType? skipOrnament}) {
    _event(n);
    _crossTo(n.crossStaffMove);
    final pitch = _pitch(n);
    if (pitch == null) return;
    final marks = w._marks[n] ?? _Marks();
    if (n.duration.type == DurationType.maxima) {
      _emit("\\once \\override NoteHead.style = #'baroque");
    }
    final out = StringBuffer(pitch)
      ..write(_duration(n.duration))
      ..write(_tremolo(n.tremoloStrokes, n.duration.type));
    if (marks.tie) out.write('~');
    out
      ..write(_string(n))
      ..write(_articulations(n.articulations))
      ..write(_ornaments(n.ornaments, skip: skipOrnament));
    if (n.ornaments.any((o) => o.type == OrnamentType.arpeggio)) {
      out.write('\\arpeggio');
    }
    marks.slurs.forEach(out.write);
    if (marks.bracket != null) out.write(marks.bracket);
    out.write(_takePending(_eventAt));
    if (n.ornaments.any((o) => o.type == OrnamentType.glissando) &&
        _glissandoTarget(n)) {
      out.write('\\glissando');
    }
    _emit(out.toString());
    _afterEvent();
  }

  bool _glissandoTarget(MusicalElement e) {
    final i = v.events.indexWhere((x) => identical(x.element, e));
    final ok =
        i >= 0 &&
        i + 1 < v.events.length &&
        v.events[i + 1].notes.isNotEmpty &&
        v.events[i + 1].onset == v.events[i].end;
    if (!ok) w._warn('A glissando with no following note was dropped.');
    return ok;
  }

  void _chord(Chord c, {OrnamentType? skipOrnament}) {
    if (c.notes.isEmpty) {
      w._warn('A chord with no notes was written as a rest.');
      _event(c);
      _emit('r${_duration(c.duration)}${_takePending(_eventAt)}');
      _afterEvent();
      return;
    }
    _event(c);
    _crossTo(c.notes.first.crossStaffMove);
    final inner = <String>[];
    for (final n in c.notes) {
      final pitch = _pitch(n);
      if (pitch == null) continue;
      final b = StringBuffer(pitch);
      if (w._marks[n]?.tie ?? false) b.write('~');
      b
        ..write(_string(n))
        ..write(
          _articulations([
            for (final a in n.articulations)
              if (!c.articulations.contains(a)) a,
          ]),
        )
        ..write(
          _ornaments([
            for (final o in n.ornaments)
              if (!c.ornaments.any((x) => x.type == o.type)) o,
          ], skip: skipOrnament),
        );
      inner.add(b.toString());
    }
    final marks = w._marks[c] ?? _Marks();
    if (c.duration.type == DurationType.maxima) {
      _emit("\\once \\override NoteHead.style = #'baroque");
    }
    final out = StringBuffer('<${inner.join(' ')}>')
      ..write(_duration(c.duration))
      ..write(_tremolo(c.notes.first.tremoloStrokes, c.duration.type));
    if (marks.tie) out.write('~');
    out
      ..write(_articulations(c.articulations))
      ..write(_ornaments(c.ornaments, skip: skipOrnament));
    final all = [...c.ornaments, for (final n in c.notes) ...n.ornaments];
    if (all.any((o) => o.type == OrnamentType.arpeggio)) {
      out.write('\\arpeggio');
    }
    marks.slurs.forEach(out.write);
    if (marks.bracket != null) out.write(marks.bracket);
    out.write(_takePending(_eventAt));
    if (all.any((o) => o.type == OrnamentType.glissando) &&
        _glissandoTarget(c)) {
      out.write('\\glissando');
    }
    _emit(out.toString());
    _afterEvent();
  }
}

// ------------------------------------------------------------ chord symbols
//
// `\chordmode` describes a chord by the steps it stacks over the root, as
// the LilyPond Notation Reference ("Chord mode", "Extended and altered
// chords") documents it: `c:m7.5-^3/e` is a C chord, minor, up to the
// seventh, with a lowered fifth, without its third, over E. A chord symbol
// describes the same chord as a quality and a list of changes. Both
// directions go through the set of steps, so the importer and the exporter
// agree on every spelling. Written here (not in lilypond_syntax.dart) only
// because the exporter checks each spelling it writes by reading it back.

/// The steps of a chord over its root: degree (3, 5, 7, 9...) to its
/// alteration from the major or perfect interval (`b7` is 7 → -1).
typedef _Steps = Map<int, int>;

/// The steps each chord kind stands for. Thirteenth chords leave out the
/// eleventh, as both LilyPond and lead-sheet practice do.
const Map<ChordKind, Map<int, int>> _kindSteps = {
  ChordKind.major: {3: 0, 5: 0},
  ChordKind.minor: {3: -1, 5: 0},
  ChordKind.augmented: {3: 0, 5: 1},
  ChordKind.diminished: {3: -1, 5: -1},
  ChordKind.dominant: {3: 0, 5: 0, 7: -1},
  ChordKind.majorSeventh: {3: 0, 5: 0, 7: 0},
  ChordKind.minorSeventh: {3: -1, 5: 0, 7: -1},
  ChordKind.diminishedSeventh: {3: -1, 5: -1, 7: -2},
  ChordKind.augmentedSeventh: {3: 0, 5: 1, 7: -1},
  ChordKind.halfDiminished: {3: -1, 5: -1, 7: -1},
  ChordKind.majorMinor: {3: -1, 5: 0, 7: 0},
  ChordKind.majorSixth: {3: 0, 5: 0, 6: 0},
  ChordKind.minorSixth: {3: -1, 5: 0, 6: 0},
  ChordKind.dominantNinth: {3: 0, 5: 0, 7: -1, 9: 0},
  ChordKind.majorNinth: {3: 0, 5: 0, 7: 0, 9: 0},
  ChordKind.minorNinth: {3: -1, 5: 0, 7: -1, 9: 0},
  ChordKind.dominant11th: {3: 0, 5: 0, 7: -1, 9: 0, 11: 0},
  ChordKind.major11th: {3: 0, 5: 0, 7: 0, 9: 0, 11: 0},
  ChordKind.minor11th: {3: -1, 5: 0, 7: -1, 9: 0, 11: 0},
  ChordKind.dominant13th: {3: 0, 5: 0, 7: -1, 9: 0, 13: 0},
  ChordKind.major13th: {3: 0, 5: 0, 7: 0, 9: 0, 13: 0},
  ChordKind.minor13th: {3: -1, 5: 0, 7: -1, 9: 0, 13: 0},
  ChordKind.suspendedSecond: {2: 0, 5: 0},
  ChordKind.suspendedFourth: {4: 0, 5: 0},
  ChordKind.power: {5: 0},
};

/// The steps [modifiers] (what follows the `:` of a `\chordmode` chord)
/// stand for. The first item names the chord (`m`, `dim`, `aug`, `maj`,
/// `sus`, with an optional extension: `m7`, `maj9`, `sus4`, `7sus4`, `1`
/// for the root alone); the items after it, joined by `.`, add or alter
/// steps (`9-`, `11+`); the items after `^` remove steps. Unreadable items
/// are ignored, as a lenient reader should.
_Steps _lyChordSteps(String modifiers) {
  final steps = <int, int>{3: 0, 5: 0};
  if (modifiers.isEmpty) return steps;
  final caret = modifiers.indexOf('^');
  final head = caret < 0 ? modifiers : modifiers.substring(0, caret);
  final removals = caret < 0 ? '' : modifiers.substring(caret + 1);
  // The seventh a bare 7 means: minor, except after `maj` and `dim`.
  var seventh = -1;
  int base(int degree) => degree == 7 ? seventh : 0;
  int accidentals(String s) {
    var n = 0;
    for (final c in s.split('')) {
      n += c == '+' ? 1 : -1;
    }
    return n;
  }

  void sus(String word) {
    steps.remove(3);
    steps[word == 'sus2' ? 2 : 4] = 0;
  }

  final items = head.split('.').where((s) => s.isNotEmpty).toList();
  final item = RegExp(r'^(m|min|dim|aug|maj|sus)?(\d+)?([+\-]*)(sus[24]?)?$');
  for (var i = 0; i < items.length; i++) {
    final m = item.firstMatch(items[i]);
    if (m == null) continue;
    final word = m.group(1);
    var number = m.group(2) == null ? null : int.tryParse(m.group(2)!);
    final acc = accidentals(m.group(3)!);
    if (number != null && (number < 1 || number > 13)) continue;
    if (i == 0) {
      switch (word) {
        case 'm' || 'min':
          steps[3] = -1;
        case 'dim':
          steps[3] = -1;
          steps[5] = -1;
          seventh = -2;
        case 'aug':
          steps[5] = 1;
        case 'maj':
          seventh = 0;
          number ??= 7;
        case 'sus':
          sus(number == 2 ? 'sus2' : 'sus4');
          number = null;
      }
      if (number != null) {
        // The extension: the chord stacked up to [number].
        if (number == 1) {
          steps.clear();
        } else if (number == 6) {
          steps[6] = 0;
        } else if (number >= 7 && number.isOdd) {
          steps[7] = seventh;
          for (var d = 9; d <= number; d += 2) {
            if (d == 11 && number == 13) continue;
            steps[d] = 0;
          }
        } else if (number != 5) {
          steps[number] = 0;
        }
        if (acc != 0 && number != 1) steps[number] = base(number) + acc;
      }
    } else if (number != null) {
      if (word == 'sus') {
        sus(number == 2 ? 'sus2' : 'sus4');
      } else {
        steps[number] = base(number) + acc;
      }
    } else if (word == 'sus') {
      sus('sus4');
    }
    final suffix = m.group(4);
    if (suffix != null) sus(suffix);
  }
  for (final r in removals.split('.')) {
    final n = int.tryParse(r);
    if (n != null) steps.remove(n);
  }
  return steps;
}

/// The kind and degree changes that spell [steps] the way
/// [ChordSymbol.parse] spells the same chord: the kind that needs the
/// fewest changes, a third and a seventh never changed (they make another
/// kind), an altered ninth, eleventh or thirteenth an alteration and any
/// other extra step an addition.
(ChordKind, List<ChordDegree>) _lyChordKindOf(_Steps steps) {
  ChordKind? best;
  List<ChordDegree>? bestDegrees;
  var bestCost = 1 << 20;
  var bestAltered = 1 << 20;
  for (final MapEntry(key: kind, value: t) in _kindSteps.entries) {
    if (t[3] != steps[3]) continue;
    if (t.containsKey(7) && t[7] != steps[7]) continue;
    // A seventh on a chord with a third is the seventh kind's to say.
    if (steps.containsKey(7) && t.containsKey(3) && !t.containsKey(7)) {
      continue;
    }
    if (t.containsKey(4) && steps[4] != 0) continue;
    if (t.containsKey(2) && steps[2] != 0) continue;
    final degrees = <ChordDegree>[];
    var altered = 0;
    final all = {...t.keys, ...steps.keys}.toList()..sort();
    for (final d in all) {
      final want = steps[d];
      final has = t[d];
      if (want == null) {
        degrees.add(ChordDegree.subtract(d));
      } else if (has == null) {
        degrees.add(
          want != 0 && d >= 9 ? ChordDegree(d, want) : ChordDegree.add(d, want),
        );
      } else if (has != want) {
        degrees.add(ChordDegree(d, want));
        altered++;
      }
    }
    final cost = degrees.length;
    if (cost < bestCost || (cost == bestCost && altered < bestAltered)) {
      best = kind;
      bestDegrees = degrees;
      bestCost = cost;
      bestAltered = altered;
    }
  }
  if (best == null) {
    // No third-preserving kind: say every step.
    return (
      ChordKind.major,
      [
        for (final d in ({...steps.keys, 3, 5}.toList()..sort()))
          if (!steps.containsKey(d))
            ChordDegree.subtract(d)
          else if (d == 3 || d == 5)
            ChordDegree(d, steps[d]!)
          else
            ChordDegree.add(d, steps[d]!),
      ],
    );
  }
  return (best, bestDegrees!);
}

/// The steps of [symbol]: its kind's, with its degree changes made.
/// Null for a kind that is not a stack of steps (Neapolitan, augmented
/// sixths, pedal, Tristan, other).
_Steps? _symbolSteps(ChordSymbol symbol) {
  final t = _kindSteps[symbol.kind];
  if (t == null) return null;
  final steps = Map<int, int>.of(t);
  for (final d in symbol.degrees) {
    if (d.type == ChordDegreeType.subtract) {
      steps.remove(d.value);
    } else {
      steps[d.value] = d.alter;
    }
  }
  return steps;
}

/// Reads a `\chordmode` chord: [root], the [modifiers] after its `:` and
/// the [bass] after its `/`.
ChordSymbol lyChordSymbolFromChordMode(
  ChordStep root,
  String modifiers,
  ChordStep? bass,
) {
  final (kind, degrees) = _lyChordKindOf(_lyChordSteps(modifiers));
  return ChordSymbol(root: root, kind: kind, degrees: degrees, bass: bass);
}

/// The `\chordmode` modifiers (what follows the `:`) of [symbol], or null
/// when chord mode cannot say it and the exporter prints its text instead
/// (a literal, a quality given as text, a kind that is not a stack of
/// steps). The empty string is a major triad.
String? lyChordModeModifiers(ChordSymbol symbol) {
  if (symbol.root == null || symbol.kindText != null) return null;
  final steps = _symbolSteps(symbol);
  if (steps == null) return null;
  final third = steps[3];
  final fifth = steps[5];
  final seventh = steps[7];
  // The item that names the chord.
  String word;
  var base7 = -1;
  if (third == -1 && fifth == -1 && (seventh == null || seventh == -2)) {
    word = 'dim';
    base7 = -2;
  } else if (third == 0 && fifth == 1 && (seventh == null || seventh == -1)) {
    word = 'aug';
  } else if (third == -1) {
    word = 'm';
  } else if (third == 0 && seventh == 0) {
    word = 'maj';
    base7 = 0;
  } else {
    word = '';
  }
  // Its extension: the seventh and the plain ninth, eleventh, thirteenth
  // stacked on it.
  var ext = '';
  if (seventh != null) {
    var top = 7;
    if (steps[9] == 0) {
      top = steps[13] == 0 ? 13 : (steps[11] == 0 ? 11 : 9);
    }
    final acc = seventh - base7;
    ext = acc == 0 ? '$top' : '7${acc > 0 ? '+' * acc : '-' * -acc}';
  } else if (steps[6] == 0 && third != null) {
    ext = '6';
  }
  var head = '$word$ext';
  if (third == null) {
    // Suspended or bare: `sus4`, `7sus4`, `1.5` (a power chord).
    if (steps[4] == 0) {
      head = seventh != null ? '${ext}sus4' : 'sus4';
    } else if (steps[2] == 0) {
      head = seventh != null ? '${ext}sus2' : 'sus2';
    } else {
      head = '1';
    }
  }
  if (head.isEmpty) head = '5';
  final covered = _lyChordSteps(head);
  final base = <int, int>{7: base7};
  final adds = <String>[];
  final removals = <String>[];
  for (final d in ({...covered.keys, ...steps.keys}.toList()..sort())) {
    final want = steps[d];
    if (want == null) {
      removals.add('$d');
    } else if (covered[d] != want) {
      final acc = want - (base[d] ?? 0);
      adds.add('$d${acc > 0 ? '+' * acc : '-' * -acc}');
    }
  }
  var modifiers = [head, ...adds].join('.');
  if (removals.isNotEmpty) modifiers += '^${removals.join('.')}';
  if (modifiers == '5') modifiers = '';
  // Only what reads back as the same chord.
  final back = _lyChordKindOf(_lyChordSteps(modifiers));
  if (back.$1 != symbol.kind || !_sameDegrees(back.$2, symbol.degrees)) {
    return null;
  }
  return modifiers;
}

bool _sameDegrees(List<ChordDegree> a, List<ChordDegree> b) {
  if (a.length != b.length) return false;
  String key(ChordDegree d) => '${d.value}/${d.alter}/${d.type.index}';
  final ka = a.map(key).toList()..sort();
  final kb = b.map(key).toList()..sort();
  for (var i = 0; i < ka.length; i++) {
    if (ka[i] != kb[i]) return false;
  }
  return true;
}
