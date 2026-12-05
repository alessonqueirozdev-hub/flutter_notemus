// Tablature rendering: staff geometry in GrandStaffPainter, taps on frets,
// MusicScore routing, the shared onset grid of notation + tab, and the
// LilyPond 71e-TabStaves fixture.

import 'dart:io';
import 'dart:ui' show PictureRecorder;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_notemus/flutter_notemus.dart' as fn show Duration;
import 'package:flutter_notemus/src/rendering/tab/tab_staff_renderer.dart';

import '../golden/_harness.dart' show loadNotemusFonts;
import '../golden/tab_corpus.dart';

void main() {
  late SmuflMetadata metadata;
  setUpAll(() async {
    await loadNotemusFonts();
    metadata = SmuflMetadata();
    await metadata.load();
  });

  const sp = 12.0;

  GrandStaffPainter painterFor(List<Staff> staves, {double width = 900}) =>
      GrandStaffPainter(
        staffGroup: StaffGroup(staves: staves),
        staffSpace: sp,
        metadata: metadata,
        theme: const MusicScoreTheme(),
        availableWidth: width,
      );

  group('GrandStaffPainter geometry', () {
    test('without tablature every staff sits i * staffGap down', () {
      final notation = notationForCombined();
      final p = painterFor([notation, notationForCombined()]);
      expect(p.staffOffset(0), 0.0);
      expect(p.staffOffset(1), p.staffGap);
      expect(p.systemBlockHeight, p.staffGap + sp * 10);
      expect(p.isTablatureStaff(0), isFalse);
    });

    test('a tab staff below notation is pushed down by its extra height', () {
      final notation = notationForCombined();
      final p = painterFor([notation, notation.toTablature()]);
      expect(p.isTablatureStaff(1), isTrue);
      expect(p.staffOffset(0), 0.0);
      expect(p.staffOffset(1), greaterThan(p.staffGap));
      expect(p.systemBlockHeight, greaterThan(p.staffGap + sp * 10));
    });

    test('a tab staff on top moves the whole system down', () {
      final notation = notationForCombined();
      final p = painterFor([notation.toTablature(), notation]);
      expect(p.staffOffset(0), greaterThan(0.0));
      expect(p.staffOffset(1), greaterThan(p.staffOffset(0) + p.staffGap));
    });

    test('notation and its tab share one onset grid', () {
      final notation = notationForCombined();
      final p = painterFor([notation, notation.toTablature()]);
      final lists = p.alignedSystem(0);
      final xs = <Object, double>{
        for (final pe in lists[0])
          if (pe.element is Note || pe.element is Chord)
            pe.element: pe.position.dx,
      };
      var compared = 0;
      for (final pe in lists[1]) {
        final x = xs[pe.element];
        if (x == null) continue;
        expect(pe.position.dx, closeTo(x, 0.01));
        compared++;
      }
      expect(compared, greaterThan(5));
    });
  });

  group('hidden staves (hideEmptyStaves)', () {
    Measure bar(int i, {bool rest = false}) => Measure()
      ..elements.addAll([
        if (i == 0) Clef(clefType: ClefType.treble8vb),
        if (i == 0) TimeSignature(numerator: 4, denominator: 4),
        if (rest)
          Rest(duration: const fn.Duration(DurationType.whole))
        else
          for (final step in const ['C', 'E', 'G', 'B'])
            Note(
              pitch: Pitch(step: step, octave: 4),
              duration: const fn.Duration(DurationType.quarter),
            ),
      ]);
    const bars = 24;
    Staff staff({int restFrom = bars}) => Staff(
      measures: [for (var i = 0; i < bars; i++) bar(i, rest: i >= restFrom)],
    );
    GrandStaffPainter hiding(List<Staff> staves) => GrandStaffPainter(
      staffGroup: StaffGroup(staves: staves),
      staffSpace: sp,
      metadata: metadata,
      theme: const MusicScoreTheme(),
      availableWidth: 900,
      hideEmptyStaves: true,
    );

    test('a tab staff below a hidden one moves up with its notation', () {
      final guitar = staff();
      final p = hiding([staff(restFrom: 2), guitar, guitar.toTablature()]);
      final later = p.systemCount - 1;
      expect(later, greaterThan(0));
      expect(p.systemStaves(later), [1, 2]);
      // The two rows sit exactly as in a score of just those two staves.
      final pair = painterFor([guitar, guitar.toTablature()]);
      final gap = p.staffOrigin(later, 1).dy - p.staffOrigin(later, 0).dy;
      expect(gap, closeTo(pair.staffOffset(1) - pair.staffOffset(0), 1e-9));
      // The staff span reaches the tab staff's bottom line.
      final tab = TabStaffMetrics.of(
        guitar.toTablature(),
        sp,
        const TablatureStyle(),
      );
      expect(
        p.systemExtent(later).staffSpan,
        closeTo(gap + sp * 2 + tab.halfHeight, 1e-9),
      );
    });

    test(
      'a system that shows only its tab staff starts at the tab top line',
      () {
        final guitar = staff();
        final p = hiding([guitar.toTablature(), staff(restFrom: 2)]);
        final later = p.systemCount - 1;
        expect(p.systemStaves(later), [0]);
        final tab = TabStaffMetrics.of(
          guitar.toTablature(),
          sp,
          const TablatureStyle(),
        );
        expect(
          p.systemTopLineY(later),
          closeTo(p.staffOrigin(later, 0).dy - tab.halfHeight, 1e-9),
        );
        expect(
          p.systemExtent(later).staffSpan,
          closeTo(tab.halfHeight * 2, 1e-9),
        );
        final recorder = PictureRecorder();
        p.paintSystem(Canvas(recorder), Size(p.contentWidth, 400), later);
        recorder.endRecording().dispose();
      },
    );
  });

  group('taps', () {
    test('a tap on a fret reports that note', () {
      final staff = riffStaff();
      final p = painterFor([staff], width: 2000);
      final renderer = TabStaffRenderer(
        staffSpace: sp,
        metadata: metadata,
        theme: const MusicScoreTheme(),
        metrics: TabStaffMetrics.of(staff, sp, const TablatureStyle()),
        tuning: staff.effectiveTabTuning,
        middleY: p.firstStaffMiddleY,
      );
      final events = renderer.events(p.alignedSystem(0)[0], null);
      final target = events.firstWhere(
        (e) => e.notes.isNotEmpty && e.notes.first.tabFret == 12,
      );
      final note = target.notes.single;
      final origin = p.staffOrigin(0, 0);
      final y =
          renderer.metrics.lineY(note.tabString!, p.firstStaffMiddleY) -
          p.firstStaffMiddleY;
      final tap = p.noteTapAt(origin + Offset(target.centerX, y));
      expect(tap, isNotNull);
      expect(identical(tap!.note, note), isTrue);
      expect(tap.measureIndex, 1);
    });
  });

  group('TabStaffRenderer', () {
    test('beams eighths per beat and leaves quarters alone', () {
      final staff = riffStaff();
      final p = painterFor([staff], width: 2000);
      final renderer = TabStaffRenderer(
        staffSpace: sp,
        metadata: metadata,
        theme: const MusicScoreTheme(),
        metrics: TabStaffMetrics.of(staff, sp, const TablatureStyle()),
        tuning: staff.effectiveTabTuning,
        middleY: 0,
      );
      final groups = renderer.beamGroups(
        renderer.events(p.alignedSystem(0)[0], null),
      );
      // Bar 1: (0 3) (0 2) as two beats of eighths; bar 2: four sixteenths.
      expect([for (final g in groups) g.length], [2, 2, 4]);
    });

    test('fret labels: dead, ghost, harmonic, parenthesized tie', () {
      final renderer = TabStaffRenderer(
        staffSpace: sp,
        metadata: metadata,
        theme: const MusicScoreTheme(),
        metrics: const TabStaffMetrics(
          stringCount: 6,
          lineGap: 18,
          techniqueRoom: 0,
          rhythmRoom: 0,
        ),
        tuning: TabTuning.guitarStandard,
        middleY: 0,
      );
      String label(TabTechniques t) =>
          renderer.fretLabel(tabNote(2, 5, tech: t), 5);
      expect(label(const TabTechniques(deadNote: true)), 'x');
      expect(label(const TabTechniques(ghostNote: true)), '(5)');
      expect(label(const TabTechniques(harmonic: TabHarmonic.natural)), '<5>');
      expect(renderer.fretLabel(tabNote(2, 5), 5, parenthesize: true), '(5)');
    });

    test('metrics reserve room for bends and spans only when used', () {
      final plain = TabStaffMetrics.of(riffStaff(), sp, const TablatureStyle());
      final rich = TabStaffMetrics.of(
        techniqueStaff(),
        sp,
        const TablatureStyle(),
      );
      expect(rich.techniqueRoom, greaterThan(plain.techniqueRoom));
      final tabOnly = TabStaffMetrics.of(
        riffStaff(),
        sp,
        const TablatureStyle(showRhythm: false),
      );
      expect(tabOnly.rhythmRoom, lessThan(plain.rhythmRoom));
      expect(plain.halfHeight, 5 * 1.5 * sp / 2);
    });
  });

  group('MusicScore', () {
    testWidgets('a tablature staff is drawn by GrandStaff', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MusicScore(staff: riffStaff())),
        ),
      );
      await tester.pump();
      expect(find.byType(GrandStaff), findsOneWidget);
    });

    testWidgets('a notation staff still is not', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MusicScore(staff: notationForCombined())),
        ),
      );
      await tester.pump();
      expect(find.byType(GrandStaff), findsNothing);
    });
  });

  group('export', () {
    test('PNG and image export draw a tab staff as tablature', () async {
      final staff = riffStaff();
      final pages = await ScoreRasterizer.renderStaffPages(
        staff: staff,
        metadata: metadata,
        width: 900,
      );
      expect(pages, hasLength(1));
      // The tablature band is taller than a five-line staff's would be.
      final group = ScoreRasterizer.layoutGroup(
        group: StaffGroup(staves: [staff]),
        metadata: metadata,
        width: 900,
      );
      expect(pages.single.logicalHeight, closeTo(group.painter.totalHeight, 1));
      final image = await ScoreRasterizer.renderStaffToImage(
        staff: staff,
        metadata: metadata,
        width: 900,
      );
      expect(image.width, greaterThan(0));
      image.dispose();
    });
  });

  group('LilyPond 71e-TabStaves.xml', () {
    late Score score;
    setUpAll(() {
      score = MusicXMLParser.scoreFromMusicXML(
        File(
          'test/parsers/fixtures/lilypond/71e-TabStaves.xml',
        ).readAsStringSync(),
      );
    });

    test('every staff is tablature, with its declared tuning', () {
      final staves = score.allStaves;
      expect(staves, hasLength(8));
      for (final s in staves) {
        expect(s.isTablature, isTrue);
        expect(s.tabTuning, isNotNull);
        expect(s.tabTuning!.stringCount, s.lineCount);
      }
      expect([for (final s in staves) s.lineCount], containsAll([4, 5, 6]));
      // Guitar: line 1 of <staff-tuning> is the LOWEST string, E2.
      expect(staves.first.tabTuning!.stringNumbered(6)!.midiNumber, 40);
      expect(staves.first.tabTuning!.stringNumbered(1)!.midiNumber, 64);
    });

    test('every note carries a string and a fret that sound its pitch', () {
      var checked = 0;
      for (final s in score.allStaves) {
        final tuning = s.tabTuning!;
        for (final m in s.measures) {
          for (final e in m.allElements) {
            final notes = e is Note
                ? [e]
                : e is Chord
                ? e.notes
                : const <Note>[];
            for (final n in notes) {
              expect(n.tabString, isNotNull);
              expect(n.tabFret, isNotNull);
              expect(
                tuning.midiAt(string: n.tabString!, fret: n.tabFret!),
                n.pitch.midiNumber,
                reason: '${s.name} ${n.pitch} on ${n.tabString}/${n.tabFret}',
              );
              checked++;
            }
          }
        }
      }
      expect(checked, greaterThan(50));
    });

    test('lays out and paints without error', () {
      final p = GrandStaffPainter(
        groups: score.staffGroups,
        staffSpace: sp,
        metadata: metadata,
        theme: const MusicScoreTheme(),
        availableWidth: 1200,
      );
      final recorder = PictureRecorder();
      p.paint(Canvas(recorder), Size(p.contentWidth, p.totalHeight));
      recorder.endRecording().dispose();
      expect(p.systemCount, greaterThanOrEqualTo(1));
    });
  });
}
