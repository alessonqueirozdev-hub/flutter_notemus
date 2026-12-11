// lib/src/parsers/musescore_import_support.dart
//
// The MuseScore (`.mscx`) importer. A part of parser_support.dart, so that it
// shares the MusicXML importer's readers for the things both formats spell the
// same way (repeat words, duration fitting, tuplet ratio and meter bounds).
//
// Written from the file format as MuseScore saves it (the XML names every
// element and property), observed on real MuseScore 2.x, 3.x and 4.x files.
// No MuseScore source code was read, translated or ported.

part of 'parser_support.dart';

/// Reads a MuseScore `.mscx` document (MuseScore 2, 3 or 4) into a [Score].
///
/// Throws a [FormatException] for a document that is not a MuseScore file or
/// comes from MuseScore 1.x, and an [ImportLimitException] beyond [limits].
Score parseMuseScoreScore(
  String source, {
  List<String>? warnings,
  ImportLimits limits = ImportLimits.defaults,
}) => guardImport('MuseScore', () {
  final document = parseXmlForImport(source, 'MuseScore', limits);
  return _MsReader(warnings, limits).read(document.rootElement);
});

/// The `version` of a `<museScore>` root as (major, minor), or null when it
/// is missing or unreadable.
({int major, int minor})? museScoreDocumentVersion(XmlElement root) {
  final raw = root.getAttribute('version')?.trim();
  if (raw == null || raw.isEmpty) return null;
  final parts = raw.split('.');
  final major = int.tryParse(parts.first);
  if (major == null) return null;
  final minor = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
  return (major: major, minor: minor);
}

// --------------------------------------------------------------- content

/// A note of a chord, before slurs are numbered.
class _MsNoteSpec {
  _MsNoteSpec(this.pitch);

  final Pitch pitch;
  bool tieStart = false;
  bool tieEnd = false;
  AccidentalParenthesis parenthesis = AccidentalParenthesis.none;
  int? fret;
  int? string;

  /// MuseScore 2 tie ids this note starts / ends.
  final List<String> legacyTieStarts = [];
  final List<String> legacyTieEnds = [];

  // A note that ends one tie and starts the next reads as a start, which is
  // what the MusicXML importer makes of MuseScore's `stop` + `start`.
  TieType? get tie => tieStart ? TieType.start : (tieEnd ? TieType.end : null);
}

/// One slur boundary on a chord, before numbering.
class _MsSlurMark {
  _MsSlurMark(this.isStart, this.target, this.legacyId);

  final bool isStart;

  /// Where the other end is: (measure, onset) from `<next>`/`<prev>`.
  final ({int measure, MsTime onset})? target;

  /// MuseScore 2 `<Slur id>`.
  final String? legacyId;

  int? number;
}

/// A chord or rest of one voice.
class _MsEvent {
  _MsEvent({
    required this.measure,
    required this.voice,
    required this.onset,
    required this.length,
    required this.duration,
    required this.tuplets,
  });

  final int measure;
  final int voice;
  final MsTime onset;

  /// Sounding length in whole notes; zero for grace notes.
  final MsTime length;
  Duration duration;
  final List<_MsTupletSpec> tuplets;

  bool isRest = false;
  bool isGrace = false;

  /// A gap in the voice (a `<location>` jump over time no chord fills),
  /// imported as invisible [Space] like a MusicXML `<forward>`.
  bool isSpace = false;
  final List<_MsNoteSpec> notes = [];
  final List<ArticulationType> articulations = [];
  final List<Ornament> ornaments = [];
  final List<({int verse, Syllable syllable})> lyrics = [];
  final List<_MsSlurMark> slurs = [];
  String? beamMode;
  int tremolo = 0;
  int staffMove = 0;

  /// Beam position worked out from [beamMode] and the chords around it: the
  /// author's hint the model receives as `Note.beam`.
  BeamType? beamHint;
}

/// A tuplet group, opened by `<Tuplet>` and closed by `<endTuplet/>` (or, in
/// MuseScore 2, named by id from each chord).
class _MsTupletSpec {
  _MsTupletSpec(this.actual, this.normal);

  final int actual;
  final int normal;
  TupletBracket? bracket;
  TupletNumber? number;
}

/// Something that is not a chord or rest, at an onset of one voice.
class _MsAnnotation {
  _MsAnnotation(this.voice, this.onset, this.element, this.sequence);

  int voice;

  /// Moved, with [element], when a chord symbol inside a note is attached
  /// to that note (see `_placeChordSymbols`).
  MsTime onset;
  MusicalElement element;
  final int sequence;
}

/// A spanner start that needs the whole score to be resolved.
class _MsSpannerStart {
  _MsSpannerStart({
    required this.type,
    required this.staff,
    required this.measure,
    required this.voice,
    required this.onset,
    required this.element,
    this.end,
    this.legacyId,
  });

  final String type;
  final int staff;
  final int measure;
  final int voice;
  final MsTime onset;
  final XmlElement element;
  final ({int measure, MsTime onset})? end;
  final String? legacyId;
}

/// One bar of one staff, as read.
class _MsMeasure {
  _MsMeasure(this.index, this.length, this.meter);

  final int index;
  final MsTime length;

  /// The meter in force, as a length.
  final MsTime meter;
  bool irregular = false;
  bool startRepeat = false;
  bool endRepeat = false;
  int numberOffset = 0;
  String? layoutBreak;

  /// Whether the bar ends with a `<BarLine>` of any kind, even a plain one.
  bool hasClosingBarline = false;

  /// Whether a time signature is in force (MuseScore files always have one).
  bool hasMeter = false;
  final List<_MsEvent> events = [];
  final List<_MsAnnotation> annotations = [];
  int _sequence = 0;

  void annotate(int voice, MsTime onset, MusicalElement element) =>
      annotations.add(_MsAnnotation(voice, onset, element, _sequence++));
}

/// The definition of one staff: its part, instrument and staff type.
class _MsStaffDef {
  _MsStaffDef(this.part, this.staffInPart, this.element, this.partElement);

  final int part;
  final int staffInPart;
  final XmlElement? element;
  final XmlElement partElement;

  XmlElement? get instrument =>
      partElement.findElements('Instrument').firstOrNull;

  String? get group => element
      ?.findElements('StaffType')
      .firstOrNull
      ?.getAttribute('group')
      ?.trim();

  bool get isTablature => group == 'tablature';
  bool get isPercussion => group == 'percussion';
}

// ---------------------------------------------------------------- reader

class _MsReader {
  _MsReader(this.warnings, this.limits);

  final List<String>? warnings;
  final ImportLimits limits;

  /// Ticks per quarter note (`<Division>`).
  int division = 480;

  /// MuseScore 2 layout: no `<voice>`, absolute `<tick>` and `<track>`.
  bool legacy = false;

  final List<_MsSpannerStart> _spanners = [];
  final Map<String, ({int measure, MsTime onset})> _legacyEnds = {};
  int _unknownCount = 0;
  final Set<String> _unknown = <String>{};

  void _warn(String message) => warnings?.add('MuseScore: $message');

  void _skip(String what) {
    _unknownCount++;
    if (_unknown.add(what)) {
      _warn('<$what> is not imported.');
    }
  }

  MsTime _ticks(int ticks) => MsTime(ticks, division * 4);

  Score read(XmlElement root) {
    if (root.name.local != 'museScore') {
      throw const FormatException(
        'MuseScore document must have a <museScore> root element.',
      );
    }
    final version = museScoreDocumentVersion(root);
    if (version == null) {
      _warn('the <museScore> root has no readable version; read as 4.x.');
    } else if (version.major < 2) {
      throw FormatException(
        'MuseScore ${root.getAttribute('version')} files (MuseScore 1.x) are '
        'not supported; open and save them in MuseScore 3 or 4 first.',
      );
    } else if (version.major > 4) {
      _warn(
        'version ${root.getAttribute('version')} is newer than 4.x; read '
        'as 4.x.',
      );
    }
    legacy = version != null && version.major == 2;

    final score = root.findElements('Score').firstOrNull;
    if (score == null) {
      throw const FormatException('MuseScore document has no <Score>.');
    }
    final divisionValue = int.tryParse(
      _childText(score, 'Division')?.trim() ?? '',
    );
    if (divisionValue != null) {
      if (divisionValue <= 0 || divisionValue > museScoreMaxFractionTerm) {
        throw FormatException(
          'MuseScore <Division> is $divisionValue; it must be a positive '
          'number of ticks per quarter note.',
        );
      }
      division = divisionValue;
    }

    // Staff definitions, in score order.
    final defs = <_MsStaffDef>[];
    var partIndex = 0;
    for (final part in score.findElements('Part')) {
      final staves = part.findElements('Staff').toList();
      if (staves.isEmpty) {
        defs.add(_MsStaffDef(partIndex, 0, null, part));
      }
      for (var s = 0; s < staves.length; s++) {
        defs.add(_MsStaffDef(partIndex, s, staves[s], part));
      }
      partIndex++;
      if (defs.length > limits.maxStaves) break;
    }
    final contents = score.findElements('Staff').toList();
    final staffCount = contents.length > defs.length
        ? contents.length
        : defs.length;
    if (staffCount > limits.maxStaves) {
      throw ImportLimitException(
        'maxStaves',
        staffCount,
        limits.maxStaves,
        'MuseScore staff count',
      );
    }
    if (contents.isEmpty) {
      throw const FormatException('MuseScore document has no staff content.');
    }
    if (defs.length != contents.length) {
      _warn(
        '${defs.length} staves are declared in <Part>s but '
        '${contents.length} hold music; they were matched in order.',
      );
    }

    final measures = <List<_MsMeasure>>[];
    for (var s = 0; s < contents.length; s++) {
      final def = s < defs.length ? defs[s] : null;
      _currentTransposition = _transpositionOf(def?.instrument);
      _currentIsTab = def?.isTablature ?? false;
      measures.add(
        _readStaffContent(
          s,
          contents[s],
          def,
          measures.isEmpty ? null : measures.first,
        ),
      );
    }
    _resolveSpanners(measures);
    // Slurs are numbered per part, as MuseScore's MusicXML export does.
    final parts = <int, List<List<_MsMeasure>>>{};
    for (var s = 0; s < measures.length; s++) {
      final part = s < defs.length ? defs[s].part : -1 - s;
      (parts[part] ??= []).add(measures[s]);
    }
    for (final part in parts.values) {
      _numberSlurs(part);
    }

    final staves = <Staff>[];
    for (var s = 0; s < contents.length; s++) {
      staves.add(_buildStaff(s, measures[s], s < defs.length ? defs[s] : null));
    }
    if (_unknownCount > 0) {
      _warn(
        '$_unknownCount element(s) of kinds the model cannot hold were '
        'skipped.',
      );
    }

    final meta = _metaTags(score);
    final frames = _frameTexts(contents.first);
    String? pick(List<String?> candidates) {
      for (final c in candidates) {
        if (c != null && c.trim().isNotEmpty) return c.trim();
      }
      return null;
    }

    // The metadata wins over the title frame, as in MuseScore's own
    // MusicXML export; the frame is read when the file has no metadata.
    final workTitle = pick([meta['workTitle']]);
    final movementTitle = pick([meta['movementTitle']]);
    final title = pick([workTitle, movementTitle, frames['title']]);
    final subtitle = pick([
      if (workTitle != null && movementTitle != workTitle) movementTitle,
      meta['subtitle'],
      if (workTitle == null && movementTitle == null) frames['subtitle'],
    ]);

    return Score(
      title: title,
      subtitle: subtitle,
      composer: pick([meta['composer'], frames['composer']]),
      lyricist: pick([meta['lyricist'], meta['poet'], frames['lyricist']]),
      arranger: pick([meta['arranger']]),
      copyright: pick([meta['copyright']]),
      staffGroups: _groups(defs, staves),
    );
  }

  // ------------------------------------------------------------ metadata

  Map<String, String> _metaTags(XmlElement score) => {
    for (final tag in score.findElements('metaTag'))
      if (tag.getAttribute('name') != null)
        tag.getAttribute('name')!: _plainText(tag),
  };

  /// Title-frame texts (`<VBox><Text><style>`) of the first staff, by role.
  Map<String, String> _frameTexts(XmlElement firstStaff) {
    final result = <String, String>{};
    for (final box in firstStaff.findElements('VBox')) {
      for (final text in box.findElements('Text')) {
        final style = _normalizeToken(_childText(text, 'style'));
        final role = switch (style) {
          'title' => 'title',
          'subtitle' => 'subtitle',
          'composer' => 'composer',
          'lyricist' || 'poet' => 'lyricist',
          _ => null,
        };
        final content = _plainText(text.findElements('text').firstOrNull);
        if (role != null && content.isNotEmpty) {
          result.putIfAbsent(role, () => content);
        }
      }
    }
    return result;
  }

  /// The text of a MuseScore rich-text element: markup (`<b>`, `<font>`)
  /// dropped, symbols (`<sym>`) dropped, entities resolved.
  String _plainText(XmlElement? element) {
    if (element == null) return '';
    final buffer = StringBuffer();
    void walk(XmlNode node) {
      for (final child in node.children) {
        if (child is XmlText || child is XmlCDATA) {
          buffer.write(child.value);
        } else if (child is XmlElement && child.name.local != 'sym') {
          walk(child);
        }
      }
    }

    walk(element);
    return String.fromCharCodes(
      buffer.toString().runes.where((r) => !museScoreIsSymbolCharacter(r)),
    ).trim();
  }

  /// The tokens of a rich text, with symbols (`<sym>` elements and SMuFL
  /// characters) as `\u0000name\u0000` and the rest as plain text.
  String _symbolText(XmlElement? element) {
    if (element == null) return '';
    final buffer = StringBuffer();
    void walk(XmlNode node) {
      for (final child in node.children) {
        if (child is XmlElement && child.name.local == 'sym') {
          buffer.write('\u0000${child.innerText.trim()}\u0000');
        } else if (child is XmlElement) {
          walk(child);
        } else if (child is XmlText || child is XmlCDATA) {
          for (final rune in child.value!.runes) {
            final unit = museScoreMetronomeCharacters[rune];
            final dynamic = museScoreDynamicCharacters[rune];
            if (unit != null) {
              buffer.write('\u0000${museScoreMetronomeSymbols[unit]}\u0000');
            } else if (rune == museScoreMetronomeDot) {
              buffer.write('\u0000metAugmentationDot\u0000');
            } else if (dynamic != null) {
              buffer.write('\u0000dyn:$dynamic\u0000');
            } else if (!museScoreIsSymbolCharacter(rune)) {
              buffer.writeCharCode(rune);
            }
          }
        }
      }
    }

    walk(element);
    return buffer.toString();
  }

  // --------------------------------------------------------------- staff

  /// Reads the bars of one staff. Bar properties (pickup, repeats, breaks,
  /// number offsets) are written once, on the first staff: [reference] is
  /// that staff, null while reading it.
  List<_MsMeasure> _readStaffContent(
    int staffIndex,
    XmlElement content,
    _MsStaffDef? def,
    List<_MsMeasure>? reference,
  ) {
    final result = <_MsMeasure>[];
    var meter = MsTime(4, 4);
    var hasMeter = false;
    var start = MsTime.zero;
    final legacyTuplets = <String, _MsTupletSpec>{};
    final legacyTupletParents = <String, String>{};
    for (final measureElement in content.findElements('Measure')) {
      final index = result.length;
      // The meter in force: a <TimeSig> at the start of this bar wins.
      final opening = _openingMeter(measureElement);
      if (opening != null) {
        meter = opening;
        hasMeter = true;
      }
      final declared = museScoreParseFraction(
        measureElement.getAttribute('len'),
      );
      final shared = reference != null && index < reference.length
          ? reference[index]
          : null;
      final length =
          declared != null && !declared.isNegative && !declared.isZero
          ? declared
          : (shared?.length ?? meter);
      final measure = _MsMeasure(index, length, shared?.meter ?? meter)
        ..irregular =
            _asBool(_childText(measureElement, 'irregular')?.trim()) ??
            shared?.irregular ??
            false
        ..startRepeat =
            measureElement.findElements('startRepeat').isNotEmpty ||
            (shared?.startRepeat ?? false)
        ..endRepeat =
            measureElement.findElements('endRepeat').isNotEmpty ||
            (shared?.endRepeat ?? false)
        ..numberOffset =
            int.tryParse(_childText(measureElement, 'noOffset') ?? '') ??
            shared?.numberOffset ??
            0
        ..layoutBreak = shared?.layoutBreak
        ..hasMeter = hasMeter || (shared?.hasMeter ?? false);
      for (final layoutBreak in measureElement.findElements('LayoutBreak')) {
        final subtype = _childText(layoutBreak, 'subtype')?.trim();
        if (subtype == 'page' || measure.layoutBreak == null) {
          measure.layoutBreak = subtype;
        }
      }
      result.add(measure);
      if (legacy) {
        _readLegacyMeasure(
          staffIndex,
          measure,
          measureElement,
          start,
          legacyTuplets,
          legacyTupletParents,
        );
      } else {
        // Jumps and markers sit on the bar, outside its voices.
        for (final child in measureElement.childElements) {
          final name = child.name.local;
          if (name == 'Jump' || name == 'Marker') {
            final mark = _repeatText(child, name);
            if (mark != null) {
              measure.annotate(0, mark.atEnd ? length : MsTime.zero, mark.mark);
            }
          }
        }
        var voice = 0;
        for (final voiceElement in measureElement.findElements('voice')) {
          if (voice > 3) {
            _warn(
              'Staff ${staffIndex + 1}, measure ${index + 1}: more than four '
              'voices; the extra voices were dropped.',
            );
            break;
          }
          _readVoice(staffIndex, measure, voice, voiceElement);
          voice++;
        }
      }
      start = start + length;
    }
    return result;
  }

  MsTime? _openingMeter(XmlElement measureElement) {
    final holders = legacy
        ? <XmlElement>[measureElement]
        : measureElement.findElements('voice').take(1).toList();
    for (final holder in holders) {
      for (final child in holder.childElements) {
        final name = child.name.local;
        if (name == 'TimeSig') {
          final n = int.tryParse(_childText(child, 'sigN')?.trim() ?? '');
          final d = int.tryParse(_childText(child, 'sigD')?.trim() ?? '');
          if (n != null &&
              d != null &&
              n > 0 &&
              d > 0 &&
              n < 1000 &&
              d < 1000) {
            return MsTime(n, d);
          }
          return null;
        }
        if (name == 'Chord' || name == 'Rest' || name == 'tick') return null;
      }
    }
    return null;
  }

  // ---------------------------------------------------------- voice (3/4)

  void _readVoice(
    int staffIndex,
    _MsMeasure measure,
    int voice,
    XmlElement voiceElement,
  ) {
    var cursor = MsTime.zero;
    var filled = MsTime.zero;
    final tuplets = <_MsTupletSpec>[];
    // Fermatas and ornaments written before the chord they belong to.
    final pendingOrnaments = <Ornament>[];
    for (final child in voiceElement.childElements) {
      final name = child.name.local;
      switch (name) {
        case 'location':
          final move = museScoreParseFraction(_childText(child, 'fractions'));
          if (move != null) {
            final moved = cursor + move;
            cursor = moved.isNegative ? MsTime.zero : moved;
          }
        case 'Tuplet':
          tuplets.add(_tupletSpec(child, staffIndex, measure.index));
        case 'endTuplet':
          if (tuplets.isNotEmpty) tuplets.removeLast();
        case 'Chord':
        case 'Rest':
          final event = _readEvent(
            staffIndex,
            measure,
            voice,
            child,
            cursor,
            List<_MsTupletSpec>.of(tuplets),
          );
          if (event == null) break;
          // After the chord's own ornaments, as MusicXML lists a fermata.
          event.ornaments.addAll(pendingOrnaments);
          pendingOrnaments.clear();
          // A gap is filled in front of the next timed event: grace notes
          // before it stay first, as a MusicXML <forward> leaves them.
          if (!event.isGrace) _fillGap(measure, voice, filled, event.onset);
          measure.events.add(event);
          cursor = cursor + event.length;
          if (cursor > filled) filled = cursor;
        case 'Fermata':
          pendingOrnaments.add(_fermata(_childText(child, 'subtype')));
        case 'Spanner':
          _readSpanner(staffIndex, measure, voice, cursor, child);
        default:
          _readAnnotation(staffIndex, measure, voice, cursor, child);
      }
    }
    if (pendingOrnaments.isNotEmpty) {
      _warn(
        'Staff ${staffIndex + 1}, measure ${measure.index + 1}: a fermata '
        'with no chord or rest after it was dropped.',
      );
    }
  }

  /// Invisible [Space] events over a gap from [from] to [to] in [voice].
  void _fillGap(_MsMeasure measure, int voice, MsTime from, MsTime to) {
    if (to <= from) return;
    var onset = from;
    for (final duration in _splitWholeNoteValue((to - from).value)) {
      final length = museScoreDurationLength(duration);
      measure.events.add(
        _MsEvent(
          measure: measure.index,
          voice: voice,
          onset: onset,
          length: length,
          duration: duration,
          tuplets: const [],
        )..isSpace = true,
      );
      onset = onset + length;
    }
  }

  _MsTupletSpec _tupletSpec(XmlElement element, int staff, int measure) {
    final actual = int.tryParse(_childText(element, 'actualNotes') ?? '') ?? 3;
    final normal = int.tryParse(_childText(element, 'normalNotes') ?? '') ?? 2;
    final ratio = _validatedTupletRatio(
      actual,
      normal,
      warnings == null
          ? null
          : (m) => _warn('Staff ${staff + 1}, measure ${measure + 1}: $m'),
      'A <Tuplet>',
    );
    final spec = _MsTupletSpec(ratio.actual, ratio.normal);
    if (_childText(element, 'bracketType')?.trim() == '2') {
      spec.bracket = const TupletBracket(show: false);
    }
    if (_childText(element, 'numberType')?.trim() == '1') {
      spec.number = const TupletNumber(showAsRatio: true);
    }
    return spec;
  }

  /// An `<Ornament>`, a trill keeping the accidental written above it.
  OrnamentType? _ornamentOf(XmlElement element) {
    final type = museScoreOrnamentType(_childText(element, 'subtype'));
    if (type != OrnamentType.trill) return type;
    final accidental = museScoreAccidentalType(
      _childText(element.findElements('Accidental').firstOrNull, 'subtype'),
    );
    return switch (accidental) {
      AccidentalType.sharp => OrnamentType.trillSharp,
      AccidentalType.flat => OrnamentType.trillFlat,
      AccidentalType.natural => OrnamentType.trillNatural,
      _ => type,
    };
  }

  Ornament _fermata(String? subtype) => Ornament(
    type: (subtype ?? '').contains('Below')
        ? OrnamentType.fermataBelow
        : OrnamentType.fermata,
  );

  /// Reads a `<Chord>` or `<Rest>` at [onset].
  _MsEvent? _readEvent(
    int staffIndex,
    _MsMeasure measure,
    int voice,
    XmlElement element,
    MsTime onset,
    List<_MsTupletSpec> tuplets,
  ) {
    final isRest = element.name.local == 'Rest';
    final typeName = _childText(element, 'durationType')?.trim();
    final dots = (int.tryParse(_childText(element, 'dots') ?? '') ?? 0).clamp(
      0,
      4,
    );
    final actual = museScoreParseFraction(_childText(element, 'duration'));
    var scale = MsTime(1, 1);
    for (final t in tuplets) {
      scale = scale * MsTime(t.normal, t.actual);
    }

    Duration duration;
    MsTime length;
    var measureRest = false;
    if (typeName == 'measure') {
      measureRest = true;
      length = actual != null && !actual.isNegative && !actual.isZero
          ? actual
          : measure.length;
      duration =
          museScoreDurationOf(length) ?? const Duration(DurationType.whole);
    } else {
      final type = museScoreDurationType(typeName);
      if (type == null) {
        _warn(
          'Staff ${staffIndex + 1}, measure ${measure.index + 1}: a '
          '<${element.name.local}> has durationType "$typeName"; it was '
          'read as a quarter.',
        );
      }
      duration = Duration(type ?? DurationType.quarter, dots: dots);
      length = museScoreDurationLength(duration) * scale;
      if (actual != null &&
          !actual.isNegative &&
          !actual.isZero &&
          actual != length &&
          tuplets.isEmpty) {
        // A two-chord tremolo draws two halves that last a quarter each:
        // the bar is kept whole by reading the sounding length.
        length = actual;
        duration = museScoreDurationOf(actual) ?? duration;
      }
    }

    final event = _MsEvent(
      measure: measure.index,
      voice: voice,
      onset: onset,
      length: length,
      duration: duration,
      tuplets: tuplets,
    )..isRest = isRest;
    if (measureRest && tuplets.isNotEmpty) event.tuplets.clear();

    const graceTags = {
      'acciaccatura',
      'appoggiatura',
      'grace4',
      'grace16',
      'grace32',
      'grace8after',
      'grace16after',
      'grace32after',
    };
    for (final child in element.childElements) {
      final name = child.name.local;
      if (graceTags.contains(name)) {
        event.isGrace = true;
        continue;
      }
      switch (name) {
        case 'Note':
          if (isRest) break;
          final note = _readNote(staffIndex, measure, child);
          if (note != null) event.notes.add(note);
        case 'BeamMode':
          event.beamMode = child.innerText.trim();
        case 'Articulation':
          final subtype = _childText(child, 'subtype')?.trim();
          final artics = museScoreArticulationTypes(subtype);
          final ornament = museScoreOrnamentType(subtype);
          if (artics != null) {
            event.articulations.addAll(artics);
          } else if (ornament != null) {
            event.ornaments.add(Ornament(type: ornament));
          } else if (subtype != null &&
              _normalizeToken(subtype).contains('fermata')) {
            event.ornaments.add(_fermata(subtype));
          } else {
            _skip('Articulation $subtype');
          }
        case 'Ornament':
          final ornament = _ornamentOf(child);
          if (ornament != null) {
            event.ornaments.add(Ornament(type: ornament));
          } else {
            _skip('Ornament ${_childText(child, 'subtype')?.trim()}');
          }
        case 'Arpeggio':
          event.ornaments.add(Ornament(type: OrnamentType.arpeggio));
        case 'Tremolo':
        case 'TremoloSingleChord':
          final subtype = _childText(child, 'subtype')?.trim() ?? '';
          final strokes = switch (subtype) {
            'r8' => 1,
            'r16' => 2,
            'r32' => 3,
            'r64' => 4,
            _ => 0,
          };
          if (strokes > 0) {
            event.tremolo = strokes;
          } else {
            _skip('Tremolo $subtype');
          }
        case 'TremoloTwoChord':
          _skip('TremoloTwoChord');
        case 'Lyrics':
          final lyric = _lyric(child);
          if (lyric == null) break;
          if (isRest) {
            _skip('Lyrics on a rest');
          } else {
            event.lyrics.add(lyric);
          }
        case 'Spanner':
          final type = child.getAttribute('type');
          if (type == 'Slur') {
            final next = child.findElements('next').firstOrNull;
            final prev = child.findElements('prev').firstOrNull;
            if (next != null || child.findElements('Slur').isNotEmpty) {
              event.slurs.add(
                _MsSlurMark(
                  true,
                  _locate(measure.index, onset, next ?? prev),
                  null,
                ),
              );
            } else if (prev != null) {
              event.slurs.add(
                _MsSlurMark(false, _locate(measure.index, onset, prev), null),
              );
            }
          } else if (type != null) {
            _readSpanner(staffIndex, measure, voice, onset, child);
          }
        case 'Slur':
          // MuseScore 2: <Slur type="start|stop" id="N"/> on the chord.
          final type = child.getAttribute('type');
          final id = child.getAttribute('id');
          if (type == 'start' || type == 'stop') {
            event.slurs.add(_MsSlurMark(type == 'start', null, id));
          }
        case 'staffMove':
          event.staffMove = (int.tryParse(child.innerText.trim()) ?? 0).clamp(
            -2,
            2,
          );
        case 'Tuplet':
          // MuseScore 2 names its tuplet by id; read in the legacy path.
          break;
        case 'Fermata':
          event.ornaments.add(_fermata(_childText(child, 'subtype')));
        default:
          break;
      }
    }
    if (!isRest && event.notes.isEmpty) {
      _warn(
        'Staff ${staffIndex + 1}, measure ${measure.index + 1}: a <Chord> '
        'with no readable <Note> was read as a rest.',
      );
      event.isRest = true;
    }
    if (event.isGrace) {
      return _MsEvent(
          measure: event.measure,
          voice: voice,
          onset: onset,
          length: MsTime.zero,
          duration: event.duration,
          tuplets: event.tuplets,
        )
        ..isRest = event.isRest
        ..isGrace = true
        ..notes.addAll(event.notes)
        ..articulations.addAll(event.articulations)
        ..ornaments.addAll(event.ornaments)
        ..lyrics.addAll(event.lyrics)
        ..slurs.addAll(event.slurs)
        ..beamMode = event.beamMode
        ..tremolo = event.tremolo
        ..staffMove = event.staffMove;
    }
    return event;
  }

  /// The (measure, onset) a `<next>`/`<prev>` location points at, from a
  /// boundary at (measure, onset).
  ({int measure, MsTime onset})? _locate(
    int measure,
    MsTime onset,
    XmlElement? holder,
  ) {
    final location = holder?.findElements('location').firstOrNull;
    if (location == null) return null;
    final measures =
        int.tryParse(_childText(location, 'measures')?.trim() ?? '') ?? 0;
    final fractions =
        museScoreParseFraction(_childText(location, 'fractions')) ??
        MsTime.zero;
    return (measure: measure + measures, onset: onset + fractions);
  }

  ({int verse, Syllable syllable})? _lyric(XmlElement element) {
    final textElement = element.findElements('text').firstOrNull;
    final text = _plainText(textElement);
    if (text.isEmpty) return null;
    final verse = int.tryParse(_childText(element, 'no')?.trim() ?? '') ?? 0;
    final italic =
        textElement != null &&
        textElement.childElements.length == 1 &&
        textElement.childElements.first.name.local == 'i' &&
        textElement.children.whereType<XmlText>().every(
          (t) => t.value.trim().isEmpty,
        );
    final type = switch (_childText(element, 'syllabic')?.trim()) {
      'begin' => SyllableType.initial,
      'middle' => SyllableType.middle,
      'end' => SyllableType.terminal,
      _ => SyllableType.single,
    };
    return (
      verse: verse,
      syllable: Syllable(text: text, type: type, italic: italic),
    );
  }

  _MsNoteSpec? _readNote(int staffIndex, _MsMeasure measure, XmlElement note) {
    final midi = int.tryParse(_childText(note, 'pitch')?.trim() ?? '');
    if (midi == null || midi < 0 || midi > 127) {
      _warn(
        'Staff ${staffIndex + 1}, measure ${measure.index + 1}: a <Note> has '
        'no MIDI pitch in 0..127; it was dropped.',
      );
      return null;
    }
    final tpc = int.tryParse(_childText(note, 'tpc')?.trim() ?? '');
    final tpc2 = int.tryParse(_childText(note, 'tpc2')?.trim() ?? '');
    final accidental = note.findElements('Accidental').firstOrNull;
    final accidentalType = museScoreAccidentalType(
      _childText(accidental, 'subtype'),
    );
    final spec = _MsNoteSpec(
      _spell(midi, tpc, tpc2, accidentalType, _currentTransposition),
    );
    if (accidental != null) {
      spec.parenthesis = switch (_childText(accidental, 'bracket')?.trim()) {
        '1' => AccidentalParenthesis.parentheses,
        '2' || '3' => AccidentalParenthesis.brackets,
        _ => AccidentalParenthesis.none,
      };
    }
    final fret = int.tryParse(_childText(note, 'fret')?.trim() ?? '');
    final string = int.tryParse(_childText(note, 'string')?.trim() ?? '');
    if (_currentIsTab &&
        fret != null &&
        string != null &&
        fret >= 0 &&
        string >= 0) {
      spec.fret = fret;
      spec.string = string + 1;
    }
    for (final child in note.childElements) {
      switch (child.name.local) {
        case 'Spanner':
          if (child.getAttribute('type') != 'Tie') break;
          if (child.findElements('next').isNotEmpty) spec.tieStart = true;
          if (child.findElements('prev').isNotEmpty) spec.tieEnd = true;
        case 'Tie':
          spec.tieStart = true;
          final id = child.getAttribute('id');
          if (id != null) spec.legacyTieStarts.add(id);
        case 'endSpanner':
          final id = child.getAttribute('id');
          if (id != null) spec.legacyTieEnds.add(id);
      }
    }
    return spec;
  }

  /// Transposition of the staff being read, as (diatonic, chromatic), or
  /// null at concert pitch.
  ({int diatonic, int chromatic})? _currentTransposition;

  /// Whether the staff being read is tablature: only there do the fret and
  /// string of a note belong to the model.
  bool _currentIsTab = false;

  /// The written pitch of a note MuseScore stores at concert pitch.
  Pitch _spell(
    int midi,
    int? tpc,
    int? tpc2,
    AccidentalType? accidental,
    ({int diatonic, int chromatic})? transposition,
  ) {
    var written = midi;
    int? spellingTpc = tpc;
    if (transposition != null) {
      written = midi - transposition.chromatic;
      spellingTpc = tpc2;
      if (spellingTpc == null && tpc != null) {
        spellingTpc =
            tpc -
            museScoreTranspositionFifths(
              transposition.diatonic,
              transposition.chromatic,
            );
      }
    }
    double micro = 0;
    if (accidental != null) {
      final alter = accidentalToAlter[accidental] ?? 0;
      micro = alter - alter.roundToDouble();
    }
    if (spellingTpc != null && spellingTpc >= -1 && spellingTpc <= 33) {
      final spelling = museScoreTpcSpelling(spellingTpc);
      final base =
          written - spelling.alter - museScoreStepSemitones[spelling.step]!;
      if (base % 12 == 0) {
        final octave = base ~/ 12 - 1;
        if (octave >= -1 && octave <= 10) {
          return Pitch(
            step: spelling.step,
            octave: octave,
            alter: spelling.alter + micro,
            accidentalType: accidental,
          );
        }
      }
    }
    final fallback = PitchUtils.fromMidiNumber(written.clamp(0, 131));
    return Pitch(
      step: fallback.step,
      octave: fallback.octave,
      alter: fallback.alter + micro,
      accidentalType: accidental,
    );
  }

  // ----------------------------------------------------------- spanners

  void _readSpanner(
    int staffIndex,
    _MsMeasure measure,
    int voice,
    MsTime onset,
    XmlElement spanner,
  ) {
    final type = spanner.getAttribute('type') ?? '';
    final body = spanner.findElements(type).firstOrNull;
    if (body == null) return; // an end: only starts carry the model
    _spanners.add(
      _MsSpannerStart(
        type: type,
        staff: staffIndex,
        measure: measure.index,
        voice: voice,
        onset: onset,
        element: body,
        end: _locate(
          measure.index,
          onset,
          spanner.findElements('next').firstOrNull,
        ),
      ),
    );
  }

  /// A `<Jump>` or `<Marker>` as a [RepeatMark], with whether it reads at the
  /// end of the bar (jumps, Fine, To Coda) or its start (segno, coda).
  ({RepeatMark mark, bool atEnd})? _repeatText(
    XmlElement element,
    String kind,
  ) {
    final text = _plainText(element.findElements('text').firstOrNull);
    if (kind == 'Jump') {
      final jumpTo = _childText(element, 'jumpTo')?.trim() ?? '';
      final playUntil = _childText(element, 'playUntil')?.trim() ?? '';
      final fromStart = jumpTo == 'start' || jumpTo.isEmpty;
      final RepeatType type;
      if (playUntil == 'fine') {
        type = fromStart ? RepeatType.daCapoAlFine : RepeatType.dalSegnoAlFine;
      } else if (playUntil.contains('coda')) {
        type = fromStart ? RepeatType.daCapoAlCoda : RepeatType.dalSegnoAlCoda;
      } else {
        type = fromStart ? RepeatType.daCapo : RepeatType.dalSegno;
      }
      return (
        mark: RepeatMark(type: type, label: text.isEmpty ? null : text),
        atEnd: true,
      );
    }
    final label = _normalizeToken(
      _childText(element, 'markerType') ??
          _childText(element, 'label') ??
          _childText(element, 'subtype'),
    );
    final RepeatType? type = switch (label) {
      'segno' => RepeatType.segno,
      'varsegno' => RepeatType.segnoSquare,
      'coda' || 'codetta' || 'codab' => RepeatType.coda,
      'varcoda' => RepeatType.codaSquare,
      'fine' => RepeatType.fine,
      'tocoda' || 'tocodasym' || 'dacoda' => RepeatType.toCoda,
      _ => null,
    };
    if (type == null) {
      _skip('Marker $label');
      return null;
    }
    final symbolOnly =
        type == RepeatType.segno ||
        type == RepeatType.coda ||
        type == RepeatType.segnoSquare ||
        type == RepeatType.codaSquare;
    return (
      mark: RepeatMark(
        type: type,
        label: symbolOnly || text.isEmpty ? null : text,
      ),
      atEnd: type == RepeatType.fine || type == RepeatType.toCoda,
    );
  }

  void _readAnnotation(
    int staffIndex,
    _MsMeasure measure,
    int voice,
    MsTime onset,
    XmlElement element,
  ) {
    final name = element.name.local;
    MusicalElement? model;
    switch (name) {
      case 'Clef':
        final type = museScoreClefType(
          _childText(element, 'concertClefType') ??
              _childText(element, 'transposingClefType') ??
              _childText(element, 'subtype'),
        );
        if (type == null) {
          _warn(
            'Staff ${staffIndex + 1}, measure ${measure.index + 1}: clef '
            '"${_childText(element, 'concertClefType')?.trim()}" is not one '
            'the model has; the clef in force was kept.',
          );
        } else {
          model = Clef(clefType: type);
        }
      case 'KeySig':
        final key = _keyOf(element);
        if (key != null) model = key;
      case 'TimeSig':
        model = _timeSigOf(element, staffIndex, measure.index);
      case 'Dynamic':
        final subtype = _childText(element, 'subtype')?.trim();
        var type = museScoreDynamicType(subtype);
        final textElement = element.findElements('text').firstOrNull;
        if (type == null) {
          // A dynamic with words: its letters are symbols in the text.
          final letters = RegExp('\u0000(?:dyn:)?([a-zA-Z]+)\u0000')
              .allMatches(_symbolText(textElement))
              .map((m) => museScoreDynamicSymbols[m.group(1)] ?? m.group(1))
              .join();
          type = museScoreDynamicType(letters);
        }
        if (type != null) {
          model = Dynamic(type: type);
        } else {
          final text = _plainText(textElement);
          model = Dynamic(
            type: DynamicType.custom,
            customText: text.isEmpty ? subtype : text,
          );
        }
      case 'Tempo':
        model = _tempoOf(element);
        if (_childText(element, 'visible')?.trim() == '0') {
          // A hidden tempo only sets the playback speed.
          final tempo = model as TempoMark;
          model = TempoMark(
            beatUnit: tempo.beatUnit,
            bpm: tempo.bpm,
            showMetronome: false,
          );
        }
      case 'StaffText':
      case 'SystemText':
      case 'Expression':
        final text = _plainText(element.findElements('text').firstOrNull);
        if (text.isEmpty) break;
        final repeat = _parseRepeatType(text);
        if (repeat != null) {
          model = RepeatMark(type: repeat, label: text);
        } else {
          final placement = _childText(element, 'placement')?.trim();
          final below = placement == null
              ? name == 'Expression'
              : placement == 'below';
          model = MusicText(
            text: text,
            type: TextType.expression,
            placement: below ? TextPlacement.below : TextPlacement.above,
          );
        }
      case 'RehearsalMark':
        final text = _plainText(element.findElements('text').firstOrNull);
        if (text.isNotEmpty) {
          model = MusicText(text: text, type: TextType.rehearsal);
        }
      case 'Harmony':
        model = _harmonyOf(element);
      case 'BarLine':
        if (onset >= measure.length) measure.hasClosingBarline = true;
        final subtype = _childText(element, 'subtype');
        if (subtype == null) break; // a plain barline with span settings
        final type = museScoreBarlineType(subtype);
        if (type == null) {
          _skip('BarLine $subtype');
        } else {
          model = Barline(type: type);
        }
      case 'Breath':
        final symbol = _childText(element, 'symbol')?.trim() ?? '';
        if (symbol.startsWith('caesura') || symbol == 'chantCaesura') {
          model = Caesura(
            type: switch (symbol) {
              'caesuraShort' => BreathType.shortCaesura,
              'caesuraThick' => BreathType.longCaesura,
              _ => BreathType.caesura,
            },
          );
        } else {
          model = Breath(
            type: switch (symbol) {
              'breathMarkTick' => BreathType.tick,
              'breathMarkUpbow' => BreathType.upbow,
              _ => BreathType.comma,
            },
          );
        }
      case 'Jump':
      case 'Marker':
        // MuseScore 2 keeps them among the bar's elements.
        // Bar elements: in the first voice, at the bar's start or end.
        final mark = _repeatText(element, name);
        if (mark != null) {
          measure.annotate(
            0,
            mark.atEnd ? measure.length : MsTime.zero,
            mark.mark,
          );
        }
        return;
      case 'Beam':
      case 'Image':
      case 'Symbol':
      case 'Fingering':
      case 'StaffState':
      case 'InstrumentChange':
      case 'FiguredBass':
      case 'PlayTechAnnotation':
      case 'FretDiagram':
      case 'Spacer':
      case 'TremoloBar':
      case 'StaffTypeChange':
      case 'Ambitus':
      case 'eid':
      case 'linkedMain':
      case 'linked':
        if (name != 'Beam' && name != 'eid' && !name.startsWith('linked')) {
          _skip(name);
        }
        return;
      default:
        return;
    }
    if (model != null) measure.annotate(voice, onset, model);
  }

  KeySignature? _keyOf(XmlElement element) {
    final actual = int.tryParse(_childText(element, 'actualKey') ?? '');
    final concert =
        int.tryParse(_childText(element, 'concertKey') ?? '') ??
        int.tryParse(_childText(element, 'accidental') ?? '') ??
        int.tryParse(_childText(element, 'key') ?? '');
    var count = actual;
    if (count == null && concert != null) {
      var written = concert;
      final t = _currentTransposition;
      if (t != null) {
        written -= museScoreTranspositionFifths(t.diatonic, t.chromatic);
        while (written > 7) {
          written -= 12;
        }
        while (written < -7) {
          written += 12;
        }
      }
      count = written;
    }
    if (count == null) {
      if (_childText(element, 'custom') != null) _skip('KeySig custom');
      return null;
    }
    if (count < -7 || count > 7) {
      _warn('key signature $count is outside -7..7; it was dropped.');
      return null;
    }
    final mode = _parseEnumByName<KeyMode>(
      KeyMode.values,
      _childText(element, 'mode'),
    );
    return KeySignature(count, mode: mode == KeyMode.none ? null : mode);
  }

  TimeSignature? _timeSigOf(XmlElement element, int staff, int measure) {
    final n = int.tryParse(_childText(element, 'sigN')?.trim() ?? '');
    final d = int.tryParse(_childText(element, 'sigD')?.trim() ?? '');
    if (n == null || d == null) return null;
    final subtype = _childText(element, 'subtype')?.trim();
    final textN = _childText(element, 'textN')?.trim();
    List<AdditiveMeterGroup>? groups;
    if (textN != null && textN.contains('+')) {
      final terms = textN.split('+').map((t) => int.tryParse(t.trim()));
      if (terms.every((t) => t != null && t > 0)) {
        final values = terms.cast<int>().toList();
        if (values.fold<int>(0, (a, b) => a + b) == n) {
          groups = values.map(AdditiveMeterGroup.new).toList();
        }
      }
    }
    return _validatedMeter(
      TimeSignature(
        numerator: n,
        denominator: d,
        displayCommonTimeSignatureGlyphs: subtype == '1' || subtype == '2',
        additiveGroups: groups,
      ),
      warnings == null
          ? null
          : (m) => _warn('Staff ${staff + 1}, measure ${measure + 1}: $m'),
      'A <TimeSig>',
    );
  }

  /// A `<Tempo>` as a [TempoMark]: the metronome symbol and number in its
  /// text give the beat unit and the mark, `<tempo>` (quarter notes per
  /// second) the speed when the text has no number; the words of the text
  /// are its [TempoMark.text].
  TempoMark _tempoOf(XmlElement element) {
    final flat = _symbolText(element.findElements('text').firstOrNull);
    DurationType? unit;
    var dotted = false;
    int? bpm;
    var words = flat;
    final metronome = RegExp(
      '\u0000(metNote[A-Za-z0-9]+)\u0000'
      '((?:\\s*\u0000(?:space|metAugmentationDot)\u0000)*)'
      r'\s*=\s*(\d+(?:[.,]\d+)?)',
    ).firstMatch(flat);
    if (metronome != null) {
      final symbol = metronome.group(1)!;
      unit = museScoreMetronomeSymbols.entries
          .where((e) => e.value == symbol.replaceAll('Down', 'Up'))
          .firstOrNull
          ?.key;
      dotted = metronome.group(2)!.contains('metAugmentationDot');
      bpm = double.tryParse(metronome.group(3)!.replaceAll(',', '.'))?.round();
      words = flat.replaceRange(metronome.start, metronome.end, '');
    }
    words = words
        .replaceAll(RegExp('\u0000[^\u0000]*\u0000'), '')
        .replaceAll(RegExp(r'\(\s*\)'), '')
        .trim();
    final quartersPerSecond = double.tryParse(
      _childText(element, 'tempo')?.trim() ?? '',
    );
    final beat = unit ?? DurationType.quarter;
    if (bpm == null && quartersPerSecond != null && quartersPerSecond > 0) {
      final perMinute = quartersPerSecond * 60 * (0.25 / beat.value);
      bpm = (dotted ? perMinute / 1.5 : perMinute).round();
    }
    return TempoMark(
      beatUnit: beat,
      bpm: bpm,
      text: words.isEmpty ? null : words,
      showMetronome: metronome != null,
    );
  }

  /// A `<Harmony>` as a [ChordSymbol].
  ///
  /// The root and bass are tonal pitch classes; `name` is the text MuseScore
  /// prints after the root ("m7", "7(b9,#11)", "sus4"), read with
  /// [ChordSymbol.parse]. A Harmony with no root holds its whole text in
  /// `name` (N.C., "Intro"). Roman-numeral and Nashville harmonies
  /// (`harmonyType` 1 and 2) are not chord symbols and stay chord text.
  MusicText? _harmonyOf(XmlElement element) {
    final text = _harmonyText(element);
    if (text == null) return null;
    final harmonyType = _childText(element, 'harmonyType')?.trim();
    if (harmonyType != null && harmonyType != '0') {
      return MusicText(text: text, type: TextType.chord);
    }
    final info = element.findElements('harmonyInfo').firstOrNull ?? element;
    ChordStep? step(String? tpcText) {
      final tpc = int.tryParse(tpcText?.trim() ?? '');
      if (tpc == null || tpc < -1 || tpc > 33) return null;
      final s = museScoreTpcSpelling(tpc);
      return ChordStep(s.step, s.alter);
    }

    final root = step(_childText(info, 'root'));
    final bass = step(_childText(info, 'base') ?? _childText(info, 'bass'));
    final name = _childText(info, 'name')?.trim() ?? '';
    final placement = _childText(element, 'placement')?.trim() == 'below'
        ? TextPlacement.below
        : TextPlacement.above;
    final visible = _childText(element, 'visible')?.trim() != '0';
    if (root == null) {
      final symbol = ChordSymbol.parse(
        name.isEmpty ? text : name,
        placement: placement,
        visible: visible,
      );
      return bass == null || symbol.root == null
          ? symbol
          : symbol.copyWith(bass: bass);
    }
    // The quality is read after a stand-in root: the real one comes from
    // its pitch class. A name that starts with an accidental ("b5") is an
    // alteration of the root's chord, not part of the root's spelling, so
    // it is bracketed to keep the reader from taking it as one.
    final accidentalFirst =
        name.isNotEmpty && 'b#\u266d\u266f'.contains(name[0]);
    var symbol = ChordSymbol.parse(
      'C${accidentalFirst ? '($name)' : name}',
      placement: placement,
      visible: visible,
    );
    symbol = symbol.copyWith(
      root: root,
      bass: bass,
      kindText: symbol.kindText != null && accidentalFirst ? name : null,
    );
    return symbol;
  }

  /// Chord symbols MuseScore places at a tick where their voice has no
  /// chord or rest (a `<location>` into a long note): each is attached to
  /// the note it falls in, before it, and keeps its own place as
  /// [ChordSymbol.offset].
  void _placeChordSymbols(_MsMeasure measure) {
    for (final a in measure.annotations) {
      final symbol = a.element;
      if (symbol is! ChordSymbol) continue;
      final events = [
        for (final e in measure.events)
          if (e.voice == a.voice && !e.isGrace) e,
      ];
      if (events.any((e) => e.onset == a.onset)) continue;
      for (final e in events) {
        if (e.onset < a.onset && a.onset < e.onset + e.length) {
          a.element = symbol.copyWith(offset: a.onset.value);
          a.onset = e.onset;
          break;
        }
      }
    }
  }

  String? _harmonyText(XmlElement element) {
    final info = element.findElements('harmonyInfo').firstOrNull ?? element;
    String name(String? tpcText) {
      final tpc = int.tryParse(tpcText?.trim() ?? '');
      if (tpc == null || tpc < -1 || tpc > 33) return '';
      final s = museScoreTpcSpelling(tpc);
      return s.step + (s.alter > 0 ? '#' * s.alter : 'b' * -s.alter);
    }

    final root = name(_childText(info, 'root'));
    final quality = _childText(info, 'name')?.trim() ?? '';
    final bass = name(_childText(info, 'base') ?? _childText(info, 'bass'));
    final text = '$root$quality${bass.isEmpty ? '' : '/$bass'}';
    return text.isEmpty ? null : text;
  }

  // ------------------------------------------------------ MuseScore 2

  void _readLegacyMeasure(
    int staffIndex,
    _MsMeasure measure,
    XmlElement measureElement,
    MsTime measureStart,
    Map<String, _MsTupletSpec> tuplets,
    Map<String, String> tupletParents,
  ) {
    final cursors = <int, MsTime>{};
    final filled = <int, MsTime>{};
    var voice = 0;
    var cursor = MsTime.zero;
    final pendingOrnaments = <Ornament>[];
    for (final child in measureElement.childElements) {
      final name = child.name.local;
      switch (name) {
        case 'track':
          final track = int.tryParse(child.innerText.trim()) ?? 0;
          var v = track - staffIndex * 4;
          if (v < 0 || v > 3) v = track % 4;
          cursors[voice] = cursor;
          voice = v;
          cursor = cursors[voice] ?? cursor;
        case 'tick':
          final tick = int.tryParse(child.innerText.trim());
          if (tick != null) {
            final at = _ticks(tick) - measureStart;
            cursor = at.isNegative ? MsTime.zero : at;
          }
        case 'Tuplet':
          final id = child.getAttribute('id');
          if (id != null) {
            tuplets[id] = _tupletSpec(child, staffIndex, measure.index);
            final parent = _childText(child, 'Tuplet')?.trim();
            if (parent != null) tupletParents[id] = parent;
          }
        case 'Chord':
        case 'Rest':
          final chain = <_MsTupletSpec>[];
          var id = _childText(child, 'Tuplet')?.trim();
          final seen = <String>{};
          while (id != null && tuplets.containsKey(id) && seen.add(id)) {
            chain.insert(0, tuplets[id]!);
            id = tupletParents[id];
          }
          final event = _readEvent(
            staffIndex,
            measure,
            voice,
            child,
            cursor,
            chain,
          );
          if (event == null) break;
          // After the chord's own ornaments, as MusicXML lists a fermata.
          event.ornaments.addAll(pendingOrnaments);
          pendingOrnaments.clear();
          if (!event.isGrace) {
            _fillGap(measure, voice, filled[voice] ?? MsTime.zero, event.onset);
          }
          measure.events.add(event);
          cursor = cursor + event.length;
          if (cursor > (filled[voice] ?? MsTime.zero)) filled[voice] = cursor;
        case 'endSpanner':
          final id = child.getAttribute('id');
          if (id != null) {
            _legacyEnds['$staffIndex:$id'] = (
              measure: measure.index,
              onset: cursor,
            );
          }
        case 'HairPin':
        case 'Volta':
        case 'Ottava':
        case 'Trill':
        case 'Pedal':
        case 'TextLine':
          _spanners.add(
            _MsSpannerStart(
              type: name,
              staff: staffIndex,
              measure: measure.index,
              voice: voice,
              onset: cursor,
              element: child,
              legacyId: child.getAttribute('id'),
            ),
          );
        case 'Slur':
        case 'Tie':
        case 'Beam':
        case 'LayoutBreak':
        case 'startRepeat':
        case 'endRepeat':
        case 'irregular':
        case 'noOffset':
        case 'stretch':
        case 'breakMultiMeasureRest':
          break;
        default:
          _readAnnotation(staffIndex, measure, voice, cursor, child);
      }
    }
  }

  // ------------------------------------------------ whole-score passes

  void _resolveSpanners(List<List<_MsMeasure>> staves) {
    for (final spanner in _spanners) {
      final measures = staves[spanner.staff];
      if (spanner.measure >= measures.length) continue;
      final measure = measures[spanner.measure];
      final end =
          spanner.end ??
          (spanner.legacyId == null
              ? null
              : _legacyEnds['${spanner.staff}:${spanner.legacyId}']);
      switch (spanner.type) {
        case 'HairPin':
          final subtype =
              int.tryParse(_childText(spanner.element, 'subtype') ?? '') ?? 0;
          final text = _plainText(
            spanner.element.findElements('beginText').firstOrNull,
          );
          final crescendo = subtype == 0 || subtype == 2;
          if (subtype == 2 || subtype == 3) {
            // A "cresc." / "dim." line: its words, as MusicXML carries it.
            final placement = _childText(spanner.element, 'placement')?.trim();
            measure.annotate(
              spanner.voice,
              spanner.onset,
              MusicText(
                text: text.isNotEmpty ? text : (crescendo ? 'cresc.' : 'dim.'),
                type: TextType.expression,
                placement: placement == 'above'
                    ? TextPlacement.above
                    : TextPlacement.below,
              ),
            );
          } else {
            measure.annotate(
              spanner.voice,
              spanner.onset,
              Dynamic(
                type: crescendo
                    ? DynamicType.crescendo
                    : DynamicType.diminuendo,
                isHairpin: true,
              ),
            );
          }
        case 'Ottava':
          final type = museScoreOttavaType(
            _childText(spanner.element, 'subtype'),
          );
          measure.annotate(
            spanner.voice,
            spanner.onset,
            OctaveMark(
              type: type ?? OctaveType.va8,
              startMeasure: spanner.measure,
              endMeasure: end?.measure ?? spanner.measure,
              length: 0.0,
            ),
          );
        case 'Trill':
          final event = measure.events
              .where(
                (e) =>
                    e.voice == spanner.voice &&
                    !e.isRest &&
                    !e.isSpace &&
                    e.onset >= spanner.onset,
              )
              .firstOrNull;
          final inner = spanner.element.findElements('Ornament').firstOrNull;
          final type =
              (inner == null ? null : _ornamentOf(inner)) ?? OrnamentType.trill;
          if (event != null &&
              !event.ornaments.any((o) => o.type.name.startsWith('trill'))) {
            event.ornaments.add(Ornament(type: type));
          }
        case 'GradualTempoChange':
        case 'TextLine':
          final text = _plainText(
            spanner.element.findElements('beginText').firstOrNull,
          );
          if (text.isNotEmpty) {
            measure.annotate(
              spanner.voice,
              spanner.onset,
              MusicText(text: text, type: TextType.expression),
            );
          }
        case 'Volta':
          _addVolta(staves, spanner, end);
        case 'Pedal':
          _skip('Pedal');
        case 'Glissando':
        case 'Slur':
        case 'Tie':
          break;
        default:
          _skip(spanner.type);
      }
    }
  }

  /// A volta: a [VoltaBracket] at the start of its first bar and one, with
  /// no label, at the end of its last bar (closed or open), on every staff —
  /// the shape the MusicXML importer gives `<ending>` start and stop.
  void _addVolta(
    List<List<_MsMeasure>> staves,
    _MsSpannerStart spanner,
    ({int measure, MsTime onset})? end,
  ) {
    final body = spanner.element;
    final endings = (_childText(body, 'endings') ?? '')
        .split(RegExp(r'[,\s]+'))
        .map(int.tryParse)
        .whereType<int>()
        .toList();
    final number = endings.isEmpty ? 1 : endings.first;
    final text = _plainText(
      body.findElements('beginText').firstOrNull ??
          body.findElements('text').firstOrNull,
    );
    final label = text.isEmpty || text == '$number.' || text == '$number'
        ? null
        : text;
    final closed = (_childText(body, 'endHookType')?.trim() ?? '1') != '0';
    var last = spanner.measure;
    if (end != null) {
      last = end.onset.isZero && end.measure > spanner.measure
          ? end.measure - 1
          : end.measure;
    }
    for (final measures in staves) {
      if (spanner.measure < measures.length) {
        measures[spanner.measure].annotate(
          0,
          MsTime.zero,
          VoltaBracket(
            number: number,
            label: label,
            hasOpenEnd: true,
            length: 0.0,
          ),
        );
      }
      if (last >= spanner.measure && last < measures.length) {
        measures[last].annotate(
          0,
          measures[last].length,
          VoltaBracket(number: number, hasOpenEnd: !closed, length: 0.0),
        );
      }
    }
  }

  /// Numbers slurs the way MuseScore's MusicXML export does, so the two
  /// imports of one score agree: per staff, in time order, each slur takes
  /// the lowest number not in use, and on one chord ends come before starts.
  void _numberSlurs(List<List<_MsMeasure>> staves) {
    {
      // In MusicXML document order: bar by bar, each staff of the part in
      // turn, each voice in turn; at one onset in one voice, ends first.
      final marks = <({_MsEvent event, _MsSlurMark mark, int order})>[];
      var order = 0;
      final count = staves.fold<int>(0, (n, m) => m.length > n ? m.length : n);
      for (var m = 0; m < count; m++) {
        for (final measures in staves) {
          if (m >= measures.length) continue;
          for (final event in measures[m].events) {
            for (final mark in event.slurs) {
              marks.add((event: event, mark: mark, order: order++));
            }
          }
        }
      }
      marks.sort((a, b) {
        if (identical(a.event, b.event)) {
          final ends = (a.mark.isStart ? 1 : 0).compareTo(
            b.mark.isStart ? 1 : 0,
          );
          if (ends != 0) return ends;
        }
        return a.order.compareTo(b.order);
      });
      final open = <({_MsEvent event, _MsSlurMark mark})>[];
      final used = <int>{};
      for (final entry in marks) {
        final mark = entry.mark;
        if (mark.isStart) {
          var n = 1;
          while (used.contains(n)) {
            n++;
          }
          used.add(n);
          mark.number = n;
          open.add((event: entry.event, mark: mark));
          continue;
        }
        // The open slur this end closes: by id (MuseScore 2), by where the
        // start says it ends, by voice, then the latest one.
        var index = -1;
        if (mark.legacyId != null) {
          index = open.lastIndexWhere((o) => o.mark.legacyId == mark.legacyId);
        }
        if (index < 0) {
          index = open.lastIndexWhere((o) {
            final t = o.mark.target;
            return t != null &&
                t.measure == entry.event.measure &&
                t.onset == entry.event.onset;
          });
        }
        if (index < 0) {
          index = open.lastIndexWhere(
            (o) => o.event.voice == entry.event.voice,
          );
        }
        if (index < 0 && open.isNotEmpty) index = open.length - 1;
        if (index < 0) {
          mark.number = 1;
          continue;
        }
        final start = open.removeAt(index);
        mark.number = start.mark.number;
        used.remove(start.mark.number);
      }
    }
  }

  // --------------------------------------------------------------- model

  Staff _buildStaff(
    int staffIndex,
    List<_MsMeasure> measures,
    _MsStaffDef? def,
  ) {
    final instrument = def?.instrument;
    final transposition = _transpositionOf(instrument);

    // Ties from MuseScore 2 ids, and beams from BeamMode.
    _resolveLegacyTies(measures);
    _resolveBeams(measures);

    final lines =
        int.tryParse(
          _childText(
                def?.element?.findElements('StaffType').firstOrNull,
                'lines',
              )?.trim() ??
              '',
        ) ??
        (def?.isTablature ?? false ? 6 : 5);

    final result = <Measure>[];
    var running = 0;
    var offset = 0;
    for (final measure in measures) {
      if (measure.index == 0) {
        _addOpeningSigns(measure, def, staffIndex);
      }
      offset += measure.numberOffset;
      int? number;
      if (measure.irregular) {
        number = measure.index == 0 ? 0 : null;
      } else {
        running++;
        number = running + offset;
      }
      final built = _buildMeasure(staffIndex, measure, measures);
      built
        ..number = number
        ..isImplicit = measure.irregular
        ..isIrregular =
            !measure.irregular &&
            measure.hasMeter &&
            measure.length < measure.meter;
      if (measure.index > 0) {
        final previous = measures[measure.index - 1].layoutBreak;
        built.breakBefore = switch (previous) {
          'page' => MeasureBreak.page,
          'line' || 'section' => MeasureBreak.system,
          _ => MeasureBreak.none,
        };
      }
      result.add(built);
    }

    final singleStaffPart =
        def == null || def.partElement.findElements('Staff').length <= 1;
    final names = _partNames(def);
    final tuning = def != null && def.isTablature
        ? _tabTuning(instrument, lines)
        : null;
    return Staff(
      measures: result,
      lineCount: lines.clamp(1, 12),
      name: singleStaffPart ? names.long : null,
      abbreviation: singleStaffPart ? names.short : null,
      transposition: transposition == null
          ? null
          : () {
              final octaves = transposition.chromatic ~/ 12;
              return Transposition(
                chromatic: transposition.chromatic - 12 * octaves,
                diatonic: transposition.diatonic - 7 * octaves,
                octaveChange: octaves,
              );
            }(),
      tabTuning: tuning,
    );
  }

  ({int diatonic, int chromatic})? _transpositionOf(XmlElement? instrument) {
    if (instrument == null) return null;
    final diatonic =
        int.tryParse(_childText(instrument, 'transposeDiatonic') ?? '') ?? 0;
    final chromatic =
        int.tryParse(_childText(instrument, 'transposeChromatic') ?? '') ?? 0;
    if (diatonic == 0 && chromatic == 0) return null;
    if (diatonic.abs() > 70 || chromatic.abs() > 127) {
      _warn('transposition $diatonic/$chromatic is out of range; ignored.');
      return null;
    }
    return (diatonic: diatonic, chromatic: chromatic);
  }

  ({String? long, String? short}) _partNames(_MsStaffDef? def) {
    if (def == null) return (long: null, short: null);
    final instrument = def.instrument;
    String? clean(String? text) {
      final t = text?.trim();
      return t == null || t.isEmpty ? null : t;
    }

    return (
      long: clean(_plainText(instrument?.findElements('longName').firstOrNull)),
      short: clean(
        _plainText(instrument?.findElements('shortName').firstOrNull),
      ),
    );
  }

  TabTuning? _tabTuning(XmlElement? instrument, int lines) {
    final data = instrument?.findElements('StringData').firstOrNull;
    if (data == null) return null;
    final pitches = <int>[
      for (final s in data.findElements('string'))
        ?int.tryParse(s.innerText.trim()),
    ].where((p) => p >= 0 && p < 128).toList();
    if (pitches.isEmpty) return null;
    // StringData lists the strings from the lowest; the model numbers them
    // from the highest.
    final strings = <TabString>[];
    for (var i = 0; i < pitches.length; i++) {
      final midi = pitches[pitches.length - 1 - i];
      final p = PitchUtils.fromMidiNumber(midi);
      strings.add(
        TabString(
          number: i + 1,
          pitchName: p.step,
          octave: p.octave,
          alter: p.alter.round(),
        ),
      );
    }
    return TabTuning(name: 'MuseScore', strings: strings);
  }

  /// The clef a staff opens with when its first bar names none: the staff's
  /// `<defaultClef>`, the instrument's `<clef staff=>`, a tablature or
  /// percussion clef for those staff types, else treble.
  void _addOpeningSigns(_MsMeasure first, _MsStaffDef? def, int staffIndex) {
    final hasClef = first.annotations.any(
      (a) => a.element is Clef && a.onset.isZero,
    );
    if (hasClef) return;
    String? name = _childText(def?.element, 'defaultClef');
    final instrument = def?.instrument;
    if (name == null && instrument != null) {
      for (final clef in instrument.findElements('clef')) {
        final staff = int.tryParse(clef.getAttribute('staff') ?? '1') ?? 1;
        if (staff == (def!.staffInPart + 1)) name = clef.innerText;
      }
    }
    ClefType? type = museScoreClefType(name);
    if (def != null && def.isTablature) {
      type = type == ClefType.tab4 ? ClefType.tab4 : ClefType.tab6;
    } else if (def != null && def.isPercussion && type == null) {
      type = ClefType.percussion;
    }
    // A treble staff is what the model draws when it names no clef, so the
    // default treble clef is left implicit, as MuseScore leaves it.
    if (type == null || type == ClefType.treble) return;
    first.annotations.insert(
      0,
      _MsAnnotation(0, MsTime.zero, Clef(clefType: type), -1),
    );
  }

  void _resolveLegacyTies(List<_MsMeasure> measures) {
    final starts = <String>{};
    for (final m in measures) {
      for (final e in m.events) {
        for (final n in e.notes) {
          starts.addAll(n.legacyTieStarts);
        }
      }
    }
    if (starts.isEmpty) return;
    for (final m in measures) {
      for (final e in m.events) {
        for (final n in e.notes) {
          if (n.legacyTieEnds.any(starts.contains)) n.tieEnd = true;
        }
      }
    }
  }

  /// Beams from `<BeamMode>`: `begin` opens a beam, `mid` continues it, and
  /// the last `mid` of a run closes it when what follows breaks the beam (a
  /// `begin`, a `no`, a rest, the end of the bar). Chords with no mode are
  /// beamed automatically by MuseScore's rules, so a run followed by one
  /// keeps no beam in the model and the layout beams it.
  void _resolveBeams(List<_MsMeasure> measures) {
    for (final measure in measures) {
      final byVoice = <int, List<_MsEvent>>{};
      for (final e in measure.events) {
        if (e.isGrace) continue;
        (byVoice[e.voice] ??= []).add(e);
      }
      for (final events in byVoice.values) {
        for (var i = 0; i < events.length; i++) {
          final mode = events[i].beamMode;
          if (mode == 'begin' || mode == 'begin32' || mode == 'begin64') {
            final run = <_MsEvent>[events[i]];
            var j = i + 1;
            while (j < events.length && events[j].beamMode == 'mid') {
              run.add(events[j]);
              j++;
            }
            final after = j < events.length ? events[j] : null;
            final closed =
                after == null ||
                after.isRest ||
                after.isSpace ||
                after.beamMode == 'begin' ||
                after.beamMode == 'begin32' ||
                after.beamMode == 'begin64' ||
                after.beamMode == 'no' ||
                after.duration.type.value > DurationType.eighth.value;
            if (run.length > 1 && closed) {
              run.first.beamHint = BeamType.start;
              for (var k = 1; k < run.length - 1; k++) {
                run[k].beamHint = BeamType.inner;
              }
              run.last.beamHint = BeamType.end;
            }
          }
        }
      }
    }
  }

  Measure _buildMeasure(
    int staffIndex,
    _MsMeasure measure,
    List<_MsMeasure> measures,
  ) {
    // Repeat flags become the barlines MusicXML would carry.
    if (measure.startRepeat) {
      measure.annotations.removeWhere(
        (a) =>
            a.onset.isZero &&
            a.element is Barline &&
            (a.element as Barline).type == BarlineType.repeatForward,
      );
      measure.annotate(
        0,
        MsTime.zero,
        Barline(type: BarlineType.repeatForward),
      );
    }
    if (measure.endRepeat) {
      measure.annotations.removeWhere(
        (a) => a.element is Barline && a.onset >= measure.length,
      );
      measure.annotate(
        0,
        measure.length,
        Barline(type: BarlineType.repeatBackward),
      );
    } else if (measure.index == measures.length - 1 &&
        !measure.hasClosingBarline &&
        !measure.annotations.any(
          (a) => a.element is Barline && a.onset >= measure.length,
        )) {
      // MuseScore 4 leaves the closing barline of the score implicit.
      measure.annotate(0, measure.length, Barline(type: BarlineType.final_));
    }

    final voices = <int>{for (final e in measure.events) e.voice}.toList()
      ..sort();
    final lowest = voices.isEmpty ? 0 : voices.first;
    for (final a in measure.annotations) {
      if (!voices.contains(a.voice)) a.voice = lowest;
    }
    _placeChordSymbols(measure);
    final annotations = List<_MsAnnotation>.of(measure.annotations)
      ..sort((a, b) {
        final t = a.onset.compareTo(b.onset);
        return t != 0 ? t : a.sequence.compareTo(b.sequence);
      });

    List<MusicalElement> voiceElements(int voice) {
      final events = measure.events.where((e) => e.voice == voice).toList();
      final pending = annotations.where((a) => a.voice == voice).toList();
      return _assembleVoice(voice, events, pending);
    }

    if (voices.isEmpty || (voices.length == 1 && voices.single == 0)) {
      final m = Measure();
      m.elements.addAll(voiceElements(0));
      return m;
    }
    final m = MultiVoiceMeasure();
    for (final voice in voices) {
      var elements = voiceElements(voice);
      if (voice == voices.first) {
        var lead = 0;
        while (lead < elements.length && _isSystemElement(elements[lead])) {
          lead++;
        }
        m.elements.addAll(elements.sublist(0, lead));
        elements = elements.sublist(lead);
      }
      m.addVoice(Voice(number: voice + 1, elements: elements));
    }
    return m;
  }

  /// Interleaves one voice's events and annotations: an annotation goes in
  /// front of the first event at or after its onset, and inside a tuplet only
  /// once the tuplet has begun (as the MusicXML importer places directions).
  List<MusicalElement> _assembleVoice(
    int voice,
    List<_MsEvent> events,
    List<_MsAnnotation> annotations,
  ) {
    final root = <MusicalElement>[];
    // Open tuplet containers, outermost first, with their specs.
    final stack = <({_MsTupletSpec spec, List<MusicalElement> elements})>[];
    var next = 0;

    List<MusicalElement> current() =>
        stack.isEmpty ? root : stack.last.elements;

    void closeTo(int depth) {
      while (stack.length > depth) {
        final top = stack.removeLast();
        final tuplet = Tuplet(
          actualNotes: top.spec.actual,
          normalNotes: top.spec.normal,
          elements: top.elements,
          bracketConfig: top.spec.bracket,
          numberConfig: top.spec.number,
        );
        current().add(tuplet);
      }
    }

    for (final event in events) {
      // Tuplets this event is in, compared with the open ones.
      var common = 0;
      while (common < stack.length &&
          common < event.tuplets.length &&
          identical(stack[common].spec, event.tuplets[common])) {
        common++;
      }
      closeTo(common);
      while (next < annotations.length &&
          annotations[next].onset <= event.onset) {
        current().add(annotations[next].element);
        next++;
      }
      for (var i = common; i < event.tuplets.length; i++) {
        stack.add((spec: event.tuplets[i], elements: <MusicalElement>[]));
      }
      current().add(_eventElement(event, voice + 1));
    }
    closeTo(0);
    while (next < annotations.length) {
      root.add(annotations[next].element);
      next++;
    }
    return root;
  }

  MusicalElement _eventElement(_MsEvent event, int voice) {
    if (event.isSpace) return Space(duration: event.duration);
    if (event.isRest) {
      return Rest(duration: event.duration, ornaments: event.ornaments);
    }
    final lyrics = List.of(event.lyrics)
      ..sort((a, b) => a.verse.compareTo(b.verse));
    final syllables = lyrics.isEmpty
        ? null
        : [for (final l in lyrics) l.syllable];
    final slurEvents = <SlurEvent>[
      for (final s in event.slurs.where((s) => !s.isStart))
        SlurEvent(number: s.number ?? 1, type: SlurType.end),
      for (final s in event.slurs.where((s) => s.isStart))
        SlurEvent(number: s.number ?? 1, type: SlurType.start),
    ];
    final slur = slurEvents.isEmpty ? null : slurEvents.last.type;

    Note note(_MsNoteSpec spec, {required bool first}) => Note(
      pitch: spec.pitch,
      duration: event.duration,
      beam: first ? event.beamHint : null,
      articulations: first ? event.articulations : const [],
      tie: spec.tie,
      slur: first ? slur : null,
      slurs: first ? slurEvents : const [],
      ornaments: first ? event.ornaments : const [],
      voice: voice,
      tremoloStrokes: event.tremolo,
      isGraceNote: event.isGrace,
      syllables: first ? syllables : null,
      accidentalParenthesis: spec.parenthesis,
      crossStaffMove: event.staffMove,
      tabFret: spec.fret,
      tabString: spec.string,
    );

    if (event.notes.length == 1) return note(event.notes.single, first: true);
    final notes = [
      for (var i = 0; i < event.notes.length; i++)
        note(event.notes[i], first: i == 0),
    ];
    return Chord(
      notes: notes,
      duration: event.duration,
      articulations: event.articulations,
      tie: notes.first.tie,
      slur: slur,
      beam: event.beamHint,
      ornaments: event.ornaments,
      voice: voice,
    );
  }

  // -------------------------------------------------------------- groups

  /// Staff groups: a bracket spanning several parts groups their staves;
  /// otherwise each part is a group, braced when it has several staves (a
  /// piano), as the MusicXML importer groups parts.
  List<StaffGroup> _groups(List<_MsStaffDef> defs, List<Staff> staves) {
    final groups = <StaffGroup>[];
    var i = 0;
    while (i < staves.length) {
      final def = i < defs.length ? defs[i] : null;
      if (def == null) {
        groups.add(StaffGroup(staves: [staves[i]]));
        i++;
        continue;
      }
      // The outermost bracket starting on this staff.
      XmlElement? bracket;
      for (final b in def.element?.findElements('bracket') ?? <XmlElement>[]) {
        final col = int.tryParse(b.getAttribute('col') ?? '0') ?? 0;
        if (col == 0) bracket = b;
      }
      final span = int.tryParse(bracket?.getAttribute('span') ?? '') ?? 0;
      final type = museScoreBracketType(
        int.tryParse(bracket?.getAttribute('type') ?? ''),
      );
      final partStaves = def.partElement.findElements('Staff').length;
      final barSpan = int.tryParse(
        _childText(def.element, 'barLineSpan')?.trim() ?? '',
      );
      final end = (i + (span > 1 ? span : 1)).clamp(i + 1, staves.length);
      final coversParts =
          span > 1 && end - 1 < defs.length && defs[end - 1].part != def.part;
      if (coversParts && type != BracketType.none) {
        groups.add(
          StaffGroup(
            staves: staves.sublist(i, end),
            bracket: type,
            connectBarlines: (barSpan ?? 0) > 0,
          ),
        );
        i = end;
        continue;
      }
      if (partStaves > 1 && def.staffInPart == 0) {
        final count = partStaves.clamp(1, staves.length - i);
        final names = _partNames(def);
        groups.add(
          StaffGroup(
            staves: staves.sublist(i, i + count),
            bracket: span > 1 ? type : BracketType.brace,
            name: names.long,
            abbreviation: names.short,
          ),
        );
        i += count;
        continue;
      }
      groups.add(StaffGroup(staves: [staves[i]]));
      i++;
    }
    return groups;
  }
}
