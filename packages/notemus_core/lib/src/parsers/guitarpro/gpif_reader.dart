// lib/src/parsers/guitarpro/gpif_reader.dart
//
// Reader for GPIF, the XML document inside Guitar Pro 6 (`.gpx`) and Guitar
// Pro 7/8 (`.gp`) files, written from the documented element structure and
// checked against real files. It fills a [GpSong].
//
// GPIF is normalised: the score lists master bars; each master bar lists one
// bar id per track; a bar lists up to four voice ids; a voice lists beat ids;
// a beat names a rhythm and lists note ids. Every list is resolved here
// against its id table, so a dangling id is skipped (with a warning) and a
// table entry reused many times cannot multiply the work without bound: the
// number of beats materialised is capped against the size of the document.

import 'dart:math' as math;

import 'package:xml/xml.dart';

import '../import_guard.dart';
import 'gp_song.dart';

/// Reads GPIF [source] (the `score.gpif` of a `.gpx` or `.gp` file).
GpSong readGpif(
  String source, {
  required GpFileKind kind,
  List<String>? warnings,
  ImportLimits limits = ImportLimits.defaults,
}) => _GpifReader(source, kind, warnings, limits).read();

String _text(XmlElement? e) => e?.innerText.trim() ?? '';

/// The exact text of a field: its CDATA sections when it has any (they keep
/// leading and trailing spaces), else its trimmed text.
String _raw(XmlElement? e) {
  if (e == null) return '';
  final cdata = e.children.whereType<XmlCDATA>();
  if (cdata.isNotEmpty) return cdata.map((c) => c.value).join();
  return e.innerText.trim();
}

int? _int(String? s) => s == null ? null : int.tryParse(s.trim());

double? _double(String? s) {
  final v = s == null ? null : double.tryParse(s.trim());
  return v != null && v.isFinite ? v : null;
}

List<int> _ints(String s) => [
  for (final part in s.trim().split(RegExp(r'\s+'))) ?int.tryParse(part),
];

class _GpifReader {
  _GpifReader(this.source, this.kind, this.warnings, this.limits);

  final String source;
  final GpFileKind kind;
  final List<String>? warnings;
  final ImportLimits limits;

  late final Map<String, XmlElement> _rhythms;
  late final Map<String, XmlElement> _notes;
  late final Map<String, XmlElement> _beats;
  late final Map<String, XmlElement> _voices;
  late final Map<String, XmlElement> _bars;

  /// Beats still allowed before the document counts as an amplification.
  late int _beatBudget;

  GpSong read() {
    final document = parseXmlForImport(source, 'GPIF', limits);
    final root = document.rootElement;
    if (root.name.local != 'GPIF') {
      throw FormatException('Not a GPIF document: <${root.name.local}>.');
    }
    _beatBudget = 20000 + 2 * source.length;
    final song = GpSong()
      ..kind = kind
      ..version = _text(root.getElement('GPVersion'));
    if (song.version.isEmpty) {
      song.version = kind == GpFileKind.gpx ? '6' : '7';
    }
    _readHeader(root.getElement('Score'), song);

    _rhythms = _table(root, 'Rhythms', 'Rhythm');
    _notes = _table(root, 'Notes', 'Note');
    _beats = _table(root, 'Beats', 'Beat');
    _voices = _table(root, 'Voices', 'Voice');
    _bars = _table(root, 'Bars', 'Bar');

    final trackElements = root.getElement('Tracks')?.findElements('Track');
    final tracks = <(GpTrack, Map<String, GpChord>)>[];
    for (final element in trackElements ?? const <XmlElement>[]) {
      if (tracks.length >= limits.maxStaves) {
        throw ImportLimitException(
          'maxStaves',
          tracks.length + 1,
          limits.maxStaves,
          'GPIF track count',
        );
      }
      tracks.add(_readTrack(element));
    }
    if (tracks.isEmpty) {
      throw const FormatException('GPIF document has no track.');
    }
    // MasterTrack/Tracks gives the order of the per-track bar ids.
    song.tracks.addAll([for (final t in tracks) t.$1]);

    final masterBars =
        root.getElement('MasterBars')?.findElements('MasterBar').toList() ??
        const <XmlElement>[];
    var keyFifths = 0;
    var keyMinor = false;
    for (var m = 0; m < masterBars.length; m++) {
      final element = masterBars[m];
      final previous = m == 0 ? null : song.masterBars[m - 1];
      final master = GpMasterBar()
        ..numerator = previous?.numerator ?? 4
        ..denominator = previous?.denominator ?? 4;
      final key = element.getElement('Key');
      if (key != null) {
        keyFifths = (_int(_text(key.getElement('AccidentalCount'))) ?? 0).clamp(
          -7,
          7,
        );
        keyMinor = _text(key.getElement('Mode')).toLowerCase() == 'minor';
      }
      master
        ..keyFifths = keyFifths
        ..keyMinor = keyMinor;
      final time = _text(element.getElement('Time')).split('/');
      if (time.length == 2) {
        final n = _int(time[0]);
        final d = _int(time[1]);
        if (n != null && n >= 1 && n <= 128) master.numerator = n;
        if (d != null && const [1, 2, 4, 8, 16, 32, 64].contains(d)) {
          master.denominator = d;
        }
      }
      final repeat = element.getElement('Repeat');
      if (repeat != null) {
        master.repeatStart = repeat.getAttribute('start') == 'true';
        if (repeat.getAttribute('end') == 'true') {
          final count = _int(repeat.getAttribute('count')) ?? 2;
          master.repeatCount = count.clamp(2, 100);
        }
      }
      for (final ending in _ints(
        _text(element.getElement('AlternateEndings')),
      )) {
        if (ending >= 1 && ending <= 8) {
          master.alternateEndings |= 1 << (ending - 1);
        }
      }
      final section = element.getElement('Section');
      if (section != null) {
        final text = _raw(section.getElement('Text'));
        final letter = _raw(section.getElement('Letter'));
        if (text.isNotEmpty || letter.isNotEmpty) {
          master.marker = text.isNotEmpty ? text : letter;
          if (letter.isNotEmpty) master.markerLetter = letter;
        }
      }
      master.doubleBar = element.getElement('DoubleBar') != null;
      // GP7 marks a pickup on the master track; older documents on the bar.
      master.anacrusis =
          element.getElement('Anacrusis') != null ||
          (m == 0 &&
              root.getElement('MasterTrack')?.getElement('Anacrusis') != null);
      final directions = element.getElement('Directions');
      if (directions != null) {
        for (final target in directions.findElements('Target')) {
          master.directionTargets.add(_text(target));
        }
        for (final jump in directions.findElements('Jump')) {
          master.directionJumps.add(_text(jump));
        }
      }
      song.masterBars.add(master);

      final barIds = _ints(_text(element.getElement('Bars')));
      for (var t = 0; t < tracks.length; t++) {
        final (track, chords) = tracks[t];
        final id = t < barIds.length ? barIds[t] : -1;
        track.bars.add(_readBar(_bars['$id'], track, chords));
      }
    }
    _readTempos(root.getElement('MasterTrack'), song);
    return song;
  }

  Map<String, XmlElement> _table(XmlElement root, String list, String item) {
    final table = <String, XmlElement>{};
    final parent = root.getElement(list);
    if (parent == null) return table;
    for (final e in parent.findElements(item)) {
      final id = e.getAttribute('id');
      if (id != null) table[id.trim()] = e;
    }
    return table;
  }

  void _readHeader(XmlElement? score, GpSong song) {
    if (score == null) return;
    String field(String name) => _raw(score.getElement(name));
    song
      ..title = field('Title')
      ..subtitle = field('SubTitle')
      ..artist = field('Artist')
      ..album = field('Album')
      ..words = field('Words')
      ..music = field('Music')
      ..copyright = field('Copyright')
      ..tabber = field('Tabber')
      ..instructions = field('Instructions');
    if (song.music.isEmpty && song.words.isEmpty) {
      song.music = field('WordsAndMusic');
    }
    final notices = field('Notices');
    if (notices.isNotEmpty) song.notices.addAll(notices.split('\n'));
  }

  void _readTempos(XmlElement? masterTrack, GpSong song) {
    final automations = masterTrack?.getElement('Automations');
    if (automations == null) return;
    var first = true;
    for (final a in automations.findElements('Automation')) {
      if (_text(a.getElement('Type')) != 'Tempo') continue;
      final values = _text(a.getElement('Value')).split(RegExp(r'\s+'));
      final bpm = _double(values.first)?.round();
      if (bpm == null || bpm <= 0 || bpm > 1000) continue;
      final bar = _int(_text(a.getElement('Bar'))) ?? 0;
      final position = (_double(_text(a.getElement('Position'))) ?? 0).clamp(
        0.0,
        1.0,
      );
      final text = _raw(a.getElement('Text'));
      if (bar == 0 && position == 0 && first) {
        song.tempo = bpm;
        song.tempoName = text.isEmpty ? null : text;
        first = false;
        continue;
      }
      first = false;
      if (bar < 0 || bar >= song.masterBars.length) continue;
      final master = song.masterBars[bar];
      final offset = position * master.numerator / master.denominator;
      master.tempoChanges.add(
        GpTempoChange(offset, bpm, text: text.isEmpty ? null : text),
      );
    }
    for (final m in song.masterBars) {
      m.tempoChanges.sort((a, b) => a.offset.compareTo(b.offset));
    }
  }

  // -- tracks ------------------------------------------------------------------

  (GpTrack, Map<String, GpChord>) _readTrack(XmlElement element) {
    final track = GpTrack()
      ..name = _raw(element.getElement('Name'))
      ..shortName = () {
        final s = _raw(element.getElement('ShortName'));
        return s.isEmpty ? null : s;
      }();
    final color = _ints(_text(element.getElement('Color')));
    if (color.length == 3) {
      track.color =
          (color[0].clamp(0, 255) << 16) |
          (color[1].clamp(0, 255) << 8) |
          color[2].clamp(0, 255);
    }

    // Properties live on the track (GP6) or on its staff (GP7/8).
    final properties = <String, XmlElement>{};
    void collect(XmlElement? parent) {
      if (parent == null) return;
      for (final p in parent.findElements('Property')) {
        final name = p.getAttribute('name');
        if (name != null) properties.putIfAbsent(name, () => p);
      }
    }

    collect(element.getElement('Properties'));
    final staff = element.getElement('Staves')?.getElement('Staff');
    collect(staff?.getElement('Properties'));

    final tuning = properties['Tuning'];
    final pitches = _ints(_text(tuning?.getElement('Pitches')));
    if (pitches.isNotEmpty &&
        pitches.length <= 12 &&
        pitches.every((p) => p >= 0 && p <= 127)) {
      // GPIF lists the lowest string first.
      track.tuning = pitches.reversed.toList();
      final label = _raw(tuning?.getElement('Label'));
      if (label.isNotEmpty) track.tuningName = label;
    }
    track.capo = (_int(_text(properties['CapoFret']?.getElement('Fret'))) ?? 0)
        .clamp(0, 30);

    final instrumentType = _text(
      element.getElement('InstrumentSet')?.getElement('Type'),
    ).toLowerCase();
    final instrumentRef =
        element.getElement('Instrument')?.getAttribute('ref')?.toLowerCase() ??
        '';
    final midi =
        element.getElement('MidiConnection') ??
        element.getElement('GeneralMidi');
    track.port = _int(_text(midi?.getElement('Port'))) ?? 0;
    track.channel = (_int(_text(midi?.getElement('PrimaryChannel'))) ?? 0)
        .clamp(0, 15);
    final program =
        _int(_text(element.getElement('GeneralMidi')?.getElement('Program'))) ??
        _int(
          _text(
            element
                .getElement('Sounds')
                ?.getElement('Sound')
                ?.getElement('MIDI')
                ?.getElement('Program'),
          ),
        );
    if (program != null) track.program = program.clamp(0, 127);
    track.percussion =
        instrumentType.contains('drum') ||
        instrumentRef.contains('drum') ||
        element.getElement('GeneralMidi')?.getAttribute('table') ==
            'Percussion' ||
        (pitches.isEmpty && track.channel == 9);

    final lyrics = element.getElement('Lyrics');
    if (lyrics != null) {
      for (final line in lyrics.findElements('Line')) {
        final offset = _int(_text(line.getElement('Offset'))) ?? 0;
        track.lyrics.add(
          GpLyricLine(math.max(0, offset), _raw(line.getElement('Text'))),
        );
      }
    }

    final chords = <String, GpChord>{};
    final items = properties['DiagramCollection']?.getElement('Items');
    for (final item in items?.findElements('Item') ?? const <XmlElement>[]) {
      final id = item.getAttribute('id');
      if (id == null) continue;
      chords[id.trim()] = _readDiagram(item, track.tuning.length);
    }
    return (track, chords);
  }

  GpChord _readDiagram(XmlElement item, int strings) {
    final name = item.getAttribute('name') ?? '';
    final diagram = item.getElement('Diagram');
    if (diagram == null) return GpChord(name: name);
    final count = (_int(diagram.getAttribute('stringCount')) ?? strings).clamp(
      1,
      12,
    );
    // Diagram strings count from the lowest (0); GpChord lists string 1, the
    // highest, first.
    final byLow = List<int?>.filled(count, null);
    for (final fret in diagram.findElements('Fret')) {
      final s = _int(fret.getAttribute('string'));
      final f = _int(fret.getAttribute('fret'));
      if (s != null && f != null && s >= 0 && s < count && f >= 0 && f < 64) {
        byLow[s] = f;
      }
    }
    final base = _int(diagram.getAttribute('baseFret'));
    return GpChord(
      name: name,
      frets: byLow.reversed.toList(),
      firstFret: base == null ? null : base + 1,
    );
  }

  // -- bars, voices, beats, notes -----------------------------------------------

  GpBar _readBar(
    XmlElement? element,
    GpTrack track,
    Map<String, GpChord> chords,
  ) {
    final bar = GpBar();
    if (element == null) return bar;
    final clef = _text(element.getElement('Clef'));
    if (clef.isNotEmpty) bar.clef = clef;
    final ids = _ints(_text(element.getElement('Voices')));
    for (var v = 0; v < ids.length && v < 4; v++) {
      final voice = GpVoice();
      final voiceElement = ids[v] < 0 ? null : _voices['${ids[v]}'];
      if (voiceElement != null) {
        for (final beatId in _ints(_text(voiceElement.getElement('Beats')))) {
          final beat = _beats['$beatId'];
          if (beat == null) {
            warnings?.add('GPIF: beat $beatId does not exist.');
            continue;
          }
          if (--_beatBudget < 0) {
            throw ImportLimitException(
              'gpif.beats',
              20000 + 2 * source.length,
              20000 + 2 * source.length,
              'GPIF beats (shared voices and beats)',
            );
          }
          voice.beats.add(_readBeat(beat, track, chords));
        }
      }
      bar.voices.add(voice);
    }
    // Trailing absent voices carry nothing.
    while (bar.voices.length > 1 && bar.voices.last.beats.isEmpty) {
      bar.voices.removeLast();
    }
    return bar;
  }

  static const Map<String, int> _noteValues = {
    'Long': 1,
    'DoubleWhole': 1,
    'Whole': 1,
    'Half': 2,
    'Quarter': 4,
    'Eighth': 8,
    '16th': 16,
    '32nd': 32,
    '64th': 64,
    '128th': 128,
    '256th': 128,
  };

  GpBeat _readBeat(
    XmlElement element,
    GpTrack track,
    Map<String, GpChord> chords,
  ) {
    final beat = GpBeat();
    final rhythmId = element.getElement('Rhythm')?.getAttribute('ref');
    final rhythm = rhythmId == null ? null : _rhythms[rhythmId.trim()];
    if (rhythm != null) {
      beat.duration = _noteValues[_text(rhythm.getElement('NoteValue'))] ?? 4;
      final dots = _int(
        rhythm.getElement('AugmentationDot')?.getAttribute('count'),
      );
      beat.dots = (dots ?? 0).clamp(0, 3);
      final tuplet = rhythm.getElement('PrimaryTuplet');
      final n = _int(tuplet?.getAttribute('num'));
      final d = _int(tuplet?.getAttribute('den'));
      if (n != null && d != null && n >= 1 && d >= 1 && n <= 64 && d <= 64) {
        beat
          ..tupletNum = n
          ..tupletDen = d;
      }
    }
    final grace = _text(element.getElement('GraceNotes'));
    if (grace.isNotEmpty) {
      beat
        ..grace = true
        ..graceOnBeat = grace == 'OnBeat';
    }
    final dynamic = gpDynamicNames.indexOf(
      _text(element.getElement('Dynamic')).toUpperCase(),
    );
    if (dynamic >= 0) beat.dynamic = dynamic + 1;
    final chordId = _text(element.getElement('Chord'));
    if (chordId.isNotEmpty) beat.chord = chords[chordId];
    final freeText = _raw(element.getElement('FreeText'));
    if (freeText.trim().isNotEmpty) beat.text = freeText;
    beat.tremoloPicking = switch (_text(element.getElement('Tremolo'))) {
      '1/2' => 1,
      '1/4' => 2,
      '1/8' => 3,
      _ => 0,
    };
    final lyrics = element.getElement('Lyrics');
    if (lyrics != null) {
      beat.lyrics = [
        for (final line in lyrics.findElements('Line')) _raw(line),
      ];
    }
    var vibrato = false;
    for (final p
        in element.getElement('Properties')?.findElements('Property') ??
            const <XmlElement>[]) {
      switch (p.getAttribute('name')) {
        case 'PickStroke':
          final d = _text(p.getElement('Direction'));
          beat.pickStroke = d == 'Up' ? 1 : (d == 'Down' ? 2 : 0);
        case 'Slapped':
          beat.slap = true;
        case 'Popped':
          beat.pop = true;
        case 'VibratoWTremBar':
          vibrato = true;
      }
    }
    for (final id in _ints(_text(element.getElement('Notes')))) {
      final note = _notes['$id'];
      if (note == null) {
        warnings?.add('GPIF: note $id does not exist.');
        continue;
      }
      final n = _readNote(note, track);
      if (n == null) continue;
      if (beat.notes.any((o) => o.string == n.string) && !track.percussion) {
        warnings?.add('GPIF: two notes on string ${n.string} of one beat.');
        continue;
      }
      if (beat.notes.length >= 16) break;
      // A beat vibrato (GP5's wide vibrato) shakes every note of the beat.
      if (vibrato) n.vibrato = true;
      beat.notes.add(n);
    }
    return beat;
  }

  GpNote? _readNote(XmlElement element, GpTrack track) {
    final note = GpNote();
    final properties = <String, XmlElement>{};
    for (final p
        in element.getElement('Properties')?.findElements('Property') ??
            const <XmlElement>[]) {
      final name = p.getAttribute('name');
      if (name != null) properties[name] = p;
    }
    String value(String property, String child) =>
        _text(properties[property]?.getElement(child));
    final strings = track.tuning.length;
    final stringIndex = _int(value('String', 'String'));
    final fret = _int(value('Fret', 'Fret'));
    final midi = _int(value('Midi', 'Number'));
    if (track.percussion) {
      final pitch = midi ?? fret;
      if (pitch == null || pitch < 0 || pitch > 127) return null;
      note
        ..midi = pitch
        ..fret = 0
        ..string = 1;
    } else {
      if (stringIndex == null ||
          fret == null ||
          stringIndex < 0 ||
          stringIndex >= strings ||
          fret < 0 ||
          fret > 99) {
        warnings?.add('GPIF: a note without a valid string and fret.');
        return null;
      }
      note
        ..string = strings - stringIndex
        ..fret = fret;
    }
    final pitch = properties['ConcertPitch']?.getElement('Pitch');
    if (pitch != null) {
      final step = _text(pitch.getElement('Step')).toUpperCase();
      final alter = switch (_text(pitch.getElement('Accidental'))) {
        '#' => 1,
        '##' || 'x' => 2,
        'b' => -1,
        'bb' => -2,
        _ => 0,
      };
      if ('CDEFGAB'.contains(step) && step.length == 1) {
        note.spelling = GpSpelling(step, alter);
      }
    } else {
      // GP6 hints the spelling of a black key.
      switch (_text(element.getElement('Accidental'))) {
        case 'Sharp':
          note.spelling = GpSpelling('', 1);
        case 'Flat':
          note.spelling = GpSpelling('', -1);
      }
    }

    final tie = element.getElement('Tie');
    if (tie != null) {
      note
        ..tieOrigin = tie.getAttribute('origin') == 'true'
        ..tieDestination = tie.getAttribute('destination') == 'true';
    }
    note
      ..vibrato = element.getElement('Vibrato') != null
      ..letRing = element.getElement('LetRing') != null
      ..ghost = element.getElement('AntiAccent') != null;
    final accent = _int(_text(element.getElement('Accent'))) ?? 0;
    note
      ..staccato = accent & 0x01 != 0
      ..heavyAccent = accent & 0x04 != 0
      ..accent = accent & 0x08 != 0
      ..tenuto = accent & 0x10 != 0;
    final trill = _int(_text(element.getElement('Trill')));
    if (trill != null && !track.percussion) {
      final open = track.tuning[note.string - 1] + track.capo;
      final f = trill - open;
      if (f >= 0 && f <= 99) note.trillFret = f;
    }

    note
      ..tap = properties.containsKey('Tapped')
      ..dead = properties.containsKey('Muted')
      ..palmMute = properties.containsKey('PalmMuted')
      ..hammer = properties.containsKey('HopoOrigin');
    note.slide = (_int(value('Slide', 'Flags')) ?? 0) & 0x3F;
    final harmonic = value('HarmonicType', 'HType');
    if (harmonic.isNotEmpty || properties.containsKey('Harmonic')) {
      note.harmonic = switch (harmonic) {
        'Artificial' => GpHarmonic.artificial,
        'Pinch' => GpHarmonic.pinch,
        'Tap' => GpHarmonic.tapped,
        'Semi' => GpHarmonic.semi,
        'Feedback' => GpHarmonic.feedback,
        _ => GpHarmonic.natural,
      };
    }
    if (properties.containsKey('Bended')) {
      double v(String name) =>
          _double(value(name, 'Float')) ?? _double(value(name, 'Int')) ?? 0;
      final origin = v('BendOriginValue');
      final middle = properties.containsKey('BendMiddleValue')
          ? v('BendMiddleValue')
          : origin;
      final destination = properties.containsKey('BendDestinationValue')
          ? v('BendDestinationValue')
          : middle;
      final peak = math.max(origin, math.max(middle, destination));
      if (peak > 0) {
        final semitones = peak / 50;
        note.bend = GpBend(
          semitones: semitones > 24 ? 24 : semitones,
          preBend: origin > 0,
          release: destination < peak,
        );
      }
    }
    return note;
  }
}
