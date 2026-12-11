part of 'edit_session.dart';

/// Note entry, durations, ties, pitch changes and deletion.
extension NoteEntryCommands on EditSession {
  void _requireInsertion(String what) {
    if (!_input.isInserting) {
      throw EditException(
        '$what needs insertion mode: in selection mode a letter is a command, '
        'not a pitch (call enterInsertMode first)',
      );
    }
  }

  /// The reference point the next typed letter stays close to: the last
  /// pitch entered, or the middle line of the staff under the clef in force.
  Pitch _pitchReference() =>
      _input.lastPitch ?? PitchMath.middleLinePitch(clefAt(_input.cursor));

  /// Writes the note named by letter [step] (A–G) at the cursor, in the
  /// octave nearest the previous note and with the key's alteration, and
  /// advances the cursor by the current duration. Insertion mode only.
  ///
  /// With [shift] (Ctrl+Shift in most editors) the note is inserted instead
  /// of written over what is there: the music after it moves later, and what
  /// no longer fits a bar is carried into the next one, tied across the
  /// barline where a note is cut (see [EditContext.insert]).
  ///
  /// Returns the new note.
  ElementRef enterNote(String step, {bool shift = false}) {
    _requireInsertion('enterNote');
    final c = _input.cursor;
    final pitch = PitchMath.nearestPitch(
      step,
      _pitchReference(),
      keyCount: keyAt(c.staff, c.measure.clamp(0, _lastMeasure(c.staff))),
    );
    return enterPitch(pitch, shift: shift);
  }

  int _lastMeasure(int staff) =>
      (staves[staff].measures.length - 1).clamp(0, 1 << 30);

  /// Writes [pitch] at the cursor with the current duration and advances
  /// the cursor (insertion mode), as clicking on a line or space does.
  /// [shift] inserts instead of overwriting, as in [enterNote].
  ElementRef enterPitch(Pitch pitch, {bool shift = false}) {
    _requireInsertion('enterPitch');
    return _transact('Enter ${pitch.step}${pitch.octave}', (ctx) {
      final note = Note(
        pitch: pitch,
        duration: _input.duration,
        voice: storedVoice(_input.voice),
      );
      return _enter(ctx, note, lastPitch: pitch, shift: shift);
    });
  }

  /// Writes a rest of the current duration at the cursor and advances it
  /// (key `0`, insertion mode). [shift] inserts instead of overwriting.
  ElementRef enterRest({bool shift = false}) {
    _requireInsertion('enterRest');
    return _transact(
      'Enter rest',
      (ctx) => _enter(ctx, Rest(duration: _input.duration), shift: shift),
    );
  }

  ElementRef _enter(
    EditContext ctx,
    MusicalElement proto, {
    Pitch? lastPitch,
    bool shift = false,
  }) {
    final at = _input.cursor;
    final voice = _input.voice;
    final end = shift
        ? ctx.insert(at, voice, proto, _input.length)
        : ctx.write(at, voice, proto, _input.length);
    final ref =
        elementAt(at, voice: voice) ??
        (throw StateError('the written element is not at $at'));
    _input = _input.copyWith(cursor: end, lastPitch: lastPitch, lastEntry: at);
    _selection = ElementSelection.single(ref);
    return ref;
  }

  /// The element a pitch command acts on: in insertion mode the last entered
  /// one, otherwise the selection.
  List<ElementRef> _pitchTargets() {
    if (_input.isInserting && _input.lastEntry != null) {
      final r = elementAt(_input.lastEntry!, voice: _input.voice);
      return r == null ? const [] : [r];
    }
    return selectedElements();
  }

  /// Adds [pitch] to the last entered element (insertion mode) or the
  /// selected one, making it a chord. A rest becomes a note.
  ElementRef? addPitchToChord(Pitch pitch) {
    final targets = _pitchTargets();
    if (targets.isEmpty) return null;
    return _transact('Add ${pitch.step}${pitch.octave} to chord', (ctx) {
      ElementRef? last;
      for (final t in targets.reversed) {
        final cur = ctx.lookup(t);
        if (cur == null || t.isGrace) continue;
        final element = cur.element;
        final replacement = _withAddedPitch(element, pitch, t.voice);
        if (replacement == null) continue;
        last = ctx.replace(t, replacement);
      }
      _input = _input.copyWith(lastPitch: pitch);
      if (last != null) {
        final e = last.element;
        final added = e is Chord
            ? e.notes.firstWhere(
                (n) => n.pitch == pitch,
                orElse: () => e.notes.first,
              )
            : null;
        last = last.copyWith(note: added);
        if (!_input.isInserting) _selection = ElementSelection.single(last);
      }
      return last;
    });
  }

  static MusicalElement? _withAddedPitch(
    MusicalElement element,
    Pitch pitch,
    int voice,
  ) {
    final midi = PitchMath.midiOf(pitch);
    if (element is Note) {
      if (PitchMath.midiOf(element.pitch) == midi) return null;
      final added = Note(
        pitch: pitch,
        duration: element.duration,
        voice: element.voice,
      );
      final notes = [copyNote(element, articulations: const []), added]
        ..sort(
          (a, b) =>
              PitchMath.midiOf(a.pitch).compareTo(PitchMath.midiOf(b.pitch)),
        );
      return Chord(
        notes: notes,
        duration: element.duration,
        articulations: element.articulations,
        ornaments: element.ornaments,
        voice: element.voice,
      );
    }
    if (element is Chord) {
      if (element.notes.any((n) => PitchMath.midiOf(n.pitch) == midi)) {
        return null;
      }
      final notes =
          [
            ...element.notes,
            Note(
              pitch: pitch,
              duration: element.duration,
              voice: element.voice,
            ),
          ]..sort(
            (a, b) =>
                PitchMath.midiOf(a.pitch).compareTo(PitchMath.midiOf(b.pitch)),
          );
      return copyChord(element, notes: notes);
    }
    if (element is Rest) {
      return Note(
        pitch: pitch,
        duration: element.duration,
        voice: storedVoice(voice),
      );
    }
    return null;
  }

  /// Adds the note named by letter [step] to the last entered or selected
  /// element, in the octave nearest the last pitch (Shift+A–G).
  ElementRef? addNoteToChord(String step) {
    final targets = _pitchTargets();
    if (targets.isEmpty) return null;
    final t = targets.first;
    final reference =
        _input.lastPitch ??
        _topNote(t)?.pitch ??
        PitchMath.middleLinePitch(clefAt(t.point));
    final pitch = PitchMath.nearestPitch(
      step,
      reference,
      keyCount: keyAt(t.staff, t.measure),
    );
    return addPitchToChord(pitch);
  }

  Note? _topNote(ElementRef ref) {
    final e = ref.element;
    if (e is Note) return e;
    if (e is Chord && e.notes.isNotEmpty) {
      return e.notes.reduce(
        (a, b) =>
            PitchMath.midiOf(a.pitch) >= PitchMath.midiOf(b.pitch) ? a : b,
      );
    }
    return null;
  }

  Note? _bottomNote(ElementRef ref) {
    final e = ref.element;
    if (e is Note) return e;
    if (e is Chord && e.notes.isNotEmpty) {
      return e.notes.reduce(
        (a, b) =>
            PitchMath.midiOf(a.pitch) <= PitchMath.midiOf(b.pitch) ? a : b,
      );
    }
    return null;
  }

  /// Adds the diatonic [interval] above the top note (positive: 3 is a
  /// third) or below the bottom note (negative) of the last entered or
  /// selected element, in the key (Alt+number).
  ElementRef? addInterval(int interval) {
    final targets = _pitchTargets();
    if (targets.isEmpty) return null;
    final t = targets.first;
    final base = interval > 0 ? _topNote(t) : _bottomNote(t);
    if (base == null) return null;
    final pitch = PitchMath.intervalFrom(
      base.pitch,
      interval,
      keyCount: keyAt(t.staff, t.measure),
    );
    return addPitchToChord(pitch);
  }

  /// Ties (key `T`).
  ///
  /// In insertion mode: ties the last entered note or chord to a new one of
  /// the same pitches, written at the cursor with the current duration.
  ///
  /// In selection mode: ties each selected note or chord to the next element
  /// of its voice if that has the same pitches, or removes the tie if there is
  /// one already. When the next element has other pitches, a tied copy of the
  /// selected element is written after it, overwriting what follows.
  ElementRef? toggleTie() {
    if (_input.isInserting) {
      final last = _input.lastEntry;
      if (last == null) return null;
      final prev = elementAt(last, voice: _input.voice);
      if (prev == null || (prev.element is! Note && prev.element is! Chord)) {
        return null;
      }
      return _transact('Tie', (ctx) {
        final tiedPrev = mapNotes(
          prev.element,
          (n) => copyNote(n, tie: tieFor(into: tiedIn(n.tie), outOf: true)),
        );
        ctx.replace(prev, tiedPrev);
        final proto = _freshCopy(prev.element, _input.duration, tieIn: true);
        return _enter(ctx, proto);
      });
    }
    final targets = selectedElements()
        .where((r) => r.element is Note || r.element is Chord)
        .where((r) => !r.isGrace)
        .toList();
    if (targets.isEmpty) return null;
    return _transact('Tie', (ctx) {
      ElementRef? result;
      for (final t in targets.reversed) {
        final cur = ctx.lookup(t);
        if (cur == null) continue;
        final element = cur.element;
        final notes = _notesIn(element);
        final allTied = notes.every((n) => tiedOut(n.tie));
        final next = nextElement(t);
        final nextNotes = next == null
            ? const <Note>[]
            : _notesIn(next.element);
        final matches = notes.every(
          (n) => nextNotes.any(
            (x) => PitchMath.midiOf(x.pitch) == PitchMath.midiOf(n.pitch),
          ),
        );
        if (allTied) {
          result = ctx.replace(
            t,
            mapNotes(
              element,
              (n) =>
                  copyNote(n, tie: tieFor(into: tiedIn(n.tie), outOf: false)),
            ),
          );
          continue;
        }
        final tied = mapNotes(
          element,
          (n) => copyNote(n, tie: tieFor(into: tiedIn(n.tie), outOf: true)),
        );
        final replaced = ctx.replace(t, tied);
        if (!matches) {
          final at = ctx.normalize(t.staff, t.measure, t.offset + cur.length);
          final proto = _freshCopy(
            element,
            element is Note ? element.duration : (element as Chord).duration,
            tieIn: true,
          );
          ctx.write(at, t.voice, proto, cur.length);
        }
        result = replaced;
      }
      return result;
    });
  }

  /// A new note or chord with [source]'s pitches and voice, nothing else.
  static MusicalElement _freshCopy(
    MusicalElement source,
    MusicDuration duration, {
    bool tieIn = false,
  }) {
    final tie = tieIn ? TieType.end : null;
    if (source is Note) {
      return Note(
        pitch: source.pitch,
        duration: duration,
        voice: source.voice,
        tie: tie,
      );
    }
    final chord = source as Chord;
    return Chord(
      notes: [
        for (final n in chord.notes)
          Note(pitch: n.pitch, duration: duration, voice: n.voice, tie: tie),
      ],
      duration: duration,
      voice: chord.voice,
    );
  }

  // ---------------------------------------------------------------------------
  // Pitch changes
  // ---------------------------------------------------------------------------

  /// Applies [change] to every targeted note: the selected notes (a whole
  /// chord when no single note of it is selected), or the last entered
  /// element in insertion mode.
  void _changePitches(
    String label,
    Pitch Function(Pitch pitch, int keyCount) change,
  ) {
    final targets = _pitchTargets();
    if (targets.isEmpty) return;
    _transact(label, (ctx) {
      final next = <ElementRef>[];
      Pitch? last;
      for (final t in targets) {
        final cur = ctx.lookup(t);
        if (cur == null) continue;
        final key = keyAt(t.staff, t.measure);
        final only = t.note;
        final updated = mapNotes(cur.element, (n) {
          if (only != null && !identical(n, only) && n.pitch != only.pitch) {
            return n;
          }
          final p = change(n.pitch, key);
          last = p;
          return copyNote(n, pitch: p);
        });
        final r = ctx.replace(t, updated);
        if (r != null) {
          if (only != null && updated is Chord) {
            final moved = change(only.pitch, key);
            next.add(
              r.copyWith(
                note: updated.notes.firstWhere(
                  (n) => n.pitch == moved,
                  orElse: () => updated.notes.first,
                ),
              ),
            );
          } else {
            next.add(r);
          }
        }
      }
      if (last != null) _input = _input.copyWith(lastPitch: last);
      if (next.isNotEmpty && _selection is ElementSelection) {
        _selection = ElementSelection(next);
      }
      _transposeChordSymbols(ctx, change);
    });
  }

  /// Transposing a passage (a range selection) carries its chord symbols
  /// along: roots and basses are moved and spelled by the same rule as the
  /// notes. A single selected note moving does not touch the symbol over it.
  void _transposeChordSymbols(
    EditContext ctx,
    Pitch Function(Pitch pitch, int keyCount) change,
  ) {
    final sel = _selection;
    if (sel is! RangeSelection) return;
    ChordStep? move(ChordStep? s, int key) {
      if (s == null) return null;
      final p = change(
        Pitch(step: s.step, octave: 4, alter: s.alter.toDouble()),
        key,
      );
      return ChordStep(p.step, p.alter.round());
    }

    final done = Set<MusicalElement>.identity();
    for (var staff = sel.firstStaff; staff <= sel.lastStaff; staff++) {
      if (staff >= staves.length) break;
      for (var m = sel.firstMeasure; m <= sel.lastMeasure; m++) {
        if (m >= staves[staff].measures.length) break;
        final key = keyAt(staff, m);
        final voices = {1, ...ctx.voicesIn(staff, m)};
        for (final v in voices) {
          final mv = v == 1
              ? ctx.baseOf(staff, m)
              : ctx.voiceForWrite(staff, m, v);
          for (var i = 0; i < mv.others.length; i++) {
            final o = mv.others[i];
            final e = o.element;
            if (e is! ChordSymbol || !done.add(e)) continue;
            if (m == sel.start.measure && o.anchor < sel.start.offset) {
              continue;
            }
            if (m == sel.end.measure && !(o.anchor < sel.end.offset)) continue;
            if (e.root == null && e.bass == null) continue;
            final moved = ChordSymbol(
              root: move(e.root, key),
              kind: e.kind,
              degrees: e.degrees,
              bass: move(e.bass, key),
              kindText: e.kindText,
              offset: e.offset,
              placement: e.placement,
              fontFamily: e.fontFamily,
              fontSize: e.fontSize,
              visible: e.visible,
            );
            mv.others[i] = AnchoredElement(moved, o.anchor);
            mv.dirty = true;
          }
        }
      }
    }
  }

  /// Moves the targeted notes by [semitones] (↑/↓), spelled with sharps going
  /// up and flats going down unless the key spells the note.
  void transposeChromatic(int semitones) => _changePitches(
    semitones >= 0 ? 'Raise' : 'Lower',
    (p, key) => PitchMath.transposeChromatic(p, semitones, keyCount: key),
  );

  /// Moves the targeted notes by [steps] diatonic steps in the key
  /// (Alt+Shift+↑/↓).
  void transposeDiatonic(int steps) => _changePitches(
    'Move diatonically',
    (p, key) => PitchMath.transposeDiatonic(p, steps, keyCount: key),
  );

  /// Moves the targeted notes by [octaves] (Ctrl+↑/↓).
  void transposeOctave(int octaves) => _changePitches(
    octaves >= 0 ? 'Octave up' : 'Octave down',
    (p, key) => PitchMath.transposeOctave(p, octaves),
  );

  /// Respells the targeted notes enharmonically (G sharp → A flat → G sharp),
  /// the sound unchanged (key `J`).
  void respell() => _changePitches('Respell', (p, key) {
    final options = PitchMath.enharmonics(p);
    return options.length < 2 ? p : options[1];
  });

  /// Sets the alteration of the targeted notes: 1 sharp, -1 flat, 0 natural,
  /// 2 and -2 double. The letter stays; the sound changes.
  void setAlter(double alter) => _changePitches(
    'Accidental',
    (p, key) => Pitch(step: p.step, octave: p.octave, alter: alter),
  );

  /// Raises the targeted notes a semitone keeping their letter when the
  /// result stays within a double sharp (the accidental palette's ♯ button
  /// applied twice gives 𝄪).
  void raiseAccidental() => _changePitches('Sharpen', (p, key) {
    final a = (p.alter + 1).clamp(-2.0, 2.0);
    return Pitch(step: p.step, octave: p.octave, alter: a);
  });

  /// Lowers the targeted notes a semitone keeping their letter (down to a
  /// double flat).
  void lowerAccidental() => _changePitches('Flatten', (p, key) {
    final a = (p.alter - 1).clamp(-2.0, 2.0);
    return Pitch(step: p.step, octave: p.octave, alter: a);
  });

  /// Sets [pitch] on the note [ref] (a drag to another line or space).
  ElementRef? setPitch(ElementRef ref, Pitch pitch) {
    return _transact('Move ${pitch.step}${pitch.octave}', (ctx) {
      final cur = ctx.lookup(ref);
      if (cur == null) return null;
      final only = ref.note;
      final updated = mapNotes(cur.element, (n) {
        if (only != null && !identical(n, only)) return n;
        return copyNote(n, pitch: pitch);
      });
      final r = ctx.replace(ref, updated);
      _input = _input.copyWith(lastPitch: pitch);
      if (r != null) {
        final picked = updated is Chord
            ? updated.notes.firstWhere(
                (n) => n.pitch == pitch,
                orElse: () => updated.notes.first,
              )
            : null;
        _selection = ElementSelection.single(r.copyWith(note: picked));
        return r;
      }
      return null;
    });
  }

  // ---------------------------------------------------------------------------
  // Durations
  // ---------------------------------------------------------------------------

  /// Number key [key] (1–8, see [NoteInputState.durationForKey]).
  ///
  /// In insertion mode it sets the duration of the next note and does not
  /// move the cursor. In selection mode it changes the duration of the
  /// selected elements.
  void durationKey(int key) {
    final type = NoteInputState.durationForKey(key);
    if (type == null) return;
    setDuration(MusicDuration(type));
  }

  /// Sets [duration]: the input duration in insertion mode, the selected
  /// elements' duration in selection mode.
  ///
  /// A longer element overwrites what follows it (crossing the barline with a
  /// tie if it must); a shorter one leaves rests after it.
  void setDuration(MusicDuration duration) {
    if (_input.isInserting || _selection.isEmpty) {
      setInputDuration(duration);
      return;
    }
    final targets = selectedElements().where((r) => !r.isGrace).toList()
      ..sort((a, b) => b.point.compareTo(a.point));
    _transact('Duration', (ctx) {
      _input = _input.copyWith(duration: duration);
      final out = <ElementRef>[];
      for (final t in targets) {
        final cur = ctx.lookup(t);
        if (cur == null) continue;
        final element = cur.element;
        if (element is! Note && element is! Chord && element is! Rest) {
          continue;
        }
        ctx.write(t.point, t.voice, element, DurationMath.of(duration));
        final r = elementAt(t.point, voice: t.voice);
        if (r != null) out.add(r);
      }
      if (out.isNotEmpty) _selection = ElementSelection(out.reversed.toList());
    });
  }

  /// Toggles one augmentation dot (key `.`): on the input duration in
  /// insertion mode, on the selected elements otherwise.
  void toggleDot() {
    if (_input.isInserting || _selection.isEmpty) {
      final d = _input.duration;
      setInputDuration(MusicDuration(d.type, dots: d.dots == 0 ? 1 : 0));
      return;
    }
    final first = selectedElements().firstWhere(
      (r) => !r.isGrace,
      orElse: () => throw const EditException('nothing to dot'),
    );
    final element = first.element;
    final d = switch (element) {
      Note n => n.duration,
      Chord c => c.duration,
      Rest r => r.duration,
      _ => throw const EditException('only notes, chords and rests take dots'),
    };
    setDuration(MusicDuration(d.type, dots: d.dots == 0 ? 1 : 0));
  }

  // ---------------------------------------------------------------------------
  // Deleting
  // ---------------------------------------------------------------------------

  /// Deletes the selection (Delete). Nothing leaves a gap:
  ///
  /// - a note or chord becomes a rest of the same length;
  /// - a selected note of a chord is removed from the chord;
  /// - a grace note is removed;
  /// - a range is replaced by rests in every voice (voices other than 1 are
  ///   emptied where nothing but rests is left);
  /// - a tuplet whose children are all rests is replaced by plain rests.
  void deleteSelection() {
    final sel = _selection;
    if (sel.isEmpty) return;
    _transact('Delete', (ctx) {
      if (sel is RangeSelection) {
        for (
          var s = sel.firstStaff;
          s <= sel.lastStaff && s < staves.length;
          s++
        ) {
          final voices = <int>{};
          for (
            var m = sel.firstMeasure;
            m <= sel.lastMeasure && m < staves[s].measures.length;
            m++
          ) {
            voices.addAll(ctx.voicesIn(s, m));
          }
          for (final v in voices) {
            ctx.clearRange(s, v, sel.start.onStaff(s), sel.end.onStaff(s));
          }
        }
        return;
      }
      final refs = (sel as ElementSelection).elements.toList()
        ..sort((a, b) => b.point.compareTo(a.point));
      final out = <ElementRef>[];
      for (final r in refs) {
        if (r.isGrace) {
          ctx.removeGrace(r);
          continue;
        }
        final cur = ctx.lookup(r);
        if (cur == null) continue;
        final e = cur.element;
        if (e is Chord && r.note != null && e.notes.length > 1) {
          final rest = [
            for (final n in e.notes)
              if (!identical(n, r.note) && n.pitch != r.note!.pitch) n,
          ];
          final MusicalElement replacement = rest.length == 1
              ? copyNote(
                  rest.first,
                  articulations: e.articulations,
                  ornaments: e.ornaments,
                )
              : copyChord(e, notes: rest);
          final nr = ctx.replace(r, replacement);
          if (nr != null) out.add(nr);
          continue;
        }
        if (e is Note || e is Chord) {
          final d = e is Note ? e.duration : (e as Chord).duration;
          final nr = ctx.replace(r, Rest(duration: d));
          if (nr != null) out.add(nr);
        }
      }
      _collapseRestTuplets(ctx, refs);
      _selection = out.isEmpty
          ? const EmptySelection()
          : ElementSelection(out.reversed.map((r) => resolve(r) ?? r).toList());
    });
  }

  /// Replaces tuplets that hold only rests, in the measures of [refs], with
  /// plain rests of the same length.
  void _collapseRestTuplets(EditContext ctx, List<ElementRef> refs) {
    final seen = <String>{};
    for (final r in refs) {
      if (!seen.add('${r.staff}/${r.measure}/${r.voice}')) continue;
      final mv = ctx.voiceForWrite(r.staff, r.measure, r.voice);
      for (var i = 0; i < mv.items.length; i++) {
        final item = mv.items[i];
        if (item is! VoiceTupletGroup) continue;
        if (!item.children.every((c) => c.isRest)) continue;
        if (!item.length.isDyadic || !item.onset.isDyadic) continue;
        final rests = restsFor(item.onset, item.length);
        mv.items
          ..removeAt(i)
          ..insertAll(i, rests);
        mv.dirty = true;
        i += rests.length - 1;
      }
    }
  }

  /// Finds [element] in the score, or null: the model object a hit test or a
  /// tap returned. A note of a chord is found as its chord with [ElementRef.note]
  /// set. [staff] and [measure], when known, narrow the search.
  ElementRef? refFor(MusicalElement element, {int? staff, int? measure}) {
    final staffRange = staff == null
        ? List.generate(staves.length, (i) => i)
        : [staff];
    for (final s in staffRange) {
      if (s < 0 || s >= staves.length) continue;
      final count = staves[s].measures.length;
      final measures = measure == null || measure < 0 || measure >= count
          ? List.generate(count, (i) => i)
          : [
              measure,
              ...List.generate(count, (i) => i).where((i) => i != measure),
            ];
      for (final m in measures) {
        for (final v in _reader(s).voicesIn(m)) {
          for (final r in eventsIn(s, m, voice: v)) {
            if (identical(r.element, element)) return r;
            final e = r.element;
            if (e is Chord) {
              for (final n in e.notes) {
                if (identical(n, element)) return r.copyWith(note: n);
              }
            }
          }
        }
      }
    }
    return null;
  }
}

/// The notes of [e]: itself for a note, its notes for a chord.
List<Note> _notesIn(MusicalElement e) => switch (e) {
  Note n => [n],
  Chord c => c.notes,
  _ => const <Note>[],
};
