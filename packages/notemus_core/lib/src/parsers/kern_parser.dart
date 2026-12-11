// lib/src/parsers/kern_parser.dart
// Humdrum **kern import (and the entry points for export).
//
// Written from the Humdrum reference (humdrum.org: "The Humdrum Syntax",
// "**kern", "**dynam", "**text", reference records and layout parameters).
// No code was ported from any Humdrum or Verovio implementation.

import '../../core/core.dart';
import 'humdrum_syntax.dart';
import 'import_guard.dart';
import 'kern_exporter.dart';
import 'kern_tokens.dart';
import 'parser_support.dart' show repeatTypeFromText;

/// Entry points for Humdrum `**kern` import and export.
///
/// [scoreFromKern] reads a whole Humdrum document: every `**kern` spine
/// becomes a [Staff] (the leftmost spine is the lowest staff, unless
/// `*staffN` says otherwise), spine splits become voices, `*part`/`*staff`
/// and `!!!system-decoration` group the staves, `**dynam` spines become
/// dynamics and hairpins, `**text`/`**silbe` spines become lyrics,
/// `**mxhm`/`**harm` become chord labels, and the reference records (`!!!COM`,
/// `!!!OTL`, ...) fill the score header and [Score.metadata]
/// (`'humdrum.references'`).
///
/// Like every importer in notemus_core it either returns or throws a
/// [FormatException] (see [ImportLimits]).
class KernParser {
  KernParser._();

  /// Imports a whole Humdrum document.
  static Score scoreFromKern(
    String source, {
    List<String>? warnings,
    ImportLimits limits = ImportLimits.defaults,
  }) => guardImport(
    'Humdrum',
    () => _KernReader(source, warnings, limits).read(),
  );

  /// Imports one staff (default: the top one) of a Humdrum document.
  static Staff parseKern(
    String source, {
    int staffIndex = 0,
    List<String>? warnings,
  }) => guardImport('Humdrum', () {
    final staves = scoreFromKern(source, warnings: warnings).allStaves;
    if (staffIndex < 0 || staffIndex >= staves.length) {
      throw FormatException(
        'Humdrum document has ${staves.length} staves; staff $staffIndex '
        'does not exist.',
      );
    }
    return staves[staffIndex];
  });

  /// Writes [score] as a Humdrum `**kern` document; see
  /// [KernExporter.scoreToKern].
  static String scoreToKern(Score score, {List<String>? warnings}) =>
      KernExporter.scoreToKern(score, warnings: warnings);
}

/// Reference record keys the reader maps to [Score] fields.
const kernTitleKey = 'OTL';
const kernSubtitleKey = 'OTA';
const kernComposerKey = 'COM';
const kernLyricistKey = 'LYR';
const kernArrangerKey = 'LAR';
const kernCopyrightKey = 'YEM';
const kernSystemDecorationKey = 'system-decoration';

/// [Score.metadata] key holding every reference record as
/// `Map<String, List<String>>`.
const kernReferencesMetadataKey = 'humdrum.references';

/// Per-column state carried through spine manipulators.
class _Column {
  _Column();

  _Column copy() => _Column()
    ..busyUntil = busyUntil
    ..crossStaff = crossStaff;

  /// Time at which the last event in this column ends.
  HumRational busyUntil = HumRational.zero;

  /// Declared voice number (`*voiceN`), or null for the subtrack index.
  int? voice;

  /// `*above`/`*below`: crossStaffMove of the notes that follow.
  int crossStaff = 0;

  /// Beams opened by `L` and not yet closed by `J`.
  int openBeams = 0;

  /// The same for grace notes.
  int openGraceBeams = 0;

  /// A `!LO:NM:tup=` hint for the next event.
  ({int actual, int normal, int events})? tupletHint;
}

/// One measure of one staff while it is read.
class _MeasureDraft {
  _MeasureDraft(this.number, this.isImplicit, this.start);

  final int? number;
  final bool isImplicit;
  final HumRational start;

  /// Elements by voice number, in order.
  final Map<int, List<MusicalElement>> voices = {};

  /// Time (from [start]) each voice is filled to.
  final Map<int, HumRational> filled = {};

  /// System elements (clef, key, meter) read before any event of the bar.
  final List<MusicalElement> lead = [];

  /// Elements that close the bar (barline, volta stop), for the first voice.
  final List<MusicalElement> trailing = [];

  /// The voice [trailing] went to.
  int? endVoice;

  bool get hasEvents => voices.values.any((v) => v.any(_isEvent));

  List<MusicalElement> voice(int number) =>
      voices.putIfAbsent(number, () => []);
}

bool _isEvent(MusicalElement e) =>
    e is Note || e is Rest || e is Chord || e is Space || e is Tuplet;

/// Everything read for one **kern spine (one staff).
class _StaffBuilder {
  _StaffBuilder(this.track);

  final int track;
  int? staffNumber;
  int? partNumber;
  String? name;
  String? abbreviation;

  /// `*IG"` / `*IG'`: the label of the group this staff opens.
  String? groupName;
  String? groupAbbreviation;
  Transposition? transposition;
  int lineCount = 5;
  bool sawClef = false;
  final List<_MeasureDraft> measures = [];
  _MeasureDraft? current;

  /// Lyrics read for the events of this record, by verse index.
  final Map<int, Syllable> lyricsThisRecord = {};

  /// The leftmost event begun on this record, which lyrics attach to.
  MusicalElement? firstEventThisRecord;
  int? firstEventVoice;

  /// Open ending number, for the volta stop.
  VoltaBracket? openEnding;

  /// Measure the ending opened in.
  _MeasureDraft? endingMeasure;
  _MeasureDraft? lastMeasureWithEvents;
}

class _KernReader {
  _KernReader(this.source, this.warnings, this.limits);

  final String source;
  final List<String>? warnings;
  final ImportLimits limits;

  void _warn(String message) => warnings?.add(message);

  late final HumdrumDocument doc;
  final Map<int, _StaffBuilder> staves = {};
  final List<int> kernOrder = [];

  /// Non-kern track -> the kern track it annotates.
  final Map<int, int> annotates = {};

  /// User signifiers declared by `!!!RDF**kern` records.
  late final KernUserSignifiers _user = () {
    final user = KernUserSignifiers();
    for (final entry in doc.references) {
      if (entry.key == 'RDF**kern') user.read(entry.value);
    }
    return user;
  }();

  bool numberedBarlines = false;
  bool seenBarline = false;

  /// Some spine has music before the first barline: a pickup bar, which
  /// every staff then has (a silent one where the spine holds nulls).
  late final bool _hasPickup = () {
    for (final record in doc.records) {
      if (record.kind == HumRecordKind.barline) return false;
      if (record.kind != HumRecordKind.data) continue;
      for (var c = 0; c < record.fields.length; c++) {
        if (record.fields[c].exclusive == '**kern' &&
            _tokenAt(record, c) != null) {
          return true;
        }
      }
    }
    return false;
  }();

  Score read() {
    doc = HumdrumDocument.parse(source, warnings: warnings, limits: limits);
    _collectTracks();
    if (kernOrder.isEmpty) {
      throw const FormatException('Humdrum document has no **kern spine.');
    }
    if (kernOrder.length > limits.maxStaves) {
      throw ImportLimitException(
        'maxStaves',
        kernOrder.length,
        limits.maxStaves,
        'Humdrum **kern spine count',
      );
    }
    numberedBarlines = doc.records.any(
      (r) =>
          r.kind == HumRecordKind.barline &&
          r.fields.any((f) => RegExp(r'^=+\d').hasMatch(f.token)),
    );
    _timeline();
    _build();
    return _score();
  }

  // ------------------------------------------------------------ tracks

  void _collectTracks() {
    for (final record in doc.records) {
      if (record.fields.isEmpty) continue;
      int? lastKern;
      for (final f in record.fields) {
        final ex = f.exclusive;
        if (ex == '**kern') {
          if (!staves.containsKey(f.track)) {
            staves[f.track] = _StaffBuilder(f.track);
            kernOrder.add(f.track);
          }
          lastKern = f.track;
        } else if (ex != null && !annotates.containsKey(f.track)) {
          if (lastKern != null) _annotate(f.track, lastKern, ex);
        }
      }
      // A spine to the left of every **kern spine annotates the first one.
      for (final f in record.fields) {
        final ex = f.exclusive;
        if (ex != null && ex != '**kern' && !annotates.containsKey(f.track)) {
          final firstKern = record.fields
              .where((g) => g.exclusive == '**kern')
              .map((g) => g.track)
              .firstOrNull;
          if (firstKern != null) _annotate(f.track, firstKern, ex);
        }
      }
    }
  }

  void _annotate(int track, int kernTrack, String exclusive) {
    annotates[track] = kernTrack;
    if (exclusive == '**text' || exclusive == '**silbe') {
      (_verseTracks[kernTrack] ??= []).add(track);
    }
  }

  // ---------------------------------------------------------- timeline

  /// Sets [HumRecord.time] and [HumRecord.duration] from the **kern
  /// durations: a record lasts until the earliest moment a running event in
  /// some spine ends.
  void _timeline() {
    var columns = <HumRational>[];
    var time = HumRational.zero;
    for (final record in doc.records) {
      if (record.fields.isEmpty) {
        record.time = time;
        continue;
      }
      while (columns.length < record.fields.length) {
        columns.add(time);
      }
      record.time = time;
      if (record.kind == HumRecordKind.data) {
        var graces = false;
        var mains = false;
        for (var c = 0; c < record.fields.length; c++) {
          final f = record.fields[c];
          if (f.exclusive != '**kern' || f.token == '.' || f.token.isEmpty) {
            continue;
          }
          final event = _tokenAt(record, c);
          if (event == null) continue;
          if (event.isGrace) {
            graces = true;
            continue;
          }
          final d = event.duration;
          if (d == null) continue;
          mains = true;
          columns[c] = time + d;
        }
        if (graces && !mains) {
          // Grace notes take no time: the main notes follow at once.
          record.duration = HumRational.zero;
          continue;
        }
        HumRational? next;
        for (var c = 0; c < record.fields.length; c++) {
          if (record.fields[c].exclusive != '**kern') continue;
          final end = columns[c];
          if (end > time && (next == null || end < next)) next = end;
        }
        record.duration = next == null ? HumRational.zero : next - time;
        time = next ?? time;
      } else if (record.kind == HumRecordKind.interpretation ||
          record.kind == HumRecordKind.exclusive) {
        columns = HumdrumDocument.carry<HumRational>(
          record,
          columns.sublist(0, record.fields.length),
          split: (v) => v,
          join: (vs) => vs.reduce((a, b) => a > b ? a : b),
          add: () => time,
        );
      }
    }
  }

  final Map<HumRecord, Map<int, KernEventToken>> _parsed = {};

  KernEventToken? _tokenAt(HumRecord record, int column) {
    final byColumn = _parsed.putIfAbsent(record, () => {});
    final cached = byColumn[column];
    if (cached != null) return cached;
    final token = record.fields[column].token;
    if (token == '.' || token.isEmpty) return null;
    final parsed = parseKernToken(token, _user);
    if (parsed.notes.isEmpty) return null;
    byColumn[column] = parsed;
    return parsed;
  }

  // ------------------------------------------------------------- build

  void _build() {
    var columns = <_Column>[];
    for (final record in doc.records) {
      if (record.fields.isEmpty) continue;
      while (columns.length < record.fields.length) {
        columns.add(_Column());
      }
      switch (record.kind) {
        case HumRecordKind.exclusive:
        case HumRecordKind.interpretation:
          _interpretations(record, columns);
          columns = HumdrumDocument.carry<_Column>(
            record,
            columns.sublist(0, record.fields.length),
            split: (c) => c.copy(),
            join: (cs) => cs.first,
            add: _Column.new,
          );
        case HumRecordKind.localComment:
          _localComments(record, columns);
        case HumRecordKind.barline:
          _barline(record, columns);
          // A beam does not cross a barline here: an unclosed group in one
          // bar must not swallow the next.
          for (final column in columns) {
            column.openBeams = 0;
            column.openGraceBeams = 0;
          }
        case HumRecordKind.data:
          _data(record, columns);
        case HumRecordKind.reference:
        case HumRecordKind.globalComment:
          break;
      }
    }
    for (final staff in staves.values) {
      _closeEnding(staff);
      final m = staff.current;
      if (m != null &&
          (m.hasEvents || m.lead.isNotEmpty || staff.measures.isEmpty)) {
        _flushPendingAtEnd(staff, m, null);
        staff.measures.add(m);
      }
      staff.current = null;
    }
  }

  _MeasureDraft _measureOf(_StaffBuilder staff, HumRecord record) {
    final current = staff.current;
    if (current != null) return current;
    // The bar before the first barline: a pickup (bar 0, not counted)
    // unless the first barline says it was a full bar 1.
    final number = _pickupNumber;
    return staff.current = _MeasureDraft(
      number,
      number == null || number == 0,
      record.time,
    );
  }

  /// Number of the bar before the first barline: one less than the first
  /// numbered barline, so a full first bar followed by `=2` is bar 1 and a
  /// pickup before `=1` is bar 0.
  late final int? _pickupNumber = () {
    for (final record in doc.records) {
      if (record.kind != HumRecordKind.barline) continue;
      final m = RegExp(r'^=+(\d+)').firstMatch(record.fields.first.token);
      if (m != null) return (int.tryParse(m.group(1)!) ?? 1) - 1;
      return null;
    }
    return null;
  }();

  int _voiceOf(_Column column, HumField field) =>
      column.voice ?? field.subtrack;

  void _interpretations(HumRecord record, List<_Column> columns) {
    // Tempo written identically in every **kern spine is one mark, kept on
    // the top staff only.
    final mm = <int, String>{};
    for (final f in record.fields) {
      if (f.exclusive == '**kern' &&
          f.subtrack == 1 &&
          f.token.startsWith('*MM')) {
        mm[f.track] = f.token;
      }
    }
    final tempoEverywhere =
        mm.length == kernOrder.length && mm.values.toSet().length == 1;

    final handled = <String>{};
    for (var c = 0; c < record.fields.length; c++) {
      final f = record.fields[c];
      final token = f.token;
      if (f.exclusive != '**kern') {
        // A `*staffN` in an annotation spine re-associates it.
        final staffMatch = RegExp(r'^\*staff(\d+)').firstMatch(token);
        if (staffMatch != null) {
          final n = int.tryParse(staffMatch.group(1)!);
          for (final s in staves.values) {
            if (s.staffNumber == n) annotates[f.track] = s.track;
          }
        }
        continue;
      }
      final staff = staves[f.track]!;
      final column = columns[c];
      // Per-column state first: it applies to every subspine.
      if (token == '*above') {
        column.crossStaff = -1;
        continue;
      } else if (token == '*below') {
        column.crossStaff = 1;
        continue;
      } else if (token == '*Xabove' || token == '*Xbelow') {
        column.crossStaff = 0;
        continue;
      }
      final voiceMatch = RegExp(r'^\*voice(\d{1,3})$').firstMatch(token);
      if (voiceMatch != null) {
        column.voice = int.parse(voiceMatch.group(1)!);
        continue;
      }
      // Staff-wide interpretations: read once per track and record.
      if (!handled.add('${f.track}|$token')) continue;
      _staffInterpretation(staff, record, column, f, token, tempoEverywhere);
    }
  }

  void _staffInterpretation(
    _StaffBuilder staff,
    HumRecord record,
    _Column column,
    HumField f,
    String token,
    bool tempoEverywhere,
  ) {
    if (token == '*' ||
        token == '*^' ||
        token == '*v' ||
        token == '*x' ||
        token == '*+' ||
        token == '*-' ||
        token.startsWith('**')) {
      return;
    }
    final m = _measureOf(staff, record);
    final voice = _voiceOf(column, f);
    void system(MusicalElement e) {
      if (!m.hasEvents) {
        m.lead.add(e);
      } else {
        m.voice(voice).add(e);
      }
    }

    if (token.startsWith('*clef')) {
      final clef = clefFromKern(token.substring(5));
      if (clef != null) {
        staff.sawClef = true;
        if (clef.clefType == ClefType.tab6) staff.lineCount = 6;
        system(clef);
      } else {
        _warn('Humdrum line ${record.lineNumber}: unknown clef "$token".');
      }
      return;
    }
    if (token.startsWith('*k[')) {
      final end = token.indexOf(']');
      final body = token.substring(3, end < 0 ? token.length : end);
      system(KeySignature(keySignatureFromKern(body)));
      return;
    }
    final keyDesignation = RegExp(
      r'^\*([A-Ga-g])([#-]?):(dor|phr|lyd|mix|aeo|loc|ion)?$',
    ).firstMatch(token);
    if (keyDesignation != null) {
      final upper =
          keyDesignation.group(1)!.toUpperCase() == keyDesignation.group(1);
      final mode = switch (keyDesignation.group(3)) {
        'dor' => KeyMode.dorian,
        'phr' => KeyMode.phrygian,
        'lyd' => KeyMode.lydian,
        'mix' => KeyMode.mixolydian,
        'aeo' => KeyMode.aeolian,
        'loc' => KeyMode.locrian,
        'ion' => KeyMode.major,
        _ => upper ? KeyMode.major : KeyMode.minor,
      };
      _setKeyMode(m, voice, mode);
      return;
    }
    if (token.startsWith('*M') && !token.startsWith('*MM')) {
      final ts = _timeSignature(token.substring(2));
      if (ts != null) system(ts);
      return;
    }
    if (token.startsWith('*met(')) {
      final symbol = token.substring(5).replaceAll(')', '');
      _setMeterSymbol(m, voice, symbol);
      return;
    }
    if (token.startsWith('*MM')) {
      if (tempoEverywhere && staff.track != _topTrack) return;
      final bpm = double.tryParse(token.substring(3));
      if (bpm != null && bpm.isFinite && bpm > 0 && bpm < 100000) {
        m
            .voice(voice)
            .add(TempoMark(beatUnit: DurationType.quarter, bpm: bpm.round()));
      }
      return;
    }
    if (token.startsWith('*IG"')) {
      staff.groupName = kernRecordTextDecode(token.substring(4));
      return;
    }
    if (token.startsWith("*IG'")) {
      staff.groupAbbreviation = kernRecordTextDecode(token.substring(4));
      return;
    }
    if (token.startsWith('*I"')) {
      staff.name = kernRecordTextDecode(token.substring(3));
      return;
    }
    if (token.startsWith("*I'")) {
      staff.abbreviation = kernRecordTextDecode(token.substring(3));
      return;
    }
    final trans = RegExp(r'^\*ITrd(-?\d{1,2})c(-?\d{1,3})$').firstMatch(token);
    if (trans != null) {
      final d = -int.parse(trans.group(1)!);
      final c = -int.parse(trans.group(2)!);
      final octaves = c ~/ 12;
      final t = Transposition(
        diatonic: d - 7 * octaves,
        chromatic: c - 12 * octaves,
        octaveChange: octaves,
      );
      staff.transposition = t.isConcertPitch ? null : t;
      return;
    }
    final staffNumber = RegExp(r'^\*staff(\d{1,4})').firstMatch(token);
    if (staffNumber != null) {
      staff.staffNumber ??= int.parse(staffNumber.group(1)!);
      return;
    }
    final partNumber = RegExp(r'^\*part(\d{1,4})').firstMatch(token);
    if (partNumber != null) {
      staff.partNumber ??= int.parse(partNumber.group(1)!);
      return;
    }
    final lines = RegExp(r'^\*stria(\d{1,2})$').firstMatch(token);
    if (lines != null) {
      final n = int.parse(lines.group(1)!);
      if (n >= 0 && n <= 12) staff.lineCount = n;
      return;
    }
    final octave = switch (token) {
      '*8va' => OctaveType.va8,
      '*8ba' => OctaveType.vb8,
      '*15ma' => OctaveType.va15,
      '*15ba' => OctaveType.vb15,
      '*22ma' => OctaveType.va22,
      '*22ba' => OctaveType.vb22,
      _ => null,
    };
    if (octave != null) {
      m
          .voice(voice)
          .add(
            OctaveMark(type: octave, startMeasure: 0, endMeasure: 0, length: 0),
          );
      return;
    }
    if (token.startsWith('*>') && !token.startsWith('*>[')) {
      _sectionLabel(staff, record, voice, token.substring(2));
      return;
    }
  }

  int get _topTrack {
    final ordered = _orderedTracks();
    return ordered.first;
  }

  void _setKeyMode(_MeasureDraft m, int voice, KeyMode mode) {
    final lists = [m.lead, ...m.voices.values];
    for (final list in lists) {
      for (var i = list.length - 1; i >= 0; i--) {
        final e = list[i];
        if (e is KeySignature && e.mode == null) {
          list[i] = KeySignature(e.count, mode: mode);
          return;
        }
        if (_isEvent(e)) break;
      }
    }
  }

  void _setMeterSymbol(_MeasureDraft m, int voice, String symbol) {
    final lists = [m.lead, ...m.voices.values];
    for (final list in lists) {
      for (var i = list.length - 1; i >= 0; i--) {
        final e = list[i];
        if (e is TimeSignature) {
          final common =
              (symbol == 'c' && e.numerator == 4 && e.denominator == 4) ||
              (symbol == 'c|' && e.numerator == 2 && e.denominator == 2);
          list[i] = TimeSignature(
            numerator: e.numerator,
            denominator: e.denominator,
            displayCommonTimeSignatureGlyphs: common,
            isFreeTime: e.isFreeTime,
            additiveGroups: e.additiveGroups,
          );
          return;
        }
        if (_isEvent(e)) break;
      }
    }
  }

  TimeSignature? _timeSignature(String body) {
    if (body == 'X' || body == '*' || body == 'X/X') {
      return TimeSignature(
        numerator: 0,
        denominator: 4,
        isFreeTime: true,
        displayCommonTimeSignatureGlyphs: false,
      );
    }
    final m = RegExp(
      r'^(\d{1,3}(?:\+\d{1,3})*)/(\d{1,3})(?:%\d+)?$',
    ).firstMatch(body);
    if (m == null) return null;
    final groups = m.group(1)!.split('+').map(int.parse).toList();
    final denominator = int.parse(m.group(2)!);
    if (denominator == 0) return null;
    final numerator = groups.fold<int>(0, (a, b) => a + b);
    return TimeSignature(
      numerator: numerator,
      denominator: denominator,
      displayCommonTimeSignatureGlyphs: false,
      additiveGroups: groups.length > 1
          ? [for (final g in groups) AdditiveMeterGroup(g)]
          : null,
    );
  }

  void _sectionLabel(
    _StaffBuilder staff,
    HumRecord record,
    int voice,
    String label,
  ) {
    final m = RegExp(r'^(.*?)(\d{1,3})$').firstMatch(label);
    _closeEnding(staff);
    if (m == null) return;
    final number = int.parse(m.group(2)!);
    final draft = _measureOf(staff, record);
    final volta = VoltaBracket(number: number, length: 0, hasOpenEnd: true);
    if (!draft.hasEvents) {
      // An ending starts on a barline of its own, a plain one unless it
      // opens a repeat (MusicXML's `<barline location="left">`).
      if (!draft.lead.any((e) => e is Barline)) {
        draft.lead.add(Barline(type: BarlineType.single));
      }
      draft.lead.add(volta);
    } else {
      draft.voice(voice).add(volta);
    }
    staff.openEnding = volta;
    staff.endingMeasure = draft;
  }

  /// Ends the open ending of [staff] at the end of the last bar that has
  /// music: the volta "stop" a MusicXML `<ending type="stop">` gives.
  void _closeEnding(_StaffBuilder staff) {
    final open = staff.openEnding;
    if (open == null) return;
    staff.openEnding = null;
    final stop = VoltaBracket(
      number: open.number,
      length: 0,
      hasOpenEnd: false,
      label: open.label,
    );
    // An ending ends on a barline: a plain one when the file draws no
    // other (MusicXML's `<barline><ending type="stop"/></barline>`).
    final current = staff.current;
    if (current != null && current.hasEvents) {
      current.trailing.add(stop);
      if (!current.trailing.any((e) => e is Barline)) {
        current.trailing.add(Barline(type: BarlineType.single));
      }
    } else if (staff.measures.isNotEmpty) {
      // That bar is closed already: append to the voice its barline went
      // to.
      final last = staff.measures.last;
      final list = last.voice(last.endVoice ?? _firstVoice(last));
      var hasBarline = false;
      for (var i = list.length - 1; i >= 0 && !_isEvent(list[i]); i--) {
        if (list[i] is Barline) hasBarline = true;
      }
      list.add(stop);
      if (!hasBarline) list.add(Barline(type: BarlineType.single));
    }
  }

  void _localComments(HumRecord record, List<_Column> columns) {
    for (var c = 0; c < record.fields.length; c++) {
      final f = record.fields[c];
      if (f.exclusive != '**kern') continue;
      final token = f.token;
      if (token.startsWith('!LO:NM:')) {
        // Notemus layout parameters: `tup=6/4:e=6` opens a tuplet group.
        final params = _layoutParams(token);
        final r = RegExp(
          r'^(\d{1,4})/(\d{1,4})$',
        ).firstMatch(params['tup'] ?? '');
        final e = int.tryParse(params['e'] ?? '');
        if (r != null && e != null && e > 0 && e < 10000) {
          columns[c].tupletHint = (
            actual: int.parse(r.group(1)!),
            normal: int.parse(r.group(2)!),
            events: e,
          );
        }
        continue;
      }
      if (!token.startsWith('!LO:TX')) continue;
      final params = _layoutParams(token);
      final raw = params['t'];
      if (raw == null || raw.isEmpty) continue;
      final text = kernLayoutTextDecode(raw);
      final list = _measureOf(
        staves[f.track]!,
        record,
      ).voice(_voiceOf(columns[c], f));
      if (params.containsKey('mm')) {
        // The words of a tempo mark (`*MM` gives its number), ending in
        // `[eighth]=152` when the beat is not a quarter.
        var words = text;
        DurationType? unit;
        int? bpm;
        final beat = RegExp(r'^(.*?)\s*\[(\w+)\]=(\d{1,6})$').firstMatch(text);
        if (beat != null) {
          unit = DurationType.values.asNameMap()[beat.group(2)];
          if (unit != null) {
            bpm = int.parse(beat.group(3)!);
            words = beat.group(1)!;
          }
        }
        // The `*MM` of this moment: the first tempo mark since the last
        // event that has no words yet (words come in the order the marks
        // do).
        var at = -1;
        for (var k = list.length - 1; k >= 0 && !_isEvent(list[k]); k--) {
          final e = list[k];
          if (e is TempoMark && e.text == null && !_tempoDone.contains(e)) {
            at = k;
          }
        }
        final last = at < 0 ? null : list[at] as TempoMark;
        final mark = TempoMark(
          beatUnit: unit ?? last?.beatUnit ?? DurationType.quarter,
          bpm: bpm ?? last?.bpm,
          text: words.isEmpty ? null : words,
        );
        _tempoDone.add(mark);
        if (at >= 0) {
          list[at] = mark;
        } else {
          list.add(mark);
        }
        continue;
      }
      final repeat = _repeatMark(text);
      if (repeat != null && params['type'] == null) {
        list.add(repeat);
        continue;
      }
      final type =
          TextType.values.asNameMap()[params['type']] ?? TextType.expression;
      if (type == TextType.chord) {
        // Files written before chord symbols had their own **mxhm spine
        // carried them as layout text marked as chords.
        list.add(
          ChordSymbol.parse(
            text,
            placement: params.containsKey('b')
                ? TextPlacement.below
                : TextPlacement.above,
          ),
        );
        continue;
      }
      list.add(
        MusicText(
          text: text,
          type: type,
          placement: params.containsKey('b')
              ? TextPlacement.below
              : TextPlacement.above,
          italic: params.containsKey('i') ? true : null,
          bold: params.containsKey('B') ? true : null,
        ),
      );
    }
  }

  /// A repeat instruction written as text: the segno and coda signs, a
  /// [RepeatType] name, or words such as `Fine` and `D.C. al Fine` (read
  /// the way the MusicXML importer reads `<words>`).
  RepeatMark? _repeatMark(String text) {
    if (text == kernSegnoText) return RepeatMark(type: RepeatType.segno);
    if (text == kernCodaText) return RepeatMark(type: RepeatType.coda);
    final named = RepeatType.values.asNameMap()[text];
    if (named != null) return RepeatMark(type: named);
    final type = repeatTypeFromText(text);
    return type == null ? null : RepeatMark(type: type, label: text);
  }

  /// The `key=value` and bare `key` parameters of a `!LO:` comment.
  Map<String, String> _layoutParams(String token) {
    final parts = token.split(':');
    final result = <String, String>{};
    for (final part in parts.skip(2)) {
      final eq = part.indexOf('=');
      if (eq < 0) {
        result[part] = '';
      } else {
        result[part.substring(0, eq)] = part.substring(eq + 1);
      }
    }
    return result;
  }

  void _barline(HumRecord record, List<_Column> columns) {
    final first = !seenBarline;
    seenBarline = true;
    for (final staff in staves.values) {
      var token = '=';
      for (final f in record.fields) {
        if (f.track == staff.track && f.subtrack == 1) {
          token = f.token;
          break;
        }
      }
      _staffBarline(staff, record, columns, token, first);
    }
  }

  void _staffBarline(
    _StaffBuilder staff,
    HumRecord record,
    List<_Column> columns,
    String token,
    bool first,
  ) {
    final parsed = RegExp(r'^(=+)(\d*)([a-z]?)(.*)$').firstMatch(token);
    final equals = parsed?.group(1) ?? '=';
    final numberText = parsed?.group(2) ?? '';
    final style = parsed?.group(4) ?? '';
    final number = numberText.isEmpty || numberText.length > 9
        ? null
        : int.tryParse(numberText);
    BarlineType? end;
    var startRepeat = false;
    if (equals.length >= 2) {
      end = BarlineType.final_;
    }
    var s = style;
    if (s.startsWith(':')) {
      end = BarlineType.repeatBackward;
      s = s.replaceFirst(RegExp(r'^:+'), '');
    }
    if (s.endsWith(':')) {
      startRepeat = true;
      s = s.replaceFirst(RegExp(r':+$'), '');
    }
    if (end == null) {
      if (s.startsWith('-')) {
        end = BarlineType.none;
      } else if (startRepeat && (s == '!|' || s == '!' || s.isEmpty)) {
        end = null;
      } else {
        end = switch (s) {
          '||' => BarlineType.double,
          '|!' => BarlineType.final_,
          '!|' => BarlineType.heavyLight,
          '!!' => BarlineType.heavyHeavy,
          '!' => BarlineType.heavy,
          '|' => BarlineType.single,
          '.' => BarlineType.dashed,
          "'" => BarlineType.short_,
          '`' => BarlineType.tick,
          _ => null,
        };
      }
    }
    {
      final m = staff.current;
      if (m != null && (m.hasEvents || !first || _hasPickup)) {
        if (end != null) {
          m.trailing.add(Barline(type: end));
        }
        _flushPendingAtEnd(
          staff,
          m,
          _firstSubspineVoice(record, columns, staff.track),
        );
        staff.measures.add(m);
        staff.current = null;
      }
      final carried = m != null && staff.current == m
          ? m.lead
          : const <MusicalElement>[];
      final next = _MeasureDraft(
        number,
        (number == null && numberedBarlines) || number == 0,
        record.time,
      );
      if (m != null && staff.current == m) {
        // Nothing before the first barline but the opening clef, key and
        // meter: they open the first bar.
        next.lead.addAll(carried);
        next.voices.addAll(m.voices);
      }
      if (startRepeat) next.lead.add(Barline(type: BarlineType.repeatForward));
      staff.current = next;
    }
  }

  /// Puts what closes bar [m] (its barline, an ending's end) at the end of
  /// [voice], the voice of the staff's first subspine.
  void _flushPendingAtEnd(_StaffBuilder staff, _MeasureDraft m, int? voice) {
    m.endVoice = voice ?? _firstVoice(m);
    final list = m.voice(m.endVoice!);
    list.addAll(m.trailing);
    m.trailing.clear();
  }

  /// The voice of the leftmost subspine of [track] on [record].
  int? _firstSubspineVoice(HumRecord record, List<_Column> columns, int track) {
    for (var c = 0; c < record.fields.length && c < columns.length; c++) {
      final f = record.fields[c];
      if (f.track == track && f.subtrack == 1) return _voiceOf(columns[c], f);
    }
    return null;
  }

  int _firstVoice(_MeasureDraft m) {
    if (m.voices.isEmpty) return 1;
    final keys = m.voices.keys.toList()..sort();
    for (final k in keys) {
      if (m.voices[k]!.any(_isEvent)) return k;
    }
    return keys.first;
  }

  void _data(HumRecord record, List<_Column> columns) {
    for (final staff in staves.values) {
      staff.firstEventThisRecord = null;
      staff.firstEventVoice = null;
      staff.lyricsThisRecord.clear();
    }
    // Annotation spines first: what they say belongs to this record's
    // events.
    final pendingDynamics = <int, List<MusicalElement>>{};
    final harmony = <int, List<MusicalElement>>{};
    final lyrics = <int, List<(int, String)>>{};
    for (var c = 0; c < record.fields.length; c++) {
      final f = record.fields[c];
      final ex = f.exclusive;
      if (ex == null || ex == '**kern') continue;
      final target = annotates[f.track];
      if (target == null) continue;
      final token = f.token;
      if (token == '.' || token.isEmpty) continue;
      if (ex == '**dynam' || ex == '**dyn') {
        for (final part in token.split(' ')) {
          final d = dynamicFromKern(part);
          if (d != null) (pendingDynamics[target] ??= []).add(d);
        }
      } else if (ex == '**text' || ex == '**silbe') {
        final verse = _verseOf(target, f.track);
        (lyrics[target] ??= []).add((verse, token));
      } else if (ex == '**mxhm') {
        // Chord symbols ("Cm7", "B-7/F"); **harm is Roman-numeral analysis.
        (harmony[target] ??= []).addAll(
          _mxhmChords(kernRecordTextDecode(token)),
        );
      } else if (ex == '**harm') {
        (harmony[target] ??= []).add(
          HarmonicLabel(symbol: kernRecordTextDecode(token)),
        );
      }
    }
    // Dynamics and chord labels belong to the voice of the staff's first
    // subspine, at this moment: before its event here, or after what it
    // has so far.
    final chordsPlaced =
        <
          ({
            _MeasureDraft measure,
            List<MusicalElement> list,
            int start,
            int end,
            HumRational filled,
          })
        >[];
    void place(int track, List<MusicalElement> list) {
      final staff = staves[track]!;
      final voice = _firstSubspineVoice(record, columns, track) ?? 1;
      final m = _measureOf(staff, record);
      final target = m.voice(voice);
      final start = target.length;
      target.addAll(list);
      if (list.any((e) => e is ChordSymbol)) {
        chordsPlaced.add((
          measure: m,
          list: target,
          start: start,
          end: target.length,
          filled: m.filled[voice] ?? HumRational.zero,
        ));
      }
    }

    pendingDynamics.forEach(place);
    harmony.forEach(place);

    for (var c = 0; c < record.fields.length; c++) {
      final f = record.fields[c];
      if (f.exclusive != '**kern') continue;
      // Every subspine is a voice of the bar, even one that only rests in
      // nulls: the bar's opening clef belongs to its first voice.
      _measureOf(staves[f.track]!, record).voice(_voiceOf(columns[c], f));
      final event = _tokenAt(record, c);
      if (event == null) continue;
      final staff = staves[f.track]!;
      final column = columns[c];
      _addEvent(staff, record, column, f, event);
    }

    // A chord symbol on a record where its voice starts nothing (a change
    // in the middle of a held note) waits for the voice's next event, and
    // says how far into the bar it belongs.
    for (final placed in chordsPlaced) {
      final onset = record.time - placed.measure.start;
      final startsHere =
          placed.filled == onset && placed.list.skip(placed.end).any(_isEvent);
      if (startsHere) continue;
      final list = placed.list;
      for (var i = placed.start; i < placed.end && i < list.length; i++) {
        final e = list[i];
        if (e is ChordSymbol) list[i] = e.copyWith(offset: onset.toDouble());
      }
    }

    // Annotations on a record where the staff starts nothing wait for its
    // next event (pending stays). Lyrics without an event are dropped.
    lyrics.forEach((track, list) {
      final staff = staves[track]!;
      final target = staff.firstEventThisRecord;
      if (target == null) {
        _warn(
          'Humdrum line ${record.lineNumber}: lyrics with no note to attach '
          'to; dropped.',
        );
        return;
      }
      list.sort((a, b) => a.$1.compareTo(b.$1));
      for (final (verse, token) in list) {
        _attachSyllable(staff.firstEventThisRecord!, verse, token, staff);
      }
    });
  }

  /// A `**mxhm` token as a chord symbol. The token is chord-symbol text
  /// ("C", "Cm7", "F#m7b5/E") with the Humdrum spelling of a flat, a `-`
  /// after the root or bass letter ("B-7", "C/B-"), which `b` may replace;
  /// converters from MusicXML may instead write the root and the `<kind>`
  /// value ("C major-seventh", "B- dominant"). `_` stands for a space.
  /// Two chord symbols at one moment share a cell, separated by a space
  /// ("C F#m6"); a cell whose words are not each a chord with a root is one
  /// symbol ("C major-seventh").
  static List<ChordSymbol> _mxhmChords(String token) {
    final words = token.trim().split(RegExp(r'\s+'));
    if (words.length > 1) {
      final each = [for (final w in words) _mxhmChord(w)];
      if (each.every((c) => c.root != null && c.kind != ChordKind.other)) {
        return each;
      }
    }
    return [_mxhmChord(token)];
  }

  static ChordSymbol _mxhmChord(String token) {
    String flats(Match m) => '${m[1]}${'b' * m[2]!.length}';
    final text = token
        .replaceAll('_', ' ')
        .trim()
        .replaceFirstMapped(RegExp(r'^([A-G])(-+)'), flats)
        .replaceFirstMapped(RegExp(r'/([A-G])(-+)$'), (m) => '/${flats(m)}');
    final symbol = ChordSymbol.parse(text);
    final quality = symbol.kindText;
    if (symbol.kind == ChordKind.other && quality != null) {
      final kind = ChordKind.fromMusicXml(quality);
      if (kind != null) {
        return ChordSymbol(root: symbol.root, kind: kind, bass: symbol.bass);
      }
    }
    return symbol;
  }

  /// The text spines of each **kern track, left to right: verse order.
  final Map<int, List<int>> _verseTracks = {};

  int _verseOf(int kernTrack, int textTrack) {
    final i = _verseTracks[kernTrack]?.indexOf(textTrack) ?? -1;
    return i < 0 ? 0 : i;
  }

  void _attachSyllable(
    MusicalElement target,
    int verse,
    String token,
    _StaffBuilder staff,
  ) {
    var text = token;
    if (text.startsWith('\\')) text = text.substring(1);
    var type = SyllableType.single;
    final starts = text.length > 1 && text.startsWith('-');
    final ends = text.length > 1 && text.endsWith('-');
    if (starts && ends) {
      type = SyllableType.middle;
      text = text.substring(1, text.length - 1);
    } else if (starts) {
      type = SyllableType.terminal;
      text = text.substring(1);
    } else if (ends) {
      type = SyllableType.initial;
      text = text.substring(0, text.length - 1);
    }
    if (text.isEmpty || text == '_') return;
    final syllable = Syllable(text: kernRecordTextDecode(text), type: type);
    final note = target is Chord ? target.notes.first : target as Note;
    final syllables = note.syllables;
    final updated = <Syllable>[...?syllables];
    // Verse order is kept; a gap (no verse 1, a verse 2) closes up the way
    // the MusicXML importer does.
    updated.add(syllable);
    _replaceSyllables(staff, target, note, updated);
  }

  /// Notes are immutable; rebuild the event with new lyrics and swap it in.
  void _replaceSyllables(
    _StaffBuilder staff,
    MusicalElement target,
    Note note,
    List<Syllable> syllables,
  ) {
    final replacement = _copyNote(note, syllables: syllables);
    final MusicalElement newEvent;
    if (target is Chord) {
      newEvent = Chord(
        notes: [replacement, ...target.notes.skip(1)],
        duration: target.duration,
        articulations: target.articulations,
        tie: target.tie,
        slur: target.slur,
        beam: target.beam,
        ornaments: target.ornaments,
        dynamic: target.dynamic,
        voice: target.voice,
      );
    } else {
      newEvent = replacement;
    }
    _tupletInfo[newEvent] = _tupletInfo[target];
    final hint = _hints[target];
    if (hint != null) _hints[newEvent] = hint;
    final m = staff.current;
    if (m == null) return;
    // The event was added on this record, so it sits at the end of its
    // voice: look there first.
    final own = staff.firstEventVoice == null
        ? null
        : m.voices[staff.firstEventVoice];
    if (own == null || !_replaceIn(own, target, newEvent)) {
      for (final list in m.voices.values) {
        if (_replaceIn(list, target, newEvent)) break;
      }
    }
    staff.firstEventThisRecord = newEvent;
  }

  bool _replaceIn(
    List<MusicalElement> list,
    MusicalElement from,
    MusicalElement to,
  ) {
    // Only the tail can hold an event of this record (grace notes and
    // marks may follow it).
    for (var i = list.length - 1; i >= 0 && i >= list.length - 64; i--) {
      final e = list[i];
      if (identical(e, from)) {
        list[i] = to;
        return true;
      }
      if (e is Tuplet && _replaceIn(e.elements, from, to)) return true;
    }
    return false;
  }

  Note _copyNote(
    Note n, {
    List<Syllable>? syllables,
    MusicDuration? duration,
  }) => Note(
    pitch: n.pitch,
    duration: duration ?? n.duration,
    beam: n.beam,
    articulations: n.articulations,
    tie: n.tie,
    slur: n.slur,
    ornaments: n.ornaments,
    dynamicElement: n.dynamicElement,
    techniques: n.techniques,
    voice: n.voice,
    tremoloStrokes: n.tremoloStrokes,
    isGraceNote: n.isGraceNote,
    alternatePitch: n.alternatePitch,
    tabFret: n.tabFret,
    tabString: n.tabString,
    tabTechniques: n.tabTechniques,
    syllables: syllables ?? n.syllables,
    accidentalParenthesis: n.accidentalParenthesis,
    slurs: n.slurs,
    crossStaffMove: n.crossStaffMove,
  );

  void _addEvent(
    _StaffBuilder staff,
    HumRecord record,
    _Column column,
    HumField field,
    KernEventToken event,
  ) {
    final m = _measureOf(staff, record);
    final voice = _voiceOf(column, field);
    final list = m.voice(voice);
    // A padding rest only completes the spine's rhythm.
    if (event.isRest && event.first!.padding) return;
    final onset = record.time - m.start;
    final grace = event.isGrace;
    // A voice that starts late (after a split, say) is silent until then.
    final filled = m.filled[voice] ?? HumRational.zero;
    if (!grace && onset > filled) {
      for (final d in _spaces(onset - filled)) {
        list.add(d);
      }
      m.filled[voice] = onset;
    }
    final element = _event(event, column, voice, record);
    if (element == null) return;
    final hint = column.tupletHint;
    if (hint != null) {
      _hints[element] = hint;
      column.tupletHint = null;
    }
    if (event.notes.any((n) => n.sforzando)) {
      // `z` on the note: an sfz dynamic just before it.
      list.add(Dynamic(type: DynamicType.sforzando));
    }
    list.add(element);
    final d = event.duration;
    if (!grace && d != null) {
      m.filled[voice] = onset + d;
    }
    final first = event.first!;
    if (first.breath) list.add(Breath(type: BreathType.comma));
    if (element is Note || element is Chord) {
      if (staff.firstEventThisRecord == null) {
        staff.firstEventThisRecord = element;
        staff.firstEventVoice = voice;
      }
    }
    staff.lastMeasureWithEvents = m;
  }

  /// Invisible fillers for a gap of [length] whole notes.
  List<MusicalElement> _spaces(HumRational length) {
    final result = <MusicalElement>[];
    var rest = length;
    var guard = 0;
    while (rest.isPositive && guard++ < 64) {
      // Largest plain value that fits.
      DurationType? best;
      for (final type in DurationType.values) {
        if (durationTypeValue(type) <= rest) {
          best = type;
          break;
        }
      }
      if (best == null) break;
      result.add(Space(duration: MusicDuration(best)));
      rest = rest - durationTypeValue(best);
    }
    return result;
  }

  MusicalElement? _event(
    KernEventToken event,
    _Column column,
    int voice,
    HumRecord record,
  ) {
    // Spelled from the reciprocal and the dots as written: `6.` is a
    // dotted quarter of a 3:2 triplet, not a plain quarter.
    final timed = event.timed;
    final undotted = timed?.undotted;
    final spelled = undotted == null
        ? (type: DurationType.eighth, dots: 0, actual: 1, normal: 1)
        : spellDuration(undotted);
    if (spelled == null) {
      _warn(
        'Humdrum line ${record.lineNumber}: duration $undotted cannot be '
        'spelled with note values; the event was dropped.',
      );
      return null;
    }
    final dots = spelled.dots + (timed?.dots ?? 0);
    final duration = MusicDuration(
      spelled.type,
      dots: dots > kernMaxDots ? kernMaxDots : dots,
    );
    final tuplet = spelled.actual == 1
        ? null
        : (actual: spelled.actual, normal: spelled.normal);

    if (event.isRest) {
      final first = event.first!;
      final MusicalElement rest = first.invisible
          ? Space(duration: duration)
          : Rest(duration: duration, ornaments: first.ornaments);
      _tupletInfo[rest] = tuplet;
      _beamUpdate(column, first, null);
      return rest;
    }

    final notes = <Note>[];
    for (final token in event.notes) {
      if (token.isRest) continue;
      notes.add(_note(token, duration, column, voice, event.isGrace));
    }
    if (notes.isEmpty) return null;
    final beam = _beamUpdate(column, event.notes.first, notes.first);
    // A note with no flag takes no beam, whatever a broken group says.
    if (beam != null && duration.type.needsFlag) notes.first.beam = beam;
    final MusicalElement result;
    if (notes.length == 1) {
      result = notes.first;
    } else {
      final head = notes.first;
      result = Chord(
        notes: notes,
        duration: duration,
        articulations: head.articulations,
        tie: head.tie,
        slur: head.slur,
        beam: head.beam,
        ornaments: head.ornaments,
        voice: voice,
      );
    }
    _tupletInfo[result] = tuplet;
    return result;
  }

  final Map<MusicalElement, ({int actual, int normal})?> _tupletInfo =
      Map.identity();

  /// Tempo marks an `mm` text has already completed.
  final Set<TempoMark> _tempoDone = Set.identity();

  /// `!LO:NM:tup=` hints, by the event they open.
  final Map<MusicalElement, ({int actual, int normal, int events})> _hints =
      Map.identity();

  /// The beam state of the event in [column]: start at `L`, end at `J`,
  /// inner while a beam is open.
  ///
  /// Grace notes beam among themselves: their beams are counted apart, so a
  /// beamed group of graces inside a beamed group of notes leaves the outer
  /// one alone.
  BeamType? _beamUpdate(_Column column, KernNoteToken token, Note? note) {
    final grace = token.grace;
    final open = grace ? column.openGraceBeams : column.openBeams;
    BeamType? type;
    if (token.beamStarts > 0 && open == 0) {
      type = BeamType.start;
    } else if (token.beamEnds > 0) {
      type = BeamType.end;
    } else if (open > 0) {
      type = BeamType.inner;
    }
    var next = open + token.beamStarts - token.beamEnds;
    if (next < 0) next = 0;
    if (type == BeamType.end && next > 0) type = BeamType.inner;
    if (grace) {
      column.openGraceBeams = next;
    } else {
      column.openBeams = next;
    }
    return note == null ? null : type;
  }

  Note _note(
    KernNoteToken token,
    MusicDuration duration,
    _Column column,
    int voice,
    bool grace,
  ) {
    final alter = token.alter.toDouble();
    AccidentalType? accidental;
    if (token.explicitAccidental) {
      accidental = switch (token.alter) {
        0 => AccidentalType.natural,
        1 => AccidentalType.sharp,
        -1 => AccidentalType.flat,
        2 => AccidentalType.doubleSharp,
        -2 => AccidentalType.doubleFlat,
        3 => AccidentalType.tripleSharp,
        _ => AccidentalType.tripleFlat,
      };
    }
    final slurs = token.slurs;
    return Note(
      pitch: Pitch(
        step: token.step!,
        octave: token.octave,
        alter: alter,
        accidentalType: accidental,
      ),
      duration: duration,
      articulations: List.of(token.articulations),
      tie: token.tie,
      slur: slurs.isEmpty ? null : slurs.last.type,
      slurs: List.of(slurs),
      ornaments: List.of(token.ornaments),
      voice: voice,
      isGraceNote: grace,
      accidentalParenthesis: token.parenthesis,
      crossStaffMove: column.crossStaff,
    );
  }

  // ------------------------------------------------------------- score

  /// Kern tracks top staff first: by `*staffN`, else right to left (the
  /// leftmost **kern spine is the lowest staff).
  List<int> _orderedTracks() {
    final tracks = List<int>.of(kernOrder);
    final index = {for (var i = 0; i < kernOrder.length; i++) kernOrder[i]: i};
    tracks.sort((a, b) {
      final sa = staves[a]!.staffNumber;
      final sb = staves[b]!.staffNumber;
      if (sa != null && sb != null && sa != sb) return sa.compareTo(sb);
      if (sa != null && sb == null) return -1;
      if (sa == null && sb != null) return 1;
      return index[b]!.compareTo(index[a]!);
    });
    return tracks;
  }

  Score _score() {
    final ordered = _orderedTracks();
    final built = <int, Staff>{};
    for (final track in ordered) {
      built[track] = _staff(staves[track]!);
    }
    final groups = _groups(ordered, built);
    final refs = <String, List<String>>{};
    for (final entry in doc.references) {
      (refs[entry.key] ??= []).add(kernRecordTextDecode(entry.value));
    }
    String? ref(String key) => doc.reference(key) == null
        ? null
        : kernRecordTextDecode(doc.reference(key)!);
    return Score(
      title: ref(kernTitleKey),
      subtitle: ref(kernSubtitleKey),
      composer: ref(kernComposerKey),
      lyricist: ref(kernLyricistKey),
      arranger: ref(kernArrangerKey),
      copyright: ref(kernCopyrightKey),
      staffGroups: groups,
      metadata: refs.isEmpty ? const {} : {kernReferencesMetadataKey: refs},
    );
  }

  Staff _staff(_StaffBuilder b) {
    final staff = Staff(
      lineCount: b.lineCount,
      name: b.name,
      abbreviation: b.abbreviation,
      transposition: b.transposition,
    );
    for (final draft in b.measures) {
      staff.add(_measure(draft));
    }
    return staff;
  }

  Measure _measure(_MeasureDraft draft) {
    final voiceNumbers = draft.voices.keys.toList()..sort();
    final voices = {
      for (final v in voiceNumbers) v: _groupTuplets(draft.voices[v]!),
    };
    if (voiceNumbers.isEmpty ||
        (voiceNumbers.length == 1 && voiceNumbers.first == 1)) {
      final measure = Measure(
        number: draft.number,
        isImplicit: draft.isImplicit,
      );
      measure.elements.addAll(draft.lead);
      if (voiceNumbers.isNotEmpty) measure.elements.addAll(voices[1]!);
      return measure;
    }
    final measure = MultiVoiceMeasure()
      ..number = draft.number
      ..isImplicit = draft.isImplicit;
    measure.elements.addAll(draft.lead);
    for (final v in voiceNumbers) {
      final elements = voices[v]!;
      measure.addVoice(Voice(number: v, elements: elements));
    }
    return measure;
  }

  /// Wraps runs of tuplet-valued events into [Tuplet]s; see
  /// [groupKernTuplets] for the rule and the `!LO:NM:tup=` hints.
  List<MusicalElement> _groupTuplets(List<MusicalElement> elements) {
    final candidates = [
      for (final e in elements)
        KernTupletCandidate(
          isEvent: _isEvent(e),
          grace:
              (e is Note && e.isGraceNote) ||
              (e is Chord && e.notes.every((n) => n.isGraceNote)),
          ratio: _tupletInfo[e],
          written: _writtenValue(e),
          base: _baseValue(e),
          hint: _hints[e],
        ),
    ];
    final runs = groupKernTuplets(candidates);
    if (runs.isEmpty) return elements;
    final result = <MusicalElement>[];
    var i = 0;
    for (final run in runs) {
      while (i < run.start) {
        result.add(elements[i++]);
      }
      var inner = elements.sublist(run.start, run.end);
      if (_hints[elements[run.start]] != null) {
        // A hinted group may say what the durations cannot (a 2:1 of
        // halves sounds like plain quarters): the written values follow
        // from what sounds and the ratio.
        inner = [for (final e in inner) _respell(e, run.actual, run.normal)];
      }
      result.add(
        Tuplet(
          actualNotes: run.actual,
          normalNotes: run.normal,
          elements: inner,
        ),
      );
      i = run.end;
    }
    while (i < elements.length) {
      result.add(elements[i++]);
    }
    return result;
  }

  /// [e] written for a tuplet of [actual]:[normal]: its sounding value
  /// times actual/normal, when that is a plain note value.
  MusicalElement _respell(MusicalElement e, int actual, int normal) {
    if (!_isEvent(e)) return e;
    if ((e is Note && e.isGraceNote) ||
        (e is Chord && e.notes.every((n) => n.isGraceNote))) {
      return e;
    }
    final own = _tupletInfo[e];
    final sounding = own == null
        ? _writtenValue(e)
        : _writtenValue(e) * HumRational(own.normal, own.actual);
    final spelled = spellDuration(sounding * HumRational(actual, normal));
    if (spelled == null || spelled.actual != 1) return e;
    final d = MusicDuration(spelled.type, dots: spelled.dots);
    final MusicalElement result = switch (e) {
      Note n => _copyNote(n, duration: d),
      Chord c => Chord(
        notes: [for (final n in c.notes) _copyNote(n, duration: d)],
        duration: d,
        articulations: c.articulations,
        tie: c.tie,
        slur: c.slur,
        beam: c.beam,
        ornaments: c.ornaments,
        dynamic: c.dynamic,
        voice: c.voice,
      ),
      Rest r => Rest(duration: d, ornaments: r.ornaments),
      Space() => Space(duration: d),
      _ => e,
    };
    return result;
  }

  HumRational _writtenValue(MusicalElement e) {
    final d = switch (e) {
      Note n => n.duration,
      Chord c => c.duration,
      Rest r => r.duration,
      Space s => s.duration,
      _ => null,
    };
    if (d == null) return HumRational.zero;
    return durationTypeValue(d.type) * dotFactor(d.dots);
  }

  HumRational _baseValue(MusicalElement e) {
    final d = switch (e) {
      Note n => n.duration,
      Chord c => c.duration,
      Rest r => r.duration,
      Space s => s.duration,
      _ => null,
    };
    if (d == null) return HumRational.zero;
    return durationTypeValue(d.type);
  }

  List<StaffGroup> _groups(List<int> ordered, Map<int, Staff> built) {
    // Staff number used by !!!system-decoration: *staffN, else position.
    final byNumber = <int, int>{};
    for (var i = 0; i < ordered.length; i++) {
      final b = staves[ordered[i]]!;
      byNumber[b.staffNumber ?? (i + 1)] = ordered[i];
    }
    final decoration = doc.reference(kernSystemDecorationKey);
    final groups = <({List<int> tracks, BracketType bracket, bool connect})>[];
    if (decoration != null) {
      _parseDecoration(decoration, byNumber, groups);
    }
    // Every staff not named by the decoration gets the part grouping.
    final placed = {for (final g in groups) ...g.tracks};
    final remaining = ordered.where((t) => !placed.contains(t)).toList();
    if (groups.isNotEmpty && remaining.isNotEmpty) {
      _warn(
        'Humdrum !!!system-decoration does not name every staff; the others '
        'were grouped by *part.',
      );
    }
    final byPart = <({List<int> tracks, BracketType bracket, bool connect})>[];
    var i = 0;
    while (i < remaining.length) {
      final part = staves[remaining[i]]!.partNumber;
      final tracks = [remaining[i]];
      i++;
      while (part != null &&
          i < remaining.length &&
          staves[remaining[i]]!.partNumber == part) {
        tracks.add(remaining[i]);
        i++;
      }
      byPart.add((
        tracks: tracks,
        bracket: tracks.length > 1 ? BracketType.brace : BracketType.none,
        connect: tracks.length > 1,
      ));
    }
    final all = [...groups, ...byPart];
    all.sort(
      (a, b) => ordered
          .indexOf(a.tracks.first)
          .compareTo(ordered.indexOf(b.tracks.first)),
    );
    final result = <StaffGroup>[];
    for (final g in all) {
      final builders = [for (final t in g.tracks) staves[t]!];
      // A part of several staves sharing one *I" name is one instrument:
      // the name labels the group.
      String? groupName;
      String? groupAbbreviation;
      final samePart =
          builders.length > 1 &&
          builders.first.partNumber != null &&
          builders.every((b) => b.partNumber == builders.first.partNumber);
      if (samePart &&
          builders.first.name != null &&
          builders.every((b) => b.name == builders.first.name)) {
        groupName = builders.first.name;
        groupAbbreviation =
            builders.every((b) => b.abbreviation == builders.first.abbreviation)
            ? builders.first.abbreviation
            : null;
      }
      final shared = groupName != null;
      groupName ??= builders.first.groupName;
      groupAbbreviation ??= builders.first.groupAbbreviation;
      final staffList = <Staff>[];
      for (final t in g.tracks) {
        final s = built[t]!;
        staffList.add(
          !shared
              ? s
              : Staff(
                  measures: s.measures,
                  lineCount: s.lineCount,
                  transposition: s.transposition,
                  tabTuning: s.tabTuning,
                  capo: s.capo,
                ),
        );
      }
      result.add(
        StaffGroup(
          staves: staffList,
          bracket: g.bracket,
          name: groupName,
          abbreviation: groupAbbreviation,
          connectBarlines: g.connect,
        ),
      );
    }
    return result;
  }

  /// Reads `!!!system-decoration: [(s1,s2)]{(s3,s4)}s5`: each top-level
  /// item is a group; `[]` a bracket, `{}` a brace, `()` barlines joined.
  void _parseDecoration(
    String text,
    Map<int, int> byNumber,
    List<({List<int> tracks, BracketType bracket, bool connect})> groups,
  ) {
    var depth = 0;
    var bracket = BracketType.none;
    var connect = false;
    var tracks = <int>[];
    final seen = <int>{};
    void flush() {
      if (tracks.isNotEmpty) {
        groups.add((tracks: tracks, bracket: bracket, connect: connect));
      }
      tracks = [];
      bracket = BracketType.none;
      connect = false;
    }

    var i = 0;
    while (i < text.length) {
      final ch = text[i];
      if (ch == '[' || ch == '{' || ch == '(') {
        if (depth == 0) {
          flush();
          bracket = switch (ch) {
            '[' => BracketType.bracket,
            '{' => BracketType.brace,
            _ => BracketType.none,
          };
        }
        if (ch == '(') connect = true;
        depth++;
      } else if (ch == ']' || ch == '}' || ch == ')') {
        depth = depth > 0 ? depth - 1 : 0;
        if (depth == 0) flush();
      } else if (ch == 's') {
        var j = i + 1;
        while (j < text.length &&
            text.codeUnitAt(j) >= 0x30 &&
            text.codeUnitAt(j) <= 0x39) {
          j++;
        }
        final n = j - i - 1 > 6 ? null : int.tryParse(text.substring(i + 1, j));
        final track = n == null ? null : byNumber[n];
        if (track != null && seen.add(track)) {
          if (depth == 0) flush();
          tracks.add(track);
          if (depth == 0) flush();
        }
        i = j;
        continue;
      }
      i++;
    }
    flush();
  }
}
