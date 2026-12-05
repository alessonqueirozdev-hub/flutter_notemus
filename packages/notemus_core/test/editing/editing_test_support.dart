// Shared builders and invariant checks for the editing tests.

import 'package:notemus_core/notemus_core.dart';
import 'package:notemus_core/src/editing/staff_voices.dart';
import 'package:notemus_core/src/editing/voice_content.dart';

/// A staff in [numerator]/[denominator] with [measures] bars, each a single
/// rest filling the bar (the first bar also holds a treble clef and the
/// meter).
Staff restStaff({
  int measures = 4,
  int numerator = 4,
  int denominator = 4,
  ClefType clef = ClefType.treble,
  int key = 0,
}) {
  final staff = Staff();
  for (var i = 0; i < measures; i++) {
    final m = Measure();
    if (i == 0) {
      m.elements.add(Clef(clefType: clef));
      if (key != 0) m.elements.add(KeySignature(key));
      m.elements.add(
        TimeSignature(numerator: numerator, denominator: denominator),
      );
    }
    for (final d in DurationMath.decompose(ScoreTime(numerator, denominator))) {
      m.elements.add(Rest(duration: d));
    }
    staff.add(m);
  }
  return staff;
}

/// A session over [restStaff].
EditSession restSession({
  int measures = 4,
  int numerator = 4,
  int denominator = 4,
  int key = 0,
  ClefType clef = ClefType.treble,
}) => EditSession.forStaff(
  restStaff(
    measures: measures,
    numerator: numerator,
    denominator: denominator,
    key: key,
    clef: clef,
  ),
);

/// Short text for a voice's timed content: `C4/4 D4/8. r/2 [3:2 E4/8 r/8 r/8]`.
String describeVoice(
  EditSession s,
  int measure, {
  int staff = 0,
  int voice = 1,
}) {
  final mv = StaffVoices(
    s.staves[staff],
  ).voice(measure, voice, forWrite: false);
  String d(MusicDuration x) => '${_den(x.type)}${'.' * x.dots}';
  String leaf(MusicalElement e) {
    String tie(Note n) => switch (n.tie) {
      TieType.start => '~',
      TieType.inner => '~~',
      TieType.end => '^',
      null => '',
    };
    return switch (e) {
      Note n =>
        '${n.isGraceNote ? 'g' : ''}${n.pitch.step}${_acc(n.pitch.alter)}${n.pitch.octave}/${d(n.duration)}${tie(n)}',
      Chord c =>
        '<${c.notes.map((n) => '${n.pitch.step}${_acc(n.pitch.alter)}${n.pitch.octave}${tie(n)}').join(' ')}>/${d(c.duration)}',
      Rest r => 'r/${d(r.duration)}',
      _ => e.runtimeType.toString(),
    };
  }

  String items(List<VoiceItem> list) {
    final parts = <String>[];
    for (final item in list) {
      for (final g in item.graces) {
        parts.add(leaf(g));
      }
      switch (item) {
        case VoiceLeaf l:
          parts.add(leaf(l.element));
        case VoiceTupletGroup g:
          parts.add(
            '[${g.template.actualNotes}:${g.template.normalNotes} ${items(g.children)}]',
          );
      }
    }
    return parts.join(' ');
  }

  return items(mv.items);
}

/// The exact length of voice [voice] of [measure].
ScoreTime voiceLength(
  EditSession s,
  int measure, {
  int staff = 0,
  int voice = 1,
}) => StaffVoices(
  s.staves[staff],
).voice(measure, voice, forWrite: false).contentLength;

/// Problems with bar lengths: every metered, non-pickup bar must hold
/// exactly its meter in voice 1, and in other voices either nothing or
/// exactly the meter. Also checks all staves have the same number of bars.
List<String> barProblems(EditSession s) {
  final problems = <String>[];
  final counts = s.staves.map((st) => st.measures.length).toSet();
  if (counts.length > 1) {
    problems.add('staves have different bar counts: $counts');
  }
  for (var st = 0; st < s.staves.length; st++) {
    final sv = StaffVoices(s.staves[st]);
    for (var m = 0; m < sv.measureCount; m++) {
      final cap = sv.capacityOf(m);
      if (cap == null) continue;
      for (final v in sv.voicesIn(m)) {
        final len = sv.voice(m, v, forWrite: false).contentLength;
        if (v == 1 && len != cap) {
          problems.add('staff $st bar $m voice 1 holds $len, meter $cap');
        }
        if (v != 1 && !len.isZero && len != cap) {
          problems.add('staff $st bar $m voice $v holds $len, meter $cap');
        }
      }
    }
  }
  return problems;
}

/// Ties that do not join two notes of the same pitch.
List<String> tieProblems(EditSession s) {
  final problems = <String>[];
  for (var st = 0; st < s.staves.length; st++) {
    final sv = StaffVoices(s.staves[st]);
    final voices = <int>{};
    for (var m = 0; m < sv.measureCount; m++) {
      voices.addAll(sv.voicesIn(m));
    }
    for (final v in voices) {
      final seq = <List<Note>>[];
      for (var m = 0; m < sv.measureCount; m++) {
        final mv = sv.voice(m, v, forWrite: false);
        if (mv.items.isEmpty) seq.add(const []);
        for (final item in mv.items) {
          final leaves = switch (item) {
            VoiceLeaf l => [l],
            VoiceTupletGroup g => g.children,
          };
          for (final l in leaves) {
            seq.add(l.notes);
          }
        }
      }
      for (var i = 0; i < seq.length; i++) {
        for (final n in seq[i]) {
          final midi = PitchMath.midiOf(n.pitch);
          final outOf = n.tie == TieType.start || n.tie == TieType.inner;
          final into = n.tie == TieType.end || n.tie == TieType.inner;
          if (outOf &&
              (i + 1 >= seq.length ||
                  !seq[i + 1].any((x) => PitchMath.midiOf(x.pitch) == midi))) {
            problems.add(
              'staff $st voice $v event $i: dangling tie out of ${n.pitch}',
            );
          }
          if (into &&
              (i == 0 ||
                  !seq[i - 1].any(
                    (x) =>
                        PitchMath.midiOf(x.pitch) == midi &&
                        (x.tie == TieType.start || x.tie == TieType.inner),
                  ))) {
            problems.add(
              'staff $st voice $v event $i: tie into ${n.pitch} from nothing',
            );
          }
        }
      }
    }
  }
  return problems;
}

/// A fingerprint of the score that changes if any list, measure or element
/// is replaced: identities plus a readable dump.
String fingerprint(Score score) {
  final b = StringBuffer();
  for (final staff in score.allStaves) {
    b.write('S${identityHashCode(staff)}[');
    for (final m in staff.measures) {
      b.write(
        'M${identityHashCode(m)}:${m.runtimeType}:${m.number}:${m.isImplicit}(',
      );
      for (final e in m.elements) {
        b.write('${identityHashCode(e)},');
      }
      if (m is MultiVoiceMeasure) {
        for (final v in m.sortedVoices) {
          b.write('V${v.number}:${identityHashCode(v)}(');
          for (final e in v.elements) {
            b.write('${identityHashCode(e)},');
          }
          b.write(')');
        }
      }
      b.write(')');
    }
    b.write(']');
  }
  return b.toString();
}

String _acc(double alter) => switch (alter) {
  1.0 => '#',
  -1.0 => 'b',
  2.0 => '##',
  -2.0 => 'bb',
  _ => '',
};

int _den(DurationType t) => (1 / t.value).round();
