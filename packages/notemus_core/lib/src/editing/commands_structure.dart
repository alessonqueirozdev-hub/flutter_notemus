part of 'edit_session.dart';

/// Clef and key changes, and inserting and deleting measures.
extension StructureCommands on EditSession {
  /// Where a structural command applies: the selection's start, or the
  /// cursor.
  ScorePoint _structureAnchor() {
    final sel = _selection;
    return switch (sel) {
      ElementSelection(:final primary) => primary.point,
      RangeSelection(:final start, :final firstStaff) => start.onStaff(
        firstStaff,
      ),
      EmptySelection() => _input.cursor,
    };
  }

  /// Changes the clef at [at] (by default the start of the selection, or the
  /// cursor) on its staff. At the start of a bar it replaces the bar's clef;
  /// elsewhere it is a clef change before the note at that point. The notes
  /// keep their pitches: they move on the staff.
  void setClef(Clef clef, {ScorePoint? at}) {
    final p = at ?? _structureAnchor();
    if (p.staff >= staves.length ||
        p.measure >= staves[p.staff].measures.length) {
      return;
    }
    _transact('Clef ${clef.actualClefType.name}', (ctx) {
      final base = ctx.baseOf(p.staff, p.measure);
      final before = base.others.length;
      base.others.removeWhere((o) => o.anchor == p.offset && o.element is Clef);
      if (base.others.length != before) base.dirty = true;
      ctx.addUntimed(p.staff, p.measure, p.offset, clef);
    });
  }

  /// Changes the key to [count] sharps (positive) or flats (negative) from
  /// measure [measure] (by default the selection's) on every staff. Written
  /// pitches do not change: what was F natural stays F natural, now with a
  /// natural sign if the new key has F sharp.
  void setKeySignature(int count, {int? measure, KeyMode? mode}) {
    if (count < -7 || count > 7) {
      throw ArgumentError.value(count, 'count', 'must be -7 to 7');
    }
    final m = measure ?? _structureAnchor().measure;
    _transact('Key ${count >= 0 ? '$count♯' : '${-count}♭'}', (ctx) {
      for (var s = 0; s < staves.length; s++) {
        if (m >= staves[s].measures.length) continue;
        final previous = m > 0 ? keyAt(s, m - 1) : null;
        final base = ctx.baseOf(s, m);
        base.others.removeWhere(
          (o) => o.anchor.isZero && o.element is KeySignature,
        );
        base.dirty = true;
        ctx.addUntimed(
          s,
          m,
          ScoreTime.zero,
          KeySignature(count, previousCount: previous, mode: mode),
        );
      }
    });
  }

  /// Inserts [count] empty measures before measure [before] (by default the
  /// selection's first) on every staff.
  void insertMeasures(int count, {int? before}) {
    if (count <= 0) return;
    final at = before ?? _structureAnchor().measure;
    _transact(count == 1 ? 'Insert measure' : 'Insert $count measures', (ctx) {
      ctx.insertMeasures(at, count);
      _shiftStateAfterInsert(at, count);
    });
  }

  /// Adds [count] empty measures at the end of every staff.
  void appendMeasures(int count) {
    if (count <= 0) return;
    _transact(count == 1 ? 'Add measure' : 'Add $count measures', (ctx) {
      ctx.insertMeasures(ctx.measureCount, count);
    });
  }

  /// Deletes measures [first] to [last] (inclusive) from every staff, or the
  /// selected measures when none are given. At least one measure stays.
  void deleteMeasures({int? first, int? last}) {
    final sel = _selection;
    final a =
        first ??
        (sel is RangeSelection ? sel.firstMeasure : _structureAnchor().measure);
    final b = last ?? (sel is RangeSelection ? sel.lastMeasure : a);
    if (b < a) return;
    _transact(a == b ? 'Delete measure' : 'Delete measures', (ctx) {
      ctx.removeMeasures(a, b - a + 1);
      _selection = const EmptySelection();
      final c = _input.cursor;
      if (c.measure >= a) {
        final count = staves[c.staff].measures.length;
        _input = _input.copyWith(
          cursor: ScorePoint(
            c.staff,
            (c.measure > b ? c.measure - (b - a + 1) : a).clamp(0, count),
          ),
          clearLastEntry: true,
        );
      }
    });
  }

  void _shiftStateAfterInsert(int at, int count) {
    ScorePoint shift(ScorePoint p) =>
        p.measure >= at ? ScorePoint(p.staff, p.measure + count, p.offset) : p;
    _input = _input.copyWith(
      cursor: shift(_input.cursor),
      clearLastEntry: true,
    );
    _selection = const EmptySelection();
  }
}
