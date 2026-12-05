// Copies of model elements with some fields changed.
//
// The model's elements have final fields, so an edit replaces an element with
// a modified copy. Every field is carried over unless the caller names it.

import '../../core/chord.dart';
import '../../core/duration.dart';
import '../../core/dynamic.dart';
import '../../core/musical_element.dart';
import '../../core/note.dart';
import '../../core/ornament.dart';
import '../../core/pitch.dart';
import '../../core/rest.dart';
import '../../core/text.dart';
import '../../core/tuplet.dart';

const Object _keep = Object();

/// Whether a note with tie [tie] is tied from the note before it.
bool tiedIn(TieType? tie) => tie == TieType.end || tie == TieType.inner;

/// Whether a note with tie [tie] is tied to the note after it.
bool tiedOut(TieType? tie) => tie == TieType.start || tie == TieType.inner;

/// The tie value for a note tied from before ([into]) and/or to after
/// ([outOf]).
TieType? tieFor({required bool into, required bool outOf}) => into && outOf
    ? TieType.inner
    : into
    ? TieType.end
    : outOf
    ? TieType.start
    : null;

/// A copy of [note] with the named fields replaced.
///
/// Nullable fields take [_keep] by default, so `tie: null` clears the tie
/// while leaving `tie` out keeps it. The beam hint is dropped whenever the
/// duration changes, because it no longer describes the note.
Note copyNote(
  Note note, {
  Pitch? pitch,
  MusicDuration? duration,
  Object? tie = _keep,
  List<ArticulationType>? articulations,
  Object? slur = _keep,
  List<SlurEvent>? slurs,
  List<Ornament>? ornaments,
  Object? dynamicElement = _keep,
  Object? voice = _keep,
  Object? syllables = _keep,
  bool? isGraceNote,
  AccidentalParenthesis? accidentalParenthesis,
  bool keepId = true,
}) {
  final copy = Note(
    pitch: pitch ?? note.pitch,
    duration: duration ?? note.duration,
    beam: duration == null || duration == note.duration ? note.beam : null,
    articulations: articulations ?? note.articulations,
    tie: identical(tie, _keep) ? note.tie : tie as TieType?,
    slur: identical(slur, _keep) ? note.slur : slur as SlurType?,
    ornaments: ornaments ?? note.ornaments,
    dynamicElement: identical(dynamicElement, _keep)
        ? note.dynamicElement
        : dynamicElement as Dynamic?,
    techniques: note.techniques,
    voice: identical(voice, _keep) ? note.voice : voice as int?,
    tremoloStrokes: note.tremoloStrokes,
    isGraceNote: isGraceNote ?? note.isGraceNote,
    alternatePitch: note.alternatePitch,
    tabFret: note.tabFret,
    tabString: note.tabString,
    tabTechniques: note.tabTechniques,
    syllables: identical(syllables, _keep)
        ? note.syllables
        : syllables as List<Syllable>?,
    accidentalParenthesis: accidentalParenthesis ?? note.accidentalParenthesis,
    slurs: slurs ?? note.slurs,
    crossStaffMove: note.crossStaffMove,
  );
  if (keepId) copy.xmlId = note.xmlId;
  return copy;
}

/// A copy of [chord] with the named fields replaced. A new [duration] is
/// given to every note of the chord too, so notes and chord agree.
Chord copyChord(
  Chord chord, {
  List<Note>? notes,
  MusicDuration? duration,
  List<ArticulationType>? articulations,
  Object? tie = _keep,
  Object? slur = _keep,
  List<Ornament>? ornaments,
  Object? dynamic = _keep,
  Object? voice = _keep,
  bool keepId = true,
}) {
  var newNotes = notes ?? chord.notes;
  if (duration != null && duration != chord.duration) {
    newNotes = [
      for (final n in newNotes)
        n.duration == duration ? n : copyNote(n, duration: duration),
    ];
  }
  final copy = Chord(
    notes: newNotes,
    duration: duration ?? chord.duration,
    articulations: articulations ?? chord.articulations,
    tie: identical(tie, _keep) ? chord.tie : tie as TieType?,
    slur: identical(slur, _keep) ? chord.slur : slur as SlurType?,
    beam: duration == null || duration == chord.duration ? chord.beam : null,
    ornaments: ornaments ?? chord.ornaments,
    dynamic: identical(dynamic, _keep) ? chord.dynamic : dynamic as Dynamic?,
    voice: identical(voice, _keep) ? chord.voice : voice as int?,
  );
  if (keepId) copy.xmlId = chord.xmlId;
  return copy;
}

/// A copy of [rest] with a new duration or ornaments.
Rest copyRest(
  Rest rest, {
  MusicDuration? duration,
  List<Ornament>? ornaments,
  bool keepId = true,
}) {
  final copy = Rest(
    duration: duration ?? rest.duration,
    ornaments: ornaments ?? rest.ornaments,
  );
  if (keepId) copy.xmlId = rest.xmlId;
  return copy;
}

/// A tuplet like [template] holding [elements].
Tuplet rebuildTuplet(Tuplet template, List<MusicalElement> elements) {
  final copy = Tuplet(
    actualNotes: template.actualNotes,
    normalNotes: template.normalNotes,
    elements: elements,
    bracketConfig: template.bracketConfig,
    numberConfig: template.numberConfig,
    // ignore: deprecated_member_use, deprecated_member_use_from_same_package
    showBracket: template.showBracket,
    // ignore: deprecated_member_use, deprecated_member_use_from_same_package
    showNumber: template.showNumber,
    ratio: template.ratio,
    isNested: template.isNested,
    parentTuplet: template.parentTuplet,
    timeSignature: template.timeSignature,
  );
  copy.xmlId = template.xmlId;
  return copy;
}

/// The voice number to store on a new note or chord written in [voice]:
/// voice 1 stays unmarked, as the importers write it.
int? storedVoice(int voice) => voice <= 1 ? null : voice;
