part of 'edit_session.dart';

/// One timed event on the clipboard.
class ClipEvent {
  /// Where it starts, from the start of the copied range.
  final ScoreTime at;

  /// A note, chord, rest or tuplet (copies, with no `xmlId`).
  final MusicalElement element;

  /// How long it lasts (real time).
  final ScoreTime length;

  /// Grace notes before it.
  final List<Note> graces;

  const ClipEvent(this.at, this.element, this.length, {this.graces = const []});
}

/// An untimed element (dynamic, hairpin, text) on the clipboard.
class ClipMark {
  final ScoreTime at;
  final MusicalElement element;
  const ClipMark(this.at, this.element);
}

/// A copied block of music: one or more staves × voices over a length of
/// time, ready to paste anywhere with [ClipboardCommands.paste].
class ScoreClipboard {
  /// How many staves were copied.
  final int staffCount;

  /// The length copied.
  final ScoreTime length;

  /// The events, by staff (0 = the first copied staff) and voice.
  final Map<int, Map<int, List<ClipEvent>>> events;

  /// The dynamics, hairpins and texts, by staff.
  final Map<int, List<ClipMark>> marks;

  const ScoreClipboard({
    required this.staffCount,
    required this.length,
    required this.events,
    required this.marks,
  });

  /// Whether nothing was copied.
  bool get isEmpty => events.values.every(
    (byVoice) => byVoice.values.every((list) => list.isEmpty),
  );
}

MusicalElement _detached(MusicalElement e) => switch (e) {
  Note n => copyNote(n, keepId: false),
  Chord c => copyChord(
    c,
    notes: [for (final n in c.notes) copyNote(n, keepId: false)],
    keepId: false,
  ),
  Rest r => copyRest(r, keepId: false),
  Tuplet t => Tuplet(
    actualNotes: t.actualNotes,
    normalNotes: t.normalNotes,
    elements: [for (final c in t.elements) _detached(c)],
    bracketConfig: t.bracketConfig,
    numberConfig: t.numberConfig,
    ratio: t.ratio,
    timeSignature: t.timeSignature,
  ),
  Space s => Space(duration: s.duration),
  _ => e,
};

/// Copy, cut and paste.
extension ClipboardCommands on EditSession {
  RangeSelection? _rangeForCopy() {
    final sel = _selection;
    if (sel is RangeSelection) return sel;
    if (sel is ElementSelection) {
      final refs = sel.elements.where((r) => !r.isGrace).toList()
        ..sort((a, b) => a.point.compareTo(b.point));
      if (refs.isEmpty) return null;
      final first = refs.first;
      final last = refs.last;
      final end = _normalize(last.point, last.offset + _realLength(last));
      return RangeSelection(
        firstStaff: first.staff,
        lastStaff: first.staff,
        start: first.point,
        end: end,
      );
    }
    return null;
  }

  /// Copies the selection. An element selection copies the span from its
  /// first to its last element on the first one's staff.
  ScoreClipboard? copy() {
    final range = _rangeForCopy();
    if (range == null || range.isEmpty) return null;
    final events = <int, Map<int, List<ClipEvent>>>{};
    final marks = <int, List<ClipMark>>{};
    var total = ScoreTime.zero;
    for (
      var s = range.firstStaff;
      s <= range.lastStaff && s < staves.length;
      s++
    ) {
      final byVoice = <int, List<ClipEvent>>{};
      final staffMarks = <ClipMark>[];
      var barStart = ScoreTime.zero; // clip time of the current bar's start
      for (var m = range.start.measure; m <= range.lastMeasure; m++) {
        if (m >= staves[s].measures.length) break;
        final len = measureLength(s, m);
        final from = m == range.start.measure
            ? range.start.offset
            : ScoreTime.zero;
        final to = m == range.end.measure ? range.end.offset : len;
        final base = m == range.start.measure ? -range.start.offset : barStart;
        for (final v in _reader(s).voicesIn(m)) {
          final mv = _reader(s).voice(m, v, forWrite: false);
          final list = byVoice[v] ??= <ClipEvent>[];
          for (final item in mv.items) {
            if (item.onset < from || item.onset >= to) continue;
            final at = base + item.onset;
            switch (item) {
              case VoiceLeaf l:
                final length = l.end.min(to) - l.onset;
                list.add(
                  ClipEvent(
                    at,
                    _detached(l.element),
                    length,
                    graces: [
                      for (final g in l.graces) copyNote(g, keepId: false),
                    ],
                  ),
                );
              case VoiceTupletGroup g:
                if (g.end > to) continue;
                list.add(ClipEvent(at, _detached(g.build()), g.length));
            }
          }
        }
        for (final o in _reader(s).base(m).others) {
          final structural =
              MeasureVoice.rankOf(o.element) <= 2 || o.element is Barline;
          if (structural) continue;
          if (o.anchor < from || o.anchor >= to) continue;
          staffMarks.add(ClipMark(base + o.anchor, o.element));
        }
        if (m == range.start.measure) {
          barStart = len - range.start.offset;
        } else {
          barStart += len;
        }
        final end = base + to;
        if (end > total) total = end;
      }
      byVoice.removeWhere((_, list) => list.isEmpty);
      events[s - range.firstStaff] = byVoice;
      marks[s - range.firstStaff] = staffMarks;
    }
    return ScoreClipboard(
      staffCount: range.lastStaff - range.firstStaff + 1,
      length: total,
      events: events,
      marks: marks,
    );
  }

  /// Copies the selection, then replaces it with rests.
  ScoreClipboard? cut() {
    final clip = copy();
    if (clip == null) return null;
    final range = _rangeForCopy()!;
    _transact('Cut', (_) {
      _selection = range;
      deleteSelection();
    });
    return clip;
  }

  /// Pastes [clip] at the selection's start (or the cursor), overwriting
  /// what is there for the clip's length on as many staves as it holds.
  /// Measures are added if the clip runs past the end.
  void paste(ScoreClipboard clip, {ScorePoint? at}) {
    if (clip.isEmpty) return;
    final p = at ?? _structureAnchor();
    _transact('Paste', (ctx) {
      ScorePoint advance(int staff, ScoreTime delta) {
        var m = p.measure;
        var o = p.offset + delta;
        while (true) {
          if (m >= staves[staff].measures.length) {
            // Exactly at the end of the score needs no new bar.
            if (o.isZero) return ScorePoint(staff, m, o);
            ctx.appendMeasure();
            continue;
          }
          final len = ctx.lengthOf(staff, m);
          if (len.isZero || o < len) return ScorePoint(staff, m, o);
          o -= len;
          m++;
        }
      }

      var lastStaff = p.staff;
      for (var k = 0; k < clip.staffCount; k++) {
        final s = p.staff + k;
        if (s >= staves.length) break;
        lastStaff = s;
        final end = advance(s, clip.length);
        final byVoice = clip.events[k] ?? const <int, List<ClipEvent>>{};
        for (final v in byVoice.keys) {
          ctx.clearRange(s, v, p.onStaff(s), end);
        }
        byVoice.forEach((v, list) {
          for (final e in list) {
            final pos = advance(s, e.at);
            final element = e.element;
            if (element is Tuplet) {
              _pasteTuplet(ctx, pos, v, element);
              continue;
            }
            ctx.write(pos, v, _detached(element), e.length);
            if (e.graces.isNotEmpty) {
              final ref = elementAt(pos, voice: v);
              if (ref != null) {
                for (final g in e.graces) {
                  ctx.addGrace(ref, copyNote(g, keepId: false));
                }
              }
            }
          }
        });
        for (final mark in clip.marks[k] ?? const <ClipMark>[]) {
          final pos = advance(s, mark.at);
          ctx.addUntimed(s, pos.measure, pos.offset, mark.element);
        }
      }
      final end = advance(p.staff, clip.length);
      _selection = RangeSelection(
        firstStaff: p.staff,
        lastStaff: lastStaff,
        start: p,
        end: end,
      );
    });
  }

  void _pasteTuplet(EditContext ctx, ScorePoint pos, int voice, Tuplet t) {
    final mv = ctx.voiceForWrite(pos.staff, pos.measure, voice);
    final item = MeasureVoice.decodeItem(_detached(t), pos.offset);
    final cap = ctx.capacity(pos.staff, pos.measure);
    if (cap != null && item.end > cap) {
      // A tuplet cannot cross the barline: leave the rests the clear wrote.
      return;
    }
    if (mv.itemAt(pos.offset) is VoiceTupletGroup) return;
    overwriteItems(mv.items, pos.offset, [item]);
    mv.dirty = true;
  }
}
