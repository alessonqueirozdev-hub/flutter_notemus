// test/interaction/paged_score_test.dart
//
// PagedScoreView: the systems GrandStaff lays out, cut into paper pages on
// system boundaries. Ported from @zamvar's fork (`codex/note-tap`); here each
// page is a clipped band of the one shared GrandStaffPainter.

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;

Note _w(String step, int octave) => Note(
  pitch: Pitch(step: step, octave: octave),
  duration: const MusicDuration(DurationType.whole),
);

/// A two-staff piano group of [bars] whole-note bars: enough systems to fill
/// several pages.
StaffGroup _piano(int bars) => StaffGroup(
  bracket: BracketType.brace,
  staves: [
    Staff(
      measures: [
        for (var i = 0; i < bars; i++)
          Measure()
            ..elements.addAll([
              if (i == 0) Clef(clefType: ClefType.treble),
              if (i == 0) TimeSignature(numerator: 4, denominator: 4),
              _w(i.isEven ? 'E' : 'G', 5),
            ]),
      ],
    ),
    Staff(
      measures: [
        for (var i = 0; i < bars; i++)
          Measure()
            ..elements.addAll([
              if (i == 0) Clef(clefType: ClefType.bass),
              if (i == 0) TimeSignature(numerator: 4, denominator: 4),
              _w('C', 3),
            ]),
      ],
    ),
  ],
);

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: SizedBox(width: 600, height: 850, child: child)),
);

final _painterFinder = find.byWidgetPredicate(
  (w) => w is CustomPaint && w.painter is GrandStaffPainter,
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 100 && _painterFinder.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GrandStaffPainter.pages', () {
    late SmuflMetadata metadata;
    setUpAll(() async {
      metadata = SmuflMetadata();
      await metadata.load();
    });

    GrandStaffPainter painter(int bars) => GrandStaffPainter(
      staffGroup: _piano(bars),
      staffSpace: 7,
      metadata: metadata,
      theme: const MusicScoreTheme(),
      availableWidth: 515,
    );

    test('pages cover every system once, in order, each within the height', () {
      final p = painter(80);
      const maxHeight = 762.0;
      final pages = p.pages(maxHeight: maxHeight, firstPageReserve: 40);
      expect(pages.length, greaterThan(1));
      var next = 0;
      for (final page in pages) {
        expect(page.firstSystem, next);
        expect(page.systemCount, greaterThan(0));
        next += page.systemCount;
        final reserve = page.firstSystem == 0 ? 40.0 : 0.0;
        expect(page.height + reserve, lessThanOrEqualTo(maxHeight + 1e-6));
      }
      expect(next, p.systemCount);
      // Bands tile the painter's canvas with no gap and no overlap.
      for (var i = 1; i < pages.length; i++) {
        expect(
          pages[i].top,
          closeTo(pages[i - 1].top + pages[i - 1].height, 1e-6),
        );
      }
      expect(pages.last.top + pages.last.height, closeTo(p.totalHeight, 1e-6));
    });

    test('a page too short for one system still gets that system', () {
      final p = painter(8);
      final pages = p.pages(maxHeight: 10);
      expect(pages.map((x) => x.systemCount), everyElement(1));
      expect(pages.length, p.systemCount);
    });

    test('only the last system ends with the final barline', () {
      // Each system is laid out as its own sub-staff, and the engine closed
      // every sub-staff as if the piece ended there: every line of a grand
      // staff ended thin-thick.
      final p = painter(20);
      expect(p.systemCount, greaterThan(1));
      for (var system = 0; system < p.systemCount; system++) {
        final barlines = p
            .alignedSystem(system)[0]
            .where((e) => e.element is Barline)
            .map((e) => (e.element as Barline).type)
            .toList();
        expect(
          barlines.last,
          system == p.systemCount - 1 ? BarlineType.final_ : BarlineType.single,
          reason: 'system $system',
        );
      }
    });

    test('shouldRepaint sees an element replaced in place, and the theme', () {
      // The groups list and the geometry stay the same; comparing only those
      // kept the old raster on screen.
      final group = _piano(4);
      final groups = [group]; // one list, as a Score holds it
      GrandStaffPainter build({
        MusicScoreTheme theme = const MusicScoreTheme(),
      }) => GrandStaffPainter(
        groups: groups,
        staffSpace: 7,
        metadata: metadata,
        theme: theme,
        availableWidth: 515,
      );
      final before = build();
      expect(build().shouldRepaint(before), isFalse);
      final bar = group.staves.first.measures[1];
      bar.elements[bar.elements.length - 1] = _w('A', 5);
      expect(build().shouldRepaint(before), isTrue);
      final after = build();
      expect(
        build(
          theme: const MusicScoreTheme(noteheadColor: Color(0xFFFF0000)),
        ).shouldRepaint(after),
        isTrue,
      );
    });

    test("the signature sees a bar's own settings changed in place", () {
      final groups = [_piano(4)];
      final before = staffGroupsSignature(groups);
      groups.first.staves.first.measures[1].autoBeaming = false;
      expect(staffGroupsSignature(groups), isNot(before));
      final noBeams = staffGroupsSignature(groups);
      groups.first.staves.first.measures[1].manualBeamGroups = [
        [0, 1],
      ];
      expect(staffGroupsSignature(groups), isNot(noBeams));
      final grouped = staffGroupsSignature(groups);
      groups.first.staves.first.measures[0].isImplicit = true;
      expect(staffGroupsSignature(groups), isNot(grouped));
    });

    test("a painter's signature is taken when it is built, not when read", () {
      // Lazily, the OLD painter's signature was first computed by
      // shouldRepaint after the edit, over the edited score, and matched the
      // new one: the old raster stayed.
      final groups = [_piano(4)];
      GrandStaffPainter build() => GrandStaffPainter(
        groups: groups,
        staffSpace: 7,
        metadata: metadata,
        theme: const MusicScoreTheme(),
        availableWidth: 515,
      );
      final before = build(); // its signature never read before the edit
      final bar = groups.first.staves.first.measures[1];
      bar.elements[bar.elements.length - 1] = _w('A', 5);
      expect(build().shouldRepaint(before), isTrue);
    });

    test(
      'the signature sees beam hints and edits inside chords and tuplets',
      () {
        final note = _w('E', 5);
        final inner = _w('G', 5);
        final triplet = Tuplet.triplet(elements: [inner]);
        final groups = [
          StaffGroup(
            staves: [
              Staff(
                measures: [
                  Measure()..elements.addAll([note, triplet]),
                ],
              ),
            ],
          ),
        ];
        var last = staffGroupsSignature(groups);
        int changed() {
          final now = staffGroupsSignature(groups);
          final differs = now != last;
          last = now;
          return differs ? 1 : 0;
        }

        note.beam = BeamType.start;
        expect(changed(), 1, reason: 'Note.beam set in place');
        inner.beam = BeamType.start;
        expect(changed(), 1, reason: 'a beam hint inside a tuplet');
        triplet.elements[0] = _w('A', 5);
        expect(changed(), 1, reason: 'a note replaced inside a tuplet');
      },
    );

    test('the signature sees a note moved to another voice', () {
      // allElements flattens voices: moving the note kept the same order.
      final a = _w('E', 5);
      final b = _w('C', 4);
      final v1 = Voice(number: 1, elements: [a, b]);
      final v2 = Voice(number: 2, elements: []);
      final measure = MultiVoiceMeasure()
        ..addVoice(v1)
        ..addVoice(v2);
      final groups = [
        StaffGroup(
          staves: [
            Staff(measures: [measure]),
          ],
        ),
      ];
      final before = staffGroupsSignature(groups);
      v1.elements.remove(b);
      v2.elements.add(b);
      expect(measure.allElements, [a, b], reason: 'same flat order');
      expect(staffGroupsSignature(groups), isNot(before));
    });

    test('the signature sees list fields edited in place', () {
      // The fields are final, the lists in them are not: an articulation
      // added to a note in place kept every identity the signature hashed.
      final note = Note(
        pitch: const Pitch(step: 'E', octave: 5),
        duration: const MusicDuration(DurationType.half),
        articulations: <ArticulationType>[],
      );
      final chord = Chord(
        notes: [_w('C', 5), _w('E', 5)],
        duration: const MusicDuration(DurationType.half),
        ornaments: <Ornament>[],
      );
      final rest = Rest(
        duration: const MusicDuration(DurationType.half),
        ornaments: <Ornament>[],
      );
      final groups = [
        StaffGroup(
          staves: [
            Staff(
              measures: [
                Measure()..elements.addAll([note, chord, rest]),
              ],
            ),
          ],
        ),
      ];
      var last = staffGroupsSignature(groups);
      bool changed() {
        final now = staffGroupsSignature(groups);
        final differs = now != last;
        last = now;
        return differs;
      }

      note.articulations.add(ArticulationType.staccato);
      expect(changed(), isTrue, reason: 'Note.articulations');
      chord.ornaments.add(Ornament(type: OrnamentType.trill));
      expect(changed(), isTrue, reason: 'Chord.ornaments');
      rest.ornaments.add(Ornament(type: OrnamentType.trill));
      expect(changed(), isTrue, reason: 'Rest.ornaments');
      chord.notes.add(_w('G', 5));
      expect(changed(), isTrue, reason: 'Chord.notes');
    });

    test('the signature sees an inherited additive meter regrouped', () {
      // Hashed by identity, the inherited meter missed its groups changing.
      final groups3 = <AdditiveMeterGroup>[
        const AdditiveMeterGroup(3),
        const AdditiveMeterGroup(2),
        const AdditiveMeterGroup(2),
      ];
      final meter = TimeSignature(
        numerator: 7,
        denominator: 8,
        additiveGroups: groups3,
      );
      final measure = Measure(inheritedTimeSignature: meter);
      final staffGroups = [
        StaffGroup(
          staves: [
            Staff(measures: [measure]),
          ],
        ),
      ];
      final before = staffGroupsSignature(staffGroups);
      groups3
        ..clear()
        ..addAll(const [
          AdditiveMeterGroup(2),
          AdditiveMeterGroup(2),
          AdditiveMeterGroup(3),
        ]);
      expect(staffGroupsSignature(staffGroups), isNot(before));
    });

    test('a replacement group over the same staves changes the signature', () {
      final original = _piano(4);
      final groups = [original];
      final before = staffGroupsSignature(groups);
      groups[0] = StaffGroup(
        staves: original.staves,
        bracket: BracketType.bracket,
      );
      expect(staffGroupsSignature(groups), isNot(before));
    });

    test('pageOfSystem and systemOfMeasure find where a bar is printed', () {
      final p = painter(80);
      final pages = p.pages(maxHeight: 762);
      final lastBar = 79;
      final system = p.systemOfMeasure(lastBar)!;
      expect(system, p.systemCount - 1);
      expect(pageOfSystem(pages, system), pages.length - 1);
      expect(p.systemOfMeasure(500), isNull);
    });
  });

  group('PagedScoreView', () {
    testWidgets('a long score becomes several pages; the first has the title', (
      t,
    ) async {
      final controller = PagedScoreController();
      await t.pumpWidget(
        _host(
          PagedScoreView(
            score: Score(
              title: 'Chorale',
              composer: 'Anon.',
              staffGroups: [_piano(80)],
            ),
            controller: controller,
          ),
        ),
      );
      await _settle(t);
      expect(controller.pageCount, greaterThan(1));
      expect(controller.currentPage, 0);
      expect(find.text('Chorale'), findsOneWidget);
      expect(find.text('Anon.'), findsOneWidget);

      controller.nextPage();
      await t.pumpAndSettle();
      expect(controller.currentPage, 1);
      controller.dispose();
    });

    testWidgets('a bar tap on page 2 reports a bar printed on page 2', (
      t,
    ) async {
      final controller = PagedScoreController();
      final bars = <ScoreMeasureTap>[];
      await t.pumpWidget(
        _host(
          PagedScoreView(
            score: Score(staffGroups: [_piano(80)]),
            controller: controller,
            onMeasureTap: bars.add,
          ),
        ),
      );
      await _settle(t);
      controller.jumpToPage(1);
      await t.pumpAndSettle();

      final painter =
          t.widget<CustomPaint>(_painterFinder.first).painter!
              as GrandStaffPainter;
      final pages = painter.pages(maxHeight: 842 - 80);
      // Down the middle of the page, from the top, until the tap lands on a
      // staff: where the systems fall depends on the line breaker, and the
      // last page may hold only a few systems.
      final centre = t.getCenter(find.byType(PageView));
      for (var dy = -380.0; bars.isEmpty && dy < 380; dy += 12) {
        await t.tapAt(centre + Offset(0, dy));
        await t.pump(const Duration(milliseconds: 400));
      }
      expect(bars, isNotEmpty);
      final system = painter.systemOfMeasure(bars.last.measureIndex)!;
      expect(pageOfSystem(pages, system), 1);
      controller.dispose();
    });

    testWidgets('a score edited in place is laid out again', (t) async {
      // Keyed on the Score instance alone, the old pages survived the edit.
      final controller = PagedScoreController();
      final group = _piano(80);
      final score = Score(staffGroups: [group]);
      Widget view() =>
          _host(PagedScoreView(score: score, controller: controller));
      await t.pumpWidget(view());
      await _settle(t);
      final before = controller.pageCount;
      expect(before, greaterThan(1));

      for (final staff in group.staves) {
        staff.measures.removeRange(4, staff.measures.length);
      }
      await t.pumpWidget(view());
      await t.pumpAndSettle();
      expect(controller.pageCount, 1);
      controller.dispose();
    });

    testWidgets('a position set before the pages exist is still followed', (
      t,
    ) async {
      // The listener fired while there was no painter; nothing retried it.
      final controller = PagedScoreController();
      final score = Score(staffGroups: [_piano(80)]);
      final position = ValueNotifier<PlaybackPosition?>(
        PlaybackPlan.fromScore(score).positionAt(const Duration(seconds: 158)),
      );
      await t.pumpWidget(
        _host(
          PagedScoreView(
            score: score,
            controller: controller,
            playbackPosition: position,
          ),
        ),
      );
      await _settle(t);
      expect(controller.currentPage, controller.pageCount - 1);
      controller.dispose();
    });

    testWidgets('a replacement controller learns the page count', (t) async {
      final first = PagedScoreController();
      final second = PagedScoreController();
      final score = Score(staffGroups: [_piano(80)]);
      await t.pumpWidget(
        _host(PagedScoreView(score: score, controller: first)),
      );
      await _settle(t);
      final pages = first.pageCount;
      expect(pages, greaterThan(1));

      await t.pumpWidget(
        _host(PagedScoreView(score: score, controller: second)),
      );
      await t.pumpAndSettle();
      expect(second.pageCount, pages);
      second.nextPage();
      await t.pumpAndSettle();
      expect(second.currentPage, 1);
      first.dispose();
      second.dispose();
    });

    testWidgets('a replacement notifier holding a position is followed', (
      t,
    ) async {
      // A listener hears the next change only; a paused player never sends
      // one.
      final controller = PagedScoreController();
      final score = Score(staffGroups: [_piano(80)]);
      final idle = ValueNotifier<PlaybackPosition?>(null);
      await t.pumpWidget(
        _host(
          PagedScoreView(
            score: score,
            controller: controller,
            playbackPosition: idle,
          ),
        ),
      );
      await _settle(t);
      expect(controller.currentPage, 0);

      final paused = ValueNotifier<PlaybackPosition?>(
        PlaybackPlan.fromScore(score).positionAt(const Duration(seconds: 158)),
      );
      await t.pumpWidget(
        _host(
          PagedScoreView(
            score: score,
            controller: controller,
            playbackPosition: paused,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(controller.currentPage, controller.pageCount - 1);
      controller.dispose();
    });

    testWidgets('turning followPlayback on goes to the paused cursor', (
      t,
    ) async {
      final controller = PagedScoreController();
      final score = Score(staffGroups: [_piano(80)]);
      final paused = ValueNotifier<PlaybackPosition?>(
        PlaybackPlan.fromScore(score).positionAt(const Duration(seconds: 158)),
      );
      Widget view(bool follow) => _host(
        PagedScoreView(
          score: score,
          controller: controller,
          playbackPosition: paused,
          followPlayback: follow,
        ),
      );
      await t.pumpWidget(view(false));
      await _settle(t);
      expect(controller.currentPage, 0);
      await t.pumpWidget(view(true));
      await t.pumpAndSettle();
      expect(controller.currentPage, controller.pageCount - 1);
      controller.dispose();
    });

    testWidgets('an unbounded parent gets one page, not a layout failure', (
      t,
    ) async {
      // A Column child without Expanded leaves the height unbounded; the
      // PageView got that constraint and its horizontal viewport threw.
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  PagedScoreView(score: Score(staffGroups: [_piano(8)])),
                ],
              ),
            ),
          ),
        ),
      );
      await _settle(t);
      expect(t.takeException(), isNull);
      final view = t.getSize(find.byType(PagedScoreView));
      expect(view.height, closeTo(842 + 24, 0.5));
    });

    testWidgets('an emptied score reports no pages', (t) async {
      final controller = PagedScoreController();
      final group = _piano(80);
      final score = Score(staffGroups: [group]);
      Widget view() =>
          _host(PagedScoreView(score: score, controller: controller));
      await t.pumpWidget(view());
      await _settle(t);
      expect(controller.pageCount, greaterThan(1));

      group.staves.clear();
      await t.pumpWidget(view());
      await t.pumpAndSettle();
      expect(controller.pageCount, 0);
      controller.dispose();
    });

    testWidgets('the page turns to follow the playback cursor', (t) async {
      final controller = PagedScoreController();
      final position = ValueNotifier<PlaybackPosition?>(null);
      final score = Score(staffGroups: [_piano(80)]);
      await t.pumpWidget(
        _host(
          PagedScoreView(
            score: score,
            controller: controller,
            playbackPosition: position,
          ),
        ),
      );
      await _settle(t);
      final plan = PlaybackPlan.fromScore(score);
      // The last bar: 79 whole notes in at 120 bpm.
      position.value = plan.positionAt(const Duration(seconds: 158));
      await t.pumpAndSettle();
      expect(position.value!.measureIndex, 79);
      expect(controller.currentPage, controller.pageCount - 1);
      controller.dispose();
    });
  });
}
