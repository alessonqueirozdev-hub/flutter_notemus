// Writes example/assets/samples/blues_lick.gp, the Guitar Pro sample of the
// playground: a short A minor blues lick for lead guitar with a bass line,
// written for this repository and released under CC0-1.0.
//
// The sample is built here from the model rather than drawn in Guitar Pro, so
// it can be regenerated and reviewed as code. Run from packages/notemus_core
// (it needs only the pure-Dart core):
//
//   cd packages/notemus_core
//   dart run ../../example/tool/make_guitar_sample.dart
// notemus_core arrives through flutter_notemus; this script runs from the
// core package, which depends on nothing else.
// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:notemus_core/notemus_core.dart';

const _guitar = TabTuning.guitarStandard;
const _bass = TabTuning.bassStandard;

/// A fretted note on [string] (1 = highest) at [fret], lasting [type].
Note _n(
  TabTuning tuning,
  int string,
  int fret,
  DurationType type, {
  int dots = 0,
  TabTechniques? t,
}) {
  final open = tuning.stringNumbered(string)!;
  final midi = open.midiNumber + fret;
  return Note(
    pitch: PitchUtils.fromMidiNumber(midi),
    duration: MusicDuration(type, dots: dots),
    tabString: string,
    tabFret: fret,
    tabTechniques: t,
  );
}

Note _g(int s, int f, DurationType d, {TabTechniques? t}) =>
    _n(_guitar, s, f, d, t: t);
Note _b(int s, int f, DurationType d, {TabTechniques? t}) =>
    _n(_bass, s, f, d, t: t);

const _e = DurationType.eighth;
const _q = DurationType.quarter;
const _h = DurationType.half;

Measure _bar(List<MusicalElement> elements, {bool first = false}) {
  final m = Measure();
  if (first) {
    m.elements
      ..add(Clef(clefType: ClefType.tab6))
      ..add(TimeSignature(numerator: 4, denominator: 4))
      ..add(TempoMark(beatUnit: DurationType.quarter, bpm: 96));
  }
  m.elements.addAll(elements);
  return m;
}

void main() {
  const pm = TabTechniques(palmMute: true);
  const hammer = TabTechniques(legato: TabLegato.hammerOn);
  const pull = TabTechniques(legato: TabLegato.pullOff);
  const slide = TabTechniques(slide: TabSlide.shift);
  const vib = TabTechniques(vibrato: true);
  const bendRelease = TabTechniques(bend: TabBend(semitones: 2, release: true));
  const bend = TabTechniques(bend: TabBend(semitones: 2));

  final lead = Staff(name: 'Lead guitar', tabTuning: _guitar)
    ..add(_bar([
      _g(5, 0, _e, t: pm),
      _g(5, 0, _e, t: pm),
      _g(3, 5, _e, t: hammer),
      _g(3, 7, _e),
      _g(2, 5, _e),
      _g(2, 8, _e, t: bend),
      _g(2, 5, _e),
      _g(3, 7, _e),
    ], first: true))
    ..add(_bar([
      _g(3, 5, _q, t: slide),
      _g(3, 7, _q),
      _g(4, 7, _e, t: pull),
      _g(4, 5, _e),
      _g(5, 7, _q, t: vib),
    ]))
    ..add(_bar([
      _g(1, 5, _e, t: hammer),
      _g(1, 8, _e),
      _g(1, 5, _e),
      _g(2, 8, _e, t: bendRelease),
      _g(2, 5, _e),
      _g(3, 7, _e, t: pull),
      _g(3, 5, _e),
      _g(4, 7, _e),
    ]))
    ..add(_bar([
      _g(4, 7, _h, t: const TabTechniques(vibrato: true, letRing: true)),
      _g(5, 12, _q, t: const TabTechniques(harmonic: TabHarmonic.natural)),
      Rest(duration: const MusicDuration(_q)),
    ]));

  const slap = TabTechniques(slap: true);
  const pop = TabTechniques(pop: true);
  Measure bassBar(List<MusicalElement> e, {bool first = false}) {
    final m = _bar(e, first: first);
    if (first) {
      m.elements[0] = Clef(clefType: ClefType.tab4);
    }
    return m;
  }

  final bass = Staff(name: 'Bass', tabTuning: _bass)
    ..add(bassBar([
      for (var i = 0; i < 4; i++) _b(3, 0, _q),
    ], first: true))
    ..add(bassBar([_b(3, 3, _q), _b(3, 3, _q), _b(2, 0, _q), _b(2, 0, _q)]))
    ..add(bassBar([
      for (var i = 0; i < 4; i++) ...[
        _b(3, 0, _e, t: slap),
        _b(1, 2, _e, t: pop)
      ],
    ]))
    ..add(bassBar(
        [_b(3, 0, _h), _b(4, 0, _q), Rest(duration: const MusicDuration(_q))]));

  final score = Score(
    title: 'Blues Lick in A',
    composer: 'flutter_notemus authors (CC0-1.0)',
    staffGroups: [
      StaffGroup(staves: [lead], name: 'Lead guitar'),
      StaffGroup(staves: [bass], name: 'Bass'),
    ],
  );
  final warnings = <String>[];
  final bytes = GuitarProExporter.scoreToGp(score, warnings: warnings);
  final out = File('../../example/assets/samples/blues_lick.gp')
    ..writeAsBytesSync(bytes);
  stdout.writeln('wrote ${out.path} (${bytes.length} bytes)');
  for (final w in warnings) {
    stdout.writeln('warning: $w');
  }
}
