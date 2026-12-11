// lib/src/parsers/mei_import_support.dart
// What the MEI importer reads beyond its original scope: the encoding
// `MeiExporter` writes, which is also what Verovio and other MEI 5 tools
// write. Kept apart from the importer so its own code changes only at a few
// call sites.

part of 'parser_support.dart';

/// MEI control events, layer events and attributes that `_MeiImportParser`
/// did not read, for one staff of one document.
///
/// * Control events of a `<measure>` (`<dynam>`, `<hairpin>`, `<dir>`,
///   `<reh>`, `<tempo>`, `<repeatMark>`, `<breath>`, `<caesura>`, `<octave>`,
///   `<harm>`/`<fb>`) are placed in front of the event their `@startid`
///   names, or of the first event at their `@tstamp`, or at the end of their
///   layer when the timestamp is past the last event.
/// * Ornaments (`<trill>`, `<mordent>`, `<turn>`, `<fermata>`, `<ornam>`,
///   `<arpeg>`, `<gliss>`) attach to the note, chord or rest they start on.
/// * `<slur>` and `<tie>` are indexed over the whole document, so a slur
///   that crosses a barline keeps its end.
/// * `<scoreDef>`/`<staffDef>` between bars change the clef, key and meter.
/// * `<accid>` and `<artic>` children, `@accid.ges` as the sounding pitch
///   only, MEI articulation tokens, `@grace`, `@staff` (cross-staff),
///   `@stem.mod` (tremolo), `@beam` and beams around tuplets.
/// * `<space>`, `<mRest>`, `<mSpace>`, and `<clef>`, `<keySig>`,
///   `<meterSig>`, `<bTrem>`, `<fTrem>` inside a layer.
class _MeiImportExtras {
  _MeiImportExtras(this.staffIndex);

  final int staffIndex;
  int get _staffN => staffIndex + 1;

  // Document scope.
  final Map<String, SlurType> _slurType = <String, SlurType>{};
  final Map<String, List<SlurEvent>> _slurEvents = <String, List<SlurEvent>>{};
  final Map<String, TieType> _tieType = <String, TieType>{};
  final Map<XmlElement, List<MusicalElement>> _changes =
      Map<XmlElement, List<MusicalElement>>.identity();
  final Map<XmlElement, int> _meterUnit = Map<XmlElement, int>.identity();

  // Measure scope.
  final Map<XmlElement, List<MusicalElement>> _before =
      Map<XmlElement, List<MusicalElement>>.identity();
  final Map<XmlElement, List<Ornament>> _ornaments =
      Map<XmlElement, List<Ornament>>.identity();
  final Map<XmlElement, List<MusicalElement>> _trailing =
      Map<XmlElement, List<MusicalElement>>.identity();

  static String? _ref(String? raw) {
    if (raw == null) return null;
    final first = raw.trim().split(RegExp(r'\s+')).first;
    if (first.isEmpty) return null;
    final hash = first.lastIndexOf('#');
    return hash >= 0 ? first.substring(hash + 1) : first;
  }

  // ------------------------------------------------------------ document

  void beginDocument(XmlElement score) {
    for (final slur in score.findAllElements('slur')) {
      final start = _ref(slur.getAttribute('startid'));
      final end = _ref(slur.getAttribute('endid'));
      final number = _asInt(slur.getAttribute('n'));
      if (start != null) {
        _slurType[start] = SlurType.start;
        if (number != null) {
          (_slurEvents[start] ??= []).add(
            SlurEvent(number: number, type: SlurType.start),
          );
        }
      }
      if (end != null) {
        _slurType[end] = SlurType.end;
        if (number != null) {
          (_slurEvents[end] ??= []).add(
            SlurEvent(number: number, type: SlurType.end),
          );
        }
      }
    }
    for (final tie in score.findAllElements('tie')) {
      final start = _ref(tie.getAttribute('startid'));
      final end = _ref(tie.getAttribute('endid'));
      if (start != null) {
        _tieType[start] = _tieType[start] == TieType.end
            ? TieType.inner
            : TieType.start;
      }
      if (end != null) {
        _tieType[end] = _tieType[end] == TieType.start
            ? TieType.inner
            : TieType.end;
      }
    }

    // Changes between bars, and the meter unit in force in every bar.
    final initial = score.findAllElements('scoreDef').firstOrNull;
    var unit = 4;
    if (initial != null) {
      unit = _unitOf(initial) ?? unit;
    }
    var pending = <MusicalElement>[];
    for (final node in score.descendants.whereType<XmlElement>()) {
      final name = node.name.local;
      if (name == 'measure') {
        if (pending.isNotEmpty) _changes[node] = pending;
        pending = <MusicalElement>[];
        _meterUnit[node] = unit;
        // A <meterSig> inside the bar changes the unit from there on.
        final inner = node
            .findAllElements('meterSig')
            .where((m) => _staffOf(m) == _staffN)
            .lastOrNull;
        if (inner != null) {
          unit = _asInt(inner.getAttribute('unit')) ?? unit;
        }
        continue;
      }
      if (identical(node, initial) || _hasAncestor(node, initial)) continue;
      if (name == 'scoreDef') {
        final change = _changeFrom(node);
        pending.addAll(change);
        for (final e in change) {
          if (e is TimeSignature) unit = e.denominator;
        }
      } else if (name == 'staffDef' && !_hasAncestorNamed(node, 'scoreDef')) {
        if ((_asInt(node.getAttribute('n')) ?? 0) == _staffN) {
          final change = _defElements(node, null);
          pending.addAll(change);
          for (final e in change) {
            if (e is TimeSignature) unit = e.denominator;
          }
        }
      }
    }
  }

  int? _unitOf(XmlElement scoreDef) {
    final staffDef = scoreDef
        .findAllElements('staffDef')
        .where((d) => _asInt(d.getAttribute('n')) == _staffN)
        .firstOrNull;
    return (staffDef == null ? null : _meiDefMeter(staffDef)?.denominator) ??
        _meiDefMeter(scoreDef)?.denominator;
  }

  static bool _hasAncestor(XmlNode node, XmlElement? ancestor) {
    if (ancestor == null) return false;
    for (var p = node.parent; p != null; p = p.parent) {
      if (identical(p, ancestor)) return true;
    }
    return false;
  }

  static bool _hasAncestorNamed(XmlNode node, String name) {
    for (var p = node.parent; p != null; p = p.parent) {
      if (p is XmlElement && p.name.local == name) return true;
    }
    return false;
  }

  /// Staff number of an element inside a `<staff>`, or null.
  static int? _staffOf(XmlNode node) {
    for (var p = node.parent; p != null; p = p.parent) {
      if (p is XmlElement && p.name.local == 'staff') {
        return _asInt(p.getAttribute('n'));
      }
    }
    return null;
  }

  /// Clef, key and meter a `<scoreDef>` between bars sets for this staff.
  List<MusicalElement> _changeFrom(XmlElement scoreDef) {
    final staffDef = scoreDef
        .findAllElements('staffDef')
        .where((d) => _asInt(d.getAttribute('n')) == _staffN)
        .firstOrNull;
    return _defElements(staffDef, scoreDef);
  }

  List<MusicalElement> _defElements(
    XmlElement? staffDef,
    XmlElement? scoreDef,
  ) {
    final clef = staffDef == null ? null : _meiDefClef(staffDef);
    final key =
        (staffDef == null ? null : _meiDefKey(staffDef)) ??
        (scoreDef == null ? null : _meiDefKey(scoreDef));
    final meter =
        (staffDef == null ? null : _meiDefMeter(staffDef)) ??
        (scoreDef == null ? null : _meiDefMeter(scoreDef));
    return <MusicalElement>[?clef, ?key, ?meter];
  }

  /// Clef/key/meter changes written before [measure].
  List<MusicalElement> changesBefore(XmlElement measure) =>
      _changes[measure] ?? const <MusicalElement>[];

  // ------------------------------------------------------------- measure

  /// Reads the control events of [measure] that belong to [staff].
  void beginMeasure(XmlElement measure, XmlElement staff) {
    _before.clear();
    _ornaments.clear();
    _trailing.clear();

    final byId = <String, XmlElement>{};
    for (final e in staff.descendants.whereType<XmlElement>()) {
      final id = e.getAttribute('xml:id');
      if (id != null) byId[id] = e;
    }
    final layers = staff.findElements('layer').toList();
    final unit = _meterUnit[measure] ?? 4;

    for (final control in measure.children.whereType<XmlElement>()) {
      final name = control.name.local;
      if (!_controlNames.contains(name)) continue;

      // The event the control starts on, in this staff.
      XmlElement? target;
      XmlElement? layer;
      // With @tstamp: where the control stands and where the event it is
      // put before starts (the end of the layer when none follows), in
      // whole notes from the start of the bar.
      double? at;
      double? eventOnset;
      final startId = _ref(control.getAttribute('startid'));
      if (startId != null) {
        target = byId[startId];
        if (target == null) continue; // another staff's event
      } else {
        final staves = (control.getAttribute('staff') ?? '1')
            .trim()
            .split(RegExp(r'\s+'))
            .map(int.tryParse);
        if (!staves.contains(_staffN)) continue;
        final tstamp = double.tryParse(control.getAttribute('tstamp') ?? '');
        if (tstamp == null || layers.isEmpty) continue;
        final layerN = _asInt(control.getAttribute('layer'));
        layer =
            layers
                .where((l) => _asInt(l.getAttribute('n')) == layerN)
                .firstOrNull ??
            layers.first;
        at = (tstamp - 1) / unit;
        final found = _eventAt(layer, at);
        target = found.event;
        eventOnset = found.onset;
      }

      if (_ornamentNames.contains(name)) {
        if (target == null) continue;
        final ornament = _ornament(control);
        if (ornament != null) (_ornaments[target] ??= []).add(ornament);
        continue;
      }

      var element = _controlElement(control);
      if (element == null) continue;
      // A chord symbol in the middle of a note stands before the next
      // event and says where it belongs.
      if (element is ChordSymbol &&
          at != null &&
          eventOnset != null &&
          (at - eventOnset).abs() > 1e-6) {
        element = element.copyWith(offset: at);
      }
      if (target != null) {
        // A control on a chord tone stands in front of the chord.
        final parent = target.parent;
        if (parent is XmlElement && parent.name.local == 'chord') {
          target = parent;
        }
        (_before[target] ??= []).add(element);
      } else {
        (_trailing[layer!] ??= []).add(element);
      }
    }
  }

  static const Set<String> _ornamentNames = <String>{
    'fermata',
    'trill',
    'mordent',
    'turn',
    'ornam',
    'arpeg',
    'gliss',
  };

  static const Set<String> _controlNames = <String>{
    ..._ornamentNames,
    'dynam',
    'hairpin',
    'dir',
    'reh',
    'tempo',
    'repeatMark',
    'breath',
    'caesura',
    'octave',
    'harm',
  };

  /// The first event of [layer] whose onset (in whole notes) is at or after
  /// [onset] (null when the layer ends before it), and that event's onset
  /// (or the layer's end).
  ({XmlElement? event, double onset}) _eventAt(XmlElement layer, double onset) {
    XmlElement? found;
    var cursor = 0.0;
    bool walk(XmlElement parent, double scale) {
      for (final child in parent.children.whereType<XmlElement>()) {
        final name = child.name.local;
        if (name == 'tuplet') {
          final num = _asInt(child.getAttribute('num')) ?? 3;
          final numbase = _asInt(child.getAttribute('numbase')) ?? 2;
          if (walk(child, scale * numbase / num)) return true;
        } else if (const {
          'beam',
          'bTrem',
          'fTrem',
          'graceGrp',
        }.contains(name)) {
          if (walk(child, scale)) return true;
        } else if (const {
          'note',
          'rest',
          'chord',
          'space',
          'mRest',
          'mSpace',
        }.contains(name)) {
          if (cursor >= onset - 1e-6) {
            found = child;
            return true;
          }
          if (child.getAttribute('grace') == null) {
            cursor += _durationValue(child) * scale;
          }
        }
      }
      return false;
    }

    walk(layer, 1.0);
    return (event: found, onset: cursor);
  }

  static double _durationValue(XmlElement event) {
    final type = _meiDurationType(event.getAttribute('dur'));
    if (type == null) return 0;
    final dots = _asInt(event.getAttribute('dots')) ?? 0;
    return Duration(type, dots: dots).realValue;
  }

  MusicalElement? _controlElement(XmlElement control) {
    final text = control.innerText.trim();
    final place = switch (_normalizeToken(control.getAttribute('place'))) {
      'below' => TextPlacement.below,
      'within' => TextPlacement.inside,
      _ => TextPlacement.above,
    };
    // A dynamic without @place is left to the engraver (below an
    // instrument, above a sung staff); MEI's default of "above" applies to
    // text directions only.
    final dynamicPlace = switch (_normalizeToken(
      control.getAttribute('place'),
    )) {
      'above' => TextPlacement.above,
      'below' => TextPlacement.below,
      _ => null,
    };
    switch (control.name.local) {
      case 'dynam':
        if (text.isEmpty) return null;
        final type = _meiDynamicType(text);
        return type == null
            ? Dynamic(
                type: DynamicType.custom,
                customText: text,
                placement: dynamicPlace,
              )
            : Dynamic(type: type, placement: dynamicPlace);
      case 'hairpin':
        final form = _normalizeToken(control.getAttribute('form'));
        return Dynamic(
          type: form == 'dim' || form == 'decres'
              ? DynamicType.diminuendo
              : DynamicType.crescendo,
          isHairpin: true,
          placement: dynamicPlace,
        );
      case 'dir':
        if (text.isEmpty) return null;
        final type = _parseEnumByName(
          TextType.values,
          control.getAttribute('type'),
        );
        if (type == null) {
          final repeat = _parseRepeatType(text);
          if (repeat != null) return RepeatMark(type: repeat, label: text);
        }
        final rend = control.findElements('rend').firstOrNull;
        return MusicText(
          text: text,
          type: type ?? TextType.expression,
          placement: place,
          bold: rend?.getAttribute('fontweight') == 'bold' ? true : null,
          italic: rend?.getAttribute('fontstyle') == 'italic' ? true : null,
        );
      case 'reh':
        if (text.isEmpty) return null;
        return MusicText(
          text: text,
          type: TextType.rehearsal,
          placement: place,
        );
      case 'tempo':
        final bpm = _asDouble(
          control.getAttribute('mm') ?? control.getAttribute('midi.bpm'),
        );
        if (bpm == null && text.isEmpty) return null;
        return TempoMark(
          beatUnit:
              _meiDurationType(
                control.getAttribute('mm.unit') ?? control.getAttribute('unit'),
              ) ??
              DurationType.quarter,
          bpm: bpm?.round(),
          text: text.isEmpty ? null : text,
        );
      case 'repeatMark':
        return _meiRepeatMark(control);
      case 'breath':
        return Breath(type: BreathType.comma);
      case 'caesura':
        return Caesura();
      case 'octave':
        return _meiOctaveMark(control);
      case 'harm':
        final fb = control.findElements('fb').firstOrNull;
        if (fb != null) {
          return FiguredBass(
            figures: [for (final f in fb.findElements('f')) _figure(f)],
            above: _normalizeToken(control.getAttribute('place')) == 'above',
          );
        }
        if (text.isEmpty) return null;
        if (control.getAttribute('type') == 'analysis') {
          return HarmonicLabel(symbol: text);
        }
        return ChordSymbol.parse(text, placement: place);
    }
    return null;
  }

  static FigureElement _figure(XmlElement f) {
    var text = f.innerText.trim();
    var accidental = FigureAccidental.none;
    const accidentals = <String, FigureAccidental>{
      '𝄪': FigureAccidental.doubleSharp,
      '𝄫': FigureAccidental.doubleFlat,
      '♯': FigureAccidental.sharp,
      '#': FigureAccidental.sharp,
      '♭': FigureAccidental.flat,
      'b': FigureAccidental.flat,
      '♮': FigureAccidental.natural,
    };
    for (final entry in accidentals.entries) {
      if (text.startsWith(entry.key)) {
        accidental = entry.value;
        text = text.substring(entry.key.length);
        break;
      }
    }
    var suffix = f.getAttribute('extender') == 'true'
        ? FigureSuffix.extender
        : FigureSuffix.none;
    if (text.endsWith('/')) {
      suffix = FigureSuffix.slash;
      text = text.substring(0, text.length - 1);
    } else if (text.endsWith('\\')) {
      suffix = FigureSuffix.tick;
      text = text.substring(0, text.length - 1);
    }
    return FigureElement(
      numeral: text.isEmpty ? null : text,
      accidental: accidental,
      suffix: suffix,
    );
  }

  Ornament? _ornament(XmlElement control) {
    final below = _normalizeToken(control.getAttribute('place')) == 'below';
    final named = _parseEnumByName(
      OrnamentType.values,
      control.getAttribute('type'),
    );
    OrnamentType? type = named;
    switch (control.name.local) {
      case 'trill':
        type ??= switch (control.getAttribute('accidupper')) {
          'f' => OrnamentType.trillFlat,
          's' => OrnamentType.trillSharp,
          'n' => OrnamentType.trillNatural,
          _ => OrnamentType.trill,
        };
      case 'mordent':
        type ??= _normalizeToken(control.getAttribute('form')) == 'upper'
            ? OrnamentType.invertedMordent
            : OrnamentType.mordent;
      case 'turn':
        type ??= _normalizeToken(control.getAttribute('form')) == 'lower'
            ? OrnamentType.turnInverted
            : OrnamentType.turn;
      case 'fermata':
        final inverted = _normalizeToken(control.getAttribute('form')) == 'inv';
        return Ornament(
          type: inverted
              ? OrnamentType.fermataBelow
              : (below
                    ? OrnamentType.fermataBelowInverted
                    : OrnamentType.fermata),
        );
      case 'arpeg':
        type = OrnamentType.arpeggio;
      case 'gliss':
        type ??= OrnamentType.glissando;
      case 'ornam':
        type ??= _parseOrnamentType(control.innerText.trim());
    }
    if (type == null) return null;
    return Ornament(type: type, above: !below);
  }

  /// Elements to place in front of [child]: for a container, those of its
  /// first event, so a tuplet's leading dynamic stays outside the tuplet.
  List<MusicalElement> takeBefore(XmlElement child) {
    final event = _firstEvent(child);
    if (event == null) return const <MusicalElement>[];
    return _before.remove(event) ?? const <MusicalElement>[];
  }

  static XmlElement? _firstEvent(XmlElement element) {
    const events = {'note', 'rest', 'chord', 'space', 'mRest', 'mSpace'};
    if (events.contains(element.name.local)) return element;
    for (final child in element.children.whereType<XmlElement>()) {
      final found = _firstEvent(child);
      if (found != null) return found;
    }
    return null;
  }

  /// Control events placed after the last event of [layer].
  List<MusicalElement> takeTrailing(XmlElement layer) =>
      _trailing.remove(layer) ?? const <MusicalElement>[];

  // -------------------------------------------------------------- events

  /// Reads the layer elements the importer's own switch does not know.
  void appendOther(
    XmlElement child,
    void Function(MusicalElement element) append,
    void Function(XmlElement inner) recurse,
  ) {
    switch (child.name.local) {
      case 'space':
        final type = _meiDurationType(child.getAttribute('dur'));
        if (type == null) return;
        append(
          Space(
            duration: Duration(
              type,
              dots: _asInt(child.getAttribute('dots')) ?? 0,
            ),
          )..xmlId = child.getAttribute('xml:id'),
        );
      case 'mRest':
        append(
          Rest(
            duration: const Duration(DurationType.whole),
            ornaments: _ornaments[child] ?? const <Ornament>[],
          )..xmlId = child.getAttribute('xml:id'),
        );
      case 'mSpace':
        append(MeasureSpace());
      case 'clef':
        final clef = _meiClef(child);
        if (clef != null) append(clef);
      case 'keySig':
        final key = _meiKeySignature(child);
        if (key != null) append(key);
      case 'meterSig':
        final meter = _meiTimeSignature(child);
        if (meter != null) append(meter);
      case 'meterSigGrp':
        final meter = _meiMeterSigGrp(child);
        if (meter != null) append(meter);
      case 'bTrem':
      case 'fTrem':
      case 'graceGrp':
        for (final inner in child.children.whereType<XmlElement>()) {
          recurse(inner);
        }
    }
  }

  /// Beam position of [element] inside the nearest `<beam>` around it,
  /// counting the notes and chords of nested tuplets too; otherwise its
  /// `@beam`. Grace notes inside a beam of ordinary notes are not part of
  /// it. `decided` is false when MEI says nothing, so the importer's own
  /// value stands.
  static ({bool decided, BeamType? type}) _beamOf(XmlElement element) {
    bool isGrace(XmlElement e) => e.getAttribute('grace') != null;
    for (var p = element.parent; p is XmlElement; p = p.parent) {
      final name = p.name.local;
      if (name == 'layer') break;
      if (name != 'beam') continue;
      var beamable = <XmlElement>[];
      void collect(XmlElement parent) {
        for (final c in parent.children.whereType<XmlElement>()) {
          final n = c.name.local;
          if (n == 'note' || n == 'chord') {
            beamable.add(c);
          } else {
            collect(c);
          }
        }
      }

      collect(p);
      if (beamable.any((e) => !isGrace(e))) {
        if (isGrace(element)) {
          return (decided: true, type: _beamAttribute(element));
        }
        beamable = beamable.where((e) => !isGrace(e)).toList();
      }
      if (beamable.length < 2) break;
      final index = beamable.indexWhere((e) => identical(e, element));
      if (index < 0) break;
      return (
        decided: true,
        type: index == 0
            ? BeamType.start
            : (index == beamable.length - 1 ? BeamType.end : BeamType.inner),
      );
    }
    final type = _beamAttribute(element);
    return (decided: type != null, type: type);
  }

  static BeamType? _beamAttribute(XmlElement element) {
    final raw = element.getAttribute('beam')?.trim();
    if (raw == null || raw.isEmpty) return null;
    return switch (raw[0]) {
      'i' => BeamType.start,
      'm' => BeamType.inner,
      't' => BeamType.end,
      _ => _parseBeamType(raw),
    };
  }

  /// The note as the original importer built it, completed with what it did
  /// not read.
  Note? refineNote(XmlElement element, Note? note, {bool inChord = false}) {
    if (note == null) return null;
    final id = element.getAttribute('xml:id');

    final accid = element.findElements('accid').firstOrNull;
    final writtenRaw =
        element.getAttribute('accid') ?? accid?.getAttribute('accid');
    var written = _meiWrittenAccidental(writtenRaw);
    String? customGlyph;
    final glyph = accid?.getAttribute('glyph.name');
    if (written == null && glyph != null) {
      written = accidentalToGlyph.entries
          .where((e) => e.value == glyph)
          .firstOrNull
          ?.key;
      if (written == null) {
        written = AccidentalType.custom;
        customGlyph = glyph;
      }
    }
    final gesturalRaw =
        element.getAttribute('accid.ges') ?? accid?.getAttribute('accid.ges');
    final gestural = _meiGesturalAlter(gesturalRaw);
    final alter =
        gestural ?? (written == null ? 0.0 : accidentalToAlter[written] ?? 0.0);
    final parenthesis = switch (accid?.getAttribute('enclose')) {
      'paren' => AccidentalParenthesis.parentheses,
      'brack' => AccidentalParenthesis.brackets,
      _ => AccidentalParenthesis.none,
    };

    final artics = _meiArticulations(element);
    final ornaments = <Ornament>[
      ...note.ornaments,
      ...?_ornaments[element],
      ...artics.ornaments,
    ];

    final strokes = RegExp(
      r'^(\d)slash$',
    ).firstMatch(element.getAttribute('stem.mod') ?? '');
    final staff = _asInt(element.getAttribute('staff'));
    final durationType = _meiDurationType(element.getAttribute('dur'));

    final refined = Note(
      pitch: Pitch(
        step: note.pitch.step,
        octave: note.pitch.octave,
        alter: alter,
        accidentalType: written,
        customAccidentalGlyph: customGlyph,
      ),
      duration: durationType == null || inChord
          ? note.duration
          : Duration(durationType, dots: note.duration.dots),
      beam: inChord ? null : _beamOrDefault(element, note.beam),
      articulations: artics.articulations ?? note.articulations,
      tie: (id == null ? null : _tieType[id]) ?? note.tie,
      slur: (id == null ? null : _slurType[id]) ?? note.slur,
      slurs: id == null ? const [] : (_slurEvents[id] ?? const []),
      ornaments: ornaments,
      voice: note.voice,
      tremoloStrokes: strokes == null ? 0 : int.parse(strokes.group(1)!),
      isGraceNote: note.isGraceNote,
      syllables: _meiSyllables(element) ?? note.syllables,
      accidentalParenthesis: parenthesis,
      crossStaffMove: staff == null ? 0 : staff - _staffN,
      tabFret: note.tabFret,
      tabString: note.tabString,
    )..xmlId = id;
    return refined;
  }

  Chord? refineChord(XmlElement element, Chord? chord) {
    if (chord == null) return null;
    final id = element.getAttribute('xml:id');
    final grace = element.getAttribute('grace') != null;
    final noteElements = element
        .findElements('note')
        .where(
          (n) =>
              n.getAttribute('pname') != null && n.getAttribute('oct') != null,
        )
        .toList();
    final notes = <Note>[
      for (var i = 0; i < chord.notes.length; i++)
        if (i < noteElements.length)
          _withChordValues(
            refineNote(noteElements[i], chord.notes[i], inChord: true)!,
            chord.duration,
            grace,
          )
        else
          chord.notes[i],
    ];
    final artics = _meiArticulations(element);
    final durationType = _meiDurationType(element.getAttribute('dur'));
    final duration = durationType == null
        ? chord.duration
        : Duration(durationType, dots: chord.duration.dots);
    return Chord(
      notes: [
        for (final n in notes)
          durationType == null ? n : _withChordValues(n, duration, grace),
      ],
      duration: duration,
      articulations: artics.articulations ?? chord.articulations,
      tie: chord.tie ?? notes.firstOrNull?.tie,
      slur:
          (id == null ? null : _slurType[id]) ??
          chord.slur ??
          notes.firstOrNull?.slur,
      beam: _beamOrDefault(element, chord.beam),
      ornaments: [
        ...chord.ornaments,
        ...?_ornaments[element],
        ...artics.ornaments,
      ],
      voice: chord.voice,
    )..xmlId = id;
  }

  static BeamType? _beamOrDefault(XmlElement element, BeamType? fallback) {
    final beam = _beamOf(element);
    return beam.decided ? beam.type : fallback;
  }

  static Note _withChordValues(Note n, Duration duration, bool grace) => Note(
    pitch: n.pitch,
    duration: duration,
    beam: n.beam,
    articulations: n.articulations,
    tie: n.tie,
    slur: n.slur,
    slurs: n.slurs,
    ornaments: n.ornaments,
    voice: n.voice,
    tremoloStrokes: n.tremoloStrokes,
    isGraceNote: grace || n.isGraceNote,
    syllables: n.syllables,
    accidentalParenthesis: n.accidentalParenthesis,
    crossStaffMove: n.crossStaffMove,
    tabFret: n.tabFret,
    tabString: n.tabString,
  )..xmlId = n.xmlId;

  Rest refineRest(XmlElement element, Rest rest) {
    final durationType = _meiDurationType(element.getAttribute('dur'));
    return Rest(
      duration: durationType == null
          ? rest.duration
          : Duration(durationType, dots: rest.duration.dots),
      ornaments: [...rest.ornaments, ...?_ornaments[element]],
    )..xmlId = element.getAttribute('xml:id');
  }

  /// Lyrics with the italic flag of a `<rend fontstyle="italic">`.
  static List<Syllable>? _meiSyllables(XmlElement note) {
    final base = _parseMeiVerses(note);
    if (base == null) return null;
    final italic = <String>{
      for (final syl in note.findAllElements('syl'))
        if (syl
            .findElements('rend')
            .any((r) => r.getAttribute('fontstyle') == 'italic'))
          syl.innerText.trim(),
    };
    if (italic.isEmpty) return base;
    return [
      for (final s in base)
        Syllable(text: s.text, type: s.type, italic: italic.contains(s.text)),
    ];
  }

  /// Articulations from `@artic` and `<artic>` children, and the ornaments
  /// MEI spells as articulations. `articulations` is null when the element
  /// has neither, so the importer's own reading stands.
  static ({List<ArticulationType>? articulations, List<Ornament> ornaments})
  _meiArticulations(XmlElement element) {
    final children = element.findElements('artic').toList();
    final attribute = element.getAttribute('artic');
    if (attribute == null && children.isEmpty) {
      return (articulations: null, ornaments: const <Ornament>[]);
    }
    final articulations = <ArticulationType>[];
    final ornaments = <Ornament>[];
    void token(String raw) {
      final artic = _meiArticTokens[raw];
      if (artic != null) {
        articulations.add(artic);
        return;
      }
      final ornament = _meiArticOrnaments[raw];
      if (ornament != null) {
        ornaments.add(Ornament(type: ornament));
        return;
      }
      // The model's own names, as earlier versions of this importer read.
      articulations.addAll(_parseArticulationList(raw));
    }

    for (final raw in (attribute ?? '').trim().split(RegExp(r'\s+'))) {
      if (raw.isNotEmpty) token(raw);
    }
    for (final artic in children) {
      final named = _parseEnumByName(
        ArticulationType.values,
        artic.getAttribute('type'),
      );
      if (named != null) {
        articulations.add(named);
        continue;
      }
      for (final raw in (artic.getAttribute('artic') ?? '').trim().split(
        RegExp(r'\s+'),
      )) {
        if (raw.isNotEmpty) token(raw);
      }
    }
    return (articulations: articulations, ornaments: ornaments);
  }

  // -------------------------------------------------------------- groups

  /// The staff groups of an MEI `<staffGrp>` tree: one group per nested
  /// `<staffGrp>`, and a plain group per `<staffDef>` outside them. Null when
  /// the tree does not account for exactly [staves].
  static List<StaffGroup>? staffGroups(XmlElement? score, List<Staff> staves) {
    final root = score
        ?.findAllElements('scoreDef')
        .firstOrNull
        ?.findElements('staffGrp')
        .firstOrNull;
    if (root == null) return null;

    StaffGroup group(XmlElement staffGrp, List<Staff> members) {
      final bracket = members.length > 1
          ? switch (_normalizeToken(staffGrp.getAttribute('symbol'))) {
              'brace' => BracketType.brace,
              'bracket' || 'bracketsq' => BracketType.bracket,
              'line' => BracketType.line,
              _ => BracketType.none,
            }
          : BracketType.none;
      final thru = staffGrp.getAttribute('bar.thru');
      return StaffGroup(
        staves: members,
        bracket: bracket,
        name: _meiLabel(staffGrp, 'label'),
        abbreviation: _meiLabel(staffGrp, 'labelAbbr'),
        connectBarlines: thru == null ? null : thru == 'true',
      );
    }

    final nested = root.findElements('staffGrp').isNotEmpty;
    if (!nested) {
      if (root.findAllElements('staffDef').length != staves.length) {
        return null;
      }
      return [group(root, staves)];
    }

    final groups = <StaffGroup>[];
    var next = 0;
    for (final child in root.children.whereType<XmlElement>()) {
      final name = child.name.local;
      final count = name == 'staffGrp'
          ? child.findAllElements('staffDef').length
          : (name == 'staffDef' ? 1 : 0);
      if (count == 0) continue;
      if (next + count > staves.length) return null;
      final members = staves.sublist(next, next + count);
      next += count;
      groups.add(
        name == 'staffGrp'
            ? group(child, members)
            : StaffGroup(staves: members),
      );
    }
    return next == staves.length ? groups : null;
  }
}

/// MEI `@dur` (CMN and mensural values).
DurationType? _meiDurationType(String? raw) {
  if (raw == null) return null;
  return switch (raw.trim()) {
    'maxima' => DurationType.maxima,
    'long' || 'longa' => DurationType.long,
    'breve' || 'brevis' => DurationType.breve,
    '1' || 'semibrevis' => DurationType.whole,
    '2' || 'minima' => DurationType.half,
    '4' || 'semiminima' => DurationType.quarter,
    '8' || 'fusa' => DurationType.eighth,
    '16' || 'semifusa' => DurationType.sixteenth,
    '32' => DurationType.thirtySecond,
    '64' => DurationType.sixtyFourth,
    '128' => DurationType.oneHundredTwentyEighth,
    '256' => DurationType.twoHundredFiftySixth,
    '512' => DurationType.fiveHundredTwelfth,
    '1024' => DurationType.thousandTwentyFourth,
    '2048' => DurationType.twoThousandFortyEighth,
    _ => _parseDurationType(raw),
  };
}

AccidentalType? _meiWrittenAccidental(String? raw) {
  if (raw == null) return null;
  return switch (raw.trim()) {
    'n' => AccidentalType.natural,
    's' => AccidentalType.sharp,
    'f' => AccidentalType.flat,
    'x' || 'ss' => AccidentalType.doubleSharp,
    'ff' => AccidentalType.doubleFlat,
    'ts' || 'xs' || 'sx' => AccidentalType.tripleSharp,
    'tf' => AccidentalType.tripleFlat,
    '1qs' => AccidentalType.quarterToneSharp,
    '1qf' => AccidentalType.quarterToneFlat,
    '3qs' => AccidentalType.threeQuarterToneSharp,
    '3qf' => AccidentalType.threeQuarterToneFlat,
    _ => _parseAccidentalType(raw),
  };
}

double? _meiGesturalAlter(String? raw) {
  if (raw == null) return null;
  return switch (raw.trim()) {
    'n' => 0.0,
    's' => 1.0,
    'f' => -1.0,
    'ss' || 'x' => 2.0,
    'ff' => -2.0,
    'ts' => 3.0,
    'tf' => -3.0,
    _ => null,
  };
}

DynamicType? _meiDynamicType(String text) {
  return switch (text.trim()) {
    'sffz' => DynamicType.sforzandoFF,
    'cresc.' || 'cresc' => DynamicType.crescendo,
    'dim.' || 'dim' || 'decresc.' => DynamicType.diminuendo,
    'n' => DynamicType.niente,
    'subito' => DynamicType.subito,
    'possibile' => DynamicType.possibile,
    'meno mosso' => DynamicType.menoMosso,
    'più mosso' => DynamicType.piuMosso,
    _ => _parseDynamicType(text),
  };
}

const Map<String, ArticulationType> _meiArticTokens =
    <String, ArticulationType>{
      'stacc': ArticulationType.staccato,
      'stacciss': ArticulationType.staccatissimo,
      'acc': ArticulationType.accent,
      'marc': ArticulationType.strongAccent,
      'ten': ArticulationType.tenuto,
      'upbow': ArticulationType.upBow,
      'dnbow': ArticulationType.downBow,
      'harm': ArticulationType.harmonics,
      'lhpizz': ArticulationType.pizzicato,
      'snap': ArticulationType.snap,
      'stop': ArticulationType.stopped,
      'open': ArticulationType.open,
    };

const Map<String, OrnamentType> _meiArticOrnaments = <String, OrnamentType>{
  'scoop': OrnamentType.scoop,
  'fall': OrnamentType.fall,
  'doit': OrnamentType.doit,
  'plop': OrnamentType.plop,
  'bend': OrnamentType.bend,
  'shake': OrnamentType.shake,
  'dbltongue': OrnamentType.doubleTongue,
  'trpltongue': OrnamentType.tripleTongue,
};
