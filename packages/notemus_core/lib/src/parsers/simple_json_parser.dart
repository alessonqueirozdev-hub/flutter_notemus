// lib/src/parsers/simple_json_parser.dart

import 'dart:convert';
import '../../core/core.dart';
import 'import_guard.dart';

/// Parser for formato JSON simplificado with suporte a lyrics (lyrics)
///
/// Formato aceito:
/// ```json
/// [
///   {
///     "note": "C4",
///     "lyric": "Dó",
///     "duration": "quarter"
///   }
/// ]
/// ```
class SimpleJsonParser {
  /// Converts array JSON simplificado for Staff completo
  ///
  /// Example:
  /// ```dart
  /// final jsonString = '''
  /// [
  ///   {"note": "C4", "lyric": "Dó", "duration": "quarter"},
  ///   {"note": "D4", "lyric": "Ré", "duration": "half"}
  /// ]
  /// ''';
  ///
  /// final staff = SimpleJsonParser.parseSimpleNotes(jsonString);
  /// ```
  ///
  /// Throws a [FormatException] when [jsonString] is not a JSON array of
  /// objects, or a note in it is malformed; see `ImportLimits` for the bounds
  /// on its size. Entries without a `"note"` are skipped.
  static Staff parseSimpleNotes(
    String jsonString, {
    ClefType clefType = ClefType.treble,
    int keySignatureFifths = 0,
    int timeSignatureNumerator = 4,
    int timeSignatureDenominator = 4,
    bool autoBarlines = true,
  }) => guardImport('simple JSON', () {
    final notesJson = _decode(jsonString);
    // Every unchecked cast here used to escape as a TypeError: an object at
    // the root, a number in the array, `"note": 5`, `"duration": []`.
    if (notesJson is! List<dynamic>) {
      throw const FormatException(
        'Simple notes JSON must be an array of note objects.',
      );
    }
    final staff = Staff();

    // criar first measure with atributos
    var currentMeasure = Measure();
    currentMeasure.add(Clef(clefType: clefType));
    currentMeasure.add(KeySignature(keySignatureFifths));
    currentMeasure.add(
      TimeSignature(
        numerator: timeSignatureNumerator,
        denominator: timeSignatureDenominator,
      ),
    );

    double currentDuration = 0.0;
    final measureCapacity = timeSignatureNumerator / timeSignatureDenominator;

    for (var index = 0; index < notesJson.length; index++) {
      final noteJson = notesJson[index];
      if (noteJson is! Map<String, dynamic>) {
        throw FormatException(
          'Simple notes JSON entry $index is not an object: $noteJson',
        );
      }
      final note = _parseSimpleNote(noteJson);
      if (note == null) continue;

      final noteDuration = note.duration.realValue;

      // If a note not cabe no current measure, criar new measure
      if (currentDuration + noteDuration > measureCapacity) {
        if (autoBarlines) {
          currentMeasure.add(Barline(type: BarlineType.single));
        }
        staff.add(currentMeasure);

        currentMeasure = Measure();
        currentDuration = 0.0;
      }

      currentMeasure.add(note);
      currentDuration += noteDuration;

      // If completou o measure exatamente, iniciar new
      if (currentDuration >= measureCapacity) {
        if (autoBarlines) {
          currentMeasure.add(Barline(type: BarlineType.single));
        }
        staff.add(currentMeasure);

        currentMeasure = Measure();
        currentDuration = 0.0;
      }
    }

    // add last measure if tiver notes
    if (currentMeasure.elements.isNotEmpty) {
      if (autoBarlines) {
        currentMeasure.add(Barline(type: BarlineType.final_));
      }
      staff.add(currentMeasure);
    }

    return staff;
  });

  /// Decodes [source], bounded by `ImportLimits.maxInputLength` and
  /// `ImportLimits.maxNestingDepth`.
  static Object? _decode(String source) {
    checkInputLength(source.length, 'Simple JSON');
    checkJsonNesting(source, 'Simple JSON');
    return jsonDecode(source);
  }

  /// The string under [key], [fallback] when it is absent or null.
  ///
  /// Throws a [FormatException] when it holds anything but a string.
  static String _string(
    Map<String, dynamic> json,
    String key,
    String fallback,
  ) {
    final value = json[key];
    if (value == null) return fallback;
    if (value is String) return value;
    throw FormatException('Simple JSON "$key" must be a string, not: $value');
  }

  /// The integer under [key], [fallback] when it is absent or null.
  ///
  /// Throws a [FormatException] when it holds anything but an integer.
  static int _int(Map<String, dynamic> json, String key, int fallback) {
    final value = json[key];
    if (value == null) return fallback;
    if (value is int && value.abs() <= 0x7FFFFFFF) return value;
    throw FormatException('Simple JSON "$key" must be an integer, not: $value');
  }

  /// Parse de a note no formato simplificado
  static Note? _parseSimpleNote(Map<String, dynamic> json) {
    final noteValue = json['note'];
    if (noteValue == null) return null;
    if (noteValue is! String) {
      throw FormatException('Simple JSON "note" must be a string: $noteValue');
    }

    final pitch = _parsePitchFromString(noteValue);
    if (pitch == null) return null;

    final duration = _parseDuration(_string(json, 'duration', 'quarter'));

    return Note(pitch: pitch, duration: duration);
  }

  /// Converts string de note for object Pitch
  ///
  /// Formatos aceitos:
  /// - "C4" → Dó na 4ª oitava
  /// - "C#4" → Dó sharp na 4ª oitava
  /// - "Db4" → Ré flat na 4ª oitava
  /// - "C##4" → Dó dobrado sharp
  /// - "Cbb4" → Dó dobrado flat
  static Pitch? _parsePitchFromString(String noteString) {
    if (noteString.isEmpty) return null;

    // Extrair step (primeira lyric)
    final step = noteString[0].toUpperCase();
    if (!'ABCDEFG'.contains(step)) return null;

    // Extrair alteração and oitava
    double alter = 0.0;
    int octave = 4; // Padrão

    int index = 1;

    // Parse de alterações (#, b)
    while (index < noteString.length) {
      if (noteString[index] == '#') {
        alter += 1.0;
        index++;
      } else if (noteString[index] == 'b') {
        alter -= 1.0;
        index++;
      } else {
        break;
      }
    }

    // Parse de oitava (resto of the string)
    if (index < noteString.length) {
      octave = int.tryParse(noteString.substring(index)) ?? 4;
    }
    // Same range the other importers enforce: C-1 is MIDI 0, G9 MIDI 127,
    // and anything past octave 10 is not a pitch ("C99999999" used to reach
    // the model and the MIDI mapper unchanged).
    if (octave < -1 || octave > 10) {
      throw FormatException(
        'Simple JSON note "$noteString" has octave $octave; expected -1..10.',
      );
    }

    return Pitch(step: step, octave: octave, alter: alter);
  }

  /// Converts string de duração for object Duration
  static Duration _parseDuration(String durationString) {
    DurationType type;

    switch (durationString.toLowerCase()) {
      case 'whole':
      case 'semibreve':
        type = DurationType.whole;
        break;
      case 'half':
      case 'minima':
        type = DurationType.half;
        break;
      case 'quarter':
      case 'seminima':
        type = DurationType.quarter;
        break;
      case 'eighth':
      case 'colcheia':
        type = DurationType.eighth;
        break;
      case 'sixteenth':
      case 'semicolcheia':
        type = DurationType.sixteenth;
        break;
      case '32nd':
      case 'fusa':
        type = DurationType.thirtySecond;
        break;
      case '64th':
      case 'semifusa':
        type = DurationType.sixtyFourth;
        break;
      default:
        type = DurationType.quarter;
    }

    return Duration(type);
  }

  /// Renders Only a elemento isolado (ex: treble clef)
  ///
  /// Example:
  /// ```dart
  /// final clefJson = '{"type": "clef", "clefType": "treble"}';
  /// final element = SimpleJsonParser.parseSingleElement(clefJson);
  /// ```
  ///
  /// Throws a [FormatException] when [jsonString] is not a JSON object or a
  /// field has the wrong type.
  static MusicalElement? parseSingleElement(String jsonString) =>
      guardImport('simple JSON', () => _parseSingleElement(jsonString));

  static MusicalElement? _parseSingleElement(String jsonString) {
    final json = _decode(jsonString);
    if (json is! Map<String, dynamic>) {
      throw const FormatException('A simple JSON element must be an object.');
    }
    final String type = _string(json, 'type', '');

    switch (type) {
      case 'clef':
        return _parseClef(json);

      case 'keySignature':
        return _parseKeySignature(json);

      case 'timeSignature':
        return _parseTimeSignature(json);

      case 'note':
        return _parseSimpleNote(json);

      case 'rest':
        return _parseRest(json);

      case 'barline':
        return _parseBarline(json);

      case 'chordSymbol':
        return chordSymbolFromJson(json);

      default:
        return null;
    }
  }

  /// Reads a `chordSymbol` element (see `doc/json_schema.md`), the shape
  /// `JsonMusicExporter.chordSymbolToJson` writes.
  ///
  /// The reading is lenient: a field that is absent, of the wrong type or
  /// out of range is ignored, so documents written before a field existed,
  /// or by hand, still read. The symbol is built from `root` (with `kind`,
  /// `degrees`, `bass`, `kindText`), else from `noChord: true`, else from
  /// `literal`, else by parsing `text`. Returns null when none is there.
  static ChordSymbol? chordSymbolFromJson(Map<String, dynamic> json) {
    final placement = switch (json['placement']) {
      'below' => TextPlacement.below,
      'inside' => TextPlacement.inside,
      _ => TextPlacement.above,
    };
    final visible = json['visible'] is bool ? json['visible'] as bool : true;
    final rawOffset = json['offset'];
    final offset = rawOffset is num && rawOffset.isFinite && rawOffset >= 0
        ? rawOffset.toDouble()
        : null;
    final shape = _chordShape(json['chordShape']);
    final root = _chordStep(json['root']);
    final kindName = json['kind'];
    final kind = kindName is String ? ChordKind.fromMusicXml(kindName) : null;
    final kindText = json['kindText'] is String
        ? json['kindText'] as String
        : null;
    if (root != null) {
      return ChordSymbol(
        root: root,
        kind: kind ?? (kindText == null ? ChordKind.major : ChordKind.other),
        degrees: _chordDegrees(json['degrees']),
        bass: _chordStep(json['bass']),
        kindText: kindText,
        offset: offset,
        chordShape: shape,
        placement: placement,
        visible: visible,
      );
    }
    if (json['noChord'] == true) {
      return ChordSymbol(
        kind: ChordKind.none,
        kindText: kindText,
        offset: offset,
        chordShape: shape,
        placement: placement,
        visible: visible,
      );
    }
    final literal = json['literal'];
    if (literal is String) {
      return ChordSymbol(
        literal: literal,
        offset: offset,
        chordShape: shape,
        placement: placement,
        visible: visible,
      );
    }
    final text = json['text'];
    if (text is String && text.trim().isNotEmpty) {
      return ChordSymbol.parse(
        text,
        offset: offset,
        chordShape: shape,
        placement: placement,
        visible: visible,
      );
    }
    return null;
  }

  /// `{"step": "F", "alter": 1}`, or null.
  static ChordStep? _chordStep(Object? raw) {
    if (raw is! Map) return null;
    final step = raw['step'];
    if (step is! String || step.length != 1 || !'ABCDEFG'.contains(step)) {
      return null;
    }
    final alter = raw['alter'];
    return ChordStep(step, alter is int && alter.abs() <= 2 ? alter : 0);
  }

  static List<ChordDegree> _chordDegrees(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final d in raw)
        if (d is Map && d['value'] is int && (d['value'] as int).abs() <= 99)
          ChordDegree(
            d['value'] as int,
            d['alter'] is int && (d['alter'] as int).abs() <= 2
                ? d['alter'] as int
                : 0,
            switch (d['type']) {
              'add' => ChordDegreeType.add,
              'subtract' => ChordDegreeType.subtract,
              _ => ChordDegreeType.alter,
            },
          ),
    ];
  }

  /// A fretted diagram: `frets` (lowest string first, null = muted) and
  /// the optional `fingers`, `barres`, `baseFret` and `name`.
  static ChordShape? _chordShape(Object? raw) {
    if (raw is! Map || raw['frets'] is! List) return null;
    List<int?> numbers(Object? list) => list is List
        ? [for (final f in list) f is int && f >= 0 && f <= 99 ? f : null]
        : const [];
    int? number(Object? v) => v is int && v.abs() <= 99 ? v : null;
    final barres = raw['barres'];
    return ChordShape(
      name: raw['name'] is String ? raw['name'] as String : null,
      frets: numbers(raw['frets']),
      fingers: numbers(raw['fingers']),
      barres: [
        if (barres is List)
          for (final b in barres)
            if (b is Map &&
                number(b['fret']) != null &&
                number(b['firstString']) != null &&
                number(b['lastString']) != null)
              ChordBarre(
                fret: number(b['fret'])!,
                firstString: number(b['firstString'])!,
                lastString: number(b['lastString'])!,
                finger: number(b['finger']),
              ),
      ],
      baseFret: number(raw['baseFret']),
    );
  }

  static Clef? _parseClef(Map<String, dynamic> json) {
    final String clefTypeString = _string(json, 'clefType', 'treble');

    ClefType type;
    switch (clefTypeString.toLowerCase()) {
      case 'treble':
      case 'g':
      case 'sol':
        type = ClefType.treble;
        break;
      case 'bass':
      case 'f':
      case 'fa':
        type = ClefType.bass;
        break;
      case 'alto':
      case 'c':
      case 'do':
        type = ClefType.alto;
        break;
      case 'tenor':
        type = ClefType.tenor;
        break;
      case 'percussion':
        type = ClefType.percussion;
        break;
      case 'tab':
      case 'tab6':
        type = ClefType.tab6;
        break;
      case 'tab4':
        type = ClefType.tab4;
        break;
      default:
        type = ClefType.treble;
    }

    return Clef(clefType: type);
  }

  static KeySignature? _parseKeySignature(Map<String, dynamic> json) {
    final int fifths = _int(json, 'fifths', 0);
    if (fifths < -7 || fifths > 7) {
      throw FormatException(
        'Simple JSON key signature has $fifths fifths; expected -7..7.',
      );
    }
    return KeySignature(fifths);
  }

  static TimeSignature? _parseTimeSignature(Map<String, dynamic> json) {
    final int numerator = _int(json, 'numerator', 4);
    final int denominator = _int(json, 'denominator', 4);
    if (numerator < 1 ||
        numerator > 1024 ||
        denominator < 1 ||
        denominator > 1024) {
      throw FormatException(
        'Simple JSON time signature $numerator/$denominator: both terms must '
        'be in 1..1024.',
      );
    }
    return TimeSignature(numerator: numerator, denominator: denominator);
  }

  static Rest? _parseRest(Map<String, dynamic> json) {
    final duration = _parseDuration(_string(json, 'duration', 'quarter'));
    return Rest(duration: duration);
  }

  static Barline? _parseBarline(Map<String, dynamic> json) {
    final String typeString = _string(json, 'barlineType', 'single');

    BarlineType type;
    switch (typeString.toLowerCase()) {
      case 'single':
        type = BarlineType.single;
        break;
      case 'double':
        type = BarlineType.double;
        break;
      case 'final':
        type = BarlineType.final_;
        break;
      case 'repeatforward':
        type = BarlineType.repeatForward;
        break;
      case 'repeatbackward':
        type = BarlineType.repeatBackward;
        break;
      case 'repeatboth':
        type = BarlineType.repeatBoth;
        break;
      default:
        type = BarlineType.single;
    }

    return Barline(type: type);
  }

  /// Converts array de notes simples for JSON
  static String notesToSimpleJson(List<Note> notes) {
    final List<Map<String, dynamic>> jsonArray = [];

    for (final note in notes) {
      jsonArray.add({
        'note': _pitchToString(note.pitch),
        'duration': _durationToString(note.duration.type),
      });
    }

    return jsonEncode(jsonArray);
  }

  static String _pitchToString(Pitch pitch) {
    String result = pitch.step;

    // add alterações
    if (pitch.alter > 0) {
      result += '#' * pitch.alter.toInt();
    } else if (pitch.alter < 0) {
      result += 'b' * (-pitch.alter).toInt();
    }

    result += pitch.octave.toString();

    return result;
  }

  static String _durationToString(DurationType type) {
    switch (type) {
      case DurationType.whole:
        return 'whole';
      case DurationType.half:
        return 'half';
      case DurationType.quarter:
        return 'quarter';
      case DurationType.eighth:
        return 'eighth';
      case DurationType.sixteenth:
        return 'sixteenth';
      case DurationType.thirtySecond:
        return '32nd';
      case DurationType.sixtyFourth:
        return '64th';
      default:
        return 'quarter';
    }
  }
}
