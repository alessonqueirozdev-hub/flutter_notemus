// lib/src/parsers/musescore_exporter.dart
// MuseScore 4 export (`.mscx` and `.mscz`) of the Notemus model.
//
// Written from the file format as MuseScore 4 saves it (observed on real
// MuseScore 4.5/4.6 files); no MuseScore source code was read, translated or
// ported.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../core/core.dart';
import 'musescore_format.dart';

/// Writes the Notemus model as a MuseScore 4 file.
///
/// The output is a MuseScore 4.6 document ([fileVersion]), the format current
/// MuseScore Studio opens without a migration prompt; `MuseScoreParser` reads
/// it back to the same model (see [notExported] for what does not survive).
///
/// ```dart
/// final bytes = MuseScoreExporter.scoreToMscz(score);   // .mscz
/// final text = MuseScoreExporter.scoreToMscx(score);    // .mscx
/// ```
///
/// ## Encoding choices
///
/// * A [StaffGroup] braced over several staves (a piano) is one part with
///   several staves; every other staff is a part of its own, and a group
///   bracket over several of them is a bracket spanning those parts.
/// * Up to four voices per staff: a staff's voice numbers are mapped, in
///   order, to MuseScore's voices 1-4.
/// * The model keeps written pitch and MuseScore concert pitch, so a
///   transposing staff's notes are transposed (`tpc2` keeps the written
///   spelling).
/// * Ties, slurs, hairpins, octave lines and voltas are spanners with
///   `<next>`/`<prev>` locations. The model keeps only the start of a hairpin
///   or an octave line: it ends at the next dynamic (hairpin) or octave mark
///   of the staff, else at the end of its bar.
/// * Jumps and markers ([RepeatMark]) are bar elements, at the start of the
///   bar (segno, coda) or its end (D.C., D.S., Fine, To Coda).
class MuseScoreExporter {
  MuseScoreExporter._();

  /// The `<museScore version>` written.
  static const String fileVersion = '4.60';

  /// What the model can hold and this exporter does not write, or writes in a
  /// form the importer reads back differently.
  static const List<String> notExported = <String>[
    'More than four voices on one staff (the extra voices are dropped)',
    'Space in the first voice: written as an invisible rest, read back as a '
        'Rest',
    'Measure.number when it is null: read back as the displayed number',
    'A staff with no opening key signature: read back with C major',
    'TieType.inner: read back as start (MusicXML does the same)',
    'Note.slur without numbered Note.slurs: read back with both',
    'Hairpin and octave-line ends (the model keeps only the start)',
    'A VoltaBracket that is not the opening or closing marker of its volta, '
        'and labels equal to the number ("1.")',
    'RepeatMark position inside the bar (markers go to its start, jumps to '
        'its end) and RepeatType start, end, simile and bar repeats',
    'Barline repeatBoth (written as an end and a start repeat), and '
        'barlines at the start of a bar other than a start repeat',
    'MusicText types other than rehearsal and chord: written as staff text, '
        'read back as expression text',
    'TempoMark with no bpm, and dotted beat units',
    'MetronomeMark, Note.dynamicElement, Chord.dynamic, Note.techniques, '
        'Note.alternatePitch, Note.tabTechniques',
    'Grace-note kinds (all are written as acciaccaturas, or 16th/32nd/quarter '
        'graces by value)',
    'Cross-voice and cross-staff slurs',
    'StaffGroup names and abbreviations other than a multi-staff part\'s, '
        'staff names inside a multi-staff part, a bracket on a single staff',
    'Transposition.doubled and doubledAbove',
    'Voice.name, forcedStemDirection, horizontalOffset and color',
    'Measure.autoBeaming, beamingMode and manualBeamGroups',
    'Score.metadata, pageLayout, meiHeader and scoreDefinition',
    'Mensural, neume and tablature-only elements, Line, Cluster, '
        'AdvancedSlur, FiguredBass, HarmonicLabel and other stand-alone '
        'elements',
    'ChordSymbol.chordShape (no FretDiagram is written) and font settings; '
        'a kindText that spells a known quality comes back as that kind',
  ];

  /// Writes [score] as an uncompressed MuseScore document (`.mscx`).
  ///
  /// Pass [warnings] to receive a line for everything that could not be
  /// written.
  static String scoreToMscx(Score score, {List<String>? warnings}) =>
      _MscxWriter(score, warnings).write();

  /// Writes [score] as a compressed MuseScore file (`.mscz`): a ZIP holding
  /// `META-INF/container.xml` and the document as `<name>.mscx`.
  static Uint8List scoreToMscz(
    Score score, {
    List<String>? warnings,
    String name = 'score',
  }) {
    final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    final mscx = '${safe.isEmpty ? 'score' : safe}.mscx';
    final archive = Archive()
      ..addFile(
        ArchiveFile.string(
          'META-INF/container.xml',
          '<?xml version="1.0" encoding="UTF-8"?>\n'
              '<container>\n'
              '  <rootfiles>\n'
              '    <rootfile full-path="$mscx"/>\n'
              '    </rootfiles>\n'
              '  </container>\n',
        ),
      )
      ..addFile(
        ArchiveFile.bytes(
          mscx,
          utf8.encode(scoreToMscx(score, warnings: warnings)),
        ),
      );
    return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
  }

  /// Writes a single [Staff] as a one-staff score.
  static String staffToMscx(Staff staff, {List<String>? warnings}) =>
      scoreToMscx(Score.singleStaff(staff), warnings: warnings);
}

// ------------------------------------------------------------ the writer

String _escape(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// A minimal indenting XML writer, in MuseScore's own layout.
class _Xml {
  final StringBuffer _out = StringBuffer();
  int _depth = 0;

  void _indent() => _out.write('  ' * _depth);

  void open(String tag, [Map<String, String> attributes = const {}]) {
    _indent();
    _out.write('<$tag${_attributes(attributes)}>\n');
    _depth++;
  }

  void close(String tag) {
    _depth--;
    _indent();
    _out.write('</$tag>\n');
  }

  void empty(String tag, [Map<String, String> attributes = const {}]) {
    _indent();
    _out.write('<$tag${_attributes(attributes)}/>\n');
  }

  void text(
    String tag,
    Object value, [
    Map<String, String> attributes = const {},
  ]) {
    _indent();
    _out.write('<$tag${_attributes(attributes)}>${_escape('$value')}</$tag>\n');
  }

  /// [markup] is already-escaped MuseScore rich text (`<sym>`, `<i>`).
  void raw(String tag, String markup) {
    _indent();
    _out.write('<$tag>$markup</$tag>\n');
  }

  String _attributes(Map<String, String> attributes) =>
      attributes.entries.map((e) => ' ${e.key}="${_escape(e.value)}"').join();

  @override
  String toString() => _out.toString();
}

bool _isEvent(MusicalElement e) =>
    e is Note || e is Rest || e is Chord || e is Space;

bool _isGrace(MusicalElement e) =>
    (e is Note && e.isGraceNote) ||
    (e is Chord && e.notes.isNotEmpty && e.notes.every((n) => n.isGraceNote));

/// One event (chord, rest or gap) of one voice of one bar, placed in time.
class _Event {
  _Event(this.element, this.onset, this.length, this.tuplets);

  final MusicalElement element;
  final MsTime onset;
  final MsTime length;

  /// Enclosing tuplets, outermost first.
  final List<Tuplet> tuplets;

  int staff = 0;
  int measure = 0;

  /// MuseScore voice (0-3) in this bar.
  int voice = 0;

  /// The model's voice number, which ties and slurs follow across bars.
  int modelVoice = 1;

  /// Spanner markup written inside the chord (slurs) and per note (ties).
  final List<String> chordSpanners = [];
  final Map<int, List<String>> noteSpanners = {};

  /// Index of this grace note before its main chord, counting from 0.
  int graceIndex = 0;
  bool graceAfter = false;
}

/// One annotation (clef, dynamic, text, spanner start or end...) of a voice.
class _Item {
  _Item(this.onset, this.write, {this.order = 0});

  final MsTime onset;
  final void Function(_Xml xml) write;

  /// Among items at one onset: lower first (spanner ends before starts).
  final int order;
}

/// A voice of a bar ready to be written.
class _VoiceLine {
  _VoiceLine(this.index, this.elements, [this.modelVoice = 1]);

  final int index;
  final int modelVoice;
  final List<MusicalElement> elements;
  final List<_Event> events = [];
  final List<_Item> items = [];
  MsTime length = MsTime.zero;
}

class _MscxWriter {
  _MscxWriter(this.score, this.warnings);

  final Score score;
  final List<String>? warnings;
  final _Xml _xml = _Xml();

  late final List<Staff> _staves = score.allStaves;

  /// lines[staff][measure] = the voices of that bar.
  late final List<List<List<_VoiceLine>>> _lines;

  /// Length (`len`) of each bar, shared by every staff.
  late final List<MsTime> _lengths;

  /// Meter of each bar.
  late final List<MsTime> _meters;

  /// Transposition of each staff as (diatonic, chromatic), or null.
  late final List<({int diatonic, int chromatic})?> _transpositions;

  int _measureCount = 0;
  final Set<String> _warned = {};

  void _warn(String message) {
    if (warnings != null && _warned.add(message)) warnings!.add(message);
  }

  void _warnAt(int staff, int measure, String message) =>
      _warn('Staff ${staff + 1}, measure ${measure + 1}: $message');

  String write() {
    _transpositions = [
      for (final staff in _staves) _transpositionOf(staff.transposition),
    ];
    _measureCount = _staves.fold<int>(
      0,
      (n, s) => s.measures.length > n ? s.measures.length : n,
    );
    _layOut();
    _resolveTies();
    _resolveSlurs();
    _resolveLines();

    _xml._out.write('<?xml version="1.0" encoding="UTF-8"?>\n');
    _xml.open('museScore', {'version': MuseScoreExporter.fileVersion});
    _xml.text('programVersion', '4.6.2');
    _xml.text('programRevision', '');
    _xml.open('Score');
    _xml.text('Division', 480);
    _xml.text('showInvisible', 1);
    _xml.text('showUnprintable', 1);
    _xml.text('showFrames', 1);
    _xml.text('showMargins', 0);
    _metaTags();
    _parts();
    for (var s = 0; s < _staves.length; s++) {
      _staffContent(s);
    }
    _xml.close('Score');
    _xml.close('museScore');
    return _xml.toString();
  }

  // -------------------------------------------------------------- header

  void _metaTags() {
    final tags = <String, String?>{
      'arranger': score.arranger,
      'composer': score.composer,
      'copyright': score.copyright,
      'lyricist': score.lyricist,
      'movementNumber': '',
      'movementTitle': '',
      'subtitle': score.subtitle,
      'workTitle': score.title,
    };
    for (final entry in tags.entries) {
      _xml.text('metaTag', entry.value ?? '', {'name': entry.key});
    }
  }

  ({int diatonic, int chromatic})? _transpositionOf(Transposition? t) {
    if (t == null || t.isConcertPitch) return null;
    if (t.doubled) {
      _warn('A doubled transposition is written without its doubling.');
    }
    return (
      diatonic: t.diatonic + 7 * t.octaveChange,
      chromatic: t.chromatic + 12 * t.octaveChange,
    );
  }

  /// Parts and their staves, in score order.
  void _parts() {
    var staffIndex = 0;
    var partNumber = 0;
    for (final group in score.staffGroups) {
      final asOnePart =
          group.staves.length > 1 && group.bracket == BracketType.brace;
      if (!asOnePart && (group.name != null || group.abbreviation != null)) {
        _warn(
          'Group "${group.name ?? group.abbreviation}": MuseScore names parts, '
          'not groups of parts; the group name was not written.',
        );
      }
      if (asOnePart) {
        for (final staff in group.staves) {
          if (staff.name != null) {
            _warn(
              'Staff "${staff.name}": a staff of a multi-staff part has no '
              'name of its own; it was not written.',
            );
          }
        }
        _part(
          ++partNumber,
          [for (var i = 0; i < group.staves.length; i++) staffIndex + i],
          group.name,
          group.abbreviation,
          bracket: (
            type: BracketType.brace,
            span: group.staves.length,
            barlines: group.connectBarlines,
          ),
        );
        staffIndex += group.staves.length;
        continue;
      }
      for (var i = 0; i < group.staves.length; i++) {
        final staff = group.staves[i];
        final bracketed =
            i == 0 &&
            group.staves.length > 1 &&
            group.bracket != BracketType.none;
        _part(
          ++partNumber,
          [staffIndex],
          staff.name,
          staff.abbreviation,
          bracket: bracketed
              ? (
                  type: group.bracket,
                  span: group.staves.length,
                  barlines: group.connectBarlines,
                )
              : null,
          barlinesToNext:
              group.staves.length > 1 &&
              i < group.staves.length - 1 &&
              group.connectBarlines &&
              group.bracket != BracketType.none,
        );
        staffIndex++;
      }
      if (group.staves.length == 1 && group.bracket != BracketType.none) {
        _warn('A bracket around a single staff was not written.');
      }
    }
  }

  void _part(
    int number,
    List<int> staves,
    String? longName,
    String? shortName, {
    ({BracketType type, int span, bool barlines})? bracket,
    bool barlinesToNext = false,
  }) {
    final first = _staves[staves.first];
    final tab = first.isTablature;
    _xml.open('Part', {'id': '$number'});
    for (var i = 0; i < staves.length; i++) {
      final staff = _staves[staves[i]];
      _xml.open('Staff', {'id': '${staves[i] + 1}'});
      _xml.open('StaffType', {
        'group': staff.isTablature
            ? 'tablature'
            : (_openingClef(staff) == ClefType.percussion ||
                      _openingClef(staff) == ClefType.percussion2
                  ? 'percussion'
                  : 'pitched'),
      });
      _xml.text(
        'name',
        staff.isTablature
            ? 'tab${staff.tabStringCount}StrCommon'
            : (staff.lineCount == 1 ? 'perc1Line' : 'stdNormal'),
      );
      if (staff.lineCount != 5) _xml.text('lines', staff.lineCount);
      _xml.close('StaffType');
      if (i == 0 && bracket != null) {
        final type = museScoreBracketNumber(bracket.type);
        if (type != null) {
          _xml.empty('bracket', {
            'type': '$type',
            'span': '${bracket.span}',
            'col': '0',
            'visible': '1',
          });
        }
      }
      final connect = staves.length > 1
          ? (bracket?.barlines ?? true) && i < staves.length - 1
          : barlinesToNext;
      if (connect) _xml.text('barLineSpan', 1);
      final clef = _openingClef(staff);
      if (clef != null && clef != ClefType.treble) {
        _xml.text('defaultClef', museScoreClefNames[clef]!);
      }
      _xml.close('Staff');
    }
    final name = longName ?? '';
    _xml.text('trackName', name);
    _xml.open('Instrument', {'id': tab ? 'guitar-steel' : 'piano'});
    if (longName != null) _xml.text('longName', longName);
    if (shortName != null) _xml.text('shortName', shortName);
    _xml.text('trackName', name);
    _xml.text('instrumentId', tab ? 'pluck.guitar.steel' : 'keyboard.piano');
    for (var i = 0; i < staves.length; i++) {
      final clef = _openingClef(_staves[staves[i]]);
      if (clef != null && clef != ClefType.treble) {
        _xml.text(
          'clef',
          museScoreClefNames[clef]!,
          staves.length > 1 ? {'staff': '${i + 1}'} : const {},
        );
      }
    }
    final t = _transpositions[staves.first];
    if (t != null) {
      _xml.text('transposeDiatonic', t.diatonic);
      _xml.text('transposeChromatic', t.chromatic);
    }
    if (tab) {
      final tuning = first.effectiveTabTuning;
      _xml.open('StringData');
      _xml.text('frets', 24);
      // Lowest string first.
      for (final s in tuning.strings.reversed) {
        _xml.text('string', s.midiNumber);
      }
      _xml.close('StringData');
      if (first.capo != 0) {
        _warn('A capo is not written.');
      }
    }
    _xml.open('Channel');
    _xml.empty('program', {'value': tab ? '25' : '0'});
    _xml.close('Channel');
    _xml.close('Instrument');
    _xml.close('Part');
  }

  ClefType? _openingClef(Staff staff) {
    if (staff.measures.isEmpty) return null;
    final first = staff.measures.first;
    for (final e in _allElements(first)) {
      if (e is Clef) return e.clefType;
      if (_isEvent(e)) break;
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

  // ------------------------------------------------------------- layout

  /// The voices of every bar, their events placed in time, and the bar
  /// lengths every staff shares.
  void _layOut() {
    _lines = [
      for (var s = 0; s < _staves.length; s++) _staffLines(s, _staves[s]),
    ];
    // Bar lengths: the meter, or the content of a short (pickup, irregular)
    // or overfull bar.
    _lengths = [];
    _meters = [];
    var meter = MsTime(4, 4);
    for (var m = 0; m < _measureCount; m++) {
      MsTime? opening;
      var content = MsTime.zero;
      var short = false;
      for (var s = 0; s < _staves.length; s++) {
        final staff = _staves[s];
        if (m >= staff.measures.length) continue;
        final measure = staff.measures[m];
        if (measure.lastsAsLongAsContent) short = true;
        for (final line in _lines[s][m]) {
          if (line.length > content) content = line.length;
          if (opening == null) {
            for (final e in line.elements) {
              if (e is TimeSignature && !e.isFreeTime) {
                opening = MsTime(e.numerator, e.denominator);
                break;
              }
              if (_isEvent(e) || e is Tuplet) break;
            }
          }
        }
      }
      if (opening != null) meter = opening;
      _meters.add(meter);
      if (short && !content.isZero) {
        // A pickup or an irregular bar: as long as its content. A bar the
        // model leaves short of its meter still lasts the meter, so its
        // first voice is filled with invisible rests instead.
        _lengths.add(content);
      } else if (content > meter) {
        _warnAt(
          0,
          m,
          'the bar holds more than its meter; it was written as a longer bar.',
        );
        _lengths.add(content);
      } else {
        _lengths.add(meter);
      }
    }
  }

  /// The voices of each bar of [staff]. A bar's voices take MuseScore's
  /// voices 1-4 in the order of their numbers, so the first MuseScore voice,
  /// which must fill the bar, always holds music.
  List<List<_VoiceLine>> _staffLines(int staffIndex, Staff staff) {
    final result = <List<_VoiceLine>>[];
    for (var m = 0; m < staff.measures.length; m++) {
      final measure = staff.measures[m];
      final lines = <_VoiceLine>[];
      if (measure is MultiVoiceMeasure && measure.voices.isNotEmpty) {
        final voices = measure.sortedVoices;
        var used = [
          for (final v in voices)
            if (v.elements.any((e) => _isEvent(e) || e is Tuplet)) v,
        ];
        if (used.isEmpty) used = [voices.first];
        if (used.length > 4) {
          _warnAt(
            staffIndex,
            m,
            '${used.length} voices; MuseScore has four, so voices '
            '${used.skip(4).map((v) => v.number).join(', ')} were dropped.',
          );
        }
        // What voices with no events carry (a MusicXML import files every
        // direction of a bar under voice 1, even when that voice is empty)
        // goes to the first voice: in front of its events, except a closing
        // barline and what follows it, which go after them.
        final front = <MusicalElement>[];
        final back = <MusicalElement>[];
        for (final v in voices) {
          if (used.contains(v)) continue;
          var closing = false;
          for (final e in v.elements) {
            if (e is Barline && e.type != BarlineType.repeatForward) {
              closing = true;
            }
            (closing ? back : front).add(e);
          }
        }
        for (var i = 0; i < used.length && i < 4; i++) {
          lines.add(
            _VoiceLine(i, [
              if (i == 0) ...measure.elements,
              if (i == 0) ...front,
              ...used[i].elements,
              if (i == 0) ...back,
            ], used[i].number),
          );
        }
      } else {
        lines.add(_VoiceLine(0, List.of(measure.elements)));
      }
      for (final line in lines) {
        _placeEvents(line, staffIndex, m);
      }
      result.add(lines);
    }
    for (var m = staff.measures.length; m < _measureCount; m++) {
      _warnAt(staffIndex, m, 'the staff is shorter than the score; padded.');
      result.add([_VoiceLine(0, const [])]);
    }
    return result;
  }

  void _placeEvents(_VoiceLine line, int staff, int measure) {
    var onset = MsTime.zero;
    void walk(List<MusicalElement> elements, MsTime scale, List<Tuplet> chain) {
      for (final e in elements) {
        if (e is Tuplet) {
          if (e.actualNotes <= 0 || e.normalNotes <= 0) {
            walk(e.elements, scale, chain);
          } else {
            walk(e.elements, scale * MsTime(e.normalNotes, e.actualNotes), [
              ...chain,
              e,
            ]);
          }
          continue;
        }
        if (!_isEvent(e)) continue;
        final duration = switch (e) {
          Note(:final duration) => duration,
          Chord(:final duration) => duration,
          Rest(:final duration) => duration,
          Space(:final duration) => duration,
          _ => const Duration(DurationType.quarter),
        };
        final length = _isGrace(e)
            ? MsTime.zero
            : museScoreDurationLength(duration) * scale;
        line.events.add(
          _Event(e, onset, length, chain)
            ..staff = staff
            ..measure = measure
            ..voice = line.index
            ..modelVoice = line.modelVoice,
        );
        onset = onset + length;
      }
    }

    walk(line.elements, MsTime(1, 1), const []);
    line.length = onset;
    // Grace notes: their index before the main chord, or after the last one.
    for (var i = 0; i < line.events.length; i++) {
      if (!_isGrace(line.events[i].element)) continue;
      var j = i;
      while (j < line.events.length && _isGrace(line.events[j].element)) {
        j++;
      }
      final after = j >= line.events.length;
      for (var k = i; k < j; k++) {
        line.events[k].graceIndex = j - 1 - k;
        line.events[k].graceAfter = after;
      }
      i = j - 1;
    }
  }

  /// Every event of [staff], in time order, with its bar.
  Iterable<_Event> _eventsOf(int staff) sync* {
    for (final measureLines in _lines[staff]) {
      for (final line in measureLines) {
        yield* line.events;
      }
    }
  }

  /// The `<location>` from one event to another, as markup.
  String _location(_Event from, _Event to) {
    final parts = StringBuffer();
    final staves = to.staff - from.staff;
    final voices = to.voice - from.voice;
    final measures = to.measure - from.measure;
    final fractions = to.onset - from.onset;
    if (staves != 0) parts.write('<staves>$staves</staves>');
    if (voices != 0) parts.write('<voices>$voices</voices>');
    if (measures != 0) parts.write('<measures>$measures</measures>');
    if (!fractions.isZero) parts.write('<fractions>$fractions</fractions>');
    final toGrace = _isGrace(to.element) && !to.graceAfter;
    if (toGrace) parts.write('<grace>${to.graceIndex}</grace>');
    return '<location>$parts</location>';
  }

  // ---------------------------------------------------------------- ties

  void _resolveTies() {
    for (var s = 0; s < _staves.length; s++) {
      final byVoice = <int, List<_Event>>{};
      for (final e in _eventsOf(s)) {
        (byVoice[e.modelVoice] ??= []).add(e);
      }
      for (final events in byVoice.values) {
        for (var i = 0; i < events.length; i++) {
          final notes = _notesOf(events[i].element);
          for (var n = 0; n < notes.length; n++) {
            final tie = notes[n].tie;
            if (tie != TieType.start && tie != TieType.inner) continue;
            final target = _tieTarget(events, i, notes[n]);
            if (target == null) {
              _warnAt(
                s,
                events[i].measure,
                'a tie has no following note of the same pitch; it was not '
                'written.',
              );
              continue;
            }
            final to = target.event;
            (events[i].noteSpanners[n] ??= []).add(
              '<Spanner type="Tie"><Tie></Tie><next>'
              '${_location(events[i], to)}</next></Spanner>',
            );
            (to.noteSpanners[target.note] ??= []).add(
              '<Spanner type="Tie"><prev>${_location(to, events[i])}</prev>'
              '</Spanner>',
            );
          }
        }
      }
    }
  }

  List<Note> _notesOf(MusicalElement e) => switch (e) {
    Note() => [e],
    Chord(:final notes) => notes,
    _ => const [],
  };

  ({_Event event, int note})? _tieTarget(
    List<_Event> events,
    int from,
    Note source,
  ) {
    final grace = _isGrace(events[from].element);
    for (var j = from + 1; j < events.length; j++) {
      final e = events[j];
      if (e.element is Rest || e.element is Space) return null;
      if (!grace && _isGrace(e.element)) continue;
      final notes = _notesOf(e.element);
      for (var k = 0; k < notes.length; k++) {
        if (notes[k].pitch.midiNumber == source.pitch.midiNumber) {
          return (event: e, note: k);
        }
      }
      return null;
    }
    return null;
  }

  // --------------------------------------------------------------- slurs

  /// Pairs slur starts and ends per staff in time order, by number (a slur
  /// without a number is number 1), and writes them as spanners in the
  /// chords at both ends.
  void _resolveSlurs() {
    // A slur may go from one staff of a part to another (a piano's hands).
    final parts = <List<int>>[];
    var index = 0;
    for (final group in score.staffGroups) {
      if (group.staves.length > 1 && group.bracket == BracketType.brace) {
        parts.add([for (var i = 0; i < group.staves.length; i++) index + i]);
      } else {
        for (var i = 0; i < group.staves.length; i++) {
          parts.add([index + i]);
        }
      }
      index += group.staves.length;
    }
    for (final part in parts) {
      final s = part.first;
      final events = [for (final t in part) ..._eventsOf(t)];
      final ordered = events.asMap().entries.toList()
        ..sort((a, b) {
          final m = a.value.measure.compareTo(b.value.measure);
          if (m != 0) return m;
          final t = a.value.onset.compareTo(b.value.onset);
          return t != 0 ? t : a.key.compareTo(b.key);
        });
      // The latest open slur of the same staff and voice, else of the same
      // staff, else any (a slur from one hand to the other).
      int pick(List<_Event> stack, _Event end) {
        var i = stack.lastIndexWhere(
          (o) => o.staff == end.staff && o.modelVoice == end.modelVoice,
        );
        if (i < 0) i = stack.lastIndexWhere((o) => o.staff == end.staff);
        return i >= 0 ? i : stack.length - 1;
      }

      final open = <int, List<_Event>>{};
      for (final entry in ordered) {
        final event = entry.value;
        final marks = _slurMarks(event.element)
          ..sort(
            (a, b) => (a.type == SlurType.end ? 0 : 1).compareTo(
              b.type == SlurType.end ? 0 : 1,
            ),
          );
        for (final mark in marks) {
          final stack = open.putIfAbsent(mark.number, () => []);
          if (mark.type == SlurType.start) {
            stack.add(event);
            continue;
          }
          if (mark.type != SlurType.end) continue;
          if (stack.isEmpty) {
            _warnAt(s, event.measure, 'a slur end has no start; not written.');
            continue;
          }
          final start = stack.removeAt(pick(stack, event));
          if (identical(start, event)) continue;
          start.chordSpanners.add(
            '<Spanner type="Slur"><Slur></Slur><next>'
            '${_location(start, event)}</next></Spanner>',
          );
          event.chordSpanners.add(
            '<Spanner type="Slur"><prev>${_location(event, start)}</prev>'
            '</Spanner>',
          );
        }
      }
      for (final stack in open.values) {
        if (stack.isNotEmpty) {
          _warnAt(
            s,
            stack.first.measure,
            '${stack.length} slur(s) never end; not written.',
          );
        }
      }
    }
  }

  List<SlurEvent> _slurMarks(MusicalElement e) {
    final result = <SlurEvent>[];
    final notes = _notesOf(e);
    for (final n in notes) {
      if (n.slurs.isNotEmpty) {
        result.addAll(n.slurs);
      } else if (n.slur != null) {
        result.add(SlurEvent(number: 1, type: n.slur!));
      }
    }
    if (result.isEmpty && e is Chord && e.slur != null) {
      result.add(SlurEvent(number: 1, type: e.slur!));
    }
    // A slur written on several notes of one chord is one slur.
    final seen = <String>{};
    return [
      for (final r in result)
        if (seen.add('${r.number}:${r.type.name}')) r,
    ];
  }

  // ----------------------------------------------------- lines and voltas

  /// Hairpins, octave lines and voltas: spanners with an end the model does
  /// not keep (hairpins, octaves) or keeps as a separate marker (voltas).
  void _resolveLines() {
    for (var s = 0; s < _staves.length; s++) {
      // Annotations of the staff in time order, to find where a line ends.
      final marks =
          <({int measure, int voice, MsTime onset, MusicalElement e})>[];
      for (var m = 0; m < _lines[s].length; m++) {
        for (final line in _lines[s][m]) {
          for (final a in _annotationsOf(line)) {
            marks.add((measure: m, voice: line.index, onset: a.onset, e: a.e));
          }
        }
      }
      marks.sort((a, b) {
        final m = a.measure.compareTo(b.measure);
        return m != 0 ? m : a.onset.compareTo(b.onset);
      });
      for (var i = 0; i < marks.length; i++) {
        final mark = marks[i];
        final e = mark.e;
        if (e is Dynamic && e.isHairpin) {
          final end = marks
              .skip(i + 1)
              .where(
                (x) =>
                    x.e is Dynamic &&
                    x.measure <= mark.measure + 8 &&
                    (x.measure != mark.measure || x.onset > mark.onset),
              )
              .firstOrNull;
          _addLine(
            s,
            mark.measure,
            mark.voice,
            mark.onset,
            end == null
                ? (measure: mark.measure, onset: _lengths[mark.measure])
                : (measure: end.measure, onset: end.onset),
            'HairPin',
            '<HairPin><subtype>${e.type == DynamicType.diminuendo ? 1 : 0}</subtype></HairPin>',
          );
        } else if (e is OctaveMark) {
          final end = marks
              .skip(i + 1)
              .where((x) => x.e is OctaveMark)
              .firstOrNull;
          _addLine(
            s,
            mark.measure,
            mark.voice,
            mark.onset,
            end == null
                ? (measure: mark.measure, onset: _lengths[mark.measure])
                : (measure: end.measure, onset: end.onset),
            'Ottava',
            '<Ottava><subtype>${museScoreOttavaNames[e.type]}</subtype></Ottava>',
          );
        }
      }
    }
    _resolveVoltas();
  }

  /// Annotations of a voice with their onsets, and whether they stand before
  /// its first event ([leading]) or after its last one.
  List<({MsTime onset, MusicalElement e, bool leading, bool trailing})>
  _annotationsOf(_VoiceLine line) {
    final result =
        <({MsTime onset, MusicalElement e, bool leading, bool trailing})>[];
    var next = 0;
    void walk(List<MusicalElement> elements) {
      for (final e in elements) {
        if (e is Tuplet) {
          walk(e.elements);
          continue;
        }
        if (_isEvent(e)) {
          next++;
          continue;
        }
        final onset = next < line.events.length
            ? line.events[next].onset
            : line.length;
        result.add((
          onset: onset,
          e: e,
          leading: next == 0 && line.events.isNotEmpty,
          trailing: next >= line.events.length,
        ));
      }
    }

    walk(line.elements);
    return result;
  }

  void _addLine(
    int staff,
    int measure,
    int voice,
    MsTime onset,
    ({int measure, MsTime onset}) end,
    String type,
    String body,
  ) {
    final line = _voice(staff, measure, voice);
    final endLine = _voice(staff, end.measure, voice);
    final forward = _locationTo(measure, onset, end.measure, end.onset);
    final back = _locationTo(end.measure, end.onset, measure, onset);
    line.items.add(
      _Item(
        onset,
        (x) => x._out.write(
          '${'  ' * x._depth}<Spanner type="$type">$body'
          '<next>$forward</next></Spanner>\n',
        ),
        order: 1,
      ),
    );
    endLine.items.add(
      _Item(
        end.onset,
        (x) => x._out.write(
          '${'  ' * x._depth}<Spanner type="$type"><prev>$back</prev>'
          '</Spanner>\n',
        ),
        order: -1,
      ),
    );
  }

  String _locationTo(int fromMeasure, MsTime from, int toMeasure, MsTime to) {
    final parts = StringBuffer();
    if (toMeasure != fromMeasure) {
      parts.write('<measures>${toMeasure - fromMeasure}</measures>');
    }
    final fractions = to - from;
    if (!fractions.isZero) parts.write('<fractions>$fractions</fractions>');
    return '<location>$parts</location>';
  }

  /// The voice line [voice] of a bar, created (empty) when the bar has none.
  _VoiceLine _voice(int staff, int measure, int voice) {
    final lines = _lines[staff][measure];
    for (final line in lines) {
      if (line.index == voice) return line;
    }
    return lines.first;
  }

  /// Voltas from the VoltaBracket markers of the first staff that has any:
  /// one at the start of a bar opens a volta, one after the bar's events
  /// closes it; a volta with no closing marker ends before the next volta or
  /// at the next end-repeat barline.
  void _resolveVoltas() {
    for (var s = 0; s < _staves.length; s++) {
      final opens = <({int measure, VoltaBracket volta})>[];
      final closes = <int, VoltaBracket>{};
      for (var m = 0; m < _lines[s].length; m++) {
        for (final line in _lines[s][m]) {
          for (final a in _annotationsOf(line)) {
            final e = a.e;
            if (e is! VoltaBracket) continue;
            if (a.trailing && !a.leading) {
              closes[m] = e;
            } else {
              opens.add((measure: m, volta: e));
            }
          }
        }
      }
      if (opens.isEmpty) continue;
      for (var i = 0; i < opens.length; i++) {
        final start = opens[i].measure;
        final volta = opens[i].volta;
        final limit = i + 1 < opens.length
            ? opens[i + 1].measure - 1
            : _measureCount - 1;
        var end = -1;
        var closed = true;
        for (var m = start; m <= limit; m++) {
          final close = closes[m];
          if (close != null && close.number == volta.number) {
            end = m;
            closed = !close.hasOpenEnd;
            break;
          }
        }
        if (end < 0) {
          end = start;
          for (var m = start; m <= limit && m < start + 8; m++) {
            if (_endsRepeat(s, m)) {
              end = m;
              break;
            }
          }
          closed = _endsRepeat(s, end);
        }
        final label = volta.label ?? '${volta.number}.';
        final body =
            '<Volta><endHookType>${closed ? 1 : 0}</endHookType>'
            '<beginText>${_escape(label)}</beginText>'
            '<endings>${volta.number}</endings></Volta>';
        final endsAtScoreEnd = end + 1 >= _measureCount;
        final target = endsAtScoreEnd
            ? (measure: end, onset: _lengths[end])
            : (measure: end + 1, onset: MsTime.zero);
        _addLine(0, start, 0, MsTime.zero, target, 'Volta', body);
      }
      return;
    }
  }

  bool _endsRepeat(int staff, int measure) {
    for (final line in _lines[staff][measure]) {
      for (final a in _annotationsOf(line)) {
        final e = a.e;
        if (e is Barline &&
            (e.type == BarlineType.repeatBackward ||
                e.type == BarlineType.repeatBoth)) {
          return true;
        }
      }
    }
    return false;
  }

  // -------------------------------------------------------------- content

  void _staffContent(int s) {
    _xml.open('Staff', {'id': '${s + 1}'});
    if (s == 0) _titleFrame();
    var running = 0;
    var offset = 0;
    for (var m = 0; m < _measureCount; m++) {
      final staff = _staves[s];
      final measure = m < staff.measures.length ? staff.measures[m] : null;
      final attributes = <String, String>{};
      final length = _lengths[m];
      if (length != _meters[m]) attributes['len'] = '$length';
      _xml.open('Measure', attributes);
      // Bar properties live on the first staff, shared by all of them.
      final implicit = _staves.any(
        (st) => m < st.measures.length && st.measures[m].isImplicit,
      );
      if (implicit) {
        if (s == 0) _xml.text('irregular', 1);
      } else {
        running++;
        final number = _staves.first.measures.length > m
            ? _staves.first.measures[m].number
            : measure?.number;
        if (number != null && number != running + offset) {
          if (s == 0) _xml.text('noOffset', number - running);
          offset = number - running;
        }
      }
      final lines = _lines[s][m];
      if (s == 0) {
        var start = false;
        var end = false;
        for (var t = 0; t < _staves.length; t++) {
          final r = _repeats(_lines[t][m]);
          start = start || r.start;
          end = end || r.end;
        }
        if (start) _xml.empty('startRepeat');
        if (end) _xml.text('endRepeat', 2);
      }
      _measureMarks(s, m, lines);
      if (s == 0 && m + 1 < _measureCount) {
        var next = MeasureBreak.none;
        for (final st in _staves) {
          if (m + 1 < st.measures.length &&
              st.measures[m + 1].breakBefore.index > next.index) {
            next = st.measures[m + 1].breakBefore;
          }
        }
        if (next != MeasureBreak.none) {
          _xml.open('LayoutBreak');
          _xml.text('subtype', next == MeasureBreak.page ? 'page' : 'line');
          _xml.close('LayoutBreak');
        }
      }
      if (s == 0 && m == 0) {
        final first = staff.measures.isEmpty ? null : staff.measures.first;
        if (first != null && first.breakBefore != MeasureBreak.none) {
          _warnAt(s, m, 'a break before the first bar was not written.');
        }
      }
      final sorted = List.of(lines)..sort((a, b) => a.index.compareTo(b.index));
      if (sorted.isEmpty || sorted.first.index != 0) {
        sorted.insert(0, _VoiceLine(0, const []));
      }
      var expected = 0;
      for (final line in sorted) {
        while (expected < line.index) {
          _xml.empty('voice');
          expected++;
        }
        _voiceContent(s, m, line, length);
        expected++;
      }
      _xml.close('Measure');
    }
    _xml.close('Staff');
  }

  void _titleFrame() {
    final texts = <String, String?>{
      'title': score.title,
      'subtitle': score.subtitle,
      'composer': score.composer,
      'poet': score.lyricist,
    };
    if (texts.values.every((t) => t == null || t.isEmpty)) return;
    _xml.open('VBox');
    _xml.text('height', 10);
    _xml.text('boxAutoSize', 0);
    for (final entry in texts.entries) {
      final value = entry.value;
      if (value == null || value.isEmpty) continue;
      _xml.open('Text');
      _xml.text('style', entry.key);
      _xml.text('text', value);
      _xml.close('Text');
    }
    _xml.close('VBox');
  }

  ({bool start, bool end}) _repeats(List<_VoiceLine> lines) {
    var start = false;
    var end = false;
    for (final line in lines) {
      for (final a in _annotationsOf(line)) {
        final e = a.e;
        if (e is! Barline) continue;
        switch (e.type) {
          case BarlineType.repeatForward:
            if (a.onset.isZero) start = true;
          case BarlineType.repeatBackward:
            end = true;
          case BarlineType.repeatBoth:
            end = true;
          default:
            break;
        }
      }
    }
    return (start: start, end: end);
  }

  /// Whether a repeat mark is written as staff text rather than as a jump or
  /// marker: when it has words and stands where a marker would not (a
  /// marker is read at the start of its bar, a jump or Fine at its end), as
  /// "Fine" typed as staff text in the middle of a bar.
  bool _repeatAsText(
    ({MsTime onset, MusicalElement e, bool leading, bool trailing}) a,
  ) {
    final e = a.e;
    if (e is! RepeatMark || e.label == null) return false;
    final atStart = switch (e.type) {
      RepeatType.segno ||
      RepeatType.segnoSquare ||
      RepeatType.coda ||
      RepeatType.codaSquare => true,
      _ => false,
    };
    return atStart ? !a.leading : !a.trailing;
  }

  /// Jumps and markers of a bar.
  void _measureMarks(int s, int m, List<_VoiceLine> lines) {
    for (final line in lines) {
      for (final a in _annotationsOf(line)) {
        final e = a.e;
        if (e is! RepeatMark || _repeatAsText(a)) continue;
        switch (e.type) {
          case RepeatType.segno:
          case RepeatType.segnoSquare:
          case RepeatType.coda:
          case RepeatType.codaSquare:
          case RepeatType.fine:
          case RepeatType.toCoda:
            final (label, symbol, left) = switch (e.type) {
              RepeatType.segno => ('segno', 'segno', true),
              RepeatType.segnoSquare => ('varsegno', 'segnoSerpent1', true),
              RepeatType.coda => ('codab', 'coda', true),
              RepeatType.codaSquare => ('varcoda', 'codaSquare', true),
              RepeatType.fine => ('fine', null, false),
              _ => ('coda', null, false),
            };
            _xml.open('Marker');
            _xml.text('style', left ? 'repeat_left' : 'repeat_right');
            if (symbol != null) {
              _xml.raw('text', '<sym>$symbol</sym>');
            } else {
              _xml.text(
                'text',
                e.label ?? (e.type == RepeatType.fine ? 'Fine' : 'To Coda'),
              );
            }
            final markerLabel = e.type == RepeatType.toCoda ? 'tocoda' : label;
            _xml.text('label', markerLabel);
            _xml.text('markerType', markerLabel);
            _xml.close('Marker');
          case RepeatType.daCapo:
          case RepeatType.daCapoAlFine:
          case RepeatType.daCapoAlCoda:
          case RepeatType.dalSegno:
          case RepeatType.dalSegnoAlFine:
          case RepeatType.dalSegnoAlCoda:
            final fromStart =
                e.type == RepeatType.daCapo ||
                e.type == RepeatType.daCapoAlFine ||
                e.type == RepeatType.daCapoAlCoda;
            final until = switch (e.type) {
              RepeatType.daCapoAlFine || RepeatType.dalSegnoAlFine => 'fine',
              RepeatType.daCapoAlCoda || RepeatType.dalSegnoAlCoda => 'coda',
              _ => 'end',
            };
            final text =
                e.label ??
                '${fromStart ? 'D.C.' : 'D.S.'}'
                    '${until == 'fine' ? ' al Fine' : (until == 'coda' ? ' al Coda' : '')}';
            _xml.open('Jump');
            _xml.text('style', 'repeat_right');
            _xml.text('text', text);
            _xml.text('jumpTo', fromStart ? 'start' : 'segno');
            _xml.text('playUntil', until);
            _xml.text('continueAt', until == 'coda' ? 'codab' : '');
            _xml.close('Jump');
          default:
            _warnAt(
              s,
              m,
              'RepeatMark ${e.type.name} has no MuseScore form; not written.',
            );
        }
      }
    }
  }

  // ----------------------------------------------------------------- voice

  void _voiceContent(int s, int m, _VoiceLine line, MsTime length) {
    _xml.open('voice');
    // Items in time order: annotations of the voice, then its events.
    // In a voice with no events every annotation stands at onset 0; a
    // barline there closes the bar.
    final annotations = [
      for (final a in _annotationsOf(line))
        a.e is Barline && a.trailing && line.events.isEmpty
            ? (onset: length, e: a.e, leading: false, trailing: true)
            : a,
    ];
    final pending = <_Item>[
      for (final a in annotations)
        if (_annotationWriter(s, m, line, a) case final write?)
          _Item(_chordSymbolOnset(a.e, a.onset, length) ?? a.onset, write),
      ...line.items,
    ];
    // Stable by onset, then order.
    final indexed = pending.indexed.toList()
      ..sort((a, b) {
        final t = a.$2.onset.compareTo(b.$2.onset);
        if (t != 0) return t;
        final o = a.$2.order.compareTo(b.$2.order);
        return o != 0 ? o : a.$1.compareTo(b.$1);
      });
    final items = [for (final i in indexed) i.$2];

    var cursor = MsTime.zero;
    var next = 0;
    final openTuplets = <Tuplet>[];
    void moveTo(MsTime onset) {
      if (onset == cursor) return;
      _xml.raw('location', '<fractions>${onset - cursor}</fractions>');
      cursor = onset;
    }

    void flushItems(MsTime upTo, {bool inclusive = true}) {
      while (next < items.length &&
          (inclusive ? items[next].onset <= upTo : items[next].onset < upTo)) {
        moveTo(items[next].onset);
        items[next].write(_xml);
        next++;
      }
    }

    for (var i = 0; i < line.events.length; i++) {
      final event = line.events[i];
      // Close tuplets this event is not in.
      var common = 0;
      while (common < openTuplets.length &&
          common < event.tuplets.length &&
          identical(openTuplets[common], event.tuplets[common])) {
        common++;
      }
      while (openTuplets.length > common) {
        openTuplets.removeLast();
        _xml.empty('endTuplet');
      }
      flushItems(event.onset);
      moveTo(event.onset);
      // Fermatas are written in front of the chord or rest they mark.
      for (final o in _ornamentsOf(event.element)) {
        if (o.type == OrnamentType.fermata ||
            o.type == OrnamentType.fermataBelow ||
            o.type == OrnamentType.fermataBelowInverted) {
          _xml.open('Fermata');
          _xml.text(
            'subtype',
            o.type == OrnamentType.fermata ? 'fermataAbove' : 'fermataBelow',
          );
          _xml.close('Fermata');
        }
      }
      for (var t = common; t < event.tuplets.length; t++) {
        final tuplet = event.tuplets[t];
        _tupletStart(tuplet, s, m);
        openTuplets.add(tuplet);
      }
      _writeEvent(s, m, line, event, length);
      // In voices 2-4 a gap is the jump of the next <location>, not a rest.
      if (event.element is! Space || line.index == 0) {
        cursor = cursor + event.length;
      }
    }
    while (openTuplets.isNotEmpty) {
      openTuplets.removeLast();
      _xml.empty('endTuplet');
    }
    // A first voice fills its bar.
    if (line.index == 0 && cursor < length) {
      // A chord symbol inside the last note moves the cursor back.
      final end = cursor;
      flushItems(end, inclusive: false);
      moveTo(end);
      _fillWithRests(length - cursor, measureRest: line.events.isEmpty);
      cursor = length;
    }
    flushItems(length);
    if (next < items.length) {
      flushItems(items.last.onset);
    }
    // MuseScore 4 closes a score with a final barline unless the last bar
    // says otherwise; a model with no closing barline gets a plain one.
    if (line.index == 0 &&
        m == _measureCount - 1 &&
        !annotations.any((a) => a.e is Barline && a.trailing)) {
      moveTo(length);
      _xml.empty('BarLine');
    }
    _xml.close('voice');
  }

  void _fillWithRests(MsTime gap, {required bool measureRest}) {
    if (measureRest) {
      _xml.open('Rest');
      _xml.text('visible', 0);
      _xml.text('durationType', 'measure');
      _xml.text('duration', '$gap');
      _xml.close('Rest');
      return;
    }
    for (final duration in _split(gap)) {
      _xml.open('Rest');
      _xml.text('visible', 0);
      _durationTags(duration);
      _xml.close('Rest');
    }
  }

  /// [gap] as written durations, longest first.
  List<Duration> _split(MsTime gap) {
    final result = <Duration>[];
    var rest = gap;
    for (final type in museScoreDurationNames.keys) {
      final length = museScoreDurationLength(Duration(type));
      while (rest >= length) {
        result.add(Duration(type));
        rest = rest - length;
      }
    }
    return result;
  }

  void _durationTags(Duration duration) {
    var type = duration.type;
    if (!museScoreDurationNames.containsKey(type)) {
      _warn(
        'Duration ${type.name} has no MuseScore form; written as the '
        'nearest one.',
      );
      type = type == DurationType.maxima
          ? DurationType.long
          : DurationType.thousandTwentyFourth;
    }
    _xml.text('durationType', museScoreDurationNames[type]!);
    if (duration.dots > 0) _xml.text('dots', duration.dots.clamp(1, 4));
  }

  void _tupletStart(Tuplet tuplet, int s, int m) {
    var written = MsTime.zero;
    for (final e in tuplet.elements) {
      written = written + _writtenLength(e);
    }
    final base = written.isZero
        ? null
        : museScoreDurationOf(written * MsTime(1, tuplet.actualNotes));
    _xml.open('Tuplet');
    _xml.text('normalNotes', tuplet.normalNotes);
    _xml.text('actualNotes', tuplet.actualNotes);
    var baseType = base?.type;
    if (base == null || base.dots > 0) {
      baseType = _firstType(tuplet) ?? DurationType.eighth;
    }
    _xml.text('baseNote', museScoreDurationNames[baseType] ?? 'eighth');
    if (tuplet.bracketConfig?.show == false) _xml.text('bracketType', 2);
    if (tuplet.numberConfig?.showAsRatio == true) _xml.text('numberType', 1);
    _xml.open('Number');
    _xml.text('style', 'tuplet');
    _xml.text(
      'text',
      tuplet.numberConfig?.showAsRatio == true
          ? '${tuplet.actualNotes}:${tuplet.normalNotes}'
          : '${tuplet.actualNotes}',
    );
    _xml.close('Number');
    _xml.close('Tuplet');
  }

  MsTime _writtenLength(MusicalElement e) {
    if (e is Tuplet) {
      var sum = MsTime.zero;
      for (final c in e.elements) {
        sum = sum + _writtenLength(c);
      }
      return e.actualNotes > 0
          ? sum * MsTime(e.normalNotes, e.actualNotes)
          : sum;
    }
    if (!_isEvent(e) || _isGrace(e)) return MsTime.zero;
    return switch (e) {
      Note(:final duration) => museScoreDurationLength(duration),
      Chord(:final duration) => museScoreDurationLength(duration),
      Rest(:final duration) => museScoreDurationLength(duration),
      Space(:final duration) => museScoreDurationLength(duration),
      _ => MsTime.zero,
    };
  }

  DurationType? _firstType(Tuplet tuplet) {
    for (final e in tuplet.elements) {
      if (e is Note) return e.duration.type;
      if (e is Chord) return e.duration.type;
      if (e is Rest) return e.duration.type;
    }
    return null;
  }

  List<Ornament> _ornamentsOf(MusicalElement e) => switch (e) {
    Note(:final ornaments) => ornaments,
    Chord(:final ornaments, :final notes) => [
      ...ornaments,
      for (final n in notes)
        for (final o in n.ornaments)
          if (!ornaments.any((c) => c.type == o.type)) o,
    ],
    Rest(:final ornaments) => ornaments,
    _ => const [],
  };

  void _writeEvent(
    int s,
    int m,
    _VoiceLine line,
    _Event event,
    MsTime barLength,
  ) {
    final e = event.element;
    if (e is Space) {
      if (line.index == 0) {
        _xml.open('Rest');
        _xml.text('visible', 0);
        _durationTags(e.duration);
        _xml.close('Rest');
      }
      // In voices 2-4 a gap is the jump of the next <location>.
      return;
    }
    if (e is Rest) {
      final measureRest =
          line.events.where((x) => x.element is! Space).length == 1 &&
          event.onset.isZero &&
          event.tuplets.isEmpty &&
          (event.length == barLength ||
              (e.duration.type == DurationType.whole &&
                  e.duration.dots == 0 &&
                  museScoreDurationOf(barLength) == null));
      _xml.open('Rest');
      if (measureRest) {
        _xml.text('durationType', 'measure');
        _xml.text('duration', '$barLength');
      } else {
        _durationTags(e.duration);
      }
      for (final o in e.ornaments) {
        if (o.type != OrnamentType.fermata &&
            o.type != OrnamentType.fermataBelow &&
            o.type != OrnamentType.fermataBelowInverted) {
          _warnAt(s, m, 'a ${o.type.name} on a rest was not written.');
        }
      }
      _xml.close('Rest');
      return;
    }

    final notes = _notesOf(e);
    final duration = e is Chord ? e.duration : (e as Note).duration;
    final first = notes.first;
    final articulations = e is Chord
        ? [
            ...e.articulations,
            for (final n in notes)
              for (final a in n.articulations)
                if (!e.articulations.contains(a)) a,
          ]
        : first.articulations;
    final beam = _beamHint(e);

    _xml.open('Chord');
    if (event.length != museScoreDurationLength(duration) &&
        !_isGrace(e) &&
        event.tuplets.isEmpty) {
      _xml.text('duration', '${event.length}');
    }
    _durationTags(duration);
    if (_isGrace(e)) {
      final tag = event.graceAfter
          ? switch (duration.type) {
              DurationType.sixteenth => 'grace16after',
              DurationType.thirtySecond => 'grace32after',
              _ => 'grace8after',
            }
          : switch (duration.type) {
              DurationType.quarter => 'grace4',
              DurationType.sixteenth => 'grace16',
              DurationType.thirtySecond => 'grace32',
              _ => 'acciaccatura',
            };
      _xml.empty(tag);
    }
    final beamMode = switch (beam) {
      BeamType.start => 'begin',
      BeamType.inner || BeamType.end => 'mid',
      null => _beamBreak(line, event) ? 'no' : null,
    };
    if (beamMode != null) _xml.text('BeamMode', beamMode);
    if (first.crossStaffMove != 0) {
      _xml.text('staffMove', first.crossStaffMove.clamp(-1, 1));
    }
    final syllables = first.syllables ?? const <Syllable>[];
    for (var i = 0; i < syllables.length; i++) {
      final syl = syllables[i];
      _xml.open('Lyrics');
      if (i > 0) _xml.text('no', i);
      final syllabic = switch (syl.type) {
        SyllableType.initial => 'begin',
        SyllableType.middle => 'middle',
        SyllableType.terminal => 'end',
        _ => null,
      };
      if (syllabic != null) _xml.text('syllabic', syllabic);
      if (syl.italic) {
        _xml.raw('text', '<i>${_escape(syl.text)}</i>');
      } else {
        _xml.text('text', syl.text);
      }
      _xml.close('Lyrics');
    }
    for (final a in articulations) {
      final name = museScoreArticulationName(a);
      if (name == null) {
        _warnAt(s, m, 'articulation ${a.name} has no MuseScore form.');
        continue;
      }
      _xml.open('Articulation');
      _xml.text('subtype', name);
      _xml.close('Articulation');
    }
    for (final o in _ornamentsOf(e)) {
      switch (o.type) {
        case OrnamentType.fermata:
        case OrnamentType.fermataBelow:
        case OrnamentType.fermataBelowInverted:
          break; // written in front of the chord
        case OrnamentType.arpeggio:
          _xml.open('Arpeggio');
          _xml.text('subtype', 0);
          _xml.close('Arpeggio');
        default:
          final name = museScoreOrnamentName(o.type);
          if (name == null) {
            _warnAt(s, m, 'ornament ${o.type.name} has no MuseScore form.');
            break;
          }
          _xml.open('Ornament');
          final accidental = switch (o.type) {
            OrnamentType.trillSharp => 'accidentalSharp',
            OrnamentType.trillFlat => 'accidentalFlat',
            OrnamentType.trillNatural => 'accidentalNatural',
            _ => null,
          };
          if (accidental != null) {
            _xml.open('Accidental');
            _xml.text('subtype', accidental);
            _xml.text('placement', 'above');
            _xml.close('Accidental');
          }
          _xml.text('subtype', name);
          _xml.close('Ornament');
      }
    }
    if (first.tremoloStrokes > 0) {
      _xml.open('TremoloSingleChord');
      _xml.text('subtype', switch (first.tremoloStrokes) {
        1 => 'r8',
        2 => 'r16',
        3 => 'r32',
        _ => 'r64',
      });
      _xml.close('TremoloSingleChord');
    }
    for (final spanner in event.chordSpanners) {
      _xml._out.write('${'  ' * _xml._depth}$spanner\n');
    }
    final transposition = _transpositions[s];
    final tab = _staves[s].isTablature;
    for (var n = 0; n < notes.length; n++) {
      final note = notes[n];
      _xml.open('Note');
      final accidental = note.pitch.accidentalType;
      if (accidental != null) {
        final name = museScoreAccidentalNames[accidental];
        if (name != null) {
          _xml.open('Accidental');
          if (note.accidentalParenthesis != AccidentalParenthesis.none) {
            _xml.text(
              'bracket',
              note.accidentalParenthesis == AccidentalParenthesis.parentheses
                  ? 1
                  : 2,
            );
            _xml.text('role', 1);
          }
          _xml.text('subtype', name);
          _xml.close('Accidental');
        } else {
          _warnAt(s, m, 'accidental ${accidental.name} was not written.');
        }
      }
      for (final spanner in event.noteSpanners[n] ?? const <String>[]) {
        _xml._out.write('${'  ' * _xml._depth}$spanner\n');
      }
      final pitch = _pitchTags(note.pitch, transposition, s, m);
      _xml.text('pitch', pitch.midi);
      _xml.text('tpc', pitch.tpc);
      if (pitch.tpc2 != null) _xml.text('tpc2', pitch.tpc2!);
      if (tab && note.tabFret != null && note.tabString != null) {
        _xml.text('fret', note.tabFret!);
        _xml.text('string', note.tabString! - 1);
      }
      _xml.close('Note');
    }
    _xml.close('Chord');
  }

  /// Whether a chord with no beam in the model must say so, because the chord
  /// before it closed a beam the model set by hand.
  bool _beamBreak(_VoiceLine line, _Event event) {
    final i = line.events.indexOf(event);
    for (var j = i - 1; j >= 0; j--) {
      final prev = line.events[j].element;
      if (_isGrace(prev)) continue;
      final beam = _beamHint(prev);
      return beam == BeamType.end || beam == BeamType.inner;
    }
    return false;
  }

  /// The author's beam hint of a note or chord. An exporter writes the hint
  /// the model was given, never a layout decision (ADR-005), so the file
  /// does not depend on whether the score was laid out.
  BeamType? _beamHint(MusicalElement e) =>
      e is Note ? e.beam : (e is Chord ? e.beam ?? e.notes.first.beam : null);

  /// MIDI pitch and tonal pitch classes of a written pitch: MuseScore stores
  /// the concert pitch, its spelling (`tpc`) and, on a transposing staff, the
  /// written spelling (`tpc2`).
  ({int midi, int tpc, int? tpc2}) _pitchTags(
    Pitch pitch,
    ({int diatonic, int chromatic})? transposition,
    int s,
    int m,
  ) {
    final alter = pitch.alter.round();
    final written = pitch.midiNumber;
    final writtenTpc =
        museScoreTpc(pitch.step, alter) ?? _fallbackTpc(written, s, m);
    if (transposition == null) {
      return (midi: written.clamp(0, 127), tpc: writtenTpc, tpc2: null);
    }
    final concert = written + transposition.chromatic;
    var concertTpc =
        writtenTpc +
        museScoreTranspositionFifths(
          transposition.diatonic,
          transposition.chromatic,
        );
    while (concertTpc > 33) {
      concertTpc -= 12;
    }
    while (concertTpc < -1) {
      concertTpc += 12;
    }
    return (midi: concert.clamp(0, 127), tpc: concertTpc, tpc2: writtenTpc);
  }

  int _fallbackTpc(int midi, int s, int m) {
    _warnAt(s, m, 'a pitch beyond double sharps and flats was respelled.');
    const sharps = [14, 21, 16, 23, 18, 13, 20, 15, 22, 17, 24, 19];
    return sharps[midi % 12];
  }

  // ---------------------------------------------------------- annotations

  /// The writer of one annotation of a voice, or null when it is written
  /// elsewhere (bar elements, spanners) or not at all.
  void Function(_Xml)? _annotationWriter(
    int s,
    int m,
    _VoiceLine line,
    ({MsTime onset, MusicalElement e, bool leading, bool trailing}) a,
  ) {
    final e = a.e;
    final onset = a.onset;
    if (e is RepeatMark && _repeatAsText(a)) {
      return (x) {
        x.open('StaffText');
        x.text('text', e.label!);
        x.close('StaffText');
      };
    }
    if (e is Clef) {
      final name = museScoreClefNames[e.clefType]!;
      return (x) {
        x.open('Clef');
        x.text('concertClefType', name);
        x.text('transposingClefType', name);
        x.close('Clef');
      };
    }
    if (e is KeySignature) {
      final t = _transpositions[s];
      var concert = e.count;
      if (t != null) {
        concert += museScoreTranspositionFifths(t.diatonic, t.chromatic);
        while (concert > 7) {
          concert -= 12;
        }
        while (concert < -7) {
          concert += 12;
        }
      }
      return (x) {
        x.open('KeySig');
        x.text('concertKey', concert);
        if (t != null) x.text('actualKey', e.count);
        final mode = e.mode;
        if (mode != null && mode != KeyMode.none) x.text('mode', mode.name);
        x.close('KeySig');
      };
    }
    if (e is TimeSignature) {
      if (e.isFreeTime) {
        _warnAt(s, m, 'a free-time meter was not written.');
        return null;
      }
      return (x) {
        x.open('TimeSig');
        final common = e.displayCommonTimeSignatureGlyphs;
        if (common && e.numerator == 4 && e.denominator == 4) {
          x.text('subtype', 1);
        } else if (common && e.numerator == 2 && e.denominator == 2) {
          x.text('subtype', 2);
        }
        x.text('sigN', e.numerator);
        x.text('sigD', e.denominator);
        final groups = e.additiveGroups;
        if (groups != null && groups.length > 1) {
          x.text('textN', groups.map((g) => g.numerator).join('+'));
          x.text('textD', e.denominator);
        }
        x.close('TimeSig');
      };
    }
    if (e is Dynamic) {
      if (e.isHairpin) return null; // a spanner
      if (e.type == DynamicType.crescendo || e.type == DynamicType.diminuendo) {
        final text = e.customText;
        final end = (measure: m, onset: _lengths[m]);
        final forward = _locationTo(m, onset, end.measure, end.onset);
        final back = _locationTo(end.measure, end.onset, m, onset);
        final subtype = e.type == DynamicType.crescendo ? 2 : 3;
        line.items.add(
          _Item(
            end.onset,
            (x) => x._out.write(
              '${'  ' * x._depth}<Spanner type="HairPin"><prev>$back</prev>'
              '</Spanner>\n',
            ),
            order: -1,
          ),
        );
        return (x) => x._out.write(
          '${'  ' * x._depth}<Spanner type="HairPin"><HairPin>'
          '<subtype>$subtype</subtype>'
          '${text == null ? '' : '<beginText>${_escape(text)}</beginText>'}'
          '</HairPin><next>$forward</next></Spanner>\n',
        );
      }
      final name = museScoreDynamicName(e.type);
      return (x) {
        x.open('Dynamic');
        if (name != null) {
          x.text('subtype', name);
          final velocity = _velocity(name);
          if (velocity != null) x.text('velocity', velocity);
        } else {
          x.text('subtype', 'other-dynamics');
          x.text('text', e.customText ?? e.type.name);
        }
        x.close('Dynamic');
      };
    }
    if (e is TempoMark) {
      if (e.bpm == null) {
        _warnAt(s, m, 'a tempo mark with no speed was written at 120.');
      }
      final bpm = e.bpm ?? 120;
      final quartersPerMinute = bpm * e.beatUnit.value / 0.25;
      final symbol =
          museScoreMetronomeSymbols[e.beatUnit] ?? 'metNoteQuarterUp';
      final words = e.text == null ? '' : _escape(e.text!);
      final markup = e.showMetronome && e.bpm != null
          ? '${words.isEmpty ? '' : '$words '}<sym>$symbol</sym> = $bpm'
          : words;
      return (x) {
        x.open('Tempo');
        x.text('tempo', _number(quartersPerMinute / 60));
        x.text('followText', 1);
        x.raw('text', markup);
        x.close('Tempo');
      };
    }
    if (e is ChordSymbol) return _chordSymbolWriter(e);
    if (e is MusicText) {
      if (e.type == TextType.rehearsal) {
        return (x) {
          x.open('RehearsalMark');
          x.text('text', e.text);
          x.close('RehearsalMark');
        };
      }
      if (e.type == TextType.chord) {
        final harmony = _harmony(e.text);
        if (harmony != null) {
          return (x) {
            x.open('Harmony');
            x.open('harmonyInfo');
            x.text('root', harmony.root);
            if (harmony.name.isNotEmpty) x.text('name', harmony.name);
            if (harmony.bass != null) x.text('base', harmony.bass!);
            x.close('harmonyInfo');
            x.close('Harmony');
          };
        }
      }
      return (x) {
        x.open('StaffText');
        if (e.placement == TextPlacement.below) x.text('placement', 'below');
        x.text('text', e.text);
        x.close('StaffText');
      };
    }
    if (e is Breath) {
      return (x) {
        x.open('Breath');
        x.text('symbol', switch (e.type) {
          BreathType.tick => 'breathMarkTick',
          BreathType.upbow => 'breathMarkUpbow',
          BreathType.caesura => 'caesura',
          BreathType.shortCaesura => 'caesuraShort',
          BreathType.longCaesura => 'caesuraThick',
          _ => 'breathMarkComma',
        });
        x.close('Breath');
      };
    }
    if (e is Caesura) {
      return (x) {
        x.open('Breath');
        x.text('symbol', switch (e.type) {
          BreathType.shortCaesura => 'caesuraShort',
          BreathType.longCaesura => 'caesuraThick',
          _ => 'caesura',
        });
        x.close('Breath');
      };
    }
    if (e is Barline) {
      switch (e.type) {
        case BarlineType.repeatForward:
        case BarlineType.repeatBackward:
        case BarlineType.repeatBoth:
          return null; // bar flags
        case BarlineType.none:
          _warnAt(s, m, 'an invisible barline was not written.');
          return null;
        default:
          final name = museScoreBarlineNames[e.type];
          if (name == null) {
            _warnAt(s, m, 'barline ${e.type.name} has no MuseScore form.');
            return null;
          }
          if (line.index != 0) {
            _warnAt(s, m, 'a barline outside the first voice was dropped.');
            return null;
          }
          if (onset.isZero) {
            _warnAt(s, m, 'a barline at the start of a bar was not written.');
            return null;
          }
          return (x) {
            x.open('BarLine');
            x.text('subtype', name);
            x.close('BarLine');
          };
      }
    }
    if (e is OctaveMark || e is VoltaBracket || e is RepeatMark) {
      return null; // spanners and bar elements
    }
    _warnAt(s, m, '${e.runtimeType} has no MuseScore form; not written.');
    return null;
  }

  static int? _velocity(String dynamic) => switch (dynamic) {
    'ppp' => 16,
    'pp' => 33,
    'p' => 49,
    'mp' => 64,
    'mf' => 80,
    'f' => 96,
    'ff' => 112,
    'fff' => 126,
    'sfz' || 'sffz' || 'rfz' => 112,
    'fp' || 'sfp' => 96,
    _ => null,
  };

  static String _number(double value) {
    final rounded = (value * 1e6).roundToDouble() / 1e6;
    if (rounded == rounded.truncateToDouble()) return '${rounded.toInt()}';
    return rounded.toString();
  }

  /// A [ChordSymbol] as a `<Harmony>`: the root and bass as tonal pitch
  /// classes and the rest of the symbol ([ChordSymbol.suffix]) as `name`,
  /// the text MuseScore prints after the root. A symbol with no root (N.C.,
  /// literal text) keeps its whole text in `name`. The fretted
  /// [ChordSymbol.chordShape] is not written.
  void Function(_Xml) _chordSymbolWriter(ChordSymbol e) {
    final root = e.root == null
        ? null
        : museScoreTpc(e.root!.step, e.root!.alter);
    final bass = e.bass == null
        ? null
        : museScoreTpc(e.bass!.step, e.bass!.alter);
    final name = root == null ? e.text : e.suffix;
    return (x) {
      x.open('Harmony');
      if (!e.visible) x.text('visible', 0);
      if (e.placement == TextPlacement.below) x.text('placement', 'below');
      x.open('harmonyInfo');
      if (root != null) x.text('root', root);
      if (name.isNotEmpty) x.text('name', name);
      if (root != null && bass != null) x.text('base', bass);
      x.close('harmonyInfo');
      x.close('Harmony');
    };
  }

  /// Where a chord symbol inside a note stands: its [ChordSymbol.offset]
  /// from the start of the bar, when that falls in the bar and is not
  /// [onset] already. MuseScore reaches it with a `<location>` back from
  /// the end of the note.
  static MsTime? _chordSymbolOnset(
    MusicalElement e,
    MsTime onset,
    MsTime length,
  ) {
    if (e is! ChordSymbol) return null;
    final offset = e.offset;
    if (offset == null || offset < 0 || offset > length.value) return null;
    final at = _fraction(offset);
    return at == null || at == onset || at > length ? null : at;
  }

  /// [value] as a fraction with a denominator up to 1920 (a 128th-note
  /// grid with triplets and quintuplets), or null when it is not one.
  static MsTime? _fraction(double value) {
    for (var d = 1; d <= 1920; d++) {
      final n = (value * d).round();
      if ((n / d - value).abs() < 1e-9) return MsTime(n, d);
    }
    return null;
  }

  /// A chord symbol's root, quality and bass as MuseScore's `harmonyInfo`.
  ({int root, String name, int? bass})? _harmony(String text) {
    final match = RegExp(
      r'^([A-G])([#b]{0,2})(.*?)(?:/([A-G])([#b]{0,2}))?$',
    ).firstMatch(text.trim());
    if (match == null) return null;
    int? tpc(String? step, String? accidentals) {
      if (step == null) return null;
      final a = accidentals ?? '';
      final alter = '#'.allMatches(a).length - 'b'.allMatches(a).length;
      return museScoreTpc(step, alter);
    }

    final root = tpc(match.group(1), match.group(2));
    if (root == null) return null;
    return (
      root: root,
      name: match.group(3) ?? '',
      bass: tpc(match.group(4), match.group(5)),
    );
  }
}
