part of 'edit_session.dart';

/// How a syllable typed with [MarkCommands.enterLyric] ends.
enum LyricBreak {
  /// The word ends (Space): the next syllable starts a new word.
  word,

  /// The word continues on the next note (`-`): a hyphen is drawn.
  hyphen,

  /// The syllable is held over the next note (`_`): the selection skips that
  /// note, and an extender line is drawn up to the next syllable.
  /// [MarkCommands.extendMelisma] holds it over one more.
  melisma,
}

/// Articulations, ornaments, dynamics, hairpins, slurs, grace notes, tuplets
/// and lyrics.
extension MarkCommands on EditSession {
  List<ElementRef> _soundingTargets() => [
    for (final r in _pitchTargets())
      if (!r.isGrace && (r.element is Note || r.element is Chord)) r,
  ];

  /// Adds [type] to every selected note and chord, or removes it if all of
  /// them have it already.
  void toggleArticulation(ArticulationType type) {
    final targets = _soundingTargets();
    if (targets.isEmpty) return;
    _transact('Articulation ${type.name}', (ctx) {
      final all = targets.every(
        (t) => _articulationsOf(t.element).contains(type),
      );
      for (final t in targets) {
        final cur = ctx.lookup(t);
        if (cur == null) continue;
        final e = cur.element;
        final now = _articulationsOf(e);
        final next = all
            ? [
                for (final a in now)
                  if (a != type) a,
              ]
            : (now.contains(type) ? now : [...now, type]);
        final MusicalElement replacement = e is Note
            ? copyNote(e, articulations: next)
            : copyChord(e as Chord, articulations: next);
        ctx.replace(t, replacement);
      }
      _refreshSelection();
    });
  }

  static List<ArticulationType> _articulationsOf(MusicalElement e) =>
      switch (e) {
        Note n => n.articulations,
        Chord c => c.articulations,
        _ => const [],
      };

  /// Adds the ornament [type] (a fermata, a trill, a mordent, …) to every
  /// selected note, chord and rest, or removes it if all of them have it.
  void toggleOrnament(OrnamentType type) {
    final targets = [
      for (final r in _pitchTargets())
        if (!r.isGrace &&
            (r.element is Note || r.element is Chord || r.element is Rest))
          r,
    ];
    if (targets.isEmpty) return;
    _transact('Ornament ${type.name}', (ctx) {
      bool has(MusicalElement e) => _ornamentsOf(e).any((o) => o.type == type);
      final all = targets.every((t) => has(t.element));
      for (final t in targets) {
        final cur = ctx.lookup(t);
        if (cur == null) continue;
        final e = cur.element;
        final now = _ornamentsOf(e);
        final next = all
            ? [
                for (final o in now)
                  if (o.type != type) o,
              ]
            : (has(e) ? now : [...now, Ornament(type: type)]);
        final MusicalElement replacement = switch (e) {
          Note n => copyNote(n, ornaments: next),
          Chord c => copyChord(c, ornaments: next),
          Rest r => copyRest(r, ornaments: next),
          _ => e,
        };
        ctx.replace(t, replacement);
      }
      _refreshSelection();
    });
  }

  static List<Ornament> _ornamentsOf(MusicalElement e) => switch (e) {
    Note n => n.ornaments,
    Chord c => c.ornaments,
    Rest r => r.ornaments,
    _ => const [],
  };

  /// Re-resolves the selection after an edit replaced its elements.
  void _refreshSelection() {
    final sel = _selection;
    if (sel is! ElementSelection) return;
    final next = [
      for (final r in sel.elements)
        if (resolve(r) case final ElementRef found) found,
    ];
    _selection = next.isEmpty ? const EmptySelection() : ElementSelection(next);
  }

  /// The points marks are attached at: each selected element, or the start
  /// of a range on each of its staves.
  List<ElementRef> _anchors() {
    final sel = _selection;
    if (sel is RangeSelection) {
      return [
        for (
          var s = sel.firstStaff;
          s <= sel.lastStaff && s < staves.length;
          s++
        )
          if (elementAt(sel.start.onStaff(s)) case final ElementRef r) r,
      ];
    }
    if (_input.isInserting && _input.lastEntry != null) {
      final r = elementAt(_input.lastEntry!, voice: _input.voice);
      return r == null ? const [] : [r];
    }
    return [
      for (final r in selectedElements())
        if (!r.isGrace) r,
    ];
  }

  /// Writes the dynamic [type] (p, mf, sfz, …) below each selected element,
  /// replacing a dynamic already standing there.
  void addDynamic(DynamicType type) {
    final anchors = _anchors();
    if (anchors.isEmpty) return;
    _transact('Dynamic ${type.name}', (ctx) {
      for (final a in anchors) {
        _replaceUntimedAt(ctx, a, (e) => e is Dynamic && !e.isHairpin);
        ctx.addUntimed(
          a.staff,
          a.measure,
          a.offset,
          Dynamic(type: type),
          voice: a.voice,
        );
      }
    });
  }

  void _replaceUntimedAt(
    EditContext ctx,
    ElementRef at,
    bool Function(MusicalElement e) test,
  ) {
    final mv = at.voice == 1
        ? ctx.baseOf(at.staff, at.measure)
        : ctx.voiceForWrite(at.staff, at.measure, at.voice);
    final before = mv.others.length;
    mv.others.removeWhere((o) => o.anchor == at.offset && test(o.element));
    if (mv.others.length != before) mv.dirty = true;
  }

  /// Starts a hairpin (crescendo when [crescendo], diminuendo otherwise) at
  /// the start of the selection. It is drawn to the next dynamic or the end
  /// of the bar, as the renderer draws hairpins without an explicit length.
  void addHairpin({bool crescendo = true}) {
    final anchors = _anchors();
    if (anchors.isEmpty) return;
    final type = crescendo ? DynamicType.crescendo : DynamicType.diminuendo;
    _transact(crescendo ? 'Crescendo' : 'Diminuendo', (ctx) {
      final first = <int, ElementRef>{};
      for (final a in anchors) {
        final f = first[a.staff];
        if (f == null || a.point.isBefore(f.point)) first[a.staff] = a;
      }
      for (final a in first.values) {
        _replaceUntimedAt(ctx, a, (e) => e is Dynamic && e.isHairpin);
        ctx.addUntimed(
          a.staff,
          a.measure,
          a.offset,
          Dynamic(type: type, isHairpin: true),
          voice: a.voice,
        );
      }
    });
  }

  /// Writes a breath mark ([type], a comma by default) after each selected
  /// note, chord or rest (key `B`).
  void addBreathMark({BreathType type = BreathType.comma}) {
    final anchors = _anchors();
    if (anchors.isEmpty) return;
    _transact('Breath mark', (ctx) {
      for (final a in anchors) {
        final cur = ctx.lookup(a);
        if (cur == null) continue;
        final end = a.offset + cur.length;
        _replaceUntimedAt(
          ctx,
          ElementRef(
            staff: a.staff,
            measure: a.measure,
            voice: a.voice,
            offset: end,
            element: a.element,
          ),
          (e) => e is Breath,
        );
        ctx.addUntimed(
          a.staff,
          a.measure,
          end,
          Breath(type: type),
          voice: a.voice,
        );
      }
    });
  }

  /// Removes the untimed [element] (a dynamic, hairpin, text, clef change, …)
  /// from [measure] of [staff].
  bool removeMark(int staff, int measure, MusicalElement element) =>
      _transact('Remove ${element.runtimeType}', (ctx) {
        return ctx.removeUntimed(staff, measure, element);
      });

  /// Slurs the selection: from its first note or chord to its last, per
  /// staff and voice. With a single element selected, the slur goes to the
  /// next note or chord of its voice.
  void addSlur() {
    final sounding = [
      for (final r in selectedElements())
        if (!r.isGrace && (r.element is Note || r.element is Chord)) r,
    ];
    if (sounding.isEmpty) return;
    final groups = <String, List<ElementRef>>{};
    for (final r in sounding) {
      (groups['${r.staff}/${r.voice}'] ??= []).add(r);
    }
    _transact('Slur', (ctx) {
      for (final g in groups.values) {
        g.sort((a, b) => a.point.compareTo(b.point));
        var first = g.first;
        var last = g.last;
        if (identical(first.element, last.element)) {
          ElementRef? next = nextElement(first);
          while (next != null &&
              (next.isGrace ||
                  (next.element is! Note && next.element is! Chord))) {
            next = nextElement(next);
          }
          if (next == null) continue;
          last = next;
        }
        final firstCur = ctx.lookup(first);
        final lastCur = ctx.lookup(last);
        if (firstCur == null || lastCur == null) continue;
        final number = _freeSlurNumber([firstCur.element, lastCur.element]);
        ctx.replace(first, _withSlur(firstCur.element, SlurType.start, number));
        final lastNow = ctx.lookup(last)!;
        ctx.replace(last, _withSlur(lastNow.element, SlurType.end, number));
        first = first;
      }
      _refreshSelection();
    });
  }

  /// Removes every slur that starts or ends on a selected note or chord.
  void removeSlurs() {
    final targets = _soundingTargets();
    if (targets.isEmpty) return;
    _transact('Remove slur', (ctx) {
      for (final t in targets) {
        final cur = ctx.lookup(t);
        if (cur == null) continue;
        final e = cur.element;
        final MusicalElement replacement = e is Note
            ? copyNote(e, slur: null, slurs: const [])
            : copyChord(
                e as Chord,
                slur: null,
                notes: [
                  for (final n in e.notes)
                    copyNote(n, slur: null, slurs: const []),
                ],
              );
        ctx.replace(t, replacement);
      }
      _refreshSelection();
    });
  }

  static int _freeSlurNumber(List<MusicalElement> elements) {
    var max = 0;
    for (final e in elements) {
      for (final n in _notesIn(e)) {
        for (final s in n.slurs) {
          if (s.number > max) max = s.number;
        }
        if (n.slur != null && max < 1) max = 1;
      }
      if (e is Chord && e.slur != null && max < 1) max = 1;
    }
    return max + 1;
  }

  /// [e] with a slur boundary of [type]. A note with no slur gets the plain
  /// [Note.slur]; one that already has a slur gets numbered [Note.slurs], its
  /// existing slur converted to number 1, so the two slurs stay apart.
  static MusicalElement _withSlur(MusicalElement e, SlurType type, int number) {
    Note mark(Note n) {
      if (n.slur == null && n.slurs.isEmpty) return copyNote(n, slur: type);
      final events = [
        ...n.slurs,
        if (n.slurs.isEmpty && n.slur != null)
          SlurEvent(number: 1, type: n.slur!),
        SlurEvent(number: number, type: type),
      ];
      return copyNote(n, slurs: events);
    }

    if (e is Note) return mark(e);
    final chord = e as Chord;
    // The layout reads a chord's slur from its first note.
    final notes = [...chord.notes];
    if (notes.isNotEmpty) notes[0] = mark(notes[0]);
    return copyChord(chord, notes: notes, slur: chord.slur ?? type);
  }

  /// Adds a grace note of [pitch] before the primary selected note, chord
  /// or rest. [duration] is its written value (an eighth by default).
  ElementRef? addGraceNote(
    Pitch pitch, {
    MusicDuration duration = const MusicDuration(DurationType.eighth),
    bool slashed = false,
  }) {
    final anchors = _anchors();
    if (anchors.isEmpty) return null;
    final target = anchors.first;
    return _transact('Grace note', (ctx) {
      final grace = Note(
        pitch: pitch,
        duration: duration,
        isGraceNote: true,
        voice: storedVoice(target.voice),
        ornaments: slashed
            ? [Ornament(type: OrnamentType.acciaccatura)]
            : const [],
      );
      if (!ctx.addGrace(target, grace)) return null;
      final ref = ElementRef(
        staff: target.staff,
        measure: target.measure,
        voice: target.voice,
        offset: target.offset,
        element: grace,
      );
      if (!_input.isInserting) _selection = ElementSelection.single(ref);
      return ref;
    });
  }

  /// Turns the selected element into a tuplet of [actual] notes in the time
  /// of [normal] (3, 2 for a triplet), or in insertion mode writes an empty
  /// one at the cursor spanning the current duration. The selected note
  /// becomes the tuplet's first note; the rest are rests to fill in.
  ///
  /// The span divided by [normal] must be a plain note value: a triplet over
  /// a quarter holds eighths.
  ElementRef? makeTuplet(int actual, int normal) {
    if (actual < 2 || normal < 1) {
      throw ArgumentError('a tuplet needs actual >= 2 and normal >= 1');
    }
    final ElementRef? target;
    final ScorePoint at;
    final ScoreTime span;
    final int voice;
    if (_input.isInserting) {
      target = null;
      at = _input.cursor;
      span = _input.length;
      voice = _input.voice;
    } else {
      final anchors = _anchors();
      if (anchors.isEmpty) return null;
      target = anchors.first;
      at = target.point;
      span = _realLength(target);
      voice = target.voice;
    }
    if (!at.offset.isDyadic || !span.isDyadic) {
      throw const EditException(
        'a tuplet must start on a plain-value position, not inside another '
        'tuplet',
      );
    }
    final unit = DurationMath.exact(
      span.times(ScoreTime(1, normal)),
      maxDots: 0,
    );
    if (unit == null) {
      throw EditException('$span cannot be divided into $normal plain values');
    }
    return _transact('Tuplet $actual:$normal', (ctx) {
      final mv = ctx.voiceForWrite(at.staff, at.measure, voice);
      final room =
          (ctx.capacity(at.staff, at.measure) ?? (at.offset + span)) -
          at.offset;
      if (span > room) {
        throw const EditException('a tuplet cannot cross a barline');
      }
      if (mv.itemAt(at.offset) is VoiceTupletGroup) {
        throw const EditException('tuplets inside tuplets are not supported');
      }
      final first = target == null ? null : ctx.lookup(target)?.element;
      final unitLength = DurationMath.of(unit);
      final children = <VoiceLeaf>[];
      for (var i = 0; i < actual; i++) {
        final onset = unitLength * i;
        MusicalElement e;
        if (i == 0 && first is Note) {
          e = copyNote(first, duration: unit, tie: null);
        } else if (i == 0 && first is Chord) {
          e = copyChord(first, duration: unit);
        } else {
          e = Rest(duration: unit);
        }
        children.add(VoiceLeaf(e, onset));
      }
      final template = Tuplet(
        actualNotes: actual,
        normalNotes: normal,
        elements: const [],
      );
      final group = VoiceTupletGroup(template, at.offset, children);
      overwriteItems(mv.items, at.offset, [group]);
      mv.dirty = true;
      final ref = elementAt(at, voice: voice);
      if (ref != null && !_input.isInserting) {
        _selection = ElementSelection.single(ref);
      }
      if (_input.isInserting) {
        _input = _input.copyWith(cursor: at);
      }
      return ref;
    });
  }

  // ---------------------------------------------------------------------------
  // Chord symbols
  // ---------------------------------------------------------------------------

  /// Writes [symbol] over each selected element (the start of a range on
  /// each staff, or the last entered element), replacing the chord symbol
  /// standing there. Null removes it.
  void setChordSymbol(ChordSymbol? symbol) {
    final anchors = _anchors();
    if (anchors.isEmpty) return;
    _transact(symbol == null ? 'Remove chord symbol' : 'Chord symbol', (ctx) {
      for (final a in anchors) {
        _replaceUntimedAt(ctx, a, (e) => e is ChordSymbol);
        if (symbol != null) {
          ctx.addUntimed(a.staff, a.measure, a.offset, symbol, voice: a.voice);
        }
      }
    });
  }

  /// The chord symbol standing over [ref], or null.
  ChordSymbol? chordSymbolAt(ElementRef ref) {
    final mv = ref.voice == 1
        ? _reader(ref.staff).base(ref.measure)
        : _reader(ref.staff).voice(ref.measure, ref.voice, forWrite: false);
    for (final o in mv.others) {
      final e = o.element;
      if (e is ChordSymbol && o.anchor == ref.offset) return e;
    }
    return null;
  }

  /// Types a chord symbol the way it is entered in every notation editor:
  /// [text] ("F#m7b5/E", "N.C.") is read with [ChordSymbol.parse], written
  /// over the selected note, chord or rest, and the selection moves on to
  /// the next one, ready for the next symbol. An empty [text] only moves on.
  ElementRef? enterChordSymbol(String text) {
    final sel = _selection;
    if (sel is! ElementSelection) return null;
    final target = sel.primary;
    final trimmed = text.trim();
    return _transact('Chord symbol "$trimmed"', (ctx) {
      if (trimmed.isNotEmpty) {
        _replaceUntimedAt(ctx, target, (e) => e is ChordSymbol);
        ctx.addUntimed(
          target.staff,
          target.measure,
          target.offset,
          ChordSymbol.parse(trimmed),
          voice: target.voice,
        );
      }
      final r = resolve(target) ?? target;
      final following = nextElement(r);
      _selection = ElementSelection.single(following ?? r);
      return r;
    });
  }

  // ---------------------------------------------------------------------------
  // Lyrics
  // ---------------------------------------------------------------------------

  /// Sets the syllable of verse [verse] (1-based) on the note [ref] (the
  /// first note of a chord), replacing any there. An empty [text] removes it.
  ElementRef? setLyric(
    ElementRef ref,
    String text, {
    int verse = 1,
    SyllableType type = SyllableType.single,
  }) {
    if (verse < 1) throw ArgumentError.value(verse, 'verse', 'is 1-based');
    return _transact('Lyric', (ctx) {
      final cur = ctx.lookup(ref);
      if (cur == null) return null;
      final e = cur.element;
      Note apply(Note n) {
        final list = [...?n.syllables];
        while (list.length < verse) {
          list.add(const Syllable(text: ''));
        }
        list[verse - 1] = Syllable(text: text, type: type);
        while (list.isNotEmpty && list.last.text.isEmpty) {
          list.removeLast();
        }
        return copyNote(n, syllables: list.isEmpty ? null : list);
      }

      final MusicalElement? replacement = switch (e) {
        Note n => apply(n),
        Chord c when c.notes.isNotEmpty => copyChord(
          c,
          notes: [apply(c.notes.first), ...c.notes.skip(1)],
        ),
        _ => null,
      };
      if (replacement == null) return null;
      return ctx.replace(ref, replacement);
    });
  }

  /// The syllable of verse [verse] on [element], or null.
  static Syllable? lyricOf(MusicalElement element, {int verse = 1}) {
    final note = switch (element) {
      Note n => n,
      Chord c when c.notes.isNotEmpty => c.notes.first,
      _ => null,
    };
    final list = note?.syllables;
    if (list == null || list.length < verse) return null;
    final s = list[verse - 1];
    return s.text.isEmpty ? null : s;
  }

  /// Types [text] as the next syllable on the selected note and moves the
  /// selection to the next note to sing, the way lyrics are entered in every
  /// notation editor: Space ends the word ([LyricBreak.word]), `-` continues
  /// it on the next note ([LyricBreak.hyphen]) and `_` holds it
  /// ([LyricBreak.melisma]).
  ///
  /// The syllable's type follows from its neighbours: after a hyphenated
  /// syllable it is the middle or the end of the word, otherwise a whole
  /// word or the start of one.
  ElementRef? enterLyric(
    String text, {
    LyricBreak next = LyricBreak.word,
    int verse = 1,
  }) {
    final sel = _selection;
    if (sel is! ElementSelection) return null;
    final target = sel.primary;
    if (target.element is! Note && target.element is! Chord) return null;
    final prev = _previousSung(target);
    final prevType = prev == null
        ? null
        : lyricOf(prev.element, verse: verse)?.type;
    final continues =
        prevType == SyllableType.initial || prevType == SyllableType.middle;
    final type = switch ((continues, next == LyricBreak.hyphen)) {
      (true, true) => SyllableType.middle,
      (true, false) => SyllableType.terminal,
      (false, true) => SyllableType.initial,
      (false, false) => SyllableType.single,
    };
    return _transact('Lyric "$text"', (ctx) {
      final r = setLyric(target, text, verse: verse, type: type);
      if (r == null) return null;
      var following = _nextSung(r);
      if (next == LyricBreak.melisma && following != null) {
        // The syllable is held over the next note; the next one is sung.
        following = _nextSung(following) ?? following;
      }
      _selection = following == null
          ? ElementSelection.single(r)
          : ElementSelection.single(following);
      return r;
    });
  }

  /// Extends a melisma: moves the lyric selection one note on without a
  /// syllable (`_` again).
  void extendMelisma() {
    final sel = _selection;
    if (sel is! ElementSelection) return;
    final following = _nextSung(sel.primary);
    if (following != null) select(following);
  }

  /// The next note or chord after [ref] that starts a sound (not a rest, not
  /// the continuation of a tie), or null.
  ElementRef? _nextSung(ElementRef ref) {
    var r = nextElement(ref);
    while (r != null) {
      final e = r.element;
      if (!r.isGrace && (e is Note || e is Chord)) {
        final notes = _notesIn(e);
        if (!notes.every((n) => tiedIn(n.tie))) return r;
      }
      r = nextElement(r);
    }
    return null;
  }

  ElementRef? _previousSung(ElementRef ref) {
    var r = previousElement(ref);
    while (r != null) {
      final e = r.element;
      if (!r.isGrace && (e is Note || e is Chord)) {
        final notes = _notesIn(e);
        if (!notes.every((n) => tiedIn(n.tie))) return r;
      }
      r = previousElement(r);
    }
    return null;
  }
}
