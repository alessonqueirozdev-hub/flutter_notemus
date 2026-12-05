part of 'edit_session.dart';

/// Meter changes and re-barring (#46).
extension MeterCommands on EditSession {
  /// Changes the meter to [numerator]/[denominator] from measure [measure]
  /// (by default the selection's) on every staff, and re-bars the music up
  /// to the next meter change.
  ///
  /// The music keeps its order and its durations; only the barlines move.
  /// Every voice of every staff is laid end to end and cut again at the new
  /// bar length: a note that straddles a new barline is split and tied
  /// across it, the last bar is completed with rests, and bars are added or
  /// removed (on every staff alike) as the music needs. A tuplet that would
  /// straddle a barline moves whole into the next bar.
  ///
  /// A pickup bar (`Measure.isImplicit`) at [measure] is left as it is; the
  /// change applies from the bar after it.
  void setTimeSignature(int numerator, int denominator, {int? measure}) {
    if (numerator < 1 || numerator > 64) {
      throw ArgumentError.value(numerator, 'numerator', 'must be 1 to 64');
    }
    if (denominator < 1 ||
        denominator > 128 ||
        denominator & (denominator - 1) != 0) {
      throw ArgumentError.value(
        denominator,
        'denominator',
        'must be a power of two up to 128',
      );
    }
    if (staves.isEmpty) return;
    var m = measure ?? _structureAnchor().measure;
    m = m.clamp(0, staves.first.measures.length - 1);
    _transact('Meter $numerator/$denominator', (ctx) {
      final newBar = ScoreTime(numerator, denominator);
      // Where the segment ends: the next bar with a meter of its own.
      var end = staves.first.measures.length;
      for (var k = m + 1; k < end; k++) {
        if (staves.first.measures[k].timeSignature != null) {
          end = k;
          break;
        }
      }
      final pickup = staves.first.measures[m].isImplicit;
      final from = pickup ? m + 1 : m;
      // The old bar lengths, before the new meter is in place.
      final oldLengths = <int, List<ScoreTime>>{
        for (var s = 0; s < staves.length; s++)
          s: [for (var k = from; k < end; k++) ctx.lengthOf(s, k)],
      };
      final rebuilt = <int, List<Measure>>{};
      for (var s = 0; s < staves.length; s++) {
        rebuilt[s] = _reflow(
          ctx,
          s,
          from,
          end,
          oldLengths[s]!,
          newBar,
          TimeSignature(numerator: numerator, denominator: denominator),
          // A pickup keeps its own (old) meter; the new one starts after it.
          placeMeterIn: pickup ? m : from,
        );
      }
      var count = 0;
      for (final list in rebuilt.values) {
        if (list.length > count) count = list.length;
      }
      for (var s = 0; s < staves.length; s++) {
        final sv = ctx._voices(s);
        final list = rebuilt[s]!;
        while (list.length < count) {
          list.add(_restBar(newBar));
        }
        if (end > from) sv.removeMeasures(from, end - from);
        for (var i = 0; i < list.length; i++) {
          sv.insertMeasure(from + i, list[i]);
        }
        ctx._markBoundary(s, from);
        ctx._markBoundary(s, from + list.length);
      }
      if (pickup) {
        // The meter sign goes on the pickup, which keeps its length.
        for (var s = 0; s < staves.length; s++) {
          final base = ctx.baseOf(s, m);
          base.others.removeWhere(
            (o) => o.anchor.isZero && o.element is TimeSignature,
          );
          base.addOther(
            TimeSignature(numerator: numerator, denominator: denominator),
            ScoreTime.zero,
            rank: 2,
          );
        }
      }
      _selection = const EmptySelection();
      final c = _input.cursor;
      _input = _input.copyWith(
        cursor: ScorePoint(
          c.staff,
          c.measure.clamp(0, staves[c.staff].measures.length),
        ),
        clearLastEntry: true,
      );
    });
  }

  static Measure _restBar(ScoreTime length) {
    final m = Measure();
    for (final d in DurationMath.decompose(length)) {
      m.elements.add(Rest(duration: d));
    }
    return m;
  }

  /// The measures that replace [from, end) on [staff] when its music is laid
  /// end to end and cut every [bar].
  List<Measure> _reflow(
    EditContext ctx,
    int staff,
    int from,
    int end,
    List<ScoreTime> oldLengths,
    ScoreTime bar,
    TimeSignature meter, {
    required int placeMeterIn,
  }) {
    final sv = ctx._voices(staff);
    final old = [for (var k = from; k < end; k++) staves[staff].measures[k]];
    final voices = <int>{1};
    for (var k = from; k < end; k++) {
      voices.addAll(sv.voicesIn(k));
    }
    // Every voice end to end, and every untimed element at its global time.
    final flat = <int, List<VoiceItem>>{};
    final others = <int, List<AnchoredElement>>{};
    final opening = <MusicalElement>[];
    final closing = <MusicalElement>[];
    var start = ScoreTime.zero;
    for (var i = 0; i < old.length; i++) {
      final k = from + i;
      final len = oldLengths[i];
      for (final v in voices) {
        final mv = sv.voice(k, v, forWrite: false);
        final list = flat[v] ??= <VoiceItem>[];
        if (mv.items.isEmpty) {
          list.addAll(
            restsFor(ScoreTime.zero, len).map((r) => r..onset += start),
          );
        } else {
          for (final item in mv.items) {
            item.onset += start;
            list.add(item);
          }
          final got = mv.contentLength - start;
          if (got < len) {
            list.addAll(restsFor(got, len - got).map((r) => r..onset += start));
          }
        }
        if (v != 1 && mv.ownList) {
          for (final o in mv.others) {
            (others[v] ??= []).add(
              AnchoredElement(o.element, start + o.anchor),
            );
          }
        }
      }
      for (final o in sv.base(k).others) {
        final e = o.element;
        if (i == 0 && o.anchor.isZero && MeasureVoice.rankOf(e) <= 2) {
          if (e is! TimeSignature) opening.add(e);
          continue;
        }
        if (e is TimeSignature) continue;
        if (e is Barline && i == old.length - 1 && o.anchor >= len) {
          closing.add(e);
          continue;
        }
        (others[1] ??= []).add(AnchoredElement(e, start + o.anchor));
      }
      start += len;
    }

    for (final list in flat.values) {
      for (final item in list) {
        final splittable =
            item is VoiceLeaf &&
            (item.isSounding || item.isRest || item.element is Space);
        if (!splittable) {
          if (item.length > bar) {
            throw EditException(
              'a tuplet lasting ${item.length} does not fit a '
              '${meter.numerator}/${meter.denominator} bar',
            );
          }
        }
      }
    }
    // Cut every voice at each multiple of the bar.
    final chunks = <int, List<List<VoiceItem>>>{};
    var count = 1;
    for (final entry in flat.entries) {
      final list = entry.value;
      final out = <List<VoiceItem>>[];
      while (list.isNotEmpty) {
        final tail = splitItemsAt(list, bar).tail;
        out.add([...list]);
        list
          ..clear()
          ..addAll(tail);
      }
      chunks[entry.key] = out;
      if (out.length > count) count = out.length;
    }
    for (final out in chunks.values) {
      while (out.length < count) {
        out.add(<VoiceItem>[]);
      }
    }

    final result = <Measure>[];
    for (var k = 0; k < count; k++) {
      final template = k < old.length ? old[k] : null;
      final upper = <int, List<VoiceItem>>{};
      for (final v in voices) {
        if (v == 1) continue;
        final chunk = chunks[v]![k];
        final restsOnly = chunk.every(
          (i) => i is VoiceLeaf && (i.isRest || i.element is Space),
        );
        if (!restsOnly) upper[v] = chunk;
      }
      final Measure measure = upper.isEmpty ? Measure() : MultiVoiceMeasure();
      if (template != null) {
        measure
          ..autoBeaming = template.autoBeaming
          ..beamingMode = template.beamingMode
          ..manualBeamGroups = template.manualBeamGroups
          ..number = template.number;
      }
      final lo = bar * k;
      final hi = bar * (k + 1);
      bool inBar(ScoreTime t) => t >= lo && (t < hi || (k == count - 1));

      final base = MeasureVoice.decode(
        measure,
        measure.elements,
        1,
        ownList: false,
      );
      base.items
        ..clear()
        ..addAll(chunks[1]![k]);
      padVoice(base, bar);
      normalizeRests(base.items);
      if (k == 0) {
        for (final e in opening) {
          base.addOther(e, ScoreTime.zero, rank: MeasureVoice.rankOf(e));
        }
        if (from == placeMeterIn) {
          base.addOther(meter, ScoreTime.zero, rank: 2);
        }
      }
      for (final o in others[1] ?? const <AnchoredElement>[]) {
        if (inBar(o.anchor)) {
          base.addOther(
            o.element,
            o.anchor - lo,
            rank: MeasureVoice.rankOf(o.element),
          );
        }
      }
      if (k == count - 1) {
        for (final e in closing) {
          base.addOther(e, bar, rank: 3);
        }
      }
      base.encode();
      if (measure is MultiVoiceMeasure) {
        upper.forEach((v, chunk) {
          final voice = Voice(number: v, elements: <MusicalElement>[]);
          measure.addVoice(voice);
          final mv = MeasureVoice.decode(
            measure,
            voice.elements,
            v,
            ownList: true,
          );
          mv.items.addAll(chunk);
          padVoice(mv, bar);
          normalizeRests(mv.items);
          for (final o in others[v] ?? const <AnchoredElement>[]) {
            if (inBar(o.anchor)) mv.addOther(o.element, o.anchor - lo);
          }
          mv.encode();
        });
      }
      result.add(measure);
    }
    return result;
  }

  /// Carries what over-full bars hold past their meter into the following
  /// bars, on every staff and voice, tying notes cut at a barline (#46).
  ///
  /// The opt-in fix for imported music that overflows its bars: nothing else
  /// re-bars on its own. Bars are added at the end of every staff as needed.
  /// Returns what was done, one line per bar that overflowed.
  List<String> rebarOverfullMeasures({bool tieSplitNotes = true}) {
    return _transact('Re-bar', (ctx) {
      final report = <String>[];
      for (var s = 0; s < staves.length; s++) {
        final stats = CarryStats();
        carryOverflow(
          ctx._voices(s),
          from: 0,
          appendMeasure: () => ctx._appendForCarry(s),
          stats: stats,
          tie: tieSplitNotes,
          fillAppended: true,
        );
        for (final m in stats.touched) {
          for (final v in ctx.voicesIn(s, m)) {
            ctx._mark(s, v, m);
          }
        }
        report.addAll(stats.report.map((line) => 'Staff ${s + 1}, $line'));
      }
      return report;
    });
  }
}
