// lib/src/parsers/kern_exporter.dart
// Humdrum **kern export.
//
// Written from the Humdrum reference (humdrum.org) and checked against
// KernParser (an exact round trip for everything **kern expresses) and
// against Verovio's Humdrum reader, used only as an external validator.

import '../../core/core.dart';
import 'humdrum_syntax.dart';
import 'kern_parser.dart';
import 'kern_tokens.dart';
import 'parser_support.dart' show repeatTypeFromText;

/// Writes a [Score] as a Humdrum `**kern` document.
///
/// One `**kern` spine per staff (the lowest staff leftmost, as Humdrum
/// orders them), split with `*^` into one subspine per voice of a bar and
/// joined again with `*v` when the voices end; `*voiceN` names a subspine
/// whose model voice is not its position. Each staff that has them gets a
/// `**dynam` spine (dynamics and hairpins), one `**text` spine per verse,
/// a `**harm` spine (analysis labels) and a `**mxhm` spine (chord
/// symbols). Clefs, keys, meters, tempo, octave
/// marks and endings are tandem interpretations; text directions are
/// `!LO:TX` layout comments; the staff grouping is `!!!system-decoration`
/// with `*part`/`*staff`; the header goes to reference records.
///
/// What **kern cannot hold is dropped with a message in [warnings]: repeat
/// marks (segno, coda, D.C.), caesuras, tremolo strokes, tablature frets,
/// editorial accidental brackets, and tuplet brackets that the durations do
/// not imply (a duplet in 6/8 is written as dotted values).
class KernExporter {
  KernExporter._();

  /// Writes the whole [score].
  static String scoreToKern(Score score, {List<String>? warnings}) =>
      _KernWriter(score, warnings).write();

  /// Writes one [staff] as a one-staff document.
  static String staffToKern(Staff staff, {List<String>? warnings}) =>
      scoreToKern(Score.singleStaff(staff), warnings: warnings);
}

/// One element of a voice, placed in time.
class _Item {
  _Item(this.element, this.time, this.scale, this.tuplet);

  /// The outermost [Tuplet] of the voice that holds the element, or null.
  final Tuplet? tuplet;

  /// A `!LO:NM:tup=` hint to write before the element.
  String? tupletHint;

  final MusicalElement element;

  /// Onset from the start of the bar, whole notes.
  final HumRational time;

  /// Product of the enclosing tuplet ratios (normal/actual).
  final HumRational scale;

  bool get isEvent => _isEvent(element);

  bool get isGrace {
    final e = element;
    if (e is Note) return e.isGraceNote;
    if (e is Chord) {
      return e.notes.isNotEmpty && e.notes.every((n) => n.isGraceNote);
    }
    return false;
  }

  /// Row inside the time point: grace rows count up to the main row.
  int row = 0;
}

bool _isEvent(MusicalElement e) =>
    e is Note || e is Rest || e is Chord || e is Space;

/// An invisible rest that fills a voice to the end of its bar: Humdrum wants
/// every spine's rhythm complete, the model does not. Written with the
/// padding signifier, so the importer drops it again.
class _Padding extends MusicalElement {
  _Padding(this.duration);

  final HumRational duration;
}

/// One voice of one bar of one staff.
class _VoiceBar {
  _VoiceBar(this.number);

  final int number;
  final List<_Item> items = [];
  HumRational length = HumRational.zero;

  List<_Item> get events => [
    for (final i in items)
      if (i.isEvent) i,
  ];
}

/// What one staff needs beside its **kern spine.
class _StaffSpines {
  bool dynam = false;
  int verses = 0;
  bool harm = false;
  bool mxhm = false;
}

/// A column of one bar's layout.
class _Column {
  _Column(this.staff, this.kind, {this.sub = 0, this.verse = 0});

  final int staff;

  /// 'kern', 'dynam', 'text', 'harm' or 'mxhm'.
  final String kind;

  /// Subspine (voice slot) of a kern column, 0-based.
  final int sub;

  /// Verse of a text column, 0-based.
  final int verse;
}

/// One output line under construction.
class _Line {
  _Line(this.kind, int width, this.columns) : tokens = List.filled(width, '');

  /// The column layout the line was written in.
  final List<_Column> columns;

  /// 'interp', 'comment', 'data', 'barline'.
  final String kind;
  final List<String> tokens;

  /// Data lines: the staves with an onset on this line.
  final Set<int> onsets = {};
}

class _KernWriter {
  _KernWriter(this.score, this.warnings);

  final Score score;
  final List<String>? warnings;
  late final List<Staff> staves = score.allStaves;
  late final List<_StaffSpines> spines = [
    for (var i = 0; i < staves.length; i++) _StaffSpines(),
  ];

  final Set<String> _warned = {};
  void _warn(String message) {
    if (_warned.add(message)) warnings?.add(message);
  }

  /// voices[staff][measure]
  late final List<List<List<_VoiceBar>>> voices;
  late final int measureCount;

  /// Per staff, per subspine: the declared `*voiceN` (null: position).
  late final List<List<int?>> declared = [
    for (var i = 0; i < staves.length; i++) [null],
  ];

  /// Per staff, per subspine: the `*above`/`*below` state.
  late final List<List<int>> cross = [
    for (var i = 0; i < staves.length; i++) [0],
  ];

  /// Open ties by staff, voice number and pitch.
  final Set<String> openTies = {};

  /// Section label state for endings.
  int sectionIndex = 0;
  bool endingOpen = false;

  final List<_Line> lines = [];
  bool _usesParen = false;
  bool _usesPadding = false;
  bool _usesBracket = false;

  String write() {
    _collect();
    final out = StringBuffer();
    _header(out);
    _body();
    _hairpinEnds();
    for (final line in lines) {
      out.writeln(line.tokens.join('\t'));
    }
    // Editorial accidentals are user signifiers, declared at the end (RDF
    // records may stand anywhere in the file).
    if (_usesParen) {
      out.writeln(
        '!!!RDF**kern: $kernParenSignifier = editorial accidental, paren',
      );
    }
    if (_usesPadding) {
      out.writeln(
        '!!!RDF**kern: $kernPaddingSignifier = padding rest, not in the score',
      );
    }
    if (_usesBracket) {
      out.writeln(
        '!!!RDF**kern: $kernBracketSignifier = editorial accidental, bracket',
      );
    }
    return out.toString();
  }

  // -------------------------------------------------------------- collect

  void _collect() {
    measureCount = staves.fold<int>(
      0,
      (m, s) => s.measures.length > m ? s.measures.length : m,
    );
    voices = [
      for (var s = 0; s < staves.length; s++)
        [
          for (var m = 0; m < measureCount; m++)
            m < staves[s].measures.length
                ? _voiceBars(staves[s].measures[m], s)
                : <_VoiceBar>[],
        ],
    ];
  }

  List<_VoiceBar> _voiceBars(Measure measure, int staff) {
    final lists = <(int, List<MusicalElement>)>[];
    if (measure is MultiVoiceMeasure && measure.voices.isNotEmpty) {
      final sorted = measure.sortedVoices;
      for (var i = 0; i < sorted.length; i++) {
        lists.add((
          sorted[i].number,
          [if (i == 0) ...measure.elements, ...sorted[i].elements],
        ));
      }
    } else {
      lists.add((1, measure.elements));
    }
    final result = <_VoiceBar>[];
    for (final (number, elements) in lists) {
      final bar = _VoiceBar(number);
      var time = HumRational.zero;
      void walk(List<MusicalElement> list, HumRational scale, Tuplet? top) {
        for (final e in list) {
          if (e is Tuplet) {
            final ratio = e.actualNotes > 0 && e.normalNotes > 0
                ? HumRational(e.normalNotes, e.actualNotes)
                : HumRational(1);
            walk(e.elements, scale * ratio, top ?? e);
            continue;
          }
          final item = _Item(e, time, scale, top);
          bar.items.add(item);
          if (item.isEvent && !item.isGrace) {
            time = time + _length(e, scale);
          }
          _noteSpines(e, staff);
        }
      }

      walk(elements, HumRational(1), null);
      bar.length = time;
      _tupletHints(bar);
      result.add(bar);
    }
    return result;
  }

  /// Marks the tuplets that the importer's grouping rule would read back
  /// differently with a `!LO:NM:tup=` hint (`!LO:TUP` is Verovio's own
  /// namespace, which reads such a comment and then fails on the group).
  void _tupletHints(_VoiceBar bar) {
    final items = bar.items;
    if (!items.any((i) => i.tuplet != null)) return;
    final candidates = <KernTupletCandidate>[];
    for (final item in items) {
      final e = item.element;
      final d = switch (e) {
        Note n => n.duration,
        Chord c => c.duration,
        Rest r => r.duration,
        Space x => x.duration,
        _ => null,
      };
      if (!item.isEvent || d == null) {
        candidates.add(KernTupletCandidate(isEvent: item.isEvent));
        continue;
      }
      final scale = item.isGrace ? HumRational(1) : item.scale;
      final spelled = spellDuration(durationTypeValue(d.type) * scale);
      if (spelled == null) {
        candidates.add(KernTupletCandidate(isEvent: true, grace: item.isGrace));
        continue;
      }
      final dots = spelled.dots + d.dots;
      candidates.add(
        KernTupletCandidate(
          isEvent: true,
          grace: item.isGrace,
          ratio: spelled.actual == 1
              ? null
              : (actual: spelled.actual, normal: spelled.normal),
          written: durationTypeValue(spelled.type) * dotFactor(dots),
          base: durationTypeValue(spelled.type),
        ),
      );
    }
    // The model's groups, as runs.
    final wanted = <KernTupletRun>[];
    Tuplet? current;
    int? first;
    var last = -1;
    void flush() {
      if (current != null && first != null && last >= first!) {
        wanted.add(
          KernTupletRun(
            first!,
            last + 1,
            current!.actualNotes,
            current!.normalNotes,
          ),
        );
      }
      current = null;
      first = null;
      last = -1;
    }

    for (var i = 0; i < items.length; i++) {
      final t = items[i].tuplet;
      if (!identical(t, current)) {
        flush();
        current = t;
      }
      if (t != null && items[i].isEvent) {
        first ??= i;
        last = i;
      }
    }
    flush();
    String keyOf(KernTupletRun r) =>
        '${r.start}/${r.end}/${r.actual}/${r.normal}';
    // The grouping is recomputed only after a hint changed it, so a bar of
    // plain triplets costs one pass.
    Set<String>? got;
    for (final run in wanted) {
      if (run.actual <= 0 || run.normal <= 0) continue;
      got ??= {for (final r in groupKernTuplets(candidates)) keyOf(r)};
      if (got.contains(keyOf(run))) continue;
      got = null;
      var events = 0;
      for (var i = run.start; i < run.end; i++) {
        if (items[i].isEvent) events++;
      }
      final old = candidates[run.start];
      candidates[run.start] = KernTupletCandidate(
        isEvent: old.isEvent,
        grace: old.grace,
        ratio: old.ratio,
        written: old.written,
        base: old.base,
        hint: (actual: run.actual, normal: run.normal, events: events),
      );
      items[run.start].tupletHint = 'tup=${run.actual}/${run.normal}:e=$events';
    }
  }

  void _noteSpines(MusicalElement e, int staff) {
    if (e is Dynamic && kernDynamic(e) != null) spines[staff].dynam = true;
    if (e is HarmonicLabel && (e.symbol ?? '').isNotEmpty) {
      spines[staff].harm = true;
    }
    if (e is ChordSymbol) spines[staff].mxhm = true;
    final note = e is Chord ? e.notes.firstOrNull : (e is Note ? e : null);
    final verses = note?.syllables?.length ?? 0;
    if (verses > spines[staff].verses) spines[staff].verses = verses;
  }

  HumRational _written(MusicDuration d) =>
      durationTypeValue(d.type) * dotFactor(d.dots.clamp(0, kernMaxDots));

  HumRational _length(MusicalElement e, HumRational scale) {
    final d = switch (e) {
      Note n => n.duration,
      Chord c => c.duration,
      Rest r => r.duration,
      Space s => s.duration,
      _ => null,
    };
    if (d == null) return HumRational.zero;
    return _written(d) * scale;
  }

  // --------------------------------------------------------------- header

  /// Columns of a bar: staves bottom to top, each its voices then its
  /// annotation spines.
  List<_Column> _layout(List<int> voiceCounts) {
    final columns = <_Column>[];
    for (var s = staves.length - 1; s >= 0; s--) {
      for (var v = 0; v < voiceCounts[s]; v++) {
        columns.add(_Column(s, 'kern', sub: v));
      }
      if (spines[s].dynam) columns.add(_Column(s, 'dynam'));
      for (var v = 0; v < spines[s].verses; v++) {
        columns.add(_Column(s, 'text', verse: v));
      }
      if (spines[s].harm) columns.add(_Column(s, 'harm'));
      if (spines[s].mxhm) columns.add(_Column(s, 'mxhm'));
    }
    return columns;
  }

  late List<_Column> columns = _layout(List.filled(staves.length, 1));

  void _header(StringBuffer out) {
    void ref(String key, String? value) {
      if (value == null || value.trim().isEmpty) return;
      out.writeln('!!!$key: ${kernRecordText(value)}');
    }

    ref(kernComposerKey, score.composer);
    ref(kernTitleKey, score.title);
    ref(kernSubtitleKey, score.subtitle);
    ref(kernLyricistKey, score.lyricist);
    ref(kernArrangerKey, score.arranger);
    ref(kernCopyrightKey, score.copyright);
    final decoration = _decoration();
    if (decoration != null) ref(kernSystemDecorationKey, decoration);
    // Other reference records read from a Humdrum file come back as they
    // were.
    final refs = score.metadata[kernReferencesMetadataKey];
    if (refs is Map) {
      const regenerated = {
        kernComposerKey,
        kernTitleKey,
        kernSubtitleKey,
        kernLyricistKey,
        kernArrangerKey,
        kernCopyrightKey,
        kernSystemDecorationKey,
      };
      refs.forEach((key, values) {
        if (key is! String || regenerated.contains(key)) return;
        // User-signifier declarations describe the source's tokens, not
        // the ones written here.
        if (key.startsWith('RDF')) return;
        if (values is List) {
          for (final v in values) {
            if (v is String) ref(key, v);
          }
        }
      });
    }

    final width = columns.length;
    _Line line(String Function(_Column c) token) {
      final l = _Line('interp', width, columns);
      for (var c = 0; c < width; c++) {
        l.tokens[c] = token(columns[c]);
      }
      return l;
    }

    lines.add(
      line(
        (c) => switch (c.kind) {
          'kern' => '**kern',
          'dynam' => '**dynam',
          'text' => '**text',
          'mxhm' => '**mxhm',
          _ => '**harm',
        },
      ),
    );
    final parts = _partNumbers();
    lines.add(line((c) => '*part${parts[c.staff]}'));
    lines.add(line((c) => '*staff${c.staff + 1}'));
    final names = _names();
    if (names.any((n) => n.name != null)) {
      lines.add(
        line((c) {
          final n = names[c.staff].name;
          return c.kind == 'kern' && n != null
              ? '*I"${kernRecordText(n)}'
              : '*';
        }),
      );
    }
    // A group label the part grouping cannot carry (a bracket over several
    // instruments): `*IG"` on the group's first staff.
    final groupLabels = _groupLabels();
    if (groupLabels.any((g) => g.name != null)) {
      lines.add(
        line((c) {
          final n = groupLabels[c.staff].name;
          return c.kind == 'kern' && n != null
              ? '*IG"${kernRecordText(n)}'
              : '*';
        }),
      );
    }
    if (groupLabels.any((g) => g.abbreviation != null)) {
      lines.add(
        line((c) {
          final n = groupLabels[c.staff].abbreviation;
          return c.kind == 'kern' && n != null
              ? "*IG'${kernRecordText(n)}"
              : '*';
        }),
      );
    }
    if (names.any((n) => n.abbreviation != null)) {
      lines.add(
        line((c) {
          final n = names[c.staff].abbreviation;
          return c.kind == 'kern' && n != null
              ? "*I'${kernRecordText(n)}"
              : '*';
        }),
      );
    }
    if (staves.any((s) => s.transposition != null)) {
      lines.add(
        line((c) {
          final t = staves[c.staff].transposition;
          if (c.kind != 'kern' || t == null) return '*';
          final d = -(t.diatonic + 7 * t.octaveChange);
          final semis = -(t.chromatic + 12 * t.octaveChange);
          return '*ITrd${d}c$semis';
        }),
      );
    }
    if (staves.any((s) => s.lineCount != 5 && !s.isTablature)) {
      lines.add(
        line((c) {
          final s = staves[c.staff];
          return c.kind == 'kern' && s.lineCount != 5 && !s.isTablature
              ? '*stria${s.lineCount}'
              : '*';
        }),
      );
    }
    for (final s in staves) {
      if (s.tabTuning != null || s.capo != 0) {
        _warn('Tablature tuning and capo have no **kern spelling; dropped.');
      }
    }
  }

  /// `*partN` per staff: a named group of unnamed staves (a piano) is one
  /// part; every other staff is a part of its own.
  List<int> _partNumbers() {
    final parts = List.filled(staves.length, 0);
    var part = 0;
    var index = 0;
    for (final g in score.staffGroups) {
      final shared =
          g.staves.length > 1 &&
          g.name != null &&
          g.staves.every((s) => s.name == null && s.abbreviation == null);
      if (shared) part++;
      for (var i = 0; i < g.staves.length; i++) {
        if (!shared) part++;
        parts[index++] = part;
      }
    }
    return parts;
  }

  /// Per staff: the label of the group it opens, when *part cannot say it.
  List<({String? name, String? abbreviation})> _groupLabels() {
    final result = <({String? name, String? abbreviation})>[];
    for (final g in score.staffGroups) {
      final shared =
          g.staves.length > 1 &&
          g.name != null &&
          g.staves.every((s) => s.name == null && s.abbreviation == null);
      for (var i = 0; i < g.staves.length; i++) {
        result.add(
          i == 0 && !shared
              ? (name: g.name, abbreviation: g.abbreviation)
              : (name: null, abbreviation: null),
        );
      }
    }
    return result;
  }

  List<({String? name, String? abbreviation})> _names() {
    final result = <({String? name, String? abbreviation})>[];
    for (final g in score.staffGroups) {
      final shared =
          g.staves.length > 1 &&
          g.name != null &&
          g.staves.every((s) => s.name == null && s.abbreviation == null);
      for (final s in g.staves) {
        result.add(
          shared
              ? (name: g.name, abbreviation: g.abbreviation)
              : (name: s.name, abbreviation: s.abbreviation),
        );
      }
    }
    return result;
  }

  /// `!!!system-decoration` for the groups, or null when it would say only
  /// what *part already does.
  String? _decoration() {
    final items = <String>[];
    var index = 0;
    var needed = false;
    for (final g in score.staffGroups) {
      final names = [
        for (var i = 0; i < g.staves.length; i++) 's${index + i + 1}',
      ];
      index += g.staves.length;
      var inner = names.join(',');
      if (g.connectBarlines) inner = '($inner)';
      switch (g.bracket) {
        case BracketType.brace:
          inner = '{$inner}';
        case BracketType.bracket:
        case BracketType.line:
          inner = '[$inner]';
        case BracketType.none:
          break;
      }
      if (g.bracket == BracketType.line) {
        _warn('A line bracket has no Humdrum spelling; written as [ ].');
      }
      if (g.bracket == BracketType.none &&
          !g.connectBarlines &&
          g.staves.length > 1) {
        _warn(
          'A group of several staves with no bracket and unjoined barlines '
          'cannot be told from separate staves in Humdrum.',
        );
      }
      // Anything but the part grouping's default needs the record.
      final partDefault = g.staves.length == 1
          ? g.bracket == BracketType.none && !g.connectBarlines
          : g.bracket == BracketType.brace &&
                g.connectBarlines &&
                g.name != null;
      if (!partDefault) needed = true;
      items.add(inner);
    }
    return needed || staves.length > 1 ? items.join('') : null;
  }

  // ----------------------------------------------------------------- body

  void _body() {
    for (var m = 0; m < measureCount; m++) {
      _measure(m);
    }
    _openingBarline();
    // The closing barline.
    final last = measureCount - 1;
    final closing = _Line('barline', columns.length, columns);
    for (var c = 0; c < columns.length; c++) {
      final s = columns[c].staff;
      final end = last < 0 ? null : _endBarline(s, last);
      closing.tokens[c] = end == null
          ? '='
          : (end == BarlineType.final_ || end == BarlineType.lightHeavy
                ? '=='
                : '=${_barStyle(end, false)}');
    }
    lines.add(closing);
    lines.add(_fill('*-'));
  }

  _Line _fill(String token, [String kind = 'interp']) {
    final l = _Line(kind, columns.length, columns);
    for (var c = 0; c < columns.length; c++) {
      l.tokens[c] = token;
    }
    return l;
  }

  void _measure(int m) {
    // 1. Barline before the bar (none before a pickup). The first bar's
    // opening barline is invisible and goes after its opening clef, key
    // and meter, where Humdrum readers expect it.
    final firstMeasure = m == 0;
    if (!firstMeasure) {
      final line = _Line('barline', columns.length, columns);
      for (var c = 0; c < columns.length; c++) {
        line.tokens[c] = _barlineToken(columns[c].staff, m);
      }
      lines.add(line);
    } else if (!_isPickup(m) ||
        [
          for (var s = 0; s < staves.length; s++) s,
        ].any((s) => _startsWithRepeat(s, 0))) {
      // A pickup that opens a repeat needs its barline too (`=0!|:`).
      _deferredBarline = true;
    }

    // 2. Split or join to this bar's voice count.
    final counts = [
      for (var s = 0; s < staves.length; s++)
        voices[s][m].isEmpty ? 1 : voices[s][m].length,
    ];
    _manipulate(counts);

    // 3. Voice numbers that differ from the subspine positions.
    final decl = _Line('interp', columns.length, columns);
    var any = false;
    for (var c = 0; c < columns.length; c++) {
      decl.tokens[c] = '*';
      final col = columns[c];
      if (col.kind != 'kern') continue;
      final bars = voices[col.staff][m];
      final want = bars.isEmpty ? 1 : bars[col.sub].number;
      final have = declared[col.staff][col.sub] ?? (col.sub + 1);
      if (want != have) {
        decl.tokens[c] = '*voice$want';
        declared[col.staff][col.sub] = want;
        any = true;
      }
    }
    if (any) lines.add(decl);

    // 4. Time points.
    _measureBody(m);
  }

  bool _deferredBarline = false;

  void _openingBarline() {
    if (!_deferredBarline) return;
    _deferredBarline = false;
    final line = _Line('barline', columns.length, columns);
    for (var c = 0; c < columns.length; c++) {
      final s = columns[c].staff;
      final measure = staves[s].measures.isEmpty ? null : staves[s].measures[0];
      final number = measure?.number;
      line.tokens[c] =
          '=${number ?? ''}${_startsWithRepeat(s, 0) ? '!|:' : '-'}';
    }
    lines.add(line);
  }

  bool _isPickup(int m) {
    for (final s in staves) {
      if (m < s.measures.length) {
        final measure = s.measures[m];
        return measure.isImplicit &&
            (measure.number == null || measure.number == 0);
      }
    }
    return false;
  }

  void _manipulate(List<int> counts) {
    while (true) {
      final current = [
        for (var s = 0; s < staves.length; s++)
          columns.where((c) => c.kind == 'kern' && c.staff == s).length,
      ];
      var changed = false;
      final line = _Line('interp', columns.length, columns);
      // One staff joins per record: two staves' `*v` pairs side by side
      // would read as a single join across both spines (Verovio's reader
      // crashes on it).
      int? joining;
      for (final col in columns) {
        if (col.kind == 'kern' && counts[col.staff] < current[col.staff]) {
          joining = col.staff;
          break;
        }
      }
      final next = <int>[];
      for (var s = 0; s < staves.length; s++) {
        final diff = counts[s] - current[s];
        next.add(
          diff > 0
              ? current[s] + 1
              : (diff < 0 && s == joining ? current[s] - 1 : current[s]),
        );
      }
      for (var c = 0; c < columns.length; c++) {
        final col = columns[c];
        line.tokens[c] = '*';
        if (col.kind != 'kern') continue;
        final s = col.staff;
        final diff = counts[s] - current[s];
        if (diff > 0 && col.sub == current[s] - 1) {
          line.tokens[c] = '*^';
          changed = true;
        } else if (diff < 0 && s == joining && col.sub >= current[s] - 2) {
          line.tokens[c] = '*v';
          changed = true;
        }
      }
      if (!changed) return;
      lines.add(line);
      for (var s = 0; s < staves.length; s++) {
        if (next[s] > current[s]) {
          declared[s].add(null);
          cross[s].add(cross[s].last);
        } else if (next[s] < current[s]) {
          declared[s].removeLast();
          cross[s].removeLast();
        }
      }
      columns = _layout(next);
    }
  }

  // ------------------------------------------------------------- barlines

  BarlineType? _endBarline(int s, int m) {
    if (m >= voices[s].length) return null;
    for (final bar in voices[s][m]) {
      final items = bar.items;
      for (var i = items.length - 1; i >= 0; i--) {
        final e = items[i].element;
        if (items[i].isEvent) break;
        // In a voice with no events everything sits at position 0: a plain
        // barline followed by an ending's bracket is the one that opens the
        // ending, not the one that closes the bar.
        if (e is Barline &&
            e.type == BarlineType.single &&
            items.skip(i + 1).any((x) => x.element is VoltaBracket) &&
            !items.any((x) => x.isEvent)) {
          continue;
        }
        // A forward repeat opens the bar; it is never the barline that ends
        // it (in a voice with no events the two sit side by side).
        if (e is Barline && e.type != BarlineType.repeatForward) return e.type;
      }
    }
    return null;
  }

  bool _startsWithRepeat(int s, int m) {
    if (m >= voices[s].length) return false;
    for (final bar in voices[s][m]) {
      for (final item in bar.items) {
        if (item.isEvent) break;
        final e = item.element;
        if (e is Barline &&
            (e.type == BarlineType.repeatForward ||
                e.type == BarlineType.repeatBoth)) {
          return true;
        }
      }
    }
    return false;
  }

  String _barStyle(BarlineType type, bool startRepeat) {
    final end = switch (type) {
      BarlineType.single => '|',
      BarlineType.double || BarlineType.lightLight => '||',
      BarlineType.final_ || BarlineType.lightHeavy => '|!',
      BarlineType.heavy => '!',
      BarlineType.heavyLight => '!|',
      BarlineType.heavyHeavy => '!!',
      BarlineType.dashed => '.',
      BarlineType.tick => '`',
      BarlineType.short_ => "'",
      BarlineType.none => '-',
      BarlineType.repeatBackward || BarlineType.repeatBoth => ':|!',
      BarlineType.repeatForward => '',
    };
    if (!startRepeat) return end;
    if (end.isEmpty) return '!|:';
    return '$end:';
  }

  /// The barline between bar m-1 and bar m, for staff [s].
  String _barlineToken(int s, int m) {
    final measure = m < staves[s].measures.length
        ? staves[s].measures[m]
        : null;
    final number = measure?.number;
    final numberText =
        number == null || (measure!.isImplicit && number == 0 && m > 0)
        ? ''
        : '$number';
    final end = m > 0 ? _endBarline(s, m - 1) : null;
    final start = _startsWithRepeat(s, m);
    final style = end == null
        ? (start ? '!|:' : '')
        : _barStyle(
            end == BarlineType.repeatForward ? BarlineType.single : end,
            start,
          );
    return '=$numberText$style';
  }

  // ----------------------------------------------------------------- bar

  void _measureBody(int m) {
    // Measure length: the longest voice of any staff.
    var length = HumRational.zero;
    final times = <HumRational>{};
    for (var s = 0; s < staves.length; s++) {
      for (final bar in voices[s][m]) {
        if (bar.length > length) length = bar.length;
        for (final item in bar.items) {
          if (item.isEvent && !item.isGrace) times.add(item.time);
        }
      }
    }
    // Rows inside each time point: graces right-aligned before the main
    // row.
    final graceRows = <HumRational, int>{};
    for (var s = 0; s < staves.length; s++) {
      for (final bar in voices[s][m]) {
        final events = bar.events;
        var i = 0;
        while (i < events.length) {
          var j = i;
          while (j < events.length && events[j].isGrace) {
            j++;
          }
          final count = j - i;
          final t = j < events.length ? events[j].time : bar.length;
          if (count > 0) {
            graceRows[t] = count > (graceRows[t] ?? 0) ? count : graceRows[t]!;
            times.add(t);
          }
          i = j + 1;
        }
      }
    }
    for (var s = 0; s < staves.length; s++) {
      for (final bar in voices[s][m]) {
        final events = bar.events;
        var i = 0;
        while (i < events.length) {
          var j = i;
          while (j < events.length && events[j].isGrace) {
            j++;
          }
          final count = j - i;
          final t = j < events.length ? events[j].time : bar.length;
          final rows = graceRows[t] ?? 0;
          for (var k = 0; k < count; k++) {
            events[i + k].row = rows - count + k;
          }
          if (j < events.length) events[j].row = rows;
          i = j + 1;
        }
      }
    }
    // Voices that end before the bar does are padded to its end.
    final paddings = <(int, int, _Item)>[];
    for (var s = 0; s < staves.length; s++) {
      final bars = voices[s][m];
      for (var v = 0; v < bars.length; v++) {
        final end = bars[v].length;
        if (end < length) {
          for (final (at, d) in _paddingPieces(end, length)) {
            paddings.add((s, v, _Item(_Padding(d), at, HumRational(1), null)));
            times.add(at);
          }
        }
      }
    }
    for (final (_, _, item) in paddings) {
      item.row = graceRows[item.time] ?? 0;
    }
    // A chord symbol with an offset is written at that moment, on the
    // record of whatever else starts then (another staff's note, a padding
    // rest), with a null token in its own **kern spine: the importer reads
    // that back as the offset. A record needs an onset to have a time in
    // Humdrum, so a change where nothing in the score starts (inside a
    // note of a lone staff) cannot be written; it stays with the note it
    // is written before and loses its offset.
    final chordAt = Map<MusicalElement, HumRational>.identity();
    for (var s = 0; s < staves.length; s++) {
      for (final bar in voices[s][m]) {
        for (final item in bar.items) {
          final e = item.element;
          if (e is! ChordSymbol) continue;
          final t = _offsetTime(e.offset);
          if (t == null || t >= length || !times.contains(t)) continue;
          chordAt[e] = t;
        }
      }
    }
    final sorted = times.toList()..sort();
    // Slots: (time, row). The end slot is (length, 1 << 20).
    const endRow = 1 << 20;
    final slots = <(HumRational, int)>[];
    for (final t in sorted) {
      final rows = graceRows[t] ?? 0;
      for (var r = 0; r < rows; r++) {
        slots.add((t, r));
      }
      if (t < length || _hasMainAt(m, t)) slots.add((t, rows));
    }
    slots.add((length, endRow));

    // Non-events attach to the slot of the event they precede; the ones
    // after a voice's last event go where that voice ends.
    final before =
        <
          String,
          List<(int staff, int voiceIndex, MusicalElement e, bool trailing)>
        >{};
    String key(HumRational t, int row) => '$t@$row';
    for (var s = 0; s < staves.length; s++) {
      final bars = voices[s][m];
      for (var v = 0; v < bars.length; v++) {
        final items = bars[v].items;
        final pending = <MusicalElement>[];
        for (final item in items) {
          if (item.isEvent) {
            if (pending.isNotEmpty) {
              (before[key(item.time, item.row)] ??= []).addAll([
                for (final e in pending) (s, v, e, false),
              ]);
              pending.clear();
            }
          } else if (chordAt[item.element] case final t?) {
            (before[key(t, graceRows[t] ?? 0)] ??= []).add((
              s,
              v,
              item.element,
              false,
            ));
          } else {
            pending.add(item.element);
          }
        }
        if (pending.isNotEmpty && !items.any((i) => i.isEvent)) {
          // A voice with no events holds everything at position 0; an
          // ending's start is told from its stop by order.
          final seen = <int>{};
          var closed = false;
          final list =
              (before[key(
                    HumRational.zero,
                    graceRows[HumRational.zero] ?? 0,
                  )] ??=
                  []);
          for (final e in pending) {
            // After a closing barline, or a second time: the ending's end.
            if (e is Barline &&
                e.type != BarlineType.repeatForward &&
                e.type != BarlineType.single) {
              closed = true;
            }
            final stop = e is VoltaBracket && (closed || !seen.add(e.number));
            if (stop) {
              (before[key(length, endRow)] ??= []).add((s, v, e, true));
            } else {
              list.add((s, v, e, false));
            }
          }
        } else if (pending.isNotEmpty) {
          // Where the voice ends, when something else starts then; else at
          // the end of the bar (a line of its own there would split a held
          // note in the time it takes).
          final t = bars[v].length;
          final k = t < length
              ? key(t, graceRows[t] ?? 0)
              : key(length, endRow);
          (before[k] ??= []).addAll([for (final e in pending) (s, v, e, true)]);
        }
      }
    }

    // Events by slot.
    final at = <String, List<(int staff, int voiceIndex, _Item item)>>{};
    for (var s = 0; s < staves.length; s++) {
      final bars = voices[s][m];
      for (var v = 0; v < bars.length; v++) {
        for (final item in bars[v].events) {
          (at[key(item.time, item.row)] ??= []).add((s, v, item));
        }
      }
    }

    for (final (s, v, item) in paddings) {
      (at[key(item.time, item.row)] ??= []).add((s, v, item));
    }

    // Breath marks ride on the event before them.
    final breathAfter = Set<MusicalElement>.identity();
    for (var s = 0; s < staves.length; s++) {
      for (final bar in voices[s][m]) {
        MusicalElement? previous;
        for (final item in bar.items) {
          if (item.isEvent) {
            previous = item.element;
          } else if (item.element is Breath) {
            if (previous != null) {
              breathAfter.add(previous);
            } else {
              _warn(
                'A breath mark at the start of a bar has no **kern note '
                'to ride on; dropped.',
              );
            }
          }
        }
      }
    }

    for (final (t, row) in slots) {
      final k = key(t, row);
      _slot(
        m,
        before[k] ?? const [],
        at[k] ?? const [],
        breathAfter,
        end: row == endRow,
      );
    }
    // Octave marks end with their bar.
    _closeOctaves(m);
  }

  /// Onsets of non-grace events in bar m, cached per bar.
  int _mainTimesBar = -1;
  Set<HumRational> _mainTimes = {};

  /// Invisible rests from [from] to [to]: up to the next point a plain
  /// note value can reach (`24` steps after a sextuplet), then plain values,
  /// so no padding rest reads as part of a tuplet that runs into the
  /// barline.
  List<(HumRational, HumRational)> _paddingPieces(
    HumRational from,
    HumRational to,
  ) {
    final pieces = <(HumRational, HumRational)>[];
    var at = from;
    while (at < to && pieces.length < 64) {
      final rest = to - at;
      HumRational piece;
      if (!at.isDyadic) {
        piece = HumRational(1, at.denominator);
      } else if (!rest.isDyadic) {
        piece = rest; // a bar that itself ends inside a tuplet
      } else {
        piece = HumRational(1, 1 << 12);
        for (final type in DurationType.values) {
          final value = durationTypeValue(type);
          if (value <= rest) {
            piece = value;
            break;
          }
        }
      }
      if (piece > rest) piece = rest;
      pieces.add((at, piece));
      at = at + piece;
    }
    if (at < to) pieces.add((at, to - at));
    return pieces;
  }

  bool _hasMainAt(int m, HumRational t) {
    if (_mainTimesBar != m) {
      _mainTimesBar = m;
      _mainTimes = {
        for (var s = 0; s < staves.length; s++)
          for (final bar in voices[s][m])
            for (final e in bar.events)
              if (!e.isGrace) e.time,
      };
    }
    return _mainTimes.contains(t);
  }

  /// Open octave marks per staff column.
  final Map<int, String> _openOctave = {};

  void _closeOctaves(int m) {
    if (_openOctave.isEmpty) return;
    final line = _fill('*');
    for (var c = 0; c < columns.length; c++) {
      final col = columns[c];
      if (col.kind == 'kern' && col.sub == 0) {
        final open = _openOctave[col.staff];
        if (open != null) line.tokens[c] = '*X${open.substring(1)}';
      }
    }
    _openOctave.clear();
    lines.add(line);
  }

  int _column(int staff, int sub) {
    for (var c = 0; c < columns.length; c++) {
      final col = columns[c];
      if (col.kind == 'kern' && col.staff == staff && col.sub == sub) return c;
    }
    return -1;
  }

  int _annotationColumn(int staff, String kind, [int verse = 0]) {
    for (var c = 0; c < columns.length; c++) {
      final col = columns[c];
      if (col.staff == staff && col.kind == kind && col.verse == verse) {
        return c;
      }
    }
    return -1;
  }

  void _slot(
    int m,
    List<(int, int, MusicalElement, bool)> before,
    List<(int, int, _Item)> events,
    Set<MusicalElement> breathAfter, {
    required bool end,
  }) {
    final width = columns.length;
    // Interpretations per column, comments per column, annotations.
    final interps = <int, List<String>>{};
    final comments = <int, List<String>>{};
    final dynam = <int, List<String>>{};
    final harm = <int, List<String>>{};
    for (final (s, v, e, trailing) in before) {
      final c = _column(s, v);
      if (c < 0) continue;
      void interp(String token, [int? column]) =>
          (interps[column ?? c] ??= []).add(token);
      switch (e) {
        case Clef():
          interp('*clef${kernClef(e)}');
        case KeySignature():
          interp('*k[${kernKeySignature(e.count)}]');
          final designation = _keyDesignation(e);
          if (designation != null) interp(designation);
        case TimeSignature():
          interp(_meter(e));
          if (e.displayCommonTimeSignatureGlyphs &&
              e.numerator == 4 &&
              e.denominator == 4) {
            interp('*met(c)');
          } else if (e.displayCommonTimeSignatureGlyphs &&
              e.numerator == 2 &&
              e.denominator == 2) {
            interp('*met(c|)');
          }
        case TempoMark():
          if (e.bpm == null && (e.text ?? '').isNotEmpty) {
            // Words only: written below.
          } else if (e.bpm != null && e.bpm! > 0) {
            // *MM counts quarters: 180 eighths a minute are *MM90.
            final quarters = durationTypeValue(e.beatUnit).toDouble() * 4;
            interp('*MM${(e.bpm! * quarters).round()}');
          } else {
            _warn(
              'A tempo mark with no beats per minute has no **kern '
              'spelling; dropped.',
            );
          }
          // `mm`: words of the tempo mark, and its beat when it is not the
          // quarter `*MM` counts in (`[eighth]=152`).
          final words = [
            if (e.text != null && e.text!.isNotEmpty) e.text!,
            if (e.bpm != null && e.beatUnit != DurationType.quarter)
              '[${e.beatUnit.name}]=${e.bpm}',
          ].join(' ');
          if (words.isNotEmpty) {
            (comments[c] ??= []).add('!LO:TX:a:mm:t=${kernLayoutText(words)}');
          }
        case OctaveMark():
          final token = switch (e.type) {
            OctaveType.va8 => '*8va',
            OctaveType.vb8 => '*8ba',
            OctaveType.va15 => '*15ma',
            OctaveType.vb15 => '*15ba',
            OctaveType.va22 => '*22ma',
            OctaveType.vb22 => '*22ba',
          };
          interp(token);
          _openOctave[s] = token;
        case VoltaBracket():
          // A bracket before the bar's first event starts an ending; one
          // after its last ends it (the next label closes it).
          if (!trailing) {
            interp('*>${_sectionName(sectionIndex)}${e.number}');
            endingOpen = true;
          } else {
            _closeEndingAfter[s] = true;
          }
        case Dynamic():
          final token = kernDynamic(e);
          final dc = _annotationColumn(s, 'dynam');
          if (token != null && dc >= 0) (dynam[dc] ??= []).add(token);
        case HarmonicLabel():
          final hc = _annotationColumn(s, 'harm');
          final symbol = e.symbol;
          if (symbol != null && symbol.isNotEmpty && hc >= 0) {
            (harm[hc] ??= []).add(kernRecordText(symbol).replaceAll(' ', '_'));
          }
        case ChordSymbol():
          final mc = _annotationColumn(s, 'mxhm');
          final token = _mxhmToken(e);
          if (token != null && mc >= 0) (harm[mc] ??= []).add(token);
        case MusicText():
          if (e.text.trim().isNotEmpty) {
            final place = e.placement == TextPlacement.below ? 'b' : 'a';
            // Only an expression is a plain text direction; any other kind
            // is named, so it comes back as itself.
            final readsAsRepeat =
                e.text == kernSegnoText ||
                e.text == kernCodaText ||
                RepeatType.values.asNameMap()[e.text] != null ||
                repeatTypeFromText(e.text) != null;
            final type = e.type == TextType.expression && !readsAsRepeat
                ? ''
                : 'type=${e.type.name}:';
            (comments[c] ??= []).add(
              '!LO:TX:$place:$type${'t=${kernLayoutText(e.text)}'}',
            );
          }
        case Barline():
          break; // written on the barline record
        case Breath():
          break; // written on the event before
        case RepeatMark():
          // Written as the text it shows; read back as a repeat mark.
          final label = e.label;
          final text = label != null && label.isNotEmpty
              ? label
              : switch (e.type) {
                  RepeatType.segno => kernSegnoText,
                  RepeatType.coda => kernCodaText,
                  _ => e.type.name,
                };
          (comments[c] ??= []).add('!LO:TX:a:t=${kernLayoutText(text)}');
        default:
          _warn('${e.runtimeType} has no **kern spelling; dropped.');
      }
    }
    // Ending labels: a bar after a closed ending starts a new section.
    if (!end && _closeEndingAfter.isNotEmpty && events.isNotEmpty) {
      final opening = interps.values.any(
        (l) => l.any((t) => t.startsWith('*>')),
      );
      if (!opening) {
        sectionIndex++;
        for (final s in _closeEndingAfter.keys) {
          final c = _column(s, 0);
          if (c >= 0) {
            (interps[c] ??= []).add('*>${_sectionName(sectionIndex)}');
          }
        }
      } else {
        // A new ending starts right away: its label closes the last one.
      }
      _closeEndingAfter.clear();
    }

    // Cross-staff state per kern column.
    for (final (s, v, item) in events) {
      final c = _column(s, v);
      if (c < 0) continue;
      final hint = item.tupletHint;
      if (hint != null) (comments[c] ??= []).add('!LO:NM:$hint');
      final e = item.element;
      final note = e is Chord ? e.notes.firstOrNull : (e is Note ? e : null);
      final want = note?.crossStaffMove ?? cross[s][v];
      if (note != null && want != cross[s][v]) {
        final token = switch (want) {
          < 0 => '*above',
          > 0 => '*below',
          _ => cross[s][v] < 0 ? '*Xabove' : '*Xbelow',
        };
        (interps[c] ??= []).add(token);
        cross[s][v] = want;
      }
    }

    // Interpretation lines.
    final depth = interps.values.fold<int>(
      0,
      (a, l) => l.length > a ? l.length : a,
    );
    for (var i = 0; i < depth; i++) {
      final line = _Line('interp', width, columns);
      for (var c = 0; c < width; c++) {
        final list = interps[c];
        line.tokens[c] = list != null && i < list.length ? list[i] : '*';
      }
      lines.add(line);
    }
    // Everything after the opening clef, key and meter is inside bar 1.
    final emitsLine =
        events.isNotEmpty ||
        dynam.isNotEmpty ||
        harm.isNotEmpty ||
        comments.isNotEmpty;
    if (emitsLine) _openingBarline();
    // Comment lines.
    final cdepth = comments.values.fold<int>(
      0,
      (a, l) => l.length > a ? l.length : a,
    );
    for (var i = 0; i < cdepth; i++) {
      final line = _Line('comment', width, columns);
      for (var c = 0; c < width; c++) {
        final list = comments[c];
        line.tokens[c] = list != null && i < list.length ? list[i] : '!';
      }
      lines.add(line);
    }
    // The data line.
    final needLine =
        events.isNotEmpty || dynam.isNotEmpty || harm.isNotEmpty || cdepth > 0;
    if (!needLine) return;
    final data = _Line('data', width, columns);
    for (var c = 0; c < width; c++) {
      data.tokens[c] = '.';
    }
    dynam.forEach((c, list) => data.tokens[c] = list.join(' '));
    harm.forEach((c, list) => data.tokens[c] = list.join(' '));
    final lyricsTaken = <int>{};
    for (final (s, v, item) in events) {
      final c = _column(s, v);
      if (c < 0) continue;
      data.tokens[c] = _eventToken(
        s,
        v,
        item,
        breathAfter.contains(item.element),
      );
      if (item.element is! _Padding) data.onsets.add(s);
      // Lyrics.
      final e = item.element;
      final note = e is Chord ? e.notes.firstOrNull : (e is Note ? e : null);
      final syllables = note?.syllables;
      if (syllables != null) {
        for (var j = 0; j < syllables.length; j++) {
          final tc = _annotationColumn(s, 'text', j);
          if (tc < 0) continue;
          if (!lyricsTaken.add(tc)) {
            _warn(
              'Two voices of one staff sing at the same moment; only '
              "the first voice's lyrics were kept.",
            );
            continue;
          }
          data.tokens[tc] = _syllable(syllables[j]);
        }
      }
    }
    lines.add(data);
  }

  final Map<int, bool> _closeEndingAfter = {};

  /// [offset] (whole notes) as an exact time, for the note values and
  /// tuplets music uses; null for none or anything finer.
  static HumRational? _offsetTime(double? offset) {
    if (offset == null || offset.isNaN || offset < 0 || offset > 64) {
      return null;
    }
    const den = (1 << 10) * 3 * 3 * 5 * 7;
    final n = (offset * den).round();
    if ((n / den - offset).abs() > 1e-9) return null;
    return HumRational(n, den);
  }

  /// A chord symbol as a `**mxhm` token: its text with the Humdrum `-` for
  /// a flat root or bass ("B-7/F"), the spelling the importer reads. An
  /// alteration right after the root goes in parentheses ("C(b5)"), or it
  /// would read as the root's accidental. Null for text no data token can
  /// hold.
  String? _mxhmToken(ChordSymbol e) {
    final root = e.root;
    String text;
    if (root == null) {
      text = e.text; // N.C. or a literal
    } else {
      String step(ChordStep p) =>
          p.step + (p.alter > 0 ? '#' * p.alter : '-' * -p.alter);
      var suffix = e.suffix;
      if (suffix.startsWith(RegExp('[b#♭♯]'))) suffix = '($suffix)';
      final bass = e.bass;
      text = '${step(root)}$suffix${bass == null ? '' : '/${step(bass)}'}';
    }
    final token = kernRecordText(text.trim()).replaceAll(' ', '_');
    if (token.isEmpty || token == '.' || '*!='.contains(token[0])) {
      _warn('The chord symbol "$text" has no **mxhm spelling; dropped.');
      return null;
    }
    return token;
  }

  String _sectionName(int index) {
    var n = index;
    final out = StringBuffer();
    do {
      out.write(String.fromCharCode(0x41 + n % 26));
      n = n ~/ 26 - 1;
    } while (n >= 0);
    return out.toString().split('').reversed.join();
  }

  String? _keyDesignation(KeySignature key) {
    final mode = key.mode;
    if (mode == null || mode == KeyMode.none) return null;
    const majors = [
      'C',
      'G',
      'D',
      'A',
      'E',
      'B',
      'F#',
      'C#',
      'Cb',
      'Gb',
      'Db',
      'Ab',
      'Eb',
      'Bb',
      'F',
    ];
    String major(int count) {
      final c = count.clamp(-7, 7);
      return c >= 0 ? majors[c] : majors[15 + c];
    }

    // Each mode's tonic is a degree of the major scale of the signature.
    const degreeShift = {
      KeyMode.major: 0,
      KeyMode.dorian: 2,
      KeyMode.phrygian: 4,
      KeyMode.lydian: -1,
      KeyMode.mixolydian: 1,
      KeyMode.minor: 3,
      KeyMode.aeolian: 3,
      KeyMode.locrian: 5,
    };
    final tonic = major(
      key.count + (degreeShift[mode] ?? 0),
    ).replaceAll('b', '-');
    final suffix = switch (mode) {
      KeyMode.dorian => 'dor',
      KeyMode.phrygian => 'phr',
      KeyMode.lydian => 'lyd',
      KeyMode.mixolydian => 'mix',
      KeyMode.aeolian => 'aeo',
      KeyMode.locrian => 'loc',
      _ => '',
    };
    final lower =
        mode != KeyMode.major &&
        mode != KeyMode.lydian &&
        mode != KeyMode.mixolydian;
    final name = lower ? tonic.toLowerCase() : tonic;
    return '*$name:$suffix';
  }

  String _meter(TimeSignature ts) {
    if (ts.isFreeTime) return '*MX';
    final groups = ts.additiveGroups;
    if (groups != null && groups.isNotEmpty) {
      return '*M${groups.map((g) => g.numerator).join('+')}/${ts.denominator}';
    }
    return '*M${ts.numerator}/${ts.denominator}';
  }

  String _syllable(Syllable s) {
    var text = s.text.replaceAll('\t', ' ').replaceAll('\n', ' ');
    text = switch (s.type) {
      SyllableType.initial => '$text-',
      SyllableType.middle => '-$text-',
      SyllableType.terminal => '-$text',
      _ => text,
    };
    if (text == '.' ||
        text.startsWith('!') ||
        text.startsWith('*') ||
        text.startsWith('=') ||
        text.startsWith('\\')) {
      text = '\\$text';
    }
    return text;
  }

  // --------------------------------------------------------------- events

  String _eventToken(int s, int v, _Item item, bool breath) {
    final e = item.element;
    final voiceNumber = v;
    switch (e) {
      case Rest():
        final ornaments = [
          for (final o in e.ornaments) ?kernOrnament(o.type),
        ].join();
        return '${_duration(e.duration, item.scale)}r$ornaments${breath ? ',' : ''}';
      case Space():
        return '${_duration(e.duration, item.scale)}ryy';
      case _Padding():
        _usesPadding = true;
        return '${kernReciprocal(e.duration)}ryy$kernPaddingSignifier';
      case Note():
        return _noteToken(
          e,
          e.duration,
          item.scale,
          s,
          voiceNumber,
          breath: breath,
        );
      case Chord():
        final parts = <String>[];
        for (var i = 0; i < e.notes.length; i++) {
          parts.add(
            _noteToken(
              e.notes[i],
              e.duration,
              item.scale,
              s,
              voiceNumber,
              breath: breath && i == 0,
              beam: i == 0 ? e.beam : null,
              chordHead: i == 0,
              // What the chord carries as a whole rides on its first note,
              // which is where the importer reads the chord's from.
              extraArticulations: i == 0
                  ? [
                      for (final a in e.articulations)
                        if (!e.notes[0].articulations.contains(a)) a,
                    ]
                  : const [],
              extraOrnaments: i == 0
                  ? [
                      for (final o in e.ornaments)
                        if (!e.notes[0].ornaments.any((x) => x.type == o.type))
                          o,
                    ]
                  : const [],
            ),
          );
        }
        return parts.join(' ');
      default:
        return '.';
    }
  }

  String _duration(MusicDuration d, HumRational scale) {
    final undotted = durationTypeValue(d.type) * scale;
    return '${kernReciprocal(undotted)}${'.' * d.dots.clamp(0, kernMaxDots)}';
  }

  String _noteToken(
    Note n,
    MusicDuration duration,
    HumRational scale,
    int staff,
    int voice, {
    required bool breath,
    BeamType? beam,
    bool chordHead = true,
    List<ArticulationType> extraArticulations = const [],
    List<Ornament> extraOrnaments = const [],
  }) {
    final out = StringBuffer();
    // Slurs, in model order (the importer reads them in token order).
    final slurs = n.slurs.isNotEmpty
        ? n.slurs
        : (n.slur == SlurType.start || n.slur == SlurType.end
              ? [SlurEvent(number: 1, type: n.slur!)]
              : const <SlurEvent>[]);
    for (final ev in slurs) {
      if (ev.type == SlurType.inner) continue;
      final phrase = ev.number >= kernPhraseSlurBase;
      final depth = _slurDepth(staff, ev, phrase);
      if (depth == null) {
        _warn(
          'More than $_maxSlurDepth overlapping slurs on one staff; the '
          'extra ones were dropped.',
        );
        continue;
      }
      out.write('&' * depth);
      out.write(switch ((phrase, ev.type)) {
        (false, SlurType.start) => '(',
        (false, _) => ')',
        (true, SlurType.start) => '{',
        (true, _) => '}',
      });
    }
    out.write(
      _duration(
        n.isGraceNote ? duration : duration,
        n.isGraceNote ? HumRational(1) : scale,
      ),
    );
    final p = n.pitch;
    if (p.alter != p.alter.roundToDouble()) {
      _warn('Microtonal alterations have no **kern spelling; rounded.');
    }
    switch (n.accidentalParenthesis) {
      case AccidentalParenthesis.none:
        out.write(kernPitch(p, explicit: p.accidentalType != null));
      case AccidentalParenthesis.parentheses:
        out.write(kernPitch(p, explicit: false));
        if (p.alter == 0) out.write('n');
        out.write(kernParenSignifier);
        _usesParen = true;
      case AccidentalParenthesis.brackets:
        out.write(kernPitch(p, explicit: false));
        if (p.alter == 0) out.write('n');
        out.write(kernBracketSignifier);
        _usesBracket = true;
    }
    if (n.isGraceNote) out.write('qq');
    // Ties: a tie that starts while one is open on this pitch continues it.
    final tieKey = '$staff/$voice/${p.step}${p.octave}/${p.alter}';
    switch (n.tie) {
      case TieType.start:
        out.write(openTies.contains(tieKey) ? '_' : '[');
        openTies.add(tieKey);
      case TieType.inner:
        out.write('_');
        openTies.add(tieKey);
      case TieType.end:
        out.write(']');
        openTies.remove(tieKey);
      case null:
        openTies.remove(tieKey);
    }
    for (final a in [...n.articulations, ...extraArticulations]) {
      final token = kernArticulation(a);
      if (token == null) {
        _warn('Articulation ${a.name} has no **kern spelling; dropped.');
      } else {
        out.write(token);
      }
    }
    for (final o in [...n.ornaments, ...extraOrnaments]) {
      final token = kernOrnament(o.type);
      if (token == null) {
        _warn('Ornament ${o.type.name} has no **kern spelling; dropped.');
      } else {
        out.write(token);
      }
    }
    if (n.tremoloStrokes > 0) {
      _warn('Tremolo strokes have no **kern spelling; dropped.');
    }
    if (n.tabFret != null || n.tabString != null) {
      _warn('Tablature frets and strings have no **kern spelling; dropped.');
    }
    final b = chordHead ? (beam ?? n.beam) : null;
    if (b == BeamType.start) out.write('L');
    if (b == BeamType.end) out.write('J');
    if (breath) out.write(',');
    return out.toString();
  }

  /// Deepest `&` elision written. Slur number n is written at depth n-1 so
  /// it reads back as itself; Verovio's Humdrum reader crashes past three
  /// marks, so a higher number takes the shallowest depth free on its staff.
  static const _maxSlurDepth = 3;

  /// Open slurs by staff: depth -> model number.
  final Map<int, Map<int, int>> _openSlurs = {};

  int? _slurDepth(int staff, SlurEvent ev, bool phrase) {
    final base = phrase ? kernPhraseSlurBase : 1;
    final open = _openSlurs.putIfAbsent(staff * 2 + (phrase ? 1 : 0), () => {});
    final natural = ev.number - base;
    if (natural >= 0 && natural <= _maxSlurDepth) {
      // The number reads back as itself.
      if (ev.type == SlurType.start) {
        open[natural] = ev.number;
      } else {
        open.remove(natural);
      }
      return natural;
    }
    if (ev.type == SlurType.start) {
      for (var d = 0; d <= _maxSlurDepth; d++) {
        if (!open.containsKey(d)) {
          open[d] = ev.number;
          return d;
        }
      }
      return null;
    }
    // An end closes the depth its start took.
    for (final entry in open.entries) {
      if (entry.value == ev.number) {
        open.remove(entry.key);
        return entry.key;
      }
    }
    return null;
  }

  // -------------------------------------------------------------- hairpins

  /// Closes every hairpin (`<`, `>`) with `[`/`]` on the last line of the
  /// same staff before its next dynamic or the end of its bar, so other
  /// Humdrum readers draw a hairpin rather than a text.
  void _hairpinEnds() {
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.kind != 'data') continue;
      for (var c = 0; c < line.tokens.length; c++) {
        if (line.columns[c].kind != 'dynam') continue;
        final staff = line.columns[c].staff;
        final parts = line.tokens[c].split(' ');
        final cresc = parts.contains('<');
        final dim = parts.contains('>');
        if (!cresc && !dim) continue;
        int? endLine;
        int? endColumn;
        var barlines = 0;
        for (var j = i + 1; j < lines.length; j++) {
          final next = lines[j];
          if (next.kind == 'barline') {
            barlines++;
            if (barlines > 1 || endLine != null) break;
            continue;
          }
          if (next.kind != 'data') continue;
          final nc = _dynamColumnOf(next, staff);
          if (nc < 0) break;
          if (next.tokens[nc] != '.') break;
          if (next.onsets.contains(staff)) {
            endLine = j;
            endColumn = nc;
          }
          if (barlines == 1 && endLine != null) break;
        }
        if (endLine != null) {
          lines[endLine].tokens[endColumn!] = cresc ? '[' : ']';
        }
      }
    }
  }

  int _dynamColumnOf(_Line line, int staff) {
    for (var c = 0; c < line.columns.length; c++) {
      if (line.columns[c].kind == 'dynam' && line.columns[c].staff == staff) {
        return c;
      }
    }
    return -1;
  }
}
