// lib/src/parsers/mei_exporter.dart
// MEI 5.1 (CMN) export of the Notemus model.

import 'package:xml/xml.dart';

import '../../core/core.dart';

/// Writes the Notemus model as MEI 5.1, common music notation.
///
/// The output validates against the official `mei-all.rng` of MEI 5.1, and
/// `MEIParser.scoreFromMei` reads it back to the same model (see
/// [MeiExporter.notExported] for what does not survive). It is the MEI
/// counterpart of `MusicXMLParser.scoreToMusicXML`.
///
/// ```dart
/// final mei = MeiExporter.scoreToMei(score);
/// final back = MEIParser.scoreFromMei(mei);
/// ```
///
/// ## Encoding choices
///
/// * Events (`<note>`, `<rest>`, `<chord>`, `<space>`) go in `<layer>`s, one
///   per [Voice]; `<beam>` and `<tuplet>` are containers.
/// * Everything the model keeps *between* events (dynamics, hairpins, text,
///   tempo, repeat marks, breath marks, caesuras, octave lines, harmony,
///   figured bass) is a control event of the `<measure>`, anchored with
///   `@startid` to the event it precedes. A control event with no event after
///   it in its layer is anchored with `@tstamp` at the end of the bar. The
///   importer puts each one back in front of the same event.
/// * Ornaments and fermatas are control events anchored to the note, rest or
///   chord that carries them; slurs are `<slur>` control events (crossing
///   barlines when they do); ties are `@tie`.
/// * The opening clef, key and meter of each staff live in its `<staffDef>`;
///   a change at the start of a later bar is a `<scoreDef>` before that bar,
///   and a change in the middle of a bar is a `<clef>`/`<keySig>`/`<meterSig>`
///   in the layer.
/// * Volta brackets become `<ending>` elements around their bars.
class MeiExporter {
  MeiExporter._();

  /// The MEI version written in `@meiversion`.
  static const String meiVersion = '5.1';

  /// What the model can hold and this exporter does not write, or writes in a
  /// form the importer reads back differently. Kept in sync with the code and
  /// with the README conformance section.
  static const List<String> notExported = <String>[
    'Note.alternatePitch, Ornament.text and Ornament.alternatePitch',
    'Note.dynamicElement and Chord.dynamic: written as <dynam>, read back as '
        'a Dynamic element before the note',
    'Note.techniques: written as <dir> text, read back as MusicText',
    'MetronomeMark: written as <tempo>, read back as TempoMark (without '
        'secondBeatUnit)',
    'MusicText font family, size and bold/italic flags on rehearsal marks '
        'and chord symbols',
    'ArticulationType.legato, thumb and halfStopped: written as <artic @type>, '
        'which other MEI tools ignore',
    'ArticulationType.marcato: written as "marc", read back as strongAccent',
    'Tuplet bracket and number configuration, and nested tuplets (the inner '
        'tuplet is flattened by the importer)',
    'Hairpin and octave-line ends: the model keeps only the start, so the '
        'end is written at the next dynamic or at the end of the bar',
    'Volta continuation markers: a bar inside an ending that is not its '
        'first bar carries no VoltaBracket after import',
    'Clef.staffPosition, ClefType.percussion2 (written as perc)',
    'Measure.isImplicit on a bar after the first that has no number: MEI '
        'has no "uncounted" flag, so it comes back as an irregular bar',
    'KeySignature.previousCount (cancellation naturals)',
    'TimeSignature.isFreeTime',
    'Voice.name, forcedStemDirection, horizontalOffset and color',
    'Measure.autoBeaming, beamingMode and manualBeamGroups',
    'Score.metadata, pageLayout and scoreDefinition',
    'Line, Cluster, AdvancedSlur, Beam, Articulation and Ornament elements '
        'standing on their own in a measure',
    'Mensural (MensuralNote, MensuralRest, Ligature, Mensur, ProportMark), '
        'neume (Neume, NeumeDivision) and tablature-only (TabNote, TabGrp, '
        'TabDurSym) elements: written in the layer (pitches, durations, '
        'signs, divisions, string and fret), but not read back by the '
        'importer; MensuralNote.headShape, MensuralRest.lines and the '
        'NeumeComponent details other than pitch and form are not written',
  ];

  /// Writes a whole [Score]: every staff of every group, the group brackets
  /// and labels, and the header (from [Score.meiHeader] when there is one,
  /// otherwise from the title, subtitle, composer, arranger and copyright).
  ///
  /// Pass [warnings] to receive a line for each element that could not be
  /// written.
  static String scoreToMei(Score score, {List<String>? warnings}) =>
      _MeiWriter(score, warnings).write();

  /// Writes a single [Staff] as a one-staff score.
  static String staffToMei(Staff staff, {List<String>? warnings}) =>
      scoreToMei(Score.singleStaff(staff), warnings: warnings);
}

XmlElement _el(
  String name, [
  Map<String, String?> attributes = const {},
  List<XmlNode> children = const [],
]) {
  // XmlElement.tag and setAttribute take plain names in package:xml 6 and 7
  // alike; XmlName's own constructors changed between the two.
  final element = XmlElement.tag(name, children: children);
  for (final entry in attributes.entries) {
    final value = entry.value;
    if (value != null) element.setAttribute(entry.key, value);
  }
  return element;
}

const String _meiNamespace = 'http://www.music-encoding.org/ns/mei';

/// MEI `@dur` for a [DurationType].
String meiDurationToken(DurationType type) => switch (type) {
  DurationType.maxima => 'maxima',
  DurationType.long => 'long',
  DurationType.breve => 'breve',
  DurationType.whole => '1',
  DurationType.half => '2',
  DurationType.quarter => '4',
  DurationType.eighth => '8',
  DurationType.sixteenth => '16',
  DurationType.thirtySecond => '32',
  DurationType.sixtyFourth => '64',
  DurationType.oneHundredTwentyEighth => '128',
  DurationType.twoHundredFiftySixth => '256',
  DurationType.fiveHundredTwelfth => '512',
  DurationType.thousandTwentyFourth => '1024',
  DurationType.twoThousandFortyEighth => '2048',
};

/// MEI written accidental (`data.ACCIDENTAL.WRITTEN`) for an [AccidentalType],
/// or null when MEI has no token for it.
String? meiWrittenAccidToken(AccidentalType type) => switch (type) {
  AccidentalType.natural => 'n',
  AccidentalType.sharp => 's',
  AccidentalType.flat => 'f',
  AccidentalType.doubleSharp => 'x',
  AccidentalType.doubleFlat => 'ff',
  AccidentalType.tripleSharp => 'ts',
  AccidentalType.tripleFlat => 'tf',
  AccidentalType.quarterToneSharp => '1qs',
  AccidentalType.quarterToneFlat => '1qf',
  AccidentalType.threeQuarterToneSharp => '3qs',
  AccidentalType.threeQuarterToneFlat => '3qf',
  _ => null,
};

/// MEI gestural accidental (`data.ACCIDENTAL.GESTURAL`) for an alteration in
/// semitones, or null when MEI has no token for it.
String? meiGesturalAccidToken(double alter) {
  final tokens = <double, String>{
    0.0: 'n',
    1.0: 's',
    -1.0: 'f',
    2.0: 'ss',
    -2.0: 'ff',
    3.0: 'ts',
    -3.0: 'tf',
  };
  for (final entry in tokens.entries) {
    if ((entry.key - alter).abs() < 1e-6) return entry.value;
  }
  return null;
}

/// MEI `@artic` token for an [ArticulationType], or null when MEI has none.
String? meiArticToken(ArticulationType type) => switch (type) {
  ArticulationType.staccato => 'stacc',
  ArticulationType.staccatissimo => 'stacciss',
  ArticulationType.accent => 'acc',
  ArticulationType.strongAccent => 'marc',
  ArticulationType.marcato => 'marc',
  ArticulationType.tenuto => 'ten',
  ArticulationType.portato => 'ten stacc',
  ArticulationType.upBow => 'upbow',
  ArticulationType.downBow => 'dnbow',
  ArticulationType.harmonics => 'harm',
  ArticulationType.pizzicato => 'lhpizz',
  ArticulationType.snap => 'snap',
  ArticulationType.stopped => 'stop',
  ArticulationType.open => 'open',
  ArticulationType.legato ||
  ArticulationType.thumb ||
  ArticulationType.halfStopped => null,
};

/// Ornaments that MEI writes as articulations.
String? meiOrnamentArticToken(OrnamentType type) => switch (type) {
  OrnamentType.scoop => 'scoop',
  OrnamentType.fall => 'fall',
  OrnamentType.doit => 'doit',
  OrnamentType.plop => 'plop',
  OrnamentType.bend => 'bend',
  OrnamentType.shake => 'shake',
  OrnamentType.doubleTongue => 'dbltongue',
  OrnamentType.tripleTongue => 'trpltongue',
  _ => null,
};

/// MEI `@dis`/`@dis.place` of an octave displacement.
({int dis, String place}) _octaveDis(OctaveType type) => switch (type) {
  OctaveType.va8 => (dis: 8, place: 'above'),
  OctaveType.vb8 => (dis: 8, place: 'below'),
  OctaveType.va15 => (dis: 15, place: 'above'),
  OctaveType.vb15 => (dis: 15, place: 'below'),
  OctaveType.va22 => (dis: 22, place: 'above'),
  OctaveType.vb22 => (dis: 22, place: 'below'),
};

/// Shape, line and octave displacement of a clef, as MEI spells them.
({String shape, int? line, int? dis, String? place}) meiClefParts(
  ClefType type,
) => switch (type) {
  ClefType.treble => (shape: 'G', line: 2, dis: null, place: null),
  ClefType.treble8va => (shape: 'G', line: 2, dis: 8, place: 'above'),
  ClefType.treble8vb => (shape: 'G', line: 2, dis: 8, place: 'below'),
  ClefType.treble15ma => (shape: 'G', line: 2, dis: 15, place: 'above'),
  ClefType.treble15mb => (shape: 'G', line: 2, dis: 15, place: 'below'),
  ClefType.bass => (shape: 'F', line: 4, dis: null, place: null),
  ClefType.bassThirdLine => (shape: 'F', line: 3, dis: null, place: null),
  ClefType.bass8va => (shape: 'F', line: 4, dis: 8, place: 'above'),
  ClefType.bass8vb => (shape: 'F', line: 4, dis: 8, place: 'below'),
  ClefType.bass15ma => (shape: 'F', line: 4, dis: 15, place: 'above'),
  ClefType.bass15mb => (shape: 'F', line: 4, dis: 15, place: 'below'),
  ClefType.soprano => (shape: 'C', line: 1, dis: null, place: null),
  ClefType.mezzoSoprano => (shape: 'C', line: 2, dis: null, place: null),
  ClefType.alto => (shape: 'C', line: 3, dis: null, place: null),
  ClefType.tenor => (shape: 'C', line: 4, dis: null, place: null),
  ClefType.baritone => (shape: 'C', line: 5, dis: null, place: null),
  ClefType.c8vb => (shape: 'C', line: 4, dis: 8, place: 'below'),
  ClefType.percussion ||
  ClefType.percussion2 => (shape: 'perc', line: null, dis: null, place: null),
  ClefType.tab6 ||
  ClefType.tab4 => (shape: 'TAB', line: null, dis: null, place: null),
};

String _keySigToken(int count) =>
    count == 0 ? '0' : (count > 0 ? '${count}s' : '${-count}f');

String? _keyModeToken(KeyMode? mode) =>
    mode == null || mode == KeyMode.none ? null : mode.name;

String _meterCount(TimeSignature ts) {
  final groups = ts.additiveGroups;
  if (groups != null && groups.length > 1) {
    return groups.map((g) => g.numerator).join('+');
  }
  return '${ts.numerator}';
}

String? _meterSym(TimeSignature ts) {
  if (!ts.displayCommonTimeSignatureGlyphs) return null;
  if (ts.numerator == 4 && ts.denominator == 4) return 'common';
  if (ts.numerator == 2 && ts.denominator == 2) return 'cut';
  return null;
}

String _bracketSymbol(BracketType bracket) => switch (bracket) {
  BracketType.brace => 'brace',
  BracketType.bracket => 'bracket',
  BracketType.line => 'line',
  BracketType.none => 'none',
};

String? _barlineToken(BarlineType type) => switch (type) {
  BarlineType.single => 'single',
  BarlineType.double || BarlineType.lightLight => 'dbl',
  BarlineType.final_ || BarlineType.lightHeavy => 'end',
  BarlineType.repeatForward => 'rptstart',
  BarlineType.repeatBackward => 'rptend',
  BarlineType.repeatBoth => 'rptboth',
  BarlineType.dashed => 'dashed',
  BarlineType.heavy => 'heavy',
  BarlineType.heavyHeavy => 'dblheavy',
  BarlineType.none => 'invis',
  BarlineType.heavyLight || BarlineType.tick || BarlineType.short_ => null,
};

String _fmt(double value) {
  final rounded = (value * 1e6).roundToDouble() / 1e6;
  if (rounded == rounded.truncateToDouble()) return '${rounded.toInt()}';
  return rounded.toString();
}

bool _isEvent(MusicalElement e) =>
    e is Note || e is Rest || e is Chord || e is Space;

bool _isSystem(MusicalElement e) =>
    e is Clef || e is KeySignature || e is TimeSignature;

/// Notated (sounding) length of an element, in whole notes.
double _length(MusicalElement e, double scale) {
  if (e is Note) return e.isGraceNote ? 0 : e.duration.realValue * scale;
  if (e is Chord) {
    final grace = e.notes.isNotEmpty && e.notes.every((n) => n.isGraceNote);
    return grace ? 0 : e.duration.realValue * scale;
  }
  if (e is Rest) return e.duration.realValue * scale;
  if (e is Space) return e.duration.realValue * scale;
  if (e is Tuplet) {
    final inner = scale * e.normalNotes / e.actualNotes;
    var sum = 0.0;
    for (final child in e.elements) {
      sum += _length(child, inner);
    }
    return sum;
  }
  return 0;
}

/// One voice of one measure of one staff, flattened for anchoring.
class _VoiceLine {
  _VoiceLine(this.number, this.elements);

  final int number;
  final List<MusicalElement> elements;

  /// Events in document order (descending into tuplets), with onsets.
  final List<({MusicalElement event, double onset})> events = [];

  /// Total length of the voice, in whole notes.
  double length = 0;
}

class _MeiWriter {
  _MeiWriter(this.score, this.warnings);

  final Score score;
  final List<String>? warnings;

  final Map<Object, String> _ids = Map<Object, String>.identity();
  final Set<String> _usedIds = <String>{};
  int _nextId = 0;

  late final List<Staff> _staves = [
    for (final group in score.staffGroups) ...group.staves,
  ];

  void _warn(String message) => warnings?.add(message);

  String _id(Object element, {String prefix = 'e'}) {
    final existing = _ids[element];
    if (existing != null) return existing;
    String? candidate;
    if (element is MusicalElement) {
      final own = element.xmlId;
      if (own != null &&
          RegExp(r'^[A-Za-z_][A-Za-z0-9_.\-]*$').hasMatch(own) &&
          !_usedIds.contains(own)) {
        candidate = own;
      }
    }
    while (candidate == null || _usedIds.contains(candidate)) {
      candidate = '$prefix${(++_nextId).toRadixString(36)}';
    }
    _usedIds.add(candidate);
    _ids[element] = candidate;
    return candidate;
  }

  String write() {
    final root = _el(
      'mei',
      {'meiversion': MeiExporter.meiVersion},
      [
        _header(),
        _el('music', {}, [
          _el('body', {}, [
            _el('mdiv', {}, [_score()]),
          ]),
        ]),
      ],
    );
    root.setAttribute('xmlns', _meiNamespace);
    final document = XmlDocument([
      XmlProcessing('xml', 'version="1.0" encoding="UTF-8"'),
      root,
    ]);
    // Text keeps its own spacing: pretty printing would collapse the line
    // breaks and double spaces of labels, lyrics and directions.
    return document.toXmlString(
      pretty: true,
      indent: '  ',
      preserveWhitespace: (node) => node.children.any(
        (child) => child is XmlText && child.value.trim().isNotEmpty,
      ),
    );
  }

  // ---------------------------------------------------------------- header

  XmlElement _header() {
    final header = score.meiHeader;
    final fileDesc = header?.fileDescription;
    final title = (fileDesc?.title.isNotEmpty ?? false)
        ? fileDesc!.title
        : (score.title ?? '');
    final subtitle = fileDesc?.subtitle ?? score.subtitle;

    final contributors = <Contributor>[
      ...?fileDesc?.contributors.where(
        (c) => c.role == ResponsibilityRole.composer,
      ),
      ...?fileDesc?.contributors.where(
        (c) => c.role != ResponsibilityRole.composer,
      ),
      if (fileDesc == null && score.composer != null)
        Contributor(name: score.composer!, role: ResponsibilityRole.composer),
      if (fileDesc == null && score.arranger != null)
        Contributor(name: score.arranger!, role: ResponsibilityRole.arranger),
      if (score.lyricist != null &&
          !(fileDesc?.contributors.any(
                (c) =>
                    (c.role == ResponsibilityRole.lyricist ||
                        c.role == ResponsibilityRole.librettist) &&
                    c.name == score.lyricist,
              ) ??
              false))
        Contributor(name: score.lyricist!, role: ResponsibilityRole.lyricist),
    ];
    if (fileDesc != null &&
        score.composer != null &&
        !contributors.any(
          (c) =>
              c.role == ResponsibilityRole.composer && c.name == score.composer,
        )) {
      contributors.insert(
        0,
        Contributor(name: score.composer!, role: ResponsibilityRole.composer),
      );
    }

    XmlElement person(Contributor c, String name) => _el(
      name,
      {
        'auth.uri': c.identifier != null && c.identifier!.contains(':')
            ? c.identifier
            : null,
      },
      [XmlText(c.name)],
    );

    const dedicated = <ResponsibilityRole, String>{
      ResponsibilityRole.composer: 'composer',
      ResponsibilityRole.arranger: 'arranger',
      ResponsibilityRole.editor: 'editor',
      ResponsibilityRole.lyricist: 'lyricist',
      ResponsibilityRole.librettist: 'librettist',
      ResponsibilityRole.funder: 'funder',
    };
    final others = contributors
        .where((c) => !dedicated.containsKey(c.role))
        .toList();

    final titleStmt = _el('titleStmt', {}, [
      _el('title', {}, [XmlText(title)]),
      if (subtitle != null)
        _el('title', {'type': 'subtitle'}, [XmlText(subtitle)]),
      // Role by role, in the order the importer reads them back.
      for (final role in dedicated.keys)
        for (final c in contributors)
          if (c.role == role) person(c, dedicated[role]!),
      if (others.isNotEmpty)
        _el('respStmt', {}, [
          for (final c in others)
            _el('persName', {'role': c.role.name}, [XmlText(c.name)]),
        ]),
    ]);

    final publication = fileDesc?.publication;
    final availability = publication?.availability ?? score.copyright;
    final pubStmt = _el('pubStmt', {}, [
      if (publication?.publisher != null)
        _el('publisher', {}, [XmlText(publication!.publisher!)]),
      if (publication?.place != null)
        _el('pubPlace', {}, [XmlText(publication!.place!)]),
      if (publication?.date != null)
        _el('date', {}, [XmlText(publication!.date!)]),
      if (availability != null)
        _el('availability', {}, [
          _el('useRestrict', {}, [XmlText(availability)]),
        ]),
    ]);

    final sources = fileDesc?.sources ?? const <SourceDescription>[];
    final sourceDesc = sources.isEmpty
        ? null
        : _el('sourceDesc', {}, [
            for (final s in sources)
              _el('source', {}, [
                _el('bibl', {}, [
                  if (s.title != null) _el('title', {}, [XmlText(s.title!)]),
                  if (s.composer != null)
                    _el('composer', {}, [XmlText(s.composer!)]),
                  if (s.publisher != null)
                    _el('publisher', {}, [XmlText(s.publisher!)]),
                  if (s.date != null) _el('date', {}, [XmlText(s.date!)]),
                  if (s.identifier != null)
                    _el('identifier', {}, [XmlText(s.identifier!)]),
                ]),
              ]),
          ]);

    final encoding = header?.encodingDescription;
    final applications = <String>[
      ...?encoding?.applications,
      if (!(encoding?.applications.contains('Notemus') ?? false)) 'Notemus',
    ];
    final encodingDesc = _el('encodingDesc', {}, [
      _el('appInfo', {}, [
        for (final app in applications)
          _el('application', {}, [
            _el('name', {}, [XmlText(app)]),
          ]),
      ]),
      if (encoding?.editorialPrinciples != null)
        _el('editorialDecl', {}, [
          _el('p', {}, [XmlText(encoding!.editorialPrinciples!)]),
        ]),
    ]);

    final works = header?.workList?.works ?? const <WorkInfo>[];
    final workList = works.isEmpty
        ? null
        : _el('workList', {}, [
            for (final w in works)
              _el('work', {}, [
                _el('title', {}, [XmlText(w.title ?? '')]),
                if (w.composer != null)
                  _el('composer', {}, [XmlText(w.composer!)]),
                if (w.key != null) _el('key', {}, [XmlText(w.key!)]),
                if (w.tempo != null) _el('tempo', {}, [XmlText(w.tempo!)]),
                if (w.meter != null) _el('meter', {}, [XmlText(w.meter!)]),
                if (w.date != null)
                  _el('creation', {}, [
                    _el('date', {}, [XmlText(w.date!)]),
                  ]),
                if (w.genre != null)
                  _el('classification', {}, [
                    _el('termList', {}, [
                      _el('term', {}, [XmlText(w.genre!)]),
                    ]),
                  ]),
              ]),
          ]);

    final revisions =
        header?.revisionDescription?.entries ?? const <RevisionEntry>[];
    final revisionDesc = revisions.isEmpty
        ? null
        : _el('revisionDesc', {}, [
            for (final r in revisions)
              _el(
                'change',
                {
                  'isodate':
                      RegExp(r'^\d{4}(-\d{2}(-\d{2})?)?$').hasMatch(r.date)
                      ? r.date
                      : null,
                  'n': r.version,
                },
                [
                  if (r.author != null)
                    _el('respStmt', {}, [
                      _el('persName', {}, [XmlText(r.author!)]),
                    ]),
                  _el('changeDesc', {}, [
                    _el('p', {}, [XmlText(r.description)]),
                  ]),
                ],
              ),
          ]);

    return _el('meiHead', {}, [
      _el('fileDesc', {}, [titleStmt, pubStmt, ?sourceDesc]),
      encodingDesc,
      ?workList,
      ?revisionDesc,
    ]);
  }

  // ----------------------------------------------------------------- score

  /// The voices of [measure], each as an ordered element list. The measure's
  /// own elements of a [MultiVoiceMeasure] (its opening clef/key/meter) lead
  /// the lowest voice, which is where the importer hoists them from.
  List<_VoiceLine> _voicesOf(Measure measure) {
    if (measure is MultiVoiceMeasure && measure.voices.isNotEmpty) {
      final voices = measure.sortedVoices;
      return [
        for (var i = 0; i < voices.length; i++)
          _VoiceLine(voices[i].number, [
            if (i == 0) ...measure.elements,
            ...voices[i].elements,
          ]),
      ];
    }
    return [_VoiceLine(1, List<MusicalElement>.of(measure.elements))];
  }

  void _computeEvents(_VoiceLine line) {
    var onset = 0.0;
    void walk(List<MusicalElement> elements, double scale) {
      for (final e in elements) {
        if (e is Tuplet) {
          walk(e.elements, scale * e.normalNotes / e.actualNotes);
        } else if (_isEvent(e)) {
          line.events.add((event: e, onset: onset));
          onset += _length(e, scale);
        }
      }
    }

    walk(line.elements, 1.0);
    line.length = onset;
  }

  XmlElement _score() {
    final measureCount = _staves.fold<int>(
      0,
      (m, s) => s.measures.length > m ? s.measures.length : m,
    );
    // voices[staff][measure]
    final voices = <List<List<_VoiceLine>>>[
      for (final staff in _staves)
        [
          for (final measure in staff.measures)
            _voicesOf(measure)..forEach(_computeEvents),
        ],
    ];

    // Ids of every event and chord tone, so control events can point at them.
    for (final staffVoices in voices) {
      for (final measureVoices in staffVoices) {
        for (final line in measureVoices) {
          for (final ev in line.events) {
            _id(ev.event);
            final e = ev.event;
            if (e is Chord) e.notes.forEach(_id);
          }
        }
      }
    }

    final scoreDefElement = _scoreDef(voices);
    final section = _el('section');
    final slurs = _pairSlurs(voices);

    XmlElement? openEnding;
    var openEndingNumber = -1;
    for (var m = 0; m < measureCount; m++) {
      // An explicit system or page break before the bar (Measure.breakBefore)
      // is an <sb/> or <pb/> in front of it.
      if (m > 0) {
        var breakBefore = MeasureBreak.none;
        for (final staff in _staves) {
          if (m < staff.measures.length &&
              staff.measures[m].breakBefore.index > breakBefore.index) {
            breakBefore = staff.measures[m].breakBefore;
          }
        }
        if (breakBefore != MeasureBreak.none) {
          final mark = _el(breakBefore == MeasureBreak.page ? 'pb' : 'sb');
          if (openEnding != null) {
            openEnding.children.add(mark);
          } else {
            section.children.add(mark);
          }
        }
      }
      // A clef/key/meter that opens a later bar is a <scoreDef> before it.
      if (m > 0) {
        final change = _changeScoreDef(voices, m);
        if (change != null) {
          if (openEnding != null) {
            openEnding.children.add(change);
          } else {
            section.children.add(change);
          }
        }
      }

      final measureElement = _measure(voices, m, slurs);

      final volta = _voltaOf(m);
      if (volta != null &&
          !(openEnding != null &&
              volta.number == openEndingNumber &&
              !volta.hasOpenEnd &&
              _endingCanContinue(m))) {
        openEnding = _el('ending', {
          'n': '${volta.number}',
          'label': volta.label,
        });
        openEndingNumber = volta.number;
        section.children.add(openEnding);
      } else if (volta == null &&
          openEnding != null &&
          !_endingCanContinue(m)) {
        openEnding = null;
      }

      if (openEnding != null) {
        openEnding.children.add(measureElement);
        if (_closesEnding(m)) openEnding = null;
      } else {
        section.children.add(measureElement);
      }
    }

    return _el('score', {}, [scoreDefElement, section]);
  }

  VoltaBracket? _voltaOf(int m) {
    for (final staff in _staves) {
      if (m >= staff.measures.length) continue;
      for (final e in _allElements(staff.measures[m])) {
        if (e is VoltaBracket) return e;
      }
    }
    return null;
  }

  Iterable<MusicalElement> _allElements(Measure measure) sync* {
    yield* measure.elements;
    if (measure is MultiVoiceMeasure) {
      for (final v in measure.sortedVoices) {
        yield* v.elements;
      }
    }
  }

  Barline? _lastBarline(int m) {
    for (final staff in _staves) {
      if (m >= staff.measures.length) continue;
      final elements = _allElements(staff.measures[m]).toList();
      for (var i = elements.length - 1; i >= 0; i--) {
        final e = elements[i];
        if (e is Barline) return e;
        if (_isEvent(e) || e is Tuplet) break;
      }
    }
    return null;
  }

  /// An ending ends at the bar that closes a repeat, at a bar that starts the
  /// next ending, or at a bar marked as the stop of the same ending.
  bool _closesEnding(int m) {
    final barline = _lastBarline(m);
    return barline != null &&
        (barline.type == BarlineType.repeatBackward ||
            barline.type == BarlineType.repeatBoth ||
            barline.type == BarlineType.final_ ||
            barline.type == BarlineType.lightHeavy);
  }

  /// Whether bar [m] can still belong to the ending opened before it: only
  /// when a later bar closes it before any other ending starts, which is what
  /// a repeat barline or a "stop" bracket of the same number says.
  bool _endingCanContinue(int m) {
    final measureCount = _staves.fold<int>(
      0,
      (x, s) => s.measures.length > x ? s.measures.length : x,
    );
    for (var j = m; j < measureCount && j < m + 8; j++) {
      final volta = _voltaOf(j);
      if (j > m && volta != null) return false;
      if (volta != null && j == m && volta.hasOpenEnd) return false;
      if (volta != null && !volta.hasOpenEnd && j == m) return true;
      if (_closesEnding(j)) return true;
    }
    return false;
  }

  // ------------------------------------------------------------- scoreDef

  /// The opening clef/key/meter run of bar [m] of [staffIndex].
  List<MusicalElement> _leadingSystem(List<_VoiceLine> lines) {
    if (lines.isEmpty) return const [];
    final result = <MusicalElement>[];
    final seen = <Type>{};
    for (final e in lines.first.elements) {
      if (!_isSystem(e) || seen.contains(e.runtimeType)) break;
      seen.add(e.runtimeType);
      result.add(e);
    }
    return result;
  }

  Map<String, String?> _staffDefAttributes(
    List<MusicalElement> system,
    Staff? staff,
  ) {
    final attributes = <String, String?>{};
    for (final e in system) {
      if (e is Clef) {
        final parts = meiClefParts(e.actualClefType);
        attributes['clef.shape'] = parts.shape;
        attributes['clef.line'] = parts.line?.toString();
        attributes['clef.dis'] = parts.dis?.toString();
        attributes['clef.dis.place'] = parts.place;
      } else if (e is KeySignature) {
        attributes['keysig'] = _keySigToken(e.count);
        attributes['key.mode'] = _keyModeToken(e.mode);
      } else if (e is TimeSignature) {
        if (!e.isFreeTime) {
          attributes['meter.count'] = _meterCount(e);
          attributes['meter.unit'] = '${e.denominator}';
          attributes['meter.sym'] = _meterSym(e);
        }
      }
    }
    return attributes;
  }

  XmlElement _scoreDef(List<List<List<_VoiceLine>>> voices) {
    XmlElement staffDef(int index) {
      final staff = _staves[index];
      final first = voices[index].isEmpty
          ? const <MusicalElement>[]
          : _leadingSystem(voices[index].first);
      final transposition = staff.transposition;
      return _el(
        'staffDef',
        {
          'n': '${index + 1}',
          'lines': '${staff.lineCount}',
          ..._staffDefAttributes(first, staff),
          if (transposition != null && !transposition.isConcertPitch) ...{
            'trans.semi': '${transposition.semitones}',
            'trans.diat':
                '${transposition.diatonic + 7 * transposition.octaveChange}',
          },
        },
        [
          if (staff.name != null) _el('label', {}, [XmlText(staff.name!)]),
          if (staff.abbreviation != null)
            _el('labelAbbr', {}, [XmlText(staff.abbreviation!)]),
        ],
      );
    }

    Map<String, String?> groupAttributes(StaffGroup group) => {
      'symbol': group.bracket == BracketType.none
          ? null
          : _bracketSymbol(group.bracket),
      'bar.thru': group.connectBarlines ? 'true' : 'false',
    };

    List<XmlNode> labels(StaffGroup group) => [
      if (group.name != null) _el('label', {}, [XmlText(group.name!)]),
      if (group.abbreviation != null)
        _el('labelAbbr', {}, [XmlText(group.abbreviation!)]),
    ];

    final XmlElement staffGrp;
    var index = 0;
    if (score.staffGroups.length == 1) {
      final group = score.staffGroups.single;
      staffGrp = _el('staffGrp', groupAttributes(group), [
        ...labels(group),
        for (final _ in group.staves) staffDef(index++),
      ]);
    } else {
      staffGrp = _el('staffGrp', {}, [
        for (final group in score.staffGroups)
          _el('staffGrp', groupAttributes(group), [
            ...labels(group),
            for (final _ in group.staves) staffDef(index++),
          ]),
      ]);
    }
    return _el('scoreDef', {}, [staffGrp]);
  }

  XmlElement? _changeScoreDef(List<List<List<_VoiceLine>>> voices, int m) {
    final defs = <XmlElement>[];
    for (var s = 0; s < _staves.length; s++) {
      if (m >= voices[s].length) continue;
      final system = _leadingSystem(voices[s][m]);
      if (system.isEmpty) continue;
      final attributes = _staffDefAttributes(system, _staves[s]);
      if (attributes.values.every((v) => v == null)) continue;
      defs.add(_el('staffDef', {'n': '${s + 1}', ...attributes}));
    }
    if (defs.isEmpty) return null;
    return _el('scoreDef', {}, [_el('staffGrp', {}, defs)]);
  }

  // ---------------------------------------------------------------- slurs

  /// Pairs slur starts and ends in time order across every staff of a
  /// group (a piano part, say), so a slur may cross barlines and staves.
  /// Returns, per measure index, the `<slur>` control events that start in
  /// it.
  Map<int, List<XmlElement>> _pairSlurs(List<List<List<_VoiceLine>>> voices) {
    final result = <int, List<XmlElement>>{};
    var first = 0;
    for (final group in score.staffGroups) {
      final staffIndexes = [
        for (var i = 0; i < group.staves.length; i++) first + i,
      ];
      first += group.staves.length;
      final s = staffIndexes.first;
      final measureCount = staffIndexes.fold<int>(
        0,
        (n, i) => voices[i].length > n ? voices[i].length : n,
      );
      final open =
          <int, List<({String id, int measure, int staff, bool numbered})>>{};
      for (var m = 0; m < measureCount; m++) {
        final ordered =
            <({MusicalElement event, double onset, int layer, int staff})>[
              for (final i in staffIndexes)
                if (m < voices[i].length)
                  for (final line in voices[i][m])
                    for (final ev in line.events)
                      (
                        event: ev.event,
                        onset: ev.onset,
                        layer: line.number,
                        staff: i,
                      ),
            ];
        // Every slur boundary of the bar, in time order (document order at
        // one onset, so a grace note's slur opens before the note it lands
        // on closes it). On one note, ends come first: a note that closes a
        // slur and opens the next must not close the slur it opens.
        final boundaries =
            <({double onset, Object carrier, SlurEvent slur, int staff})>[];
        final timed = ordered.asMap().entries.toList()
          ..sort((a, b) {
            final c = a.value.onset.compareTo(b.value.onset);
            return c != 0 ? c : a.key.compareTo(b.key);
          });
        for (final entry in timed) {
          final ev = entry.value;
          final carriers = <Object>[
            if (ev.event is Chord) ...(ev.event as Chord).notes,
            if (ev.event is Chord) ev.event,
            if (ev.event is Note) ev.event,
          ];
          for (final carrier in carriers) {
            final events = _slurEvents(carrier, ev.event).toList()
              ..sort(
                (a, b) => (a.type == SlurType.end ? 0 : 1).compareTo(
                  b.type == SlurType.end ? 0 : 1,
                ),
              );
            for (final slur in events) {
              boundaries.add((
                onset: ev.onset,
                carrier: carrier,
                slur: slur,
                staff: ev.staff,
              ));
            }
          }
        }
        for (final b in boundaries) {
          final slur = b.slur;
          final carrier = b.carrier;
          final stack = open.putIfAbsent(slur.number, () => []);
          final id = _id(carrier);
          if (slur.type == SlurType.start) {
            stack.add((
              id: id,
              measure: m,
              staff: b.staff,
              numbered: carrier is Note && carrier.slurs.isNotEmpty,
            ));
          } else if (slur.type == SlurType.end) {
            if (stack.isEmpty) {
              _warn(
                'Staff ${b.staff + 1}, measure ${m + 1}: a slur end has'
                ' no start; it was not written.',
              );
              continue;
            }
            // The latest open slur of this staff, else the latest of all
            // (a slur from one hand to the other).
            final own = stack.lastIndexWhere((o) => o.staff == b.staff);
            final start = stack.removeAt(own >= 0 ? own : stack.length - 1);
            (result[start.measure] ??= []).add(
              _el('slur', {
                'staff': start.staff == b.staff
                    ? '${start.staff + 1}'
                    : '${start.staff + 1} ${b.staff + 1}',
                // Numbered only when the model numbered it (Note.slurs).
                'n': start.numbered ? '${slur.number}' : null,
                'startid': '#${start.id}',
                'endid': '#$id',
              }),
            );
          }
        }
      }
      for (final stack in open.values) {
        if (stack.isNotEmpty) {
          _warn(
            'Staff ${s + 1}: ${stack.length} slur(s) in its group never end; '
            'they were not written.',
          );
        }
      }
    }
    return result;
  }

  /// The slur boundaries a note or chord carries. A chord carries its own
  /// slur only when none of its notes does (MusicXML-style chords copy the
  /// first note's slur onto the chord).
  List<SlurEvent> _slurEvents(Object carrier, MusicalElement event) {
    if (carrier is Note) {
      if (carrier.slurs.isNotEmpty) return carrier.slurs;
      final type = carrier.slur;
      return type == null ? const [] : [SlurEvent(number: 1, type: type)];
    }
    if (carrier is Chord) {
      final notesCarry = carrier.notes.any(
        (n) => n.slur != null || n.slurs.isNotEmpty,
      );
      if (notesCarry || carrier.slur == null) return const [];
      return [SlurEvent(number: 1, type: carrier.slur!)];
    }
    return const [];
  }

  // -------------------------------------------------------------- measure

  XmlElement _measure(
    List<List<List<_VoiceLine>>> voices,
    int m,
    Map<int, List<XmlElement>> slurs,
  ) {
    final reference = _staves
        .map((s) => m < s.measures.length ? s.measures[m] : null)
        .whereType<Measure>()
        .firstOrNull;

    final controls = <XmlElement>[];
    final staffElements = <XmlElement>[];
    String? left;
    String? right;
    var leftAgreed = true;
    var rightAgreed = true;

    final writers = <_MeasureWriter>[];
    for (var s = 0; s < _staves.length; s++) {
      final lines = m < voices[s].length ? voices[s][m] : <_VoiceLine>[];
      final writer = _MeasureWriter(this, s + 1, m, lines);
      writers.add(writer);
      staffElements.add(writer.staff());
      controls.addAll(writer.controls);
      if (s == 0) {
        left = writer.leftBarline;
        right = writer.rightBarline;
      } else {
        leftAgreed = leftAgreed && writer.leftBarline == left;
        rightAgreed = rightAgreed && writer.rightBarline == right;
      }
    }
    // A barline only some staves carry is a <barLine> in those staves.
    if (!leftAgreed) {
      left = null;
      for (final writer in writers) {
        final form = writer.leftBarline;
        if (form != null) {
          writer.firstLayer!.children.insert(0, _el('barLine', {'form': form}));
        }
      }
    }
    if (!rightAgreed) {
      right = null;
      for (final writer in writers) {
        final form = writer.rightBarline;
        if (form != null) {
          writer.firstLayer!.children.add(_el('barLine', {'form': form}));
        }
      }
    }

    final number = reference?.number;
    final short = reference != null && reference.lastsAsLongAsContent;
    return _el(
      'measure',
      {
        'n': number?.toString(),
        'metcon': short ? 'false' : null,
        'left': left,
        'right': right,
      },
      [...staffElements, ...controls, ...?slurs[m]],
    );
  }
}

/// Writes one `<staff>` of one bar, and collects its control events.
class _MeasureWriter {
  _MeasureWriter(this.w, this.staffN, this.measureIndex, this.lines);

  final _MeiWriter w;
  final int staffN;
  final int measureIndex;
  final List<_VoiceLine> lines;

  final List<XmlElement> controls = <XmlElement>[];
  String? leftBarline;
  String? rightBarline;
  XmlElement? firstLayer;

  /// Onset of every element of the bar, in whole notes from its start, and
  /// the tuplet scale it is played at.
  final Map<MusicalElement, double> _onsets =
      Map<MusicalElement, double>.identity();
  final Map<MusicalElement, double> _scales =
      Map<MusicalElement, double>.identity();

  double _scaleOf(MusicalElement e) => _scales[e] ?? 1.0;

  /// The meter unit in force, for `@tstamp`.
  int get _unit {
    final staff = w._staves[staffN - 1];
    for (var m = measureIndex; m >= 0; m--) {
      if (m >= staff.measures.length) continue;
      final measure = staff.measures[m];
      for (final e in w._allElements(measure)) {
        if (e is TimeSignature && !e.isFreeTime) return e.denominator;
      }
      final inherited = measure.inheritedTimeSignature;
      if (inherited != null) return inherited.denominator;
    }
    return 4;
  }

  XmlElement staff() {
    final layers = <XmlElement>[];
    for (var i = 0; i < lines.length; i++) {
      layers.add(_layer(lines[i], first: i == 0));
    }
    if (layers.isEmpty) {
      layers.add(_el('layer', {'n': '1'}));
    }
    firstLayer = layers.first;
    return _el('staff', {'n': '$staffN'}, layers);
  }

  XmlElement _layer(_VoiceLine line, {required bool first}) {
    final elements = List<MusicalElement>.of(line.elements);
    // The opening clef/key/meter of the bar went to a <staffDef>/<scoreDef>.
    final lead = w._leadingSystem([line]);
    if (first) elements.removeRange(0, lead.length);

    // Barlines around the music become @left/@right of the measure.
    if (first) {
      final firstEvent = elements.indexWhere((e) => _isEvent(e) || e is Tuplet);
      final lastEvent = elements.lastIndexWhere(
        (e) => _isEvent(e) || e is Tuplet,
      );
      for (var i = elements.length - 1; i > lastEvent; i--) {
        final e = elements[i];
        if (e is Barline && rightBarline == null) {
          final token = _barlineToken(e.type);
          if (token != null) {
            rightBarline = token;
            elements.removeAt(i);
          }
        }
      }
      if (firstEvent > 0) {
        for (var i = 0; i < firstEvent && i < elements.length; i++) {
          final e = elements[i];
          if (e is Barline) {
            final token = _barlineToken(e.type);
            if (token != null) {
              leftBarline = token;
              elements.removeAt(i);
            }
            break;
          }
        }
      }
    }

    // Anchors: each control element points at the next event in its voice.
    final flat = <MusicalElement>[];
    void flatten(List<MusicalElement> list) {
      for (final e in list) {
        if (e is Tuplet) {
          flatten(e.elements);
        } else {
          flat.add(e);
        }
      }
    }

    flatten(elements);
    var cursor = 0.0;
    void time(List<MusicalElement> list, double scale) {
      for (final e in list) {
        _onsets[e] = cursor;
        _scales[e] = scale;
        if (e is Tuplet) {
          time(e.elements, scale * e.normalNotes / e.actualNotes);
        } else {
          cursor += _length(e, scale);
        }
      }
    }

    time(elements, 1.0);
    final anchors = Map<MusicalElement, MusicalElement?>.identity();
    MusicalElement? next;
    for (var i = flat.length - 1; i >= 0; i--) {
      final e = flat[i];
      if (_isEvent(e)) {
        next = e;
      } else {
        anchors[e] = next;
      }
    }

    final layer = _el('layer', {'n': '${line.number}'});
    layer.children.addAll(_sequence(elements, line, anchors, flat));
    return layer;
  }

  /// Writes [elements] (one nesting level), grouping beamed runs in `<beam>`.
  List<XmlNode> _sequence(
    List<MusicalElement> elements,
    _VoiceLine line,
    Map<MusicalElement, MusicalElement?> anchors,
    List<MusicalElement> flat,
  ) {
    final out = <XmlNode>[];
    var i = 0;
    while (i < elements.length) {
      final e = elements[i];
      final beam = _beamOf(e);
      if (beam == BeamType.start) {
        var end = -1;
        for (var j = i + 1; j < elements.length; j++) {
          final b = _beamOf(elements[j]);
          if (b == BeamType.end) {
            end = j;
            break;
          }
          if (b == BeamType.start || elements[j] is Tuplet) break;
        }
        if (end > i) {
          final beamElement = _el('beam');
          for (var k = i; k <= end; k++) {
            beamElement.children.addAll(
              _element(elements[k], line, anchors, flat, inBeam: true),
            );
          }
          out.add(beamElement);
          i = end + 1;
          continue;
        }
      }
      out.addAll(_element(e, line, anchors, flat, inBeam: false));
      i++;
    }
    return out;
  }

  BeamType? _beamOf(MusicalElement e) {
    if (e is Note) return e.beam;
    if (e is Chord) return e.beam;
    return null;
  }

  List<XmlNode> _element(
    MusicalElement e,
    _VoiceLine line,
    Map<MusicalElement, MusicalElement?> anchors,
    List<MusicalElement> flat, {
    required bool inBeam,
  }) {
    if (e is Note) return [_note(e, inBeam: inBeam)];
    if (e is Chord) return [_chord(e, inBeam: inBeam)];
    if (e is Rest) {
      _attachedControls(e, e.ornaments, null);
      return [
        _el('rest', {
          'xml:id': w._id(e),
          'dur': meiDurationToken(e.duration.type),
          'dots': e.duration.dots > 0 ? '${e.duration.dots}' : null,
        }),
      ];
    }
    if (e is Space) {
      return [
        _el('space', {
          'xml:id': w._id(e),
          'dur': meiDurationToken(e.duration.type),
          'dots': e.duration.dots > 0 ? '${e.duration.dots}' : null,
        }),
      ];
    }
    if (e is Tuplet) {
      return [
        _el('tuplet', {
          'num': '${e.actualNotes}',
          'numbase': '${e.normalNotes}',
        }, _sequence(e.elements, line, anchors, flat)),
      ];
    }
    if (e is Clef) {
      final parts = meiClefParts(e.actualClefType);
      return [
        _el('clef', {
          'shape': parts.shape,
          'line': parts.line?.toString(),
          'dis': parts.dis?.toString(),
          'dis.place': parts.place,
        }),
      ];
    }
    if (e is KeySignature) {
      return [
        _el('keySig', {
          'sig': _keySigToken(e.count),
          'mode': _keyModeToken(e.mode),
        }),
      ];
    }
    if (e is TimeSignature) {
      if (e.isFreeTime) return const [];
      return [
        _el('meterSig', {
          'count': _meterCount(e),
          'unit': '${e.denominator}',
          'sym': _meterSym(e),
        }),
      ];
    }
    if (e is Barline) {
      final token = _barlineToken(e.type);
      if (token == null) {
        w._warn(
          'Staff $staffN, measure ${measureIndex + 1}: barline ${e.type.name}'
          ' has no MEI form; it was not written.',
        );
        return const [];
      }
      return [
        _el('barLine', {'form': token}),
      ];
    }
    if (e is VoltaBracket) return const []; // written as <ending>
    final early = _earlyNotation(e);
    if (early != null) return [early];
    _control(e, anchors[e], line);
    return const [];
  }

  // ------------------------------------------- mensural, neumes, tablature

  static String _mensuralDur(MensuralDuration d) => switch (d) {
    MensuralDuration.maxima => 'maxima',
    MensuralDuration.longa => 'longa',
    MensuralDuration.breve => 'brevis',
    MensuralDuration.semibreve => 'semibrevis',
    MensuralDuration.minima => 'minima',
    MensuralDuration.semiminima => 'semiminima',
    MensuralDuration.fusa => 'fusa',
    MensuralDuration.semifusa => 'semifusa',
  };

  XmlElement _mensuralNote(MensuralNote n) => _el(
    'note',
    {
      'xml:id': w._id(n),
      'pname': n.pitchName.toLowerCase(),
      'oct': '${n.octave}',
      'dur': _mensuralDur(n.duration),
      'dur.quality': switch (n.quality) {
        MensuralNoteQuality.perfecta => 'perfecta',
        MensuralNoteQuality.imperfecta => 'imperfecta',
        MensuralNoteQuality.alterata => 'altera',
      },
      'colored': n.isColored ? 'true' : null,
      'accid.ges': n.alter == 0 ? null : meiGesturalAccidToken(n.alter),
    },
    [
      if (n.plica != null) _el('plica', {'dir': n.plica!.name}),
    ],
  );

  /// Mensural, neume and tablature-only elements, written in the layer.
  /// The importer does not read them back yet.
  XmlElement? _earlyNotation(MusicalElement e) {
    if (e is MensuralNote) return _mensuralNote(e);
    if (e is MensuralRest) {
      return _el('rest', {'xml:id': w._id(e), 'dur': _mensuralDur(e.duration)});
    }
    if (e is Ligature) {
      return _el(
        'ligature',
        {
          'form': e.form == LigatureForm.cumoppositapropriete
              ? 'obliqua'
              : 'recta',
          'type': e.form.name,
        },
        [for (final n in e.notes) _mensuralNote(n)],
      );
    }
    if (e is Mensur) {
      return _el('mensur', {
        'modusmaior': e.modusmaior?.toString(),
        'modusminor': e.modusmino?.toString(),
        'tempus': e.tempus?.toString(),
        'prolatio': e.prolatio?.toString(),
        'sign': switch (e.sign) {
          MensurSign.circle => 'O',
          MensurSign.semicircle || MensurSign.cut || MensurSign.cWithDot => 'C',
          null => null,
        },
        'dot': e.dot || e.sign == MensurSign.cWithDot ? 'true' : null,
        'slash': e.slash || e.sign == MensurSign.cut ? '1' : null,
      });
    }
    if (e is ProportMark) {
      return _el('proport', {'num': '${e.num}', 'numbase': '${e.numbase}'});
    }
    if (e is Neume) {
      return _el('syllable', {}, [
        if (e.syllable != null)
          _el(
            'syl',
            {'con': e.hyphenAfter ? 'd' : null},
            [XmlText(e.syllable!)],
          ),
        _el(
          'neume',
          {'type': e.type.name},
          [
            for (final c in e.components)
              _el('nc', {
                'pname': c.pitchName?.toLowerCase(),
                'oct': c.octave?.toString(),
                'type': c.form.name,
              }),
          ],
        ),
      ]);
    }
    if (e is NeumeDivision) {
      return _el('divLine', {
        'form': switch (e.type) {
          NeumeDivisionType.minima => 'minima',
          NeumeDivisionType.minor => 'virgula',
          NeumeDivisionType.maior => 'maior',
          NeumeDivisionType.finalis => 'finalis',
        },
      });
    }
    if (e is TabGrp) {
      return _el(
        'tabGrp',
        {'dur': meiDurationToken(e.duration.type)},
        [for (final n in e.notes) _tabNote(n)],
      );
    }
    if (e is TabNote) {
      return _el(
        'tabGrp',
        {
          'dur': meiDurationToken(
            (e.duration ?? const Duration(DurationType.quarter)).type,
          ),
        },
        [_tabNote(e)],
      );
    }
    if (e is TabDurSym) {
      return _el(
        'tabGrp',
        {'dur': meiDurationToken(e.duration.type)},
        [
          _el('tabDurSym', {'place': e.above ? null : 'below'}),
        ],
      );
    }
    return null;
  }

  XmlElement _tabNote(TabNote n) => _el('note', {
    'xml:id': w._id(n),
    'tab.string': '${n.string}',
    'tab.fret': '${n.fret}',
    'head.shape': n.isMuted ? 'x' : (n.isHarmonic ? 'diamond' : null),
  });

  /// `@startid` of the event [e] precedes, or, when no event follows it in
  /// its layer, `@layer` and the `@tstamp` of its position.
  Map<String, String?> _anchor(
    MusicalElement e,
    MusicalElement? anchor,
    _VoiceLine line,
  ) {
    if (anchor != null) {
      return {'staff': '$staffN', 'startid': '#${w._id(anchor)}'};
    }
    return {
      'staff': '$staffN',
      'layer': '${line.number}',
      'tstamp': _fmt(1 + (_onsets[e] ?? line.length) * _unit),
    };
  }

  /// `@endid` of [end], or a `@tstamp2` at the end of the bar (of its
  /// longest voice, so a line in a voice with no notes still has a length).
  /// A line that starts at the very end of the bar runs into the next one.
  Map<String, String?> _end(
    MusicalElement? end,
    _VoiceLine line, [
    MusicalElement? start,
  ]) {
    if (end != null) return {'endid': '#${w._id(end)}'};
    final bar = lines.fold<double>(
      line.length,
      (m, l) => l.length > m ? l.length : m,
    );
    final startsAtEnd =
        start != null && (_onsets[start] ?? line.length) >= bar - 1e-9;
    final hasNext = measureIndex + 1 < w._staves[staffN - 1].measures.length;
    if (startsAtEnd && hasNext) return {'tstamp2': '1m+1'};
    return {'tstamp2': '0m+${_fmt(1 + bar * _unit)}'};
  }

  /// Writes a control event for a model element that stands between events.
  void _control(MusicalElement e, MusicalElement? anchor, _VoiceLine line) {
    final at = _anchor(e, anchor, line);
    if (e is Dynamic) {
      if (e.isHairpin) {
        final end = _hairpinEnd(e, line, anchor);
        controls.add(
          _el('hairpin', {
            ...at,
            'form': e.type == DynamicType.diminuendo ? 'dim' : 'cres',
            // A hairpin under one note ends where that note ends.
            ...(end != null && identical(end, anchor)
                ? {
                    'tstamp2':
                        '0m+${_fmt(1 + ((_onsets[end] ?? 0) + _length(end, _scaleOf(end))) * _unit)}',
                  }
                : _end(end, line, e)),
          }),
        );
        return;
      }
      controls.add(_el('dynam', at, [XmlText(_dynamicText(e))]));
      return;
    }
    if (e is MusicText) {
      final place = switch (e.placement) {
        TextPlacement.above => null,
        TextPlacement.below => 'below',
        TextPlacement.inside => 'within',
      };
      if (e.type == TextType.rehearsal) {
        controls.add(_el('reh', {...at, 'place': place}, [XmlText(e.text)]));
        return;
      }
      if (e.type == TextType.chord) {
        // A chord symbol that changes in the middle of a note is anchored
        // at its own moment; the importer puts it before the next event
        // with that offset.
        final offset = e is ChordSymbol ? e.offset : null;
        final where = offset == null || offset < 0
            ? at
            : {
                'staff': '$staffN',
                'layer': '${line.number}',
                'tstamp': _fmt(1 + offset * _unit),
              };
        controls.add(
          _el('harm', {...where, 'place': place}, [XmlText(e.text)]),
        );
        return;
      }
      controls.add(
        _el(
          'dir',
          {
            ...at,
            'place': place,
            'type': e.type == TextType.expression ? null : e.type.name,
          },
          [_styled(e.text, bold: e.bold, italic: e.italic)],
        ),
      );
      return;
    }
    if (e is TempoMark) {
      controls.add(
        _el(
          'tempo',
          {
            ...at,
            'mm': e.bpm?.toString(),
            'mm.unit': e.bpm == null ? null : meiDurationToken(e.beatUnit),
            'midi.bpm': e.bpm == null
                ? null
                : _fmt(e.bpm! * e.beatUnit.value / 0.25),
          },
          [if (e.text != null) XmlText(e.text!)],
        ),
      );
      return;
    }
    if (e is MetronomeMark) {
      final unit = e.beatUnit ?? DurationType.quarter;
      controls.add(
        _el(
          'tempo',
          {
            ...at,
            'mm': e.bpm?.toString(),
            'mm.unit': e.bpm == null ? null : meiDurationToken(unit),
          },
          [if (e.text != null) XmlText(e.text!)],
        ),
      );
      return;
    }
    if (e is RepeatMark) {
      final func = switch (e.type) {
        RepeatType.segno || RepeatType.segnoSquare => 'segno',
        RepeatType.coda || RepeatType.codaSquare => 'coda',
        RepeatType.dalSegno => 'dalSegno',
        RepeatType.daCapo => 'daCapo',
        RepeatType.fine => 'fine',
        _ => null,
      };
      if (func != null) {
        controls.add(
          _el(
            'repeatMark',
            {...at, 'func': func},
            [if (e.label != null) XmlText(e.label!)],
          ),
        );
        return;
      }
      controls.add(_el('dir', at, [XmlText(e.label ?? _repeatText(e.type))]));
      return;
    }
    if (e is Breath) {
      controls.add(_el('breath', at));
      return;
    }
    if (e is Caesura) {
      controls.add(_el('caesura', at));
      return;
    }
    if (e is OctaveMark) {
      final dis = _octaveDis(e.type);
      final end = anchor == null ? null : _lastEventOf(line);
      controls.add(
        _el('octave', {
          ...at,
          'dis': '${dis.dis}',
          'dis.place': dis.place,
          ..._end(end, line),
        }),
      );
      return;
    }
    if (e is FiguredBass) {
      controls.add(
        _el(
          'harm',
          {...at, 'place': e.above ? 'above' : null},
          [
            _el('fb', {}, [
              for (final f in e.figures)
                _el(
                  'f',
                  {
                    'extender': f.suffix == FigureSuffix.extender
                        ? 'true'
                        : null,
                  },
                  [XmlText(_figureText(f))],
                ),
            ]),
          ],
        ),
      );
      return;
    }
    if (e is HarmonicLabel) {
      final text = e.symbol ?? _degreeText(e.scaleDegree);
      if (text == null) {
        w._warn(
          'Staff $staffN, measure ${measureIndex + 1}: a harmonic label with'
          ' no symbol or scale degree was not written.',
        );
        return;
      }
      controls.add(_el('harm', {...at, 'type': 'analysis'}, [XmlText(text)]));
      return;
    }
    w._warn(
      'Staff $staffN, measure ${measureIndex + 1}: ${e.runtimeType} has no'
      ' MEI export; it was not written.',
    );
  }

  XmlNode _styled(String text, {bool? bold, bool? italic}) {
    if (bold != true && italic != true) return XmlText(text);
    return _el(
      'rend',
      {
        'fontweight': bold == true ? 'bold' : null,
        'fontstyle': italic == true ? 'italic' : null,
      },
      [XmlText(text)],
    );
  }

  MusicalElement? _lastEventOf(_VoiceLine line) =>
      line.events.isEmpty ? null : line.events.last.event;

  /// The event a hairpin ends on: the one before the next dynamic of the
  /// voice, or the last event of the bar.
  MusicalElement? _hairpinEnd(
    Dynamic hairpin,
    _VoiceLine line,
    MusicalElement? start,
  ) {
    if (start == null) return null;
    final flat = <MusicalElement>[];
    void flatten(List<MusicalElement> list) {
      for (final e in list) {
        if (e is Tuplet) {
          flatten(e.elements);
        } else {
          flat.add(e);
        }
      }
    }

    flatten(line.elements);
    final from = flat.indexWhere((e) => identical(e, hairpin));
    MusicalElement? last = start;
    for (var i = from + 1; i < flat.length; i++) {
      final e = flat[i];
      if (e is Dynamic) break;
      if (_isEvent(e) && e is! Space) last = e;
    }
    return last;
  }

  // ---------------------------------------------------------------- events

  /// Control events anchored to an event: its ornaments and its dynamic.
  void _attachedControls(
    MusicalElement event,
    List<Ornament> ornaments,
    Dynamic? dynamic, {
    List<Ornament> exclude = const [],
  }) {
    final at = {'staff': '$staffN', 'startid': '#${w._id(event)}'};
    for (final o in ornaments) {
      if (exclude.any((x) => x.type == o.type)) continue;
      if (meiOrnamentArticToken(o.type) != null) continue; // in @artic
      final control = _ornament(o, at, event);
      if (control != null) controls.add(control);
    }
    if (dynamic != null) {
      controls.add(_el('dynam', at, [XmlText(_dynamicText(dynamic))]));
    }
  }

  XmlElement? _ornament(
    Ornament o,
    Map<String, String> at,
    MusicalElement event,
  ) {
    final place = o.above ? null : 'below';
    String? typeUnless(OrnamentType canonical) =>
        o.type == canonical ? null : o.type.name;
    switch (o.type) {
      case OrnamentType.trill:
      case OrnamentType.trillFlat:
      case OrnamentType.trillSharp:
      case OrnamentType.trillNatural:
        return _el('trill', {
          ...at,
          'place': place,
          'accidupper': switch (o.type) {
            OrnamentType.trillFlat => 'f',
            OrnamentType.trillSharp => 's',
            OrnamentType.trillNatural => 'n',
            _ => null,
          },
        });
      case OrnamentType.mordent:
        return _el('mordent', {...at, 'place': place, 'form': 'lower'});
      case OrnamentType.invertedMordent:
      case OrnamentType.shortTrill:
      case OrnamentType.pralltriller:
        return _el('mordent', {
          ...at,
          'place': place,
          'form': 'upper',
          'type': typeUnless(OrnamentType.invertedMordent),
        });
      case OrnamentType.turn:
      case OrnamentType.turnSlash:
        return _el('turn', {
          ...at,
          'place': place,
          'form': 'upper',
          'type': typeUnless(OrnamentType.turn),
        });
      case OrnamentType.turnInverted:
      case OrnamentType.invertedTurn:
        return _el('turn', {
          ...at,
          'place': place,
          'form': 'lower',
          'type': typeUnless(OrnamentType.turnInverted),
        });
      case OrnamentType.fermata:
        return _el('fermata', {...at, 'form': 'norm'});
      case OrnamentType.fermataBelow:
        return _el('fermata', {...at, 'form': 'inv', 'place': 'below'});
      case OrnamentType.fermataBelowInverted:
        return _el('fermata', {...at, 'form': 'norm', 'place': 'below'});
      case OrnamentType.arpeggio:
        return _el('arpeg', {...at, 'plist': at['startid']});
      default:
        return _el('ornam', {...at, 'place': place, 'type': o.type.name});
    }
  }

  String? _accidToken(Pitch pitch) {
    final type = pitch.accidentalType;
    return type == null ? null : meiWrittenAccidToken(type);
  }

  /// `@accid`, `@accid.ges`, and an `<accid>` child when the written
  /// accidental needs more than a token (brackets, a SMuFL glyph).
  ({Map<String, String?> attributes, XmlElement? child}) _accid(Note note) {
    final pitch = note.pitch;
    final written = pitch.accidentalType;
    final token = _accidToken(pitch);
    final writtenAlter = written == null ? null : accidentalToAlter[written];
    final ges =
        (writtenAlter != null && (writtenAlter - pitch.alter).abs() < 1e-6)
        ? null
        : (pitch.alter == 0 && written == null
              ? null
              : meiGesturalAccidToken(pitch.alter));
    if (written != null &&
        (token == null ||
            note.accidentalParenthesis != AccidentalParenthesis.none)) {
      final glyph = written == AccidentalType.custom
          ? pitch.customAccidentalGlyph
          : (token == null ? accidentalToGlyph[written] : null);
      return (
        attributes: {'accid.ges': ges},
        child: _el('accid', {
          'accid': token,
          'enclose': switch (note.accidentalParenthesis) {
            AccidentalParenthesis.parentheses => 'paren',
            AccidentalParenthesis.brackets => 'brack',
            AccidentalParenthesis.none => null,
          },
          'glyph.auth': glyph == null ? null : 'smufl',
          'glyph.name': glyph,
        }),
      );
    }
    if (written == null && ges == null && pitch.alter != 0) {
      w._warn(
        'Staff $staffN, measure ${measureIndex + 1}: alteration'
        ' ${pitch.alter} of ${pitch.step}${pitch.octave} has no MEI token;'
        ' it was not written.',
      );
    }
    return (attributes: {'accid': token, 'accid.ges': ges}, child: null);
  }

  String? _articTokens(
    List<ArticulationType> artics,
    List<Ornament> ornaments,
  ) {
    final tokens = <String>[
      for (final a in artics) ?meiArticToken(a),
      for (final o in ornaments) ?meiOrnamentArticToken(o.type),
    ];
    return tokens.isEmpty ? null : tokens.join(' ');
  }

  /// Articulations as `@artic` when every one has an MEI token and no
  /// token stands for two of them; otherwise as `<artic>` children.
  ({String? attribute, List<XmlElement> children}) _artics(
    List<ArticulationType> artics,
    List<Ornament> ornaments,
  ) {
    final simple = artics.every(
      (a) =>
          meiArticToken(a) != null &&
          a != ArticulationType.portato &&
          a != ArticulationType.marcato,
    );
    if (simple) {
      return (attribute: _articTokens(artics, ornaments), children: const []);
    }
    return (
      attribute: null,
      children: [
        for (final a in artics)
          _el('artic', {'artic': meiArticToken(a), 'type': a.name}),
        for (final o in ornaments)
          if (meiOrnamentArticToken(o.type) != null)
            _el('artic', {'artic': meiOrnamentArticToken(o.type)}),
      ],
    );
  }

  List<XmlNode> _verses(List<Syllable>? syllables) {
    if (syllables == null) return const [];
    return [
      for (var i = 0; i < syllables.length; i++)
        _el(
          'verse',
          {'n': '${i + 1}'},
          [
            _el(
              'syl',
              {
                'wordpos': switch (syllables[i].type) {
                  SyllableType.initial => 'i',
                  SyllableType.middle => 'm',
                  SyllableType.terminal => 't',
                  _ => null,
                },
                'con': switch (syllables[i].type) {
                  SyllableType.initial ||
                  SyllableType.middle ||
                  SyllableType.hyphen => 'd',
                  _ => null,
                },
              },
              [_styled(syllables[i].text, italic: syllables[i].italic)],
            ),
          ],
        ),
    ];
  }

  String? _tie(TieType? tie) => switch (tie) {
    TieType.start => 'i',
    TieType.inner => 'm',
    TieType.end => 't',
    null => null,
  };

  XmlElement _note(Note note, {required bool inBeam, Chord? chord}) {
    final accid = _accid(note);
    final ornaments = chord == null
        ? note.ornaments
        : note.ornaments
              .where((o) => !chord.ornaments.any((c) => c.type == o.type))
              .toList();
    final articList = chord == null
        ? note.articulations
        : note.articulations
              .where((a) => !chord.articulations.contains(a))
              .toList();
    final artics = _artics(articList, ornaments);
    _attachedControls(note, ornaments, note.dynamicElement);
    for (final technique in note.techniques) {
      controls.add(
        _el(
          'dir',
          {'staff': '$staffN', 'startid': '#${w._id(note)}'},
          [XmlText(technique.text ?? technique.type.name)],
        ),
      );
    }
    final cross = note.crossStaffMove == 0
        ? null
        : '${staffN + note.crossStaffMove}';
    final element = _el(
      'note',
      {
        'xml:id': w._id(note),
        'pname': note.pitch.step.toLowerCase(),
        'oct': '${note.pitch.octave}',
        if (chord == null) ...{
          'dur': meiDurationToken(note.duration.type),
          'dots': note.duration.dots > 0 ? '${note.duration.dots}' : null,
        },
        'grace': note.isGraceNote ? 'unacc' : null,
        ...accid.attributes,
        'tie': _tie(note.tie),
        'artic': artics.attribute,
        'staff': cross,
        'beam': !inBeam && chord == null ? _beamAttr(note.beam) : null,
        'stem.mod': note.tremoloStrokes > 0 && chord == null
            ? '${note.tremoloStrokes.clamp(1, 6)}slash'
            : null,
        'tab.fret': note.tabFret?.toString(),
        'tab.string': note.tabString?.toString(),
      },
      [?accid.child, ...artics.children, ..._verses(note.syllables)],
    );
    if (note.tremoloStrokes > 0 && chord == null) {
      return _el('bTrem', {}, [element]);
    }
    return element;
  }

  String? _beamAttr(BeamType? beam) => switch (beam) {
    BeamType.start => 'i1',
    BeamType.inner => 'm1',
    BeamType.end => 't1',
    null => null,
  };

  XmlElement _chord(Chord chord, {required bool inBeam}) {
    final artics = _artics(chord.articulations, chord.ornaments);
    _attachedControls(chord, chord.ornaments, chord.dynamic);
    final ownTie = chord.notes.every((n) => n.tie == null) ? chord.tie : null;
    return _el(
      'chord',
      {
        'xml:id': w._id(chord),
        'dur': meiDurationToken(chord.duration.type),
        'dots': chord.duration.dots > 0 ? '${chord.duration.dots}' : null,
        'grace':
            chord.notes.isNotEmpty && chord.notes.every((n) => n.isGraceNote)
            ? 'unacc'
            : null,
        'tie': _tie(ownTie),
        'artic': artics.attribute,
        'beam': inBeam ? null : _beamAttr(chord.beam),
      },
      [
        ...artics.children,
        for (final n in chord.notes) _note(n, inBeam: true, chord: chord),
      ],
    );
  }

  // ---------------------------------------------------------------- texts

  static String _dynamicText(Dynamic d) {
    if (d.customText != null && d.customText!.isNotEmpty) return d.customText!;
    return switch (d.type) {
      DynamicType.pianississimo => 'ppp',
      DynamicType.pianissimo => 'pp',
      DynamicType.piano => 'p',
      DynamicType.mezzoPiano => 'mp',
      DynamicType.mezzoForte => 'mf',
      DynamicType.forte => 'f',
      DynamicType.fortissimo => 'ff',
      DynamicType.fortississimo => 'fff',
      DynamicType.sforzando => 'sfz',
      DynamicType.sforzandoFF => 'sffz',
      DynamicType.sforzandoPiano => 'sfp',
      DynamicType.sforzandoPianissimo => 'sfpp',
      DynamicType.rinforzando => 'rfz',
      DynamicType.fortePiano => 'fp',
      DynamicType.crescendo => 'cresc.',
      DynamicType.diminuendo => 'dim.',
      DynamicType.niente => 'n',
      DynamicType.subito => 'subito',
      DynamicType.possibile => 'possibile',
      DynamicType.menoMosso => 'meno mosso',
      DynamicType.piuMosso => 'più mosso',
      DynamicType.custom => '',
      _ => d.type.name,
    };
  }

  static String _repeatText(RepeatType type) => switch (type) {
    RepeatType.dalSegnoAlCoda => 'D.S. al Coda',
    RepeatType.dalSegnoAlFine => 'D.S. al Fine',
    RepeatType.daCapoAlCoda => 'D.C. al Coda',
    RepeatType.daCapoAlFine => 'D.C. al Fine',
    RepeatType.toCoda => 'To Coda',
    _ => type.name,
  };

  static String _figureText(FigureElement f) {
    final accidental = switch (f.accidental) {
      FigureAccidental.none => '',
      FigureAccidental.sharp => '♯',
      FigureAccidental.flat => '♭',
      FigureAccidental.natural => '♮',
      FigureAccidental.doubleSharp => '𝄪',
      FigureAccidental.doubleFlat => '𝄫',
    };
    final suffix = switch (f.suffix) {
      FigureSuffix.slash => '/',
      FigureSuffix.tick => '\\',
      _ => '',
    };
    return '$accidental${f.numeral ?? ''}$suffix';
  }

  static String? _degreeText(ScaleDegree? degree) {
    if (degree == null) return null;
    const numerals = ['I', 'II', 'III', 'IV', 'V', 'VI', 'VII'];
    if (degree.degree < 1 || degree.degree > 7) return null;
    final alter = degree.alter > 0
        ? '♯'
        : degree.alter < 0
        ? '♭'
        : '';
    return '$alter${numerals[degree.degree - 1]}';
  }
}
