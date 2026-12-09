// Regression tests for the MusicXML importer's bars and voices.
//
// Each group pins one cause found by tool/mxl_integrity.dart on the engraving
// bench corpus (OpenScore Lieder, CC0, and LilyPond's MusicXML test suite,
// MIT). The documents below are minimal and written by hand for these tests
// (Apache-2.0, like the rest of the repository); where a corpus file showed
// the problem, it is named.

import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

/// A one-part document around [measures].
String _doc(String measures) =>
    '''
<score-partwise version="4.0">
  <part-list><score-part id="P1"><part-name>P</part-name></score-part></part-list>
  <part id="P1">$measures</part>
</score-partwise>''';

String _attrs({
  int div = 2,
  String time = '<time><beats>4</beats><beat-type>4</beat-type></time>',
}) => '<attributes><divisions>$div</divisions>$time</attributes>';

String _n(
  String step,
  int octave,
  int duration,
  String type, {
  int? voice,
  int? staff,
  String extra = '',
  String notations = '',
  String before = '',
}) =>
    '<note>$before<pitch><step>$step</step><octave>$octave</octave></pitch>'
    '<duration>$duration</duration>${voice == null ? '' : '<voice>$voice</voice>'}'
    '<type>$type</type>$extra${staff == null ? '' : '<staff>$staff</staff>'}'
    '${notations.isEmpty ? '' : '<notations>$notations</notations>'}</note>';

String _grace(String step, int octave, {bool chord = false, int voice = 1}) =>
    '<note><grace/>${chord ? '<chord/>' : ''}<pitch><step>$step</step>'
    '<octave>$octave</octave></pitch><voice>$voice</voice>'
    '<type>eighth</type></note>';

String _rest(int duration, String type, {int? voice, int? staff}) =>
    '<note><rest/><duration>$duration</duration>'
    '${voice == null ? '' : '<voice>$voice</voice>'}<type>$type</type>'
    '${staff == null ? '' : '<staff>$staff</staff>'}</note>';

String _backup(int d) => '<backup><duration>$d</duration></backup>';

const _triplet =
    '<time-modification><actual-notes>3</actual-notes>'
    '<normal-notes>2</normal-notes></time-modification>';

/// Every voice of [m] as `(number, elements)`.
List<(int, List<MusicalElement>)> _voices(Measure m) => m is MultiVoiceMeasure
    ? [for (final v in m.sortedVoices) (v.number, v.elements)]
    : [(1, m.elements)];

/// `pitch@onset` (onset in quarter notes) of every non-grace note of [m],
/// sorted.
List<String> _onsets(Measure m) {
  final out = <String>[];
  void walk(
    List<MusicalElement> elements,
    double start,
    double scale,
    void Function(double) done,
  ) {
    var t = start;
    for (final e in elements) {
      if (e is Tuplet) {
        walk(
          e.elements,
          t,
          scale * e.normalNotes / e.actualNotes,
          (v) => t = v,
        );
        continue;
      }
      String at() => (t * 4).toStringAsFixed(3);
      if (e is Note && !e.isGraceNote) {
        out.add('${e.pitch.step}${e.pitch.octave}@${at()}');
      } else if (e is Chord && !e.isGraceChord) {
        for (final n in e.notes) {
          out.add('${n.pitch.step}${n.pitch.octave}@${at()}');
        }
      }
      t += Measure.musicalValueOf(e) * scale;
    }
    done(t);
  }

  for (final (_, list) in _voices(m)) {
    walk(list, 0, 1, (_) {});
  }
  return out..sort();
}

double _longestVoice(Measure m) =>
    m.musicalValueByVoice.values.fold(0.0, (a, b) => a > b ? a : b);

void main() {
  group('chord tones of a tuplet', () {
    // OpenScore Lieder 001 (staff 2, sextuplets 6:4): the tones of a chord
    // ending a tuplet escaped it as notes of their own.
    test('stay inside when the bracket stops on the base note', () {
      final xml = _doc('''
<measure number="1">${_attrs(time: '<time><beats>2</beats><beat-type>4</beat-type></time>', div: 3)}
  ${_n('C', 4, 1, 'eighth', extra: _triplet, notations: '<tuplet type="start"/>')}
  ${_n('D', 4, 1, 'eighth', extra: _triplet)}
  ${_n('E', 4, 1, 'eighth', extra: _triplet, notations: '<tuplet type="stop"/>')}
  ${_n('G', 4, 1, 'eighth', before: '<chord/>', extra: _triplet)}
  ${_n('C', 5, 1, 'eighth', before: '<chord/>', extra: _triplet)}
  ${_n('F', 4, 3, 'quarter')}
</measure>''');
      final warnings = <String>[];
      final m = MusicXMLParser.scoreFromMusicXML(
        xml,
        warnings: warnings,
      ).allStaves.single.measures.single;
      final tuplet = m.elements.whereType<Tuplet>().single;
      expect(tuplet.elements.last, isA<Chord>());
      expect((tuplet.elements.last as Chord).notes, hasLength(3));
      expect(_longestVoice(m), closeTo(0.5, 1e-9));
      expect(warnings, isEmpty);
    });

    test('stay inside an implicit tuplet that the base note completes', () {
      final xml = _doc('''
<measure number="1">${_attrs(time: '<time><beats>2</beats><beat-type>4</beat-type></time>', div: 3)}
  ${_n('C', 4, 1, 'eighth', extra: _triplet)}
  ${_n('D', 4, 1, 'eighth', extra: _triplet)}
  ${_n('E', 4, 1, 'eighth', extra: _triplet)}
  ${_n('G', 4, 1, 'eighth', before: '<chord/>', extra: _triplet)}
  ${_n('F', 4, 3, 'quarter')}
</measure>''');
      final m = MusicXMLParser.scoreFromMusicXML(
        xml,
      ).allStaves.single.measures.single;
      expect(_longestVoice(m), closeTo(0.5, 1e-9));
      expect(
        _onsets(m),
        ['C4@0.000', 'D4@0.333', 'E4@0.667', 'F4@1.000', 'G4@0.667']..sort(),
      );
    });
  });

  group('nested tuplets', () {
    // LilyPond's MusicXML test 23d (MIT): a 5:4 of sixteenths inside a 3:2
    // of eighths, whose notes declare `15:4` where their `<duration>` says
    // 15:8. The duration decides; the bar used to come out a sixth short.
    test('a ratio that contradicts <duration> yields to it', () {
      String tm(int a, int n) =>
          '<time-modification><actual-notes>$a</actual-notes>'
          '<normal-notes>$n</normal-notes></time-modification>';
      final e = _n('B', 4, 10, 'eighth', extra: tm(3, 2));
      final s = _n('B', 4, 4, '16th', extra: tm(15, 4));
      final xml = _doc('''
<measure number="1">${_attrs(div: 30, time: '<time><beats>2</beats><beat-type>4</beat-type></time>')}
  $e$e$s$s$s$s$s$e$e
</measure>''');
      final warnings = <String>[];
      final m = MusicXMLParser.scoreFromMusicXML(
        xml,
        warnings: warnings,
      ).allStaves.single.measures.single;
      expect(_longestVoice(m), closeTo(0.5, 1e-9));
      expect(warnings, isEmpty);
    });
  });

  group('grace notes', () {
    // OpenScore Lieder (22 files): a two-note grace chord counted its full
    // written value, so the bar was an eighth too long.
    test('a grace chord takes no time, in the model and in MIDI', () {
      final xml = _doc('''
<measure number="1">${_attrs(time: '<time><beats>2</beats><beat-type>4</beat-type></time>')}
  ${_grace('E', 4)}${_grace('G', 4, chord: true)}
  ${_n('D', 4, 2, 'quarter', voice: 1)}
  ${_n('F', 4, 2, 'quarter', voice: 1)}
</measure>''');
      final warnings = <String>[];
      final staff = MusicXMLParser.scoreFromMusicXML(
        xml,
        warnings: warnings,
      ).allStaves.single;
      final m = staff.measures.single;
      final graceChord = m.elements.whereType<Chord>().single;
      expect(graceChord.isGraceChord, isTrue);
      expect(Measure.musicalValueOf(graceChord), 0.0);
      expect(_longestVoice(m), closeTo(0.5, 1e-9));
      expect(warnings, isEmpty);

      final midi = MidiMapper.fromStaff(staff);
      final onsets = [
        for (final track in midi.tracks)
          for (final e in track.events)
            if (e.type == MidiEventType.noteOn) (e.note, e.tick),
      ];
      final ppq = midi.ticksPerQuarter;
      // D4 and F4 stay on their beats; the grace notes are played before D4.
      expect(onsets, contains((62, 0)));
      expect(onsets, contains((65, ppq)));
    });

    test('a grace note does not split a triplet written without a bracket', () {
      final xml = _doc('''
<measure number="1">${_attrs(time: '<time><beats>1</beats><beat-type>4</beat-type></time>', div: 3)}
  ${_n('C', 4, 1, 'eighth', extra: _triplet)}
  ${_grace('B', 4)}
  ${_n('D', 4, 1, 'eighth', extra: _triplet)}
  ${_n('E', 4, 1, 'eighth', extra: _triplet)}
</measure>''');
      final m = MusicXMLParser.scoreFromMusicXML(
        xml,
      ).allStaves.single.measures.single;
      final tuplets = m.elements.whereType<Tuplet>().toList();
      expect(tuplets, hasLength(1));
      expect(_longestVoice(m), closeTo(0.25, 1e-9));
    });
  });

  group('multi-staff parts', () {
    const pianoAttrs =
        '<attributes><divisions>1</divisions>'
        '<time><beats>2</beats><beat-type>4</beat-type></time>'
        '<staves>2</staves><clef number="1"><sign>G</sign><line>2</line></clef>'
        '<clef number="2"><sign>F</sign><line>4</line></clef></attributes>';

    // OpenScore Lieder: a piano's lower staff, whose voices MusicXML numbers
    // 5-8, got a voice 1 holding only the bar's directions, and every
    // direction of the upper staff was repeated on it.
    test('a direction goes to its <staff> only, in front of its note', () {
      final xml = _doc('''
<measure number="1">$pianoAttrs
  <direction placement="below"><direction-type><dynamics><p/></dynamics></direction-type><staff>1</staff></direction>
  ${_n('C', 5, 2, 'half', voice: 1, staff: 1)}
  ${_backup(2)}
  <direction placement="below"><direction-type><dynamics><f/></dynamics></direction-type><staff>2</staff></direction>
  ${_n('C', 3, 2, 'half', voice: 5, staff: 2)}
</measure>''');
      final staves = MusicXMLParser.scoreFromMusicXML(xml).allStaves;
      final upper = staves[0].measures.single;
      final lower = staves[1].measures.single;
      List<DynamicType> dynamics(Measure m) => [
        for (final e in m.allElements)
          if (e is Dynamic) e.type,
      ];
      expect(dynamics(upper), [DynamicType.p]);
      expect(dynamics(lower), [DynamicType.f]);
      // The lower staff holds voice 5 only: no empty voice 1.
      expect(lower, isA<MultiVoiceMeasure>());
      expect((lower as MultiVoiceMeasure).voiceNumbers, [5]);
      // The clef stays in front of the bar, not inside voice 5.
      expect(lower.elements.whereType<Clef>(), hasLength(1));
      final voice5 = lower.getVoice(5)!.elements;
      expect(voice5.first, isA<Dynamic>());
      expect(voice5[1], isA<Note>());
    });

    // The time cursor and #106's "a dynamic belongs to the next note" rule,
    // together: a dynamic read after a <backup> goes in front of the note
    // that starts there, in that note's voice; one read where no note starts
    // next goes to the lowest voice with an event boundary there; a tempo
    // mark filed under staff 2 is printed over staff 1.
    test('a dynamic after a <backup> goes to the voice that starts there', () {
      final xml = _doc('''
<measure number="1">$pianoAttrs
  ${_n('C', 5, 2, 'half', voice: 1, staff: 1)}
  ${_backup(2)}
  <direction><direction-type><dynamics><p/></dynamics></direction-type><staff>1</staff></direction>
  ${_n('E', 4, 1, 'quarter', voice: 2, staff: 1)}
  <direction><direction-type><dynamics><f/></dynamics></direction-type><staff>1</staff></direction>
  ${_backup(1)}
  ${_n('G', 4, 1, 'quarter', voice: 3, staff: 1)}
  ${_n('A', 4, 1, 'quarter', voice: 2, staff: 1)}
  ${_backup(2)}
  <direction><direction-type><metronome><beat-unit>quarter</beat-unit><per-minute>60</per-minute></metronome></direction-type><staff>2</staff></direction>
  ${_n('C', 3, 2, 'half', voice: 5, staff: 2)}
</measure>''');
      final staves = MusicXMLParser.scoreFromMusicXML(xml).allStaves;
      final upper = staves[0].measures.single as MultiVoiceMeasure;
      List<String> kinds(List<MusicalElement> elements) => [
        for (final e in elements)
          if (e is Dynamic)
            e.type.name
          else if (e is Note)
            e.pitch.step
          else if (e is Rest)
            'rest',
      ];
      expect(kinds(upper.getVoice(1)!.elements), ['C']);
      // "p" stands in front of voice 2's first note. "f" is read one quarter
      // in, but the next note (G4) starts at 0, after a <backup>: it goes to
      // the lowest voice with a boundary one quarter in, voice 2, in front
      // of A4.
      expect(kinds(upper.getVoice(2)!.elements), ['p', 'E', 'f', 'A']);
      expect(_onsets(upper), ['A4@1.000', 'C5@0.000', 'E4@0.000', 'G4@0.000']);
      expect(upper.allElements.whereType<TempoMark>(), hasLength(1));
      expect(
        staves[1].measures.single.allElements.whereType<TempoMark>(),
        hasLength(1),
      );
    });

    // OpenScore Lieder: a voice that goes to the other staff for a beamed
    // group and comes back was closed up, so its later notes slid back.
    test('a voice that crosses staves keeps its onsets on both staves', () {
      final xml = _doc('''
<measure number="1">$pianoAttrs
  ${_n('E', 5, 1, 'quarter', voice: 1, staff: 1)}
  ${_n('C', 3, 1, 'quarter', voice: 1, staff: 2)}
</measure>
<measure number="2">
  ${_n('C', 5, 1, 'quarter', voice: 1, staff: 2)}
  ${_n('D', 5, 1, 'quarter', voice: 1, staff: 1)}
</measure>''');
      final staves = MusicXMLParser.scoreFromMusicXML(xml).allStaves;
      expect(_onsets(staves[0].measures[0]), ['E5@0.000']);
      expect(_onsets(staves[1].measures[0]), ['C3@1.000']);
      expect(_onsets(staves[0].measures[1]), ['D5@1.000']);
      expect(_onsets(staves[1].measures[1]), ['C5@0.000']);
    });

    // OpenScore Lieder: a triplet whose middle notes are written on the
    // lower staff left a gap inside the group on the upper one.
    test('a gap inside a tuplet is padded in written time', () {
      final t =
          '<time-modification><actual-notes>3</actual-notes>'
          '<normal-notes>2</normal-notes></time-modification>';
      final xml = _doc('''
<measure number="1">${pianoAttrs.replaceFirst('<divisions>1</divisions>', '<divisions>3</divisions>')}
  ${_n('C', 5, 1, 'eighth', voice: 1, staff: 1, extra: t, notations: '<tuplet type="start"/>')}
  ${_n('A', 3, 1, 'eighth', voice: 1, staff: 2, extra: t)}
  ${_n('F', 3, 1, 'eighth', voice: 1, staff: 2, extra: t, notations: '<tuplet type="stop"/>')}
  ${_n('D', 5, 1, 'eighth', voice: 1, staff: 1, extra: t, notations: '<tuplet type="start"/>')}
  ${_n('E', 5, 1, 'eighth', voice: 1, staff: 1, extra: t)}
  ${_n('F', 5, 1, 'eighth', voice: 1, staff: 1, extra: t, notations: '<tuplet type="stop"/>')}
</measure>''');
      final staves = MusicXMLParser.scoreFromMusicXML(xml).allStaves;
      expect(_onsets(staves[0].measures.single), [
        'C5@0.000',
        'D5@1.000',
        'E5@1.333',
        'F5@1.667',
      ]);
      expect(_onsets(staves[1].measures.single), ['A3@0.333', 'F3@0.667']);
      expect(_longestVoice(staves[0].measures.single), closeTo(0.5, 1e-9));
    });

    test('a chord tone on the other staff follows its base note', () {
      final xml = _doc('''
<measure number="1">$pianoAttrs
  ${_n('C', 4, 1, 'quarter', voice: 1, staff: 2, extra: '<beam number="1">begin</beam>')}
  ${_n('E', 4, 1, 'quarter', voice: 1, staff: 1, before: '<chord/>')}
  ${_n('D', 4, 1, 'quarter', voice: 1, staff: 1, extra: '<beam number="1">end</beam>')}
</measure>''');
      final staves = MusicXMLParser.scoreFromMusicXML(xml).allStaves;
      // The beam starts on staff 2: the whole group lives there, the upper
      // notes drawn across.
      final lower = staves[1].measures.single;
      final chord = lower.allElements.whereType<Chord>().single;
      expect(chord.notes.map((n) => n.crossStaffMove), [0, -1]);
      expect(_onsets(lower), ['C4@0.000', 'D4@1.000', 'E4@0.000']);
    });
  });

  group('the time cursor', () {
    test('a voice entering after a plain <backup> keeps its onset', () {
      final xml = _doc('''
<measure number="1">${_attrs(div: 1)}
  ${_n('C', 5, 4, 'whole', voice: 1)}
  ${_backup(2)}
  ${_n('E', 4, 2, 'half', voice: 2)}
</measure>''');
      final m = MusicXMLParser.scoreFromMusicXML(
        xml,
      ).allStaves.single.measures.single;
      expect(_onsets(m), ['C5@0.000', 'E4@2.000']);
    });

    test('a gap of a triplet fraction is padded exactly and invisibly', () {
      final xml = _doc('''
<measure number="1">${_attrs(div: 3)}
  ${_n('C', 5, 1, 'eighth', voice: 1, extra: _triplet)}
  ${_n('D', 5, 1, 'eighth', voice: 1, extra: _triplet)}
  ${_n('E', 5, 1, 'eighth', voice: 1, extra: _triplet)}
  ${_n('F', 5, 9, 'half', voice: 1, extra: '<dot/>')}
  ${_backup(11)}
  ${_n('G', 4, 3, 'quarter', voice: 2)}
</measure>''');
      final warnings = <String>[];
      final m = MusicXMLParser.scoreFromMusicXML(
        xml,
        warnings: warnings,
      ).allStaves.single.measures.single;
      expect(_onsets(m), contains('G4@0.333'));
      final voice2 = (m as MultiVoiceMeasure).getVoice(2)!.elements;
      final pad = voice2.first as Tuplet;
      expect(pad.elements.every((e) => e is Space), isTrue);
      expect(pad.bracketConfig?.show, isFalse);
      expect(warnings, isEmpty);
    });

    test(
      'one <voice> number used for two simultaneous lines opens a voice',
      () {
        final xml = _doc('''
<measure number="1">${_attrs(div: 1)}
  ${_n('C', 5, 4, 'whole', voice: 1)}
  ${_backup(4)}
  ${_n('E', 4, 2, 'half', voice: 1)}
  ${_n('F', 4, 2, 'half', voice: 1)}
</measure>''');
        final warnings = <String>[];
        final m = MusicXMLParser.scoreFromMusicXML(
          xml,
          warnings: warnings,
        ).allStaves.single.measures.single;
        expect(m.musicalValueByVoice.values, everyElement(closeTo(1.0, 1e-9)));
        expect(_onsets(m), ['C5@0.000', 'E4@0.000', 'F4@2.000']);
        expect(warnings, isEmpty);
      },
    );

    test('a <divisions> change inside a bar keeps later onsets', () {
      final xml = _doc('''
<measure number="1">${_attrs(div: 1)}
  ${_n('C', 5, 2, 'half', voice: 1)}
  <attributes><divisions>4</divisions></attributes>
  ${_n('D', 5, 8, 'half', voice: 1)}
  ${_backup(16)}
  ${_n('E', 4, 16, 'whole', voice: 2)}
</measure>''');
      final warnings = <String>[];
      final m = MusicXMLParser.scoreFromMusicXML(
        xml,
        warnings: warnings,
      ).allStaves.single.measures.single;
      expect(_onsets(m), ['C5@0.000', 'D5@2.000', 'E4@0.000']);
      expect(warnings, isEmpty);
    });
  });

  group('bar length', () {
    test('a short first bar is a pickup even without implicit="yes"', () {
      final xml = _doc('''
<measure number="0">${_attrs(div: 1, time: '<time><beats>3</beats><beat-type>4</beat-type></time>')}
  ${_n('G', 4, 1, 'quarter')}
</measure>
<measure number="1">${_n('C', 5, 3, 'half', extra: '<dot/>')}</measure>''');
      final staff = MusicXMLParser.scoreFromMusicXML(xml).allStaves.single;
      expect(staff.measures.first.isImplicit, isTrue);
      expect(staff.measures.last.isImplicit, isFalse);
      // The same through the one-part entry point.
      expect(
        MusicXMLParser.parseMusicXML(xml).measures.first.isImplicit,
        isTrue,
      );
    });

    test('not when another part fills the first bar', () {
      final xml =
          '''
<score-partwise version="4.0">
  <part-list><score-part id="P1"/><score-part id="P2"/></part-list>
  <part id="P1"><measure number="1">${_attrs(div: 1)}${_n('G', 4, 1, 'quarter')}</measure></part>
  <part id="P2"><measure number="1">${_attrs(div: 1)}${_rest(4, 'whole')}</measure></part>
</score-partwise>''';
      final staves = MusicXMLParser.scoreFromMusicXML(xml).allStaves;
      expect(staves.map((s) => s.measures.first.isImplicit), [false, false]);
    });

    test('an overfull bar is kept as written and named in a warning', () {
      final xml = _doc('''
<measure number="7">${_attrs(div: 1)}
  ${_n('C', 5, 4, 'whole')}${_n('D', 5, 1, 'quarter')}
</measure>''');
      final warnings = <String>[];
      final m = MusicXMLParser.scoreFromMusicXML(
        xml,
        warnings: warnings,
      ).allStaves.single.measures.single;
      expect(_longestVoice(m), closeTo(1.25, 1e-9));
      expect(
        warnings.where((w) => w.startsWith('Measure 7 (part "P1") holds')),
        hasLength(1),
      );
    });

    // OpenScore Lieder: a whole-bar rest in 5/4 or 9/8 (no single note
    // value) came in as a whole rest, short of the bar; one typed `whole` in
    // a short bar was too long for it.
    test('a whole-bar rest lasts what its <duration> says', () {
      final xml = _doc('''
<measure number="1">${_attrs(div: 1, time: '<time><beats>5</beats><beat-type>4</beat-type></time>')}
  <note><rest measure="yes"/><duration>5</duration><voice>1</voice></note>
</measure>
<measure number="2"><attributes><time><beats>3</beats><beat-type>4</beat-type></time></attributes>
  <note><rest measure="yes"/><duration>3</duration><voice>1</voice><type>whole</type></note>
</measure>''');
      final warnings = <String>[];
      final staff = MusicXMLParser.scoreFromMusicXML(
        xml,
        warnings: warnings,
      ).allStaves.single;
      expect(_longestVoice(staff.measures[0]), closeTo(1.25, 1e-9));
      expect(
        staff.measures[0].elements.whereType<Rest>().single.duration.type,
        DurationType.whole,
      );
      expect(_longestVoice(staff.measures[1]), closeTo(0.75, 1e-9));
      expect(warnings, isEmpty);
    });

    test('a senza-misura bar is free time, not an overfull bar', () {
      final xml = _doc('''
<measure number="1">${_attrs(div: 1)}${_n('C', 5, 4, 'whole')}</measure>
<measure number="2"><attributes><time><senza-misura/></time></attributes>
  ${_n('D', 5, 4, 'whole')}${_n('E', 5, 4, 'whole')}
</measure>''');
      final warnings = <String>[];
      final staff = MusicXMLParser.scoreFromMusicXML(
        xml,
        warnings: warnings,
      ).allStaves.single;
      expect(staff.measures[1].timeSignature?.isFreeTime, isTrue);
      expect(warnings, isEmpty);
    });

    test('additive and composite meters set the bar length', () {
      final xml = _doc('''
<measure number="1">${_attrs(div: 2, time: '<time><beats>3+2</beats><beat-type>8</beat-type></time>')}
  ${_n('C', 5, 3, 'quarter', extra: '<dot/>')}${_n('D', 5, 2, 'quarter')}
</measure>
<measure number="2"><attributes><time><beats>2</beats><beat-type>4</beat-type><beats>3</beats><beat-type>8</beat-type></time></attributes>
  ${_n('E', 5, 7, 'half', extra: '<dot/><dot/>')}
</measure>''');
      final warnings = <String>[];
      final staff = MusicXMLParser.scoreFromMusicXML(
        xml,
        warnings: warnings,
      ).allStaves.single;
      final additive = staff.measures[0].timeSignature!;
      expect(additive.measureValue, closeTo(5 / 8, 1e-9));
      expect(additive.additiveGroups?.map((g) => g.numerator), [3, 2]);
      expect(
        staff.measures[1].timeSignature!.measureValue,
        closeTo(7 / 8, 1e-9),
      );
      expect(warnings, isEmpty);
    });
  });

  group('round trip', () {
    test('a voice gap is exported as <forward> and comes back', () {
      final xml = _doc('''
<measure number="1">${_attrs(div: 1)}
  ${_n('C', 5, 4, 'whole', voice: 1)}
  ${_backup(2)}
  ${_n('E', 4, 2, 'half', voice: 2)}
</measure>''');
      final score = MusicXMLParser.scoreFromMusicXML(xml);
      final back = MusicXMLParser.scoreFromMusicXML(
        MusicXMLParser.scoreToMusicXML(score),
      );
      expect(_onsets(back.allStaves.single.measures.single), [
        'C5@0.000',
        'E4@2.000',
      ]);
    });

    test('MEI: a staff whose layers are 5 and 6 gets no empty voice 1', () {
      const mei = '''
<mei xmlns="http://www.music-encoding.org/ns/mei" meiversion="5.0"><music><body><mdiv><score>
  <scoreDef meter.count="2" meter.unit="4"><staffGrp><staffDef n="1" lines="5" clef.shape="F" clef.line="4"/></staffGrp></scoreDef>
  <section><measure n="1" right="rptend"><staff n="1">
    <layer n="5"><note pname="c" oct="3" dur="2"/></layer>
    <layer n="6"><note pname="g" oct="2" dur="2"/></layer>
  </staff></measure></section>
</score></mdiv></body></music></mei>''';
      final m = MEIParser.scoreFromMei(mei).allStaves.single.measures.single;
      expect((m as MultiVoiceMeasure).voiceNumbers, [5, 6]);
      expect(m.getVoice(5)!.elements.last, isA<Barline>());
    });
  });
}
