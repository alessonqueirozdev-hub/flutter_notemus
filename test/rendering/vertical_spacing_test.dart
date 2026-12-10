// Adaptive vertical spacing (doc/engraving/vertical-spacing.md): the gap
// between two staves, and between two systems, follows the ink they carry,
// marks included, compared column by column.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;
import 'package:flutter_notemus/flutter_notemus.dart' as fn show Duration;

Note _n(String step, int octave, [DurationType type = DurationType.quarter]) =>
    Note(
      pitch: Pitch(step: step, octave: octave),
      duration: fn.Duration(type),
    );

/// A bar holding a whole note on the middle line (of [octave] when given),
/// or [notes] when given.
Measure _bar(
  int i, {
  required bool bass,
  int? octave,
  List<MusicalElement>? notes,
}) => Measure()
  ..elements.addAll([
    if (i == 0) Clef(clefType: bass ? ClefType.bass : ClefType.treble),
    if (i == 0) TimeSignature(numerator: 4, denominator: 4),
    ...?notes,
    if (notes == null)
      _n(bass ? 'D' : 'B', octave ?? (bass ? 3 : 4), DurationType.whole),
  ]);

StaffGroup _piano(List<Measure> right, List<Measure> left) => StaffGroup(
  bracket: BracketType.brace,
  staves: [
    Staff(measures: right),
    Staff(measures: left),
  ],
);

/// Four quarters far below the treble staff (A3 down to C3).
List<MusicalElement> _lowRun() => [
  _n('A', 3),
  _n('F', 3),
  _n('D', 3),
  _n('C', 3),
];

/// Four quarters far above the bass staff (E4 up to C5).
List<MusicalElement> _highRun() => [
  _n('E', 4),
  _n('G', 4),
  _n('B', 4),
  _n('C', 5),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SmuflMetadata metadata;
  setUpAll(() async {
    metadata = SmuflMetadata();
    await metadata.load();
  });

  const sp = 10.0;
  GrandStaffPainter painterOf(
    List<StaffGroup> groups, {
    VerticalSpacing? spacing,
    double? staffGap,
    double width = 600,
    bool hideEmptyStaves = false,
  }) => GrandStaffPainter(
    groups: groups,
    staffSpace: sp,
    metadata: metadata,
    theme: const MusicScoreTheme(),
    availableWidth: width,
    staffGap: staffGap,
    verticalSpacing: spacing,
    hideEmptyStaves: hideEmptyStaves,
  );

  /// Middle line to middle line, staff [a] to staff [b] of [system].
  double distance(GrandStaffPainter p, int system, int a, int b) =>
      p.staffOrigin(system, b).dy - p.staffOrigin(system, a).dy;

  group('VerticalSpacing', () {
    test('is adaptive by default, fixed when a staffGap is given', () {
      final groups = [
        _piano(
          [for (var i = 0; i < 2; i++) _bar(i, bass: false)],
          [for (var i = 0; i < 2; i++) _bar(i, bass: true)],
        ),
      ];
      expect(painterOf(groups).verticalSpacing.adaptive, isTrue);
      expect(
        painterOf(groups, staffGap: sp * 11).verticalSpacing.adaptive,
        isFalse,
      );
      expect(
        painterOf(
          groups,
          staffGap: sp * 11,
          spacing: const VerticalSpacing(),
        ).verticalSpacing.adaptive,
        isTrue,
      );
    });

    test('music that fits keeps the fixed geometry to the bit', () {
      final groups = [
        _piano(
          [for (var i = 0; i < 12; i++) _bar(i, bass: false)],
          [for (var i = 0; i < 12; i++) _bar(i, bass: true)],
        ),
      ];
      final adaptive = painterOf(groups);
      final fixed = painterOf(groups, spacing: const VerticalSpacing.fixed());
      expect(adaptive.systemCount, greaterThan(1));
      expect(adaptive.systemCount, fixed.systemCount);
      for (var s = 0; s < adaptive.systemCount; s++) {
        for (var k = 0; k < 2; k++) {
          expect(adaptive.staffOrigin(s, k), fixed.staffOrigin(s, k));
        }
      }
      expect(adaptive.totalHeight, fixed.totalHeight);
      expect(adaptive.contentTopInset, fixed.contentTopInset);
    });

    test('a gap filled with ink opens until the two staves clear', () {
      // The right hand low under its staff and the left hand high over its
      // own, in the same bar: with 11 spaces their noteheads meet.
      final groups = [
        _piano(
          [
            _bar(0, bass: false),
            _bar(1, bass: false, notes: _lowRun()),
            _bar(2, bass: false),
          ],
          [
            _bar(0, bass: true),
            _bar(1, bass: true, notes: _highRun()),
            _bar(2, bass: true),
          ],
        ),
      ];
      final fixed = painterOf(groups, spacing: const VerticalSpacing.fixed());
      final adaptive = painterOf(groups);
      expect(distance(fixed, 0, 0, 1), sp * 11);
      expect(distance(adaptive, 0, 0, 1), greaterThan(sp * 11));
      final contours = adaptive.systemContours(0);
      expect(contours, isNotNull);
    });

    test('ink that does not face ink across the gap does not open it', () {
      // The same low run and high run, but in different bars: one column of
      // the contour has the low notes, another the high ones.
      final groups = [
        _piano(
          [
            _bar(0, bass: false, notes: _lowRun()),
            _bar(1, bass: false),
            _bar(2, bass: false),
          ],
          [
            _bar(0, bass: true),
            _bar(1, bass: true),
            _bar(2, bass: true, notes: _highRun()),
          ],
        ),
      ];
      final adaptive = painterOf(groups);
      expect(distance(adaptive, 0, 0, 1), sp * 11);
    });

    test('a dynamic between the staves gets its room', () {
      final low = _lowRun();
      final high = _highRun();
      final groups = [
        _piano(
          [
            _bar(0, bass: false),
            _bar(
              1,
              bass: false,
              // Under the lowest note, where the gap is decided.
              notes: [
                ...low.take(3),
                Dynamic(type: DynamicType.fortissimo),
                low.last,
              ],
            ),
          ],
          [_bar(0, bass: true), _bar(1, bass: true, notes: high)],
        ),
      ];
      final withMark = painterOf(groups);
      final withoutMark = painterOf([
        _piano(
          [_bar(0, bass: false), _bar(1, bass: false, notes: _lowRun())],
          [_bar(0, bass: true), _bar(1, bass: true, notes: _highRun())],
        ),
      ]);
      expect(
        distance(withMark, 0, 0, 1),
        greaterThan(distance(withoutMark, 0, 0, 1)),
      );
    });

    test('least distances apply per kind of pair', () {
      final voice = StaffGroup(
        bracket: BracketType.none,
        staves: [
          Staff(measures: [for (var i = 0; i < 2; i++) _bar(i, bass: false)]),
        ],
      );
      final piano = _piano(
        [for (var i = 0; i < 2; i++) _bar(i, bass: false)],
        [for (var i = 0; i < 2; i++) _bar(i, bass: true)],
      );
      final p = painterOf(
        [voice, piano],
        spacing: const VerticalSpacing(
          grandStaffDistance: 6.0,
          partDistance: 9.0,
        ),
      );
      expect(distance(p, 0, 0, 1), closeTo(sp * 13, 1e-9));
      expect(distance(p, 0, 1, 2), closeTo(sp * 10, 1e-9));
    });

    test('systems open for the ink between them', () {
      // Every system ends low under the bass staff and the next one starts
      // high over the treble staff.
      Measure right(int i) => _bar(
        i,
        bass: false,
        notes: i.isEven
            ? [_n('C', 7), _n('A', 6), _n('C', 7), _n('A', 6)]
            : null,
      );
      Measure left(int i) => _bar(
        i,
        bass: true,
        notes: [_n('C', 1), _n('E', 1), _n('C', 1), _n('E', 1)],
      );
      final groups = [
        _piano(
          [for (var i = 0; i < 16; i++) right(i)],
          [for (var i = 0; i < 16; i++) left(i)],
        ),
      ];
      final fixed = painterOf(groups, spacing: const VerticalSpacing.fixed());
      final adaptive = painterOf(groups);
      expect(adaptive.systemCount, greaterThan(1));
      final fixedStep = fixed.staffOrigin(1, 0).dy - fixed.staffOrigin(0, 1).dy;
      final adaptiveStep =
          adaptive.staffOrigin(1, 0).dy - adaptive.staffOrigin(0, 1).dy;
      expect(adaptiveStep, greaterThan(fixedStep));
      // The canvas holds every system.
      expect(
        adaptive.totalHeight,
        greaterThanOrEqualTo(adaptive.systemBlockTop(adaptive.systemCount)),
      );
    });

    test('the layout is deterministic', () {
      List<StaffGroup> groups() => [
        _piano(
          [
            for (var i = 0; i < 8; i++)
              _bar(i, bass: false, notes: i.isOdd ? _lowRun() : null),
          ],
          [
            for (var i = 0; i < 8; i++)
              _bar(i, bass: true, notes: i.isOdd ? _highRun() : null),
          ],
        ),
      ];
      final a = painterOf(groups()), b = painterOf(groups());
      for (var s = 0; s < a.systemCount; s++) {
        expect(a.staffOrigin(s, 1), b.staffOrigin(s, 1));
      }
      expect(a.totalHeight, b.totalHeight);
    });

    test('hidden empty staves still close up', () {
      final voice = StaffGroup(
        bracket: BracketType.none,
        staves: [
          Staff(
            measures: [
              for (var i = 0; i < 16; i++)
                i < 4
                    ? _bar(i, bass: false)
                    : (Measure()
                        ..elements.add(
                          Rest(duration: const fn.Duration(DurationType.whole)),
                        )),
            ],
          ),
        ],
      );
      final piano = _piano(
        [for (var i = 0; i < 16; i++) _bar(i, bass: false)],
        [for (var i = 0; i < 16; i++) _bar(i, bass: true)],
      );
      final p = painterOf([voice, piano], hideEmptyStaves: true, width: 400);
      expect(p.systemCount, greaterThan(2));
      final last = p.systemCount - 1;
      expect(p.systemStaves(0), [0, 1, 2]);
      expect(p.systemStaves(last), [1, 2]);
      expect(distance(p, last, 0, 1), sp * 11);
    });
    testWidgets('a replayed paint is the live paint, pixel for pixel', (
      tester,
    ) async {
      Note sung(String step, int octave, String text) => Note(
        pitch: Pitch(step: step, octave: octave),
        duration: const fn.Duration(DurationType.quarter),
        syllables: [Syllable(text: text)],
      );
      final voice = StaffGroup(
        bracket: BracketType.none,
        staves: [
          Staff(
            measures: [
              for (var i = 0; i < 10; i++)
                _bar(
                  i,
                  bass: false,
                  notes: [
                    if (i.isEven) Dynamic(type: DynamicType.piano),
                    sung('D', 4, 'la'),
                    sung('C', 4, 'li'),
                    sung('A', 3, 'lo'),
                    sung('C', 4, 'lu'),
                  ],
                ),
            ],
          ),
        ],
      );
      final piano = _piano(
        [
          for (var i = 0; i < 10; i++)
            _bar(i, bass: false, notes: i.isOdd ? _lowRun() : null),
        ],
        [
          for (var i = 0; i < 10; i++)
            _bar(i, bass: true, notes: i.isOdd ? _highRun() : null),
        ],
      );
      final p = painterOf([voice, piano], width: 500);
      expect(p.systemCount, greaterThan(1));
      final size = Size(p.contentWidth, p.totalHeight);
      Future<Uint8List> pixels() async {
        final recorder = ui.PictureRecorder();
        p.paint(Canvas(recorder), size);
        final picture = recorder.endRecording();
        final image = await picture.toImage(
          size.width.ceil(),
          size.height.ceil(),
        );
        final data = await image.toByteData();
        image.dispose();
        picture.dispose();
        return data!.buffer.asUint8List();
      }

      late Uint8List replayed, live;
      await tester.runAsync(() async {
        replayed = await pixels();
        p.debugPaintLive = true;
        live = await pixels();
      });
      expect(replayed.length, live.length);
      var differing = 0;
      for (var i = 0; i < live.length; i++) {
        if (replayed[i] != live[i]) differing++;
      }
      expect(differing, 0);
    });
  });
}
