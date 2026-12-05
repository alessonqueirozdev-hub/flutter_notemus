// Positions in a score, references to its elements, and selections of them.

import '../../core/musical_element.dart';
import '../../core/note.dart';
import 'score_time.dart';

/// A rhythmic position: a staff, a measure and an offset into it.
///
/// [staff] counts the staves of the score from the top across all groups
/// (`Score.allStaves`), [measure] is an index into that staff's measures, and
/// [offset] is exact time from the start of the measure, in whole notes.
class ScorePoint implements Comparable<ScorePoint> {
  final int staff;
  final int measure;
  final ScoreTime offset;

  const ScorePoint(this.staff, this.measure, [this.offset = ScoreTime.zero]);

  /// The same position on another staff.
  ScorePoint onStaff(int staff) => ScorePoint(staff, measure, offset);

  /// Compares by measure, then offset, then staff.
  @override
  int compareTo(ScorePoint other) {
    final m = measure.compareTo(other.measure);
    if (m != 0) return m;
    final o = offset.compareTo(other.offset);
    if (o != 0) return o;
    return staff.compareTo(other.staff);
  }

  /// Whether this comes before [other] in time (staves ignored).
  bool isBefore(ScorePoint other) =>
      measure < other.measure ||
      (measure == other.measure && offset < other.offset);

  @override
  bool operator ==(Object other) =>
      other is ScorePoint &&
      other.staff == staff &&
      other.measure == measure &&
      other.offset == offset;

  @override
  int get hashCode => Object.hash(staff, measure, offset);

  @override
  String toString() => 'ScorePoint(staff $staff, bar $measure, +$offset)';
}

/// One element of the score, with where it is.
///
/// [element] is the model object itself (a [Note], `Rest`, `Chord`, …),
/// the same instance the layout positions and the hit tester returns. For a
/// note of a chord, [element] is the chord and [note] the note. Inside a
/// tuplet, [element] is the tuplet's child and [offset] its real onset in the
/// bar. A grace note has the onset of the note it leads to.
///
/// After an edit the element may have been replaced by a modified copy; the
/// position ([staff], [measure], [voice], [offset]) is what stays valid.
class ElementRef {
  final int staff;
  final int measure;
  final int voice;
  final ScoreTime offset;
  final MusicalElement element;

  /// The selected note of a chord, or null for the whole element.
  final Note? note;

  const ElementRef({
    required this.staff,
    required this.measure,
    required this.voice,
    required this.offset,
    required this.element,
    this.note,
  });

  /// Where the element starts.
  ScorePoint get point => ScorePoint(staff, measure, offset);

  /// The note this refers to: [note], or [element] if it is a note.
  Note? get targetNote => note ?? (element is Note ? element as Note : null);

  /// Whether this refers to a grace note.
  bool get isGrace => element is Note && (element as Note).isGraceNote;

  ElementRef copyWith({
    MusicalElement? element,
    Note? note,
    bool clearNote = false,
  }) => ElementRef(
    staff: staff,
    measure: measure,
    voice: voice,
    offset: offset,
    element: element ?? this.element,
    note: clearNote ? null : (note ?? this.note),
  );

  @override
  bool operator ==(Object other) =>
      other is ElementRef &&
      other.staff == staff &&
      other.measure == measure &&
      other.voice == voice &&
      other.offset == offset &&
      identical(other.element, element) &&
      identical(other.note, note);

  @override
  int get hashCode => Object.hash(
    staff,
    measure,
    voice,
    offset,
    identityHashCode(element),
    identityHashCode(note),
  );

  @override
  String toString() =>
      'ElementRef(${element.runtimeType} staff $staff, bar $measure, '
      'voice $voice, +$offset${note == null ? '' : ', note ${note!.pitch}'})';
}

/// What is selected in an editor.
sealed class EditSelection {
  const EditSelection();

  /// Whether nothing is selected.
  bool get isEmpty;
}

/// Nothing selected.
class EmptySelection extends EditSelection {
  const EmptySelection();

  @override
  bool get isEmpty => true;

  @override
  bool operator ==(Object other) => other is EmptySelection;

  @override
  int get hashCode => 0;
}

/// One element, or a list of elements that need not be contiguous
/// (Ctrl+click). The first is the primary one, which navigation moves from.
class ElementSelection extends EditSelection {
  final List<ElementRef> elements;

  ElementSelection(List<ElementRef> elements)
    : elements = List.unmodifiable(elements) {
    if (elements.isEmpty) {
      throw ArgumentError.value(elements, 'elements', 'must not be empty');
    }
  }

  /// A selection of one element.
  ElementSelection.single(ElementRef element) : this([element]);

  /// The primary element.
  ElementRef get primary => elements.first;

  /// The most recently added element.
  ElementRef get last => elements.last;

  @override
  bool get isEmpty => false;

  @override
  bool operator ==(Object other) =>
      other is ElementSelection &&
      other.elements.length == elements.length &&
      [
        for (var i = 0; i < elements.length; i++)
          other.elements[i] == elements[i],
      ].every((b) => b);

  @override
  int get hashCode => Object.hashAll(elements);

  @override
  String toString() => 'ElementSelection($elements)';
}

/// A contiguous block: staves [firstStaff] to [lastStaff], from [start]
/// (inclusive) to [end] (exclusive) in time.
///
/// A whole measure is `start = (m, 0)`, `end = (m + 1, 0)`. The staff fields
/// of [start] and [end] are ignored; [firstStaff] and [lastStaff] say which
/// staves are covered.
class RangeSelection extends EditSelection {
  final int firstStaff;
  final int lastStaff;
  final ScorePoint start;
  final ScorePoint end;

  /// The element the selection was extended from, kept so Shift+arrow keeps
  /// growing from the same side.
  final ScorePoint? anchor;

  const RangeSelection({
    required this.firstStaff,
    required this.lastStaff,
    required this.start,
    required this.end,
    this.anchor,
  });

  /// Whole measures [first] to [last] (inclusive) on staves [firstStaff] to
  /// [lastStaff].
  factory RangeSelection.measures(
    int first,
    int last, {
    int firstStaff = 0,
    int? lastStaff,
  }) => RangeSelection(
    firstStaff: firstStaff,
    lastStaff: lastStaff ?? firstStaff,
    start: ScorePoint(firstStaff, first),
    end: ScorePoint(firstStaff, last + 1),
  );

  /// Whether [staff] is covered.
  bool coversStaff(int staff) => staff >= firstStaff && staff <= lastStaff;

  /// The first measure touched.
  int get firstMeasure => start.measure;

  /// The last measure touched.
  int get lastMeasure => end.offset.isZero && end.measure > start.measure
      ? end.measure - 1
      : end.measure;

  @override
  bool get isEmpty => !start.isBefore(end);

  @override
  bool operator ==(Object other) =>
      other is RangeSelection &&
      other.firstStaff == firstStaff &&
      other.lastStaff == lastStaff &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(firstStaff, lastStaff, start, end);

  @override
  String toString() =>
      'RangeSelection(staves $firstStaff–$lastStaff, $start → $end)';
}
