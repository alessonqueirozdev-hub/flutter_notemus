// Pitch arithmetic for note entry: diatonic steps, spelling and octave choice.

import '../../core/clef.dart';
import '../../core/pitch.dart';
import '../rendering/accidental_resolver.dart';

/// Pitch arithmetic the editor needs: diatonic steps, enharmonic spelling,
/// the octave a typed letter lands in, transposition.
///
/// All of it works on written pitches. Nothing here knows about a staff's
/// transposition; a transposing instrument is edited in written pitch.
abstract final class PitchMath {
  static const List<String> _steps = Pitch.validSteps;
  static const List<int> _stepSemitones = [0, 2, 4, 5, 7, 9, 11];

  /// The index of [step] in C D E F G A B.
  static int stepIndex(String step) => _steps.indexOf(step.toUpperCase());

  /// The number of diatonic steps from C-1 to [pitch]: C4 is 35, D4 is 36.
  static int diatonicNumber(Pitch pitch) =>
      (pitch.octave + 1) * 7 + stepIndex(pitch.step);

  /// The pitch with diatonic number [number] and alteration [alter].
  ///
  /// The octave is clamped to the range [Pitch] accepts, -1 to 10.
  static Pitch fromDiatonic(int number, {double alter = 0.0}) {
    var octave = number ~/ 7 - 1;
    var index = number % 7;
    if (number < 0) {
      octave = -1;
      index = 0;
    }
    if (octave > 10) {
      octave = 10;
      index = 6;
    }
    return Pitch(step: _steps[index], octave: octave, alter: alter);
  }

  /// The MIDI number of [pitch], rounding microtones to the nearest semitone.
  static int midiOf(Pitch pitch) =>
      (pitch.octave + 1) * 12 +
      _stepSemitones[stepIndex(pitch.step)] +
      pitch.effectiveAlter.round();

  /// The alteration that [key] gives [step]: 1 for F in G major, 0 for C.
  static double keyAlter(String step, int keyCount) =>
      AccidentalResolver.keyAlterForStep(step, keyCount).toDouble();

  /// The pitch on the middle line of a five-line staff under [clef].
  ///
  /// Used to place the first typed note when there is no previous note to
  /// stay close to: it lands in the octave nearest the middle of the staff.
  static Pitch middleLinePitch(Clef? clef) {
    final type = clef?.actualClefType ?? ClefType.treble;
    final shift = clef?.octaveShift ?? 0;
    final base = switch (type) {
      ClefType.treble ||
      ClefType.treble8va ||
      ClefType.treble8vb ||
      ClefType.treble15ma ||
      ClefType.treble15mb => const Pitch(step: 'B', octave: 4),
      ClefType.bass ||
      ClefType.bass8va ||
      ClefType.bass8vb ||
      ClefType.bass15ma ||
      ClefType.bass15mb => const Pitch(step: 'D', octave: 3),
      ClefType.bassThirdLine => const Pitch(step: 'F', octave: 3),
      ClefType.soprano => const Pitch(step: 'G', octave: 4),
      ClefType.mezzoSoprano => const Pitch(step: 'E', octave: 4),
      ClefType.alto => const Pitch(step: 'C', octave: 4),
      ClefType.c8vb => const Pitch(step: 'C', octave: 4),
      ClefType.tenor => const Pitch(step: 'A', octave: 3),
      ClefType.baritone => const Pitch(step: 'F', octave: 3),
      _ => const Pitch(step: 'B', octave: 4),
    };
    if (shift == 0) return base;
    return fromDiatonic(diatonicNumber(base) + shift * 7);
  }

  /// The pitch a typed letter [step] stands for.
  ///
  /// The octave is the one closest to [reference] (the previous note, or the
  /// middle line of the staff): within a fourth, so a typed letter never lands
  /// more than a tritone away. The alteration is the key's: F in G major is
  /// F sharp, written without an accidental because the key implies it.
  static Pitch nearestPitch(String step, Pitch reference, {int keyCount = 0}) {
    final upper = step.toUpperCase();
    if (!Pitch.isValidStep(upper)) {
      throw ArgumentError.value(step, 'step', 'expected a letter A–G');
    }
    final ref = diatonicNumber(reference);
    final target = stepIndex(upper);
    // Candidates in the octave of the reference and its neighbours; keep the
    // one with the fewest diatonic steps away, preferring below on a tie (a
    // fourth up and a fifth down are not a tie: 3 steps beats 4).
    var best = 0;
    var bestDistance = 1 << 30;
    for (
      var octave = reference.octave - 1;
      octave <= reference.octave + 1;
      octave++
    ) {
      final n = (octave + 1) * 7 + target;
      final d = (n - ref).abs();
      if (d < bestDistance) {
        best = n;
        bestDistance = d;
      }
    }
    return fromDiatonic(best, alter: keyAlter(upper, keyCount));
  }

  /// Spells MIDI number [midi].
  ///
  /// A spelling that is diatonic in the key wins (B flat in F major, not A
  /// sharp). Otherwise [preferSharps] decides, which is how an editor spells
  /// a note moved with the arrow keys: up gives sharps, down gives flats.
  static Pitch spell(int midi, {int keyCount = 0, bool preferSharps = true}) {
    final octave = midi ~/ 12 - 1;
    final pc = midi % 12;
    // Diatonic in the key?
    for (var i = 0; i < 7; i++) {
      final alter = keyAlter(_steps[i], keyCount).round();
      if ((_stepSemitones[i] + alter) % 12 == pc) {
        final o = octave + _octaveCarry(_stepSemitones[i] + alter);
        return _safe(_steps[i], o, alter.toDouble());
      }
    }
    for (var i = 0; i < 7; i++) {
      if (_stepSemitones[i] == pc) return _safe(_steps[i], octave, 0);
    }
    if (preferSharps) {
      final i = _stepSemitones.indexOf((pc - 1) % 12);
      return _safe(_steps[i], octave, 1);
    }
    final i = _stepSemitones.indexOf((pc + 1) % 12);
    return _safe(_steps[i], octave, -1);
  }

  // B sharp sounds as C of the octave above; C flat as B of the octave below.
  // When the diatonic spelling crosses C, the written octave moves the other
  // way.
  static int _octaveCarry(int semitone) => semitone >= 12
      ? -1
      : semitone < 0
      ? 1
      : 0;

  static Pitch _safe(String step, int octave, double alter) =>
      Pitch(step: step, octave: octave.clamp(-1, 10), alter: alter);

  /// [pitch] moved by [semitones], respelled.
  static Pitch transposeChromatic(
    Pitch pitch,
    int semitones, {
    int keyCount = 0,
  }) {
    if (semitones == 0) return pitch;
    final midi = (midiOf(pitch) + semitones).clamp(0, 127);
    return spell(midi, keyCount: keyCount, preferSharps: semitones > 0);
  }

  /// [pitch] moved by [steps] diatonic steps in the key.
  ///
  /// The new note takes the key's alteration, as a step up from E in C major
  /// is F and in G major is F sharp.
  static Pitch transposeDiatonic(Pitch pitch, int steps, {int keyCount = 0}) {
    final n = diatonicNumber(pitch) + steps;
    final probe = fromDiatonic(n);
    return fromDiatonic(n, alter: keyAlter(probe.step, keyCount));
  }

  /// [pitch] moved by [octaves], keeping its spelling.
  static Pitch transposeOctave(Pitch pitch, int octaves) => Pitch(
    step: pitch.step,
    octave: (pitch.octave + octaves).clamp(-1, 10),
    alter: pitch.alter,
    accidentalType: pitch.accidentalType,
    customAccidentalGlyph: pitch.customAccidentalGlyph,
  );

  /// The other spellings of [pitch], in order: the next one is the
  /// spelling a "respell" command moves to. Alterations stay within a double
  /// sharp or flat. The list starts with [pitch] itself.
  static List<Pitch> enharmonics(Pitch pitch) {
    final midi = midiOf(pitch);
    final result = <Pitch>[pitch];
    final n = diatonicNumber(pitch);
    for (final delta in const [-2, -1, 1, 2]) {
      final probe = fromDiatonic(n + delta);
      final natural = midiOf(probe);
      final alter = midi - natural;
      if (alter.abs() <= 2) {
        result.add(_safe(probe.step, probe.octave, alter.toDouble()));
      }
    }
    // Keep the original first, then the rest by the size of the accidental.
    final rest = result.sublist(1)
      ..sort((a, b) => a.alter.abs().compareTo(b.alter.abs()));
    return [pitch, ...rest];
  }

  /// The pitch [interval] diatonic steps above (positive) or below
  /// (negative) [pitch], in the key. [interval] counts like musicians do: 3 is
  /// a third (two steps), -3 a third below, 8 an octave. 1 and -1 are the
  /// unison.
  static Pitch intervalFrom(Pitch pitch, int interval, {int keyCount = 0}) {
    if (interval == 0) {
      throw ArgumentError.value(interval, 'interval', 'must not be 0');
    }
    final steps = interval > 0 ? interval - 1 : interval + 1;
    return transposeDiatonic(pitch, steps, keyCount: keyCount);
  }
}
