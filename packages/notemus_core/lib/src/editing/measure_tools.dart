// Copying measures, and finding a voice's list inside one.

import '../../core/measure.dart';
import '../../core/musical_element.dart';
import '../../core/note.dart';
import '../../core/staff.dart';
import '../../core/time_signature.dart';
import '../../core/voice.dart';
import 'durations.dart';
import 'score_time.dart';

/// A new measure with [measure]'s settings and copies of its element lists.
///
/// The elements themselves are shared: they are never mutated in place, so a
/// copy of the lists is enough to edit one measure without touching the other.
Measure copyMeasure(Measure measure) {
  final Measure copy;
  if (measure is MultiVoiceMeasure) {
    final multi = MultiVoiceMeasure();
    for (final v in measure.sortedVoices) {
      multi.addVoice(copyVoice(v));
    }
    copy = multi;
  } else {
    copy = Measure(
      autoBeaming: measure.autoBeaming,
      beamingMode: measure.beamingMode,
      manualBeamGroups: measure.manualBeamGroups,
    );
  }
  copySettings(measure, copy);
  copy.elements.addAll(measure.elements);
  return copy;
}

/// A copy of [voice] with its own element list.
Voice copyVoice(Voice voice, {List<MusicalElement>? elements}) => Voice(
  number: voice.number,
  elements: elements ?? List<MusicalElement>.of(voice.elements),
  name: voice.name,
  forcedStemDirection: voice.forcedStemDirection,
  horizontalOffset: voice.horizontalOffset,
  color: voice.color,
);

/// Copies the mutable settings of [from] onto [to].
///
/// `Measure.inheritedTimeSignature` is not copied: it is an input hint the
/// editor never writes (ADR-005, action item 8). The meter in force is read
/// from the explicit time signatures instead (see [meterInForce]).
void copySettings(Measure from, Measure to) {
  to
    ..autoBeaming = from.autoBeaming
    ..beamingMode = from.beamingMode
    ..manualBeamGroups = from.manualBeamGroups
    ..number = from.number
    ..isImplicit = from.isImplicit
    ..isIrregular = from.isIrregular;
}

/// A copy of [measure] that keeps voice [voice] in a list of its own.
///
/// A plain [Measure] keeps every voice in one list, and rests carry no voice
/// number, so a rest written there always counts in voice 1. Writing into
/// voice 2 therefore needs a [MultiVoiceMeasure]: this moves the timed
/// elements of every voice other than 1 into their own [Voice], and adds an
/// empty one for [voice] if it has none.
MultiVoiceMeasure withOwnVoice(Measure measure, int voice) {
  final multi = MultiVoiceMeasure();
  copySettings(measure, multi);
  final byVoice = <int, List<MusicalElement>>{};
  if (measure is MultiVoiceMeasure) {
    for (final v in measure.sortedVoices) {
      multi.addVoice(copyVoice(v));
    }
    multi.elements.addAll(measure.elements);
  } else {
    for (final e in measure.elements) {
      final timed =
          DurationMath.ofElement(e).isPositive || (e is Note && e.isGraceNote);
      final n = Measure.voiceNumberOf(e);
      if (timed && n != Measure.defaultVoice) {
        (byVoice[n] ??= <MusicalElement>[]).add(e);
      } else {
        multi.elements.add(e);
      }
    }
    for (final entry in byVoice.entries) {
      multi.addVoice(Voice(number: entry.key, elements: entry.value));
    }
  }
  if (voice != Measure.defaultVoice && multi.getVoice(voice) == null) {
    multi.addVoice(Voice(number: voice, elements: <MusicalElement>[]));
  }
  return multi;
}

/// The meter in force at measure [index] of [staff]: the last time signature
/// at or before it, or the measure's inherited one.
TimeSignature? meterInForce(Staff staff, int index) {
  if (staff.measures.isEmpty) return null;
  final last = index.clamp(0, staff.measures.length - 1);
  for (var i = last; i >= 0; i--) {
    final m = staff.measures[i];
    final ts = m.timeSignature;
    if (ts != null) return ts;
    if (m.inheritedTimeSignature != null) return m.inheritedTimeSignature;
  }
  return null;
}

/// The exact length of one bar of [meter], or null for free time.
ScoreTime? barLength(TimeSignature? meter) {
  if (meter == null || meter.isFreeTime || meter.denominator <= 0) {
    return null;
  }
  return ScoreTime(meter.numerator, meter.denominator);
}
