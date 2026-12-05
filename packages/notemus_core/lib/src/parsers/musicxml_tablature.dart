// lib/src/parsers/musicxml_tablature.dart
//
// MusicXML tablature, read and written: the string and fret of a note
// (`<technical><string>`/`<fret>`), the fretted-string techniques
// (`<hammer-on>`, `<pull-off>`, `<bend>`, `<harmonic>`, `<tap>`, `<slide>`,
// the slide-in/out articulations, `x` and parenthesised noteheads) and the
// staff's tuning (`<staff-details><staff-tuning>`, `<capo>`).
//
// Kept apart from parser_support.dart so the importer and the exporter each
// call in at one point.

import 'dart:math' as math;

import 'package:xml/xml.dart';

import '../../core/core.dart';

int? _int(String? text) => text == null ? null : int.tryParse(text.trim());

/// A finite double, or null: `Infinity` and `NaN` parse but mean nothing here.
double? _finite(String? text) {
  final v = text == null ? null : double.tryParse(text.trim());
  return v != null && v.isFinite ? v : null;
}

String _norm(String text) =>
    text.trim().toLowerCase().replaceAll(RegExp(r'[\s_.\-]+'), ' ').trim();

/// The tablature reading of a MusicXML `<note>`: its string and fret, and the
/// techniques it carries. All three are null for a note with none of them.
({int? string, int? fret, TabTechniques? techniques}) musicXmlTabOf(
  XmlElement note,
) {
  int? string;
  int? fret;
  TabLegato? legato;
  TabSlide? slide;
  TabBend? bend;
  TabHarmonic? harmonic;
  var vibrato = false;
  var palmMute = false;
  var letRing = false;
  var deadNote = false;
  var ghostNote = false;
  var tap = false;
  var startsSlur = false;

  for (final notations in note.findElements('notations')) {
    for (final slur in notations.findElements('slur')) {
      if (slur.getAttribute('type') == 'start') startsSlur = true;
    }
    for (final s in notations.findElements('slide')) {
      if (s.getAttribute('type') == 'start') slide = TabSlide.shift;
    }
    for (final technical in notations.findElements('technical')) {
      for (final child in technical.childElements) {
        switch (child.name.local) {
          case 'string':
            string = _int(child.innerText) ?? string;
          case 'fret':
            fret = _int(child.innerText) ?? fret;
          case 'hammer-on':
            if (child.getAttribute('type') == 'start') {
              legato = TabLegato.hammerOn;
            }
          case 'pull-off':
            if (child.getAttribute('type') == 'start') {
              legato = TabLegato.pullOff;
            }
          case 'bend':
            final alter = _finite(child.getElement('bend-alter')?.innerText);
            final release = child.getElement('release') != null;
            final pre = child.getElement('pre-bend') != null;
            // A release-only <bend> with a negative alter belongs to the
            // NEXT note in some exporters; the bend itself is the positive
            // amount.
            // Capped at two octaves; a larger bend is a typo, not a bend.
            final amount = math.min((alter ?? 2).abs(), 24.0);
            if (amount > 0) {
              bend = TabBend(semitones: amount, release: release, preBend: pre);
            }
          case 'harmonic':
            harmonic = child.getElement('artificial') != null
                ? TabHarmonic.artificial
                : TabHarmonic.natural;
          case 'tap':
            tap = true;
          case 'other-technical':
            final smufl = child.getAttribute('smufl') ?? '';
            switch (_norm(child.innerText)) {
              case 'palm mute':
              case 'pm':
              case 'p m':
                palmMute = true;
              case 'let ring':
                letRing = true;
              case 'vibrato':
                vibrato = true;
              case 'pinch harmonic':
              case 'ph':
              case 'p h':
                harmonic = TabHarmonic.pinch;
              case 'dead note':
                deadNote = true;
              case 'ghost note':
                ghostNote = true;
              case 'legato slide':
                slide = TabSlide.legato;
              default:
                if (smufl == 'guitarPalmMute') palmMute = true;
                if (smufl.startsWith('guitarVibrato')) vibrato = true;
            }
        }
      }
    }
    for (final articulations in notations.findElements('articulations')) {
      for (final child in articulations.childElements) {
        switch (child.name.local) {
          case 'scoop':
            slide = TabSlide.inFromBelow;
          case 'plop':
            slide = TabSlide.inFromAbove;
          case 'falloff':
            slide = TabSlide.outDownwards;
          case 'doit':
            slide = TabSlide.outUpwards;
        }
      }
    }
    for (final ornaments in notations.findElements('ornaments')) {
      for (final child in ornaments.childElements) {
        final name = child.name.local;
        if (name == 'other-ornament' &&
            (_norm(child.innerText) == 'vibrato' ||
                (child.getAttribute('smufl') ?? '').startsWith(
                  'guitarVibrato',
                ))) {
          vibrato = true;
        }
      }
    }
  }

  final isTab = string != null || fret != null;
  // A wavy line on a fretted note is its vibrato; on a note without
  // tablature it stays the trill extension the ornament reader makes of it.
  if (isTab) {
    for (final notations in note.findElements('notations')) {
      for (final ornaments in notations.findElements('ornaments')) {
        for (final wavy in ornaments.findElements('wavy-line')) {
          if (wavy.getAttribute('type') == 'start') vibrato = true;
        }
      }
    }
  }

  final notehead = note.getElement('notehead');
  if (notehead != null) {
    if (notehead.innerText.trim() == 'x' && isTab) deadNote = true;
    if (notehead.getAttribute('parentheses') == 'yes' && isTab) {
      ghostNote = true;
    }
  }
  if (slide == TabSlide.shift && startsSlur) slide = TabSlide.legato;

  final techniques = TabTechniques(
    legato: legato,
    slide: slide,
    bend: bend,
    harmonic: harmonic,
    vibrato: vibrato,
    palmMute: palmMute,
    letRing: letRing,
    deadNote: deadNote,
    ghostNote: ghostNote,
    tap: tap,
  );
  return (
    string: string,
    fret: fret,
    techniques: techniques.isEmpty ? null : techniques,
  );
}

/// The tuning and capo a part declares for staff [staffNumber] (or its first
/// declaration when null) in `<staff-details>`, or a null tuning when none
/// is declared.
///
/// MusicXML numbers `<staff-tuning line>` from the BOTTOM line up, so line 1
/// is the lowest string; the model numbers strings from the top.
({TabTuning? tuning, int capo}) musicXmlStaffTuning(
  Iterable<XmlElement> parts, {
  int? staffNumber,
}) {
  for (final part in parts) {
    for (final details in part.findAllElements('staff-details')) {
      if (staffNumber != null) {
        final declared = _int(details.getAttribute('number')) ?? 1;
        if (declared != staffNumber) continue;
      }
      final tunings = details.findElements('staff-tuning').toList();
      final capo = _int(details.getElement('capo')?.innerText) ?? 0;
      if (tunings.isEmpty) {
        if (capo > 0) return (tuning: null, capo: capo);
        continue;
      }
      final lines =
          _int(details.getElement('staff-lines')?.innerText) ?? tunings.length;
      final strings = <TabString>[];
      for (final t in tunings) {
        final line = _int(t.getAttribute('line'));
        final step = t.getElement('tuning-step')?.innerText.trim();
        final octave = _int(t.getElement('tuning-octave')?.innerText);
        if (line == null || step == null || step.isEmpty || octave == null) {
          continue;
        }
        final alter =
            _finite(t.getElement('tuning-alter')?.innerText)?.round() ?? 0;
        // A line outside the staff names no string.
        if (line < 1 || line > lines) continue;
        strings.add(
          TabString(
            number: lines - line + 1,
            pitchName: step.toUpperCase(),
            octave: octave,
            alter: alter,
          ),
        );
      }
      if (strings.isEmpty) continue;
      strings.sort((a, b) => a.number.compareTo(b.number));
      return (
        tuning: TabTuning(name: 'MusicXML', strings: strings),
        capo: capo,
      );
    }
  }
  return (tuning: null, capo: 0);
}

// ---------------------------------------------------------------------------
// Export
// ---------------------------------------------------------------------------

/// The notes of [elements] (one voice, in order) that END a hammer-on or a
/// pull-off, with the kind: the next note on the same string after a note
/// whose [TabTechniques.legato] is set.
Map<Note, TabLegato> musicXmlLegatoStops(Iterable<MusicalElement> elements) {
  final out = Map<Note, TabLegato>.identity();
  final pending = <int, TabLegato>{};
  void visit(MusicalElement e) {
    if (e is Tuplet) {
      e.elements.forEach(visit);
      return;
    }
    final notes = e is Note
        ? [e]
        : e is Chord
        ? e.notes
        : const <Note>[];
    if (e is Rest) pending.clear();
    for (final n in notes) {
      final s = n.tabString;
      if (s == null) continue;
      final open = pending.remove(s);
      if (open != null) out[n] = open;
      final start = n.tabTechniques?.legato;
      if (start != null) pending[s] = start;
    }
  }

  elements.forEach(visit);
  return out;
}

/// Writes `<notehead>` for a dead or ghost tab note. Call where MusicXML puts
/// `<notehead>`: after `<stem>`, before `<staff>` and `<beam>`.
void writeMusicXmlTabNotehead(XmlBuilder builder, Note note) {
  final t = note.tabTechniques;
  if (t == null) return;
  if (t.deadNote) {
    builder.element('notehead', nest: 'x');
  } else if (t.ghostNote) {
    builder.element(
      'notehead',
      nest: () {
        builder.attribute('parentheses', 'yes');
        builder.text('normal');
      },
    );
  }
}

/// Whether [note] has anything for `<technical>` beyond its techniques list.
bool hasMusicXmlTabTechnical(Note note, {TabLegato? legatoStop}) {
  final t = note.tabTechniques;
  return note.tabString != null ||
      note.tabFret != null ||
      legatoStop != null ||
      (t != null &&
          (t.legato != null ||
              t.bend != null ||
              t.harmonic != null ||
              t.tap ||
              t.palmMute ||
              t.letRing ||
              t.vibrato ||
              t.slide == TabSlide.legato ||
              t.deadNote ||
              t.ghostNote));
}

/// Writes the tablature children of `<technical>` for [note].
void writeMusicXmlTabTechnical(
  XmlBuilder builder,
  Note note, {
  TabLegato? legatoStop,
}) {
  final t = note.tabTechniques;
  void other(String text, String smufl) => builder.element(
    'other-technical',
    nest: () {
      builder.attribute('smufl', smufl);
      builder.text(text);
    },
  );
  if (t?.harmonic == TabHarmonic.natural ||
      t?.harmonic == TabHarmonic.artificial) {
    builder.element(
      'harmonic',
      nest: () => builder.element(
        t!.harmonic == TabHarmonic.natural ? 'natural' : 'artificial',
      ),
    );
  }
  if (note.tabFret != null) builder.element('fret', nest: note.tabFret);
  if (note.tabString != null) builder.element('string', nest: note.tabString);
  void legatoMark(TabLegato kind, String type) => builder.element(
    kind == TabLegato.hammerOn ? 'hammer-on' : 'pull-off',
    nest: () {
      builder.attribute('type', type);
      builder.text(kind == TabLegato.hammerOn ? 'H' : 'P');
    },
  );
  if (legatoStop != null) legatoMark(legatoStop, 'stop');
  if (t?.legato != null) legatoMark(t!.legato!, 'start');
  final bend = t?.bend;
  if (bend != null) {
    builder.element(
      'bend',
      nest: () {
        builder.element('bend-alter', nest: _number(bend.semitones));
        if (bend.preBend) builder.element('pre-bend');
        if (bend.release) builder.element('release');
      },
    );
  }
  if (t == null) return;
  if (t.tap) builder.element('tap');
  if (t.harmonic == TabHarmonic.pinch) {
    other('pinch harmonic', 'guitarPinchHarmonic');
  }
  if (t.palmMute) other('palm mute', 'guitarPalmMute');
  if (t.letRing) other('let ring', 'guitarLetRing');
  if (t.vibrato) other('vibrato', 'guitarVibratoStroke');
  if (t.slide == TabSlide.legato) other('legato slide', 'guitarSlideUp');
}

/// The slide-in/out articulation of [note] (`scoop`, `plop`, `falloff`,
/// `doit`), or null.
String? musicXmlSlideArticulation(Note note) =>
    switch (note.tabTechniques?.slide) {
      TabSlide.inFromBelow => 'scoop',
      TabSlide.inFromAbove => 'plop',
      TabSlide.outDownwards => 'falloff',
      TabSlide.outUpwards => 'doit',
      _ => null,
    };

/// Whether [note] starts a slide to the next note (`<slide type="start">`).
bool startsMusicXmlSlide(Note note) =>
    note.tabTechniques?.slide?.connectsToNext ?? false;

/// Writes `<staff-tuning>` (bottom line first) and `<capo>` for [staff].
void writeMusicXmlStaffTuning(XmlBuilder builder, Staff staff) {
  final tuning = staff.tabTuning;
  if (tuning != null) {
    final n = tuning.stringCount;
    final byNumber = [...tuning.strings]
      ..sort((a, b) => b.number.compareTo(a.number));
    for (final s in byNumber) {
      builder.element(
        'staff-tuning',
        nest: () {
          builder.attribute('line', '${n - s.number + 1}');
          builder.element('tuning-step', nest: s.pitchName.toUpperCase());
          if (s.alter != 0) builder.element('tuning-alter', nest: s.alter);
          builder.element('tuning-octave', nest: s.octave);
        },
      );
    }
  }
  if (staff.capo > 0) builder.element('capo', nest: staff.capo);
}

String _number(double v) =>
    v == v.roundToDouble() ? v.toInt().toString() : v.toString();

/// The notes of [elements] (one voice, in order) that END a slide: the next
/// note on the same string after a note starting a shift or legato slide.
Set<Note> musicXmlSlideStops(Iterable<MusicalElement> elements) {
  final out = Set<Note>.identity();
  final pending = <int>{};
  void visit(MusicalElement e) {
    if (e is Tuplet) {
      e.elements.forEach(visit);
      return;
    }
    if (e is Rest) pending.clear();
    final notes = e is Note
        ? [e]
        : e is Chord
        ? e.notes
        : const <Note>[];
    for (final n in notes) {
      final s = n.tabString;
      if (s == null) continue;
      if (pending.remove(s)) out.add(n);
      if (n.tabTechniques?.slide?.connectsToNext ?? false) pending.add(s);
    }
  }

  elements.forEach(visit);
  return out;
}
