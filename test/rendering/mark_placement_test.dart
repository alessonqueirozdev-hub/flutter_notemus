// Dynamics, hairpins, text and lyrics are placed against the staff's real ink
// (doc/engraving/placement.md). These tests record a score into a display
// list, whose element map says what every piece of ink is, and check that the
// floating marks stay off the notes.

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_notemus/flutter_notemus.dart' as n show Duration;
import 'package:notemus_core/notemus_core.dart' show Rect2D;

import '../golden/_harness.dart';

Note _note(
  String step,
  int octave, {
  DurationType duration = DurationType.quarter,
  Dynamic? dynamic,
  List<Syllable>? syllables,
}) => Note(
  pitch: Pitch(step: step, octave: octave),
  duration: n.Duration(duration),
  dynamicElement: dynamic,
  syllables: syllables,
);

Measure _measure(List<MusicalElement> elements) {
  final m = Measure();
  for (final e in elements) {
    m.add(e);
  }
  return m;
}

/// Low notes on ledger lines carrying dynamics and a hairpin, expression and
/// tempo text above, and a hidden tempo.
Staff _lowPassage() {
  final staff = Staff();
  staff.add(
    _measure([
      Clef(clefType: ClefType.treble),
      TimeSignature(numerator: 4, denominator: 4),
      TempoMark(beatUnit: DurationType.quarter, bpm: 60, text: 'Lento'),
      TempoMark(beatUnit: DurationType.quarter, bpm: 200, visible: false),
      MusicText(text: 'dolce', type: TextType.expression),
      _note('A', 3, dynamic: Dynamic(type: DynamicType.p)),
      _note('G', 3),
      Dynamic(type: DynamicType.crescendo, isHairpin: true),
      _note('F', 3),
      _note('A', 3),
    ]),
  );
  staff.add(
    _measure([
      _note('E', 3, dynamic: Dynamic(type: DynamicType.f)),
      _note('C', 4),
      _note('A', 3),
      _note('B', 3, dynamic: Dynamic(type: DynamicType.mp)),
      Barline(type: BarlineType.final_),
    ]),
  );
  return staff;
}

/// A sung line whose notes dip below the staff.
Staff _sungPassage() {
  final staff = Staff();
  const words = ['Ich', 'sah', 'den', 'Lenz', 'ein', 'mal', 'er', 'blüh\'n'];
  const pitches = [
    ('C', 4),
    ('A', 3),
    ('G', 3),
    ('B', 3),
    ('D', 4),
    ('A', 3),
    ('C', 4),
    ('E', 4),
  ];
  for (var bar = 0; bar < 2; bar++) {
    staff.add(
      _measure([
        if (bar == 0) Clef(clefType: ClefType.treble),
        if (bar == 0) TimeSignature(numerator: 4, denominator: 4),
        for (var i = 0; i < 4; i++)
          _note(
            pitches[bar * 4 + i].$1,
            pitches[bar * 4 + i].$2,
            dynamic: i == 0 && bar == 0 ? Dynamic(type: DynamicType.p) : null,
            syllables: [
              Syllable(text: words[bar * 4 + i]),
              Syllable(text: 'la'),
            ],
          ),
      ]),
    );
  }
  return staff;
}

Future<List<DlItem>> _record(
  Staff staff, {
  MarkPlacementStyle style = const MarkPlacementStyle(),
}) async {
  final list = await ScoreSvgExporter(
    metadata: SmuflMetadata(),
    theme: MusicScoreTheme(markPlacement: style),
  ).recordStaff(staff, width: 900, staffSpace: 12);
  return list.items;
}

bool _overlap(Rect2D a, Rect2D b, {double slack = 0.5}) =>
    a.left < b.right - slack &&
    b.left < a.right - slack &&
    a.top < b.bottom - slack &&
    b.top < a.bottom - slack;

const _notes = {
  DlCategory.notehead,
  DlCategory.stem,
  DlCategory.flag,
  DlCategory.beam,
  DlCategory.ledgerLine,
  DlCategory.accidental,
  DlCategory.slur,
};

/// Pairs of (mark, note ink) whose boxes overlap.
List<String> _hits(List<DlItem> items, Set<DlCategory> marks) {
  final ink = items.where((i) => _notes.contains(i.category)).toList();
  final out = <String>[];
  for (final m in items.where((i) => marks.contains(i.category))) {
    final mb = m.bounds;
    if (mb == null) continue;
    for (final o in ink) {
      final ob = o.bounds;
      if (ob != null && _overlap(mb, ob)) out.add('$m x $o');
    }
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadNotemusFonts);

  test('dynamics and hairpins clear notes on ledger lines', () async {
    final items = await _record(_lowPassage());
    expect(items.where((i) => i.category == DlCategory.dynamic), isNotEmpty);
    expect(_hits(items, {DlCategory.dynamic}), isEmpty);
  });

  test('the same passage collides when placement is turned off', () async {
    // Proves the first test measures something: the nominal line is inside
    // the ledger-line notes.
    final items = await _record(
      _lowPassage(),
      style: const MarkPlacementStyle(enabled: false),
    );
    expect(_hits(items, {DlCategory.dynamic}), isNotEmpty);
  });

  test('neighbouring dynamics and the hairpin share one line', () async {
    final items = await _record(_lowPassage());
    final dynamics = items
        .where((i) => i.category == DlCategory.dynamic)
        .map((i) => i.ownerOfKind({'dynamic'}))
        .whereType<DlElement>()
        .toSet();
    expect(dynamics.length, greaterThanOrEqualTo(4));
    // The hairpin and the f that closes it form one run: their boxes cross
    // one common y. (The p, two notes before the hairpin starts, and the mp,
    // three notes after the f, are more than the alignment gap away and may
    // keep lines of their own.)
    Rect2D? boxOf(bool Function(Dynamic) which) {
      Rect2D? out;
      for (final i in items) {
        final owner = i.ownerOfKind({'dynamic'});
        final source = owner?.source;
        final b = i.bounds;
        if (source is! Dynamic || b == null || !which(source)) continue;
        out = out == null
            ? b
            : Rect2D.fromLTRB(
                out.left < b.left ? out.left : b.left,
                out.top < b.top ? out.top : b.top,
                out.right > b.right ? out.right : b.right,
                out.bottom > b.bottom ? out.bottom : b.bottom,
              );
      }
      return out;
    }

    final run = [
      boxOf((d) => d.isHairpin),
      boxOf((d) => d.type == DynamicType.f),
    ];
    expect(run, everyElement(isNotNull));
    final top = run.map((b) => b!.top).reduce((a, b) => a > b ? a : b);
    final bottom = run.map((b) => b!.bottom).reduce((a, b) => a < b ? a : b);
    expect(top, lessThan(bottom), reason: 'hairpin and f share a line');
  });

  test('text above the staff clears the notes and stacks', () async {
    final items = await _record(_lowPassage());
    final text = items.where((i) => i.category == DlCategory.text).toList();
    expect(text, isNotEmpty);
    expect(_hits(items, {DlCategory.text}), isEmpty);
    // "dolce" and "Lento (q = 60)" start at the same note: stacked, not
    // printed through each other.
    final owners = <String, Rect2D>{};
    for (final t in text) {
      final owner = t.ownerOfKind({'text', 'tempo'});
      final b = t.bounds;
      if (owner == null || b == null) continue;
      owners.update(
        owner.id,
        (r) => Rect2D.fromLTRB(
          r.left < b.left ? r.left : b.left,
          r.top < b.top ? r.top : b.top,
          r.right > b.right ? r.right : b.right,
          r.bottom > b.bottom ? r.bottom : b.bottom,
        ),
        ifAbsent: () => b,
      );
    }
    final rects = owners.values.toList();
    expect(rects.length, 2, reason: 'the hidden tempo draws nothing');
    expect(_overlap(rects[0], rects[1], slack: 0), isFalse);
  });

  test('a hidden tempo is not drawn', () async {
    final items = await _record(_lowPassage());
    final drawn = items
        .map((i) => i.ownerOfKind({'tempo'}))
        .whereType<DlElement>()
        .where((e) => (e.source as TempoMark?)?.visible == false);
    expect(drawn, isEmpty);
  });

  test('lyrics form straight lines below the notes; dynamics go above a '
      'sung staff', () async {
    final items = await _record(_sungPassage());
    final lyrics = items.where((i) => i.category == DlCategory.lyric).toList();
    expect(lyrics, isNotEmpty);
    expect(_hits(items, {DlCategory.lyric}), isEmpty);
    // Verse 1 syllables share their vertical centre.
    final verse1 = lyrics
        .where((i) => i.ownerOfKind({'lyric'})?.data['verse'] == '1')
        .map((i) => i.bounds!)
        .toList();
    expect(verse1.length, 8);
    final centres = verse1.map((b) => (b.top + b.bottom) / 2).toList();
    for (final c in centres) {
      expect(c, closeTo(centres.first, 2.0));
    }
    // The dynamic of a sung staff with no placement of its own is above it.
    final dynamic = items.firstWhere((i) => i.category == DlCategory.dynamic);
    final firstLyric = verse1.first;
    expect(dynamic.bounds!.bottom, lessThan(firstLyric.top));
    final heads = items.where((i) => i.category == DlCategory.notehead);
    final highest = heads
        .map((i) => i.bounds!.top)
        .reduce((a, b) => a < b ? a : b);
    expect(dynamic.bounds!.bottom, lessThan(highest));
  });

  test('lyrics can be kept directly under the staff', () async {
    final staff = _sungPassage();
    final below = await _record(
      staff,
      style: const MarkPlacementStyle(dynamicsAboveVocalStaves: false),
    );
    final dyn = below.firstWhere((i) => i.category == DlCategory.dynamic);
    final lyric = below.firstWhere((i) => i.category == DlCategory.lyric);
    expect(
      dyn.bounds!.bottom,
      lessThanOrEqualTo(lyric.bounds!.top),
      reason: 'default: lyrics below the dynamics',
    );
    final above = await _record(
      staff,
      style: const MarkPlacementStyle(
        dynamicsAboveVocalStaves: false,
        lyricsBelowDynamics: false,
      ),
    );
    final dyn2 = above.firstWhere((i) => i.category == DlCategory.dynamic);
    final lyric2 = above.firstWhere((i) => i.category == DlCategory.lyric);
    expect(dyn2.bounds!.top, greaterThanOrEqualTo(lyric2.bounds!.bottom));
  });
}
