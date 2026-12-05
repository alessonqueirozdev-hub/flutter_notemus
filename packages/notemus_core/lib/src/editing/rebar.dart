// Re-barring (#46): carry an over-full bar's overflow into the next measure.

import '../../core/barline.dart';
import '../../core/measure.dart';
import '../../core/staff.dart';
import 'measure_tools.dart';
import 'staff_voices.dart';
import 'voice_content.dart';

/// What [rebar] did.
class RebarResult {
  /// The re-barred staff. The staff passed to [rebar] is not modified.
  final Staff staff;

  /// How many measures were added at the end to hold the overflow.
  final int measuresAdded;

  /// How many notes and chords were cut at a barline (and tied, unless
  /// `tieSplitNotes` was false).
  final int notesSplit;

  /// How many tuplets straddled a barline. A tuplet cannot be cut, so it moved
  /// whole into the next bar and the time it left behind was filled with
  /// rests; the music after it starts later than written.
  final int tupletsMoved;

  /// One line per bar that overflowed, in the style of the importers'
  /// `warnings`.
  final List<String> report;

  const RebarResult({
    required this.staff,
    required this.measuresAdded,
    required this.notesSplit,
    required this.tupletsMoved,
    required this.report,
  });

  /// Whether anything moved.
  bool get changed => report.isNotEmpty;
}

/// Re-bars [staff] so no measure holds more than its meter allows.
///
/// Each voice is carried on its own: what a bar holds past its meter moves to
/// the start of the same voice in the next bar, pushing that bar's music
/// later, and so on until a bar absorbs it or the staff ends (then measures
/// are added). A note or chord that straddles the barline is cut in two and,
/// when [tieSplitNotes] is set, tied across it, so it still sounds as one
/// note. Rests are cut without ties.
///
/// Left alone: pickup and irregular bars (`Measure.isImplicit`,
/// `Measure.isIrregular`), bars with no meter or in free time, and bars that
/// are short. Re-barring only carries forward; it never pulls music back to
/// fill a short bar.
///
/// With [fillWithRests], a voice that ends short in an added measure is
/// completed with rests, and the rests of the bars that changed are rewritten
/// on the beat; by default the last bar is left as short as the music that
/// reached it and the written rests are kept.
///
/// The result is a new [Staff] with new [Measure]s. Elements that did not
/// move are shared with the input, which is never modified.
RebarResult rebar(
  Staff staff, {
  bool tieSplitNotes = true,
  bool fillWithRests = false,
}) {
  final copy = Staff(
    measures: [for (final m in staff.measures) copyMeasure(m)],
    lineCount: staff.lineCount,
    name: staff.name,
    abbreviation: staff.abbreviation,
    transposition: staff.transposition,
  );
  final voices = StaffVoices(copy);
  final stats = CarryStats();
  carryOverflow(
    voices,
    from: 0,
    tie: tieSplitNotes,
    fillAppended: fillWithRests,
    appendMeasure: () => voices.insertMeasure(copy.measures.length, Measure()),
    stats: stats,
  );
  voices.commit();
  return RebarResult(
    staff: copy,
    measuresAdded: stats.measuresAdded,
    notesSplit: stats.notesSplit,
    tupletsMoved: stats.tupletsMoved,
    report: List.unmodifiable(stats.report),
  );
}

/// Counters for [carryOverflow].
class CarryStats {
  int measuresAdded = 0;
  int notesSplit = 0;
  int tupletsMoved = 0;
  final Set<int> touched = <int>{};
  final List<String> report = <String>[];
}

/// Carries overflow forward through the measures of [voices] from [from].
///
/// [appendMeasure] must add one measure at the end of the staff. With
/// [fillAppended], a voice that ends short where music was carried in is
/// completed with rests, and rests are rewritten on the beat. With
/// [onlyVoice] set, only that voice is examined. With [settle], the walk stops
/// at the first measure (from [from] on) after which nothing is carried, which
/// is all an edit that only touched [from] needs.
void carryOverflow(
  StaffVoices voices, {
  required int from,
  required void Function() appendMeasure,
  required CarryStats stats,
  int? onlyVoice,
  bool tie = true,
  bool fillAppended = false,
  bool settle = false,
}) {
  final carry = <int, List<VoiceItem>>{};
  final carryOthers = <int, List<AnchoredElement>>{};
  for (var m = from; ; m++) {
    var appended = false;
    if (m >= voices.measureCount) {
      if (carry.isEmpty) break;
      appendMeasure();
      stats.measuresAdded++;
      appended = true;
    }
    final cap = voices.capacityOf(m);
    final candidates = <int>{
      for (final v in voices.voicesIn(m))
        if (onlyVoice == null || v == onlyVoice) v,
      ...carry.keys,
    }.toList()..sort();
    for (final v in candidates) {
      final incoming = carry.remove(v);
      final incomingOthers = carryOthers.remove(v) ?? const [];
      final probe = voices.voice(m, v, forWrite: false);
      final overflows = cap != null && probe.contentLength > cap;
      if (incoming == null && !overflows) continue;
      final mv = voices.voice(m, v);
      if (incoming != null && incoming.isNotEmpty) {
        final shift = incoming.last.end;
        for (final item in mv.items) {
          item.onset += shift;
        }
        for (final o in mv.others) {
          final opening =
              o.anchor.isZero && MeasureVoice.rankOf(o.element) <= 2;
          if (!opening) o.anchor += shift;
        }
        mv.items.insertAll(0, incoming);
        for (final o in incomingOthers) {
          mv.addOther(o.element, o.anchor);
        }
        if (fillAppended && cap != null) padVoice(mv, cap);
        mv.dirty = true;
        stats.touched.add(m);
      }
      if (cap != null && mv.contentLength > cap) {
        final overflow = mv.contentLength - cap;
        final res = splitItemsAt(mv.items, cap, tie: tie);
        stats.notesSplit += res.splitNotes;
        stats.tupletsMoved += res.movedTuplets;
        carry[v] = res.tail;
        final moving = [
          for (final o in mv.others)
            if (o.anchor >= cap && o.element is! Barline) o,
        ];
        mv.others.removeWhere(moving.contains);
        carryOthers[v] = [
          for (final o in moving) AnchoredElement(o.element, o.anchor - cap),
        ];
        if (fillAppended) normalizeRests(mv.items);
        mv.dirty = true;
        stats.touched.add(m);
        stats.report.add(
          'Measure ${m + 1}, voice $v: carried $overflow of a whole note '
          'into measure ${m + 2}'
          '${res.splitNotes > 0 ? ', tying ${res.splitNotes} note(s) across the barline' : ''}'
          '${res.movedTuplets > 0 ? ', moving ${res.movedTuplets} tuplet(s) whole' : ''}.',
        );
      }
    }
    if (appended && cap != null && fillAppended) {
      for (final v in voices.voicesIn(m)) {
        final probe = voices.voice(m, v, forWrite: false);
        if (v == 1 || probe.items.isNotEmpty) padVoice(voices.voice(m, v), cap);
      }
    }
    if (settle && carry.isEmpty) break;
  }
}
