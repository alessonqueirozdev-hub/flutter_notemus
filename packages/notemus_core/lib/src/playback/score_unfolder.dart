// Unfolding a score into the order it is played: repeats, first and second
// endings, D.C., D.S., Fine, To Coda and Coda.
//
// `MidiMapper` on its own expands repeat barlines and voltas, but it does not
// follow navigation marks (D.C./D.S./Coda/Fine). This walks the bars once,
// the way a player reads them, and returns a linear score with no repeat
// barlines, voltas or jumps left in it, so the mapper plays it bar for bar.
// `MidiGenerationOptions.followJumps` runs it inside the mapper and maps the
// bars back to the written ones.

import '../../core/core.dart';

/// One bar as played: the bar's index in its staff and which pass of a
/// repeat it belongs to (1 on the first time through).
class PlayedBar {
  const PlayedBar(this.measureIndex, this.pass);

  /// Zero-based index of the bar in the written score.
  final int measureIndex;

  /// 1 on the first pass through a repeat, 2 on the second, ...
  final int pass;

  @override
  bool operator ==(Object other) =>
      other is PlayedBar &&
      other.measureIndex == measureIndex &&
      other.pass == pass;

  @override
  int get hashCode => Object.hash(measureIndex, pass);

  @override
  String toString() => '$measureIndex/$pass';
}

/// A score in playing order.
class UnfoldedScore {
  UnfoldedScore(this.score, this.bars, this.warnings);

  /// One bar per played bar, with no repeats or jumps left to take.
  final Score score;

  /// For each bar of [score], the written bar it plays.
  final List<PlayedBar> bars;

  /// What could not be followed (a D.S. with no segno, a capped repeat).
  final List<String> warnings;
}

/// Plays [score] through its repeats, endings and jumps.
///
/// Conventions, the ones MuseScore and most players use:
/// * a repeat with no count plays twice, or as many times as its endings
///   number (endings `1.`, `2.`, `3.` make three passes);
/// * after a D.C. or D.S. jump, repeats are not taken again and only the
///   last ending of each set is played;
/// * a plain D.C./D.S. stops at Fine when the score has one, else takes the
///   coda when it has a To Coda, else plays to the end;
/// * "To Coda" is a `RepeatType.toCoda` mark; a score without one but with
///   two coda signs jumps from the first sign to the last.
UnfoldedScore unfoldScore(
  Score score, {
  int defaultRepeatTimes = 2,
  int maxRepeatCycles = 16,
}) {
  final staves = score.allStaves;
  final warnings = <String>[];
  final count = staves.fold<int>(
    0,
    (max, staff) => staff.measures.length > max ? staff.measures.length : max,
  );
  final bars = playOrder(
    [for (var i = 0; i < count; i++) BarMarks.of(staves, i)],
    defaultRepeatTimes: defaultRepeatTimes,
    maxRepeatCycles: maxRepeatCycles,
    warnings: warnings,
  );

  final groups = <StaffGroup>[
    for (final group in score.staffGroups)
      StaffGroup(
        staves: [for (final staff in group.staves) _unfoldStaff(staff, bars)],
        bracket: group.bracket,
        name: group.name,
        abbreviation: group.abbreviation,
        connectBarlines: group.connectBarlines,
        customSpacing: group.customSpacing,
        showNameOnAllSystems: group.showNameOnAllSystems,
      ),
  ];
  return UnfoldedScore(score.copyWith(staffGroups: groups), bars, warnings);
}

/// The playing order of bars described by [marks], one entry per written bar.
List<PlayedBar> playOrder(
  List<BarMarks> marks, {
  int defaultRepeatTimes = 2,
  int maxRepeatCycles = 16,
  List<String>? warnings,
}) {
  final n = marks.length;
  if (n == 0) return const <PlayedBar>[];
  final lastEnding = _lastEndingOfRun(marks);
  final segnos = [
    for (var i = 0; i < n; i++)
      if (marks[i].segno) i,
  ];
  final codas = [
    for (var i = 0; i < n; i++)
      if (marks[i].coda) i,
  ];
  final hasToCoda = marks.any((m) => m.toCoda);
  final hasFine = marks.any((m) => m.fine);

  final order = <PlayedBar>[];
  var i = 0;
  var repeatStart = 0;
  var pass = 1;
  var returning = false; // just jumped back to repeatStart
  var sectionClosed = false; // a repeat finished; endings may follow
  var afterJump = false;
  _JumpEnd? jumpEnd;
  final usedJumps = <int>{};
  final capped = <int>{};
  final limit = n * (maxRepeatCycles + 2) * 4 + 64;

  while (i < n) {
    if (order.length > limit) {
      warnings?.add('Playback order cut after $limit bars (a loop?).');
      break;
    }
    final m = marks[i];
    final pastEndings = !returning && i > 0 && marks[i - 1].voltas.isNotEmpty;
    if (m.voltas.isEmpty && (sectionClosed || pastEndings)) {
      // Past a finished repeat or its endings: a new section begins.
      sectionClosed = false;
      pass = 1;
      repeatStart = i;
    }
    if (m.repeatStart && !returning) {
      repeatStart = i;
      pass = 1;
      sectionClosed = false;
    }
    returning = false;

    if (m.voltas.isNotEmpty) {
      final plays = afterJump
          ? m.voltas.contains(lastEnding[i])
          : m.voltas.contains(pass);
      if (!plays) {
        i++;
        continue;
      }
    }

    order.add(PlayedBar(i, afterJump ? 1 : pass));

    if (m.repeatEnd && !afterJump) {
      var times =
          m.repeatTimes ??
          (m.voltas.isNotEmpty && lastEnding[i] > defaultRepeatTimes
              ? lastEnding[i]
              : defaultRepeatTimes);
      if (times > maxRepeatCycles) {
        if (capped.add(i)) {
          warnings?.add(
            'Repeat ending in bar ${i + 1} capped at $maxRepeatCycles passes.',
          );
        }
        times = maxRepeatCycles;
      }
      if (pass < times) {
        pass++;
        i = repeatStart;
        returning = true;
        continue;
      }
      sectionClosed = true;
    }

    if (afterJump) {
      if (jumpEnd == _JumpEnd.fine && m.fine) break;
      if (jumpEnd == _JumpEnd.coda) {
        final target = _codaTarget(i, m, marks, codas, hasToCoda);
        if (target == _noJump) {
          // Not a To Coda point.
        } else if (target == null) {
          warnings?.add('To Coda in bar ${i + 1} has no coda to go to.');
          break;
        } else {
          jumpEnd = null; // the coda plays to the end
          i = target;
          continue;
        }
      }
    }

    final jump = m._jump;
    if (jump != null && !afterJump && usedJumps.add(i)) {
      int target;
      if (jump.fromSegno) {
        final before = segnos.where((s) => s <= i);
        if (before.isNotEmpty) {
          target = before.last;
        } else if (segnos.isNotEmpty) {
          target = segnos.first;
        } else {
          warnings?.add(
            'D.S. in bar ${i + 1} but the score has no segno; '
            'playing it as D.C.',
          );
          target = 0;
        }
      } else {
        target = 0;
      }
      jumpEnd =
          jump.end ??
          (hasFine
              ? _JumpEnd.fine
              : (hasToCoda || codas.length >= 2 ? _JumpEnd.coda : null));
      afterJump = true;
      sectionClosed = false;
      pass = 1;
      repeatStart = target;
      i = target;
      continue;
    }
    i++;
  }
  return order;
}

/// Sentinel: the bar is not a To Coda point.
const int _noJump = -1;

/// Where a To Coda in bar [i] leads: the next coda sign, null when there is
/// none, or [_noJump] when bar [i] is not a To Coda point.
int? _codaTarget(
  int i,
  BarMarks m,
  List<BarMarks> marks,
  List<int> codas,
  bool hasToCoda,
) {
  if (hasToCoda) {
    if (!m.toCoda) return _noJump;
    for (final c in codas) {
      if (c > i) return c;
    }
    return null;
  }
  // No "To Coda" text: the first of two coda signs marks the jump.
  if (codas.length >= 2 && i == codas.first) return codas.last;
  return _noJump;
}

/// For every bar with endings, the highest ending number of the run of
/// consecutive bars with endings it belongs to.
List<int> _lastEndingOfRun(List<BarMarks> marks) {
  final result = List<int>.filled(marks.length, 0);
  var i = 0;
  while (i < marks.length) {
    if (marks[i].voltas.isEmpty) {
      i++;
      continue;
    }
    var j = i;
    var max = 0;
    while (j < marks.length && marks[j].voltas.isNotEmpty) {
      for (final v in marks[j].voltas) {
        if (v > max) max = v;
      }
      j++;
    }
    for (var k = i; k < j; k++) {
      result[k] = max;
    }
    i = j;
  }
  return result;
}

enum _JumpEnd { fine, coda }

class _Jump {
  const _Jump({required this.fromSegno, this.end});

  final bool fromSegno;

  /// Null for a plain D.C./D.S., whose end depends on the score.
  final _JumpEnd? end;
}

/// The navigation marks of one bar, merged over every staff.
class BarMarks {
  BarMarks({
    this.repeatStart = false,
    this.repeatEnd = false,
    this.repeatTimes,
    Set<int>? voltas,
    this.segno = false,
    this.coda = false,
    this.toCoda = false,
    this.fine = false,
    this.jumpType,
  }) : voltas = voltas ?? <int>{};

  bool repeatStart;
  bool repeatEnd;
  int? repeatTimes;

  /// Ending numbers this bar belongs to (`1.`, `2.`, `1.-3.`).
  final Set<int> voltas;
  bool segno;
  bool coda;
  bool toCoda;
  bool fine;

  /// A D.C. or D.S. variant at the end of the bar.
  RepeatType? jumpType;

  _Jump? get _jump => switch (jumpType) {
    RepeatType.daCapo => const _Jump(fromSegno: false),
    RepeatType.daCapoAlFine => const _Jump(
      fromSegno: false,
      end: _JumpEnd.fine,
    ),
    RepeatType.daCapoAlCoda => const _Jump(
      fromSegno: false,
      end: _JumpEnd.coda,
    ),
    RepeatType.dalSegno => const _Jump(fromSegno: true),
    RepeatType.dalSegnoAlFine => const _Jump(
      fromSegno: true,
      end: _JumpEnd.fine,
    ),
    RepeatType.dalSegnoAlCoda => const _Jump(
      fromSegno: true,
      end: _JumpEnd.coda,
    ),
    _ => null,
  };

  static BarMarks of(List<Staff> staves, int index) {
    final marks = BarMarks();
    for (final staff in staves) {
      if (index >= staff.measures.length) continue;
      for (final element in staff.measures[index].allElements) {
        marks._read(element);
      }
    }
    return marks;
  }

  void _read(MusicalElement element) {
    if (element is Barline) {
      switch (element.type) {
        case BarlineType.repeatForward:
          repeatStart = true;
        case BarlineType.repeatBackward:
          repeatEnd = true;
          repeatTimes ??= element.repeatTimes;
        case BarlineType.repeatBoth:
          repeatStart = true;
          repeatEnd = true;
          repeatTimes ??= element.repeatTimes;
        default:
          break;
      }
    } else if (element is VoltaBracket) {
      voltas.addAll(voltaNumbers(element));
    } else if (element is RepeatMark) {
      switch (element.type) {
        case RepeatType.start:
          repeatStart = true;
        case RepeatType.end:
          repeatEnd = true;
          repeatTimes ??= element.times;
        case RepeatType.segno:
        case RepeatType.segnoSquare:
          segno = true;
        case RepeatType.coda:
        case RepeatType.codaSquare:
          coda = true;
        case RepeatType.toCoda:
          toCoda = true;
        case RepeatType.fine:
          fine = true;
        case RepeatType.daCapo:
        case RepeatType.daCapoAlFine:
        case RepeatType.daCapoAlCoda:
        case RepeatType.dalSegno:
        case RepeatType.dalSegnoAlFine:
        case RepeatType.dalSegnoAlCoda:
          jumpType ??= element.type;
        default:
          break;
      }
    }
  }
}

/// The ending numbers of [volta]: its number, plus every number its label
/// names (`1, 2` or a range `1-3`), read as `MidiMapper` reads them.
Set<int> voltaNumbers(VoltaBracket volta) {
  final result = <int>{volta.number};
  final label = volta.label;
  if (label == null || label.trim().isEmpty) return result;
  final numbers = [
    for (final m in RegExp(r'\d+').allMatches(label)) int.parse(m.group(0)!),
  ];
  if (numbers.isEmpty) return result;
  if (label.contains('-') && numbers.length >= 2) {
    final lo = numbers.reduce((a, b) => a < b ? a : b);
    final hi = numbers.reduce((a, b) => a > b ? a : b);
    for (var v = lo; v <= hi; v++) {
      result.add(v);
    }
  } else {
    result.addAll(numbers);
  }
  return result;
}

Staff _unfoldStaff(Staff staff, List<PlayedBar> bars) => Staff(
  measures: [
    for (final bar in bars)
      if (bar.measureIndex < staff.measures.length)
        _playbackCopy(staff.measures[bar.measureIndex]),
  ],
  lineCount: staff.lineCount,
  name: staff.name,
  abbreviation: staff.abbreviation,
  transposition: staff.transposition,
  tabTuning: staff.tabTuning,
  capo: staff.capo,
);

/// A copy of [measure] without its repeat barlines, endings and jumps, which
/// the unfolding has already applied. Notes and the other elements are
/// shared, not copied.
Measure _playbackCopy(Measure measure) {
  final Measure copy;
  if (measure is MultiVoiceMeasure) {
    final multi = MultiVoiceMeasure();
    for (final voice in measure.sortedVoices) {
      multi.addVoice(voice);
    }
    copy = multi;
  } else {
    copy = Measure();
  }
  copy
    ..autoBeaming = measure.autoBeaming
    ..beamingMode = measure.beamingMode
    ..manualBeamGroups = measure.manualBeamGroups
    ..inheritedTimeSignature = measure.inheritedTimeSignature
    ..number = measure.number
    ..isImplicit = measure.isImplicit
    ..isIrregular = measure.isIrregular;
  copy.elements.addAll(measure.elements.where(_keepForPlayback));
  return copy;
}

bool _keepForPlayback(MusicalElement element) {
  if (element is VoltaBracket) return false;
  if (element is Barline) {
    return element.type != BarlineType.repeatForward &&
        element.type != BarlineType.repeatBackward &&
        element.type != BarlineType.repeatBoth;
  }
  if (element is RepeatMark) {
    return switch (element.type) {
      RepeatType.start ||
      RepeatType.end ||
      RepeatType.segno ||
      RepeatType.segnoSquare ||
      RepeatType.coda ||
      RepeatType.codaSquare ||
      RepeatType.toCoda ||
      RepeatType.fine ||
      RepeatType.daCapo ||
      RepeatType.daCapoAlFine ||
      RepeatType.daCapoAlCoda ||
      RepeatType.dalSegno ||
      RepeatType.dalSegnoAlFine ||
      RepeatType.dalSegnoAlCoda => false,
      _ => true,
    };
  }
  return true;
}
