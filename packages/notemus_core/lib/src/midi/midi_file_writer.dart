import 'dart:convert';
import 'dart:typed_data';

import 'midi_models.dart';

/// Writes a [MidiSequence] as a Standard MIDI File (format 0 for one track,
/// format 1 otherwise).
///
/// Any sequence is written, however extreme: negative ticks count as tick 0,
/// a gap longer than a delta time can hold (0x0FFFFFFF ticks) is bridged with
/// empty text events, and an empty track is a valid track. It throws an
/// [ArgumentError] only for what the file format cannot represent at all:
/// a `ticksPerQuarter` outside 1..32767, more than 65535 tracks, a gap
/// between two events of more than 4096 × 0x0FFFFFFF ticks (over 30 years at
/// 480 ticks per quarter and 120 BPM), a marker text over 256 MiB, or a
/// track over 4 GiB.
class MidiFileWriter {
  static Uint8List write(MidiSequence sequence) {
    // SMF stores the metrical division as an unsigned 15-bit value; reject
    // out-of-range resolutions instead of silently truncating them.
    if (sequence.ticksPerQuarter < 1 || sequence.ticksPerQuarter > 0x7FFF) {
      throw ArgumentError.value(
        sequence.ticksPerQuarter,
        'ticksPerQuarter',
        'must be in 1..32767 for a Standard MIDI File',
      );
    }

    final buffer = BytesBuilder();

    final trackCount = sequence.tracks.length;
    if (trackCount > 0xFFFF) {
      throw ArgumentError.value(
        trackCount,
        'tracks',
        'a Standard MIDI File holds at most 65535 tracks',
      );
    }
    final format = trackCount <= 1 ? 0 : 1;

    buffer.add(_ascii('MThd'));
    buffer.add(_u32be(6));
    buffer.add(_u16be(format));
    buffer.add(_u16be(trackCount));
    buffer.add(_u16be(sequence.ticksPerQuarter));

    for (final track in sequence.tracks) {
      final trackData = _buildTrackData(track);
      if (trackData.length > 0xFFFFFFFF) {
        throw ArgumentError.value(
          trackData.length,
          'track',
          'a Standard MIDI File track holds at most 4 GiB',
        );
      }
      buffer.add(_ascii('MTrk'));
      buffer.add(_u32be(trackData.length));
      buffer.add(trackData);
    }

    return buffer.toBytes();
  }

  static Uint8List _buildTrackData(MidiTrack track) {
    final events = List<MidiEvent>.from(track.events)
      ..sort((a, b) {
        final tickComparison = a.tick.compareTo(b.tick);
        if (tickComparison != 0) return tickComparison;
        return _eventPriority(a.type).compareTo(_eventPriority(b.type));
      });

    final bytes = BytesBuilder();
    int lastTick = 0;

    for (final event in events) {
      final tick = event.tick < 0 ? 0 : event.tick;
      var delta = tick - lastTick;
      if (delta < 0) delta = 0;
      // A delta time is a variable-length quantity of at most four bytes
      // (0x0FFFFFFF). A longer gap is bridged with empty text meta events,
      // which every reader skips. Before, `_vlq` was handed the raw value:
      // past 2^56 its shift register overflowed to a negative number and
      // the encoding loop never ended.
      if (delta > _maxBridges * _maxVlq) {
        // Bridging would cost one event per 0x0FFFFFFF ticks: a tick of 2^62
        // meant 2^34 events and gigabytes of output.
        throw ArgumentError.value(
          event.tick,
          'tick',
          'is more than ${_maxBridges * _maxVlq} ticks after the previous '
              'event of its track',
        );
      }
      while (delta > _maxVlq) {
        bytes.add(_vlq(_maxVlq));
        bytes.add(const <int>[0xFF, 0x01, 0x00]);
        delta -= _maxVlq;
      }
      bytes.add(_vlq(delta));
      bytes.add(_encodeEvent(event));
      lastTick = tick;
    }

    bytes.add(const <int>[0x00, 0xFF, 0x2F, 0x00]);
    return bytes.toBytes();
  }

  static List<int> _encodeEvent(MidiEvent event) {
    switch (event.type) {
      case MidiEventType.noteOn:
        return <int>[
          0x90 | (event.channel & 0x0F),
          (event.note ?? 0) & 0x7F,
          (event.velocity ?? 0) & 0x7F,
        ];

      case MidiEventType.noteOff:
        return <int>[
          0x80 | (event.channel & 0x0F),
          (event.note ?? 0) & 0x7F,
          (event.velocity ?? 0) & 0x7F,
        ];

      case MidiEventType.programChange:
        return <int>[
          0xC0 | (event.channel & 0x0F),
          (event.program ?? 0) & 0x7F,
        ];

      case MidiEventType.controlChange:
        return <int>[
          0xB0 | (event.channel & 0x0F),
          (event.controller ?? 0) & 0x7F,
          (event.value ?? 0) & 0x7F,
        ];

      case MidiEventType.tempo:
        final bpm = event.bpm == null || event.bpm! <= 0 ? 120 : event.bpm!;
        final microsPerQuarter = (60000000 / bpm).round().clamp(1, 0xFFFFFF);
        return <int>[
          0xFF,
          0x51,
          0x03,
          (microsPerQuarter >> 16) & 0xFF,
          (microsPerQuarter >> 8) & 0xFF,
          microsPerQuarter & 0xFF,
        ];

      case MidiEventType.timeSignature:
        final numerator = (event.numerator ?? 4).clamp(1, 255);
        final denominator = (event.denominator ?? 4).clamp(1, 255);
        final denominatorPower = _powerOfTwoIndex(denominator);
        return <int>[0xFF, 0x58, 0x04, numerator, denominatorPower, 24, 8];

      case MidiEventType.marker:
        final text = event.markerText ?? '';
        final payload = utf8.encode(text);
        if (payload.length > _maxVlq) {
          throw ArgumentError.value(
            payload.length,
            'markerText',
            'a meta event holds at most 0x0FFFFFFF bytes',
          );
        }
        return <int>[0xFF, 0x06, ..._vlq(payload.length), ...payload];
    }
  }
}

int _eventPriority(MidiEventType type) {
  return switch (type) {
    MidiEventType.tempo => 0,
    MidiEventType.timeSignature => 1,
    MidiEventType.marker => 2,
    MidiEventType.programChange => 3,
    MidiEventType.controlChange => 4,
    MidiEventType.noteOff => 5,
    MidiEventType.noteOn => 6,
  };
}

List<int> _ascii(String value) => ascii.encode(value);

List<int> _u16be(int value) {
  return <int>[(value >> 8) & 0xFF, value & 0xFF];
}

List<int> _u32be(int value) {
  return <int>[
    (value >> 24) & 0xFF,
    (value >> 16) & 0xFF,
    (value >> 8) & 0xFF,
    value & 0xFF,
  ];
}

/// Largest value a MIDI variable-length quantity can encode (four bytes).
const int _maxVlq = 0x0FFFFFFF;

/// Most empty events written to bridge one gap longer than [_maxVlq].
const int _maxBridges = 4096;

/// Encodes [value] (0..[_maxVlq]) as a MIDI variable-length quantity.
List<int> _vlq(int value) {
  assert(value >= 0 && value <= _maxVlq);
  int buffer = value & 0x7F;
  final output = <int>[];

  while ((value >>= 7) > 0) {
    buffer <<= 8;
    buffer |= ((value & 0x7F) | 0x80);
  }

  while (true) {
    output.add(buffer & 0xFF);
    if ((buffer & 0x80) != 0) {
      buffer >>= 8;
    } else {
      break;
    }
  }

  return output;
}

int _powerOfTwoIndex(int denominator) {
  int value = denominator;
  int exponent = 0;
  while (value > 1 && value.isEven) {
    value ~/= 2;
    exponent++;
  }
  if (value != 1) {
    return 2;
  }
  return exponent.clamp(0, 7);
}
