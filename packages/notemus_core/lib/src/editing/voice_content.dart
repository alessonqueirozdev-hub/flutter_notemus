// The editable content of one voice in one measure.
//
// A measure keeps everything in one ordered list: the timed events of every
// voice, and the untimed elements (clef, key, meter, dynamics, barlines, text)
// between them. An edit needs the opposite view: the timed events of ONE voice
// with their exact onsets. This file converts between the two.
//
// Decoding splits the list into the voice's events (with onsets) and every
// other element, each remembering the onset in that voice where it stood.
// Encoding merges them back: an untimed element goes right before the first
// event of the voice that starts at or after its anchor. Elements the edit did
// not touch keep their identity, which is what selection, hit-testing and
// layout key on.

import '../../core/chord.dart';
import '../../core/clef.dart';
import '../../core/key_signature.dart';
import '../../core/time_signature.dart';
import '../../core/duration.dart';
import '../../core/measure.dart';
import '../../core/musical_element.dart';
import '../../core/note.dart';
import '../../core/rest.dart';
import '../../core/space.dart';
import '../../core/tuplet.dart';
import '../../core/voice.dart';
import 'durations.dart';
import 'element_copy.dart';
import 'score_time.dart';

/// One timed event of a voice: a leaf (note, rest, chord, …) or a tuplet.
sealed class VoiceItem {
  /// Where the item starts in its container: the measure for top-level items,
  /// the tuplet (in written time) for a tuplet's children.
  ScoreTime onset;

  /// Grace notes written before the item, in order.
  List<Note> graces;

  VoiceItem(this.onset, {List<Note>? graces}) : graces = graces ?? <Note>[];

  /// How long the item lasts in its container's time.
  ScoreTime get length;

  /// Where the item ends in its container's time.
  ScoreTime get end => onset + length;
}

/// A note, rest, chord or space, or a timed element the editor does not
/// look into (a nested tuplet).
class VoiceLeaf extends VoiceItem {
  /// The element itself.
  MusicalElement element;

  VoiceLeaf(this.element, ScoreTime onset, {super.graces}) : super(onset);

  @override
  ScoreTime get length => DurationMath.ofElement(element);

  /// Whether the element is a note or a chord.
  bool get isSounding => element is Note || element is Chord;

  /// Whether the element is a rest.
  bool get isRest => element is Rest;

  /// The notes of the element: itself for a note, its notes for a chord.
  List<Note> get notes => switch (element) {
    Note n => [n],
    Chord c => c.notes,
    _ => const <Note>[],
  };
}

/// A tuplet whose children the editor can edit one by one.
class VoiceTupletGroup extends VoiceItem {
  /// The tuplet the group came from, or a new one; its ratio and display
  /// settings are kept when the group is written back.
  Tuplet template;

  /// The children, with onsets in written time from the start of the tuplet.
  List<VoiceLeaf> children;

  VoiceTupletGroup(this.template, super.onset, this.children, {super.graces});

  /// Real time per written time: 2/3 for a triplet.
  ScoreTime get ratio => template.actualNotes <= 0
      ? ScoreTime.whole
      : ScoreTime(template.normalNotes, template.actualNotes);

  /// The children's total written length.
  ScoreTime get writtenLength {
    var total = ScoreTime.zero;
    for (final c in children) {
      total += c.length;
    }
    return total;
  }

  @override
  ScoreTime get length => writtenLength.times(ratio);

  /// The tuplet element for the current children.
  Tuplet build() => rebuildTuplet(template, [
    for (final c in children) ...[...c.graces, c.element],
  ]);
}

/// An untimed element and the onset in the voice where it stands.
class AnchoredElement {
  final MusicalElement element;
  ScoreTime anchor;
  AnchoredElement(this.element, this.anchor);
}

/// The content of voice [voice] of [measure], decoded from [backing].
class MeasureVoice {
  /// The measure the content belongs to.
  final Measure measure;

  /// The list the content lives in: `measure.elements`, or the element list
  /// of one of a [MultiVoiceMeasure]'s voices.
  final List<MusicalElement> backing;

  /// The voice number.
  final int voice;

  /// Whether [backing] holds this voice only (a [Voice]'s list), so every
  /// timed element in it belongs to the voice whatever it says.
  final bool ownList;

  /// The timed items, in onset order.
  List<VoiceItem> items;

  /// Everything else in [backing], in order, with its anchor.
  final List<AnchoredElement> others;

  /// Whether [items] or [others] changed since decoding.
  bool dirty = false;

  MeasureVoice._(
    this.measure,
    this.backing,
    this.voice,
    this.ownList,
    this.items,
    this.others,
  );

  /// Decodes voice [voice] from [backing].
  factory MeasureVoice.decode(
    Measure measure,
    List<MusicalElement> backing,
    int voice, {
    required bool ownList,
  }) {
    final items = <VoiceItem>[];
    final others = <AnchoredElement>[];
    var time = ScoreTime.zero;
    var graces = <Note>[];
    for (final e in backing) {
      if (!_belongs(e, voice, ownList)) {
        others.add(AnchoredElement(e, time));
        continue;
      }
      if (e is Note && e.isGraceNote) {
        graces.add(e);
        continue;
      }
      final item = decodeItem(e, time);
      item.graces = graces;
      graces = <Note>[];
      items.add(item);
      time += item.length;
    }
    // Grace notes with nothing after them stay where they were.
    for (final g in graces) {
      others.add(AnchoredElement(g, time));
    }
    return MeasureVoice._(measure, backing, voice, ownList, items, others);
  }

  /// Whether [e] is a timed element (or grace note) of [voice].
  static bool _belongs(MusicalElement e, int voice, bool ownList) {
    if (!isTimedElement(e)) return false;
    if (ownList) return true;
    return Measure.voiceNumberOf(e) == voice;
  }

  /// Whether [e] is a note, rest, chord, space or tuplet: something that
  /// takes time in a voice (grace notes included, though they take none).
  static bool isTimedElement(MusicalElement e) =>
      e is Note || e is Rest || e is Chord || e is Space || e is Tuplet;

  /// Decodes one timed element starting at [onset].
  static VoiceItem decodeItem(MusicalElement e, ScoreTime onset) {
    if (e is Tuplet && _flatTuplet(e)) {
      final children = <VoiceLeaf>[];
      var t = ScoreTime.zero;
      var graces = <Note>[];
      for (final c in e.elements) {
        if (c is Note && c.isGraceNote) {
          graces.add(c);
          continue;
        }
        final leaf = VoiceLeaf(c, t, graces: graces);
        graces = <Note>[];
        children.add(leaf);
        t += leaf.length;
      }
      if (graces.isNotEmpty || children.isEmpty) {
        // Trailing grace notes have nowhere to go; keep the tuplet whole.
        return VoiceLeaf(e, onset);
      }
      return VoiceTupletGroup(e, onset, children);
    }
    return VoiceLeaf(e, onset);
  }

  static bool _flatTuplet(Tuplet t) =>
      t.actualNotes > 0 &&
      t.normalNotes > 0 &&
      t.elements.every(
        (c) => c is Note || c is Rest || c is Chord || c is Space,
      );

  /// The total length of the items.
  ScoreTime get contentLength =>
      items.isEmpty ? ScoreTime.zero : items.last.end;

  /// Whether every item is a rest (or there are none).
  bool get isRestsOnly =>
      items.every((i) => i is VoiceLeaf && (i.isRest || i.element is Space));

  /// The elements [backing] should hold for the current content.
  List<MusicalElement> encoded() {
    final out = <MusicalElement>[];
    var o = 0;
    for (final item in items) {
      while (o < others.length && others[o].anchor <= item.onset) {
        out.add(others[o++].element);
      }
      out.addAll(item.graces);
      out.add(switch (item) {
        VoiceLeaf l => l.element,
        VoiceTupletGroup g => g.build(),
      });
    }
    while (o < others.length) {
      out.add(others[o++].element);
    }
    return out;
  }

  /// Writes the content back into [backing].
  void encode() {
    final list = encoded();
    backing
      ..clear()
      ..addAll(list);
    dirty = false;
  }

  /// Adds an untimed [element] at [anchor], after the elements already
  /// anchored there whose [rank] is not higher.
  ///
  /// The rank keeps a measure's opening block in engraving order: clef (0),
  /// key (1), meter (2), then everything else (3).
  void addOther(MusicalElement element, ScoreTime anchor, {int rank = 3}) {
    var index = others.length;
    for (var i = 0; i < others.length; i++) {
      final a = others[i];
      if (a.anchor > anchor ||
          (a.anchor == anchor && rankOf(a.element) > rank)) {
        index = i;
        break;
      }
    }
    others.insert(index, AnchoredElement(element, anchor));
    dirty = true;
  }

  /// The engraving rank of an untimed element at the start of a bar.
  static int rankOf(MusicalElement e) => switch (e) {
    Clef() => 0,
    KeySignature() => 1,
    TimeSignature() => 2,
    _ => 3,
  };

  /// The top-level item covering [at] (onset <= at < end), or null.
  VoiceItem? itemAt(ScoreTime at) {
    for (final i in items) {
      if (i.onset <= at && at < i.end) return i;
    }
    return null;
  }
}

/// Builds a leaf chain: [proto] written with each of [pieces] in turn,
/// starting at [onset].
///
/// Notes and chords keep their pitches and are tied together when
/// [tieBetween] is set. The first piece keeps [proto]'s incoming ties when
/// [keepTieIn] is set; the last keeps its outgoing ones when [keepTieOut] is.
/// Attack marks (articulations, lyrics, a dynamic, a slur start) go on the
/// first piece only, a slur end on the last. Rests become rests of each
/// length.
List<VoiceLeaf> chainOf(
  MusicalElement proto,
  ScoreTime onset,
  List<MusicDuration> pieces, {
  bool keepTieIn = true,
  bool keepTieOut = true,
  bool tieBetween = true,
}) {
  final out = <VoiceLeaf>[];
  var t = onset;
  for (var i = 0; i < pieces.length; i++) {
    final first = i == 0;
    final last = i == pieces.length - 1;
    final d = pieces[i];
    MusicalElement element;
    if (proto is Note) {
      element = _notePiece(
        proto,
        d,
        first: first,
        last: last,
        keepTieIn: keepTieIn,
        keepTieOut: keepTieOut,
        tieBetween: tieBetween,
      );
    } else if (proto is Chord) {
      final notes = [
        for (final n in proto.notes)
          _notePiece(
            n,
            d,
            first: first,
            last: last,
            keepTieIn: keepTieIn,
            keepTieOut: keepTieOut,
            tieBetween: tieBetween,
          ),
      ];
      element = copyChord(
        proto,
        notes: notes,
        duration: d,
        tie: null,
        articulations: first ? proto.articulations : const [],
        slur: _slurPiece(proto.slur, first: first, last: last),
        ornaments: first ? proto.ornaments : const [],
        dynamic: first ? proto.dynamic : null,
        keepId: first,
      );
    } else if (proto is Space) {
      element = Space(duration: d);
    } else if (proto is Rest) {
      element = copyRest(
        proto,
        duration: d,
        ornaments: first ? proto.ornaments : const [],
        keepId: first,
      );
    } else {
      element = Rest(duration: d);
    }
    out.add(VoiceLeaf(element, t));
    t += DurationMath.of(d);
  }
  return out;
}

SlurType? _slurPiece(
  SlurType? slur, {
  required bool first,
  required bool last,
}) {
  if (slur == null) return null;
  if (first && last) return slur;
  return switch (slur) {
    SlurType.start => first ? SlurType.start : null,
    SlurType.end => last ? SlurType.end : null,
    SlurType.inner => SlurType.inner,
  };
}

Note _notePiece(
  Note n,
  MusicDuration d, {
  required bool first,
  required bool last,
  required bool keepTieIn,
  required bool keepTieOut,
  required bool tieBetween,
}) {
  final into = first ? keepTieIn && tiedIn(n.tie) : tieBetween;
  final outOf = last ? keepTieOut && tiedOut(n.tie) : tieBetween;
  return copyNote(
    n,
    duration: d,
    tie: tieFor(into: into, outOf: outOf),
    articulations: first ? n.articulations : const [],
    slur: _slurPiece(n.slur, first: first, last: last),
    slurs: [
      for (final s in n.slurs)
        if ((first && s.type != SlurType.end) ||
            (last && s.type == SlurType.end) ||
            s.type == SlurType.inner)
          s,
    ],
    ornaments: first ? n.ornaments : const [],
    dynamicElement: first ? n.dynamicElement : null,
    syllables: first ? n.syllables : null,
    keepId: first,
  );
}

/// Rests that fill [length] from [onset] (relative to the start of the bar or
/// tuplet, for beat alignment).
List<VoiceLeaf> restsFor(ScoreTime onset, ScoreTime length) {
  final out = <VoiceLeaf>[];
  var t = onset;
  for (final d in DurationMath.decompose(length, onset: onset)) {
    out.add(VoiceLeaf(Rest(duration: d), t));
    t += DurationMath.of(d);
  }
  return out;
}

/// Replaces whatever [items] hold between [at] and the end of [newItems] with
/// [newItems], which must be contiguous and start at [at].
///
/// An item cut at the start keeps its head: a note becomes a shorter note (a
/// tied chain when no single value fits), a rest a shorter rest. The part of
/// an item past the end of the new material becomes rests, as every notation
/// editor does when a short note is written over a long one. Grace notes of an
/// item that started exactly at [at] move to the first new item; an item
/// covered entirely loses its grace notes with it. A tuplet cut on either side
/// is replaced by rests on that side.
void overwriteItems(
  List<VoiceItem> items,
  ScoreTime at,
  List<VoiceItem> newItems,
) {
  if (newItems.isEmpty) return;
  final end = newItems.last.end;
  final result = <VoiceItem>[];
  for (final item in items) {
    if (item.end <= at || item.onset >= end) {
      result.add(item);
      continue;
    }
    if (item.onset == at && item.graces.isNotEmpty) {
      newItems.first.graces = [...item.graces, ...newItems.first.graces];
    }
    if (item.onset < at) {
      final head = at - item.onset;
      if (item is VoiceLeaf &&
          (item.isSounding || item.isRest || item.element is Space) &&
          head.isDyadic &&
          item.onset.isDyadic) {
        final chain = chainOf(
          item.element,
          item.onset,
          DurationMath.decompose(
            head,
            onset: item.onset,
            allowDots: item.isSounding,
          ),
          keepTieOut: false,
        );
        if (chain.isNotEmpty) chain.first.graces = item.graces;
        result.addAll(chain);
      } else {
        result.addAll(restsFor(item.onset, head));
      }
    }
    if (item.end > end) {
      result.addAll(restsFor(end, item.end - end));
    }
  }
  result.addAll(newItems);
  result.sort((a, b) => a.onset.compareTo(b.onset));
  items
    ..clear()
    ..addAll(result);
}

/// Splits [items] at [at]: items ending by [at] stay, items starting at or
/// after it are returned (re-based to start at zero), and an item straddling
/// [at] is cut in two. A cut note or chord is tied across the cut when
/// [tie] is set; a cut tuplet cannot be split, so it moves whole, the time
/// before [at] it would have covered is filled with rests, and what follows
/// it moves later by as much. A tuplet that starts the bar, or is longer
/// than [at], stays where it is.
///
/// Returns the items moved past [at], and how many sounding items were cut.
({List<VoiceItem> tail, int splitNotes, int movedTuplets}) splitItemsAt(
  List<VoiceItem> items,
  ScoreTime at, {
  bool tie = true,
}) {
  final keep = <VoiceItem>[];
  final tail = <VoiceItem>[];
  var split = 0;
  var moved = 0;
  // A tuplet moved whole delays everything after it by the rests left
  // behind.
  var delay = ScoreTime.zero;
  // Where the next bar starts in this bar's time: [at], or later when a
  // tuplet that cannot move keeps this bar over-full.
  var cut = at;
  for (final item in items) {
    if (item.end <= at) {
      keep.add(item);
    } else if (item.onset >= cut) {
      item.onset = item.onset - cut + delay;
      tail.add(item);
    } else if (item is VoiceLeaf &&
        (item.isSounding || item.isRest || item.element is Space)) {
      final headLen = at - item.onset;
      final tailLen = item.end - at;
      final head = chainOf(
        _stripRelease(item.element),
        item.onset,
        DurationMath.decompose(
          headLen,
          onset: item.onset,
          allowDots: item.isSounding,
        ),
        keepTieOut: false,
        tieBetween: tie || !item.isSounding,
      );
      final rest = chainOf(
        _stripAttack(item.element),
        ScoreTime.zero,
        DurationMath.decompose(tailLen, allowDots: item.isSounding),
        keepTieIn: false,
        tieBetween: tie || !item.isSounding,
      );
      if (head.isNotEmpty) head.first.graces = item.graces;
      if (item.isSounding) {
        split++;
        if (tie && head.isNotEmpty && rest.isNotEmpty) {
          head.last.element = _withTieOut(head.last.element);
          rest.first.element = _withTieIn(rest.first.element);
        }
      }
      keep.addAll(head);
      tail.addAll(rest);
    } else if (item.onset.isZero || item.length > at) {
      // A tuplet that cannot move anywhere it would fit: it stays, and this
      // bar stays over-full.
      keep.add(item);
      if (item.end > cut) cut = item.end;
    } else {
      moved++;
      final gap = at - item.onset;
      keep.addAll(restsFor(item.onset, gap));
      item.onset = ScoreTime.zero;
      delay += gap;
      tail.add(item);
    }
  }
  items
    ..clear()
    ..addAll(keep);
  return (tail: tail, splitNotes: split, movedTuplets: moved);
}

MusicalElement _withTieOut(MusicalElement e) => _mapNotes(
  e,
  (n) => copyNote(n, tie: tieFor(into: tiedIn(n.tie), outOf: true)),
);

MusicalElement _withTieIn(MusicalElement e) => _mapNotes(
  e,
  (n) => copyNote(n, tie: tieFor(into: true, outOf: tiedOut(n.tie))),
);

/// [e] without what belongs to the end of a note: a slur end.
MusicalElement _stripRelease(MusicalElement e) {
  if (e is Note) {
    return copyNote(
      e,
      slur: e.slur == SlurType.end ? null : e.slur,
      slurs: [
        for (final s in e.slurs)
          if (s.type != SlurType.end) s,
      ],
    );
  }
  if (e is Chord) {
    return copyChord(e, slur: e.slur == SlurType.end ? null : e.slur);
  }
  return e;
}

/// [e] without what belongs to the start of a note: articulations, lyrics,
/// a dynamic, ornaments and a slur start. What is left is the continuation of
/// a note split across a barline.
MusicalElement _stripAttack(MusicalElement e) {
  if (e is Rest) return copyRest(e, ornaments: const []);
  if (e is Note) {
    return copyNote(
      e,
      ornaments: const [],
      articulations: const [],
      dynamicElement: null,
      syllables: null,
      slur: e.slur == SlurType.start ? null : e.slur,
      slurs: [
        for (final s in e.slurs)
          if (s.type != SlurType.start) s,
      ],
    );
  }
  if (e is Chord) {
    return copyChord(
      e,
      articulations: const [],
      ornaments: const [],
      dynamic: null,
      slur: e.slur == SlurType.start ? null : e.slur,
      notes: [
        for (final n in e.notes)
          copyNote(
            n,
            articulations: const [],
            ornaments: const [],
            syllables: null,
            dynamicElement: null,
          ),
      ],
    );
  }
  return e;
}

/// [e] with [f] applied to its notes (itself for a note, each note of a
/// chord). Other elements come back unchanged.
MusicalElement _mapNotes(MusicalElement e, Note Function(Note) f) {
  if (e is Note) return f(e);
  if (e is Chord) {
    return copyChord(e, notes: [for (final n in e.notes) f(n)], tie: null);
  }
  return e;
}

/// [e] with [f] applied to its notes; public for the editor.
MusicalElement mapNotes(MusicalElement e, Note Function(Note) f) =>
    _mapNotes(e, f);

/// Completes [mv] with rests up to [capacity].
void padVoice(MeasureVoice mv, ScoreTime capacity) {
  final length = mv.contentLength;
  if (length >= capacity) return;
  mv.items.addAll(restsFor(length, capacity - length));
  mv.dirty = true;
}

/// Rewrites every run of plain rests in [items] (no ornaments, no grace
/// notes) as the rests that fill the same time on the beat, so a re-barred
/// bar reads `r/4 r/2` rather than a whole rest starting on beat 3.
void normalizeRests(List<VoiceItem> items) {
  bool plain(VoiceItem i) =>
      i is VoiceLeaf &&
      i.element is Rest &&
      (i.element as Rest).ornaments.isEmpty &&
      i.graces.isEmpty &&
      i.onset.isDyadic &&
      i.length.isDyadic;
  final out = <VoiceItem>[];
  var i = 0;
  while (i < items.length) {
    if (!plain(items[i])) {
      out.add(items[i++]);
      continue;
    }
    final start = items[i].onset;
    var end = items[i].end;
    var j = i + 1;
    while (j < items.length && plain(items[j]) && items[j].onset == end) {
      end = items[j].end;
      j++;
    }
    final rests = restsFor(start, end - start);
    final same =
        rests.length == j - i &&
        [
          for (var k = 0; k < rests.length; k++)
            (rests[k].element as Rest).duration ==
                ((items[i + k] as VoiceLeaf).element as Rest).duration,
        ].every((b) => b);
    out.addAll(same ? items.sublist(i, j) : rests);
    i = j;
  }
  items
    ..clear()
    ..addAll(out);
}
