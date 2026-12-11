// Chord symbols are drawn above the staff as floating marks: clear of the
// notes, on one line per system, spelled with SMuFL csym glyphs, and with
// their chord diagram when they carry one (doc/engraving/placement.md).

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_notemus/flutter_notemus.dart' as n show Duration;
import 'package:notemus_core/notemus_core.dart' show Rect2D;

import '../golden/_harness.dart';

Note _note(
  String step,
  int octave, {
  DurationType duration = DurationType.quarter,
}) => Note(
  pitch: Pitch(step: step, octave: octave),
  duration: n.Duration(duration),
);

Staff _leadSheet({bool diagrams = false}) {
  ChordSymbol cs(String t, String frets) => ChordSymbol.parse(
    t,
    chordShape: diagrams ? ChordShape.parse(frets, name: t) : null,
  );
  final staff = Staff();
  staff.add(
    Measure()
      ..elements.addAll([
        Clef(clefType: ClefType.treble),
        TimeSignature(numerator: 4, denominator: 4),
        cs('Bbmaj7', 'x13231'),
        _note('B', 5),
        cs('Gm7', '353333'),
        _note('D', 5),
        cs('C7(b9,#11)', 'x3234x'),
        _note('A', 4),
        cs('F#m7b5/C', 'x3423x'),
        _note('C', 4),
      ]),
  );
  staff.add(
    Measure()
      ..elements.addAll([
        ChordSymbol.parse('F'),
        _note('F', 4, duration: DurationType.half),
        ChordSymbol.noChord(),
        _note('A', 5, duration: DurationType.half),
        Barline(type: BarlineType.final_),
      ]),
  );
  return staff;
}

Future<List<DlItem>> _record(
  Staff staff, {
  ChordSymbolStyle style = const ChordSymbolStyle(),
}) async {
  final list = await ScoreSvgExporter(
    metadata: SmuflMetadata(),
    theme: MusicScoreTheme(chordSymbols: style),
  ).recordStaff(staff, width: 1100, staffSpace: 12);
  return list.items;
}

bool _overlap(Rect2D a, Rect2D b, {double slack = 0.5}) =>
    a.left < b.right - slack &&
    b.left < a.right - slack &&
    a.top < b.bottom - slack &&
    b.top < a.bottom - slack;

const _ink = {
  DlCategory.notehead,
  DlCategory.stem,
  DlCategory.flag,
  DlCategory.beam,
  DlCategory.ledgerLine,
  DlCategory.accidental,
  DlCategory.slur,
  DlCategory.staffLine,
  DlCategory.clefkey,
};

/// The chord symbols' items, grouped by the element they belong to.
Map<Object, List<DlItem>> _symbols(List<DlItem> items) {
  final out = <Object, List<DlItem>>{};
  for (final i in items.where((i) => i.category == DlCategory.chordSymbol)) {
    final owner = i.ownerOfKind({'chordSymbol'});
    if (owner == null) continue;
    (out[owner.id] ??= []).add(i);
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadNotemusFonts);

  test(
    'every chord symbol is drawn, clear of the notes and the staff',
    () async {
      final items = await _record(_leadSheet());
      final symbols = _symbols(items);
      expect(symbols, hasLength(6));
      final ink = items.where((i) => _ink.contains(i.category)).toList();
      for (final s in symbols.values) {
        for (final piece in s) {
          for (final o in ink) {
            final a = piece.bounds, b = o.bounds;
            if (a == null || b == null) continue;
            expect(_overlap(a, b), isFalse, reason: '$piece x $o');
          }
        }
      }
    },
  );

  test('accidentals and signs are SMuFL csym glyphs', () async {
    final items = await _record(_leadSheet());
    final glyphs = {
      for (final i in items)
        if (i.category == DlCategory.chordSymbol && i.glyphName != null)
          i.glyphName!,
    };
    expect(glyphs, containsAll(['csymAccidentalFlat', 'csymAccidentalSharp']));
    final jazz = await _record(
      _leadSheet(),
      style: const ChordSymbolStyle.jazz(),
    );
    final jazzGlyphs = {
      for (final i in jazz)
        if (i.category == DlCategory.chordSymbol && i.glyphName != null)
          i.glyphName!,
    };
    expect(
      jazzGlyphs,
      containsAll(['csymMajorSeventh', 'csymMinor', 'csymHalfDiminished']),
    );
  });

  test('the symbols of a system share one baseline', () async {
    final items = await _record(_leadSheet());
    // The root letter is the first text of each symbol: its bottom is the
    // baseline (the roots here have no descender).
    final bottoms = <double>{};
    for (final s in _symbols(items).values) {
      final root = s.firstWhere((i) => i.command is DlText);
      bottoms.add((root.command as DlText).origin.dy.roundToDouble());
    }
    expect(bottoms, hasLength(1), reason: '$bottoms');
  });

  test('chord diagrams are drawn over their symbols, clear of them', () async {
    final items = await _record(_leadSheet(diagrams: true));
    final symbols = _symbols(items);
    expect(symbols, hasLength(6));
    var diagrams = 0;
    for (final s in symbols.values) {
      final lines = s.where(
        (i) => i.command is! DlText && i.command is! DlGlyph,
      );
      if (lines.isNotEmpty) diagrams++;
    }
    expect(diagrams, 4);
    final ink = items.where((i) => _ink.contains(i.category)).toList();
    for (final s in symbols.values) {
      for (final piece in s) {
        for (final o in ink) {
          final a = piece.bounds, b = o.bounds;
          if (a == null || b == null) continue;
          expect(_overlap(a, b), isFalse, reason: '$piece x $o');
        }
      }
    }
  });
}
