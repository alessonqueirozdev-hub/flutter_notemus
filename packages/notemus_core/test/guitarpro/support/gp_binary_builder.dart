// Builds binary Guitar Pro 3, 4 and 5 files byte by byte, for tests and for
// the fuzz generators. It writes the record layout the reader expects, so it
// exercises edge cases the real files in test/fixtures do not have (voice 2,
// ties across bars, lyrics, every note effect, damaged counts); fidelity to
// real files is what those fixtures are for.

import 'dart:convert';
import 'dart:typed_data';

class GpbHeader {
  GpbHeader({
    this.numerator,
    this.denominator,
    this.repeatStart = false,
    this.repeatClose = 0,
    this.alternate = 0,
    this.marker,
    this.key,
    this.minor = false,
    this.doubleBar = false,
  });

  final int? numerator;
  final int? denominator;
  final bool repeatStart;

  /// Repeat count as Guitar Pro shows it (0 = no repeat close).
  final int repeatClose;

  /// GP3/GP4: ending number; GP5: bit mask.
  final int alternate;
  final String? marker;
  final int? key;
  final bool minor;
  final bool doubleBar;
}

class GpbTrack {
  GpbTrack({
    this.name = 'Guitar',
    this.tuning = const [64, 59, 55, 50, 45, 40],
    this.capo = 0,
    this.channel = 1,
    this.port = 1,
    this.percussion = false,
  });

  final String name;
  final List<int> tuning;
  final int capo;
  final int channel;
  final int port;
  final bool percussion;
}

class GpbBend {
  GpbBend(this.type, this.points);

  /// 1 bend, 2 bend-release, 4 pre-bend, 5 pre-bend-release.
  final int type;

  /// (position 0..60, value in hundredths of a tone).
  final List<(int, int)> points;
}

class GpbGrace {
  GpbGrace({
    this.fret = 2,
    this.dynamic = 6,
    this.transition = 0,
    this.duration = 2,
    this.flags = 0,
  });
  final int fret;
  final int dynamic;
  final int transition;
  final int duration;
  final int flags;
}

class GpbNote {
  GpbNote(
    this.string,
    this.fret, {
    this.tie = false,
    this.dead = false,
    this.ghost = false,
    this.accent = false,
    this.heavyAccent = false,
    this.dynamic,
    this.bend,
    this.hammer = false,
    this.letRing = false,
    this.staccato = false,
    this.palmMute = false,
    this.vibrato = false,
    this.slide = 0,
    this.harmonic = 0,
    this.trill,
    this.tremolo = 0,
    this.grace,
    this.swap = false,
  });

  final int string;
  final int fret;
  final bool tie;
  final bool dead;
  final bool ghost;
  final bool accent;
  final bool heavyAccent;
  final int? dynamic;
  final GpbBend? bend;
  final bool hammer;
  final bool letRing;
  final bool staccato;
  final bool palmMute;
  final bool vibrato;

  /// GP5: bit mask; GP4: signed type; GP3: non-zero = slide.
  final int slide;

  /// GP5/GP4 harmonic type byte (0 = none).
  final int harmonic;
  final int? trill;
  final int tremolo;
  final GpbGrace? grace;
  final bool swap;

  bool get hasEffects =>
      bend != null ||
      hammer ||
      letRing ||
      staccato ||
      palmMute ||
      vibrato ||
      slide != 0 ||
      harmonic != 0 ||
      trill != null ||
      tremolo != 0 ||
      grace != null;
}

class GpbChord {
  GpbChord(this.name, this.frets, {this.firstFret = 1});
  final String name;

  /// String 1 first, -1 = not played.
  final List<int> frets;
  final int firstFret;
}

class GpbBeat {
  GpbBeat({
    this.duration = 0,
    this.dotted = false,
    this.tuplet,
    this.rest = false,
    this.empty = false,
    this.text,
    this.chord,
    this.tempo,
    this.tempoName = '',
    this.vibrato = false,
    this.slap = 0,
    this.pickStroke = 0,
    this.notes = const [],
  });

  /// -2 whole, -1 half, 0 quarter, 1 eighth, 2 sixteenth, 3 32nd, 4 64th.
  final int duration;
  final bool dotted;
  final int? tuplet;
  final bool rest;
  final bool empty;
  final String? text;
  final GpbChord? chord;
  final int? tempo;
  final String tempoName;
  final bool vibrato;

  /// 1 tap, 2 slap, 3 pop.
  final int slap;

  /// 1 up, 2 down.
  final int pickStroke;
  final List<GpbNote> notes;

  bool get hasEffects => vibrato || slap != 0 || pickStroke != 0;
}

/// A whole song for [GpBinaryBuilder.build].
class GpbSong {
  GpbSong({
    this.title = '',
    this.artist = '',
    this.album = '',
    this.words = '',
    this.music = '',
    this.tempo = 120,
    this.tempoName = '',
    this.key = 0,
    this.lyricsTrack = 0,
    this.lyrics = const [],
    required this.headers,
    required this.tracks,
    required this.bars,
  });

  final String title;
  final String artist;
  final String album;
  final String words;
  final String music;
  final int tempo;
  final String tempoName;
  final int key;

  /// 1-based track of the lyrics, 0 = none.
  final int lyricsTrack;

  /// (start bar 1-based, text), at most five.
  final List<(int, String)> lyrics;
  final List<GpbHeader> headers;
  final List<GpbTrack> tracks;

  /// [measure][track] -> voices (one for GP3/GP4, two for GP5).
  final List<List<List<List<GpbBeat>>>> bars;
}

class GpBinaryBuilder {
  GpBinaryBuilder(this.major, {this.minor = 10});

  /// 3, 4 or 5.
  final int major;

  /// GP5 minor version: 0 or 10.
  final int minor;

  final BytesBuilder _out = BytesBuilder();

  // -- primitives --------------------------------------------------------------

  void u8(int v) => _out.addByte(v & 0xFF);
  void i8(int v) => _out.addByte(v & 0xFF);
  void boolean(bool v) => u8(v ? 1 : 0);
  void i16(int v) {
    u8(v);
    u8(v >> 8);
  }

  void i32(int v) {
    for (var i = 0; i < 4; i++) {
      u8(v >> (8 * i));
    }
  }

  void f64(double v) {
    final d = ByteData(8)..setFloat64(0, v, Endian.little);
    _out.add(d.buffer.asUint8List());
  }

  void bytes(List<int> b) => _out.add(b);

  void byteSizeString(String s, int size) {
    final data = latin1.encode(s);
    u8(data.length);
    final take = data.length < size ? data.length : size;
    _out.add(data.sublist(0, take));
    for (var i = take; i < size; i++) {
      u8(0);
    }
  }

  void intByteSizeString(String s) {
    final data = latin1.encode(s);
    i32(data.length + 1);
    u8(data.length);
    _out.add(data);
  }

  void intSizeString(String s) {
    final data = latin1.encode(s);
    i32(data.length);
    _out.add(data);
  }

  Uint8List take() => _out.takeBytes();

  // -- song ------------------------------------------------------------------------

  Uint8List build(GpbSong song) {
    final version = switch (major) {
      3 => 'FICHIER GUITAR PRO v3.00',
      4 => 'FICHIER GUITAR PRO v4.06',
      _ => minor == 0 ? 'FICHIER GUITAR PRO v5.00' : 'FICHIER GUITAR PRO v5.10',
    };
    byteSizeString(version, 30);
    intByteSizeString(song.title);
    intByteSizeString(''); // subtitle
    intByteSizeString(song.artist);
    intByteSizeString(song.album);
    if (major >= 5) {
      intByteSizeString(song.words);
      intByteSizeString(song.music);
    } else {
      intByteSizeString(song.music);
    }
    intByteSizeString(''); // copyright
    intByteSizeString(''); // tab
    intByteSizeString(''); // instructions
    i32(0); // notices
    if (major >= 5) {
      _lyrics(song);
      if (minor >= 10) bytes(List.filled(19, 0));
      bytes(List.filled(30, 0)); // page setup
      for (var i = 0; i < 10; i++) {
        intByteSizeString('');
      }
      intByteSizeString(song.tempoName);
      i32(song.tempo);
      if (minor >= 10) u8(0);
      i8(song.key);
      i32(0);
      _channels();
      for (var i = 0; i < 19; i++) {
        i16(-1);
      }
      i32(0);
    } else if (major == 4) {
      boolean(false);
      _lyrics(song);
      i32(song.tempo);
      i8(song.key);
      i32(0);
      _channels();
    } else {
      boolean(false);
      i32(song.tempo);
      i32(song.key);
      _channels();
    }
    i32(song.headers.length);
    i32(song.tracks.length);
    for (var i = 0; i < song.headers.length; i++) {
      _header(song.headers[i], i);
    }
    for (var i = 0; i < song.tracks.length; i++) {
      _track(song.tracks[i], i);
    }
    if (major >= 5) bytes(List.filled(minor == 0 ? 2 : 1, 0));
    for (var m = 0; m < song.bars.length; m++) {
      for (final voices in song.bars[m]) {
        final count = major >= 5 ? 2 : 1;
        for (var v = 0; v < count; v++) {
          final beats = v < voices.length ? voices[v] : <GpbBeat>[];
          i32(beats.length);
          for (final beat in beats) {
            _beat(beat);
          }
        }
        if (major >= 5) u8(0);
      }
    }
    return take();
  }

  void _lyrics(GpbSong song) {
    i32(song.lyricsTrack);
    for (var i = 0; i < 5; i++) {
      final line = i < song.lyrics.length ? song.lyrics[i] : (1, '');
      i32(line.$1);
      intSizeString(line.$2);
    }
  }

  void _channels() {
    for (var i = 0; i < 64; i++) {
      i32(25);
      bytes([13, 8, 0, 0, 0, 0, 0, 0]);
    }
  }

  void _header(GpbHeader h, int index) {
    if (major >= 5 && index > 0) u8(0);
    var flags = 0;
    if (h.numerator != null) flags |= 0x01;
    if (h.denominator != null) flags |= 0x02;
    if (h.repeatStart) flags |= 0x04;
    if (h.repeatClose > 0) flags |= 0x08;
    if (h.alternate != 0) flags |= 0x10;
    if (h.marker != null) flags |= 0x20;
    if (h.key != null) flags |= 0x40;
    if (h.doubleBar) flags |= 0x80;
    u8(flags);
    if (h.numerator != null) i8(h.numerator!);
    if (h.denominator != null) i8(h.denominator!);
    if (h.repeatClose > 0) i8(h.repeatClose);
    if (major < 5 && h.alternate != 0) u8(h.alternate);
    if (h.marker != null) {
      intByteSizeString(h.marker!);
      i32(0);
    }
    if (h.key != null) {
      i8(h.key!);
      u8(h.minor ? 1 : 0);
    }
    if (major >= 5 && h.alternate != 0) u8(h.alternate);
    if (major >= 5) {
      if (flags & 0x03 != 0) bytes([2, 2, 2, 2]);
      if (flags & 0x10 == 0) u8(0);
      u8(0);
    }
  }

  void _track(GpbTrack t, int index) {
    if (major >= 5 && (index == 0 || minor == 0)) u8(0);
    u8(t.percussion ? 1 : 0);
    byteSizeString(t.name, 40);
    i32(t.tuning.length);
    for (var i = 0; i < 7; i++) {
      i32(i < t.tuning.length ? t.tuning[i] : -1);
    }
    i32(t.port);
    i32(t.channel);
    i32(t.channel + 1);
    i32(24);
    i32(t.capo);
    i32(0x0000FF);
    if (major >= 5) {
      bytes(List.filled(4 + 25 + 12, 0));
      if (minor == 0) {
        bytes([0, 0, 0]);
      } else {
        bytes(List.filled(8, 0));
        intByteSizeString('');
        intByteSizeString('');
      }
    }
  }

  void _beat(GpbBeat b) {
    var flags = 0;
    if (b.dotted) flags |= 0x01;
    if (b.chord != null) flags |= 0x02;
    if (b.text != null) flags |= 0x04;
    if (b.hasEffects) flags |= 0x08;
    if (b.tempo != null) flags |= 0x10;
    if (b.tuplet != null) flags |= 0x20;
    if (b.rest || b.empty) flags |= 0x40;
    u8(flags);
    if (b.rest || b.empty) u8(b.rest ? 2 : 0);
    i8(b.duration);
    if (b.tuplet != null) i32(b.tuplet!);
    if (b.chord != null) _chord(b.chord!);
    if (b.text != null) intByteSizeString(b.text!);
    if (b.hasEffects) _beatEffects(b);
    if (b.tempo != null) _mix(b);
    var strings = 0;
    for (final n in b.notes) {
      strings |= 1 << (7 - n.string);
    }
    u8(strings);
    final sorted = [...b.notes]..sort((x, y) => x.string.compareTo(y.string));
    for (final n in sorted) {
      _note(n);
    }
    if (major >= 5) i16(0);
  }

  void _chord(GpbChord c) {
    if (major >= 5) {
      u8(1);
      bytes(List.filled(16, 0));
      byteSizeString(c.name, 21);
      bytes(List.filled(4, 0));
      i32(c.firstFret);
      for (var i = 0; i < 7; i++) {
        i32(i < c.frets.length ? c.frets[i] : -1);
      }
      bytes(List.filled(32, 0));
      return;
    }
    // Old format (GP3/GP4).
    boolean(false);
    intByteSizeString(c.name);
    i32(c.firstFret);
    if (c.firstFret != 0) {
      for (var i = 0; i < 6; i++) {
        i32(i < c.frets.length ? c.frets[i] : -1);
      }
    }
  }

  void _beatEffects(GpbBeat b) {
    if (major == 3) {
      var f = 0;
      if (b.vibrato) f |= 0x01;
      if (b.slap != 0) f |= 0x20;
      u8(f);
      if (b.slap != 0) {
        u8(b.slap);
        i32(0);
      }
      return;
    }
    var f1 = 0;
    var f2 = 0;
    if (b.vibrato) f1 |= 0x01;
    if (b.slap != 0) f1 |= 0x20;
    if (b.pickStroke != 0) f2 |= 0x02;
    u8(f1);
    u8(f2);
    if (b.slap != 0) u8(b.slap);
    if (b.pickStroke != 0) i8(b.pickStroke);
  }

  void _mix(GpbBeat b) {
    i8(-1);
    if (major >= 5) bytes(List.filled(12 + (minor == 0 ? 3 : 4), 0xFF));
    for (var i = 0; i < 6; i++) {
      i8(-1);
    }
    if (major >= 5) intByteSizeString(b.tempoName);
    i32(b.tempo!);
    u8(0);
    if (major >= 5 && minor >= 10) u8(0);
    if (major >= 4) u8(0);
    if (major >= 5) {
      i8(-1);
      if (minor >= 10) {
        intByteSizeString('');
        intByteSizeString('');
      }
    }
  }

  void _note(GpbNote n) {
    var flags = 0x20; // type + fret
    if (n.heavyAccent && major >= 5) flags |= 0x02;
    if (n.ghost) flags |= 0x04;
    if (n.hasEffects) flags |= 0x08;
    if (n.dynamic != null) flags |= 0x10;
    if (n.accent) flags |= 0x40;
    u8(flags);
    u8(n.tie ? 2 : (n.dead ? 3 : 1));
    if (n.dynamic != null) i8(n.dynamic!);
    i8(n.fret);
    if (major >= 5) u8(n.swap ? 0x02 : 0);
    if (n.hasEffects) _noteEffects(n);
  }

  void _bend(GpbBend b) {
    u8(b.type);
    i32(b.points.fold(0, (m, p) => p.$2 > m ? p.$2 : m));
    i32(b.points.length);
    for (final p in b.points) {
      i32(p.$1);
      i32(p.$2);
      u8(0);
    }
  }

  void _grace(GpbGrace g) {
    i8(g.fret);
    u8(g.dynamic);
    u8(g.transition);
    u8(g.duration);
    if (major >= 5) u8(g.flags);
  }

  void _noteEffects(GpbNote n) {
    if (major == 3) {
      var f = 0;
      if (n.bend != null) f |= 0x01;
      if (n.hammer) f |= 0x02;
      if (n.slide != 0) f |= 0x04;
      if (n.letRing) f |= 0x08;
      if (n.grace != null) f |= 0x10;
      u8(f);
      if (n.bend != null) _bend(n.bend!);
      if (n.grace != null) _grace(n.grace!);
      return;
    }
    var f1 = 0;
    var f2 = 0;
    if (n.bend != null) f1 |= 0x01;
    if (n.hammer) f1 |= 0x02;
    if (n.letRing) f1 |= 0x08;
    if (n.grace != null) f1 |= 0x10;
    if (n.staccato) f2 |= 0x01;
    if (n.palmMute) f2 |= 0x02;
    if (n.tremolo != 0) f2 |= 0x04;
    if (n.slide != 0) f2 |= 0x08;
    if (n.harmonic != 0) f2 |= 0x10;
    if (n.trill != null) f2 |= 0x20;
    if (n.vibrato) f2 |= 0x40;
    u8(f1);
    u8(f2);
    if (n.bend != null) _bend(n.bend!);
    if (n.grace != null) _grace(n.grace!);
    if (n.tremolo != 0) u8(n.tremolo);
    if (n.slide != 0) {
      if (major >= 5) {
        u8(n.slide);
      } else {
        i8(n.slide);
      }
    }
    if (n.harmonic != 0) {
      u8(n.harmonic);
      if (major >= 5 && n.harmonic == 2) bytes([0, 0, 0]);
      if (major >= 5 && n.harmonic == 3) u8(12);
    }
    if (n.trill != null) {
      i8(n.trill!);
      u8(1);
    }
  }
}

/// A small one-track song: [bars] beats per measure in 4/4.
Uint8List gpbSimple(
  int major, {
  List<List<GpbBeat>>? bars,
  List<List<GpbBeat>>? voice2,
  List<GpbHeader>? headers,
  GpbTrack? track,
  int minor = 10,
  List<(int, String)> lyrics = const [],
  String title = 'Test',
}) {
  final content =
      bars ??
      [
        [
          for (var i = 0; i < 4; i++) GpbBeat(notes: [GpbNote(1, i)]),
        ],
      ];
  return GpBinaryBuilder(major, minor: minor).build(
    GpbSong(
      title: title,
      lyricsTrack: lyrics.isEmpty ? 0 : 1,
      lyrics: lyrics,
      headers:
          headers ??
          [
            for (var i = 0; i < content.length; i++)
              i == 0 ? GpbHeader(numerator: 4, denominator: 4) : GpbHeader(),
          ],
      tracks: [track ?? GpbTrack()],
      bars: [
        for (var m = 0; m < content.length; m++)
          [
            [content[m], if (voice2 != null && m < voice2.length) voice2[m]],
          ],
      ],
    ),
  );
}
