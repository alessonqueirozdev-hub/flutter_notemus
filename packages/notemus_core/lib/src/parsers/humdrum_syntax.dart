// lib/src/parsers/humdrum_syntax.dart
// The Humdrum syntax layer: records, spines and spine manipulators.
//
// Written from the Humdrum syntax reference (humdrum.org, "The Humdrum
// Syntax"). It knows nothing about **kern: it splits a document into records,
// follows every spine through splits (`*^`), joins (`*v`), exchanges (`*x`),
// additions (`*+`) and terminations (`*-`), and labels each field with the
// spine it belongs to. The **kern layer (kern_parser.dart) reads that.

import 'import_guard.dart';

/// An exact duration or time point, in whole notes.
///
/// Numerator and denominator stay below 2^26 after reduction, so every
/// product two of them form is exact in a JavaScript double as well as in a
/// 64-bit int; anything finer is not music and is rejected with a
/// [FormatException].
class HumRational implements Comparable<HumRational> {
  factory HumRational(int numerator, [int denominator = 1]) {
    if (denominator == 0) {
      throw const FormatException('Humdrum duration with a zero denominator.');
    }
    if (denominator < 0) {
      numerator = -numerator;
      denominator = -denominator;
    }
    final g = _gcd(numerator.abs(), denominator);
    final n = g == 0 ? 0 : numerator ~/ g;
    final d = g == 0 ? 1 : denominator ~/ g;
    if (n.abs() >= _limit || d >= _limit) {
      throw const FormatException(
        'Humdrum rhythm too fine to represent (a duration or time point '
        'exceeds the supported precision).',
      );
    }
    return HumRational._(n, d);
  }

  const HumRational._(this.numerator, this.denominator);

  static const int _limit = 1 << 26;

  static const HumRational zero = HumRational._(0, 1);

  final int numerator;
  final int denominator;

  static int _gcd(int a, int b) {
    while (b != 0) {
      final t = a % b;
      a = b;
      b = t;
    }
    return a;
  }

  HumRational operator +(HumRational o) {
    final g = _gcd(denominator, o.denominator);
    final ad = denominator ~/ g;
    final bd = o.denominator ~/ g;
    _check(ad, o.denominator);
    return HumRational(
      numerator * bd + o.numerator * ad,
      ad * o.denominator,
    );
  }

  HumRational operator -(HumRational o) => this + HumRational._(-o.numerator, o.denominator);

  HumRational operator *(HumRational o) {
    final g1 = _gcd(numerator.abs(), o.denominator);
    final g2 = _gcd(o.numerator.abs(), denominator);
    final n1 = g1 == 0 ? numerator : numerator ~/ g1;
    final d2 = g1 == 0 ? o.denominator : o.denominator ~/ g1;
    final n2 = g2 == 0 ? o.numerator : o.numerator ~/ g2;
    final d1 = g2 == 0 ? denominator : denominator ~/ g2;
    _check(n1, n2);
    _check(d1, d2);
    return HumRational(n1 * n2, d1 * d2);
  }

  HumRational operator /(HumRational o) {
    if (o.numerator == 0) {
      throw const FormatException('Humdrum duration divided by zero.');
    }
    return this * HumRational(o.denominator, o.numerator);
  }

  static void _check(int a, int b) {
    // Both factors are below 2^26 except after a gcd split, where they are
    // smaller still; a product at or past 2^52 means the reduced result
    // cannot fit either.
    if (a.abs() >= _limit || b.abs() >= _limit) {
      throw const FormatException(
        'Humdrum rhythm too fine to represent (a duration or time point '
        'exceeds the supported precision).',
      );
    }
  }

  bool get isZero => numerator == 0;
  bool get isNegative => numerator < 0;
  bool get isPositive => numerator > 0;

  /// True when the denominator is a power of two: a value plain note values
  /// and dots can spell without a tuplet.
  bool get isDyadic => denominator & (denominator - 1) == 0;

  double toDouble() => numerator / denominator;

  @override
  int compareTo(HumRational other) =>
      (numerator * other.denominator).compareTo(other.numerator * denominator);

  bool operator <(HumRational o) => compareTo(o) < 0;
  bool operator <=(HumRational o) => compareTo(o) <= 0;
  bool operator >(HumRational o) => compareTo(o) > 0;
  bool operator >=(HumRational o) => compareTo(o) >= 0;

  @override
  bool operator ==(Object other) =>
      other is HumRational &&
      other.numerator == numerator &&
      other.denominator == denominator;

  @override
  int get hashCode => Object.hash(numerator, denominator);

  @override
  String toString() =>
      denominator == 1 ? '$numerator' : '$numerator/$denominator';
}

/// What a Humdrum record is.
enum HumRecordKind {
  /// `!!!KEY: value`
  reference,

  /// `!!comment`
  globalComment,

  /// A line of `**` tokens (the first, or one after `*+`).
  exclusive,

  /// A line of `*` tokens, manipulators included.
  interpretation,

  /// A line of `!` tokens.
  localComment,

  /// A line of `=` tokens.
  barline,

  /// Any other spine line.
  data,
}

/// The spine a field sits in.
class HumSpine {
  HumSpine(this.track, this.exclusive);

  /// Primary spine number, 1-based, in order of first appearance.
  final int track;

  /// The exclusive interpretation, e.g. `**kern`; null for a spine added by
  /// `*+` whose `**` line has not been read yet.
  String? exclusive;

  @override
  String toString() => '$track$exclusive';
}

/// One field of a spine record.
class HumField {
  HumField(this.token, this.spine, this.subtrack);

  final String token;
  final HumSpine spine;

  /// 1-based position among the fields of the same track on this record:
  /// the voice, after `*^` has split the spine.
  final int subtrack;

  int get track => spine.track;
  String? get exclusive => spine.exclusive;

  @override
  String toString() => '$token@${spine.track}.$subtrack';
}

/// One record (line) of a Humdrum document.
class HumRecord {
  HumRecord(this.kind, this.lineNumber, this.text, this.fields);

  final HumRecordKind kind;

  /// 1-based line number in the source.
  final int lineNumber;

  /// The whole line, for global records.
  final String text;

  /// The fields of a spine record, in column order; empty for global
  /// records.
  final List<HumField> fields;

  /// Time from the start of the document, in whole notes; set by the **kern
  /// layer.
  HumRational time = HumRational.zero;

  /// Duration until the next data record, in whole notes; set by the **kern
  /// layer.
  HumRational duration = HumRational.zero;
}

/// A Humdrum document split into records, every field labelled with its
/// spine.
class HumdrumDocument {
  HumdrumDocument._(this.records, this.references, this.trackCount);

  final List<HumRecord> records;

  /// Reference records (`!!!KEY: value`), in order; the key keeps any
  /// `@language` suffix.
  final List<MapEntry<String, String>> references;

  /// Number of primary spines ever opened.
  final int trackCount;

  /// The value of the first reference record named [key], or null.
  String? reference(String key) {
    for (final entry in references) {
      if (entry.key == key) return entry.value;
    }
    return null;
  }

  /// Splits [source] into records and follows the spines.
  ///
  /// Throws a [FormatException] for a document that has no spine at all, and
  /// an [ImportLimitException] past [ImportLimits.maxInputLength] or when
  /// the document opens more spines than [maxSpines]. A record whose field
  /// count does not match the open spines is padded or cut, with a warning:
  /// a stray tab should cost one record, not the file.
  static HumdrumDocument parse(
    String source, {
    List<String>? warnings,
    ImportLimits limits = ImportLimits.defaults,
    int maxSpines = 1024,
  }) {
    checkInputLength(source.length, 'Humdrum', limits);
    final records = <HumRecord>[];
    final references = <MapEntry<String, String>>[];
    var spines = <HumSpine>[];
    var started = false;
    var trackCount = 0;
    var ended = false;
    final lines = source.split('\n');
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i];
      if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
      if (i == 0 && line.startsWith('﻿')) line = line.substring(1);
      final number = i + 1;
      if (line.startsWith('!!')) {
        if (line.startsWith('!!!')) {
          final colon = line.indexOf(':');
          if (colon > 3) {
            final key = line.substring(3, colon).trim();
            final value = line.substring(colon + 1).trim();
            references.add(MapEntry(key, value));
          }
          records.add(HumRecord(HumRecordKind.reference, number, line, []));
        } else {
          records.add(HumRecord(HumRecordKind.globalComment, number, line, []));
        }
        continue;
      }
      if (line.trim().isEmpty) continue; // tolerated, though not Humdrum
      if (ended) {
        // A second segment (a new `**` line after every spine ended).
        if (line.startsWith('**')) {
          warnings?.add(
            'Humdrum line $number: a second spine segment starts here; only '
            'the first was imported.',
          );
        }
        break;
      }
      var tokens = line.split('\t');
      if (!started) {
        if (!tokens.every((t) => t.startsWith('**'))) {
          throw FormatException(
            'Humdrum line $number: expected an exclusive interpretation '
            '(**kern ...) before any data.',
          );
        }
        if (tokens.length > maxSpines) {
          throw ImportLimitException(
            'maxStaves',
            tokens.length,
            maxSpines,
            'Humdrum spine count',
          );
        }
        spines = [for (final t in tokens) HumSpine(++trackCount, t)];
        started = true;
        records.add(
          HumRecord(HumRecordKind.exclusive, number, line, [
            for (var c = 0; c < spines.length; c++)
              HumField(tokens[c], spines[c], 1),
          ]),
        );
        _numberSubtracks(records.last);
        continue;
      }
      if (tokens.length != spines.length) {
        warnings?.add(
          'Humdrum line $number has ${tokens.length} fields but '
          '${spines.length} spines are open; the record was '
          '${tokens.length < spines.length ? 'padded' : 'cut'}.',
        );
        final kind = _kindOf(tokens.first);
        final filler = switch (kind) {
          HumRecordKind.interpretation || HumRecordKind.exclusive => '*',
          HumRecordKind.localComment => '!',
          HumRecordKind.barline => tokens.first,
          _ => '.',
        };
        tokens = [
          for (var c = 0; c < spines.length; c++)
            c < tokens.length ? tokens[c] : filler,
        ];
      }
      final kind = _recordKind(tokens);
      final fields = <HumField>[];
      for (var c = 0; c < spines.length; c++) {
        fields.add(HumField(tokens[c], spines[c], 1));
      }
      final record = HumRecord(kind, number, line, fields);
      _numberSubtracks(record);
      records.add(record);
      if (kind == HumRecordKind.interpretation ||
          kind == HumRecordKind.exclusive) {
        final next = _manipulate(record, warnings, () => ++trackCount);
        if (next.length > maxSpines) {
          throw ImportLimitException(
            'maxStaves',
            next.length,
            maxSpines,
            'Humdrum spine count',
          );
        }
        spines = next;
        if (spines.isEmpty) ended = true;
      }
    }
    if (!started) {
      throw const FormatException(
        'Not a Humdrum document: no exclusive interpretation (**kern ...).',
      );
    }
    return HumdrumDocument._(records, references, trackCount);
  }

  static HumRecordKind _kindOf(String token) {
    if (token.startsWith('**')) return HumRecordKind.exclusive;
    if (token.startsWith('*')) return HumRecordKind.interpretation;
    if (token.startsWith('!')) return HumRecordKind.localComment;
    if (token.startsWith('=')) return HumRecordKind.barline;
    return HumRecordKind.data;
  }

  /// The kind of a spine record, from its first field. A record that mixes
  /// kinds is read as its first field says; the other fields are then taken
  /// as they come (an `*` in a data record is a null-like token).
  static HumRecordKind _recordKind(List<String> tokens) {
    final first = _kindOf(tokens.first);
    if (first == HumRecordKind.exclusive ||
        first == HumRecordKind.interpretation) {
      // `**kern` can share a record with `*` fields after `*+`.
      return tokens.every((t) => t.startsWith('*'))
          ? (tokens.any((t) => t.startsWith('**'))
                ? HumRecordKind.exclusive
                : HumRecordKind.interpretation)
          : first;
    }
    return first;
  }

  static void _numberSubtracks(HumRecord record) {
    final seen = <int, int>{};
    for (var c = 0; c < record.fields.length; c++) {
      final f = record.fields[c];
      final sub = (seen[f.track] ?? 0) + 1;
      seen[f.track] = sub;
      record.fields[c] = HumField(f.token, f.spine, sub);
    }
  }

  /// The spines open after interpretation [record].
  static List<HumSpine> _manipulate(
    HumRecord record,
    List<String>? warnings,
    int Function() newTrack,
  ) {
    for (final f in record.fields) {
      if (f.token.startsWith('**')) f.spine.exclusive = f.token;
    }
    return carry<HumSpine>(
      record,
      [for (final f in record.fields) f.spine],
      split: (s) => s,
      join: (joined) => joined.first,
      add: () => HumSpine(newTrack(), null),
      warnings: warnings,
    );
  }

  /// Carries per-column [values] across the manipulators of interpretation
  /// [record]: the value of every column open after it.
  ///
  /// `*^` gives both halves `split(value)` (the left half keeps the
  /// original), `*v` runs become `join(values)`, `*x` pairs swap, `*+` adds
  /// `add()` to the right and `*-` drops the column. [values] has one entry
  /// per field of [record].
  static List<T> carry<T>(
    HumRecord record,
    List<T> values, {
    required T Function(T value) split,
    required T Function(List<T> joined) join,
    required T Function() add,
    List<String>? warnings,
  }) {
    final fields = record.fields;
    final next = <T>[];
    var c = 0;
    while (c < fields.length) {
      final token = fields[c].token;
      final value = values[c];
      if (token == '*^') {
        next
          ..add(value)
          ..add(split(value));
        c++;
      } else if (token == '*v') {
        var end = c + 1;
        while (end < fields.length &&
            fields[end].token == '*v' &&
            fields[end].track == fields[c].track) {
          end++;
        }
        if (end - c == 1) {
          warnings?.add(
            'Humdrum line ${record.lineNumber}: a lone *v joins nothing; '
            'ignored.',
          );
        }
        // Adjacent `*v` of one track join into one spine. A run that crosses
        // a track boundary is read as one join per track, so that two
        // tracks can close their splits on the same record.
        next.add(join(values.sublist(c, end)));
        c = end;
      } else if (token == '*x') {
        if (c + 1 < fields.length && fields[c + 1].token == '*x') {
          next
            ..add(values[c + 1])
            ..add(value);
          c += 2;
        } else {
          warnings?.add(
            'Humdrum line ${record.lineNumber}: a lone *x exchanges '
            'nothing; ignored.',
          );
          next.add(value);
          c++;
        }
      } else if (token == '*+') {
        next
          ..add(value)
          ..add(add());
        c++;
      } else if (token == '*-') {
        c++;
      } else {
        next.add(value);
        c++;
      }
    }
    return next;
  }
}
