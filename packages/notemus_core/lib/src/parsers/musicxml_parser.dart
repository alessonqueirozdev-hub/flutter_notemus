import 'package:xml/xml.dart';

import 'dart:typed_data';

import '../../core/core.dart';
import 'import_guard.dart';
import 'musicxml_container.dart';
import 'musicxml_tablature.dart';
import 'parser_support.dart';

/// # Round-trip fidelity (Staff -> MusicXML -> Staff)
///
/// The exporter ([MusicXMLParser.staffToMusicXML] / [MusicXMLParser.mergeStaffs])
/// writes MusicXML 4.0 partwise. This list is the *honest* contract: what is
/// written, what is written but not read back by the importer, and what is
/// simply dropped. Keep it in sync with the code — the documentation diverging
/// from the exporter is itself a defect.
///
/// ## Exported and re-imported (survives a full round trip)
/// - Pitch (`step`/`alter`/`octave`), duration in real `<divisions>` (480 per
///   quarter), `<type>`, `<dot>`s.
/// - `<tie>`, `<slur>`, `<beam>`, `<time-modification>` (tuplets).
/// - `<lyric>` verses with `<syllabic>`.
/// - `<clef>` including `<clef-octave-change>`, `<key><fifths>`, `<time>`.
/// - `<barline>` with `<bar-style>`, `<repeat>` and endings.
/// - Multi-voice measures via `<backup>` + `<voice>`.
/// - `<accidental>` cautionary/editorial bracketing.
/// - `<direction><dynamics>` and `<wedge>` hairpins, `<metronome>` tempo.
/// - [Measure.number] as `@number` (a non-integer token such as `X1` comes
///   back as `null`), and [Measure.isImplicit] as `implicit="yes"`.
/// - [Measure.breakBefore] as `<print new-system="yes">` or
///   `<print new-page="yes">`.
/// - In [scoreToMusicXML], the score's title (`<work-title>`), subtitle
///   (`<movement-title>`), composer, lyricist and arranger (`<creator>`) and
///   copyright (`<rights>`).
///
/// ## Exported, but currently NOT read back by the importer
/// (the markup is correct MusicXML; the loss is on the import side)
/// - `<notations><ornaments><tremolo>` — [Note.tremoloStrokes] is written but
///   the importer does not repopulate it.
/// - `<notations><technical>` — [Note.techniques] ([PlayingTechnique]) is
///   written but not parsed back.
/// - `<staff>` per note ([Note.crossStaffMove]) is written; it is only read
///   back when the source is a genuine multi-staff part.
/// - `<staff-details><staff-lines>` ([Staff.lineCount]) is written on the first
///   measure but the importer always builds a 5-line [Staff].
/// - `<sound tempo=>` is written alongside `<metronome>`; only `<metronome>`
///   is read back.
/// - [Note.dynamicElement] and [Chord.dynamic] are written as a `<direction>`
///   *before* the owning `<note>`; on import they come back as a measure-level
///   [Dynamic] element, not re-attached to the note/chord.
/// - Dynamics with no MusicXML equivalent ([DynamicType.subito],
///   [DynamicType.custom], …) are written as `<other-dynamics>` and are not
///   parsed back; the long-form values ([DynamicType.piano], …) normalise to
///   their abbreviations ([DynamicType.p], …).
///
/// ## NOT exported at all (lost on the way out)
/// - Page/system layout: `<page-layout>`, `<system-layout>`,
///   `<staff-layout>` (the breaks themselves are kept, see above).
/// - Fonts and appearance: `<defaults>`, `<font-*>`, `<appearance>`,
///   line widths, note sizes.
/// - Manual positioning: every `default-x` / `default-y` / `relative-x` /
///   `relative-y` attribute; stem direction (`<stem>`), notehead shapes
///   (`<notehead>`).
/// - Cue notes (`<cue>`) and grace-note attributes (`slash`, `steal-time-*`);
///   grace notes are exported as a bare `<grace/>` with no slash.
/// - Score metadata other than the fields listed above (`<credit>` layout,
///   `<encoding>`); part names are hardcoded ("Music" / "Part N") and part ids are synthetic.
/// - Instrument/MIDI data: `<score-instrument>`, `<midi-instrument>`,
///   `<transpose>`, `<measure-style>` (multi-measure rests, slashes).
/// - Spanners other than slur/tie/wedge: `<glissando>`, `<slide>`,
///   `<octave-shift>`, `<pedal>`, `<bracket>`, `<arpeggiate>`, `<fermata>`.
/// - Tablature (`Note.tabFret` / `Note.tabString`), `Note.alternatePitch`,
///   numbered [Note.slurs] (only the single unnumbered [Note.slur] is written),
///   and figured bass.
///
/// Parser and utilidades for MusicXML.
class MusicXMLParser {
  /// Converts MusicXML for a [Staff].
  /// Imports every part (and every staff within a part) of a MusicXML document
  /// into a [Score] — multi-part (SATB/ensemble) and multi-staff (piano) scores
  /// no longer collapse onto a single staff.
  ///
  /// Pass [warnings] to receive the importer's diagnostics: a real-world file
  /// still imports (nothing here throws that did not throw before), but every
  /// place where a malformed or missing value had to be substituted appends a
  /// line to the list. Measured before the channel existed: 29 deliberately
  /// malformed documents ALL imported as well-formed scores with no exception
  /// and no trace — `<divisions>0</divisions>` alone turned a quarter note
  /// into a whole note. Same shape as `PdfExporter.warnings`.
  static Score scoreFromMusicXML(String xmlString, {List<String>? warnings}) =>
      parseMusicXmlScore(xmlString, warnings: warnings);

  /// Imports one part of a MusicXML document.
  ///
  /// See [scoreFromMusicXML] for what [warnings] collects.
  static Staff parseMusicXML(
    String xmlString, {
    int partIndex = 0,
    List<String>? warnings,
  }) {
    return parseMusicXmlStaff(
      xmlString,
      partIndex: partIndex,
      warnings: warnings,
    );
  }

  /// Imports every part of a MusicXML FILE, given as bytes: compressed
  /// `.mxl` (the default save format of MuseScore, Finale, Sibelius and
  /// Dorico) or plain `.musicxml` / `.xml`. The format is told from the bytes,
  /// not from a file name.
  ///
  /// ```dart
  /// final score = MusicXMLParser.scoreFromBytes(await file.readAsBytes());
  /// ```
  ///
  /// Throws a [FormatException] for a corrupt or empty `.mxl`; see
  /// [decodeBytes], which also describes [limits]. See [scoreFromMusicXML]
  /// for what [warnings] collects.
  static Score scoreFromBytes(
    Uint8List bytes, {
    List<String>? warnings,
    ImportLimits limits = ImportLimits.defaults,
  }) =>
      scoreFromMusicXML(decodeBytes(bytes, limits: limits), warnings: warnings);

  /// Imports one part of a MusicXML file given as bytes — `.mxl` or plain.
  /// The bytes counterpart of [parseMusicXML]; see [scoreFromBytes].
  static Staff parseMusicXMLBytes(
    Uint8List bytes, {
    int partIndex = 0,
    List<String>? warnings,
    ImportLimits limits = ImportLimits.defaults,
  }) => parseMusicXML(
    decodeBytes(bytes, limits: limits),
    partIndex: partIndex,
    warnings: warnings,
  );

  /// The MusicXML text inside [bytes]: the score a `.mxl` archive's
  /// `META-INF/container.xml` points to, or plain MusicXML decoded as UTF-8
  /// (UTF-16 when it opens with that byte-order mark).
  ///
  /// Throws a [FormatException] for a corrupt archive, a container naming a
  /// file the archive does not hold, an archive with no score in it, or text
  /// that is not valid UTF-8/UTF-16.
  ///
  /// A `.mxl` is a ZIP archive, so it is read under [limits]: at most
  /// [ImportLimits.maxArchiveEntries] entries, and the entries that are read
  /// at most [ImportLimits.maxEntryBytes] inflated and, above 1 MiB, at most
  /// [ImportLimits.maxCompressionRatio] times their compressed size. The
  /// sizes are enforced while inflating, not taken from the ZIP headers, so
  /// a zip bomb is stopped at the limit and throws an [ImportLimitException].
  static String decodeBytes(
    Uint8List bytes, {
    ImportLimits limits = ImportLimits.defaults,
  }) => decodeMusicXmlBytes(bytes, limits: limits);

  /// Converts a [Staff] for MusicXML partwise.
  static String staffToMusicXML(Staff staff) =>
      _withLyricExtends([staff], () => _staffToMusicXML(staff));

  static String _staffToMusicXML(Staff staff) {
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8"');
    builder.element(
      'score-partwise',
      nest: () {
        builder.attribute('version', '4.0');
        builder.element(
          'part-list',
          nest: () {
            builder.element(
              'score-part',
              nest: () {
                builder.attribute('id', 'P1');
                // The staff's real name, not a hardcoded 'Music': part labels
                // were invented on export and dropped on import, so a name
                // could not survive a round trip in either direction.
                builder.element('part-name', nest: staff.name ?? 'Music');
                if (staff.abbreviation != null) {
                  builder.element(
                    'part-abbreviation',
                    nest: staff.abbreviation,
                  );
                }
              },
            );
          },
        );

        builder.element(
          'part',
          nest: () {
            builder.attribute('id', 'P1');
            final numbers = _measureNumberTokens(staff.measures);
            for (int index = 0; index < staff.measures.length; index++) {
              _buildMeasureXml(
                builder,
                staff.measures[index],
                index + 1,
                numberToken: numbers[index],
                staffLines: staff.lineCount,
                transposition: staff.transposition,
                staff: staff,
              );
            }
          },
        );
      },
    );
    return builder.buildDocument().toXmlString(pretty: true);
  }

  /// Converts a whole [Score] to MusicXML partwise, preserving the part list,
  /// the `<part-group>` structure, part names and instrument transpositions.
  ///
  /// There was no score-level exporter: only [staffToMusicXML], which emits a
  /// single anonymous part called `Music`. A conductor score could therefore be
  /// IMPORTED with its groups and labels and never written back out — the
  /// round trip was structurally impossible, not merely lossy.
  static String scoreToMusicXML(Score score) => _withLyricExtends([
    for (final group in score.staffGroups) ...group.staves,
  ], () => _scoreToMusicXML(score));

  static String _scoreToMusicXML(Score score) {
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8"');

    // Flatten to (group, staff) pairs, keeping the group boundaries so
    // <part-group> can bracket them again.
    final parts = <({StaffGroup group, Staff staff, String id})>[];
    var partNumber = 0;
    for (final group in score.staffGroups) {
      for (final staff in group.staves) {
        partNumber++;
        parts.add((group: group, staff: staff, id: 'P$partNumber'));
      }
    }

    builder.element(
      'score-partwise',
      nest: () {
        builder.attribute('version', '4.0');

        if (score.title != null) {
          builder.element(
            'work',
            nest: () {
              builder.element('work-title', nest: score.title);
            },
          );
        }
        if (score.subtitle != null) {
          builder.element('movement-title', nest: score.subtitle);
        }
        final creators = <(String, String)>[
          if (score.composer != null) ('composer', score.composer!),
          if (score.lyricist != null) ('lyricist', score.lyricist!),
          if (score.arranger != null) ('arranger', score.arranger!),
        ];
        if (creators.isNotEmpty || score.copyright != null) {
          builder.element(
            'identification',
            nest: () {
              for (final (type, name) in creators) {
                builder.element(
                  'creator',
                  nest: () {
                    builder.attribute('type', type);
                    builder.text(name);
                  },
                );
              }
              if (score.copyright != null) {
                builder.element('rights', nest: score.copyright);
              }
            },
          );
        }

        builder.element(
          'part-list',
          nest: () {
            StaffGroup? open;
            var groupNumber = 0;
            for (var i = 0; i < parts.length; i++) {
              final part = parts[i];
              final startsGroup = !identical(part.group, open);
              if (startsGroup) {
                if (open != null) {
                  builder.element(
                    'part-group',
                    nest: () {
                      builder.attribute('type', 'stop');
                      builder.attribute('number', groupNumber.toString());
                    },
                  );
                }
                // A group of one staff with no bracket and no label of its own
                // is just a part; anything else needs a <part-group> to carry
                // its bracket and/or its labels.
                if (part.group.staves.length > 1 ||
                    part.group.bracket != BracketType.none ||
                    part.group.name != null ||
                    part.group.abbreviation != null) {
                  groupNumber++;
                  builder.element(
                    'part-group',
                    nest: () {
                      builder.attribute('type', 'start');
                      builder.attribute('number', groupNumber.toString());
                      builder.element(
                        'group-symbol',
                        nest: _groupSymbolName(part.group.bracket),
                      );
                      if (part.group.name != null) {
                        builder.element('group-name', nest: part.group.name);
                      }
                      // The short label drawn from the second system on. It was
                      // never written, so every group of a round-tripped score
                      // came back with abbreviation = null.
                      if (part.group.abbreviation != null) {
                        builder.element(
                          'group-abbreviation',
                          nest: part.group.abbreviation,
                        );
                      }
                      // `<group-barline>` is independent of `<group-symbol>`;
                      // emitted only when it disagrees with the bracket's default
                      // so ordinary files stay clean.
                      final defaultConnect =
                          part.group.bracket != BracketType.none;
                      if (part.group.connectBarlines != defaultConnect) {
                        builder.element(
                          'group-barline',
                          nest: part.group.connectBarlines ? 'yes' : 'no',
                        );
                      }
                    },
                  );
                  open = part.group;
                } else {
                  open = null;
                }
              }
              builder.element(
                'score-part',
                nest: () {
                  builder.attribute('id', part.id);
                  builder.element(
                    'part-name',
                    nest: part.staff.name ?? part.group.name ?? 'Part ${i + 1}',
                  );
                  if (part.staff.abbreviation != null) {
                    builder.element(
                      'part-abbreviation',
                      nest: part.staff.abbreviation,
                    );
                  }
                },
              );
            }
            if (open != null) {
              builder.element(
                'part-group',
                nest: () {
                  builder.attribute('type', 'stop');
                  builder.attribute('number', groupNumber.toString());
                },
              );
            }
          },
        );

        for (final part in parts) {
          builder.element(
            'part',
            nest: () {
              builder.attribute('id', part.id);
              final numbers = _measureNumberTokens(part.staff.measures);
              for (var m = 0; m < part.staff.measures.length; m++) {
                _buildMeasureXml(
                  builder,
                  part.staff.measures[m],
                  m + 1,
                  numberToken: numbers[m],
                  staffLines: part.staff.lineCount,
                  transposition: part.staff.transposition,
                  staff: part.staff,
                );
              }
            },
          );
        }
      },
    );
    return builder.buildDocument().toXmlString(pretty: true);
  }

  /// MusicXML `group-symbol-value` for a [BracketType].
  ///
  /// `none` is a value of that enumeration in its own right and had no case
  /// here, so it fell into the `bracket` default: measured, a
  /// `BracketType.none` group exported as `<group-symbol>bracket</group-symbol>`
  /// and reimported as `BracketType.bracket`, which also flipped
  /// `connectBarlines` from false to true — a bracket drawn, and barlines
  /// joined, where the author asked for neither.
  static String _groupSymbolName(BracketType bracket) => switch (bracket) {
    BracketType.brace => 'brace',
    BracketType.line => 'line',
    BracketType.none => 'none',
    BracketType.bracket => 'bracket',
  };

  static bool validateMusicXML(String xmlContent) {
    try {
      final document = XmlDocument.parse(xmlContent);
      final root = document.rootElement.name.local;
      return root == 'score-partwise' || root == 'score-timewise';
    } catch (_) {
      return false;
    }
  }

  static Map<String, dynamic> extractMetadata(String xmlContent) {
    final metadata = <String, dynamic>{};
    try {
      final document = XmlDocument.parse(xmlContent);
      final root = document.rootElement;

      metadata['title'] = root
          .findAllElements('work-title')
          .firstOrNull
          ?.innerText;
      metadata['composer'] = root
          .findAllElements('creator')
          .where((e) => e.getAttribute('type') == 'composer')
          .firstOrNull
          ?.innerText;
      metadata['partCount'] = root.findAllElements('part').length;
      metadata['measureCount'] =
          root
              .findAllElements('part')
              .firstOrNull
              ?.findElements('measure')
              .length ??
          0;
    } catch (error) {
      metadata['error'] = error.toString();
    }
    return metadata;
  }

  static String convertPartwiseToTimewise(String partwiseXml) =>
      guardImport('MusicXML', () {
        final staff = parseMusicXML(partwiseXml);
        return staffToMusicXML(staff);
      });

  static String optimizeXML(String xmlContent) {
    try {
      return XmlDocument.parse(xmlContent).toXmlString(pretty: false);
    } catch (_) {
      return xmlContent;
    }
  }

  static String mergeStaffs(List<Staff> staffs) =>
      _withLyricExtends(staffs, () => _mergeStaffs(staffs));

  static String _mergeStaffs(List<Staff> staffs) {
    if (staffs.isEmpty) return '';

    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8"');
    builder.element(
      'score-partwise',
      nest: () {
        builder.attribute('version', '4.0');
        builder.element(
          'part-list',
          nest: () {
            for (int index = 0; index < staffs.length; index++) {
              builder.element(
                'score-part',
                nest: () {
                  builder.attribute('id', 'P${index + 1}');
                  builder.element(
                    'part-name',
                    nest: staffs[index].name ?? 'Part ${index + 1}',
                  );
                  if (staffs[index].abbreviation != null) {
                    builder.element(
                      'part-abbreviation',
                      nest: staffs[index].abbreviation,
                    );
                  }
                },
              );
            }
          },
        );

        for (int index = 0; index < staffs.length; index++) {
          builder.element(
            'part',
            nest: () {
              builder.attribute('id', 'P${index + 1}');
              final numbers = _measureNumberTokens(staffs[index].measures);
              for (
                int measureIndex = 0;
                measureIndex < staffs[index].measures.length;
                measureIndex++
              ) {
                _buildMeasureXml(
                  builder,
                  staffs[index].measures[measureIndex],
                  measureIndex + 1,
                  numberToken: numbers[measureIndex],
                  staffLines: staffs[index].lineCount,
                  transposition: staffs[index].transposition,
                  staff: staffs[index],
                );
              }
            },
          );
        }
      },
    );
    return builder.buildDocument().toXmlString(pretty: true);
  }
}

/// The `<extend>` each note's lyric verses get in the export being written:
/// note → verse index → `start` (on the held syllable) or `stop` (on the
/// last note of the melisma). Set by [_withLyricExtends] for one export.
Map<Note, Map<int, String>>? _lyricExtends;

T _withLyricExtends<T>(Iterable<Staff> staves, T Function() body) {
  final previous = _lyricExtends;
  _lyricExtends = _melismaExtends(staves);
  try {
    return body();
  } finally {
    _lyricExtends = previous;
  }
}

/// The melismas the renderer draws (`StaffRenderer._renderMelismaLines`),
/// as MusicXML `<extend>`: a single or terminal syllable followed, in its
/// voice, by notes with no syllable on that verse holds over them until the
/// next syllable or rest. Without `<extend>` the export lost the line the
/// screen shows, and MuseScore draws no melisma line without it. Grace notes
/// do not extend it; chords neither extend nor end it (the renderer reads
/// single notes only).
Map<Note, Map<int, String>> _melismaExtends(Iterable<Staff> staves) {
  final out = Map<Note, Map<int, String>>.identity();
  for (final staff in staves) {
    final byVoice = <int, List<MusicalElement>>{};
    void add(int voice, Iterable<MusicalElement> elements) {
      final list = byVoice.putIfAbsent(voice, () => []);
      for (final e in elements) {
        if (e is Tuplet) {
          list.addAll(e.elements);
        } else {
          list.add(e);
        }
      }
    }

    for (final measure in staff.measures) {
      if (measure is MultiVoiceMeasure) {
        for (final voice in measure.sortedVoices) {
          add(voice.number, voice.elements);
        }
      } else {
        add(1, measure.elements);
      }
    }
    for (final sequence in byVoice.values) {
      var verses = 0;
      for (final e in sequence) {
        if (e is Note && (e.syllables?.length ?? 0) > verses) {
          verses = e.syllables!.length;
        }
      }
      for (var v = 0; v < verses; v++) {
        Note? held;
        Note? last;
        void flush() {
          if (held != null && last != null) {
            (out[held!] ??= {})[v] = 'start';
            (out[last!] ??= {})[v] = 'stop';
          }
          held = null;
          last = null;
        }

        for (final e in sequence) {
          if (e is Note) {
            if (e.isGraceNote) continue;
            final syls = e.syllables;
            final syl = syls != null && v < syls.length ? syls[v] : null;
            if (syl != null && syl.text.isNotEmpty) {
              flush();
              if (syl.type == SyllableType.single ||
                  syl.type == SyllableType.terminal) {
                held = e;
              }
            } else if (held != null) {
              last = e;
            }
          } else if (e is Rest) {
            flush();
          }
        }
        flush();
      }
    }
  }
  return out;
}

/// Writes the `(syllabic, text)` parts of [syl]: one pair, or several with
/// `<elision>` between them when [Syllable.elisionMark] joins them.
void _buildSyllableTextXml(XmlBuilder builder, Syllable syl) {
  final parts = syl.text
      .split(Syllable.elisionMark)
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.length < 2) {
    builder.element('syllabic', nest: _syllabicToString(syl.type));
    builder.element('text', nest: syl.text);
    return;
  }
  final hyphenBefore = switch (syl.type) {
    SyllableType.middle || SyllableType.terminal || SyllableType.hyphen => true,
    _ => false,
  };
  final hyphenAfter = switch (syl.type) {
    SyllableType.initial || SyllableType.middle || SyllableType.hyphen => true,
    _ => false,
  };
  for (var i = 0; i < parts.length; i++) {
    if (i > 0) builder.element('elision', nest: Syllable.elisionMark);
    final before = i == 0 && hyphenBefore;
    final after = i == parts.length - 1 && hyphenAfter;
    builder.element(
      'syllabic',
      nest: switch ((before, after)) {
        (false, false) => 'single',
        (false, true) => 'begin',
        (true, true) => 'middle',
        (true, false) => 'end',
      },
    );
    builder.element('text', nest: parts[i]);
  }
}

/// Divisions per quarter note for the exported MusicXML. 480 is divisible by
/// 2/3/4/5/6/8/… so common durations and tuplets map to whole tick counts.
const int _kDivisions = 480;

/// Duration of [d] in MusicXML divisions, optionally scaled by a tuplet factor.
int _durationDivisions(Duration d, [double factor = 1.0]) {
  final v = (d.realValue * 4 * _kDivisions * factor).round();
  return v < 1 ? 1 : v;
}

/// The `@number` each bar is exported with: its explicit [Measure.number], or
/// the number it is DISPLAYED with ([Measure.displayNumbers]) — not its
/// position. Writing the position put `number="1"` on an unnumbered pickup,
/// and since the importer reads `@number` back as an explicit number, the
/// round-tripped pickup showed as bar 1 and the first full bar as bar 2.
///
/// An unnumbered implicit bar after the start shares the previous bar's
/// display number, so it is written `X1`, `X2`, … as MuseScore does; the
/// importer reads a non-integer token back as "no number".
List<String> _measureNumberTokens(List<Measure> measures) {
  final display = Measure.displayNumbers(measures);
  var uncounted = 0;
  return [
    for (var i = 0; i < measures.length; i++)
      if (measures[i].number != null)
        '${measures[i].number}'
      else if (measures[i].isImplicit && display[i] != 0)
        'X${++uncounted}'
      else
        '${display[i]}',
  ];
}

void _buildMeasureXml(
  XmlBuilder builder,
  Measure measure,
  int number, {
  String? numberToken,
  int staffLines = 5,
  Transposition? transposition,
  Staff? staff,
}) {
  // Hammer-on / pull-off ENDS are written on the next note of the string,
  // which may sit in a later bar, so they are resolved over the whole staff.
  _activeLegatoStops = staff == null
      ? const {}
      : (_legatoStopsCache[staff] ??= _staffLegatoStops(staff));
  builder.element(
    'measure',
    nest: () {
      // `number` stays the positional index so first-measure logic
      // (divisions/staff-details) is unaffected; what is WRITTEN is the
      // bar's own number (see [_measureNumberTokens]).
      builder.attribute(
        'number',
        numberToken ?? (measure.number ?? number).toString(),
      );
      if (measure.isImplicit) builder.attribute('implicit', 'yes');
      switch (measure.breakBefore) {
        case MeasureBreak.none:
          break;
        case MeasureBreak.system:
          builder.element(
            'print',
            nest: () => builder.attribute('new-system', 'yes'),
          );
        case MeasureBreak.page:
          builder.element(
            'print',
            nest: () => builder.attribute('new-page', 'yes'),
          );
      }

      final systemElements = measure.elements.where(
        (element) =>
            element is Clef ||
            element is KeySignature ||
            element is TimeSignature,
      );

      // A non-standard staff (percussion = 1 line, tablature = 4/6 lines) is
      // declared once, on the first measure, as <staff-details><staff-lines>.
      final tabTuning = staff?.tabTuning;
      final capo = staff?.capo ?? 0;
      final needsStaffDetails =
          number == 1 && (staffLines != 5 || tabTuning != null || capo > 0);

      // The first measure always carries <divisions>; later measures only emit
      // <attributes> when a clef/key/time actually appears.
      if (number == 1 || systemElements.isNotEmpty || needsStaffDetails) {
        builder.element(
          'attributes',
          nest: () {
            if (number == 1) {
              builder.element('divisions', nest: _kDivisions);
            }
            for (final element in systemElements) {
              if (element is Clef) {
                builder.element(
                  'clef',
                  nest: () {
                    final type = element.actualClefType;
                    if (type == ClefType.tab6 || type == ClefType.tab4) {
                      // MusicXML has one TAB sign; the string count is the
                      // staff's <staff-lines>.
                      builder.element('sign', nest: 'TAB');
                      builder.element('line', nest: 5);
                      return;
                    }
                    final sign = type.name.startsWith('treble')
                        ? 'G'
                        : type.name.startsWith('bass')
                        ? 'F'
                        : 'C';
                    final line = switch (type) {
                      ClefType.soprano => '1',
                      ClefType.mezzoSoprano => '2',
                      ClefType.alto => '3',
                      ClefType.tenor || ClefType.c8vb => '4',
                      ClefType.baritone => '5',
                      ClefType.bassThirdLine => '3',
                      // treble family -> line 2 (G), bass family -> line 4 (F).
                      _ => sign == 'G' ? '2' : (sign == 'F' ? '4' : '3'),
                    };
                    // The original clef type (actualClefType collapses octave
                    // variants to treble/bass).
                    final octaveChange = switch (element.clefType) {
                      ClefType.treble8va || ClefType.bass8va => 1,
                      ClefType.treble8vb ||
                      ClefType.bass8vb ||
                      ClefType.c8vb => -1,
                      ClefType.treble15ma || ClefType.bass15ma => 2,
                      ClefType.treble15mb || ClefType.bass15mb => -2,
                      _ => 0,
                    };
                    builder.element('sign', nest: sign);
                    builder.element('line', nest: line);
                    if (octaveChange != 0) {
                      builder.element('clef-octave-change', nest: octaveChange);
                    }
                  },
                );
              } else if (element is KeySignature) {
                builder.element(
                  'key',
                  nest: () => builder.element('fifths', nest: element.count),
                );
              } else if (element is TimeSignature) {
                final symbol = _musicXmlTimeSymbol(element);
                builder.element(
                  'time',
                  attributes: {'symbol': ?symbol},
                  nest: () {
                    builder.element('beats', nest: element.numerator);
                    builder.element('beat-type', nest: element.denominator);
                  },
                );
              }
            }
            // <staff-details> comes after <clef> in the MusicXML content model.
            if (needsStaffDetails) {
              builder.element(
                'staff-details',
                nest: () {
                  builder.element('staff-lines', nest: staffLines);
                  if (staff != null) writeMusicXmlStaffTuning(builder, staff);
                },
              );
            }
            // <transpose> follows <staff-details>. It used to be dropped on
            // export entirely, so a B-flat clarinet part exported as a concert
            // instrument and sounded a major second wrong on re-import.
            if (number == 1 &&
                transposition != null &&
                !transposition.isConcertPitch) {
              builder.element(
                'transpose',
                nest: () {
                  builder.element('diatonic', nest: transposition.diatonic);
                  builder.element('chromatic', nest: transposition.chromatic);
                  if (transposition.octaveChange != 0) {
                    builder.element(
                      'octave-change',
                      nest: transposition.octaveChange,
                    );
                  }
                  if (transposition.doubled) {
                    builder.element(
                      'double',
                      nest: () {
                        // MusicXML 4.0: absent `above` means an octave DOWN, so
                        // the attribute is only written when the doubling is up.
                        if (transposition.doubledAbove) {
                          builder.attribute('above', 'yes');
                        }
                      },
                    );
                  }
                },
              );
            }
          },
        );
      }

      if (measure is MultiVoiceMeasure) {
        // Emit each voice in turn, backing up the cursor to the measure start
        // between voices (MusicXML polyphony).
        final voices = measure.sortedVoices;
        for (var vi = 0; vi < voices.length; vi++) {
          if (vi > 0) {
            final back = _voiceDurationDivisions(voices[vi - 1]);
            if (back > 0) {
              builder.element(
                'backup',
                nest: () => builder.element('duration', nest: back),
              );
            }
          }
          _noteHarmonyCursors(voices[vi].elements);
          for (final element in voices[vi].elements) {
            _buildMeasureElement(
              builder,
              element,
              voiceNumber: voices[vi].number,
            );
          }
        }
      } else {
        _noteHarmonyCursors(measure.elements);
        for (final element in measure.elements) {
          _buildMeasureElement(builder, element);
        }
      }

      // A <wedge> opened in this measure must be closed, otherwise the hairpin
      // runs to the end of the part. Without span information the safest close
      // is the end of the measure that opened it.
      final measureElements = measure is MultiVoiceMeasure
          ? measure.sortedVoices.expand((v) => v.elements)
          : measure.elements;
      if (measureElements.any(_opensHairpin)) {
        _buildWedgeStopXml(builder);
      }
    },
  );
}

/// Where a note sits inside its [Tuplet], which decides the
/// `<notations><tuplet type=>` written on it.
///
/// [single] is a one-element tuplet: MusicXML needs both a `start` and a
/// `stop`, so that note carries two `<tuplet>` elements.
enum _TupletEdge { start, inner, stop, single }

/// The MusicXML `<time @symbol>` for [time], or `null` for a fraction.
///
/// Mirrors the renderer: only a plain 4/4 or 2/2 that asks for the C glyphs
/// is drawn as C or cut C. Without the attribute a re-import reads `normal`
/// and draws the fraction, so the glyph would not survive a round trip.
String? _musicXmlTimeSymbol(TimeSignature time) {
  if (!time.displayCommonTimeSignatureGlyphs ||
      time.isFreeTime ||
      time.isAdditive) {
    return null;
  }
  return switch ((time.numerator, time.denominator)) {
    (4, 4) => 'common',
    (2, 2) => 'cut',
    _ => null,
  };
}

/// `bracket="no"` when the model says the bracket is hidden, else null (the
/// MusicXML default depends on the beaming, so writing nothing is the honest
/// encoding of "no opinion").
String? _tupletBracketAttribute(Tuplet tuplet) =>
    tuplet.bracketConfig != null && !tuplet.bracketConfig!.show ? 'no' : null;

/// `show-number="both"` when the model asks for the full `3:2` ratio.
String? _tupletShowNumberAttribute(Tuplet tuplet) =>
    tuplet.numberConfig != null && tuplet.numberConfig!.showAsRatio
    ? 'both'
    : null;

/// Emits the `<tuplet>` children of a `<notations>` block for [edge].
void _buildTupletNotationXml(
  XmlBuilder builder,
  _TupletEdge edge, {
  String? bracket,
  String? showNumber,
}) {
  void one(String type) {
    builder.element(
      'tuplet',
      nest: () {
        builder.attribute('type', type);
        builder.attribute('number', '1');
        if (type == 'start') {
          if (bracket != null) builder.attribute('bracket', bracket);
          if (showNumber != null) builder.attribute('show-number', showNumber);
        }
      },
    );
  }

  switch (edge) {
    case _TupletEdge.start:
      one('start');
      break;
    case _TupletEdge.stop:
      one('stop');
      break;
    case _TupletEdge.single:
      one('start');
      one('stop');
      break;
    case _TupletEdge.inner:
      break;
  }
}

/// Dispatches one measure element to its MusicXML builder, tagging notes with
/// [voiceNumber] when set (multi-voice).
/// Where the exporter's cursor stands when a [ChordSymbol] is written: the
/// onset, in whole notes from the barline, of the event it precedes.
final Expando<double> _harmonyCursor = Expando();

void _noteHarmonyCursors(List<MusicalElement> elements) {
  var time = 0.0;
  for (final e in elements) {
    if (e is ChordSymbol) {
      _harmonyCursor[e] = time;
    } else if (e is Note || e is Rest || e is Chord || e is Tuplet) {
      time += Measure.musicalValueOf(e);
    } else if (e is Space) {
      time += e.duration.realValue;
    }
  }
}

/// Writes a [ChordSymbol] as a MusicXML `<harmony>`: root, kind (with the
/// spelling the source used, or ours, as `text`), bass, degrees, the chord
/// diagram as a `<frame>`, and an `<offset>` when the symbol stands in the
/// middle of the note the cursor is at ([cursor], whole notes).
void _buildHarmonyXml(
  XmlBuilder builder,
  ChordSymbol symbol, {
  double cursor = 0,
}) {
  void step(String prefix, ChordStep s) {
    builder.element('$prefix-step', nest: s.step);
    if (s.alter != 0) builder.element('$prefix-alter', nest: s.alter);
  }

  builder.element(
    'harmony',
    nest: () {
      if (symbol.placement == TextPlacement.below) {
        builder.attribute('placement', 'below');
      }
      if (!symbol.visible) builder.attribute('print-object', 'no');
      final root = symbol.root;
      if (root == null) {
        // "No chord", or text that is not a chord: a kind of none, its text
        // printed.
        builder.element(
          'root',
          nest: () => builder.element('root-step', nest: 'C'),
        );
        builder.element(
          'kind',
          nest: () {
            builder.attribute(
              'text',
              symbol.literal ?? symbol.kindText ?? 'N.C.',
            );
            builder.text('none');
          },
        );
      } else {
        builder.element('root', nest: () => step('root', root));
        builder.element(
          'kind',
          nest: () {
            var text = symbol.kindText;
            if (text == null) {
              final ascii = ChordSymbol.asciiKinds[symbol.kind] ?? '';
              if (ChordSymbol.parse('C$ascii').kind == symbol.kind) {
                text = ascii;
              }
            }
            if (text != null) builder.attribute('text', text);
            builder.text(symbol.kind.musicXml);
          },
        );
        final bass = symbol.bass;
        if (bass != null) {
          builder.element('bass', nest: () => step('bass', bass));
        }
        for (final d in symbol.degrees) {
          builder.element(
            'degree',
            nest: () {
              builder.element('degree-value', nest: d.value);
              builder.element('degree-alter', nest: d.alter);
              builder.element(
                'degree-type',
                nest: switch (d.type) {
                  ChordDegreeType.add => 'add',
                  ChordDegreeType.alter => 'alter',
                  ChordDegreeType.subtract => 'subtract',
                },
              );
            },
          );
        }
      }
      final shape = symbol.chordShape;
      if (shape != null && shape.stringCount > 0) {
        _buildFrameXml(builder, shape);
      }
      final offset = symbol.offset;
      if (offset != null) {
        final ticks = ((offset - cursor) * 4 * _kDivisions).round();
        if (ticks != 0) builder.element('offset', nest: ticks);
      }
    },
  );
}

/// A [ChordShape] as a MusicXML `<frame>`: strings numbered from the
/// highest (1), a muted string left out.
void _buildFrameXml(XmlBuilder builder, ChordShape shape) {
  final n = shape.stringCount;
  final fretted = [
    for (final f in shape.frets)
      if (f != null && f > 0) f,
  ];
  final base = shape.resolvedBaseFret();
  final span = fretted.isEmpty
      ? 4
      : fretted.reduce((a, b) => a > b ? a : b) - base + 1;
  builder.element(
    'frame',
    nest: () {
      builder.element('frame-strings', nest: n);
      builder.element('frame-frets', nest: span < 4 ? 4 : span);
      if (base > 1) builder.element('first-fret', nest: base);
      for (var i = 0; i < n; i++) {
        final fret = shape.frets[i];
        if (fret == null) continue;
        String? barre;
        for (final b in shape.barres) {
          if (b.fret != fret) continue;
          if (b.firstString == i) barre = 'start';
          if (b.lastString == i) barre = 'stop';
        }
        builder.element(
          'frame-note',
          nest: () {
            builder.element('string', nest: n - i);
            builder.element('fret', nest: fret);
            final finger = i < shape.fingers.length ? shape.fingers[i] : null;
            if (finger != null && finger > 0) {
              builder.element('fingering', nest: finger);
            }
            if (barre != null) {
              builder.element(
                'barre',
                nest: () => builder.attribute('type', barre!),
              );
            }
          },
        );
      }
    },
  );
}

void _buildMeasureElement(
  XmlBuilder builder,
  MusicalElement element, {
  int? voiceNumber,
}) {
  if (element is Note) {
    _buildStandaloneNoteXml(builder, element, voiceNumber: voiceNumber);
  } else if (element is Rest) {
    _buildRestXml(builder, element, voiceNumber: voiceNumber);
  } else if (element is Chord) {
    _buildChordXml(builder, element, voiceNumber: voiceNumber);
  } else if (element is Tuplet) {
    _buildTupletXml(builder, element, voiceNumber: voiceNumber);
  } else if (element is Space) {
    _buildForwardXml(builder, element.duration, voiceNumber: voiceNumber);
  } else if (element is Dynamic) {
    _buildDynamicXml(builder, element);
  } else if (element is TempoMark) {
    _buildTempoXml(builder, element);
  } else if (element is ChordSymbol) {
    _buildHarmonyXml(builder, element, cursor: _harmonyCursor[element] ?? 0);
  } else if (element is MusicText) {
    builder.element(
      'direction',
      nest: () {
        builder.element(
          'direction-type',
          nest: () => builder.element('words', nest: element.text),
        );
      },
    );
  } else if (element is Barline) {
    _buildBarlineXml(builder, element);
  }
}

/// One rhythmic leaf of a (possibly nested) [Tuplet], paired with the ratio
/// that has to be written into its `<time-modification>`.
class _TupletLeaf {
  final MusicalElement element;
  final TupletRatio ratio;

  const _TupletLeaf(this.element, this.ratio);
}

/// Flattens [tuplet] into its rhythmic leaves, multiplying the ratio of every
/// enclosing level into each leaf's own.
///
/// MusicXML has no nesting in `<time-modification>`: a note inside a 3:2 inside
/// another 3:2 must declare the PRODUCT, 9:4, because `<duration>` is scaled by
/// exactly one `actual-notes`/`normal-notes` pair. Measured before this
/// recursion existed, the exporter's leaf filter kept only `Note`/`Rest`/`Chord`
/// and silently dropped any nested `Tuplet`, so a bar worth 0.5 whole notes
/// (3:2 of [quarter, quarter, 3:2 of three eighths]) came back as 0.3333 — the
/// inner group's three notes had vanished. With the product ratio the same bar
/// round-trips 0.5 -> 0.5.
List<_TupletLeaf> _flattenTupletLeaves(Tuplet tuplet, TupletRatio inherited) {
  final combined = TupletRatio(
    inherited.actualNotes * tuplet.actualNotes,
    inherited.normalNotes * tuplet.normalNotes,
  );
  final leaves = <_TupletLeaf>[];
  for (final inner in tuplet.elements) {
    if (inner is Tuplet) {
      leaves.addAll(_flattenTupletLeaves(inner, combined));
    } else if (inner is Note ||
        inner is Rest ||
        inner is Chord ||
        inner is Space) {
      leaves.add(_TupletLeaf(inner, combined));
    }
  }
  return leaves;
}

/// Emits a [Tuplet] as its rhythmic leaves, each with its own
/// `<time-modification>` and the group's `<notations><tuplet>` bracket on the
/// first and last one.
///
/// `<time-modification>` alone does NOT round trip: measured, a bar of
/// Tuplet(3:2 of three eighths) + a quarter exported with three
/// `<time-modification>` blocks and ZERO `<tuplet>` elements, and re-importing
/// gave four loose notes with the bar value going 0.5 -> 0.625. The bracket has
/// to be written too — and it is what every other application reads to draw the
/// tuplet, so both halves are emitted even though this package's importer can
/// now reconstruct the group from the ratio alone.
///
/// KNOWN LOSS: a nested tuplet is written with the product ratio on its notes
/// (so the bar's VALUE is exact) but with a single bracket spanning the whole
/// outer group — MusicXML's `number="2"` bracket level is not emitted. Measured,
/// re-importing such a bar gives two SIBLING `Tuplet`s (3:2 then 9:4) instead of
/// one nested pair, with the bar value preserved at 0.5.
void _buildTupletXml(XmlBuilder builder, Tuplet tuplet, {int? voiceNumber}) {
  const identity = TupletRatio(1, 1);
  final leaves = _flattenTupletLeaves(tuplet, identity);
  final bracket = _tupletBracketAttribute(tuplet);
  final showNumber = _tupletShowNumberAttribute(tuplet);
  for (var i = 0; i < leaves.length; i++) {
    final leaf = leaves[i];
    final position = leaves.length == 1
        ? _TupletEdge.single
        : i == 0
        ? _TupletEdge.start
        : i == leaves.length - 1
        ? _TupletEdge.stop
        : _TupletEdge.inner;
    final inner = leaf.element;
    if (inner is Note) {
      _buildStandaloneNoteXml(
        builder,
        inner,
        tuplet: leaf.ratio,
        voiceNumber: voiceNumber,
        tupletEdge: position,
        tupletBracket: bracket,
        tupletShowNumber: showNumber,
      );
    } else if (inner is Rest) {
      _buildRestXml(
        builder,
        inner,
        tuplet: leaf.ratio,
        voiceNumber: voiceNumber,
        tupletEdge: position,
        tupletBracket: bracket,
        tupletShowNumber: showNumber,
      );
    } else if (inner is Chord) {
      _buildChordXml(
        builder,
        inner,
        tuplet: leaf.ratio,
        voiceNumber: voiceNumber,
        tupletEdge: position,
        tupletBracket: bracket,
        tupletShowNumber: showNumber,
      );
    } else if (inner is Space) {
      _buildForwardXml(
        builder,
        inner.duration,
        factor: leaf.ratio.modifier,
        voiceNumber: voiceNumber,
      );
    }
  }
}

/// Writes invisible [Space] as a `<forward>`: time that passes in a voice
/// with nothing printed, the way the importer reads `<forward>` back.
///
/// Space used to be dropped from the export, so a voice that entered after a
/// gap — the second voice of a bar coming in on beat 3, or a piano voice that
/// returns after notes written on the other staff — came back from a round
/// trip on beat 1.
void _buildForwardXml(
  XmlBuilder builder,
  Duration duration, {
  double factor = 1.0,
  int? voiceNumber,
}) {
  builder.element(
    'forward',
    nest: () {
      builder.element('duration', nest: _durationDivisions(duration, factor));
      if (voiceNumber != null) builder.element('voice', nest: voiceNumber);
    },
  );
}

/// Total sounding duration of a voice in MusicXML divisions (for `backup`).
int _voiceDurationDivisions(Voice voice) {
  var total = 0;
  void add(MusicalElement el, [double factor = 1.0]) {
    if (el is Note && !el.isGraceNote) {
      total += _durationDivisions(el.duration, factor);
    } else if (el is Rest) {
      total += _durationDivisions(el.duration, factor);
    } else if (el is Chord && !el.isGraceChord) {
      total += _durationDivisions(el.duration, factor);
    } else if (el is Space) {
      total += _durationDivisions(el.duration, factor);
    } else if (el is Tuplet) {
      // The factors of nested levels MULTIPLY. Measured before `factor *` was
      // written here: a two-voice bar whose upper voice held 3:2 of
      // [quarter, quarter, 3:2 of three eighths] emitted `<backup><duration>`
      // 1120 while the notes it had actually written summed to 640 — the inner
      // group was priced at the INNER ratio only, and it was dropped from the
      // output entirely. It now emits 961, which is exactly the sum of the
      // five `<duration>` values written (320+320+107+107+107); the ideal 960
      // is missed by one tick only because 240 * 4/9 = 106.67 rounds up per
      // note, and `<backup>` matching what was written is what keeps the
      // second voice on the barline.
      for (final inner in el.elements) {
        add(inner, factor * el.ratio.modifier);
      }
    }
  }

  for (final el in voice.elements) {
    add(el);
  }
  return total;
}

void _buildBarlineXml(XmlBuilder builder, Barline barline) {
  if (barline.type == BarlineType.single) return; // implicit between measures
  final repeatDir = switch (barline.type) {
    BarlineType.repeatForward => 'forward',
    BarlineType.repeatBackward || BarlineType.repeatBoth => 'backward',
    _ => null,
  };
  final barStyle = switch (barline.type) {
    BarlineType.double || BarlineType.lightLight => 'light-light',
    BarlineType.final_ ||
    BarlineType.lightHeavy ||
    BarlineType.repeatBackward ||
    BarlineType.repeatBoth => 'light-heavy',
    BarlineType.repeatForward || BarlineType.heavyLight => 'heavy-light',
    BarlineType.heavyHeavy => 'heavy-heavy',
    BarlineType.dashed => 'dashed',
    BarlineType.heavy => 'heavy',
    BarlineType.tick => 'tick',
    BarlineType.short_ => 'short',
    BarlineType.none => 'none',
    BarlineType.single => 'regular',
  };
  builder.element(
    'barline',
    nest: () {
      builder.attribute('location', repeatDir == 'forward' ? 'left' : 'right');
      builder.element('bar-style', nest: barStyle);
      if (repeatDir != null) {
        builder.element(
          'repeat',
          nest: () => builder.attribute('direction', repeatDir),
        );
      }
    },
  );
}

/// Emits a note that is not part of a [Chord], preceded by the `<direction>`
/// carrying its own [Note.dynamicElement] (MusicXML puts dynamics *before* the
/// note they apply to).
void _buildStandaloneNoteXml(
  XmlBuilder builder,
  Note note, {
  TupletRatio? tuplet,
  int? voiceNumber,
  _TupletEdge? tupletEdge,
  String? tupletBracket,
  String? tupletShowNumber,
}) {
  if (note.dynamicElement != null) {
    _buildDynamicXml(builder, note.dynamicElement!);
  }
  _buildNoteXml(
    builder,
    note,
    tuplet: tuplet,
    voiceNumber: voiceNumber ?? note.voice,
    tupletEdge: tupletEdge,
    tupletBracket: tupletBracket,
    tupletShowNumber: tupletShowNumber,
  );
}

/// Emits a [Chord] as `<note>` + `<note><chord/>`…, hanging the chord-level
/// dynamic/articulations/ornaments off the FIRST note (MusicXML has no
/// chord-level notations container).
///
/// Every emitted `<note>` carries [Chord.duration], NOT the duration of the
/// inner [Note] it was built from. [Chord.duration] is the single rhythmic
/// authority everywhere else in the package — `Measure.musicalValueOf`,
/// `LayoutEngine` and `MidiMapper` all read it and ignore the inner values —
/// and MusicXML likewise requires every tone of a chord to share one
/// `<duration>`. Measured before this was wired: a `Chord` whose `duration`
/// was a dotted quarter but whose inner notes were plain quarters exported as
/// `<divisions>480`, `<duration>480</duration>` twice and ZERO `<dot/>`, so a
/// bar worth 0.375 came back as 0.25; a double-dotted half chord over inner
/// halves went 0.875 -> 0.5, and a whole-note chord over inner eighths went
/// 1.0 -> 0.125. Writing `chord.duration` makes all three exact.
void _buildChordXml(
  XmlBuilder builder,
  Chord chord, {
  TupletRatio? tuplet,
  int? voiceNumber,
  _TupletEdge? tupletEdge,
  String? tupletBracket,
  String? tupletShowNumber,
}) {
  if (chord.notes.isEmpty) return;
  final lead = chord.notes.first;
  final dynamicElement = chord.dynamic ?? lead.dynamicElement;
  if (dynamicElement != null) {
    _buildDynamicXml(builder, dynamicElement);
  }
  final resolvedVoice = voiceNumber ?? chord.voice ?? lead.voice;
  for (int index = 0; index < chord.notes.length; index++) {
    _buildNoteXml(
      builder,
      chord.notes[index],
      isChordTone: index > 0,
      durationOverride: chord.duration,
      tuplet: tuplet,
      voiceNumber: resolvedVoice,
      // The tuplet bracket belongs to the chord, i.e. to its first note.
      tupletEdge: index == 0 ? tupletEdge : null,
      tupletBracket: tupletBracket,
      tupletShowNumber: tupletShowNumber,
      extraArticulations: index == 0 ? chord.articulations : const [],
      extraOrnaments: index == 0 ? chord.ornaments : const [],
    );
  }
}

void _buildNoteXml(
  XmlBuilder builder,
  Note note, {
  bool isChordTone = false,
  Duration? durationOverride,
  TupletRatio? tuplet,
  int? voiceNumber,
  _TupletEdge? tupletEdge,
  String? tupletBracket,
  String? tupletShowNumber,
  List<ArticulationType> extraArticulations = const [],
  List<Ornament> extraOrnaments = const [],
}) {
  // The rhythmic value actually written out. A chord tone is emitted with the
  // Chord's own duration (see [_buildChordXml]); everything else uses its own.
  final effectiveDuration = durationOverride ?? note.duration;
  builder.element(
    'note',
    nest: () {
      if (note.isGraceNote) {
        builder.element('grace');
      }
      if (isChordTone) {
        builder.element('chord');
      }
      builder.element(
        'pitch',
        nest: () {
          builder.element('step', nest: note.pitch.step);
          if (note.pitch.alter != 0) {
            builder.element('alter', nest: note.pitch.alter);
          }
          builder.element('octave', nest: note.pitch.octave);
        },
      );
      // Grace notes carry no <duration> in MusicXML.
      if (!note.isGraceNote) {
        builder.element(
          'duration',
          nest: _durationDivisions(effectiveDuration, tuplet?.modifier ?? 1.0),
        );
      }
      // <tie> belongs right after <duration> in the MusicXML content model.
      if (note.tie != null) {
        builder.element(
          'tie',
          nest: () => builder.attribute(
            'type',
            note.tie == TieType.end ? 'stop' : 'start',
          ),
        );
      }
      // Explicit voice tagging, even outside a MultiVoiceMeasure: a Note that
      // declares Note.voice keeps it through the round trip.
      final resolvedVoice = voiceNumber ?? note.voice;
      if (resolvedVoice != null) {
        builder.element('voice', nest: resolvedVoice);
      }
      builder.element(
        'type',
        nest: _durationTypeToString(effectiveDuration.type),
      );
      for (int index = 0; index < effectiveDuration.dots; index++) {
        builder.element('dot');
      }
      // Cautionary/editorial accidental display (round-trips the parenthesis).
      if (note.accidentalParenthesis != AccidentalParenthesis.none) {
        final accName = _accidentalNameFromAlter(note.pitch.alter);
        if (accName != null) {
          builder.element(
            'accidental',
            nest: () {
              if (note.accidentalParenthesis ==
                  AccidentalParenthesis.parentheses) {
                builder.attribute('cautionary', 'yes');
                builder.attribute('parentheses', 'yes');
              } else {
                builder.attribute('editorial', 'yes');
                builder.attribute('bracket', 'yes');
              }
              builder.text(accName);
            },
          );
        }
      }
      if (tuplet != null) {
        builder.element(
          'time-modification',
          nest: () {
            builder.element('actual-notes', nest: tuplet.actualNotes);
            builder.element('normal-notes', nest: tuplet.normalNotes);
          },
        );
      }
      // `x` (dead) and parenthesised (ghost) tab noteheads; <notehead> goes
      // after <time-modification>/<stem> and before <staff>/<beam>.
      writeMusicXmlTabNotehead(builder, note);
      // Cross-staff display (keyboard music): the notehead is drawn on another
      // staff than its home one. Home staff is 1 in a single-Staff export.
      if (note.crossStaffMove != 0) {
        final target = 1 + note.crossStaffMove;
        builder.element('staff', nest: target < 1 ? 1 : target);
      }
      // Beam (begin/continue/end) — before notations, per MusicXML order.
      if (note.beam != null) {
        builder.element(
          'beam',
          nest: () {
            builder.attribute('number', '1');
            builder.text(switch (note.beam!) {
              BeamType.start => 'begin',
              BeamType.inner => 'continue',
              BeamType.end => 'end',
            });
          },
        );
      }
      final ornamentNames = <String>[
        for (final o in [...note.ornaments, ...extraOrnaments])
          if (_ornamentToString(o.type) != null) _ornamentToString(o.type)!,
      ];
      final articulations = <ArticulationType>{
        ...note.articulations,
        ...extraArticulations,
      };
      // Techniques already covered by an <articulations> child are skipped so
      // the same gesture is not written twice.
      final articulationNames = articulations
          .map(_articulationToString)
          .toSet();
      final technicalTechniques = <PlayingTechnique>[
        for (final t in note.techniques)
          if (!articulationNames.contains(_techniqueToString(t.type))) t,
      ];
      final hasTremolo = note.tremoloStrokes > 0;
      final legatoStop = _activeLegatoStops[note];
      final hasTabTechnical = hasMusicXmlTabTechnical(
        note,
        legatoStop: legatoStop,
      );
      final slideArticulation = musicXmlSlideArticulation(note);
      final startsSlide = startsMusicXmlSlide(note);
      final bool hasTupletNotation =
          tupletEdge != null && tupletEdge != _TupletEdge.inner;
      if (articulations.isNotEmpty ||
          note.slur != null ||
          ornamentNames.isNotEmpty ||
          technicalTechniques.isNotEmpty ||
          hasTabTechnical ||
          slideArticulation != null ||
          startsSlide ||
          _activeSlideStops.contains(note) ||
          hasTremolo ||
          hasTupletNotation) {
        builder.element(
          'notations',
          nest: () {
            if (note.slur != null) {
              builder.element(
                'slur',
                nest: () => builder.attribute(
                  'type',
                  note.slur == SlurType.end ? 'stop' : 'start',
                ),
              );
            }
            if (_activeSlideStops.contains(note)) {
              builder.element(
                'slide',
                nest: () => builder.attribute('type', 'stop'),
              );
            }
            if (startsSlide) {
              builder.element(
                'slide',
                nest: () => builder.attribute('type', 'start'),
              );
            }
            if (hasTupletNotation) {
              _buildTupletNotationXml(
                builder,
                tupletEdge,
                bracket: tupletBracket,
                showNumber: tupletShowNumber,
              );
            }
            if (ornamentNames.isNotEmpty || hasTremolo) {
              builder.element(
                'ornaments',
                nest: () {
                  for (final name in ornamentNames) {
                    builder.element(name);
                  }
                  // 1–5 strokes; <tremolo> is an <ornaments> child in MusicXML.
                  if (hasTremolo) {
                    final strokes = note.tremoloStrokes > 8
                        ? 8
                        : note.tremoloStrokes;
                    builder.element(
                      'tremolo',
                      nest: () {
                        builder.attribute('type', 'single');
                        builder.text(strokes.toString());
                      },
                    );
                  }
                },
              );
            }
            if (technicalTechniques.isNotEmpty || hasTabTechnical) {
              builder.element(
                'technical',
                nest: () {
                  for (final technique in technicalTechniques) {
                    _buildTechnicalChild(builder, technique);
                  }
                  writeMusicXmlTabTechnical(
                    builder,
                    note,
                    legatoStop: legatoStop,
                  );
                },
              );
            }
            if (articulations.isNotEmpty || slideArticulation != null) {
              builder.element(
                'articulations',
                nest: () {
                  for (final articulation in articulations) {
                    builder.element(_articulationToString(articulation));
                  }
                  if (slideArticulation != null) {
                    builder.element(slideArticulation);
                  }
                },
              );
            }
          },
        );
      }
      // Lyric verses (one <lyric> per syllable, numbered by verse), with the
      // melisma `<extend>` the renderer draws; a note held under a melisma
      // carries only `<extend type="stop"/>` at its end.
      final syllables = note.syllables;
      final extendsOf = _lyricExtends?[note];
      var verseCount = syllables?.length ?? 0;
      for (final v in extendsOf?.keys ?? const <int>[]) {
        if (v + 1 > verseCount) verseCount = v + 1;
      }
      for (var v = 0; v < verseCount; v++) {
        final syl = syllables != null && v < syllables.length
            ? syllables[v]
            : null;
        final hasText = syl != null && syl.text.isNotEmpty;
        final extend = extendsOf?[v];
        if (!hasText && extend == null) continue;
        builder.element(
          'lyric',
          nest: () {
            builder.attribute('number', '${v + 1}');
            if (hasText) _buildSyllableTextXml(builder, syl);
            if (extend != null) {
              builder.element(
                'extend',
                nest: () => builder.attribute('type', extend),
              );
            }
          },
        );
      }
    },
  );
}

String? _ornamentToString(OrnamentType type) => switch (type) {
  OrnamentType.trill ||
  OrnamentType.trillNatural ||
  OrnamentType.trillSharp ||
  OrnamentType.trillFlat ||
  OrnamentType.shortTrill ||
  OrnamentType.pralltriller => 'trill-mark',
  OrnamentType.mordent => 'mordent',
  OrnamentType.invertedMordent => 'inverted-mordent',
  OrnamentType.turn => 'turn',
  OrnamentType.turnInverted || OrnamentType.invertedTurn => 'inverted-turn',
  OrnamentType.turnSlash => 'turn',
  _ => null,
};

/// MusicXML `<accidental>` name for a chromatic alteration in semitones.
String? _accidentalNameFromAlter(double alter) => switch (alter) {
  2.0 => 'double-sharp',
  1.0 => 'sharp',
  0.0 => 'natural',
  -1.0 => 'flat',
  -2.0 => 'flat-flat',
  _ => null,
};

String _syllabicToString(SyllableType type) => switch (type) {
  SyllableType.single => 'single',
  SyllableType.initial => 'begin',
  SyllableType.middle => 'middle',
  SyllableType.hyphen => 'middle',
  SyllableType.terminal => 'end',
};

void _buildRestXml(
  XmlBuilder builder,
  Rest rest, {
  TupletRatio? tuplet,
  int? voiceNumber,
  _TupletEdge? tupletEdge,
  String? tupletBracket,
  String? tupletShowNumber,
}) {
  builder.element(
    'note',
    nest: () {
      builder.element('rest');
      builder.element(
        'duration',
        nest: _durationDivisions(rest.duration, tuplet?.modifier ?? 1.0),
      );
      if (voiceNumber != null) {
        builder.element('voice', nest: voiceNumber);
      }
      builder.element('type', nest: _durationTypeToString(rest.duration.type));
      for (int index = 0; index < rest.duration.dots; index++) {
        builder.element('dot');
      }
      if (tuplet != null) {
        builder.element(
          'time-modification',
          nest: () {
            builder.element('actual-notes', nest: tuplet.actualNotes);
            builder.element('normal-notes', nest: tuplet.normalNotes);
          },
        );
      }
      if (tupletEdge != null && tupletEdge != _TupletEdge.inner) {
        builder.element(
          'notations',
          nest: () => _buildTupletNotationXml(
            builder,
            tupletEdge,
            bracket: tupletBracket,
            showNumber: tupletShowNumber,
          ),
        );
      }
    },
  );
}

/// Emits a [Dynamic] as `<direction placement="below">` (or `"above"` when
/// the model places it there): a `<wedge>` for hairpins
/// (crescendo/diminuendo), otherwise `<dynamics>` with the matching MusicXML
/// dynamic element (`<ff/>`, `<sfz/>`, …).
void _buildDynamicXml(XmlBuilder builder, Dynamic dynamic) {
  final wedge = switch (dynamic.type) {
    DynamicType.crescendo => 'crescendo',
    DynamicType.diminuendo => 'diminuendo',
    _ => null,
  };
  builder.element(
    'direction',
    nest: () {
      builder.attribute(
        'placement',
        dynamic.placement == TextPlacement.above ? 'above' : 'below',
      );
      builder.element(
        'direction-type',
        nest: () {
          if (_isHairpinDynamic(dynamic)) {
            builder.element(
              'wedge',
              nest: () => builder.attribute('type', wedge ?? 'crescendo'),
            );
          } else {
            builder.element(
              'dynamics',
              nest: () {
                final name = _dynamicTypeToString(dynamic.type);
                if (name == 'other-dynamics') {
                  builder.element(
                    'other-dynamics',
                    nest: dynamic.customText ?? dynamic.type.name,
                  );
                } else {
                  builder.element(name);
                }
              },
            );
          }
        },
      );
    },
  );
}

/// True when [dynamic] is exported as a `<wedge>` rather than as `<dynamics>`.
bool _isHairpinDynamic(Dynamic dynamic) =>
    dynamic.isHairpin ||
    dynamic.type == DynamicType.crescendo ||
    dynamic.type == DynamicType.diminuendo;

/// True when exporting [element] opens a `<wedge>` that still has to be closed
/// by a `<wedge type="stop"/>` before the part ends.
bool _opensHairpin(MusicalElement element) {
  if (element is Dynamic) return _isHairpinDynamic(element);
  if (element is Note) {
    final d = element.dynamicElement;
    return d != null && _isHairpinDynamic(d);
  }
  if (element is Chord) {
    final d =
        element.dynamic ??
        (element.notes.isEmpty ? null : element.notes.first.dynamicElement);
    return d != null && _isHairpinDynamic(d);
  }
  if (element is Tuplet) return element.elements.any(_opensHairpin);
  return false;
}

/// Closes an open hairpin: `<wedge type="stop"/>`.
void _buildWedgeStopXml(XmlBuilder builder) {
  builder.element(
    'direction',
    nest: () {
      builder.attribute('placement', 'below');
      builder.element(
        'direction-type',
        nest: () => builder.element(
          'wedge',
          nest: () => builder.attribute('type', 'stop'),
        ),
      );
    },
  );
}

void _buildTempoXml(XmlBuilder builder, TempoMark tempo) {
  builder.element(
    'direction',
    nest: () {
      builder.attribute('placement', 'above');
      builder.element(
        'direction-type',
        nest: () {
          if (tempo.bpm != null) {
            builder.element(
              'metronome',
              nest: () {
                // A tempo kept for playback only (`TempoMark.visible`).
                if (!tempo.visible) builder.attribute('print-object', 'no');
                builder.element(
                  'beat-unit',
                  nest: _durationTypeToString(tempo.beatUnit),
                );
                builder.element('per-minute', nest: tempo.bpm);
              },
            );
          }
          if (tempo.text != null && (tempo.visible || tempo.bpm == null)) {
            builder.element('words', nest: tempo.text);
          }
        },
      );
      // Playback tempo, in quarter notes per minute, for sequencer round trips.
      if (tempo.bpm != null) {
        builder.element(
          'sound',
          nest: () => builder.attribute(
            'tempo',
            _quarterNotesPerMinute(tempo).toString(),
          ),
        );
      }
    },
  );
}

/// `<sound tempo=>` is always expressed in quarter notes per minute, so a
/// `beatUnit` other than the quarter has to be converted.
int _quarterNotesPerMinute(TempoMark tempo) {
  final bpm = tempo.bpm ?? 0;
  final beat = Duration(tempo.beatUnit);
  final quarter = const Duration(DurationType.quarter).realValue;
  if (quarter <= 0 || beat.realValue <= 0) return bpm;
  final value = (bpm * beat.realValue / quarter).round();
  return value < 1 ? 1 : value;
}

String _durationTypeToString(DurationType type) {
  return switch (type) {
    DurationType.maxima => 'maxima',
    DurationType.long => 'long',
    DurationType.breve => 'breve',
    DurationType.whole => 'whole',
    DurationType.half => 'half',
    DurationType.quarter => 'quarter',
    DurationType.eighth => 'eighth',
    DurationType.sixteenth => '16th',
    DurationType.thirtySecond => '32nd',
    DurationType.sixtyFourth => '64th',
    DurationType.oneHundredTwentyEighth => '128th',
    DurationType.twoHundredFiftySixth => '256th',
    DurationType.fiveHundredTwelfth => '512th',
    DurationType.thousandTwentyFourth => '1024th',
    DurationType.twoThousandFortyEighth => '2048th',
  };
}

String _articulationToString(ArticulationType type) {
  return switch (type) {
    ArticulationType.staccato => 'staccato',
    ArticulationType.staccatissimo => 'staccatissimo',
    ArticulationType.accent => 'accent',
    ArticulationType.strongAccent => 'strong-accent',
    ArticulationType.tenuto => 'tenuto',
    ArticulationType.marcato => 'marcato',
    ArticulationType.legato => 'legato',
    ArticulationType.portato => 'portato',
    ArticulationType.upBow => 'up-bow',
    ArticulationType.downBow => 'down-bow',
    ArticulationType.harmonics => 'harmonics',
    ArticulationType.pizzicato => 'pizzicato',
    ArticulationType.snap => 'snap-pizzicato',
    ArticulationType.thumb => 'thumb-position',
    ArticulationType.stopped => 'stopped',
    ArticulationType.open => 'open-string',
    ArticulationType.halfStopped => 'half-muted',
  };
}

/// Names that really exist as `<technical>` children in MusicXML 4.0. Anything
/// else is written as `<other-technical>` so no information is silently lost.
const Set<String> _kTechnicalElements = <String>{
  'up-bow',
  'down-bow',
  'harmonic',
  'open-string',
  'thumb-position',
  'pluck',
  'double-tongue',
  'triple-tongue',
  'stopped',
  'snap-pizzicato',
  'hammer-on',
  'pull-off',
  'bend',
  'tap',
  'heel',
  'toe',
  'fingernails',
  'brass-bend',
  'flip',
  'smear',
  'open',
  'half-muted',
  'golpe',
};

/// Canonical MusicXML-ish name for a [TechniqueType]. Also used to detect a
/// technique already emitted as an `<articulations>` child (no duplicates).
String _techniqueToString(TechniqueType type) => switch (type) {
  TechniqueType.pizzicato => 'pizzicato',
  TechniqueType.snapPizzicato => 'snap-pizzicato',
  TechniqueType.colLegno => 'col-legno',
  TechniqueType.bowOnBridge => 'bow-on-bridge',
  TechniqueType.bowOnTailpiece => 'bow-on-tailpiece',
  TechniqueType.sulTasto => 'sul-tasto',
  TechniqueType.sulPonticello => 'sul-ponticello',
  TechniqueType.martellato => 'martellato',
  TechniqueType.ricochet => 'ricochet',
  TechniqueType.jet => 'jet',
  TechniqueType.vibrato => 'vibrato',
  TechniqueType.naturalHarmonic => 'natural-harmonic',
  TechniqueType.artificialHarmonic => 'artificial-harmonic',
  TechniqueType.multiphonics => 'multiphonics',
  TechniqueType.overblowing => 'overblowing',
  TechniqueType.tongueram => 'tongue-ram',
  TechniqueType.circularBreathing => 'circular-breathing',
  TechniqueType.flutter => 'flutter',
  TechniqueType.whistle => 'whistle',
  TechniqueType.growl => 'growl',
  TechniqueType.tremolo => 'tremolo',
};

/// Writes one `<technical>` child for [technique].
void _buildTechnicalChild(XmlBuilder builder, PlayingTechnique technique) {
  final name = _techniqueToString(technique.type);
  switch (technique.type) {
    case TechniqueType.naturalHarmonic:
      builder.element('harmonic', nest: () => builder.element('natural'));
      return;
    case TechniqueType.artificialHarmonic:
      builder.element('harmonic', nest: () => builder.element('artificial'));
      return;
    default:
      if (_kTechnicalElements.contains(name)) {
        builder.element(name);
      } else {
        // No dedicated element exists: keep the name (and any free text) in
        // <other-technical> instead of dropping the technique.
        final text = technique.text;
        builder.element(
          'other-technical',
          nest: text == null || text.isEmpty ? name : '$name: $text',
        );
      }
  }
}

/// MusicXML `<dynamics>` child name for [type].
///
/// The long-form enum values (`piano`, `forte`, …) collapse onto their
/// abbreviations because MusicXML only defines the abbreviated elements; a
/// round trip therefore normalises `DynamicType.piano` to `DynamicType.p`.
/// Values with no MusicXML equivalent return `other-dynamics`, which the caller
/// writes as `<other-dynamics>text</other-dynamics>` instead of dropping them.
String _dynamicTypeToString(DynamicType type) {
  return switch (type) {
    DynamicType.p || DynamicType.piano => 'p',
    DynamicType.pp || DynamicType.pianissimo => 'pp',
    DynamicType.ppp || DynamicType.pianississimo => 'ppp',
    DynamicType.pppp => 'pppp',
    DynamicType.ppppp => 'ppppp',
    DynamicType.pppppp => 'pppppp',
    DynamicType.mp || DynamicType.mezzoPiano => 'mp',
    DynamicType.mf || DynamicType.mezzoForte => 'mf',
    DynamicType.f || DynamicType.forte => 'f',
    DynamicType.ff || DynamicType.fortissimo => 'ff',
    DynamicType.fff || DynamicType.fortississimo => 'fff',
    DynamicType.ffff => 'ffff',
    DynamicType.fffff => 'fffff',
    DynamicType.ffffff => 'ffffff',
    DynamicType.sforzando => 'sfz',
    DynamicType.sforzandoFF => 'sffz',
    DynamicType.sforzandoPiano => 'sfp',
    DynamicType.sforzandoPianissimo => 'sfpp',
    DynamicType.rinforzando => 'rfz',
    DynamicType.fortePiano => 'fp',
    DynamicType.niente => 'n',
    // crescendo/diminuendo are emitted as <wedge>, never as <dynamics>.
    _ => 'other-dynamics',
  };
}

/// Hammer-on / pull-off ends of the staff being exported, per note (see
/// [musicXmlLegatoStops]). Set by [_buildMeasureXml].
Map<Note, TabLegato> _activeLegatoStops = const {};

/// Notes that end a slide of the staff being exported.
Set<Note> get _activeSlideStops =>
    _slideStopsCache[_activeLegatoStops] ?? const <Note>{};

final Expando<Map<Note, TabLegato>> _legatoStopsCache = Expando();
final Expando<Set<Note>> _slideStopsCache = Expando();

/// Legato and slide ends of [staff], resolved per voice across its bars.
Map<Note, TabLegato> _staffLegatoStops(Staff staff) {
  final byVoice = <int, List<MusicalElement>>{};
  for (final measure in staff.measures) {
    if (measure is MultiVoiceMeasure) {
      for (final v in measure.sortedVoices) {
        byVoice.putIfAbsent(v.number, () => []).addAll(v.elements);
      }
    } else {
      for (final e in measure.elements) {
        final voice = e is Note
            ? (e.voice ?? 1)
            : (e is Chord ? (e.voice ?? 1) : 1);
        byVoice.putIfAbsent(voice, () => []).add(e);
      }
    }
  }
  final stops = Map<Note, TabLegato>.identity();
  final slides = Set<Note>.identity();
  for (final elements in byVoice.values) {
    stops.addAll(musicXmlLegatoStops(elements));
    slides.addAll(musicXmlSlideStops(elements));
  }
  _slideStopsCache[stops] = slides;
  return stops;
}
