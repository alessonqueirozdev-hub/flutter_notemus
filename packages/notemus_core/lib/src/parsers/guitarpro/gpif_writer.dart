// lib/src/parsers/guitarpro/gpif_writer.dart
//
// Writes a [GpSong] as GPIF (Guitar Pro 7/8 XML) and packs it as a `.gp`
// archive. The element structure follows the documents Guitar Pro 7 itself
// writes (the ones in the test fixtures); gpif_reader.dart reads back
// everything written here.

import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'gp_song.dart';

/// [song] as a GPIF document.
String gpifFromSong(GpSong song) => _GpifWriter(song).write();

/// [gpif] packed as a Guitar Pro 7/8 `.gp` archive for [trackCount] tracks.
Uint8List gpArchive(String gpif, int trackCount) {
  final archive = Archive()
    ..addFile(ArchiveFile.string('VERSION', '7.0'))
    ..addFile(ArchiveFile.string('Content/score.gpif', gpif))
    ..addFile(
      ArchiveFile.bytes(
        'Content/PartConfiguration',
        _partConfiguration(trackCount),
      ),
    )
    ..addFile(
      ArchiveFile.bytes(
        'Content/LayoutConfiguration',
        _layoutConfiguration(trackCount),
      ),
    );
  return ZipEncoder().encodeBytes(archive);
}

/// Which staves (notation and tablature) each track shows, for the
/// multi-track view and for each track's own view.
Uint8List _partConfiguration(int tracks) {
  final out = BytesBuilder();
  void int32(int v) =>
      out.add([v >> 24 & 0xFF, v >> 16 & 0xFF, v >> 8 & 0xFF, v & 0xFF]);
  int32(tracks + 1);
  int32(0);
  out.addByte(tracks);
  for (var i = 0; i < tracks; i++) {
    out.addByte(3);
  }
  for (var i = 0; i < tracks; i++) {
    int32(0);
    out.add([1, 3]);
  }
  int32(1);
  return out.toBytes();
}

Uint8List _layoutConfiguration(int tracks) {
  final out = BytesBuilder()..add([0, 0, 0, 4, 1, 0]);
  for (var i = 0; i < tracks; i++) {
    out.add([0xFF, 0xFF]);
  }
  out.add([0, 0, 0, 0]);
  return out.toBytes();
}

const List<String> _sharpNames = [
  'C',
  'C',
  'D',
  'D',
  'E',
  'F',
  'F',
  'G',
  'G',
  'A',
  'A',
  'B',
];

String _noteValueName(int value) => switch (value) {
  1 => 'Whole',
  2 => 'Half',
  4 => 'Quarter',
  8 => 'Eighth',
  16 => '16th',
  32 => '32nd',
  64 => '64th',
  _ => '128th',
};

class _GpifWriter {
  _GpifWriter(this.song);

  final GpSong song;
  final XmlBuilder _x = XmlBuilder();

  // Id tables, filled while the tracks are walked.
  final List<(List<int> voices, String? clef)> _bars = [];
  final List<List<int>> _voices = [];
  final List<void Function()> _beatWriters = [];
  final List<void Function()> _noteWriters = [];
  final Map<String, int> _rhythms = {};

  String write() {
    // Bars, voices, beats and notes get their ids track by track, bar by bar.
    final barIds = <List<int>>[for (final _ in song.masterBars) <int>[]];
    final diagrams = <List<(GpChord, int)>>[];
    for (final track in song.tracks) {
      final chords = <(GpChord, int)>[];
      diagrams.add(chords);
      final hammerFrom = <int, Set<int>>{};
      for (var b = 0; b < song.masterBars.length; b++) {
        final bar = b < track.bars.length ? track.bars[b] : GpBar();
        final voiceIds = <int>[];
        for (var v = 0; v < 4; v++) {
          if (v >= bar.voices.length || bar.voices[v].beats.isEmpty) {
            voiceIds.add(-1);
            continue;
          }
          final pending = hammerFrom.putIfAbsent(v, () => <int>{});
          final beatIds = [
            for (final beat in bar.voices[v].beats)
              _addBeat(beat, track, chords, pending),
          ];
          voiceIds.add(_voices.length);
          _voices.add(beatIds);
        }
        barIds[b].add(_bars.length);
        _bars.add((voiceIds, bar.clef));
      }
    }

    _x.processing('xml', 'version="1.0" encoding="utf-8"');
    _x.element(
      'GPIF',
      nest: () {
        _x.element('GPVersion', nest: '7');
        _x.element('GPRevision', nest: '12021');
        _x.element(
          'Encoding',
          nest: () => _x.element('EncodingDescription', nest: 'GP7'),
        );
        _score();
        _masterTrack();
        _x.element('AudioTracks', nest: '');
        _x.element(
          'Tracks',
          nest: () {
            for (var t = 0; t < song.tracks.length; t++) {
              _track(t, song.tracks[t], diagrams[t]);
            }
          },
        );
        _masterBars(barIds);
        _x.element(
          'Bars',
          nest: () {
            for (var i = 0; i < _bars.length; i++) {
              final (voices, clef) = _bars[i];
              _x.element(
                'Bar',
                attributes: {'id': '$i'},
                nest: () {
                  _x.element('Clef', nest: clef ?? 'G2');
                  _x.element('Voices', nest: voices.join(' '));
                },
              );
            }
          },
        );
        _x.element(
          'Voices',
          nest: () {
            for (var i = 0; i < _voices.length; i++) {
              _x.element(
                'Voice',
                attributes: {'id': '$i'},
                nest: () => _x.element('Beats', nest: _voices[i].join(' ')),
              );
            }
          },
        );
        _x.element(
          'Beats',
          nest: () {
            for (final w in _beatWriters) {
              w();
            }
          },
        );
        _x.element(
          'Notes',
          nest: () {
            for (final w in _noteWriters) {
              w();
            }
          },
        );
        _x.element(
          'Rhythms',
          nest: () {
            for (final entry in _rhythms.entries) {
              final parts = entry.key.split(':').map(int.parse).toList();
              _x.element(
                'Rhythm',
                attributes: {'id': '${entry.value}'},
                nest: () {
                  _x.element('NoteValue', nest: _noteValueName(parts[0]));
                  if (parts[1] > 0) {
                    _x.element(
                      'AugmentationDot',
                      attributes: {'count': '${parts[1]}'},
                    );
                  }
                  if (parts[2] != parts[3]) {
                    _x.element(
                      'PrimaryTuplet',
                      attributes: {'num': '${parts[2]}', 'den': '${parts[3]}'},
                    );
                  }
                },
              );
            }
          },
        );
      },
    );
    return _x.buildDocument().toXmlString(pretty: true);
  }

  void _cdata(String name, String text) =>
      _x.element(name, nest: () => _x.cdata(text));

  void _score() {
    _x.element(
      'Score',
      nest: () {
        _cdata('Title', song.title);
        _cdata('SubTitle', song.subtitle);
        _cdata('Artist', song.artist);
        _cdata('Album', song.album);
        _cdata('Words', song.words);
        _cdata('Music', song.music);
        _cdata('WordsAndMusic', '');
        _cdata('Copyright', song.copyright);
        _cdata('Tabber', song.tabber);
        _cdata('Instructions', song.instructions);
        _cdata('Notices', song.notices.join('\n'));
        _x.element('ScoreSystemsDefaultLayout', nest: '4');
        _x.element('ScoreSystemsLayout', nest: '4');
        _x.element('ScoreZoomPolicy', nest: 'Value');
        _x.element('ScoreZoom', nest: '1');
        _x.element('MultiVoice', nest: '1>');
      },
    );
  }

  void _tempo(int bar, double position, int bpm, String? text) {
    _x.element(
      'Automation',
      nest: () {
        _x.element('Type', nest: 'Tempo');
        _x.element('Linear', nest: 'false');
        _x.element('Bar', nest: '$bar');
        _x.element('Position', nest: _number(position));
        _x.element('Visible', nest: 'true');
        if (text != null && text.isNotEmpty) _cdata('Text', text);
        _x.element('Value', nest: '$bpm 2');
      },
    );
  }

  static String _number(double v) {
    if (v == v.roundToDouble()) return v.round().toString();
    return v.toStringAsFixed(12).replaceFirst(RegExp(r'0+$'), '');
  }

  void _masterTrack() {
    _x.element(
      'MasterTrack',
      nest: () {
        if (song.masterBars.isNotEmpty && song.masterBars.first.anacrusis) {
          _x.element('Anacrusis');
        }
        _x.element(
          'Tracks',
          nest: [for (var i = 0; i < song.tracks.length; i++) i].join(' '),
        );
        _x.element(
          'Automations',
          nest: () {
            _tempo(0, 0, song.tempo, song.tempoName);
            for (var b = 0; b < song.masterBars.length; b++) {
              final master = song.masterBars[b];
              final length = master.numerator / master.denominator;
              for (final t in master.tempoChanges) {
                _tempo(b, (t.offset / length).clamp(0.0, 1.0), t.bpm, t.text);
              }
            }
          },
        );
      },
    );
  }

  void _track(int index, GpTrack track, List<(GpChord, int)> chords) {
    final color = track.color ?? 0xE07040;
    _x.element(
      'Track',
      attributes: {'id': '$index'},
      nest: () {
        _cdata('Name', track.name);
        _cdata('ShortName', track.shortName ?? '');
        _x.element(
          'Color',
          nest: '${color >> 16 & 0xFF} ${color >> 8 & 0xFF} ${color & 0xFF}',
        );
        _x.element('SystemsDefautLayout', nest: '3');
        _x.element('SystemsLayout', nest: '1');
        _x.element('PalmMute', nest: '0');
        _x.element('PlayingStyle', nest: 'Default');
        _x.element(
          'InstrumentSet',
          nest: () {
            final drums = track.percussion;
            _x.element('Name', nest: drums ? 'Drum Kit' : 'Electric Guitar');
            _x.element('Type', nest: drums ? 'drumKit' : 'electricGuitar');
            _x.element('LineCount', nest: '5');
            _x.element(
              'Elements',
              nest: () => _x.element(
                'Element',
                nest: () {
                  _x.element('Name', nest: drums ? 'Drums' : 'Pitched');
                  _x.element('Type', nest: drums ? 'drums' : 'pitched');
                  _x.element('SoundbankName', nest: '');
                  _x.element(
                    'Articulations',
                    nest: () => _x.element(
                      'Articulation',
                      nest: () {
                        _x.element('Name', nest: '');
                        _x.element('StaffLine', nest: '0');
                        _x.element(
                          'Noteheads',
                          nest: 'noteheadBlack noteheadHalf noteheadWhole',
                        );
                        _x.element('TechniquePlacement', nest: 'outside');
                        _x.element('TechniqueSymbol', nest: '');
                        _x.element('InputMidiNumbers', nest: '');
                        _x.element('OutputRSESound', nest: '');
                        _x.element('OutputMidiNumber', nest: '0');
                      },
                    ),
                  );
                },
              ),
            );
          },
        );
        _x.element(
          'Transpose',
          nest: () {
            _x.element('Chromatic', nest: '0');
            _x.element('Octave', nest: track.percussion ? '0' : '-1');
          },
        );
        _x.element(
          'Sounds',
          nest: () => _x.element(
            'Sound',
            nest: () {
              _cdata('Name', track.percussion ? 'Drums' : 'Guitar');
              _cdata('Label', track.percussion ? 'Drums' : 'Guitar');
              _x.element(
                'Path',
                nest: track.percussion
                    ? 'Drums/Drum Kit'
                    : 'Stringed/Electric Guitars/Clean Guitar',
              );
              _x.element('Role', nest: 'User');
              _x.element(
                'MIDI',
                nest: () {
                  _x.element('LSB', nest: '0');
                  _x.element('MSB', nest: '0');
                  _x.element('Program', nest: '${track.program}');
                },
              );
            },
          ),
        );
        _x.element(
          'MidiConnection',
          nest: () {
            _x.element('Port', nest: '${track.port.clamp(0, 3)}');
            _x.element('PrimaryChannel', nest: '${track.channel}');
            _x.element(
              'SecondaryChannel',
              nest: '${track.percussion ? 9 : (track.channel + 1) % 16}',
            );
            _x.element('ForeOneChannelPerString', nest: 'false');
          },
        );
        _x.element('PlaybackState', nest: 'Default');
        _x.element('AudioEngineState', nest: 'MIDI');
        _x.element(
          'Lyrics',
          attributes: {'dispatched': 'true'},
          nest: () {
            for (var i = 0; i < 5; i++) {
              _x.element(
                'Line',
                nest: () {
                  _cdata('Text', '');
                  _x.element('Offset', nest: '0');
                },
              );
            }
          },
        );
        _x.element(
          'Staves',
          nest: () => _x.element(
            'Staff',
            nest: () => _x.element(
              'Properties',
              nest: () => _staffProperties(track, chords),
            ),
          ),
        );
      },
    );
  }

  void _property(String name, void Function() content) =>
      _x.element('Property', attributes: {'name': name}, nest: content);

  void _staffProperties(GpTrack track, List<(GpChord, int)> chords) {
    _property('CapoFret', () => _x.element('Fret', nest: '${track.capo}'));
    _property(
      'FretCount',
      () => _x.element('Number', nest: '${track.fretCount}'),
    );
    _property('PartialCapoFret', () => _x.element('Fret', nest: '0'));
    _property('PartialCapoStringFlags', () => _x.element('Flags', nest: '0'));
    if (!track.percussion) {
      _property('Tuning', () {
        _x.element('Pitches', nest: track.tuning.reversed.join(' '));
        _x.element('Instrument', nest: 'Guitar');
        if (track.tuningName != null) _cdata('Label', track.tuningName!);
        _x.element('LabelVisible', nest: 'true');
      });
    }
    _property('ChordCollection', () => _x.element('Items', nest: ''));
    _property(
      'DiagramCollection',
      () => _x.element(
        'Items',
        nest: () {
          for (final (chord, id) in chords) {
            _diagram(chord, id, track.tuning.length);
          }
        },
      ),
    );
  }

  void _diagram(GpChord chord, int id, int strings) {
    _x.element(
      'Item',
      attributes: {'id': '$id', 'name': chord.name},
      nest: () {
        final fretted = [
          for (final f in chord.frets)
            if (f != null && f > 0) f,
        ];
        final base =
            fretted.isEmpty || fretted.reduce((a, b) => a > b ? a : b) <= 5
            ? 0
            : fretted.reduce((a, b) => a < b ? a : b) - 1;
        _x.element(
          'Diagram',
          attributes: {
            'stringCount': '$strings',
            'fretCount': '5',
            'baseFret': '$base',
            'barsStates': '1 1 1 1 1',
          },
          nest: () {
            // Diagram strings count from the lowest (0).
            for (var s = 0; s < chord.frets.length && s < strings; s++) {
              final fret = chord.frets[s];
              if (fret == null) continue;
              _x.element(
                'Fret',
                attributes: {'string': '${strings - 1 - s}', 'fret': '$fret'},
              );
            }
            final show = chord.frets.any((f) => f != null);
            _x.element(
              'Property',
              attributes: {
                'name': 'ShowDiagram',
                'type': 'bool',
                'value': '$show',
              },
            );
            _x.element(
              'Property',
              attributes: {'name': 'ShowName', 'type': 'bool', 'value': 'true'},
            );
          },
        );
      },
    );
  }

  void _masterBars(List<List<int>> barIds) {
    _x.element(
      'MasterBars',
      nest: () {
        for (var b = 0; b < song.masterBars.length; b++) {
          final m = song.masterBars[b];
          _x.element(
            'MasterBar',
            nest: () {
              _x.element(
                'Key',
                nest: () {
                  _x.element('AccidentalCount', nest: '${m.keyFifths}');
                  _x.element('Mode', nest: m.keyMinor ? 'Minor' : 'Major');
                  _x.element(
                    'TransposeAs',
                    nest: m.keyFifths < 0 ? 'Flats' : 'Sharps',
                  );
                },
              );
              _x.element('Time', nest: '${m.numerator}/${m.denominator}');
              if (m.repeatStart || m.repeatCount > 0) {
                _x.element(
                  'Repeat',
                  attributes: {
                    'start': '${m.repeatStart}',
                    'end': '${m.repeatCount > 0}',
                    'count': '${m.repeatCount > 0 ? m.repeatCount : 0}',
                  },
                );
              }
              if (m.alternateEndings != 0) {
                _x.element(
                  'AlternateEndings',
                  nest: [
                    for (var i = 0; i < 8; i++)
                      if (m.alternateEndings & (1 << i) != 0) i + 1,
                  ].join(' '),
                );
              }
              if (m.marker != null) {
                _x.element(
                  'Section',
                  nest: () {
                    _cdata('Letter', m.markerLetter ?? '');
                    _cdata('Text', m.marker!);
                  },
                );
              }
              if (m.doubleBar) _x.element('DoubleBar');
              if (m.directionTargets.isNotEmpty ||
                  m.directionJumps.isNotEmpty) {
                _x.element(
                  'Directions',
                  nest: () {
                    for (final t in m.directionTargets) {
                      _x.element('Target', nest: t);
                    }
                    for (final j in m.directionJumps) {
                      _x.element('Jump', nest: j);
                    }
                  },
                );
              }
              _x.element('Bars', nest: barIds[b].join(' '));
            },
          );
        }
      },
    );
  }

  // -- beats and notes ---------------------------------------------------------------

  int _rhythm(GpBeat beat) {
    final key =
        '${beat.duration}:${beat.dots}:${beat.tupletNum}:${beat.tupletDen}';
    return _rhythms.putIfAbsent(key, () => _rhythms.length);
  }

  int _chordId(GpChord chord, List<(GpChord, int)> chords) {
    for (final (c, id) in chords) {
      if (c.name == chord.name && _sameFrets(c.frets, chord.frets)) return id;
    }
    final id = chords.length;
    chords.add((chord, id));
    return id;
  }

  static bool _sameFrets(List<int?> a, List<int?> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  int _addBeat(
    GpBeat beat,
    GpTrack track,
    List<(GpChord, int)> chords,
    Set<int> hammerFrom,
  ) {
    final id = _beatWriters.length;
    final rhythm = _rhythm(beat);
    final chord = beat.chord == null ? null : _chordId(beat.chord!, chords);
    final noteIds = <int>[];
    for (final note in beat.notes) {
      final destination = !beat.grace && hammerFrom.remove(note.string);
      noteIds.add(_addNote(note, track, destination));
      if (!beat.grace && note.hammer) hammerFrom.add(note.string);
    }
    _beatWriters.add(() {
      _x.element(
        'Beat',
        attributes: {'id': '$id'},
        nest: () {
          if (beat.grace) {
            _x.element(
              'GraceNotes',
              nest: beat.graceOnBeat ? 'OnBeat' : 'BeforeBeat',
            );
          }
          final dynamic = (beat.dynamic ?? gpDefaultDynamic).clamp(1, 8);
          _x.element('Dynamic', nest: gpDynamicNames[dynamic - 1]);
          if (chord != null) _x.element('Chord', nest: '$chord');
          if (beat.text != null) _cdata('FreeText', beat.text!);
          _x.element('Rhythm', attributes: {'ref': '$rhythm'});
          if (beat.tremoloPicking > 0) {
            _x.element(
              'Tremolo',
              nest: const ['1/2', '1/4', '1/8'][beat.tremoloPicking - 1],
            );
          }
          if (noteIds.isNotEmpty) _x.element('Notes', nest: noteIds.join(' '));
          if (beat.lyrics.any((l) => l != null && l.isNotEmpty)) {
            _x.element(
              'Lyrics',
              nest: () {
                for (final line in beat.lyrics) {
                  if (line == null || line.isEmpty) {
                    _x.element('Line');
                  } else {
                    _cdata('Line', line);
                  }
                }
              },
            );
          }
          if (beat.pickStroke != 0 || beat.slap || beat.pop) {
            _x.element(
              'Properties',
              nest: () {
                if (beat.pickStroke != 0) {
                  _property(
                    'PickStroke',
                    () => _x.element(
                      'Direction',
                      nest: beat.pickStroke == 1 ? 'Up' : 'Down',
                    ),
                  );
                }
                if (beat.slap) _property('Slapped', () => _x.element('Enable'));
                if (beat.pop) _property('Popped', () => _x.element('Enable'));
              },
            );
          }
        },
      );
    });
    return id;
  }

  int _addNote(GpNote note, GpTrack track, bool hammerDestination) {
    final id = _noteWriters.length;
    final strings = track.tuning.length;
    final midi = track.percussion
        ? (note.midi ?? 60)
        : (track.tuning[note.string - 1] + track.capo + note.fret).clamp(
            0,
            127,
          );
    _noteWriters.add(() {
      _x.element(
        'Note',
        attributes: {'id': '$id'},
        nest: () {
          if (note.tieOrigin || note.tieDestination) {
            _x.element(
              'Tie',
              attributes: {
                'origin': '${note.tieOrigin}',
                'destination': '${note.tieDestination}',
              },
            );
          }
          if (note.vibrato) _x.element('Vibrato', nest: 'Slight');
          if (note.letRing) _x.element('LetRing');
          if (note.ghost) _x.element('AntiAccent', nest: 'Normal');
          final accent =
              (note.staccato ? 0x01 : 0) |
              (note.heavyAccent ? 0x04 : 0) |
              (note.accent ? 0x08 : 0) |
              (note.tenuto ? 0x10 : 0);
          if (accent != 0) _x.element('Accent', nest: '$accent');
          final trill = note.trillFret;
          if (trill != null && !track.percussion) {
            _x.element(
              'Trill',
              nest: '${track.tuning[note.string - 1] + track.capo + trill}',
            );
          }
          _x.element('InstrumentArticulation', nest: '0');
          _x.element(
            'Properties',
            nest: () {
              _pitchProperty('ConcertPitch', midi, note.spelling, 0);
              if (!track.percussion) {
                _property(
                  'Fret',
                  () => _x.element('Fret', nest: '${note.fret}'),
                );
              }
              _property('Midi', () => _x.element('Number', nest: '$midi'));
              if (!track.percussion) {
                _property(
                  'String',
                  () => _x.element('String', nest: '${strings - note.string}'),
                );
                _pitchProperty('TransposedPitch', midi, note.spelling, 12);
              }
              if (note.tap) _property('Tapped', () => _x.element('Enable'));
              if (note.dead) _property('Muted', () => _x.element('Enable'));
              if (note.palmMute) {
                _property('PalmMuted', () => _x.element('Enable'));
              }
              if (note.slide != 0) {
                _property(
                  'Slide',
                  () => _x.element('Flags', nest: '${note.slide}'),
                );
              }
              if (note.hammer) {
                _property('HopoOrigin', () => _x.element('Enable'));
              }
              if (hammerDestination) {
                _property('HopoDestination', () => _x.element('Enable'));
              }
              final harmonic = note.harmonic;
              if (harmonic != null) {
                _property(
                  'HarmonicType',
                  () => _x.element(
                    'HType',
                    nest: switch (harmonic) {
                      GpHarmonic.natural => 'Natural',
                      GpHarmonic.artificial => 'Artificial',
                      GpHarmonic.pinch => 'Pinch',
                      GpHarmonic.tapped => 'Tap',
                      GpHarmonic.semi => 'Semi',
                      GpHarmonic.feedback => 'Feedback',
                    },
                  ),
                );
                _property(
                  'HarmonicFret',
                  () => _x.element(
                    'HFret',
                    nest: harmonic == GpHarmonic.natural
                        ? '${note.fret}'
                        : '12',
                  ),
                );
              }
              final bend = note.bend;
              if (bend != null) _bend(bend);
            },
          );
        },
      );
    });
    return id;
  }

  void _pitchProperty(String name, int midi, GpSpelling? spelling, int shift) {
    var step = _sharpNames[midi % 12];
    var alter = const [0, 1, 0, 1, 0, 0, 1, 0, 1, 0, 1, 0][midi % 12];
    if (spelling != null &&
        spelling.step.isNotEmpty &&
        spelling.alter.abs() <= 2) {
      step = spelling.step;
      alter = spelling.alter;
    }
    // Guitar Pro numbers octaves one higher than MIDI's C4 = 60; the octave
    // of the written step (B#3 is MIDI 60, Cb5 is MIDI 71).
    const base = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11};
    final octave = ((midi - alter - base[step]!) / 12).round() + shift ~/ 12;
    _property(
      name,
      () => _x.element(
        'Pitch',
        nest: () {
          _x.element('Step', nest: step);
          _x.element(
            'Accidental',
            nest: switch (alter) {
              1 => '#',
              2 => '##',
              -1 => 'b',
              -2 => 'bb',
              _ => '',
            },
          );
          _x.element('Octave', nest: '$octave');
        },
      ),
    );
  }

  void _bend(GpBend bend) {
    final peak = bend.semitones * 50;
    final origin = bend.preBend ? peak : 0.0;
    final middle = bend.preBend ? peak : (bend.release ? peak : peak / 2);
    final destination = bend.release ? 0.0 : peak;
    void value(String name, double v) =>
        _property(name, () => _x.element('Float', nest: v.toStringAsFixed(6)));
    _property('Bended', () => _x.element('Enable'));
    value('BendOriginOffset', 0);
    value('BendOriginValue', origin);
    value('BendMiddleOffset1', 50);
    value('BendMiddleOffset2', 50);
    value('BendMiddleValue', middle);
    value('BendDestinationOffset', 100);
    value('BendDestinationValue', destination);
  }
}
