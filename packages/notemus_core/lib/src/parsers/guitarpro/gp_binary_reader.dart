// lib/src/parsers/guitarpro/gp_binary_reader.dart
//
// Reader for the binary Guitar Pro 3, 4 and 5 formats (`.gp3`, `.gp4`,
// `.gp5`), written from the publicly documented record layout of those files
// and checked against real files. It fills a [GpSong].
//
// The file is a flat little-endian record stream with no length prefixes on
// most records, so one wrong byte count desynchronises everything after it.
// Every read here is bounds-checked and every count is capped before it is
// used to allocate or loop: a damaged or hostile file ends in a
// [FormatException], never a RangeError, and never in a loop the size of a
// corrupted 32-bit count.

import 'dart:convert';
import 'dart:typed_data';

import '../import_guard.dart';
import 'gp_song.dart';

/// Caps on the counts a binary Guitar Pro file declares. A real song stays far
/// below them; a corrupted count is caught here before it is used.
abstract final class GpBinaryLimits {
  static const int maxMeasures = 8192;
  static const int maxTracks = 128;
  static const int maxBeatsPerVoice = 2048;
  static const int maxStrings = 12;
  static const int maxBendPoints = 64;
  static const int maxNoticeLines = 1024;
  static const int maxStringLength = 1 << 20;
}

/// A bounds-checked little-endian cursor over the file.
class GpByteReader {
  GpByteReader(this.bytes) : _data = ByteData.sublistView(bytes);

  final Uint8List bytes;
  final ByteData _data;
  int position = 0;

  int get remaining => bytes.length - position;
  bool get atEnd => position >= bytes.length;

  void _need(int count) {
    if (count < 0 || position + count > bytes.length) {
      throw FormatException(
        'Guitar Pro file ends early: $count more byte(s) needed at offset '
        '$position of ${bytes.length}.',
      );
    }
  }

  void skip(int count) {
    _need(count);
    position += count;
  }

  int u8() {
    _need(1);
    return bytes[position++];
  }

  int i8() {
    _need(1);
    return _data.getInt8(position++);
  }

  bool boolean() => u8() != 0;

  int i16() {
    _need(2);
    final v = _data.getInt16(position, Endian.little);
    position += 2;
    return v;
  }

  int i32() {
    _need(4);
    final v = _data.getInt32(position, Endian.little);
    position += 4;
    return v;
  }

  double f64() {
    _need(8);
    final v = _data.getFloat64(position, Endian.little);
    position += 8;
    return v;
  }

  /// [count] bytes as Latin-1 text (the files use the Windows code page of
  /// the machine that wrote them; Latin-1 reads the ASCII range exactly).
  String chars(int count) {
    _need(count);
    final text = latin1.decode(
      Uint8List.sublistView(bytes, position, position + count),
    );
    position += count;
    return _clean(text);
  }

  /// A length byte, then a field of exactly [size] bytes holding the text.
  String byteSizeString(int size) {
    final length = u8();
    final take = length < size ? length : size;
    final text = chars(take);
    skip(size - take);
    return text;
  }

  /// A 32-bit field size, then a length byte and the text, padded to the
  /// field size.
  String intByteSizeString() {
    final fieldSize = i32();
    if (fieldSize < 0 || fieldSize > GpBinaryLimits.maxStringLength) {
      throw FormatException(
        'Guitar Pro string field of $fieldSize bytes at offset '
        '${position - 4}.',
      );
    }
    final length = u8();
    final field = fieldSize == 0 ? length : fieldSize - 1;
    final take = length < field ? length : field;
    final text = chars(take);
    skip(field - take);
    return text;
  }

  /// A 32-bit length, then the text.
  String intSizeString() {
    final length = i32();
    if (length < 0 || length > GpBinaryLimits.maxStringLength) {
      throw FormatException(
        'Guitar Pro string of $length bytes at offset ${position - 4}.',
      );
    }
    return chars(length);
  }

  static String _clean(String text) {
    final nul = text.indexOf('\u0000');
    return nul < 0 ? text : text.substring(0, nul);
  }
}

/// The version string of a binary Guitar Pro file, or null when [bytes] does
/// not start with one.
String? gpBinaryVersionString(Uint8List bytes) {
  if (bytes.length < 31) return null;
  final length = bytes[0];
  if (length < 18 || length > 30) return null;
  final text = latin1.decode(Uint8List.sublistView(bytes, 1, 1 + length));
  return text.contains('GUITAR PRO') ? text : null;
}

/// Reads a binary Guitar Pro 3, 4 or 5 file.
class GpBinaryReader {
  GpBinaryReader(Uint8List bytes, {this.warnings}) : _r = GpByteReader(bytes);

  final GpByteReader _r;
  final List<String>? warnings;

  late final int _major;
  late final int _minor;
  late final GpSong _song;

  /// Key of the song, carried into every bar that does not change it.
  int _keyFifths = 0;
  bool _keyMinor = false;

  GpSong read() {
    _song = GpSong();
    _readVersion();
    _readInfo();
    if (_major >= 5) {
      _readLyrics();
      if (_minor >= 10) _r.skip(19); // RSE master effect
      _readPageSetup();
      _song.tempoName = _r.intByteSizeString();
      _song.tempo = _r.i32();
      if (_minor >= 10) _r.u8(); // hide tempo
      _keyFifths = _r.i8();
      _r.i32(); // octave
      _readMidiChannels();
      _readDirections();
      _r.i32(); // master reverb
    } else if (_major == 4) {
      _r.boolean(); // triplet feel
      _readLyrics();
      _song.tempo = _r.i32();
      _keyFifths = _r.i8();
      _r.i32(); // octave
      _readMidiChannels();
    } else {
      _r.boolean(); // triplet feel
      _song.tempo = _r.i32();
      _keyFifths = _r.i32();
      _readMidiChannels();
    }
    _keyFifths = _clampKey(_keyFifths);
    if (_song.tempoName != null && _song.tempoName!.isEmpty) {
      _song.tempoName = null;
    }

    final measureCount = _count(
      _r.i32(),
      GpBinaryLimits.maxMeasures,
      'measure',
    );
    final trackCount = _count(_r.i32(), GpBinaryLimits.maxTracks, 'track');
    if (trackCount == 0) {
      throw const FormatException('Guitar Pro file declares no track.');
    }
    for (var i = 0; i < measureCount; i++) {
      _song.masterBars.add(_readMeasureHeader(i));
    }
    _applyDirections();
    for (var i = 0; i < trackCount; i++) {
      _song.tracks.add(_readTrack(i));
    }
    if (_lyricsTrack >= 0 && _lyricsTrack < trackCount) {
      _song.tracks[_lyricsTrack].lyrics.addAll(_lyrics);
    }
    if (_major >= 5) _r.skip(_minor == 0 ? 2 : 1);
    for (var m = 0; m < measureCount; m++) {
      for (var t = 0; t < trackCount; t++) {
        _song.tracks[t].bars.add(_readBar(_song.tracks[t]));
      }
    }
    if (_r.remaining > 0) {
      warnings?.add(
        'Guitar Pro: ${_r.remaining} trailing byte(s) after the last bar were '
        'ignored.',
      );
    }
    return _song;
  }

  // -- header ---------------------------------------------------------------

  void _readVersion() {
    final version = _r.byteSizeString(30);
    final match = RegExp(r'GUITAR PRO [vL]?(\d)\.(\d+)').firstMatch(version);
    if (match == null) {
      throw FormatException('Not a Guitar Pro 3-5 file: "$version".');
    }
    _major = int.parse(match.group(1)!);
    _minor = int.parse(match.group(2)!);
    if (_major < 3 || _major > 5) {
      throw FormatException('Unsupported Guitar Pro version "$version".');
    }
    if (version.startsWith('CLIPBOARD')) {
      throw const FormatException(
        'Guitar Pro clipboard data is not a song file.',
      );
    }
    _song.version = version;
    _song.kind = switch (_major) {
      3 => GpFileKind.gp3,
      4 => GpFileKind.gp4,
      _ => GpFileKind.gp5,
    };
  }

  void _readInfo() {
    _song.title = _r.intByteSizeString();
    _song.subtitle = _r.intByteSizeString();
    _song.artist = _r.intByteSizeString();
    _song.album = _r.intByteSizeString();
    if (_major >= 5) {
      _song.words = _r.intByteSizeString();
      _song.music = _r.intByteSizeString();
    } else {
      // GP3/GP4 have one "author" field: words and music.
      _song.music = _r.intByteSizeString();
    }
    _song.copyright = _r.intByteSizeString();
    _song.tabber = _r.intByteSizeString();
    _song.instructions = _r.intByteSizeString();
    final notices = _count(
      _r.i32(),
      GpBinaryLimits.maxNoticeLines,
      'notice line',
    );
    for (var i = 0; i < notices; i++) {
      _song.notices.add(_r.intByteSizeString());
    }
  }

  /// Index of the track the lyrics belong to, and the lines.
  int _lyricsTrack = -1;
  final List<GpLyricLine> _lyrics = [];

  void _readLyrics() {
    _lyricsTrack = _r.i32() - 1;
    for (var i = 0; i < 5; i++) {
      final start = _r.i32();
      final text = _r.intSizeString();
      // Empty lines stay, so line n is verse n.
      _lyrics.add(GpLyricLine(start < 1 ? 0 : start - 1, text));
    }
  }

  void _readPageSetup() {
    _r.skip(4 * 7 + 2); // size, margins, score size, header/footer flags
    for (var i = 0; i < 10; i++) {
      _r.intByteSizeString(); // header and footer templates
    }
  }

  /// MIDI programs of the 64 channels (4 ports x 16).
  final List<int> _programs = List<int>.filled(64, 25);

  void _readMidiChannels() {
    for (var i = 0; i < 64; i++) {
      final program = _r.i32();
      _programs[i] = program.clamp(0, 127);
      _r.skip(8); // volume, balance, chorus, reverb, phaser, tremolo, 2 blank
    }
  }

  /// GP5 directions, in file order: bar number (1-based) or -1.
  static const List<String> _directionNames = [
    'Coda',
    'DoubleCoda',
    'Segno',
    'SegnoSegno',
    'Fine',
    'DaCapo',
    'DaCapoAlCoda',
    'DaCapoAlDoubleCoda',
    'DaCapoAlFine',
    'DaSegno',
    'DaSegnoAlCoda',
    'DaSegnoAlDoubleCoda',
    'DaSegnoAlFine',
    'DaSegnoSegno',
    'DaSegnoSegnoAlCoda',
    'DaSegnoSegnoAlDoubleCoda',
    'DaSegnoSegnoAlFine',
    'DaCoda',
    'DaDoubleCoda',
  ];
  final List<int> _directions = [];

  void _readDirections() {
    for (var i = 0; i < _directionNames.length; i++) {
      _directions.add(_r.i16());
    }
  }

  void _applyDirections() {
    for (var i = 0; i < _directions.length; i++) {
      final bar = _directions[i] - 1;
      if (bar < 0 || bar >= _song.masterBars.length) continue;
      final master = _song.masterBars[bar];
      if (i < 5) {
        master.directionTargets.add(_directionNames[i]);
      } else {
        master.directionJumps.add(_directionNames[i]);
      }
    }
  }

  GpMasterBar _readMeasureHeader(int index) {
    final previous = index == 0 ? null : _song.masterBars[index - 1];
    if (_major >= 5 && index > 0) _r.skip(1);
    final flags = _r.u8();
    final bar = GpMasterBar()
      ..numerator = previous?.numerator ?? 4
      ..denominator = previous?.denominator ?? 4;
    if (flags & 0x01 != 0) bar.numerator = _r.i8();
    if (flags & 0x02 != 0) bar.denominator = _r.i8();
    if (bar.numerator < 1 || bar.numerator > 128) {
      throw FormatException(
        'Guitar Pro bar ${index + 1}: time signature numerator '
        '${bar.numerator}.',
      );
    }
    if (!const [1, 2, 4, 8, 16, 32, 64].contains(bar.denominator)) {
      throw FormatException(
        'Guitar Pro bar ${index + 1}: time signature denominator '
        '${bar.denominator}.',
      );
    }
    bar.repeatStart = flags & 0x04 != 0;
    if (flags & 0x08 != 0) {
      // The repeat count as Guitar Pro shows it ("x4"); GPIF `count` holds
      // the same number for the same bar.
      final count = _r.i8();
      bar.repeatCount = count < 2 ? 2 : (count > 100 ? 100 : count);
    }
    if (_major < 5 && flags & 0x10 != 0) {
      final ending = _r.u8();
      bar.alternateEndings = ending >= 1 && ending <= 8 ? 1 << (ending - 1) : 0;
    }
    if (flags & 0x20 != 0) {
      bar.marker = _r.intByteSizeString();
      _r.skip(4); // colour
    }
    if (flags & 0x40 != 0) {
      _keyFifths = _clampKey(_r.i8());
      _keyMinor = _r.u8() == 1;
    }
    if (_major >= 5 && flags & 0x10 != 0) {
      bar.alternateEndings = _r.u8();
    }
    bar
      ..keyFifths = _keyFifths
      ..keyMinor = _keyMinor
      ..doubleBar = flags & 0x80 != 0;
    if (_major >= 5) {
      if (flags & 0x03 != 0) _r.skip(4); // beaming groups
      if (flags & 0x10 == 0) _r.skip(1);
      _r.u8(); // triplet feel
    }
    return bar;
  }

  GpTrack _readTrack(int index) {
    if (_major >= 5 && (index == 0 || _minor == 0)) _r.skip(1);
    final flags = _r.u8();
    final track = GpTrack()
      ..percussion = flags & 0x01 != 0
      ..name = _r.byteSizeString(40);
    final stringCount = _r.i32();
    if (stringCount < 1 || stringCount > 7) {
      throw FormatException(
        'Guitar Pro track ${index + 1} declares $stringCount strings.',
      );
    }
    final tuning = <int>[for (var i = 0; i < 7; i++) _r.i32()];
    track.tuning = [for (var i = 0; i < stringCount; i++) tuning[i]];
    for (final pitch in track.tuning) {
      if (pitch < 0 || pitch > 127) {
        throw FormatException(
          'Guitar Pro track ${index + 1}: open string pitch $pitch.',
        );
      }
    }
    track.port = _r.i32() - 1;
    final channel = _r.i32() - 1;
    _r.i32(); // effect channel
    track.fretCount = _r.i32();
    track.capo = _r.i32().clamp(0, 30);
    final c = _r.i32();
    track.color = c & 0xFFFFFF;
    track.channel = channel.clamp(0, 15);
    final slot = (track.port.clamp(0, 3) * 16 + track.channel).clamp(0, 63);
    track.program = _programs[slot];
    if (channel == 9) track.percussion = true;
    if (_major >= 5) {
      _r.skip(2 + 1 + 1); // display flags, auto accentuation, MIDI bank
      _r.skip(1 + 12 + 12); // RSE humanize and reserved fields
      _r.skip(12); // RSE instrument, unknown, sound bank
      if (_minor == 0) {
        _r.skip(3); // RSE effect number (short) + blank
      } else {
        _r.skip(4); // RSE effect number
        _r.skip(4); // RSE equalizer
        _r.intByteSizeString(); // RSE effect
        _r.intByteSizeString(); // RSE effect category
      }
    }
    return track;
  }

  // -- bars, beats, notes -----------------------------------------------------

  GpBar _readBar(GpTrack track) {
    final bar = GpBar();
    final voices = _major >= 5 ? 2 : 1;
    for (var v = 0; v < voices; v++) {
      final voice = GpVoice();
      final count = _count(_r.i32(), GpBinaryLimits.maxBeatsPerVoice, 'beat');
      for (var i = 0; i < count; i++) {
        voice.beats.add(_readBeat(track));
      }
      bar.voices.add(voice);
    }
    // GP5 ends each bar with a line-break byte, except the very last one.
    if (_major >= 5 && !_r.atEnd) _r.u8();
    return bar;
  }

  static const Map<int, int> _tupletDen = {
    3: 2,
    5: 4,
    6: 4,
    7: 4,
    9: 8,
    10: 8,
    11: 8,
    12: 8,
    13: 8,
  };

  GpBeat _readBeat(GpTrack track) {
    final flags = _r.u8();
    final beat = GpBeat();
    var rest = false;
    if (flags & 0x40 != 0) {
      final status = _r.u8();
      beat.empty = status == 0x00;
      rest = status == 0x02;
    }
    final duration = _r.i8();
    if (duration < -2 || duration > 5) {
      throw FormatException(
        'Guitar Pro beat duration $duration at offset ${_r.position - 1}.',
      );
    }
    beat
      ..duration = 1 << (duration + 2)
      ..dots = flags & 0x01 != 0 ? 1 : 0;
    if (flags & 0x20 != 0) {
      final n = _r.i32();
      final d = _tupletDen[n];
      if (d != null) {
        beat
          ..tupletNum = n
          ..tupletDen = d;
      } else if (n > 1) {
        warnings?.add('Guitar Pro: tuplet of $n ignored.');
      }
    }
    if (flags & 0x02 != 0) beat.chord = _readChord(track);
    if (flags & 0x04 != 0) {
      final text = _r.intByteSizeString();
      if (text.trim().isNotEmpty) beat.text = text;
    }
    var beatVibrato = false;
    GpHarmonic? beatHarmonic;
    if (flags & 0x08 != 0) {
      final effects = _readBeatEffects(beat);
      beatVibrato = effects.vibrato;
      beatHarmonic = effects.harmonic;
    }
    if (flags & 0x10 != 0) _readMixTable(beat);
    final strings = _r.u8();
    for (var s = 1; s <= 7; s++) {
      if (strings & (1 << (7 - s)) == 0) continue;
      final note = _readNote(s, track);
      if (s > track.tuning.length) {
        warnings?.add(
          'Guitar Pro: note on string $s of a ${track.tuning.length}-string '
          'track dropped.',
        );
        continue;
      }
      if (beatVibrato) note.vibrato = true;
      if (beatHarmonic != null) note.harmonic ??= beatHarmonic;
      beat.notes.add(note);
    }
    if (rest || beat.empty) beat.notes.clear();
    if (_major >= 5) {
      final flags2 = _r.i16();
      if (flags2 & 0x0800 != 0) _r.u8(); // break secondary beams
    }
    return beat;
  }

  GpChord _readChord(GpTrack track) {
    final strings = track.tuning.length;
    if (_major >= 5) {
      _r.skip(17);
      final name = _r.byteSizeString(21);
      _r.skip(4);
      return _newChordFrets(name, strings, 7, wide: true, tail: 32);
    }
    final newFormat = _r.boolean();
    if (!newFormat) {
      final name = _r.intByteSizeString();
      final first = _r.i32();
      final frets = <int?>[];
      if (first != 0) {
        for (var i = 0; i < 6; i++) {
          final f = _r.i32();
          if (i < strings) frets.add(f < 0 ? null : f);
        }
      }
      return GpChord(name: name, frets: frets, firstFret: first);
    }
    if (_major == 4) {
      _r.skip(16);
      final name = _r.byteSizeString(21);
      _r.skip(4);
      return _newChordFrets(name, strings, 7, wide: true, tail: 32);
    }
    // GP3 new-format chord: integer fields throughout.
    _r.skip(1 + 3 + 4 * 5 + 1);
    final name = _r.byteSizeString(22);
    _r.skip(2 + 4 * 3);
    return _newChordFrets(name, strings, 6, wide: true, tail: 4 + 24 + 8);
  }

  GpChord _newChordFrets(
    String name,
    int strings,
    int fretFields, {
    required bool wide,
    required int tail,
  }) {
    final first = _r.i32();
    final frets = <int?>[];
    for (var i = 0; i < fretFields; i++) {
      final f = _r.i32();
      if (i < strings) frets.add(f < 0 ? null : f);
    }
    _r.skip(tail);
    return GpChord(name: name, frets: frets, firstFret: first);
  }

  ({bool vibrato, GpHarmonic? harmonic}) _readBeatEffects(GpBeat beat) {
    if (_major == 3) {
      final flags = _r.u8();
      if (flags & 0x20 != 0) {
        final kind = _r.u8();
        _applySlap(beat, kind);
        _r.i32(); // tremolo bar value, or unused
      }
      if (flags & 0x40 != 0) _r.skip(2); // stroke speeds
      return (
        vibrato: flags & 0x03 != 0,
        harmonic: flags & 0x04 != 0
            ? GpHarmonic.natural
            : (flags & 0x08 != 0 ? GpHarmonic.artificial : null),
      );
    }
    final flags1 = _r.u8();
    final flags2 = _r.u8();
    if (flags1 & 0x20 != 0) _applySlap(beat, _r.u8());
    if (flags2 & 0x04 != 0) _readBend(); // tremolo bar
    if (flags1 & 0x40 != 0) _r.skip(2); // stroke speeds
    if (flags2 & 0x02 != 0) {
      final stroke = _r.i8();
      if (stroke == 1 || stroke == 2) beat.pickStroke = stroke;
    }
    return (vibrato: flags1 & 0x03 != 0, harmonic: null);
  }

  void _applySlap(GpBeat beat, int kind) {
    switch (kind) {
      case 1:
        beat.tap = true;
      case 2:
        beat.slap = true;
      case 3:
        beat.pop = true;
    }
  }

  void _readMixTable(GpBeat beat) {
    _r.i8(); // instrument
    if (_major >= 5) {
      _r.skip(12); // RSE instrument, unknown, sound bank
      _r.skip(_minor == 0 ? 3 : 4); // RSE effect number
    }
    final values = [for (var i = 0; i < 6; i++) _r.i8()];
    String? tempoName;
    if (_major >= 5) tempoName = _r.intByteSizeString();
    final tempo = _r.i32();
    for (final v in values) {
      if (v >= 0) _r.u8(); // transition duration
    }
    if (tempo >= 0) {
      _r.u8(); // transition duration
      if (_major >= 5 && _minor >= 10) _r.u8(); // hide tempo
      if (tempo > 0 && tempo <= 1000) {
        beat.tempo = tempo;
        if (tempoName != null && tempoName.trim().isNotEmpty) {
          beat.tempoText = tempoName;
        }
      }
    }
    if (_major >= 4) _r.u8(); // apply to all tracks
    if (_major >= 5) {
      _r.u8(); // wah
      if (_minor >= 10) {
        _r.intByteSizeString(); // RSE effect
        _r.intByteSizeString(); // RSE effect category
      }
    }
  }

  GpNote _readNote(int string, GpTrack track) {
    final flags = _r.u8();
    final note = GpNote()..string = string;
    note.ghost = flags & 0x04 != 0;
    note.accent = flags & 0x40 != 0;
    if (_major >= 5) note.heavyAccent = flags & 0x02 != 0;
    if (flags & 0x20 != 0) {
      final type = _r.u8();
      note.tieDestination = type == 2;
      note.dead = type == 3;
    }
    if (_major < 5 && flags & 0x01 != 0) _r.skip(2); // own duration, tuplet
    if (flags & 0x10 != 0) {
      note.dynamic = _r.i8().clamp(1, 8);
    }
    if (flags & 0x20 != 0) {
      final fret = _r.i8();
      if (fret < 0 || fret > 99) {
        throw FormatException(
          'Guitar Pro fret $fret at offset ${_r.position - 1}.',
        );
      }
      note.fret = fret;
    }
    if (flags & 0x80 != 0) _r.skip(2); // left and right hand fingering
    if (_major >= 5) {
      if (flags & 0x01 != 0) _r.f64(); // duration percent
      note.swapAccidentals = _r.u8() & 0x02 != 0;
    }
    if (flags & 0x08 != 0) _readNoteEffects(note);
    return note;
  }

  void _readNoteEffects(GpNote note) {
    if (_major == 3) {
      final flags = _r.u8();
      note.hammer = flags & 0x02 != 0;
      if (flags & 0x04 != 0) note.slide = 1;
      note.letRing = flags & 0x08 != 0;
      if (flags & 0x01 != 0) note.bend = _readBend();
      if (flags & 0x10 != 0) {
        final fret = _r.i8();
        final dynamic = _r.u8();
        final transition = _r.u8();
        final duration = _r.u8();
        note.grace = _grace(fret, dynamic, transition, duration, 0);
      }
      return;
    }
    final flags1 = _r.u8();
    final flags2 = _r.u8();
    note
      ..hammer = flags1 & 0x02 != 0
      ..letRing = flags1 & 0x08 != 0
      ..staccato = flags2 & 0x01 != 0
      ..palmMute = flags2 & 0x02 != 0
      ..vibrato = flags2 & 0x40 != 0;
    if (flags1 & 0x01 != 0) note.bend = _readBend();
    if (flags1 & 0x10 != 0) {
      final fret = _r.i8();
      final dynamic = _r.u8();
      final transition = _r.u8();
      final duration = _r.u8();
      final graceFlags = _major >= 5 ? _r.u8() : 0;
      note.grace = _grace(fret, dynamic, transition, duration, graceFlags);
    }
    if (flags2 & 0x04 != 0) {
      final value = _r.u8();
      if (value >= 1 && value <= 3) note.tremoloPicking = value;
    }
    if (flags2 & 0x08 != 0) {
      if (_major >= 5) {
        note.slide = _r.u8() & 0x3F;
      } else {
        note.slide = switch (_r.i8()) {
          -2 => 32,
          -1 => 16,
          1 => 1,
          2 => 2,
          3 => 4,
          4 => 8,
          _ => 0,
        };
      }
    }
    if (flags2 & 0x10 != 0) note.harmonic = _readHarmonic();
    if (flags2 & 0x20 != 0) {
      final fret = _r.i8();
      _r.u8(); // period
      if (fret >= 0 && fret <= 99) note.trillFret = fret;
    }
  }

  GpGrace? _grace(int fret, int dynamic, int transition, int duration, int f) {
    if (fret < -1 || fret > 99) return null;
    return GpGrace(
      fret: fret < 0 ? 0 : fret,
      dead: fret < 0 || f & 0x01 != 0,
      onBeat: f & 0x02 != 0,
      dynamic: dynamic.clamp(1, 8),
      transition: transition.clamp(0, 3),
      duration: switch (duration) {
        1 => 64,
        2 => 32,
        _ => 16,
      },
    );
  }

  GpHarmonic? _readHarmonic() {
    final type = _r.u8();
    if (_major >= 5) {
      switch (type) {
        case 1:
          return GpHarmonic.natural;
        case 2:
          _r.skip(3); // note, accidental, octave
          return GpHarmonic.artificial;
        case 3:
          _r.u8(); // tapped fret
          return GpHarmonic.tapped;
        case 4:
          return GpHarmonic.pinch;
        case 5:
          return GpHarmonic.semi;
      }
      return null;
    }
    return switch (type) {
      1 => GpHarmonic.natural,
      3 => GpHarmonic.tapped,
      4 => GpHarmonic.pinch,
      5 => GpHarmonic.semi,
      15 || 17 || 22 => GpHarmonic.artificial,
      _ => null,
    };
  }

  /// A bend (or tremolo-bar) curve. Values are hundredths of a whole tone:
  /// 100 is a full bend, two semitones.
  GpBend? _readBend() {
    final type = _r.u8();
    _r.i32(); // overall value
    final count = _count(_r.i32(), GpBinaryLimits.maxBendPoints, 'bend point');
    var peak = 0;
    var first = 0;
    var last = 0;
    for (var i = 0; i < count; i++) {
      _r.i32(); // position
      final value = _r.i32();
      _r.u8(); // vibrato
      if (i == 0) first = value;
      last = value;
      if (value > peak) peak = value;
    }
    if (peak <= 0) return null;
    final semitones = peak / 50;
    return GpBend(
      semitones: semitones > 24 ? 24 : semitones,
      preBend: type == 4 || type == 5 || (type == 0 && first > 0),
      release: type == 2 || type == 3 || type == 5 || last < peak,
    );
  }

  // -- helpers -----------------------------------------------------------------

  int _count(int value, int max, String what) {
    if (value < 0) {
      throw FormatException('Guitar Pro file declares $value ${what}s.');
    }
    if (value > max) {
      throw ImportLimitException(
        'guitarPro.$what',
        value,
        max,
        'Guitar Pro $what count',
      );
    }
    return value;
  }

  static int _clampKey(int fifths) => fifths.clamp(-7, 7);
}
