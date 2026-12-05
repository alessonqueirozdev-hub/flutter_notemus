// Decoded voices of one staff, cached for the length of an edit.

import '../../core/measure.dart';
import '../../core/musical_element.dart';
import '../../core/staff.dart';
import '../../core/time_signature.dart';
import '../../core/voice.dart';
import 'measure_tools.dart';
import 'score_time.dart';
import 'voice_content.dart';

/// The decoded voices of [staff], cached so one edit decodes each measure
/// once and writes it back once.
///
/// Two voices that share a list (voices 1 and 2 of a plain [Measure]) cannot
/// both be edited through separate decodings, since each would write back
/// the other's old content. Writing to voice 2 or higher of a plain measure
/// therefore first replaces the measure with a [MultiVoiceMeasure] that keeps
/// that voice in its own list (see [withOwnVoice]).
class StaffVoices {
  /// The staff being edited.
  final Staff staff;

  /// Called once per measure before its element lists are written.
  final void Function(Measure measure)? onMeasureWillChange;

  /// Called before [Staff.measures] is changed.
  final void Function(Staff staff)? onStaffWillChange;

  final Map<List<MusicalElement>, MeasureVoice> _cache =
      Map<List<MusicalElement>, MeasureVoice>.identity();

  StaffVoices(this.staff, {this.onMeasureWillChange, this.onStaffWillChange});

  /// The number of measures.
  int get measureCount => staff.measures.length;

  /// The meter capacity of measure [m], or null when the bar is not metered
  /// or is a pickup/irregular bar, whose length is whatever it holds.
  ScoreTime? capacityOf(int m) {
    if (m >= 0 && m < staff.measures.length) {
      if (staff.measures[m].lastsAsLongAsContent) return null;
    }
    return barLength(meterAt(m));
  }

  /// The meter in force at measure [m], counting time signatures written by
  /// the edit in progress and not yet committed.
  TimeSignature? meterAt(int m) {
    if (staff.measures.isEmpty) return null;
    final last = m.clamp(0, staff.measures.length - 1);
    for (var i = last; i >= 0; i--) {
      final measure = staff.measures[i];
      final base = _cache[measure.elements];
      if (base != null) {
        TimeSignature? found;
        for (final o in base.others) {
          if (o.element is TimeSignature) found = o.element as TimeSignature;
        }
        if (found != null) return found;
      } else {
        final ts = measure.timeSignature;
        if (ts != null) return ts;
      }
      if (measure.inheritedTimeSignature != null) {
        return measure.inheritedTimeSignature;
      }
    }
    return null;
  }

  /// The length measure [m] lasts: its capacity, or for an unmetered or
  /// pickup bar the length of its longest voice.
  ScoreTime lengthOf(int m) {
    final cap = capacityOf(m);
    if (cap != null) return cap;
    var longest = ScoreTime.zero;
    for (final v in voicesIn(m)) {
      longest = longest.max(voice(m, v, forWrite: false).contentLength);
    }
    return longest;
  }

  /// The voice numbers with content in measure [m], always including 1.
  List<int> voicesIn(int m) {
    final measure = staff.measures[m];
    final voices = <int>{1};
    if (measure is MultiVoiceMeasure) voices.addAll(measure.voiceNumbers);
    for (final e in measure.elements) {
      final n = Measure.voiceNumberOf(e);
      if (n != 1 && MeasureVoice.isTimedElement(e)) voices.add(n);
    }
    return voices.toList()..sort();
  }

  /// The decoded content of voice [v] of measure [m].
  ///
  /// With [forWrite] false, a voice that does not have a list of its own is
  /// decoded into a throwaway view instead of restructuring the measure.
  MeasureVoice voice(int m, int v, {bool forWrite = true}) {
    final measure = staff.measures[m];
    if (measure is MultiVoiceMeasure) {
      final own = measure.getVoice(v);
      if (own != null) return _slot(measure, own.elements, v, ownList: true);
      if (v == Measure.defaultVoice) {
        return _slot(measure, measure.elements, v, ownList: false);
      }
    } else if (v == Measure.defaultVoice) {
      return _slot(measure, measure.elements, v, ownList: false);
    }
    if (!forWrite) {
      return MeasureVoice.decode(measure, measure.elements, v, ownList: false);
    }
    flushMeasure(measure);
    replaceMeasure(m, withOwnVoice(measure, v));
    return voice(m, v);
  }

  /// The list that holds measure [m]'s opening block (clef, key, meter) and
  /// its other untimed elements, decoded against voice 1.
  MeasureVoice base(int m) {
    final measure = staff.measures[m];
    return _slot(measure, measure.elements, 1, ownList: false);
  }

  MeasureVoice _slot(
    Measure measure,
    List<MusicalElement> backing,
    int v, {
    required bool ownList,
  }) {
    return _cache[backing] ??= MeasureVoice.decode(
      measure,
      backing,
      v,
      ownList: ownList,
    );
  }

  /// The cached decodings of [measure], dirty or not.
  Iterable<MeasureVoice> cachedOf(Measure measure) =>
      _cache.values.where((mv) => identical(mv.measure, measure));

  /// Writes back and forgets the decoded voices of [measure].
  void flushMeasure(Measure measure) {
    final mine = cachedOf(measure).toList();
    if (mine.any((mv) => mv.dirty)) onMeasureWillChange?.call(measure);
    for (final mv in mine) {
      if (mv.dirty) mv.encode();
      _cache.remove(mv.backing);
    }
  }

  /// Replaces measure [m] with [replacement].
  void replaceMeasure(int m, Measure replacement) {
    onStaffWillChange?.call(staff);
    final old = staff.measures[m];
    _dropCacheOf(old);
    staff.measures[m] = replacement;
  }

  /// Inserts [measure] at [index].
  void insertMeasure(int index, Measure measure) {
    onStaffWillChange?.call(staff);
    staff.measures.insert(index, measure);
  }

  /// Removes [count] measures from [index].
  void removeMeasures(int index, int count) {
    onStaffWillChange?.call(staff);
    for (var i = index; i < index + count; i++) {
      _dropCacheOf(staff.measures[i]);
    }
    staff.measures.removeRange(index, index + count);
  }

  void _dropCacheOf(Measure measure) {
    _cache.removeWhere((_, mv) => identical(mv.measure, measure));
  }

  /// Writes every changed voice back into the model.
  ///
  /// Returns the measures that changed.
  Set<Measure> commit() {
    final changed = Set<Measure>.identity();
    for (final mv in _cache.values) {
      if (mv.dirty) changed.add(mv.measure);
    }
    for (final m in changed) {
      onMeasureWillChange?.call(m);
    }
    for (final mv in _cache.values) {
      if (mv.dirty) mv.encode();
    }
    _cache.clear();
    return changed;
  }

  /// Drops every decoding without writing anything back.
  void discard() => _cache.clear();
}
