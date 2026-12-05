part of 'edit_session.dart';

/// Where a leaf sits in its decoded voice.
class _Handle {
  final MeasureVoice mv;
  final VoiceItem top;
  final VoiceLeaf leaf;
  final VoiceTupletGroup? group;

  /// Index into the leaf's grace notes when the reference is a grace note.
  final int? grace;

  _Handle(this.mv, this.top, this.leaf, this.group, this.grace);

  /// The element referred to: the grace note, or the leaf's element.
  MusicalElement get element =>
      grace != null ? leaf.graces[grace!] : leaf.element;

  /// The real onset of the leaf in the measure.
  ScoreTime get onset => group == null
      ? leaf.onset
      : group!.onset + leaf.onset.times(group!.ratio);

  /// The real length of the leaf.
  ScoreTime get length =>
      group == null ? leaf.length : leaf.length.times(group!.ratio);
}

/// The editing primitives a command works with, valid for the duration of
/// one [EditSession] step.
///
/// Everything a command changes goes through here, so the session can record
/// the measures before and after and restore them exactly on undo.
class EditContext {
  final EditSession _session;
  final _UndoStep _step;
  final Map<int, StaffVoices> _staffVoices = <int, StaffVoices>{};

  /// For tie repair: per staff, per voice, the measures written.
  final Map<int, Map<int, Set<int>>> _written = <int, Map<int, Set<int>>>{};

  EditContext._(this._session, this._step);

  /// The session this step belongs to.
  EditSession get session => _session;

  /// The score being edited.
  Score get score => _session.score;

  /// The staves, top to bottom.
  List<Staff> get staves => _session.staves;

  StaffVoices _voices(int staff) => _staffVoices[staff] ??= StaffVoices(
    staves[staff],
    onMeasureWillChange: _snapshotMeasure,
    onStaffWillChange: _snapshotStaff,
  );

  void _snapshotMeasure(Measure m) =>
      _step.before.putIfAbsent(m, () => _MeasureState(m));

  void _snapshotStaff(Staff s) {
    _step.staffBefore.putIfAbsent(s, () => List.of(s.measures));
    _step.structural = true;
  }

  void _mark(int staff, int voice, int measure) {
    ((_written[staff] ??= <int, Set<int>>{})[voice] ??= <int>{}).add(measure);
  }

  /// The number of measures (the first staff's; staves are kept aligned).
  int get measureCount => staves.isEmpty ? 0 : staves.first.measures.length;

  /// The meter capacity of [measure] on [staff], or null when the bar is a
  /// pickup or unmetered.
  ScoreTime? capacity(int staff, int measure) =>
      _voices(staff).capacityOf(measure);

  /// The length [measure] lasts on [staff].
  ScoreTime lengthOf(int staff, int measure) =>
      _voices(staff).lengthOf(measure);

  /// The decoded voice [voice] of [measure] on [staff], ready to be changed:
  /// a voice that is shorter than the meter is completed with rests first,
  /// so a write never leaves a gap.
  ///
  /// Set [MeasureVoice.dirty] after changing it.
  MeasureVoice voiceForWrite(int staff, int measure, int voice) {
    final sv = _voices(staff);
    final mv = sv.voice(measure, voice);
    final cap = sv.capacityOf(measure);
    if (cap != null && mv.contentLength < cap) padVoice(mv, cap);
    _mark(staff, voice, measure);
    return mv;
  }

  /// The decoded voice for reading only.
  MeasureVoice voiceForRead(int staff, int measure, int voice) =>
      _voices(staff).voice(measure, voice, forWrite: false);

  /// The list holding [measure]'s opening block and untimed elements.
  MeasureVoice baseOf(int staff, int measure) => _voices(staff).base(measure);

  /// The voice numbers with content in [measure] on [staff].
  List<int> voicesIn(int staff, int measure) =>
      _voices(staff).voicesIn(measure);

  /// [offset] in [measure], moved to the start of the following bar(s) when
  /// it reaches the end of this one.
  ScorePoint normalize(int staff, int measure, ScoreTime offset) {
    var m = measure;
    var o = offset;
    while (m < staves[staff].measures.length) {
      final len = lengthOf(staff, m);
      if (len.isZero || o < len) break;
      o -= len;
      m++;
    }
    return ScorePoint(staff, m, o);
  }

  // ---------------------------------------------------------------------------
  // Structure
  // ---------------------------------------------------------------------------

  Measure _emptyMeasure() => Measure();

  /// Adds one measure at the end of every staff, its voice 1 filled with
  /// rests.
  void appendMeasure() => insertMeasures(measureCount, 1);

  /// Adds one measure at the end of every staff for music carried into it on
  /// [staff]: that staff's new bar is left empty for the carry to fill.
  void _appendForCarry(int staff) {
    for (var s = 0; s < staves.length; s++) {
      final sv = _voices(s);
      final at = sv.measureCount;
      sv.insertMeasure(at, _emptyMeasure());
      if (s != staff) {
        final cap = sv.capacityOf(at);
        if (cap != null) padVoice(sv.voice(at, 1), cap);
      }
      _markBoundary(s, at);
    }
  }

  /// Inserts [count] empty measures (voice 1 filled with rests) before
  /// [index] on every staff. Inserting before the first measure moves its
  /// clef, key and meter to the new first measure.
  void insertMeasures(int index, int count) {
    if (count <= 0) return;
    for (var s = 0; s < staves.length; s++) {
      final sv = _voices(s);
      final at = index.clamp(0, sv.measureCount);
      for (var i = 0; i < count; i++) {
        sv.insertMeasure(at, _emptyMeasure());
      }
      if (at == 0 && sv.measureCount > count) {
        _moveOpening(s, from: count, to: 0);
      }
      for (var i = at; i < at + count; i++) {
        final cap = sv.capacityOf(i);
        if (cap != null) padVoice(sv.voice(i, 1), cap);
      }
      _markBoundary(s, at);
      _markBoundary(s, at + count);
    }
  }

  /// Marks the voices around the barline before [index] on [staff] for tie
  /// repair: a tie that crossed it may now lead nowhere.
  void _markBoundary(int staff, int index) {
    final sv = _voices(staff);
    for (final m in [index - 1, index]) {
      if (m < 0 || m >= sv.measureCount) continue;
      for (final v in sv.voicesIn(m)) {
        _mark(staff, v, m);
      }
    }
  }

  /// Removes [count] measures from [index] on every staff. The first
  /// measure's clef, key and meter move to the measure that becomes first.
  /// At least one measure is always kept: removing them all empties the
  /// first one instead.
  void removeMeasures(int index, int count) {
    if (count <= 0 || staves.isEmpty) return;
    final total = measureCount;
    final start = index.clamp(0, total);
    var n = (count).clamp(0, total - start);
    if (n == 0) return;
    var clearFirst = false;
    if (n == total) {
      n = total - 1;
      clearFirst = true;
    }
    for (var s = 0; s < staves.length; s++) {
      final sv = _voices(s);
      if (n > 0) {
        _keepStateAfterCut(s, start, n);
        sv.removeMeasures(start, n);
        _markBoundary(s, start);
      }
    }
    if (clearFirst) {
      for (var s = 0; s < staves.length; s++) {
        final sv = _voices(s);
        for (final v in sv.voicesIn(0)) {
          final mv = sv.voice(0, v, forWrite: false);
          if (mv.items.isEmpty) continue;
          final full = mv.contentLength;
          final m = sv.voice(0, v);
          m.items
            ..clear()
            ..addAll(v == 1 ? restsFor(ScoreTime.zero, full) : const []);
          m.dirty = true;
        }
        _mark(s, 1, 0);
      }
    }
  }

  /// When measures [start, start + n) are removed, the music after them
  /// must keep the clef, key and meter it was written under: any of them in
  /// force at the end of the cut that differs from what is in force before it
  /// is written at the start of the measure after the cut (unless that
  /// measure has its own).
  void _keepStateAfterCut(int staff, int start, int n) {
    final s = staves[staff];
    final after = start + n;
    if (after >= s.measures.length) return;
    final before = _stateBefore(staff, start);
    final atEnd = _stateBefore(staff, after);
    final target = _voices(staff).base(after);
    bool has(Type t) =>
        target.others.any((o) => o.anchor.isZero && o.element.runtimeType == t);
    final clef = atEnd.clef;
    if (clef != null &&
        !has(Clef) &&
        clef.actualClefType != before.clef?.actualClefType) {
      target.addOther(
        Clef(clefType: clef.actualClefType),
        ScoreTime.zero,
        rank: 0,
      );
    }
    final key = atEnd.key;
    if (key != null &&
        !has(KeySignature) &&
        key.count != (before.key?.count ?? 0)) {
      target.addOther(
        KeySignature(
          key.count,
          previousCount: before.key?.count,
          mode: key.mode,
        ),
        ScoreTime.zero,
        rank: 1,
      );
    }
    final meter = atEnd.meter;
    if (meter != null &&
        !has(TimeSignature) &&
        (before.meter == null ||
            before.meter!.numerator != meter.numerator ||
            before.meter!.denominator != meter.denominator)) {
      target.addOther(
        TimeSignature(
          numerator: meter.numerator,
          denominator: meter.denominator,
        ),
        ScoreTime.zero,
        rank: 2,
      );
    }
  }

  /// The clef, key and meter in force at the start of measure [index] (what
  /// the measures before it set).
  ({Clef? clef, KeySignature? key, TimeSignature? meter}) _stateBefore(
    int staff,
    int index,
  ) {
    Clef? clef;
    KeySignature? key;
    TimeSignature? meter;
    final sv = _voices(staff);
    for (var m = 0; m < index && m < sv.measureCount; m++) {
      for (final o in sv.base(m).others) {
        final e = o.element;
        if (e is Clef) clef = e;
        if (e is KeySignature) key = e;
        if (e is TimeSignature) meter = e;
      }
    }
    return (clef: clef, key: key, meter: meter);
  }

  /// Moves the opening clef, key and meter of measure [from] to [to], unless
  /// [to] has its own.
  void _moveOpening(int staff, {required int from, required int to}) {
    final sv = _voices(staff);
    final source = sv.base(from);
    final target = sv.base(to);
    final moving = [
      for (final o in source.others)
        if (o.anchor.isZero && MeasureVoice.rankOf(o.element) <= 2) o,
    ];
    for (final o in moving) {
      final kind = o.element.runtimeType;
      final has = target.others.any(
        (t) => t.anchor.isZero && t.element.runtimeType == kind,
      );
      source.others.remove(o);
      source.dirty = true;
      if (!has) {
        target.addOther(
          o.element,
          ScoreTime.zero,
          rank: MeasureVoice.rankOf(o.element),
        );
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Locating and replacing elements
  // ---------------------------------------------------------------------------

  _Handle? _locate(ElementRef ref) {
    if (ref.staff >= staves.length) return null;
    if (ref.measure >= staves[ref.staff].measures.length) return null;
    final mv = _voices(ref.staff).voice(ref.measure, ref.voice);
    _Handle? byOffset;
    for (final top in mv.items) {
      final leaves = switch (top) {
        VoiceLeaf l => [l],
        VoiceTupletGroup g => g.children,
      };
      final group = top is VoiceTupletGroup ? top : null;
      for (final leaf in leaves) {
        if (identical(leaf.element, ref.element)) {
          return _Handle(mv, top, leaf, group, null);
        }
        final gi = leaf.graces.indexWhere((g) => identical(g, ref.element));
        if (gi >= 0) return _Handle(mv, top, leaf, group, gi);
        final h = _Handle(mv, top, leaf, group, null);
        if (byOffset == null && !ref.isGrace && h.onset == ref.offset) {
          byOffset = h;
        }
      }
    }
    return byOffset;
  }

  /// The element [ref] points at now, with its exact real length, or null.
  ({MusicalElement element, ScoreTime length})? lookup(ElementRef ref) {
    final h = _locate(ref);
    if (h == null) return null;
    return (
      element: h.element,
      length: h.grace != null ? ScoreTime.zero : h.length,
    );
  }

  /// Replaces the element [ref] points at with [replacement], which must
  /// last as long (use [write] to change a length). Returns the reference to
  /// the replacement, or null when [ref] no longer resolves.
  ElementRef? replace(ElementRef ref, MusicalElement replacement) {
    final h = _locate(ref);
    if (h == null) return null;
    if (h.grace != null) {
      h.leaf.graces[h.grace!] = replacement as Note;
    } else {
      h.leaf.element = replacement;
    }
    h.mv.dirty = true;
    _mark(ref.staff, ref.voice, ref.measure);
    return ElementRef(
      staff: ref.staff,
      measure: ref.measure,
      voice: ref.voice,
      offset: h.onset,
      element: replacement,
      note: ref.note == null || replacement is! Chord
          ? null
          : _sameNote(replacement, ref.note!),
    );
  }

  static Note? _sameNote(Chord chord, Note old) {
    for (final n in chord.notes) {
      if (n.pitch == old.pitch) return n;
    }
    return chord.notes.isEmpty ? null : chord.notes.first;
  }

  /// Removes the grace note [ref] points at.
  bool removeGrace(ElementRef ref) {
    final h = _locate(ref);
    if (h == null || h.grace == null) return false;
    h.leaf.graces.removeAt(h.grace!);
    h.mv.dirty = true;
    return true;
  }

  /// Adds [grace] as the last grace note before the element [ref] points at.
  bool addGrace(ElementRef ref, Note grace) {
    final h = _locate(ref);
    if (h == null) return false;
    h.leaf.graces = [...h.leaf.graces, grace];
    h.mv.dirty = true;
    return true;
  }

  /// Adds the untimed [element] (a dynamic, a hairpin, text, …) to [staff]
  /// right before whatever starts at [offset] in [measure].
  void addUntimed(
    int staff,
    int measure,
    ScoreTime offset,
    MusicalElement element, {
    int voice = 1,
  }) {
    final mv = voice == 1
        ? _voices(staff).base(measure)
        : _voices(staff).voice(measure, voice);
    mv.addOther(element, offset, rank: MeasureVoice.rankOf(element));
    _mark(staff, voice, measure);
  }

  /// Removes the untimed [element] from [measure] of [staff]. Returns whether
  /// it was found.
  bool removeUntimed(int staff, int measure, MusicalElement element) {
    final sv = _voices(staff);
    for (final v in [...sv.voicesIn(measure)]) {
      final mv = v == 1
          ? sv.base(measure)
          : sv.voice(measure, v, forWrite: false);
      final i = mv.others.indexWhere((o) => identical(o.element, element));
      if (i >= 0) {
        mv.others.removeAt(i);
        mv.dirty = true;
        return true;
      }
    }
    return false;
  }

  // ---------------------------------------------------------------------------
  // Writing
  // ---------------------------------------------------------------------------

  /// Writes [proto] (a note, chord or rest) lasting [length] at [at] in
  /// [voice], over whatever is there, and returns where it ends.
  ///
  /// This is overwrite mode, the default of every notation editor: the
  /// music after the new element does not move; what it covers is replaced,
  /// and the rest of an element it cuts short becomes rests.
  ///
  /// A length that does not fit before the barline continues in the next
  /// bar: a note is tied across the barline (and split into tied values
  /// where one value cannot express a length), a rest simply continues.
  /// Measures are added at the end as needed.
  ///
  /// Inside a tuplet, [length] is written time (an eighth in a triplet is
  /// an eighth), the element cannot leave the tuplet, and it is cut to the
  /// room left in it.
  ScorePoint write(
    ScorePoint at,
    int voice,
    MusicalElement proto,
    ScoreTime length,
  ) {
    final s = at.staff;
    var m = at.measure;
    var off = at.offset;
    while (m >= staves[s].measures.length) {
      appendMeasure();
    }
    // Inside a tuplet?
    final first = voiceForWrite(s, m, voice);
    final covering = first.itemAt(off);
    // At the very start of a tuplet, a value as long as the whole tuplet
    // replaces it; anything shorter goes inside.
    if (covering is VoiceTupletGroup &&
        !(off == covering.onset && length >= covering.length)) {
      return _writeInTuplet(s, m, voice, first, covering, off, proto, length);
    }

    if (!off.isDyadic || !length.isDyadic) {
      throw EditException(
        'cannot write at $off for $length: that point is inside a tuplet of '
        'another voice',
      );
    }
    final pieces = <({int measure, ScoreTime offset, MusicDuration d})>[];
    var remaining = length;
    final sounding = proto is Note || proto is Chord;
    while (remaining.isPositive) {
      while (m >= staves[s].measures.length) {
        appendMeasure();
      }
      final cap = capacity(s, m);
      final room = cap == null ? remaining : cap - off;
      if (!room.isPositive) {
        m++;
        off = ScoreTime.zero;
        continue;
      }
      final inBar = remaining.min(room);
      for (final d in DurationMath.decompose(
        inBar,
        onset: off,
        allowDots: sounding,
      )) {
        pieces.add((measure: m, offset: off, d: d));
        off += DurationMath.of(d);
      }
      remaining -= inBar;
      if (remaining.isPositive) {
        m++;
        off = ScoreTime.zero;
      }
    }
    if (pieces.isEmpty) return at;
    final chain = chainOf(proto, ScoreTime.zero, [for (final p in pieces) p.d]);
    for (var i = 0; i < chain.length; i++) {
      chain[i].onset = pieces[i].offset;
    }
    // Write each bar's share.
    var i = 0;
    while (i < chain.length) {
      final bar = pieces[i].measure;
      final share = <VoiceItem>[];
      while (i < chain.length && pieces[i].measure == bar) {
        share.add(chain[i]);
        i++;
      }
      final mv = voiceForWrite(s, bar, voice);
      // A tuplet straddling the start of this share would be cut; widen the
      // write to its start with rests so the tuplet goes whole.
      overwriteItems(mv.items, share.first.onset, share);
      mv.dirty = true;
    }
    final last = pieces.last;
    return normalize(s, last.measure, last.offset + DurationMath.of(last.d));
  }

  /// Inserts [proto] lasting [length] at [at] in [voice], moving the rest of
  /// the voice later, and returns where it ends.
  ///
  /// This is insert mode (#46): an element the cursor falls inside is cut
  /// there (without a tie: something else now sounds between the halves);
  /// the bar then holds more than its meter, and the overflow is carried into
  /// the next bar, and so on, tied across each barline where a note is cut,
  /// until a bar absorbs it or the score ends (measures are added). Only this
  /// voice moves: the other voices keep their barlines.
  ///
  /// A cursor strictly inside a tuplet cannot insert: a tuplet's length is
  /// fixed. That throws [EditException].
  ScorePoint insert(
    ScorePoint at,
    int voice,
    MusicalElement proto,
    ScoreTime length,
  ) {
    final s = at.staff;
    final m = at.measure;
    final off = at.offset;
    while (m >= staves[s].measures.length) {
      appendMeasure();
    }
    final mv = voiceForWrite(s, m, voice);
    final covering = mv.itemAt(off);
    if (covering is VoiceTupletGroup && covering.onset != off) {
      throw const EditException('cannot insert inside a tuplet');
    }
    if (!off.isDyadic || !length.isDyadic) {
      throw EditException('cannot insert at $off for $length');
    }
    final tail = splitItemsAt(mv.items, off, tie: false).tail;
    final sounding = proto is Note || proto is Chord;
    final pieces = DurationMath.decompose(
      length,
      onset: off,
      allowDots: sounding,
    );
    final chain = chainOf(proto, off, pieces);
    for (final item in tail) {
      item.onset += off + length;
    }
    for (final o in mv.others) {
      final opening = o.anchor.isZero && MeasureVoice.rankOf(o.element) <= 2;
      if (o.anchor >= off && !opening && o.element is! Barline) {
        o.anchor += length;
      }
    }
    mv.items
      ..addAll(chain)
      ..addAll(tail);
    mv.dirty = true;
    final stats = CarryStats();
    carryOverflow(
      _voices(s),
      from: m,
      appendMeasure: () => _appendForCarry(s),
      stats: stats,
      onlyVoice: voice,
      fillAppended: true,
      settle: true,
    );
    for (final t in stats.touched) {
      _mark(s, voice, t);
      final cap = capacity(s, t);
      if (cap != null && voiceForRead(s, t, voice).contentLength > cap) {
        throw const EditException(
          'the music cannot be pushed on: a tuplet would not fit its bar',
        );
      }
    }
    return normalize(s, m, off + length);
  }

  ScorePoint _writeInTuplet(
    int s,
    int m,
    int voice,
    MeasureVoice mv,
    VoiceTupletGroup group,
    ScoreTime off,
    MusicalElement proto,
    ScoreTime writtenLength,
  ) {
    final local = (off - group.onset).dividedBy(group.ratio);
    final room = group.writtenLength - local;
    final len = writtenLength.min(room);
    final sounding = proto is Note || proto is Chord;
    final durations = DurationMath.decompose(
      len,
      onset: local,
      allowDots: sounding,
    );
    if (durations.isEmpty) return ScorePoint(s, m, off);
    final chain = chainOf(proto, local, durations);
    final children = <VoiceItem>[...group.children];
    overwriteItems(children, local, chain);
    group.children = children.cast<VoiceLeaf>().toList();
    mv.dirty = true;
    var used = ScoreTime.zero;
    for (final d in durations) {
      used += DurationMath.of(d);
    }
    return normalize(s, m, off + used.times(group.ratio));
  }

  /// Replaces everything in [voice] of [staff] from [start] to [end] with
  /// rests. Tuplets cut by either end are widened to whole. In voices other
  /// than 1, a bar left with nothing but rests is emptied.
  void clearRange(int staff, int voice, ScorePoint start, ScorePoint end) {
    for (var m = start.measure; m <= end.measure; m++) {
      if (m >= staves[staff].measures.length) break;
      final from = m == start.measure ? start.offset : ScoreTime.zero;
      final probe = voiceForRead(staff, m, voice);
      if (voice != 1 && probe.items.isEmpty) continue;
      final len = lengthOf(staff, m);
      var to = m == end.measure ? end.offset : len;
      if (to > len) to = len;
      if (to <= from) continue;
      final mv = voiceForWrite(staff, m, voice);
      var a = from;
      var b = to;
      // A tuplet cut by either end is cleared whole. A boundary that is not on
      // the plain-value grid (it falls inside another voice's tuplet) is
      // widened to the edges of the event it cuts.
      for (final item in mv.items) {
        final widen = item is VoiceTupletGroup;
        if (item.onset < a && a < item.end && (widen || !a.isDyadic)) {
          a = item.onset;
        }
        if (item.onset < b && b < item.end && (widen || !b.isDyadic)) {
          b = item.end;
        }
      }
      overwriteItems(mv.items, a, restsFor(a, b - a));
      if (voice != 1 && mv.isRestsOnly) mv.items.clear();
      mv.dirty = true;
    }
  }

  // ---------------------------------------------------------------------------
  // Finishing
  // ---------------------------------------------------------------------------

  void _finish() {
    _repairTies();
    for (final sv in _staffVoices.values) {
      sv.commit();
    }
    final affected = <MeasureLocation>{};
    final index = Map<Measure, MeasureLocation>.identity();
    for (var s = 0; s < staves.length; s++) {
      final list = staves[s].measures;
      for (var m = 0; m < list.length; m++) {
        index[list[m]] = MeasureLocation(s, m);
      }
    }
    for (final m in _step.before.keys) {
      final loc = index[m];
      if (loc != null) affected.add(loc);
      _step.after[m] = _MeasureState(m);
    }
    for (final s in _step.staffBefore.keys) {
      _step.staffAfter[s] = List.of(s.measures);
    }
    // A measure whose state did not actually change is not reported.
    _step.before.removeWhere((m, before) {
      final after = _step.after[m]!;
      final same = _sameState(before, after);
      if (same) {
        _step.after.remove(m);
        final loc = index[m];
        if (loc != null) affected.remove(loc);
      }
      return same;
    });
    _step.staffBefore.removeWhere((s, before) {
      final after = _step.staffAfter[s]!;
      final same =
          before.length == after.length &&
          [
            for (var i = 0; i < before.length; i++)
              identical(before[i], after[i]),
          ].every((b) => b);
      if (same) _step.staffAfter.remove(s);
      return same;
    });
    if (_step.staffBefore.isEmpty) _step.structural = false;
    _step.affected = Set.unmodifiable(affected);
  }

  static bool _sameList(List<MusicalElement> a, List<MusicalElement> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  static bool _sameState(_MeasureState a, _MeasureState b) {
    if (!_sameList(a.elements, b.elements)) return false;
    for (final entry in a.voices.entries) {
      final other = b.voices[entry.key];
      if (other == null || !_sameList(entry.value, other)) return false;
    }
    return a.number == b.number &&
        a.isImplicit == b.isImplicit &&
        a.isIrregular == b.isIrregular &&
        a.autoBeaming == b.autoBeaming &&
        a.beamingMode == b.beamingMode &&
        identical(a.inheritedTimeSignature, b.inheritedTimeSignature);
  }

  void _abort() {
    for (final sv in _staffVoices.values) {
      sv.discard();
    }
  }

  /// Makes every tie in the written voices join two notes of the same pitch:
  /// a tie whose next note no longer matches is removed, and a note tied
  /// into from a matching note is marked as the tie's end.
  void _repairTies() {
    _written.forEach((s, byVoice) {
      final staff = staves[s];
      byVoice.forEach((v, measures) {
        if (measures.isEmpty) return;
        final lo = (measures.reduce((a, b) => a < b ? a : b) - 1).clamp(
          0,
          staff.measures.length,
        );
        final hi = (measures.reduce((a, b) => a > b ? a : b) + 1).clamp(
          0,
          staff.measures.length - 1,
        );
        final seq = <({MeasureVoice mv, VoiceLeaf leaf})>[];
        for (var m = lo; m <= hi && m < staff.measures.length; m++) {
          final mv = _voices(s).voice(m, v, forWrite: false);
          if (mv.items.isEmpty) {
            // A bar where the voice is silent breaks any tie across it.
            seq.add((
              mv: mv,
              leaf: VoiceLeaf(
                Rest(duration: const MusicDuration(DurationType.whole)),
                ScoreTime.zero,
              ),
            ));
            continue;
          }
          for (final top in mv.items) {
            switch (top) {
              case VoiceLeaf l:
                seq.add((mv: mv, leaf: l));
              case VoiceTupletGroup g:
                for (final c in g.children) {
                  seq.add((mv: mv, leaf: c));
                }
            }
          }
        }
        final atStart = lo == 0;
        final atEnd = hi >= staff.measures.length - 1;
        for (var i = 0; i < seq.length; i++) {
          final cur = seq[i];
          final prev = i > 0 ? seq[i - 1] : null;
          final next = i + 1 < seq.length ? seq[i + 1] : null;
          final prevNotes = prev?.leaf.notes ?? const <Note>[];
          final nextNotes = next?.leaf.notes ?? const <Note>[];
          final checkIn = prev != null || atStart;
          final checkOut = next != null || atEnd;
          var changed = false;
          final updated = mapNotes(cur.leaf.element, (n) {
            var into = tiedIn(n.tie);
            var outOf = tiedOut(n.tie);
            final midi = PitchMath.midiOf(n.pitch);
            if (outOf &&
                checkOut &&
                !nextNotes.any((x) => PitchMath.midiOf(x.pitch) == midi)) {
              outOf = false;
            }
            if (checkIn) {
              final source = prevNotes.any(
                (x) => PitchMath.midiOf(x.pitch) == midi && tiedOut(x.tie),
              );
              if (into && !source) into = false;
              if (!into && source) into = true;
            }
            final tie = tieFor(into: into, outOf: outOf);
            if (tie == n.tie) return n;
            changed = true;
            return copyNote(n, tie: tie);
          });
          if (changed) {
            cur.leaf.element = updated;
            cur.mv.dirty = true;
          }
        }
      });
    });
  }
}
