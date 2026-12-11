// lib/src/rendering/tab/tab_staff_renderer.dart
//
// Draws one system of a tablature staff: one line per string, the fret of
// every note printed on its string with the line knocked out behind it, the
// rhythm below the staff, and the fretted-string techniques (hammer-on and
// pull-off arcs, slides, bends, vibrato, palm mute, let ring, harmonics, dead
// and ghost notes, tapping).
//
// Horizontal positions come from the ordinary `LayoutEngine` run over the same
// staff, so a tab staff and a notation staff laid out together share one onset
// grid. Vertical positions come from the string, never from the pitch.

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../../core/core.dart';
import '../../layout/layout_engine.dart';
import '../../layout/tuplet_grid.dart';
import '../../smufl/smufl_metadata_loader.dart';
import '../../theme/music_score_theme.dart';
import '../text_font.dart';
import '../../export/display_list_canvas.dart';

/// A note (or rest) of a tablature system, ready to draw.
class TabEvent {
  /// Left edge of the event's slot, as the layout placed it.
  final double x;

  /// Centre of the fret numbers.
  final double centerX;

  /// The [Note], [Chord] or [Rest].
  final MusicalElement element;

  /// The notes sounded (empty for a rest).
  final List<Note> notes;

  /// String and fret per note (null when the note fits no string).
  final Map<Note, TabPlacement?> placements;

  final Duration duration;
  final int measureIndex;
  final int voice;
  final double onset;

  /// Innermost tuplet holding this event, if any.
  final Tuplet? tuplet;

  final bool isGrace;

  TabEvent({
    required this.x,
    required this.centerX,
    required this.element,
    required this.notes,
    required this.placements,
    required this.duration,
    required this.measureIndex,
    required this.voice,
    required this.onset,
    this.tuplet,
    this.isGrace = false,
  });

  bool get isRest => element is Rest;
}

/// Vertical metrics of a tablature staff, in pixels.
@immutable
class TabStaffMetrics {
  /// Most strings a tablature staff draws.
  static const maxStrings = 16;

  /// Number of strings (= lines).
  final int stringCount;

  /// Distance between two lines.
  final double lineGap;

  /// Room needed above the top line for techniques (bends, P.M. ...).
  final double techniqueRoom;

  /// Room needed below the bottom line for the rhythm.
  final double rhythmRoom;

  const TabStaffMetrics({
    required this.stringCount,
    required this.lineGap,
    required this.techniqueRoom,
    required this.rhythmRoom,
  });

  /// Half the distance from the top line to the bottom line.
  double get halfHeight => (stringCount - 1) * lineGap / 2;

  /// Ink above the middle of the staff.
  double get above => halfHeight + techniqueRoom;

  /// Ink below the middle of the staff.
  double get below => halfHeight + rhythmRoom;

  /// Y of [string] (1 = highest, drawn on top) for a staff whose middle is at
  /// [middleY].
  double lineY(int string, double middleY) =>
      middleY + (string - (stringCount + 1) / 2) * lineGap;

  /// Metrics of [staff] at [staffSpace], with room for the techniques its
  /// notes actually use.
  factory TabStaffMetrics.of(
    Staff staff,
    double staffSpace,
    TablatureStyle style,
  ) {
    var hasRow = false; // T, A.H., P.H., vibrato
    var hasBend = false;
    var hasSpan = false; // P.M., let ring
    void scan(MusicalElement e) {
      if (e is Note) {
        final t = e.tabTechniques;
        if (t == null) return;
        if (t.bend != null) hasBend = true;
        if (t.palmMute || t.letRing) hasSpan = true;
        if (t.tap ||
            t.vibrato ||
            t.harmonic == TabHarmonic.artificial ||
            t.harmonic == TabHarmonic.pinch) {
          hasRow = true;
        }
      } else if (e is Chord) {
        e.notes.forEach(scan);
      } else if (e is Tuplet) {
        e.elements.forEach(scan);
      }
    }

    for (final m in staff.measures) {
      m.allElements.forEach(scan);
    }
    var room = staffSpace * 0.6;
    if (hasRow) room = staffSpace * 1.8;
    if (hasBend) room = staffSpace * 3.0;
    if (hasSpan) room += staffSpace * 1.2;
    final rhythm = style.showRhythm
        ? staffSpace * (style.lineSpacing * 0.5 + style.stemLength + 1.4)
        : staffSpace * 0.6;
    return TabStaffMetrics(
      // A file may declare any number of staff lines; no instrument has more
      // than [maxStrings] strings, and drawing a million would hang.
      stringCount: staff.tabStringCount.clamp(1, maxStrings),
      lineGap: staffSpace * style.lineSpacing,
      techniqueRoom: room,
      rhythmRoom: rhythm,
    );
  }
}

/// Draws one system of a tablature staff.
///
/// The canvas is expected in the coordinate space the layout used: x as the
/// layout placed it, and the staff's middle at [middleY].
class TabStaffRenderer {
  final double staffSpace;
  final SmuflMetadata metadata;
  final MusicScoreTheme theme;
  final TabStaffMetrics metrics;
  final TabTuning tuning;
  final double middleY;

  TabStaffRenderer({
    required this.staffSpace,
    required this.metadata,
    required this.theme,
    required this.metrics,
    required this.tuning,
    required this.middleY,
  });

  TablatureStyle get style => theme.tablature;

  double get _topY => metrics.lineY(1, middleY);
  double get _bottomY => metrics.lineY(metrics.stringCount, middleY);
  double get _noteheadWidth {
    final w = metadata.getGlyphWidth('noteheadBlack');
    return (w > 0 ? w : 1.18) * staffSpace;
  }

  double get _fretFontSize => metrics.lineGap * style.fretSize / 0.72;

  Color get _ink => theme.noteheadColor;

  // --- Events ---------------------------------------------------------------

  /// The notes and rests of [elements], in drawing order, with tuplets
  /// flattened onto the slots the layout gave their children.
  List<TabEvent> events(
    List<PositionedElement> elements,
    LayoutEngine? engine,
  ) {
    final out = <TabEvent>[];
    void add(
      MusicalElement e,
      double x,
      PositionedElement pe,
      Tuplet? tuplet,
      double onset,
    ) {
      final cx = x + _noteheadWidth / 2;
      if (e is Note) {
        out.add(
          TabEvent(
            x: x,
            centerX: cx,
            element: e,
            notes: [e],
            placements: {e: TabFretting.place(e, tuning)},
            duration: e.duration,
            measureIndex: pe.measureIndex,
            voice: pe.voiceNumber ?? e.voice ?? 1,
            onset: onset,
            tuplet: tuplet,
            isGrace: e.isGraceNote,
          ),
        );
      } else if (e is Chord && e.notes.isNotEmpty) {
        out.add(
          TabEvent(
            x: x,
            centerX: cx,
            element: e,
            notes: e.notes,
            placements: TabFretting.placeChord(e.notes, tuning),
            duration: e.duration,
            measureIndex: pe.measureIndex,
            voice: pe.voiceNumber ?? e.voice ?? 1,
            onset: onset,
            tuplet: tuplet,
          ),
        );
      } else if (e is Rest) {
        out.add(
          TabEvent(
            x: x,
            centerX: cx,
            element: e,
            notes: const [],
            placements: const {},
            duration: e.duration,
            measureIndex: pe.measureIndex,
            voice: pe.voiceNumber ?? 1,
            onset: onset,
            tuplet: tuplet,
          ),
        );
      }
    }

    void addTuplet(Tuplet t, double x, PositionedElement pe, double onset) {
      final slots =
          engine?.tupletSlotWidths[t] ??
          TupletGrid.slotWidths(
            t,
            staffSpace,
            leftExtent: engine?.elementLeftExtent,
            noteheadAdvanceSpaces:
                metadata.getGlyphAdvanceWidth('noteheadBlack') ??
                TupletGrid.defaultNoteheadAdvanceSpaces,
            contextSmallestLeafSpaces: engine?.tupletContextFloor[t],
          );
      var cx = x;
      var at = onset;
      for (var i = 0; i < t.elements.length; i++) {
        final child = t.elements[i];
        if (child is Tuplet) {
          addTuplet(child, cx, pe, at);
        } else {
          add(child, cx, pe, t, at);
        }
        if (i < slots.length) cx += slots[i];
        at += _durationOf(child) * t.normalNotes / t.actualNotes;
      }
    }

    for (final pe in elements) {
      final e = pe.element;
      if (e is Tuplet) {
        addTuplet(e, pe.position.dx, pe, pe.onset);
      } else {
        add(e, pe.position.dx, pe, null, pe.onset);
      }
    }
    return out;
  }

  static double _durationOf(MusicalElement e) {
    if (e is Note) return e.duration.realValue;
    if (e is Chord) return e.duration.realValue;
    if (e is Rest) return e.duration.realValue;
    if (e is Tuplet) {
      var total = 0.0;
      for (final c in e.elements) {
        total += _durationOf(c);
      }
      return total * e.normalNotes / e.actualNotes;
    }
    return 0.0;
  }

  // --- Text -----------------------------------------------------------------

  TextPainter _text(String text, double fontSize, {Color? color}) {
    final base = style.textStyle ?? theme.textStyle ?? const TextStyle();
    return TextPainter(
      text: TextSpan(
        text: text,
        style: base
            .copyWith(
              fontSize: fontSize,
              color: color ?? _ink,
              height: 1.0,
              fontWeight: base.fontWeight ?? FontWeight.w500,
            )
            .withMusicTextFallback(),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  }

  /// Paints [tp] centred on ([cx], [cy]), where [cy] is the middle of the
  /// digits (half their cap height above the baseline).
  void _paintCentered(Canvas canvas, TextPainter tp, double cx, double cy) {
    final baseline = tp.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    final capHalf = tp.text!.style!.fontSize! * 0.36;
    paintTextPainter(
      canvas,
      tp,
      Offset(cx - tp.width / 2, cy - baseline + capHalf),
    );
  }

  void _glyph(
    Canvas canvas,
    String name,
    Offset origin,
    double fontSize, {
    Color? color,
  }) {
    final character = metadata.getCodepoint(name);
    if (character.isEmpty) return;
    final tp = TextPainter(
      text: TextSpan(
        text: character,
        style: TextStyle(
          fontFamily: metadata.font.fontFamily,
          package: metadata.font.fontPackage,
          fontSize: fontSize,
          color: color ?? _ink,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    // Same SMuFL baseline correction as BaseGlyphRenderer.
    paintTextPainter(
      canvas,
      tp,
      Offset(origin.dx, origin.dy - tp.height * 0.5),
    );
  }

  /// What is printed for [note] at [fret]: the fret, `x`, `(5)`, `<12>`.
  String fretLabel(Note note, int fret, {bool parenthesize = false}) {
    final t = note.tabTechniques;
    if (t?.deadNote ?? false) return 'x';
    var label = '$fret';
    if (t?.harmonic == TabHarmonic.natural ||
        t?.harmonic == TabHarmonic.artificial) {
      label = '<$label>';
    }
    if ((t?.ghostNote ?? false) || parenthesize) label = '($label)';
    return label;
  }

  // --- Paint ----------------------------------------------------------------

  /// Draws [elements] (one system of a tab staff).
  ///
  /// [measureNumbers] (the engine's display numbers) prints the number of the
  /// first bar of the system above the staff, as the notation staff does.
  void render(
    Canvas canvas,
    List<PositionedElement> elements,
    LayoutEngine? engine, {
    Map<int, int>? measureNumbers,
  }) {
    if (elements.isEmpty) return;
    if (measureNumbers != null && theme.showMeasureNumbers) {
      _drawMeasureNumber(canvas, elements, measureNumbers);
    }
    final evs = events(elements, engine);

    // Fret labels and their boxes, decided first: the staff lines are drawn
    // around them.
    final labels =
        <({TabEvent ev, Note note, int string, TextPainter tp, double x})>[];
    final firstEventX = evs.isEmpty
        ? double.infinity
        : evs.map((e) => e.x).reduce(math.min);
    for (final ev in evs) {
      for (final note in ev.notes) {
        final p = ev.placements[note];
        if (p == null || p.string < 1 || p.string > metrics.stringCount) {
          continue;
        }
        final tieEnd = note.tie == TieType.end || note.tie == TieType.inner;
        // A tied continuation is not struck again: its fret is left out, and
        // restated in parentheses only at the start of a system.
        if (tieEnd && ev.x > firstEventX + 0.01) continue;
        final size = ev.isGrace ? _fretFontSize * 0.7 : _fretFontSize;
        final tp = _text(fretLabel(note, p.fret, parenthesize: tieEnd), size);
        // Two tones of one chord on the same string (a source can say so)
        // are set side by side rather than on top of each other.
        var x = ev.centerX;
        for (final other in labels) {
          if (identical(other.ev, ev) && other.string == p.string) {
            x = math.max(
              x,
              other.x + other.tp.width / 2 + tp.width / 2 + staffSpace * 0.3,
            );
          }
        }
        labels.add((ev: ev, note: note, string: p.string, tp: tp, x: x));
      }
    }

    _drawLines(canvas, elements, labels);

    for (final pe in elements) {
      final e = pe.element;
      if (e is Clef) {
        _drawClef(canvas, pe.position.dx);
      } else if (e is TimeSignature && style.showTimeSignature) {
        _drawTimeSignature(canvas, e, pe.position.dx);
      }
    }

    for (final l in labels) {
      _paintCentered(canvas, l.tp, l.x, metrics.lineY(l.string, middleY));
    }

    if (style.showRhythm) _drawRhythm(canvas, evs, engine);
    _drawTechniques(canvas, evs);
  }

  void _drawMeasureNumber(
    Canvas canvas,
    List<PositionedElement> elements,
    Map<int, int> measureNumbers,
  ) {
    PositionedElement? first;
    for (final pe in elements) {
      if (pe.measureIndex < 0) continue;
      if (first == null ||
          pe.measureIndex < first.measureIndex ||
          (pe.measureIndex == first.measureIndex &&
              pe.position.dx < first.position.dx)) {
        first = pe;
      }
    }
    if (first == null) return;
    final number = measureNumbers[first.measureIndex];
    if (number == null || number <= 1) return;
    final base = TextStyle(
      fontSize: staffSpace * 0.9,
      color: theme.textColor ?? theme.staffLineColor,
      fontWeight: FontWeight.w500,
    );
    final override = theme.measureNumberTextStyle;
    final textStyle = override == null ? base : base.merge(override);
    final tp = TextPainter(
      text: TextSpan(text: '$number', style: textStyle.withMusicTextFallback()),
      textDirection: TextDirection.ltr,
    )..layout();
    final top = _topY - metrics.techniqueRoom;
    paintTextPainter(
      canvas,
      tp,
      Offset(first.position.dx, top - staffSpace * 0.6 - tp.height),
    );
  }

  void _drawLines(
    Canvas canvas,
    List<PositionedElement> elements,
    List<({TabEvent ev, Note note, int string, TextPainter tp, double x})>
    labels,
  ) {
    final thin =
        metadata.getEngravingDefault('thinBarlineThickness', 0.16) * staffSpace;
    final thick =
        metadata.getEngravingDefault('thickBarlineThickness', 0.5) * staffSpace;
    var maxX = 0.0;
    double? lastBarX;
    BarlineType? lastBarType;
    for (final pe in elements) {
      maxX = math.max(maxX, pe.position.dx);
      if (pe.element case final Barline b) {
        lastBarX = pe.position.dx;
        lastBarType = b.type;
      }
    }
    final contentEnd = maxX + staffSpace * 0.8;
    double endX;
    if (lastBarX != null && lastBarX >= maxX - 0.5) {
      endX = switch (lastBarType) {
        BarlineType.final_ ||
        BarlineType.lightHeavy => lastBarX + staffSpace * 0.45 + thick + thin,
        BarlineType.double ||
        BarlineType.lightLight => lastBarX + staffSpace * 0.45 + thin * 0.5,
        _ => lastBarX + thin * 0.5,
      };
    } else {
      endX = contentEnd;
    }

    final gaps = <int, List<(double, double)>>{};
    for (final l in labels) {
      final pad = staffSpace * 0.12;
      final half = l.tp.width / 2 + pad;
      gaps.putIfAbsent(l.string, () => []).add((l.x - half, l.x + half));
    }

    final paint = Paint()
      ..color = theme.staffLineColor
      ..strokeWidth =
          metadata.getEngravingDefault('staffLineThickness', 0.13) * staffSpace
      ..style = PaintingStyle.stroke;
    for (var s = 1; s <= metrics.stringCount; s++) {
      final y = metrics.lineY(s, middleY);
      final cuts = (gaps[s] ?? const <(double, double)>[]).toList()
        ..sort((a, b) => a.$1.compareTo(b.$1));
      var from = 0.0;
      for (final (a, b) in cuts) {
        if (a > from) {
          canvas.drawLine(Offset(from, y), Offset(math.min(a, endX), y), paint);
        }
        from = math.max(from, b);
      }
      if (from < endX) canvas.drawLine(Offset(from, y), Offset(endX, y), paint);
    }
  }

  void _drawClef(Canvas canvas, double x) {
    final name = metrics.stringCount <= 4 ? '4stringTabClef' : '6stringTabClef';
    final glyphHeight = metadata.getGlyphHeight(name);
    final target = math.max(
      staffSpace * 2.0,
      (metrics.stringCount - 1) * metrics.lineGap * 0.8,
    );
    final natural = (glyphHeight > 0 ? glyphHeight : 6.0) * staffSpace;
    final fontSize = staffSpace * 4.0 * target / natural;
    _glyph(canvas, name, Offset(x, middleY), fontSize, color: theme.clefColor);
  }

  void _drawTimeSignature(Canvas canvas, TimeSignature ts, double x) {
    if (ts.isFreeTime) return;
    final scale = math.min(
      style.lineSpacing,
      (metrics.stringCount - 1) * style.lineSpacing / 4,
    );
    final fontSize = staffSpace * 4.0 * scale;
    final color = theme.timeSignatureColor;
    if (ts.displayCommonTimeSignatureGlyphs &&
        ts.denominator == ts.numerator &&
        (ts.numerator == 4 || ts.numerator == 2)) {
      _glyph(
        canvas,
        ts.numerator == 4 ? 'timeSigCommon' : 'timeSigCutCommon',
        Offset(x, middleY),
        fontSize,
        color: color,
      );
      return;
    }
    double widthOf(String digits) {
      var w = 0.0;
      for (final d in digits.split('')) {
        w += metadata.getGlyphWidth('timeSig$d') * staffSpace * scale;
      }
      return w;
    }

    final top = '${ts.numerator}';
    final bottom = '${ts.denominator}';
    final width = math.max(widthOf(top), widthOf(bottom));
    void row(String digits, double cy) {
      var dx = x + (width - widthOf(digits)) / 2;
      for (final d in digits.split('')) {
        _glyph(canvas, 'timeSig$d', Offset(dx, cy), fontSize, color: color);
        dx += metadata.getGlyphWidth('timeSig$d') * staffSpace * scale;
      }
    }

    row(top, middleY - staffSpace * scale);
    row(bottom, middleY + staffSpace * scale);
  }

  // --- Rhythm ---------------------------------------------------------------

  static int beamCount(Duration d) {
    final v = d.type.value;
    if (v > DurationType.eighth.value + 1e-9) return 0;
    var n = 0;
    var x = v;
    while (x < 0.25 - 1e-9) {
      x *= 2;
      n++;
    }
    return n;
  }

  double get _stemTop => _bottomY + metrics.lineGap * 0.5;
  double get _stemBottom => _stemTop + style.stemLength * staffSpace;

  void _drawRhythm(Canvas canvas, List<TabEvent> evs, LayoutEngine? engine) {
    final stemColor = theme.stemColor;
    final stemWidth =
        metadata.getEngravingDefault('stemThickness', 0.12) * staffSpace;
    final stemPaint = Paint()
      ..color = stemColor
      ..strokeWidth = stemWidth;
    final beamPaint = Paint()..color = theme.beamColor ?? stemColor;
    final beamThickness =
        metadata.getEngravingDefault('beamThickness', 0.5) * staffSpace;
    final beamStep = staffSpace * 0.75;

    // Beam groups: the author's beams when the bar has any, else one group
    // per beat of eighths and shorter.
    final groups = beamGroups(evs, engine: engine);
    final grouped = <TabEvent>{for (final g in groups) ...g};

    for (final ev in evs) {
      if (ev.isRest) {
        if (style.showRests) _drawRest(canvas, ev);
        continue;
      }
      if (ev.isGrace) continue;
      final type = ev.duration.type;
      if (type.value >= DurationType.whole.value) {
        _drawDots(canvas, ev, _stemTop + staffSpace * 0.6);
        continue;
      }
      final bottom = type == DurationType.half
          ? _stemTop + (_stemBottom - _stemTop) * 0.55
          : _stemBottom;
      canvas.drawLine(
        Offset(ev.centerX, _stemTop),
        Offset(ev.centerX, bottom),
        stemPaint,
      );
      _drawDots(canvas, ev, bottom - staffSpace * 0.3);
      final beams = beamCount(ev.duration);
      if (beams > 0 && !grouped.contains(ev)) {
        final flag = switch (beams) {
          1 => 'flag8thUp',
          2 => 'flag16thUp',
          3 => 'flag32ndUp',
          4 => 'flag64thUp',
          _ => 'flag128thUp',
        };
        // An up-flag reads correctly hanging off the BOTTOM of a downward
        // rhythm stem only when mirrored; the down-flags are drawn from the
        // stem end instead.
        final down = flag.replaceAll('Up', 'Down');
        _glyph(
          canvas,
          down,
          Offset(ev.centerX - stemWidth / 2, bottom),
          staffSpace * 4,
          color: stemColor,
        );
      }
    }

    for (final g in groups) {
      final counts = [for (final e in g) beamCount(e.duration)];
      final maxLevel = counts.reduce(math.max);
      for (var level = 0; level < maxLevel; level++) {
        final y = _stemBottom - level * beamStep;
        Rect bar(double a, double b) =>
            Rect.fromLTRB(a, y - beamThickness, b, y);
        var i = 0;
        while (i < g.length) {
          if (counts[i] <= level) {
            i++;
            continue;
          }
          var j = i;
          while (j + 1 < g.length && counts[j + 1] > level) {
            j++;
          }
          if (j > i) {
            canvas.drawRect(
              bar(g[i].centerX - stemWidth / 2, g[j].centerX + stemWidth / 2),
              beamPaint,
            );
          } else {
            // A lone shorter value inside the group: a stub toward its
            // neighbour (right, unless it is the last note).
            final stub = staffSpace * 0.9;
            final x = g[i].centerX;
            final toRight = i < g.length - 1;
            canvas.drawRect(
              toRight
                  ? bar(x - stemWidth / 2, x + stub)
                  : bar(x - stub, x + stemWidth / 2),
              beamPaint,
            );
          }
          i = j + 1;
        }
      }
    }

    _drawTupletNumbers(canvas, evs);
  }

  /// Beam groups of [evs]: consecutive beamable events of one voice and bar.
  ///
  /// Where [engine] has decided the bar's beams (its automatic grouping, or
  /// the author's own beams read through `LayoutEngine.beamOf`, ADR-005),
  /// those are followed, so a tab staff beams exactly like the notation staff
  /// it is linked to; otherwise eighths and shorter are grouped per beat (a
  /// quarter in simple time, a dotted quarter in compound time).
  List<List<TabEvent>> beamGroups(List<TabEvent> evs, {LayoutEngine? engine}) {
    final byBar = <(int, int), List<TabEvent>>{};
    for (final e in evs) {
      if (e.isGrace) continue;
      byBar.putIfAbsent((e.measureIndex, e.voice), () => []).add(e);
    }
    final out = <List<TabEvent>>[];
    for (final list in byBar.values) {
      list.sort((a, b) => a.onset.compareTo(b.onset));
      BeamType? authored(TabEvent e) {
        if (engine == null) return null;
        final el = e.element;
        if (el is Note) return engine.beamOf(el);
        if (el is Chord) return engine.beamOf(el.notes.first);
        return null;
      }

      final hasAuthored = list.any((e) => authored(e) != null);
      var current = <TabEvent>[];
      void flush() {
        if (current.length > 1) out.add(current);
        current = <TabEvent>[];
      }

      if (hasAuthored) {
        for (final e in list) {
          final b = authored(e);
          if (b == null || beamCount(e.duration) == 0) {
            flush();
            continue;
          }
          if (b == BeamType.start) flush();
          current.add(e);
          if (b == BeamType.end) flush();
        }
        flush();
        continue;
      }

      final beat = _beatLength(list);
      int? beatOf(TabEvent e) => (e.onset / beat + 1e-6).floor();
      int? currentBeat;
      for (final e in list) {
        if (e.isRest || beamCount(e.duration) == 0) {
          flush();
          currentBeat = null;
          continue;
        }
        final b = beatOf(e);
        // Tuplet members beam together whatever the beat says.
        final sameTuplet =
            current.isNotEmpty &&
            e.tuplet != null &&
            identical(current.last.tuplet, e.tuplet);
        if (current.isNotEmpty && b != currentBeat && !sameTuplet) flush();
        current.add(e);
        currentBeat = b;
      }
      flush();
    }
    return out;
  }

  /// Beat length in whole notes for the bar holding [list]: a dotted quarter
  /// for compound eighth-note meters, else a quarter.
  double _beatLength(List<TabEvent> list) {
    final total = list.fold<double>(
      0,
      (a, e) => math.max(a, e.onset + e.duration.realValue),
    );
    // 6/8, 9/8, 12/8 are 0.75, 1.125, 1.5 whole notes; detect the eighth
    // grid of a compound meter from the bar length when nothing else tells.
    final eighths = (total * 8).round();
    final compound =
        eighths >= 6 && eighths % 3 == 0 && (total * 8 - eighths).abs() < 1e-6;
    return compound ? 0.375 : 0.25;
  }

  void _drawDots(Canvas canvas, TabEvent ev, double y) {
    final dots = ev.duration.dots;
    if (dots == 0) return;
    final paint = Paint()..color = theme.stemColor;
    for (var i = 0; i < dots; i++) {
      canvas.drawCircle(
        Offset(ev.centerX + staffSpace * (0.55 + 0.45 * i), y),
        staffSpace * 0.17,
        paint,
      );
    }
  }

  void _drawRest(Canvas canvas, TabEvent ev) {
    final type = ev.duration.type;
    final y = switch (type) {
      DurationType.whole => middleY - staffSpace,
      DurationType.half => middleY,
      _ => middleY,
    };
    _glyph(
      canvas,
      type.restGlyphName,
      Offset(ev.x, y),
      staffSpace * 4,
      color: theme.restColor,
    );
  }

  void _drawTupletNumbers(Canvas canvas, List<TabEvent> evs) {
    final seen = <Tuplet>{};
    for (final ev in evs) {
      final t = ev.tuplet;
      if (t == null || !seen.add(t)) continue;
      final members = [
        for (final e in evs)
          if (identical(e.tuplet, t)) e,
      ];
      final left = members.first.centerX;
      final right = members.last.centerX;
      final number = t.actualNotes;
      final tp = _text(
        '$number',
        staffSpace * 1.2,
        color: theme.tupletColor ?? _ink,
      );
      _paintCentered(
        canvas,
        tp,
        (left + right) / 2,
        _stemBottom + staffSpace * 0.9,
      );
    }
  }

  // --- Techniques -----------------------------------------------------------

  void _drawTechniques(Canvas canvas, List<TabEvent> evs) {
    final top = _topY;
    final paint = Paint()
      ..color = theme.articulationColor
      ..strokeWidth = staffSpace * 0.12
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final fill = Paint()..color = theme.articulationColor;
    final labelSize = staffSpace * 1.05;
    final rowY = top - staffSpace * 1.0;
    final bendTipY = top - staffSpace * 1.6;
    bool usesRow(Note n) {
      final t = n.tabTechniques;
      return t != null &&
          (t.tap ||
              t.vibrato ||
              t.harmonic == TabHarmonic.artificial ||
              t.harmonic == TabHarmonic.pinch);
    }

    // A P.M. / let ring line sits just above whatever the notes under it
    // put above the staff, not at one height for the whole system.
    double spanY(double x1, double x2) {
      final under = [
        for (final e in evs)
          if (e.centerX >= x1 - 1 && e.centerX <= x2 + 1) ...e.notes,
      ];
      if (under.any((n) => n.tabTechniques?.bend != null)) {
        return top - staffSpace * 3.6;
      }
      if (under.any(usesRow)) return top - staffSpace * 2.4;
      return top - staffSpace * 1.1;
    }

    // Sorted by x so "the next note on this string" is the next in the list.
    final ordered = [...evs]..sort((a, b) => a.x.compareTo(b.x));

    double halfWidth(TabEvent ev, Note n) {
      final p = ev.placements[n];
      final label = p == null ? '0' : fretLabel(n, p.fret);
      return _text(label, _fretFontSize).width / 2;
    }

    ({TabEvent ev, Note note})? nextOnString(int index, int string) {
      final from = ordered[index];
      for (var j = index + 1; j < ordered.length; j++) {
        final ev = ordered[j];
        if (ev.voice != from.voice) continue;
        if (ev.isRest) return null;
        for (final n in ev.notes) {
          if (ev.placements[n]?.string == string) return (ev: ev, note: n);
        }
      }
      return null;
    }

    for (var i = 0; i < ordered.length; i++) {
      final ev = ordered[i];
      var rowUsed = false;
      for (final note in ev.notes) {
        final t = note.tabTechniques;
        final p = ev.placements[note];
        if (t == null || p == null) continue;
        final y = metrics.lineY(p.string, middleY);
        final hw = halfWidth(ev, note);
        final cx = ev.centerX;
        final textHalf = _fretFontSize * 0.36;

        // Hammer-on / pull-off: an arc above the two frets, H or P on top.
        if (t.legato != null) {
          final next = nextOnString(i, p.string);
          final x1 = cx;
          final x2 = next?.ev.centerX ?? (cx + staffSpace * 2.5);
          final yArc = y - textHalf - staffSpace * 0.25;
          final h = math.min(staffSpace * 0.9, (x2 - x1) * 0.25);
          final path = newPath()
            ..moveTo(x1, yArc)
            ..quadraticBezierTo((x1 + x2) / 2, yArc - h * 2, x2, yArc);
          canvas.drawPath(path, paint);
          final nextFret = next == null
              ? null
              : next.ev.placements[next.note]?.fret;
          final letter = nextFret == null
              ? (t.legato == TabLegato.hammerOn ? 'H' : 'P')
              : (nextFret > p.fret ? 'H' : 'P');
          final tp = _text(letter, staffSpace * 0.9);
          _paintCentered(
            canvas,
            tp,
            (x1 + x2) / 2,
            yArc - h - staffSpace * 0.55,
          );
        }

        // Slides.
        final slide = t.slide;
        if (slide != null) {
          final rise = metrics.lineGap * 0.22;
          if (slide.connectsToNext) {
            final next = nextOnString(i, p.string);
            if (next != null) {
              final nextFret = next.ev.placements[next.note]?.fret ?? p.fret;
              final up = nextFret >= p.fret;
              final x1 = cx + hw + staffSpace * 0.15;
              final x2 =
                  next.ev.centerX -
                  halfWidth(next.ev, next.note) -
                  staffSpace * 0.15;
              canvas.drawLine(
                Offset(x1, up ? y + rise : y - rise),
                Offset(x2, up ? y - rise : y + rise),
                paint,
              );
              if (slide == TabSlide.legato) {
                final yArc = y - textHalf - staffSpace * 0.25;
                final path = newPath()
                  ..moveTo(cx, yArc)
                  ..quadraticBezierTo(
                    (cx + next.ev.centerX) / 2,
                    yArc - staffSpace * 1.2,
                    next.ev.centerX,
                    yArc,
                  );
                canvas.drawPath(path, paint);
              }
            }
          } else {
            final len = staffSpace * 1.1;
            switch (slide) {
              case TabSlide.inFromBelow:
                final x2 = cx - hw - staffSpace * 0.12;
                canvas.drawLine(
                  Offset(x2 - len, y + rise),
                  Offset(x2, y - rise),
                  paint,
                );
              case TabSlide.inFromAbove:
                final x2 = cx - hw - staffSpace * 0.12;
                canvas.drawLine(
                  Offset(x2 - len, y - rise),
                  Offset(x2, y + rise),
                  paint,
                );
              case TabSlide.outDownwards:
                final x1 = cx + hw + staffSpace * 0.12;
                canvas.drawLine(
                  Offset(x1, y - rise),
                  Offset(x1 + len, y + rise),
                  paint,
                );
              case TabSlide.outUpwards:
                final x1 = cx + hw + staffSpace * 0.12;
                canvas.drawLine(
                  Offset(x1, y + rise),
                  Offset(x1 + len, y - rise),
                  paint,
                );
              case TabSlide.shift:
              case TabSlide.legato:
                break;
            }
          }
        }

        // Bend: a curve from the fret up to an arrow above the staff, with
        // the amount over the arrow; a release curves back down.
        final bend = t.bend;
        if (bend != null) {
          final startX = bend.preBend ? cx : cx + hw + staffSpace * 0.1;
          final startY = bend.preBend ? y - textHalf - staffSpace * 0.2 : y;
          final tipX = bend.preBend ? cx : startX + staffSpace * 1.3;
          final path = newPath()..moveTo(startX, startY);
          if (bend.preBend) {
            path.lineTo(tipX, bendTipY + staffSpace * 0.45);
          } else {
            path.quadraticBezierTo(
              tipX,
              startY,
              tipX,
              bendTipY + staffSpace * 0.45,
            );
          }
          canvas.drawPath(path, paint);
          _arrowHead(canvas, fill, Offset(tipX, bendTipY), up: true);
          final label = _text(bend.label, labelSize);
          _paintCentered(canvas, label, tipX, bendTipY - staffSpace * 0.75);
          if (bend.release) {
            final endX = tipX + staffSpace * 1.3;
            final endY = y - textHalf - staffSpace * 0.3;
            final back = newPath()
              ..moveTo(tipX, bendTipY + staffSpace * 0.1)
              ..quadraticBezierTo(
                endX,
                bendTipY,
                endX,
                endY - staffSpace * 0.4,
              );
            canvas.drawPath(back, paint);
            _arrowHead(canvas, fill, Offset(endX, endY), up: false);
          }
        }

        // One-row marks above the staff.
        if (!rowUsed) {
          String? mark;
          if (t.tap) {
            mark = 'T';
          } else if (t.harmonic == TabHarmonic.artificial) {
            mark = 'A.H.';
          } else if (t.harmonic == TabHarmonic.pinch) {
            mark = 'P.H.';
          }
          if (mark != null) {
            _paintCentered(canvas, _text(mark, labelSize), cx, rowY);
            rowUsed = true;
          }
          if (t.vibrato) {
            final next = i + 1 < ordered.length ? ordered[i + 1] : null;
            // The wave covers the note's own duration, never the next
            // note's marks: it stops a space short of the next event and
            // is at most four spaces long.
            final endX = math.min(
              next != null ? next.x - staffSpace : cx + staffSpace * 2.5,
              cx + staffSpace * 4,
            );
            // After a bend the wave continues from the arrow's height, to
            // the right of it; otherwise it sits on the row above the staff.
            final bent = t.bend != null;
            final y0 = bent
                ? bendTipY
                : (mark == null ? rowY : rowY - staffSpace * 1.1);
            final x0 = bent
                ? cx + hw + staffSpace * (t.bend!.preBend ? 0.6 : 1.9)
                : cx - staffSpace * 0.3;
            _vibrato(canvas, x0, math.max(endX, x0 + staffSpace * 1.2), y0);
            rowUsed = true;
          }
        }
      }
    }

    _drawSpans(
      canvas,
      ordered,
      (n) => n.tabTechniques?.palmMute ?? false,
      'P.M.',
      spanY,
      labelSize,
    );
    final palmMuted = [
      for (final e in ordered)
        if (e.notes.any((n) => n.tabTechniques?.palmMute ?? false)) e.centerX,
    ];
    _drawSpans(
      canvas,
      ordered,
      (n) => n.tabTechniques?.letRing ?? false,
      'let ring',
      (x1, x2) =>
          spanY(x1, x2) -
          (palmMuted.any((x) => x >= x1 - 1 && x <= x2 + 1)
              ? staffSpace * 1.2
              : 0),
      labelSize,
    );
  }

  /// Runs of consecutive events whose notes carry [flag], drawn as [label]
  /// followed by a dashed line and an end tick.
  void _drawSpans(
    Canvas canvas,
    List<TabEvent> ordered,
    bool Function(Note) flag,
    String label,
    double Function(double x1, double x2) yFor,
    double size,
  ) {
    final paint = Paint()
      ..color = theme.textColor ?? _ink
      ..strokeWidth = staffSpace * 0.1;
    var i = 0;
    final notes = [
      for (final e in ordered)
        if (!e.isRest) e,
    ];
    while (i < notes.length) {
      if (!notes[i].notes.any(flag)) {
        i++;
        continue;
      }
      var j = i;
      while (j + 1 < notes.length && notes[j + 1].notes.any(flag)) {
        j++;
      }
      final tp = _text(label, size, color: theme.textColor ?? _ink);
      final y = yFor(notes[i].centerX, notes[j].centerX);
      final startX = notes[i].centerX - tp.width / 2;
      _paintCentered(canvas, tp, notes[i].centerX, y);
      final lineStart = startX + tp.width + staffSpace * 0.3;
      final lineEnd = notes[j].centerX + staffSpace * 0.8;
      var x = lineStart;
      final dash = staffSpace * 0.45;
      while (x < lineEnd) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + dash, lineEnd), y),
          paint,
        );
        x += dash * 2;
      }
      if (lineEnd > lineStart) {
        canvas.drawLine(
          Offset(lineEnd, y - staffSpace * 0.4),
          Offset(lineEnd, y + staffSpace * 0.4),
          paint,
        );
      }
      i = j + 1;
    }
  }

  void _arrowHead(Canvas canvas, Paint fill, Offset tip, {required bool up}) {
    final w = staffSpace * 0.3;
    final h = staffSpace * 0.5;
    final dir = up ? 1.0 : -1.0;
    final path = newPath()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - w, tip.dy + h * dir)
      ..lineTo(tip.dx + w, tip.dy + h * dir)
      ..close();
    canvas.drawPath(path, fill);
  }

  void _vibrato(Canvas canvas, double x1, double x2, double y) {
    final paint = Paint()
      ..color = theme.ornamentColor ?? theme.articulationColor
      ..strokeWidth = staffSpace * 0.16
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    final step = staffSpace * 0.35;
    final amp = staffSpace * 0.22;
    final path = newPath()..moveTo(x1, y);
    var x = x1;
    var upPhase = true;
    while (x + step <= x2) {
      x += step;
      path.lineTo(x, y + (upPhase ? -amp : amp));
      upPhase = !upPhase;
    }
    canvas.drawPath(path, paint);
  }

  // --- Hit testing ----------------------------------------------------------

  /// The note whose fret is nearest [point] (in the same coordinates as
  /// [render]), within [tolerance] pixels, with its event.
  ({Note note, TabEvent event, double distance})? hitTest(
    List<PositionedElement> elements,
    LayoutEngine? engine,
    Offset point, {
    required double tolerance,
  }) {
    ({Note note, TabEvent event, double distance})? best;
    for (final ev in events(elements, engine)) {
      for (final n in ev.notes) {
        final p = ev.placements[n];
        if (p == null) continue;
        final box = Rect.fromCenter(
          center: Offset(ev.centerX, metrics.lineY(p.string, middleY)),
          width: staffSpace * 1.4,
          height: metrics.lineGap,
        );
        final dx = point.dx < box.left
            ? box.left - point.dx
            : (point.dx > box.right ? point.dx - box.right : 0.0);
        final dy = point.dy < box.top
            ? box.top - point.dy
            : (point.dy > box.bottom ? point.dy - box.bottom : 0.0);
        final d = math.sqrt(dx * dx + dy * dy);
        if (d <= tolerance && (best == null || d < best.distance)) {
          best = (note: n, event: ev, distance: d);
        }
      }
    }
    return best;
  }
}
