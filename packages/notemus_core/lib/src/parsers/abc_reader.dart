// lib/src/parsers/abc_reader.dart
// ABC 2.1 import: text -> Score, one per tune.
//
// Written from the ABC 2.1 standard (abcnotation.com/wiki/abc:standard:v2.1).
// No code from any ABC implementation was used.

import 'dart:collection';

import '../../core/core.dart';
import 'abc_common.dart';
import 'import_guard.dart';

/// One tune of an ABC file, as read by `AbcParser`.
class AbcTune {
  AbcTune({required this.referenceNumber, required this.score});

  /// The `X:` reference number, or null when the tune has none (a fragment
  /// without `X:`, or an `X:` without a number).
  final int? referenceNumber;

  /// The tune as a score: title, composer, every voice as a staff (or several
  /// voices on one staff, as `%%score` groups them).
  final Score score;

  /// The first `T:` title.
  String? get title => score.title;
}

/// Splits [source] into tunes and reads them. [select] picks which tunes to
/// read by their `X:` number; the rest are skipped without being parsed.
List<AbcTune> readAbcTunes(
  String source, {
  List<String>? warnings,
  bool Function(int? referenceNumber)? select,
  ImportLimits limits = ImportLimits.defaults,
}) {
  checkInputLength(source.length, 'ABC', limits);
  final lines = _splitLines(source);
  final fileHeader = <_Line>[];
  final tunes = <List<_Line>>[];
  List<_Line>? current;
  var sawX = false;
  for (final line in lines) {
    if (_isXLine(line.text)) {
      sawX = true;
      current = [line];
      tunes.add(current);
      continue;
    }
    if (current != null) {
      if (line.text.trim().isEmpty) {
        current = null; // a blank line ends the tune
      } else {
        current.add(line);
      }
    } else if (!sawX) {
      fileHeader.add(line);
    }
  }
  if (!sawX) {
    // A fragment without X:: the whole text is one tune.
    if (lines.every((l) => l.text.trim().isEmpty)) {
      throw const FormatException('ABC source is empty.');
    }
    final body = [
      for (final l in lines)
        if (l.text.trim().isNotEmpty) l,
    ];
    return [
      _AbcTuneReader(const [], body, warnings, limits, source.length).read(),
    ];
  }
  // File header lines: only fields and directives count; free text is
  // ignored, as the standard says.
  final header = [
    for (final l in fileHeader)
      if (_fieldMatch(l.text) != null || l.text.startsWith('%%')) l,
  ];
  final result = <AbcTune>[];
  for (final tune in tunes) {
    final number = _xNumber(tune.first.text);
    if (select != null && !select(number)) continue;
    result.add(
      _AbcTuneReader(header, tune, warnings, limits, source.length).read(),
    );
  }
  return result;
}

/// Whether [text] reads as ABC: it starts with `X:` or `%abc`, or it has a
/// `K:` line and another header field line.
bool looksLikeAbc(String text) {
  final trimmed = text.trimLeft();
  if (trimmed.startsWith('%abc') || RegExp(r'^X:').hasMatch(trimmed)) {
    return true;
  }
  final head = trimmed.length > 65536 ? trimmed.substring(0, 65536) : trimmed;
  final hasX = RegExp(r'^X:[ \t]*\d', multiLine: true).hasMatch(head);
  final hasK = RegExp(r'^K:', multiLine: true).hasMatch(head);
  final hasField = RegExp(r'^[TMLCQV]:', multiLine: true).hasMatch(head);
  return hasX || (hasK && hasField);
}

/// The `X:` numbers of every tune in [source], in order, without parsing the
/// tunes.
List<int?> abcTuneNumbers(String source) {
  final numbers = <int?>[];
  for (final line in _splitLines(source)) {
    if (_isXLine(line.text)) numbers.add(_xNumber(line.text));
  }
  return numbers;
}

class _Line {
  _Line(this.number, this.text);
  final int number;
  final String text;
}

List<_Line> _splitLines(String source) {
  var text = source;
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  final raw = text.split(RegExp(r'\r\n|\r|\n'));
  return [for (var i = 0; i < raw.length; i++) _Line(i + 1, raw[i])];
}

final RegExp _xLine = RegExp(r'^X:');
bool _isXLine(String text) => _xLine.hasMatch(text);

int? _xNumber(String text) {
  final m = RegExp(r'^X:\s*(\d{1,9})').firstMatch(text);
  return m == null ? null : int.parse(m.group(1)!);
}

final RegExp _field = RegExp(r'^([A-Za-z+]):(.*)$');
RegExpMatch? _fieldMatch(String text) => _field.firstMatch(text);

/// Fields allowed in the tune body.
const Set<String> _bodyFields = {
  'I', 'K', 'L', 'M', 'm', 'N', 'P', 'Q', 'R', 'r', 's', 'T', 'U', 'V', //
  'W', 'w', '+',
};

// ---------------------------------------------------------------- model

/// Key state of a voice: the signature and the alteration of every step.
class _KeyState {
  _KeyState(this.count, this.mode, this.alters);

  factory _KeyState.of(int count, KeyMode? mode) =>
      _KeyState(count, mode, abcKeyAlters(count));

  final int count;
  final KeyMode? mode;
  final Map<String, double> alters;
}

/// One note of an event (a chord has several).
class _Tone {
  _Tone(this.step, this.octave, this.alter, this.accidental);
  final String step;
  final int octave;
  final double alter;
  final AccidentalType? accidental;
  bool tieStart = false;
  bool tieEnd = false;
}

enum _Kind { note, chord, rest, space }

sealed class _Item {}

/// A model element placed as is (clef, key, dynamic, text, ...).
class _Element extends _Item {
  _Element(this.element);
  final MusicalElement element;
}

/// A note, chord, rest or invisible rest.
class _Event extends _Item {
  _Event(this.kind, this.length);
  final _Kind kind;
  AbcFraction length;
  final List<_Tone> tones = [];
  bool grace = false;
  bool acciaccatura = false;
  int graceGroup = 0;
  bool spaceBefore = false;
  bool fromX = false;
  final List<ArticulationType> articulations = [];
  final List<OrnamentType> ornaments = [];
  int tremolo = 0;
  int crossStaff = 0;
  final List<SlurEvent> slurs = [];
  BeamType? beamGroup;
  final Map<int, Syllable> lyrics = SplayTreeMap();
  final List<MusicalElement> after = [];
  int measureSerial = 0;

  bool get pitched => kind == _Kind.note || kind == _Kind.chord;
}

/// `y`: no element, but the voice is there in this bar.
class _Spacer extends _Item {}

class _Tuplet extends _Item {
  _Tuplet(this.p, this.q, this.remaining);
  final int p;
  final int q;
  int remaining;
  final List<_Item> items = [];
}

/// One bar of one ABC voice.
class _Bar {
  _Bar(this.serial);
  final int serial;

  /// The main voice and each `&` overlay.
  final List<List<_Item>> segments = [[]];
  BarlineType? left;
  BarlineType? right;
  ({int number, String? label})? voltaStart;
  ({int number, String? label})? voltaStop;
  MeasureBreak breakBefore = MeasureBreak.none;
  int? setNumber;
  final Set<String> flags = {};
  bool spacer = false;

  /// No note, rest or spacer yet: what is there (a key change, a text) still
  /// belongs to the bar that starts at the next note.
  bool get isEmpty =>
      !spacer && segments.every((s) => s.every((i) => i is _Element));

  bool get hasItems => spacer || segments.any((s) => s.isNotEmpty);
}

class _OpenSlur {
  _OpenSlur(this.number, this.event);
  int number;
  final _Event event;
}

/// An ABC voice (`V:`), or the single implicit voice of a tune without one.
class _Voice {
  _Voice(this.id, this.order);

  final String id;
  final int order;
  String? name;
  String? shortName;
  int? staffLines;
  int? transpose;
  int octaveShift = 0;
  int middleShift = 0;

  // Opening clef, key and meter: they stay placeholders until the first
  // event, so a `K:`/`M:` right after `V:` replaces rather than adds.
  AbcClef? clef;
  _KeyState? key;
  TimeSignature? meter;
  bool keyIsNone = false;
  final List<MusicalElement> openingExtras = [];

  late _KeyState keyState;
  TimeSignature? meterState;
  late AbcFraction unit;

  final List<_Bar> bars = [];
  late _Bar bar;
  int overlay = 0;
  bool started = false;

  final List<_Tuplet> tuplets = [];
  final List<_OpenSlur> openSlurs = [];
  int pendingSlurs = 0;
  final List<AbcDecoration> pendingDecorations = [];
  AbcFraction? nextFactor;
  _Event? last;

  /// The last note or chord, grace notes included: what ")" closes on.
  _Event? lastSlurTarget;
  bool spaceSeen = true;
  Map<String, double> barAlters = {};
  MeasureBreak pendingBreak = MeasureBreak.none;
  ({int number, String? label})? openVolta;
  int? pendingSetNumber;
  final Set<String> pendingFlags = {};

  // Lyrics.
  final List<_Event> lyricEvents = [];
  int lyricFrom = 0;
  int lyricPos = 0;
  bool lastLineWasLyrics = false;
  int verse = 0;
  final Map<int, bool> verseHyphen = {};

  List<_Item> get container =>
      tuplets.isNotEmpty ? tuplets.last.items : bar.segments[overlay];
}

// ---------------------------------------------------------------- reader

class _AbcTuneReader {
  _AbcTuneReader(
    this.fileHeader,
    this.lines,
    this.warnings,
    this.limits,
    this.inputLength,
  );

  final List<_Line> fileHeader;
  final List<_Line> lines;
  final List<String>? warnings;
  final ImportLimits limits;
  final int inputLength;

  int? referenceNumber;
  int lineNumber = 0;

  final List<String> titles = [];
  final List<String> composers = [];
  final Map<String, dynamic> metadata = {};
  String? copyright;
  String? lyricist;
  String? arranger;
  final List<String> words = [];

  AbcFraction? headerUnit;
  TimeSignature? headerMeter;
  bool headerMeterSet = false;
  _KeyState headerKey = _KeyState.of(0, null);
  bool headerKeyIsNone = true;
  AbcClef? headerClef;
  int headerOctave = 0;
  int headerMiddleShift = 0;
  int? headerTranspose;
  TempoMark? headerTempo;
  bool inBody = false;

  final Map<String, _Voice> voices = {};
  final Map<String, String> voiceParams = {};
  _Voice? voice;
  String? scoreSpec;
  final Map<String, int> voiceNumbers = {};
  final Map<int, Map<String, String>> groupInfo = {};
  bool unnumbered = false;

  bool eolBreaks = true;
  bool dollarBreaks = true;
  final Map<String, String> symbols = Map.of(abcDefaultSymbols);
  final Set<String> warnedOnce = {};

  int barSerial = 0;
  int expandedBars = 0;
  int eventCount = 0;

  void warn(String message) {
    final where = referenceNumber == null
        ? 'line $lineNumber'
        : 'tune X:$referenceNumber, line $lineNumber';
    warnings?.add('ABC $where: $message');
  }

  void warnOnce(String key, String message) {
    if (warnedOnce.add(key)) warn(message);
  }

  AbcTune read() {
    for (final line in fileHeader) {
      lineNumber = line.number;
      _headerLine(line.text, fromFileHeader: true);
    }
    for (final line in lines) {
      lineNumber = line.number;
      if (!inBody) {
        _headerLine(line.text);
      } else {
        _bodyLine(line.text);
      }
    }
    if (!inBody) _startBody();
    return AbcTune(referenceNumber: referenceNumber, score: _buildScore());
  }

  // ------------------------------------------------------------ header

  void _headerLine(String text, {bool fromFileHeader = false}) {
    if (text.startsWith('%%')) {
      _directive(text.substring(2));
      return;
    }
    if (text.startsWith('%') || text.trim().isEmpty) return;
    final m = _fieldMatch(text);
    if (m == null) {
      // Music before K:: be lenient, start the body here.
      warn('music before the K: field; the header ends here.');
      _startBody();
      _bodyLine(text);
      return;
    }
    final name = m.group(1)!;
    final value = _stripComment(m.group(2)!).trim();
    switch (name) {
      case 'X':
        referenceNumber = _xNumber(text);
      case 'T':
        if (!fromFileHeader && value.isNotEmpty) {
          titles.add(abcUnescapeText(value));
        }
      case 'C':
        composers.add(abcUnescapeText(value));
      case 'L':
        headerUnit = _parseUnit(value) ?? headerUnit;
      case 'M':
        headerMeter = _parseMeter(value);
        headerMeterSet = true;
      case 'Q':
        headerTempo = _parseTempo(value) ?? headerTempo;
      case 'V':
        final id = _voiceId(value);
        if (id != null) {
          final rest = value.substring(value.indexOf(id) + id.length);
          voiceParams[id] = '${voiceParams[id] ?? ''} $rest';
          _voiceFor(id, declareOnly: true);
        }
      case 'K':
        _headerKey(value);
        _startBody();
      case 'I':
        _instruction(value);
      case 'U':
        _userSymbol(value);
      case 'W':
        words.add(abcUnescapeText(value));
      case 'w':
        warn('w: lyrics in the header have no notes to go with; ignored.');
      case 'P' ||
          'O' ||
          'A' ||
          'B' ||
          'D' ||
          'F' ||
          'G' ||
          'H' ||
          'N' || //
          'R' ||
          'S' ||
          'Z' ||
          'r':
        if (!fromFileHeader) {
          final key = 'abc.$name';
          final existing = metadata[key];
          metadata[key] = existing == null
              ? abcUnescapeText(value)
              : '$existing\n${abcUnescapeText(value)}';
        }
      case '+':
        break;
      case 'm' || 's':
        warnOnce('field-$name', '$name: fields are not supported; ignored.');
      default:
        warnOnce('field-$name', 'unknown field $name: ignored.');
    }
  }

  void _headerKey(String value) {
    final parsed = _parseKey(value);
    if (parsed.key != null) {
      headerKey = parsed.key!;
      headerKeyIsNone = parsed.none;
    }
    if (parsed.clef != null) headerClef = parsed.clef;
    if (parsed.octave != null) headerOctave = parsed.octave!;
    if (parsed.middleShift != null) headerMiddleShift = parsed.middleShift!;
    if (parsed.transpose != null) headerTranspose = parsed.transpose;
  }

  void _startBody() {
    if (inBody) return;
    inBody = true;
    headerUnit ??= _defaultUnit(headerMeter);
    // Voices declared in the header take their initial state now.
    for (final v in voices.values) {
      _initVoice(v);
    }
  }

  AbcFraction _defaultUnit(TimeSignature? meter) {
    if (meter == null || meter.isFreeTime) return AbcFraction(1, 8);
    return meter.numerator / meter.denominator < 0.75
        ? AbcFraction(1, 16)
        : AbcFraction(1, 8);
  }

  // -------------------------------------------------------- directives

  void _directive(String raw) {
    final text = _stripComment(raw).trim();
    final space = text.indexOf(RegExp(r'\s'));
    final name = (space < 0 ? text : text.substring(0, space)).toLowerCase();
    final arg = space < 0 ? '' : text.substring(space + 1).trim();
    switch (name) {
      case 'score' || 'staves':
        scoreSpec = arg;
      case 'linebreak':
        _linebreak(arg);
      case 'newpage':
        if (inBody && voice != null) voice!.pendingBreak = MeasureBreak.page;
      case 'setbarnb':
        final n = int.tryParse(arg);
        if (n != null && inBody && voice != null) {
          voice!.pendingSetNumber = n;
          _settleBarInfo(voice!);
        }
      case 'abc-copyright':
        copyright = copyright == null
            ? abcUnescapeText(arg)
            : '$copyright\n${abcUnescapeText(arg)}';
      case 'notemus-voice':
        final parts = arg.split(RegExp(r'\s+'));
        final n = parts.length == 2 ? int.tryParse(parts[1]) : null;
        if (n != null && n > 0 && n < 1000) voiceNumbers[parts[0]] = n;
      case 'notemus-group':
        final m = RegExp(r'^(\d+)\s*(.*)$').firstMatch(arg);
        if (m != null) {
          final index = int.parse(m.group(1)!);
          if (index < 10000) groupInfo[index] = _keyValues(m.group(2)!);
        }
      case 'notemus-unnumbered':
        unnumbered = true;
      case 'notemus-lyricist':
        lyricist = abcUnescapeText(arg);
      case 'notemus-arranger':
        arranger = abcUnescapeText(arg);
      default:
        break; // ABC: directives a program does not know are ignored.
    }
  }

  void _instruction(String value) {
    final text = value.trim();
    final space = text.indexOf(RegExp(r'\s'));
    final name = (space < 0 ? text : text.substring(0, space)).toLowerCase();
    final arg = space < 0 ? '' : text.substring(space + 1).trim();
    switch (name) {
      case 'linebreak':
        _linebreak(arg);
      case 'setbarnb':
        final n = int.tryParse(arg);
        if (n != null && voice != null) {
          voice!.pendingSetNumber = n;
          _settleBarInfo(voice!);
        }
      case 'notemus-bar':
        if (voice != null) {
          voice!.pendingFlags.addAll(arg.split(RegExp(r'\s+')));
          _settleBarInfo(voice!);
        }
      case 'score' || 'staves':
        scoreSpec = arg;
      case 'newpage':
        if (voice != null) voice!.pendingBreak = MeasureBreak.page;
      default:
        _directive(text);
    }
  }

  /// Bar numbers and flags go to the bar that is still empty, else to the
  /// next one.
  void _settleBarInfo(_Voice v) {
    if (!v.bar.isEmpty) return;
    if (v.pendingSetNumber != null) {
      v.bar.setNumber = v.pendingSetNumber;
      v.pendingSetNumber = null;
    }
    if (v.pendingFlags.isNotEmpty) {
      v.bar.flags.addAll(v.pendingFlags);
      v.pendingFlags.clear();
    }
  }

  void _linebreak(String arg) {
    final parts = arg.split(RegExp(r'\s+'));
    eolBreaks = parts.contains('<EOL>');
    dollarBreaks = parts.contains(r'$');
    if (parts.contains('<none>')) {
      eolBreaks = false;
      dollarBreaks = false;
    }
  }

  void _userSymbol(String value) {
    final m = RegExp(r'^\s*(\S)\s*=\s*(.*)$').firstMatch(value);
    if (m == null) return;
    var target = m.group(2)!.trim();
    if (target.length >= 2 &&
        ((target.startsWith('!') && target.endsWith('!')) ||
            (target.startsWith('+') && target.endsWith('+')))) {
      target = target.substring(1, target.length - 1);
    }
    symbols[m.group(1)!] = target;
  }

  Map<String, String> _keyValues(String text) {
    final out = <String, String>{};
    for (final m in RegExp(
      r'([A-Za-z-]+)\s*=\s*("((?:[^"\\]|\\.)*)"|\S+)',
    ).allMatches(text)) {
      out[m.group(1)!.toLowerCase()] = m.group(3) ?? m.group(2)!;
    }
    return out;
  }

  // ------------------------------------------------------ field values

  AbcFraction? _parseUnit(String value) {
    final m = RegExp(r'^(\d{1,4})\s*/\s*(\d{1,4})').firstMatch(value);
    if (m == null) {
      final whole = int.tryParse(value.trim());
      if (whole == 1) return AbcFraction(1);
      warn('L: "$value" is not a fraction; ignored.');
      return null;
    }
    final n = int.parse(m.group(1)!);
    final d = int.parse(m.group(2)!);
    if (n < 1 || d < 1) {
      warn('L: "$value" is not a positive fraction; ignored.');
      return null;
    }
    return AbcFraction(n, d);
  }

  /// `M:` value: null for no meter.
  TimeSignature? _parseMeter(String value) {
    final v = value.trim();
    if (v.isEmpty) return null;
    final lower = v.toLowerCase();
    if (lower == 'none') return TimeSignature.free();
    if (v == 'C') {
      return TimeSignature(numerator: 4, denominator: 4);
    }
    if (v == 'C|') {
      return TimeSignature(numerator: 2, denominator: 2);
    }
    final m = RegExp(
      r'^\(?\s*(\d{1,4}(?:\s*\+\s*\d{1,4})*)\s*\)?\s*/\s*(\d{1,4})',
    ).firstMatch(v);
    if (m == null) {
      warn('M: "$value" is not a meter; ignored.');
      return null;
    }
    final groups = [
      for (final g in m.group(1)!.split('+')) int.parse(g.trim()),
    ];
    final denominator = int.parse(m.group(2)!);
    final numerator = groups.fold(0, (a, b) => a + b);
    if (numerator < 1 ||
        numerator > 1024 ||
        denominator < 1 ||
        denominator > 1024 ||
        groups.any((g) => g < 1)) {
      warn('M: "$value" has a term outside 1..1024; ignored.');
      return null;
    }
    if (groups.length > 1) {
      return TimeSignature.additive(groups: groups, denominator: denominator);
    }
    return TimeSignature(
      numerator: numerator,
      denominator: denominator,
      displayCommonTimeSignatureGlyphs: false,
    );
  }

  TempoMark? _parseTempo(String value) {
    var rest = value.trim();
    final texts = <String>[];
    rest = rest.replaceAllMapped(RegExp(r'"((?:[^"\\]|\\.)*)"'), (m) {
      texts.add(abcUnescapeText(m.group(1)!));
      return ' ';
    }).trim();
    final text = texts.isEmpty ? null : texts.join(' ');
    DurationType beat = DurationType.quarter;
    int? bpm;
    final eq = RegExp(r'^(.*?)=\s*(\d{1,5})').firstMatch(rest);
    if (eq != null) {
      bpm = int.parse(eq.group(2)!);
      final beats = eq.group(1)!.trim().split(RegExp(r'\s+'));
      final first = beats.isEmpty ? '' : beats.first;
      final f = RegExp(r'^(\d{1,4})/(\d{1,4})$').firstMatch(first);
      if (f != null) {
        final length = AbcFraction(
          int.parse(f.group(1)!),
          int.parse(f.group(2)!).clamp(1, 4096),
        );
        beat = abcDurationFor(length)?.type ?? beat;
      } else if (first.startsWith('C') || first.startsWith('L')) {
        final unit = voice?.unit ?? headerUnit ?? AbcFraction(1, 8);
        beat = abcDurationFor(unit)?.type ?? beat;
      }
    } else {
      final legacy = RegExp(r'^(\d{1,5})$').firstMatch(rest);
      if (legacy != null) {
        bpm = int.parse(legacy.group(1)!);
        final unit = voice?.unit ?? headerUnit ?? AbcFraction(1, 8);
        beat = abcDurationFor(unit)?.type ?? beat;
      } else {
        final beatOnly = RegExp(r'^(\d{1,4})/(\d{1,4})$').firstMatch(rest);
        if (beatOnly != null) {
          final length = AbcFraction(
            int.parse(beatOnly.group(1)!),
            int.parse(beatOnly.group(2)!).clamp(1, 4096),
          );
          beat = abcDurationFor(length)?.type ?? beat;
        }
      }
    }
    if (bpm != null && (bpm < 1 || bpm > 10000)) {
      warn('Q: tempo $bpm is outside 1..10000; the number was dropped.');
      bpm = null;
    }
    if (bpm == null && text == null && eq == null) {
      if (rest.isNotEmpty && !RegExp(r'^\d{1,4}/\d{1,4}$').hasMatch(rest)) {
        warn('Q: "$value" is not a tempo; ignored.');
        return null;
      }
    }
    return TempoMark(beatUnit: beat, bpm: bpm, text: text);
  }

  /// The key part of a `K:` (or the clef part of a `V:`) value.
  ({
    _KeyState? key,
    bool none,
    AbcClef? clef,
    int? octave,
    int? middleShift,
    int? transpose,
    int? staffLines,
    String? name,
    String? shortName,
  })
  _parseKey(String value, {bool keyAllowed = true}) {
    final tokens = _tokens(value);
    _KeyState? key;
    var none = false;
    AbcClef? clef;
    int? octave;
    String? middle;
    int? transpose;
    int? staffLines;
    String? name;
    String? shortName;
    var i = 0;
    if (keyAllowed && tokens.isNotEmpty && !tokens.first.contains('=')) {
      final first = tokens.first;
      final tonic = RegExp(r'^([A-G])([#b]?)(.*)$').firstMatch(first);
      if (first.toLowerCase() == 'none') {
        key = _KeyState.of(0, KeyMode.none);
        none = true;
        i = 1;
      } else if (first == 'HP') {
        key = _KeyState.of(0, KeyMode.none);
        none = true;
        i = 1;
      } else if (first == 'Hp') {
        key = _KeyState(2, KeyMode.mixolydian, {...abcKeyAlters(2), 'G': 0.0});
        i = 1;
      } else if (tonic != null) {
        final step = tonic.group(1)!;
        final accidental = tonic.group(2)!;
        var modeText = tonic.group(3)!;
        i = 1;
        if (modeText.isEmpty &&
            tokens.length > 1 &&
            abcModeFromWord(tokens[1]) != null &&
            !tokens[1].contains('=')) {
          modeText = tokens[1];
          i = 2;
        }
        KeyMode? mode;
        if (modeText.isNotEmpty) {
          mode = abcModeFromWord(modeText);
          if (mode == null) {
            warn('K: mode "$modeText" is not an ABC mode; read as major.');
          }
        }
        var fifths = abcFifthsOfStep[step]!;
        if (accidental == '#') fifths += 7;
        if (accidental == 'b') fifths -= 7;
        var count = fifths + abcModeOffset(mode);
        if (count > 7 || count < -7) {
          warn('K: $first needs $count accidentals; clamped to 7.');
        }
        final alters = abcKeyAlters(count);
        count = count.clamp(-7, 7);
        key = _KeyState(count, mode, alters);
      }
    }
    // Explicit accidentals and parameters.
    var explicitOnly = false;
    final explicit = <String, double>{};
    for (; i < tokens.length; i++) {
      final t = tokens[i];
      if (t == 'exp') {
        explicitOnly = true;
        continue;
      }
      final acc = RegExp(r'^(\^\^|__|\^|_|=)([A-Ga-g])$').firstMatch(t);
      if (acc != null) {
        final alter = switch (acc.group(1)) {
          '^^' => 2.0,
          '__' => -2.0,
          '^' => 1.0,
          '_' => -1.0,
          _ => 0.0,
        };
        explicit[acc.group(2)!.toUpperCase()] = alter;
        continue;
      }
      final kv = RegExp(r'^([A-Za-z-]+)=(.*)$').firstMatch(t);
      if (kv != null) {
        final k = kv.group(1)!.toLowerCase();
        final v = kv.group(2)!;
        switch (k) {
          case 'clef':
            clef = abcClefFromName(v);
            if (clef == null) warn('unknown clef "$v"; treble used.');
            clef ??= abcClefFor(ClefType.treble);
          case 'octave':
            octave = int.tryParse(v)?.clamp(-4, 4);
          case 'middle' || 'm':
            middle = v;
          case 'transpose' || 't':
            transpose = int.tryParse(v)?.clamp(-48, 48);
          case 'stafflines':
            staffLines = int.tryParse(v)?.clamp(0, 12);
          case 'name' || 'nm':
            name = _unquote(v);
          case 'subname' || 'sname' || 'snm':
            shortName = _unquote(v);
          default:
            break; // stem=, gstem=, perc=, ...
        }
        continue;
      }
      final bareClef = abcClefFromName(t);
      if (bareClef != null) {
        clef = bareClef;
        continue;
      }
    }
    if (key != null && explicit.isNotEmpty) {
      final alters = explicitOnly
          ? {for (final s in Pitch.validSteps) s: 0.0}
          : Map.of(key.alters);
      alters.addAll(explicit);
      // The model can show a standard signature only: keep the count that
      // spells the same alterations, if there is one.
      var count = key.count;
      for (var c = -7; c <= 7; c++) {
        final std = abcKeyAlters(c);
        if (Pitch.validSteps.every((s) => std[s] == alters[s])) {
          count = c;
          break;
        }
      }
      key = _KeyState(count, key.mode, alters);
    } else if (key == null && explicit.isNotEmpty) {
      warn('K: accidentals without a tonic are ignored.');
    }
    int? middleShift;
    if (middle != null) {
      final reference = clef ?? abcClefFor(ClefType.treble);
      final pitch = RegExp(r"^([A-Ga-g])([,']*)$").firstMatch(middle.trim());
      if (pitch != null) {
        final letter = pitch.group(1)!;
        var oct = letter == letter.toUpperCase() ? 4 : 5;
        for (final ch in pitch.group(2)!.split('')) {
          oct += ch == ',' ? -1 : 1;
        }
        final index = oct * 7 + Pitch.validSteps.indexOf(letter.toUpperCase());
        middleShift = reference.middleIndex - index;
      }
    }
    return (
      key: key,
      none: none,
      clef: clef,
      octave: octave,
      middleShift: middleShift,
      transpose: transpose,
      staffLines: staffLines,
      name: name,
      shortName: shortName,
    );
  }

  /// Splits a field value on spaces, keeping quoted strings whole.
  List<String> _tokens(String value) {
    final out = <String>[];
    final m = RegExp(r'([A-Za-z-]+=)?"(?:[^"\\]|\\.)*"|\S+').allMatches(value);
    for (final t in m) {
      out.add(t.group(0)!);
    }
    return out;
  }

  String _unquote(String v) {
    var t = v;
    if (t.length >= 2 && t.startsWith('"') && t.endsWith('"')) {
      t = t.substring(1, t.length - 1);
    }
    return abcUnescapeText(t, newlines: true);
  }

  String? _voiceId(String value) {
    final m = RegExp(r'^\s*([^\s\]]+)').firstMatch(value);
    return m?.group(1);
  }

  String _stripComment(String text) {
    for (var i = 0; i < text.length; i++) {
      if (text[i] == '%' && (i == 0 || text[i - 1] != '\\')) {
        return text.substring(0, i);
      }
    }
    return text;
  }

  // ------------------------------------------------------------- voices

  _Voice _voiceFor(String id, {bool declareOnly = false}) {
    var v = voices[id];
    if (v == null) {
      if (voices.length >= limits.maxStaves) {
        throw ImportLimitException(
          'maxStaves',
          voices.length + 1,
          limits.maxStaves,
          'ABC voice count',
        );
      }
      v = _Voice(id, voices.length);
      voices[id] = v;
      if (inBody) _initVoice(v);
    }
    return v;
  }

  void _initVoice(_Voice v) {
    v.keyState = headerKey;
    v.key = headerKeyIsNone ? null : headerKey;
    v.keyIsNone = headerKeyIsNone;
    v.meterState = headerMeter;
    v.meter = headerMeter;
    v.unit = headerUnit!;
    v.clef = headerClef ?? abcClefFor(ClefType.treble);
    v.octaveShift = headerOctave;
    v.middleShift = headerMiddleShift;
    v.transpose = headerTranspose;
    v.bar = _Bar(barSerial++);
    final params = voiceParams[v.id];
    if (params != null) _applyVoiceParams(v, params);
  }

  void _applyVoiceParams(_Voice v, String params) {
    final parsed = _parseKey(params, keyAllowed: false);
    if (parsed.clef != null) _setClef(v, parsed.clef!);
    if (parsed.octave != null) v.octaveShift = parsed.octave!;
    if (parsed.middleShift != null) v.middleShift = parsed.middleShift!;
    if (parsed.transpose != null) v.transpose = parsed.transpose;
    if (parsed.staffLines != null) v.staffLines = parsed.staffLines;
    if (parsed.name != null) v.name = parsed.name;
    if (parsed.shortName != null) v.shortName = parsed.shortName;
  }

  _Voice _currentVoice() {
    if (voice != null) return voice!;
    // Music before any V:: the first declared voice, or an implicit one.
    voice = voices.isNotEmpty ? voices.values.first : _voiceFor('1');
    return voice!;
  }

  void _setClef(_Voice v, AbcClef clef) {
    if (!v.started) {
      v.clef = clef;
    } else if (clef.type != null) {
      v.container.add(_Element(Clef(clefType: clef.type!)));
    }
  }

  void _setKey(_Voice v, String value) {
    final parsed = _parseKey(value);
    if (parsed.key != null) {
      v.keyState = parsed.key!;
      if (!v.started) {
        v.key = parsed.none ? null : parsed.key;
        v.keyIsNone = parsed.none;
      } else {
        v.container.add(
          _Element(KeySignature(parsed.key!.count, mode: parsed.key!.mode)),
        );
      }
    }
    if (parsed.clef != null) _setClef(v, parsed.clef!);
    if (parsed.octave != null) v.octaveShift = parsed.octave!;
    if (parsed.middleShift != null) v.middleShift = parsed.middleShift!;
    if (parsed.transpose != null) v.transpose = parsed.transpose;
  }

  void _setMeter(_Voice v, String value) {
    final meter = _parseMeter(value);
    v.meterState = meter;
    if (!v.started) {
      v.meter = meter;
    } else if (meter != null) {
      v.container.add(_Element(meter));
    }
  }

  void _setTempo(_Voice v, String value) {
    final tempo = _parseTempo(value);
    if (tempo == null) return;
    v.container.add(_Element(tempo));
  }

  void _switchVoice(String value) {
    final id = _voiceId(value);
    if (id == null) return;
    final v = _voiceFor(id);
    voice = v;
    final rest = value.substring(value.indexOf(id) + id.length);
    if (rest.trim().isNotEmpty) _applyVoiceParams(v, rest);
  }

  // --------------------------------------------------------------- body

  void _bodyLine(String text) {
    if (text.startsWith('%%')) {
      _directive(text.substring(2));
      return;
    }
    if (text.startsWith('%')) return;
    final m = _fieldMatch(text);
    if (m != null && _bodyFields.contains(m.group(1))) {
      _bodyField(m.group(1)!, m.group(2)!);
      return;
    }
    if (text.trim().isEmpty) return;
    _musicLine(text);
  }

  void _bodyField(String name, String raw) {
    if (name == 'w') {
      _lyrics(raw);
      return;
    }
    if (name == '+' && (voice?.lastLineWasLyrics ?? false)) {
      _lyrics(raw, continuation: true);
      return;
    }
    final value = _stripComment(raw).trim();
    switch (name) {
      case 'K':
        _setKey(_currentVoice(), value);
      case 'M':
        _setMeter(_currentVoice(), value);
      case 'L':
        final unit = _parseUnit(value);
        if (unit != null) _currentVoice().unit = unit;
      case 'Q':
        _setTempo(_currentVoice(), value);
      case 'V':
        _switchVoice(value);
      case 'P':
        if (value.isNotEmpty) {
          _currentVoice().container.add(
            _Element(
              MusicText(text: abcUnescapeText(value), type: TextType.rehearsal),
            ),
          );
        }
      case 'I':
        _instruction(value);
      case 'U':
        _userSymbol(value);
      case 'W':
        words.add(abcUnescapeText(value));
      case 'T':
        break; // a section title; nothing in the model holds it
      default:
        break; // N:, R:, r:, s:, m:
    }
  }

  // ------------------------------------------------------------ lyrics

  void _lyrics(String raw, {bool continuation = false}) {
    final v = _currentVoice();
    if (continuation) {
      // +: carries on the w: line above, same verse.
    } else if (!v.lastLineWasLyrics) {
      v.verse = 0;
      v.lyricPos = v.lyricFrom;
    } else {
      v.verse++;
      v.lyricPos = v.lyricFrom;
    }
    v.lastLineWasLyrics = true;
    if (v.verse > 63) return;
    final events = v.lyricEvents;
    var p = v.lyricPos;
    final buffer = StringBuffer();
    var hasText = false;
    var overflow = false;
    // The syllable just placed, while a hyphen may still join it to the next.
    _Event? lastEvent;
    var lastHyphenated = false;

    void assign(bool hyphen) {
      if (!hasText) return;
      final text = buffer.toString();
      buffer.clear();
      hasText = false;
      if (p >= events.length) {
        overflow = true;
        return;
      }
      final previous = v.verseHyphen[v.verse] ?? false;
      final type = previous
          ? (hyphen ? SyllableType.middle : SyllableType.terminal)
          : (hyphen ? SyllableType.initial : SyllableType.single);
      v.verseHyphen[v.verse] = hyphen;
      if (text.trim().isNotEmpty) {
        events[p].lyrics[v.verse] = Syllable(text: text, type: type);
        lastEvent = events[p];
      } else {
        lastEvent = null;
      }
      lastHyphenated = hyphen;
      p++;
    }

    void hyphenateLast() {
      // "word -": the hyphen after a space still joins word to what follows.
      final e = lastEvent;
      if (e == null) return;
      final syllable = e.lyrics[v.verse];
      if (syllable == null) return;
      e.lyrics[v.verse] = Syllable(
        text: syllable.text,
        type: syllable.type == SyllableType.terminal
            ? SyllableType.middle
            : SyllableType.initial,
      );
      v.verseHyphen[v.verse] = true;
      lastHyphenated = true;
    }

    final text = _stripComment(raw);
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      switch (c) {
        case ' ' || '\t':
          assign(false);
        case '-':
          if (hasText) {
            assign(true);
          } else if (lastEvent != null && !lastHyphenated) {
            hyphenateLast();
          } else {
            p++; // a second hyphen skips a note
          }
        case '_':
          assign(false);
          lastEvent = null;
          p++;
        case '*':
          assign(false);
          lastEvent = null;
          p++;
        case '|':
          assign(false);
          lastEvent = null;
          if (p > 0 && p - 1 < events.length) {
            final barOf = events[p - 1].measureSerial;
            while (p < events.length && events[p].measureSerial <= barOf) {
              p++;
            }
          }
        case '~':
          buffer.write(' ');
          hasText = true;
        case '\\':
          if (i + 1 < text.length) {
            final next = text[i + 1];
            if (next == '-' || next == '_' || next == '*' || next == '~') {
              buffer.write(next);
            } else {
              buffer.write(abcUnescapeText(text.substring(i, i + 2)));
            }
            hasText = true;
            i++;
          }
        default:
          buffer.write(c);
          hasText = true;
      }
    }
    assign(false);
    v.lyricPos = p;
    if (overflow) warn('w: has more syllables than notes; the rest dropped.');
  }

  // ------------------------------------------------------------- music

  void _musicLine(String text) {
    final v = _currentVoice();
    if (v.lastLineWasLyrics) {
      v.lyricFrom = v.lyricEvents.length;
      v.lastLineWasLyrics = false;
    }
    final scanner = _Scanner(this, v, text);
    final continued = scanner.run();
    if (!continued && eolBreaks) _lineEnded(scanner.v);
  }

  void _lineEnded(_Voice v) {
    if (!v.started) return;
    if (v.bar.isEmpty && v.bars.isNotEmpty) {
      if (v.bar.breakBefore == MeasureBreak.none) {
        v.bar.breakBefore = MeasureBreak.system;
      }
    } else if (v.pendingBreak == MeasureBreak.none) {
      v.pendingBreak = MeasureBreak.system;
    }
  }

  // ------------------------------------------------------------- score

  Score _buildScore() {
    if (voices.isEmpty) _currentVoice();
    for (final v in voices.values) {
      _finishVoice(v);
    }
    final layout = _staffLayout();
    if (headerTempo != null && layout.isNotEmpty) {
      layout.first.staves.first.first.openingExtras.insert(0, headerTempo!);
    }
    final staffGroups = <StaffGroup>[];
    var groupIndex = 0;
    for (final group in layout) {
      groupIndex++;
      final staves = <Staff>[];
      for (final staffVoices in group.staves) {
        staves.add(_buildStaff(staffVoices));
      }
      if (staves.isEmpty) continue;
      final info = groupInfo[groupIndex] ?? const <String, String>{};
      var bracket = group.bracket;
      if (info['bracket'] == 'line') bracket = BracketType.line;
      staffGroups.add(
        StaffGroup(
          staves: staves,
          bracket: bracket,
          name: info['name'] == null ? null : _unquote('"${info['name']}"'),
          abbreviation: info['abbr'] == null
              ? null
              : _unquote('"${info['abbr']}"'),
          connectBarlines: info['connect'] == null
              ? group.connect
              : info['connect'] == 'yes',
        ),
      );
    }
    return Score(
      title: titles.isEmpty ? null : titles.first,
      subtitle: titles.length > 1 ? titles[1] : null,
      composer: composers.isEmpty ? null : composers.join('\n'),
      lyricist: lyricist,
      arranger: arranger,
      copyright: copyright,
      staffGroups: staffGroups,
      metadata: {
        ...metadata,
        if (referenceNumber != null) 'abc.X': referenceNumber,
        if (titles.length > 2) 'abc.T': titles.sublist(2).join('\n'),
        if (words.isNotEmpty) 'abc.W': words.join('\n'),
      },
    );
  }

  /// Staff groups, each a list of staves, each a list of voices.
  List<({List<List<_Voice>> staves, BracketType bracket, bool connect})>
  _staffLayout() {
    final result =
        <({List<List<_Voice>> staves, BracketType bracket, bool connect})>[];
    final used = <_Voice>{};
    final spec = scoreSpec;
    if (spec != null && spec.trim().isNotEmpty) {
      // Tokens: ( ) { } [ ] | and voice ids.
      final tokens = RegExp(
        r'[(){}\[\]|]|[^\s(){}\[\]|]+',
      ).allMatches(spec).map((m) => m.group(0)!).toList();
      var i = 0;
      List<_Voice> readStaff() {
        final staff = <_Voice>[];
        if (tokens[i] == '(') {
          i++;
          while (i < tokens.length && tokens[i] != ')') {
            final v = voices[tokens[i]];
            if (v != null && used.add(v)) staff.add(v);
            i++;
          }
          i++; // ')'
        } else {
          final v = voices[tokens[i]];
          if (v != null && used.add(v)) staff.add(v);
          i++;
        }
        return staff;
      }

      while (i < tokens.length) {
        final t = tokens[i];
        if (t == '{' || t == '[') {
          final close = t == '{' ? '}' : ']';
          i++;
          final staves = <List<_Voice>>[];
          var connect = false;
          while (i < tokens.length && tokens[i] != close) {
            if (tokens[i] == '|') {
              connect = true;
              i++;
              continue;
            }
            if (tokens[i] == '{' || tokens[i] == '[' || tokens[i] == '}') {
              i++; // nested groups are flattened
              continue;
            }
            final staff = readStaff();
            if (staff.isNotEmpty) staves.add(staff);
          }
          i++;
          if (staves.isNotEmpty) {
            result.add((
              staves: staves,
              bracket: t == '{' ? BracketType.brace : BracketType.bracket,
              connect: connect,
            ));
          }
        } else if (t == '|' || t == ')' || t == '}' || t == ']') {
          i++;
        } else {
          final staff = readStaff();
          if (staff.isNotEmpty) {
            result.add((
              staves: [staff],
              bracket: BracketType.none,
              connect: false,
            ));
          }
        }
      }
    }
    for (final v in voices.values) {
      if (used.contains(v)) continue;
      if (v.bars.every((b) => b.isEmpty) && voices.length > 1) continue;
      result.add((
        staves: [
          [v],
        ],
        bracket: BracketType.none,
        connect: false,
      ));
    }
    return result;
  }

  void _finishVoice(_Voice v) {
    if (!inBody) return;
    // Close what is still open.
    while (v.tuplets.isNotEmpty) {
      _closeTuplet(v);
    }
    if (v.bar.hasItems || v.bars.isEmpty) {
      _pushBar(v);
    }
    if (v.openVolta != null && v.bars.isNotEmpty) {
      v.bars.last.voltaStop ??= v.openVolta;
      v.openVolta = null;
    }
    if (v.openSlurs.isNotEmpty) {
      warnOnce('slur-open', 'a slur is never closed; it was dropped.');
      for (final s in v.openSlurs) {
        s.event.slurs.removeWhere(
          (e) => e.number == s.number && e.type == SlurType.start,
        );
      }
      v.openSlurs.clear();
    }
  }

  void _pushBar(_Voice v) {
    final b = v.bar;
    while (v.tuplets.isNotEmpty) {
      warnOnce('tuplet-bar', 'a tuplet crosses a bar line; it was closed.');
      _closeTuplet(v);
    }
    v.bars.add(b);
    if (v.bars.length > 1 << 20) {
      throw ImportLimitException(
        'maxInputLength',
        v.bars.length,
        1 << 20,
        'ABC bar count',
      );
    }
    v.bar = _Bar(barSerial++);
    v.overlay = 0;
    v.barAlters = {};
    if (v.pendingBreak != MeasureBreak.none) {
      v.bar.breakBefore = v.pendingBreak;
      v.pendingBreak = MeasureBreak.none;
    }
    _settleBarInfo(v);
  }

  void _closeTuplet(_Voice v) {
    final t = v.tuplets.removeLast();
    v.container.add(t);
  }

  // -------------------------------------------------------- staff build

  Staff _buildStaff(List<_Voice> staffVoices) {
    final primary = staffVoices.first;
    final measureCount = staffVoices.fold<int>(
      0,
      (m, v) => v.bars.length > m ? v.bars.length : m,
    );
    // Voice numbers: %%notemus-voice, else the order on the staff.
    final numbers = <int>[];
    for (var i = 0; i < staffVoices.length; i++) {
      var n = voiceNumbers[staffVoices[i].id] ?? i + 1;
      while (numbers.contains(n)) {
        n++;
      }
      numbers.add(n);
    }
    final measures = <Measure>[];
    int? last = 0;
    for (var m = 0; m < measureCount; m++) {
      final lines = <(int, List<MusicalElement>)>[];
      var overlayNumber = numbers.fold<int>(0, (a, b) => a > b ? a : b);
      _Bar? primaryBar;
      MeasureBreak breakBefore = MeasureBreak.none;
      // Every segment of every voice: (number, items, is primary main).
      final segments =
          <({int number, List<_Item> items, bool primary, _Voice voice})>[];
      for (var vi = 0; vi < staffVoices.length; vi++) {
        final v = staffVoices[vi];
        if (m >= v.bars.length) continue;
        final bar = v.bars[m];
        if (vi == 0) primaryBar = bar;
        if (bar.breakBefore.index > breakBefore.index) {
          breakBefore = bar.breakBefore;
        }
        for (var s = 0; s < bar.segments.length; s++) {
          segments.add((
            number: s == 0 ? numbers[vi] : ++overlayNumber,
            items: bar.segments[s],
            primary: vi == 0 && s == 0,
            voice: v,
          ));
        }
      }
      bool presentSegment(
        ({int number, List<_Item> items, bool primary, _Voice voice}) seg,
      ) {
        if (seg.primary) {
          final bar = primaryBar!;
          if (bar.left != null ||
              bar.right != null ||
              bar.voltaStart != null ||
              bar.voltaStop != null) {
            return true;
          }
        }
        for (final item in seg.items) {
          if (item is _Event && item.fromX) continue;
          if (item is _Element && _isStaffElement(item.element)) continue;
          return true;
        }
        return false;
      }

      final present = [
        for (final seg in segments)
          if (presentSegment(seg)) seg.number,
      ]..sort();
      final firstPresent = present.isEmpty ? null : present.first;
      for (final seg in segments) {
        final isPresent = present.contains(seg.number);
        final keepsStaff =
            seg.number == firstPresent || (firstPresent == null && seg.primary);
        if (!isPresent && !keepsStaff) continue;
        final elements = <MusicalElement>[];
        if (seg.primary) {
          final bar = primaryBar!;
          if (bar.left != null) elements.add(Barline(type: bar.left!));
          if (bar.voltaStart != null) {
            elements.add(
              VoltaBracket(
                number: bar.voltaStart!.number,
                label: bar.voltaStart!.label,
                length: 0,
              ),
            );
          }
        }
        if (m == 0 && keepsStaff) elements.addAll(_opening(primary));
        var items = seg.items;
        if (_onlyFiller(items)) {
          items = [
            for (final item in items)
              if (item is! _Event) item,
          ];
        }
        elements.addAll(_materialize(items, seg.number, !keepsStaff));
        if (seg.primary) {
          final bar = primaryBar!;
          if (bar.right != null) elements.add(Barline(type: bar.right!));
          if (bar.voltaStop != null) {
            elements.add(
              VoltaBracket(
                number: bar.voltaStop!.number,
                label: bar.voltaStop!.label,
                length: 0,
              ),
            );
          }
        }
        if (!isPresent && elements.isEmpty) continue;
        lines.add((
          isPresent ? seg.number : (firstPresent ?? seg.number),
          elements,
        ));
      }
      final numbersHere = lines.map((l) => l.$1).toSet();
      Measure measure;
      if (lines.isEmpty ||
          (numbersHere.length == 1 && numbersHere.first == 1)) {
        measure = Measure();
        for (final l in lines) {
          measure.elements.addAll(l.$2);
        }
      } else {
        final multi = MultiVoiceMeasure();
        lines.sort((a, b) => a.$1.compareTo(b.$1));
        final merged = <int, List<MusicalElement>>{};
        for (final l in lines) {
          (merged[l.$1] ??= []).addAll(l.$2);
        }
        var first = true;
        for (final entry in merged.entries) {
          var elements = entry.value;
          if (first) {
            var lead = 0;
            while (lead < elements.length && _isSystem(elements[lead])) {
              lead++;
            }
            multi.elements.addAll(elements.sublist(0, lead));
            elements = elements.sublist(lead);
            first = false;
          }
          multi.addVoice(Voice(number: entry.key, elements: elements));
        }
        measure = multi;
      }
      measure.breakBefore = m == 0 ? MeasureBreak.none : breakBefore;
      // Bar flags and numbers, from the staff's first voice.
      final flags = primaryBar?.flags ?? const <String>{};
      _barlineFlags(measure, flags, staffVoices.length);
      final length = primaryBar == null
          ? 0.0
          : _barLength(primaryBar.segments.first);
      final meter = _meterAt(primary, m);
      final short =
          meter != null &&
          !meter.isFreeTime &&
          length < meter.numerator / meter.denominator - 1e-9;
      if (flags.contains('implicit')) {
        measure.isImplicit = true;
      } else if (flags.contains('irregular')) {
        measure.isIrregular = true;
      } else if (!flags.contains('regular') && m == 0 && short) {
        measure.isImplicit = true;
      }
      int? number;
      if (primaryBar?.setNumber != null) {
        number = primaryBar!.setNumber;
      } else if (flags.contains('unnumbered') || unnumbered) {
        number = null;
      } else {
        number = measure.isImplicit ? last : (last ?? 0) + 1;
      }
      if (number != null) last = number;
      measure.number = number;
      measures.add(measure);
    }
    final first = primary;
    return Staff(
      measures: measures,
      lineCount: first.staffLines ?? 5,
      name: first.name,
      abbreviation: first.shortName,
      transposition: first.transpose == null || first.transpose == 0
          ? null
          : Transposition(
              chromatic: first.transpose!,
              diatonic: _diatonicFor(first.transpose!),
            ),
    );
  }

  /// Bar lines ABC has no symbol for, from `[I:notemus-bar left=... right=...]`.
  void _barlineFlags(Measure measure, Set<String> flags, int voiceCount) {
    BarlineType? typeOf(String prefix) {
      for (final f in flags) {
        if (f.startsWith(prefix)) {
          final name = f.substring(prefix.length);
          for (final t in BarlineType.values) {
            if (t.name == name) return t;
          }
        }
      }
      return null;
    }

    final left = typeOf('left=');
    final right = typeOf('right=');
    if (left == null && right == null) return;
    final List<MusicalElement> list;
    if (measure is MultiVoiceMeasure && measure.voices.isNotEmpty) {
      final first = measure.sortedVoices.first;
      list = first.elements;
      if (left != null) {
        measure.elements.insert(0, Barline(type: left));
      }
    } else {
      list = measure.elements;
      if (left != null) list.insert(0, Barline(type: left));
    }
    if (right != null) {
      // In place of the plain bar line the separator stood for.
      list.add(Barline(type: right));
    }
  }

  static int _diatonicFor(int semitones) {
    const steps = [0, 1, 1, 2, 2, 3, 3, 4, 5, 5, 6, 6];
    final octave = (semitones / 12).floor();
    final within = semitones - octave * 12;
    return octave * 7 + steps[within];
  }

  TimeSignature? _meterAt(_Voice v, int m) {
    var meter = v.meter;
    for (var i = 0; i <= m && i < v.bars.length; i++) {
      for (final item in v.bars[i].segments.first) {
        if (item is _Element && item.element is TimeSignature) {
          if (i < m) meter = item.element as TimeSignature;
        }
      }
    }
    return meter;
  }

  double _barLength(List<_Item> items) {
    var total = 0.0;
    for (final item in items) {
      if (item is _Event && !item.grace) {
        for (final d in abcSplitLength(item.length)) {
          total += d.realValue;
        }
      } else if (item is _Tuplet) {
        total += _barLength(item.items) * item.q / item.p;
      }
    }
    return total;
  }

  List<MusicalElement> _opening(_Voice v) {
    return [
      if (v.clef?.type != null) Clef(clefType: v.clef!.type!),
      if (v.key != null && !v.keyIsNone)
        KeySignature(v.key!.count, mode: v.key!.mode),
      if (v.meter != null) v.meter!,
      ...v.openingExtras,
    ];
  }

  static bool _isStaffElement(MusicalElement e) =>
      e is Clef || e is KeySignature || e is TimeSignature;

  bool _isSystem(MusicalElement e) =>
      e is Clef || e is KeySignature || e is TimeSignature || e is TempoMark;

  /// Whether every event of [items] is an `x` rest: a bar the voice only
  /// sits out, written to keep the voices aligned.
  bool _onlyFiller(List<_Item> items) {
    var any = false;
    for (final item in items) {
      if (item is _Tuplet) return false;
      if (item is _Event) {
        if (!item.fromX) return false;
        any = true;
      }
    }
    return any;
  }

  // -------------------------------------------------------- materialize

  List<MusicalElement> _materialize(
    List<_Item> items,
    int voiceNumber,
    bool secondary, {
    bool top = true,
  }) {
    if (top) _computeBeams(items);
    final out = <MusicalElement>[];
    for (final item in items) {
      switch (item) {
        case _Element(:final element):
          if (secondary &&
              (element is Clef ||
                  element is KeySignature ||
                  element is TimeSignature)) {
            continue;
          }
          out.add(element);
        case _Tuplet():
          final inner = _materialize(
            item.items,
            voiceNumber,
            secondary,
            top: false,
          );
          if (inner.isEmpty) continue;
          out.add(
            Tuplet(actualNotes: item.p, normalNotes: item.q, elements: inner),
          );
        case _Event():
          out.addAll(_eventElements(item, voiceNumber));
        case _Spacer():
          break;
      }
    }
    return out;
  }

  void _computeBeams(List<_Item> items) {
    final flat = <_Event>[];
    void walk(List<_Item> list) {
      for (final item in list) {
        if (item is _Event) {
          flat.add(item);
        } else if (item is _Tuplet) {
          walk(item.items);
        }
      }
    }

    walk(items);
    bool beamable(_Event e) {
      if (!e.pitched) return false;
      final parts = abcSplitLength(e.length);
      return parts.isNotEmpty &&
          parts.first.type.value <= DurationType.eighth.value;
    }

    void assign(List<_Event> group) {
      if (group.length < 2) return;
      for (var i = 0; i < group.length; i++) {
        group[i].beamGroup = i == 0
            ? BeamType.start
            : (i == group.length - 1 ? BeamType.end : BeamType.inner);
      }
    }

    // Main notes: graces are transparent, and so is a rest written with no
    // space around it ("AzB" beams A and B over the rest).
    var group = <_Event>[];
    for (final e in flat.where((e) => !e.grace)) {
      if (e.spaceBefore) {
        assign(group);
        group = [];
      }
      if (beamable(e)) {
        group.add(e);
      } else if (e.pitched || group.isEmpty) {
        assign(group);
        group = [];
      }
    }
    assign(group);
    // Grace notes, per group.
    group = [];
    var currentGroup = -1;
    for (final e in flat.where((e) => e.grace)) {
      if (e.graceGroup != currentGroup || !beamable(e) || e.spaceBefore) {
        assign(group);
        group = [];
        currentGroup = e.graceGroup;
      }
      if (beamable(e)) group.add(e);
    }
    assign(group);
  }

  List<MusicalElement> _eventElements(_Event e, int voiceNumber) {
    List<MusicDuration> parts;
    if (e.grace) {
      final single = abcDurationFor(e.length);
      if (single != null) {
        parts = [single];
      } else {
        final split = abcSplitLength(e.length);
        parts = [
          split.isEmpty
              ? const MusicDuration(DurationType.eighth)
              : split.first,
        ];
      }
    } else {
      parts = abcSplitLength(e.length);
    }
    if (parts.isEmpty) {
      warnOnce('short', 'a note shorter than 1/2048 was dropped.');
      return const [];
    }
    final out = <MusicalElement>[];
    final ornaments = [
      for (final o in e.ornaments) Ornament(type: o),
      if (e.acciaccatura) Ornament(type: OrnamentType.acciaccatura),
    ];
    final syllables = e.lyrics.isEmpty ? null : e.lyrics.values.toList();
    for (var k = 0; k < parts.length; k++) {
      final firstPart = k == 0;
      final lastPart = k == parts.length - 1;
      final duration = parts[k];
      final slurs = [
        for (final s in e.slurs)
          if ((s.type == SlurType.start && firstPart) ||
              (s.type == SlurType.end && lastPart))
            s,
      ];
      SlurType? slurField;
      if (slurs.any((s) => s.type == SlurType.start)) {
        slurField = SlurType.start;
      } else if (slurs.isNotEmpty) {
        slurField = SlurType.end;
      }
      switch (e.kind) {
        case _Kind.rest:
          out.add(
            Rest(
              duration: duration,
              ornaments: firstPart
                  ? [
                      for (final o in ornaments)
                        if (o.type == OrnamentType.fermata ||
                            o.type == OrnamentType.fermataBelow)
                          o,
                    ]
                  : const [],
            ),
          );
        case _Kind.space:
          out.add(Space(duration: duration));
        case _Kind.note:
          final t = e.tones.first;
          out.add(
            Note(
              pitch: _pitch(t),
              duration: duration,
              beam: firstPart ? e.beamGroup : null,
              articulations: firstPart ? List.of(e.articulations) : const [],
              tie: _tie(t, k, parts.length),
              slur: slurField,
              slurs: slurs,
              ornaments: firstPart ? ornaments : const [],
              voice: voiceNumber,
              tremoloStrokes: firstPart ? e.tremolo : 0,
              isGraceNote: e.grace,
              syllables: firstPart ? syllables : null,
              crossStaffMove: e.crossStaff,
            ),
          );
        case _Kind.chord:
          final notes = <Note>[];
          for (var i = 0; i < e.tones.length; i++) {
            final t = e.tones[i];
            notes.add(
              Note(
                pitch: _pitch(t),
                duration: duration,
                tie: _tie(t, k, parts.length),
                slur: i == 0 ? slurField : null,
                slurs: i == 0 ? slurs : const [],
                voice: voiceNumber,
                isGraceNote: e.grace,
                syllables: i == 0 && firstPart ? syllables : null,
                crossStaffMove: e.crossStaff,
              ),
            );
          }
          out.add(
            Chord(
              notes: notes,
              duration: duration,
              articulations: firstPart ? List.of(e.articulations) : const [],
              tie: notes.first.tie,
              slur: slurField,
              beam: firstPart ? e.beamGroup : null,
              ornaments: firstPart ? ornaments : const [],
              voice: voiceNumber,
            ),
          );
      }
    }
    out.addAll(e.after);
    return out;
  }

  TieType? _tie(_Tone t, int part, int parts) {
    final start = t.tieStart || part < parts - 1;
    final end = t.tieEnd || part > 0;
    if (start) return TieType.start;
    if (end) return TieType.end;
    return null;
  }

  Pitch _pitch(_Tone t) => Pitch(
    step: t.step,
    octave: t.octave,
    alter: t.alter,
    accidentalType: t.accidental,
  );
}

// ------------------------------------------------------------- scanner

/// Reads one music line of one voice.
class _Scanner {
  _Scanner(this.r, this.v, this.s);

  static final RegExp _plusPattern = RegExp(r'\+([A-Za-z0-9.()<>/^]{1,24})\+');
  static final RegExp _inlineFieldPattern = RegExp(r'\[([A-Za-z]):([^\]]*)\]');
  static final RegExp _colonsPattern = RegExp(r':+');
  static final RegExp _voltaPattern = RegExp(r'[0-9][0-9,\-]*');
  static final RegExp _barPattern = RegExp(
    r'(:*)(\[\|\]|\.\||\[\||\|\]|\|\||\|)(:*)',
  );

  static bool _isDigit(String ch) =>
      ch.length == 1 && ch.codeUnitAt(0) >= 0x30 && ch.codeUnitAt(0) <= 0x39;

  final _AbcTuneReader r;
  _Voice v;
  final String s;
  int i = 0;

  bool get atEnd => i >= s.length;
  String get c => s[i];
  String peek([int k = 1]) => i + k < s.length ? s[i + k] : '';

  /// Returns whether the line ends with a `\` continuation.
  bool run() {
    while (!atEnd) {
      final ch = c;
      switch (ch) {
        case ' ' || '\t':
          v.spaceSeen = true;
          i++;
        case '%':
          return false;
        case '\\':
          final rest = s.substring(i + 1);
          final comment = rest.indexOf('%');
          final tail = comment < 0 ? rest : rest.substring(0, comment);
          if (tail.trim().isEmpty) return true;
          i++;
        case '`':
          i++;
        case '"':
          _string();
        case '!':
          _bangDecoration();
        case '+':
          _plusDecoration();
        case '[':
          _bracket();
        case '|':
          _barline();
        case ':':
          if (peek() == '|' || peek() == ':') {
            _barline();
          } else {
            r.warnOnce('colon', 'a stray ":" in the music was ignored.');
            i++;
          }
        case '.':
          if (peek() == '|') {
            _barline();
          } else if (peek() == '(') {
            i++; // dotted slur
          } else if (peek() == '-') {
            i++; // dotted tie
          } else {
            _symbol('.');
            i++;
          }
        case '(':
          if (_isDigit(peek())) {
            _tuplet();
          } else {
            v.pendingSlurs++;
            i++;
          }
        case ')':
          _closeSlur();
          i++;
        case '{':
          _grace();
        case '}':
          i++;
        case '-':
          _tie();
          i++;
        case '>' || '<':
          _broken();
        case '&':
          _overlay();
          i++;
        case r'$':
          if (r.dollarBreaks) _scoreBreak();
          i++;
        case 'y':
          i++;
          _number();
          _spacer();
        case 'z' || 'x':
          _rest(ch == 'x');
        case 'Z' || 'X':
          _multiRest(ch == 'X');
        default:
          if (_isNoteStart(ch)) {
            _note();
          } else if (r.symbols.containsKey(ch)) {
            _symbol(ch);
            i++;
          } else {
            r.warnOnce('char-$ch', 'unexpected "$ch" in the music; ignored.');
            i++;
          }
      }
    }
    return false;
  }

  bool _isNoteStart(String ch) =>
      'ABCDEFGabcdefg'.contains(ch) || ch == '^' || ch == '_' || ch == '=';

  // ------------------------------------------------------------ helpers

  int? _number() {
    final start = i;
    while (!atEnd && c.codeUnitAt(0) >= 0x30 && c.codeUnitAt(0) <= 0x39) {
      i++;
    }
    if (i == start) return null;
    final text = s.substring(start, i);
    if (text.length > 6) return 999999;
    return int.parse(text);
  }

  /// A length suffix: `2`, `/`, `//`, `3/2`, `/4`. Returns the multiplier of
  /// the unit note length.
  AbcFraction _length() {
    var n = _number() ?? 1;
    var d = 1;
    while (!atEnd && c == '/') {
      i++;
      final k = _number();
      d *= k ?? 2;
      if (d > 4096) d = 4096;
    }
    if (n > 4096) n = 4096;
    if (n < 1) {
      r.warnOnce('len0', 'a zero length was read as the unit length.');
      n = 1;
    }
    return AbcFraction(n, d);
  }

  AbcFraction _clampLength(AbcFraction length) {
    final max = AbcFraction(16);
    if (length > max) {
      r.warnOnce('long', 'a note longer than 16 whole notes was shortened.');
      return max;
    }
    return length;
  }

  void _ensureStarted() {
    if (!v.started) v.started = true;
  }

  // ------------------------------------------------------- annotations

  void _string() {
    i++;
    final start = i;
    while (!atEnd && c != '"') {
      if (c == '\\') i++;
      i++;
    }
    final raw = s.substring(start, i > s.length ? s.length : i);
    if (!atEnd) i++;
    final text = abcUnescapeText(raw);
    if (text.isEmpty) return;
    final prefix = text[0];
    final body = text.substring(1);
    MusicalElement element;
    switch (prefix) {
      case '^' || '<' || '>':
        element = _annotation(body, TextPlacement.above);
      case '_':
        element = _annotation(body, TextPlacement.below);
      case '@':
        final m = RegExp(r'^-?[\d.]+,-?[\d.]+\s?').firstMatch(body);
        element = _annotation(
          m == null ? body : body.substring(m.end),
          TextPlacement.inside,
        );
      default:
        // A quoted string without a placement prefix is a chord symbol
        // (ABC 2.1, 4.18). Several before one note each become their own
        // symbol over that note; text that is not a chord ("Intro") is kept
        // as a literal symbol.
        element = ChordSymbol.parse(text);
    }
    v.container.add(_Element(element));
  }

  MusicalElement _annotation(String text, TextPlacement placement) {
    final repeat = _repeatFromWords(text);
    if (repeat != null && placement == TextPlacement.above) {
      return RepeatMark(type: repeat, label: text);
    }
    return MusicText(
      text: text,
      type: TextType.expression,
      placement: placement,
    );
  }

  /// Text that names a jump (`Fine`, `D.S. al Coda`, `To Coda`), read the
  /// same way the MusicXML importer reads `<words>`.
  static RepeatType? _repeatFromWords(String text) {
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
      if (value.name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '') ==
          normalized) {
        return value;
      }
    }
    return null;
  }

  // -------------------------------------------------------- decorations

  void _bangDecoration() {
    final end = s.indexOf('!', i + 1);
    if (end < 0) {
      r.warnOnce('bang', 'a "!" without its closing "!" was ignored.');
      i++;
      return;
    }
    final name = s.substring(i + 1, end);
    i = end + 1;
    _decoration(name);
  }

  void _plusDecoration() {
    final m = _plusPattern.matchAsPrefix(s, i);
    if (m == null) {
      r.warnOnce('plus', 'a stray "+" was ignored.');
      i++;
      return;
    }
    i = m.end;
    _decoration(m.group(1)!);
  }

  void _symbol(String ch) {
    final name = r.symbols[ch];
    if (name == null || name.isEmpty || name == 'nil' || name == 'none') {
      return;
    }
    _decoration(name);
  }

  void _decoration(String name) {
    final d = abcDecoration(name);
    if (d == null) {
      r.warnOnce('deco-$name', 'decoration !$name! is not known; ignored.');
      return;
    }
    switch (d) {
      case AbcElementDecoration(:final build):
        v.container.add(_Element(build()));
      case AbcIgnoredDecoration():
        break;
      default:
        v.pendingDecorations.add(d);
    }
  }

  void _applyDecorations(_Event e) {
    for (final d in v.pendingDecorations) {
      switch (d) {
        case AbcArticulationDecoration(:final type):
          if (!e.articulations.contains(type)) e.articulations.add(type);
        case AbcOrnamentDecoration(:final type):
          if (!e.ornaments.contains(type)) e.ornaments.add(type);
        case AbcTremoloDecoration(:final strokes):
          e.tremolo = strokes;
        case AbcCrossStaffDecoration(:final move):
          e.crossStaff = move;
        case AbcAfterDecoration(:final build):
          e.after.add(build());
        default:
          break;
      }
    }
    v.pendingDecorations.clear();
  }

  // ----------------------------------------------------------- brackets

  void _bracket() {
    final next = peek();
    if (next == '|') {
      _barline();
      return;
    }
    if (_isDigit(next) || next == '"') {
      i++;
      _volta();
      return;
    }
    final field = _inlineFieldPattern.matchAsPrefix(s, i);
    if (field != null) {
      i = field.end;
      _inlineField(field.group(1)!, field.group(2)!);
      return;
    }
    _chord();
  }

  void _inlineField(String name, String value) {
    switch (name) {
      case 'K':
        r._setKey(v, value);
      case 'M':
        r._setMeter(v, value);
      case 'L':
        final unit = r._parseUnit(value.trim());
        if (unit != null) v.unit = unit;
      case 'Q':
        r._setTempo(v, value);
      case 'P':
        if (value.trim().isNotEmpty) {
          v.container.add(
            _Element(
              MusicText(
                text: abcUnescapeText(value.trim()),
                type: TextType.rehearsal,
              ),
            ),
          );
        }
      case 'I':
        r._instruction(value);
      case 'U':
        r._userSymbol(value);
      case 'V':
        r.warnOnce('inline-V', 'an inline [V:] switches voice mid-line.');
        r._switchVoice(value);
        v = r.voice!;
      default:
        break; // [N:], [R:], [r:], [T:]
    }
  }

  // ----------------------------------------------------------- barlines

  void _barline() {
    final m = _barPattern.matchAsPrefix(s, i);
    String token;
    if (m == null) {
      // "::" and ":|" handled by the general form below.
      final simple = _colonsPattern.matchAsPrefix(s, i)!;
      token = simple.group(0)!;
      i = simple.end;
    } else {
      token = m.group(0)!;
      i = m.end;
    }
    BarlineType? right;
    BarlineType? left;
    final leading = token.startsWith(':');
    final trailing = token.endsWith(':');
    final core = token.replaceAll(':', '');
    if (leading && trailing) {
      if (core.isEmpty) {
        right = BarlineType.repeatBoth;
      } else {
        right = BarlineType.repeatBackward;
        left = BarlineType.repeatForward;
      }
    } else if (leading) {
      right = BarlineType.repeatBackward;
    } else if (trailing) {
      left = BarlineType.repeatForward;
      right = switch (core) {
        '||' => BarlineType.double,
        '[|' => BarlineType.heavyLight,
        _ => null,
      };
    } else {
      right = switch (core) {
        '||' => BarlineType.double,
        '|]' => BarlineType.final_,
        '[|' => BarlineType.heavyLight,
        '.|' => BarlineType.dashed,
        '[|]' => BarlineType.none,
        _ => null,
      };
    }
    _closeBar(right, left);
    // A volta right after the bar: |1, :|2, |[1 (handled by '[').
    if (!atEnd && _isDigit(c)) {
      _volta();
    }
  }

  void _closeBar(BarlineType? right, BarlineType? left) {
    _flushDanglingDecorations();
    if (v.bar.isEmpty) {
      // Two bar lines with nothing between: the second one only opens.
      if (left != null) v.bar.left = left;
      if (right != null && v.bars.isNotEmpty && v.bars.last.right == null) {
        v.bars.last.right = right;
        _maybeCloseVolta(v.bars.last, right);
      }
      return;
    }
    v.bar.right = right;
    _maybeCloseVolta(v.bar, right);
    r._pushBar(v);
    v.bar.left = left;
  }

  void _maybeCloseVolta(_Bar bar, BarlineType? right) {
    if (v.openVolta == null) return;
    if (right == BarlineType.repeatBackward ||
        right == BarlineType.repeatBoth ||
        right == BarlineType.double ||
        right == BarlineType.final_) {
      bar.voltaStop = v.openVolta;
      v.openVolta = null;
    }
  }

  void _volta() {
    String spec;
    if (!atEnd && c == '"') {
      i++;
      final start = i;
      while (!atEnd && c != '"') {
        i++;
      }
      spec = abcUnescapeText(s.substring(start, i));
      if (!atEnd) i++;
      final n = RegExp(r'\d+').firstMatch(spec);
      final number = n == null
          ? 1
          : int.parse(n.group(0)!.length > 6 ? '1' : n.group(0)!);
      _startVolta(number, spec);
      return;
    }
    final m = _voltaPattern.matchAsPrefix(s, i)!;
    spec = m.group(0)!;
    i = m.end;
    final first = RegExp(r'\d+').firstMatch(spec)!.group(0)!;
    final number = first.length > 6 ? 1 : int.parse(first);
    _startVolta(number, spec == first ? null : spec);
  }

  void _startVolta(int number, String? label) {
    if (!v.bar.isEmpty) {
      r.warnOnce(
        'volta-mid',
        'an ending starts inside a bar; read at the bar.',
      );
    }
    if (v.openVolta != null && v.bars.isNotEmpty) {
      v.bars.last.voltaStop ??= v.openVolta;
    }
    v.openVolta = (number: number, label: label);
    v.bar.voltaStart = v.openVolta;
  }

  void _scoreBreak() {
    if (v.bar.isEmpty && v.bars.isNotEmpty) {
      v.bar.breakBefore = MeasureBreak.system;
    } else {
      v.pendingBreak = MeasureBreak.system;
    }
  }

  void _overlay() {
    _flushDanglingDecorations();
    while (v.tuplets.isNotEmpty) {
      r._closeTuplet(v);
    }
    if (v.bar.segments.length >= 16) {
      r.warnOnce('overlay', 'more than 16 overlays in a bar; ignored.');
      return;
    }
    v.bar.segments.add([]);
    v.overlay = v.bar.segments.length - 1;
    v.barAlters = {};
    v.last = null;
    v.lastSlurTarget = null;
    v.spaceSeen = true;
  }

  void _flushDanglingDecorations() {
    // Decorations left without a note: a breath mark still has a place.
    for (final d in v.pendingDecorations) {
      if (d is AbcAfterDecoration) v.container.add(_Element(d.build()));
    }
    v.pendingDecorations.clear();
    if (v.pendingSlurs > 0) {
      r.warnOnce('slur-bar', 'a "(" before a bar line was ignored.');
      v.pendingSlurs = 0;
    }
  }

  // ------------------------------------------------------------- events

  void _spacer() {
    _ensureStarted();
    for (final d in v.pendingDecorations) {
      if (d is AbcAfterDecoration) v.container.add(_Element(d.build()));
    }
    v.pendingDecorations.clear();
    v.bar.spacer = true;
    v.container.add(_Spacer());
  }

  void _tuplet() {
    i++; // (
    final p = _number() ?? 3;
    int? q;
    int? rr;
    if (!atEnd && c == ':') {
      i++;
      q = _number();
      if (!atEnd && c == ':') {
        i++;
        rr = _number();
      }
    }
    if (p < 2 || p > 64) {
      r.warnOnce('tuplet-p', 'tuplet ($p is outside 2..64; ignored.');
      return;
    }
    final meter = v.meterState;
    final compound =
        meter != null &&
        !meter.isFreeTime &&
        meter.numerator % 3 == 0 &&
        meter.numerator > 3;
    q ??= switch (p) {
      2 => 3,
      3 => 2,
      4 => 3,
      6 => 2,
      8 => 3,
      _ => compound ? 3 : 2,
    };
    if (q < 1 || q > 64) {
      r.warnOnce('tuplet-q', 'tuplet q outside 1..64; read as 2.');
      q = 2;
    }
    rr ??= p;
    if (rr < 1 || rr > 256) rr = p;
    if (v.tuplets.length >= 4) {
      r.warnOnce('tuplet-depth', 'tuplets nested deeper than 4; ignored.');
      return;
    }
    v.tuplets.add(_Tuplet(p, q, rr));
  }

  void _countTupletEvent() {
    if (v.tuplets.isEmpty) return;
    for (final t in v.tuplets) {
      t.remaining--;
    }
    while (v.tuplets.isNotEmpty && v.tuplets.last.remaining <= 0) {
      r._closeTuplet(v);
    }
    // An outer tuplet whose count ran out inside an inner one.
    while (v.tuplets.isNotEmpty && v.tuplets.first.remaining <= 0) {
      r._closeTuplet(v);
    }
  }

  /// Appends a note, chord, rest or invisible rest.
  void _append(_Event e) {
    _ensureStarted();
    if (++r.eventCount > 4 * r.inputLength + 1024) {
      throw ImportLimitException(
        'maxInputLength',
        r.eventCount,
        4 * r.inputLength,
        'ABC event count',
      );
    }
    e.spaceBefore = v.spaceSeen;
    v.spaceSeen = false;
    e.measureSerial = v.bar.serial;
    _applyDecorations(e);
    if (v.nextFactor != null) {
      e.length = e.length * v.nextFactor!;
      v.nextFactor = null;
    }
    e.length = _clampLength(e.length);
    _openSlurs(e);
    v.container.add(e);
    if (e.pitched) {
      v.lyricEvents.add(e);
      v.lastSlurTarget = e;
    }
    v.last = e;
    _countTupletEvent();
  }

  /// Slurs opened by "(" before this event.
  void _openSlurs(_Event e) {
    if (v.pendingSlurs > 0) {
      if (e.pitched) {
        for (var k = 0; k < v.pendingSlurs && k < 16; k++) {
          final number = _freeSlurNumber();
          e.slurs.add(SlurEvent(number: number, type: SlurType.start));
          v.openSlurs.add(_OpenSlur(number, e));
        }
      }
      v.pendingSlurs = 0;
    }
  }

  int _freeSlurNumber() {
    var n = 1;
    while (v.openSlurs.any((s) => s.number == n)) {
      n++;
    }
    return n;
  }

  void _closeSlur() {
    final e = v.lastSlurTarget;
    if (e == null || v.openSlurs.isEmpty) {
      r.warnOnce('slur-close', 'a ")" without an open slur was ignored.');
      return;
    }
    var index = v.openSlurs.length - 1;
    if (v.openSlurs[index].event == e && v.openSlurs.length > 1) {
      // "(a b (c) d)": c ends the outer slur and starts the next one.
      index = v.openSlurs.length - 2;
      final closed = v.openSlurs.removeAt(index);
      e.slurs.insert(0, SlurEvent(number: closed.number, type: SlurType.end));
      // The slur that starts here can now take the freed number.
      final starting = v.openSlurs.last;
      final free = _freeSlurNumber();
      if (free < starting.number) {
        final at = e.slurs.indexWhere(
          (x) => x.type == SlurType.start && x.number == starting.number,
        );
        if (at >= 0) {
          e.slurs[at] = SlurEvent(number: free, type: SlurType.start);
        }
        starting.number = free;
      }
      return;
    }
    final closed = v.openSlurs.removeAt(index);
    if (closed.event == e) {
      // "(a)": a slur on one note means nothing.
      e.slurs.removeWhere(
        (x) => x.type == SlurType.start && x.number == closed.number,
      );
      return;
    }
    e.slurs.add(SlurEvent(number: closed.number, type: SlurType.end));
  }

  void _tie() {
    final e = v.last;
    if (e == null || !e.pitched) {
      r.warnOnce('tie', 'a "-" that follows no note was ignored.');
      return;
    }
    for (final t in e.tones) {
      t.tieStart = true;
    }
  }

  void _broken() {
    final ch = c;
    var count = 0;
    while (!atEnd && c == ch && count < 3) {
      count++;
      i++;
    }
    final e = v.last;
    if (e == null) {
      r.warnOnce('broken', 'a broken rhythm with no note before it.');
      return;
    }
    final pow = 1 << count;
    final longer = AbcFraction(2 * pow - 1, pow);
    final shorter = AbcFraction(1, pow);
    if (ch == '>') {
      e.length = e.length * longer;
      v.nextFactor = shorter;
    } else {
      e.length = e.length * shorter;
      v.nextFactor = longer;
    }
  }

  // --------------------------------------------------------------- notes

  /// Reads accidental, letter and octave marks; null when no note is here.
  ({String step, int octave, double? alter, AccidentalType? acc})?
  _pitchToken() {
    double? alter;
    AccidentalType? acc;
    if (!atEnd && (c == '^' || c == '_' || c == '=')) {
      final sign = c;
      i++;
      if (sign == '=') {
        alter = 0;
        acc = AccidentalType.natural;
      } else {
        var amount = 1.0;
        var type = sign == '^' ? AccidentalType.sharp : AccidentalType.flat;
        if (!atEnd && c == sign) {
          i++;
          amount = 2;
          type = sign == '^'
              ? AccidentalType.doubleSharp
              : AccidentalType.doubleFlat;
        } else if (!atEnd && (_isDigit(c) || c == '/')) {
          // Microtones: ^/ ^3/2 _/ ...
          final n = _number() ?? 1;
          var d = 1;
          if (!atEnd && c == '/') {
            i++;
            d = _number() ?? 2;
          }
          amount = d == 0 ? 1 : (n / d).clamp(0.0, 3.0);
          AccidentalType? micro;
          if (amount == 0.5) {
            micro = sign == '^'
                ? AccidentalType.quarterToneSharp
                : AccidentalType.quarterToneFlat;
          } else if (amount == 1.5) {
            micro = sign == '^'
                ? AccidentalType.threeQuarterToneSharp
                : AccidentalType.threeQuarterToneFlat;
          } else if (amount == 1) {
            micro = type;
          } else if (amount == 2) {
            micro = sign == '^'
                ? AccidentalType.doubleSharp
                : AccidentalType.doubleFlat;
          }
          type = micro ?? type;
          if (micro == null) acc = null;
        }
        alter = sign == '^' ? amount : -amount;
        acc ??= type;
      }
    }
    if (atEnd || !'ABCDEFGabcdefg'.contains(c)) {
      if (alter != null) {
        r.warnOnce('acc', 'an accidental without a note was ignored.');
      }
      return null;
    }
    final letter = c;
    i++;
    var octave = letter == letter.toUpperCase() ? 4 : 5;
    while (!atEnd && (c == ',' || c == "'")) {
      octave += c == ',' ? -1 : 1;
      i++;
    }
    return (step: letter.toUpperCase(), octave: octave, alter: alter, acc: acc);
  }

  _Tone _tone(
    ({String step, int octave, double? alter, AccidentalType? acc}) p,
  ) {
    // octave= and middle= shift what is written.
    var index =
        (p.octave + v.octaveShift) * 7 +
        Pitch.validSteps.indexOf(p.step) +
        v.middleShift;
    var octave = (index / 7).floor();
    final stepIndex = index - octave * 7;
    if (octave < -1 || octave > 9) {
      r.warnOnce('octave', 'a note outside octaves -1..9 was clamped.');
      octave = octave.clamp(-1, 9);
    }
    final step = Pitch.validSteps[stepIndex];
    final key = '$step$octave';
    double alter;
    if (p.alter != null) {
      alter = p.alter!;
      v.barAlters[key] = alter;
    } else {
      final tiedFrom = _tiedTone(step, octave);
      if (tiedFrom != null) {
        alter = tiedFrom.alter;
      } else {
        alter = v.barAlters[key] ?? v.keyState.alters[step] ?? 0.0;
      }
    }
    return _Tone(step, octave, alter, p.acc);
  }

  _Tone? _tiedTone(String step, int octave) {
    final last = v.last;
    if (last == null || !last.pitched) return null;
    for (final t in last.tones) {
      if (t.tieStart && t.step == step && t.octave == octave) return t;
    }
    return null;
  }

  void _markTieEnds(_Event e) {
    final last = v.last;
    if (last == null || !last.pitched || e.grace) return;
    for (final t in e.tones) {
      for (final p in last.tones) {
        if (p.tieStart && p.step == t.step && p.octave == t.octave) {
          t.tieEnd = true;
        }
      }
    }
  }

  void _note() {
    final p = _pitchToken();
    if (p == null) {
      i++;
      return;
    }
    final tone = _tone(p);
    final length = _length() * v.unit;
    final e = _Event(_Kind.note, length)..tones.add(tone);
    _markTieEnds(e);
    _append(e);
    if (!atEnd && c == '-') {
      tone.tieStart = true;
      i++;
    }
  }

  void _chord() {
    i++; // [
    final e = _Event(_Kind.chord, AbcFraction.one);
    AbcFraction? firstLength;
    while (!atEnd && c != ']') {
      final ch = c;
      if (ch == '!' || ch == '+') {
        if (ch == '!') {
          _bangDecoration();
        } else {
          _plusDecoration();
        }
        continue;
      }
      if (ch == '"') {
        _string();
        continue;
      }
      if (ch == ' ' || ch == '.' || ch == '(' || ch == ')') {
        i++;
        continue;
      }
      final p = _pitchToken();
      if (p == null) {
        i++;
        continue;
      }
      final tone = _tone(p);
      final inner = _length();
      firstLength ??= inner;
      if (!atEnd && c == '-') {
        tone.tieStart = true;
        i++;
      }
      if (e.tones.length < 64) e.tones.add(tone);
    }
    if (!atEnd) i++; // ]
    if (e.tones.isEmpty) {
      r.warnOnce('chord-empty', 'an empty chord [] was ignored.');
      return;
    }
    final outer = _length();
    e.length = (firstLength ?? AbcFraction.one) * outer * v.unit;
    // Tie flags set inside must survive _markTieEnds, which only sets ends.
    final kind = e.tones.length == 1 ? _Kind.note : _Kind.chord;
    final event = kind == _Kind.chord
        ? e
        : (_Event(_Kind.note, e.length)..tones.add(e.tones.first));
    _markTieEnds(event);
    _append(event);
    if (!atEnd && c == '-') {
      for (final t in event.tones) {
        t.tieStart = true;
      }
      i++;
    }
  }

  void _grace() {
    i++; // {
    var acciaccatura = false;
    if (!atEnd && c == '/') {
      acciaccatura = true;
      i++;
    }
    final group = ++r.barSerial;
    var first = true;
    var space = false;
    while (!atEnd && c != '}') {
      final ch = c;
      if (ch == ' ' || ch == '\t') {
        space = true;
        i++;
        continue;
      }
      if (ch == '[') {
        // A chord of grace notes.
        i++;
        final e = _Event(_Kind.chord, AbcFraction.one)..grace = true;
        AbcFraction? firstLength;
        while (!atEnd && c != ']' && c != '}') {
          final p = _pitchToken();
          if (p == null) {
            i++;
            continue;
          }
          final tone = _tone(p);
          firstLength ??= _length();
          if (e.tones.length < 64) e.tones.add(tone);
        }
        if (!atEnd && c == ']') i++;
        final outer = _length();
        if (e.tones.isEmpty) continue;
        e.length = (firstLength ?? AbcFraction.one) * outer * v.unit;
        _appendGrace(e, group, acciaccatura && first, space);
        first = false;
        space = false;
        continue;
      }
      if (ch == '!') {
        _bangDecoration();
        continue;
      }
      if (ch == '(') {
        v.pendingSlurs++;
        i++;
        continue;
      }
      if (ch == ')') {
        _closeSlur();
        i++;
        continue;
      }
      final p = _pitchToken();
      if (p == null) {
        i++;
        continue;
      }
      final tone = _tone(p);
      final length = _length() * v.unit;
      final e = _Event(_Kind.note, length)
        ..grace = true
        ..tones.add(tone);
      if (!atEnd && c == '-') {
        tone.tieStart = true;
        i++;
      }
      _appendGrace(e, group, acciaccatura && first, space);
      first = false;
      space = false;
    }
    if (!atEnd) i++; // }
  }

  void _appendGrace(_Event e, int group, bool acciaccatura, bool space) {
    _ensureStarted();
    if (++r.eventCount > 4 * r.inputLength + 1024) {
      throw ImportLimitException(
        'maxInputLength',
        r.eventCount,
        4 * r.inputLength,
        'ABC event count',
      );
    }
    e.graceGroup = group;
    e.acciaccatura = acciaccatura;
    e.spaceBefore = space;
    e.length = _clampLength(e.length);
    e.measureSerial = v.bar.serial;
    // Decorations written inside the braces belong to the grace note.
    final keep = <AbcDecoration>[];
    for (final d in v.pendingDecorations) {
      if (d is AbcArticulationDecoration) {
        e.articulations.add(d.type);
      } else if (d is AbcOrnamentDecoration) {
        e.ornaments.add(d.type);
      } else {
        keep.add(d);
      }
    }
    v.pendingDecorations
      ..clear()
      ..addAll(keep);
    _openSlurs(e);
    v.container.add(e);
    v.lastSlurTarget = e;
  }

  void _rest(bool invisible) {
    i++;
    final length = _length() * v.unit;
    final e = _Event(invisible ? _Kind.space : _Kind.rest, length);
    e.fromX = invisible;
    _append(e);
  }

  void _multiRest(bool invisible) {
    i++;
    var count = _number() ?? 1;
    if (count < 1) count = 1;
    final budget = r.inputLength + 256 - r.expandedBars;
    if (count > budget) {
      r.warnOnce('Z', 'multi-bar rests longer than the input allows; cut.');
      count = budget < 1 ? 1 : budget;
    }
    r.expandedBars += count;
    final meter = v.meterState;
    final barLength = meter == null || meter.isFreeTime
        ? AbcFraction(1)
        : AbcFraction(meter.numerator, meter.denominator);
    final restLength = abcDurationFor(barLength) == null
        ? AbcFraction(1)
        : barLength;
    for (var k = 0; k < count; k++) {
      final e = _Event(invisible ? _Kind.space : _Kind.rest, restLength);
      e.fromX = invisible;
      _append(e);
      if (k < count - 1) _closeBar(null, null);
    }
  }
}
