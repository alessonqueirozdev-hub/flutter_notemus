// lib/src/parsers/lilypond_reader.dart
// LilyPond (.ly) import: a documented subset of the input language.
//
// Written from the LilyPond Notation Reference (the documented input
// language) and from files LilyPond reads, and checked against the MIDI the
// `lilypond` binary writes for the same files, used only as an external
// validator. No LilyPond source code was read, translated or ported. Scheme
// is never evaluated: a `#(...)` expression is skipped with a warning, except
// the few literal forms listed in [readLilyPond].

import '../../core/core.dart';
import 'import_guard.dart';
import 'lilypond_exporter.dart' show lyChordSymbolFromChordMode;
import 'lilypond_syntax.dart';
import 'parser_support.dart' show repeatTypeFromText;

/// Whether [source] reads as LilyPond input: it starts (after comments)
/// with a backslash command, a variable definition or music in braces that
/// is not a JSON object.
bool looksLikeLilyPondSource(String source) {
  var i = 0;
  final s = source;
  while (i < s.length) {
    final c = s.codeUnitAt(i);
    if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xFEFF) {
      i++;
      continue;
    }
    if (c == 0x25) {
      // % comment; `%abc` and `%%` open ABC files.
      if (s.startsWith('%abc', i) || s.startsWith('%%', i)) return false;
      if (s.startsWith('%{', i)) {
        final end = s.indexOf('%}', i + 2);
        if (end < 0) return false;
        i = end + 2;
        continue;
      }
      final end = s.indexOf('\n', i);
      if (end < 0) return false;
      i = end + 1;
      continue;
    }
    break;
  }
  if (i >= s.length) return false;
  final rest = s.substring(i, i + 64 > s.length ? s.length : i + 64);
  if (rest.startsWith(r'\')) return true;
  if (rest.startsWith('<<')) return true;
  if (rest.startsWith('{')) {
    final inner = rest.substring(1).trimLeft();
    return inner.isNotEmpty && !inner.startsWith('"') && !inner.startsWith('}');
  }
  return RegExp(r'^[A-Za-z]+\s*=\s*[\\{<#"]').hasMatch(rest);
}

/// Reads [source] into a [Score].
///
/// Literal Scheme forms read without evaluation: numbers and strings
/// (`#3`, `#"x"`), booleans (`##t`), symbols (`#'tickmark`), the empty list
/// `#'()`, `#(ly:make-moment n/d)`, `#'((volta "1.") ...)` and
/// `#'((2 2 3 8))` for `\compoundMeter`.
Score readLilyPond(
  String source, {
  List<String>? warnings,
  ImportLimits limits = ImportLimits.defaults,
}) {
  checkInputLength(source.length, 'LilyPond', limits);
  final parser = _Parser(source, warnings, limits);
  parser.parseFile();
  return _Builder(parser).build();
}

// ===================================================================== AST

/// A duration: written value, dots and multiplier.
class _Dur {
  const _Dur(this.type, this.dots, this.factor, {this.multiplied = false});

  final DurationType type;
  final int dots;
  final LyFraction factor;

  /// Written with a `*` multiplier (even `*1`).
  final bool multiplied;

  LyFraction get length => lyTypeValue(type) * lyDotFactor(dots) * factor;
}

/// A post-event: what follows a note, chord or rest.
class _Post {
  _Post(this.kind, [this.value, this.dir = '']);

  /// tie, slur, beam, art, orn, dyn, hairpin, span, end, text, string,
  /// arpeggio, glissando, rest.
  final String kind;
  final Object? value;

  /// `^`, `_`, `-` or empty.
  final String dir;
}

/// One note of a note or chord event, as written.
class _Head {
  _Head(this.step, this.alter, this.marks);

  final int step;
  final double alter;
  final int marks;
  bool force = false;
  bool cautionary = false;

  /// `=` octave check: the marks it names.
  int? check;
  final List<_Post> post = [];
}

/// Music: the parsed tree.
abstract class _M {}

class _Seq extends _M {
  _Seq(this.items);
  final List<_M> items;
}

class _Sim extends _M {
  _Sim(this.items, {this.separated = false});
  final List<_M> items;

  /// Branches separated by `\\`: each its own voice.
  final bool separated;
}

/// A note, chord, rest, skip, multi-measure rest, `q` or `<>`.
class _Ev extends _M {
  _Ev(this.kind, this.heads, this.dur, this.post);

  /// note, chord, rest, skip, mmrest, empty, q.
  final String kind;
  final List<_Head> heads;
  final _Dur dur;
  final List<_Post> post;

  /// `:N` tremolo.
  int? tremolo;
}

class _Cmd extends _M {
  _Cmd(this.name, [this.args = const []]);
  final String name;
  final List<Object?> args;
}

class _Tuplet extends _M {
  _Tuplet(this.actual, this.normal, this.body);
  final int actual;
  final int normal;
  final _M body;
}

class _Grace extends _M {
  _Grace(this.kind, this.body);
  final String kind;
  final _M body;
}

class _AfterGrace extends _M {
  _AfterGrace(this.main, this.grace);
  final _M main;
  final _M grace;
}

class _Repeat extends _M {
  _Repeat(this.type, this.count, this.body, this.alts);
  final String type;
  final int count;
  final _M body;
  final List<_M> alts;
}

class _Relative extends _M {
  _Relative(this.ref, this.body);
  final _Head? ref;
  final _M body;
}

class _Fixed extends _M {
  _Fixed(this.ref, this.body);

  /// null: `\absolute`.
  final _Head? ref;
  final _M body;
}

class _Transpose extends _M {
  _Transpose(this.from, this.to, this.body);
  final _Head from;
  final _Head to;
  final _M body;
}

class _With {
  final Map<String, Object?> props = {};
  final List<String> removes = [];
}

class _Context extends _M {
  _Context(this.type, this.id, this.isNew, this.withs, this.body);
  final String type;
  final String? id;
  final bool isNew;
  final _With? withs;
  final _M body;
}

/// A syllable of lyrics.
class _Syl {
  _Syl(this.text, this.dur, {this.italic = false});
  final String text;
  final _Dur dur;
  final bool italic;
  bool hyphen = false;

  /// A type the hyphens do not give (`%{notemus:syl=single%}`).
  SyllableType? type;

  /// `_`: no syllable on this note.
  bool skip = false;
}

class _Lyrics extends _M {
  _Lyrics(this.syllables);
  final List<_Syl> syllables;
}

class _LyricsTo extends _M {
  _LyricsTo(this.voice, this.lyrics);
  final String voice;
  final _Lyrics lyrics;
}

class _AddLyrics extends _M {
  _AddLyrics(this.music, this.lyrics);
  final _M music;
  final List<_Lyrics> lyrics;
}

/// A chord name: a [ChordSymbol] (or a [HarmonicLabel] the exporter marked
/// as analysis), or null for a skip.
class _ChordName {
  _ChordName(this.element, this.dur);
  final MusicalElement? element;
  final _Dur dur;
}

class _ChordMode extends _M {
  _ChordMode(this.items);
  final List<_ChordName> items;
}

class _Figure {
  _Figure(this.figures, this.dur);
  final List<FigureElement>? figures;
  final _Dur dur;
}

class _FigureMode extends _M {
  _FigureMode(this.items);
  final List<_Figure> items;
}

class _Magic extends _M {
  _Magic(this.text, this.music);
  final String text;

  /// The comment read as music, when it is music.
  final _M? music;
}

class _BarCheck extends _M {}

/// Markup, reduced to its text and the few looks the model keeps.
class _Markup {
  final StringBuffer text = StringBuffer();
  bool italic = false;
  bool bold = false;
  bool box = false;
  bool dynamic = false;
  String? glyph;

  String get plain => text.toString().trim();
}

class _ScoreDef {
  _ScoreDef(this.music, {required this.layout, required this.midi});
  final _M music;
  final bool layout;
  final bool midi;
}

// ================================================================== parser

class _Parser {
  _Parser(this.src, this.warnings, this.limits);

  final String src;
  final List<String>? warnings;
  final ImportLimits limits;
  int pos = 0;
  int depth = 0;

  Map<String, LyNoteName> names = lyNoteNameTables['nederlands']!;
  final Map<String, Object> vars = {};
  final Map<String, String> header = {};
  final List<_ScoreDef> scores = [];
  final List<_M> topMusic = [];
  _Dur lastDur = _Dur(DurationType.quarter, 0, LyFraction.one);

  /// `%{notemus:...%}` comments read and not yet placed, by position.
  final List<(int, String)> pendingMagic = [];

  /// The pending comments the parser has gone past, taken out of the list.
  /// A comment read ahead of a position the parser came back to stays.
  List<String> takeMagic() {
    final out = [
      for (final (at, text) in pendingMagic)
        if (at < pos) text,
    ];
    pendingMagic.removeWhere((x) => x.$1 < pos);
    return out;
  }

  final Set<int> _magicSeen = {};

  final Set<String> _warned = {};
  void warn(String message) {
    if (_warned.add(message)) warnings?.add(message);
  }

  Never fail(String message) {
    final at = pos.clamp(0, src.length);
    final line = '\n'.allMatches(src.substring(0, at)).length + 1;
    throw FormatException('LilyPond line $line: $message');
  }

  void enter() {
    if (++depth > limits.maxNestingDepth) {
      throw ImportLimitException(
        'maxNestingDepth',
        depth,
        limits.maxNestingDepth,
        'LilyPond nesting depth',
      );
    }
  }

  void leave() => depth--;

  bool get atEnd => pos >= src.length;
  String get peek => pos < src.length ? src[pos] : '';
  String peekAt(int k) => pos + k < src.length ? src[pos + k] : '';
  bool starts(String s) => pos <= src.length && src.startsWith(s, pos);

  static bool _isLetter(String c) {
    if (c.isEmpty) return false;
    final u = c.codeUnitAt(0);
    return (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A) || u >= 0xC0;
  }

  static bool _isDigit(String c) =>
      c.isNotEmpty && c.codeUnitAt(0) >= 0x30 && c.codeUnitAt(0) <= 0x39;

  /// Skips whitespace and comments; `%{notemus:...%}` comments are kept
  /// for the music being read.
  void skipWs() {
    while (pos < src.length) {
      final c = src.codeUnitAt(pos);
      if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xFEFF) {
        pos++;
        continue;
      }
      if (c == 0x25) {
        if (starts(lyMagicPrefix)) {
          final end = src.indexOf(lyMagicSuffix, pos);
          final stop = end < 0 ? src.length : end;
          // Read ahead and back again, a comment is seen twice: once counts.
          if (_magicSeen.add(pos)) {
            pendingMagic.add((
              pos,
              src.substring(pos + lyMagicPrefix.length, stop),
            ));
          }
          pos = end < 0 ? src.length : end + 2;
          continue;
        }
        if (starts('%{')) {
          final end = src.indexOf('%}', pos + 2);
          pos = end < 0 ? src.length : end + 2;
          continue;
        }
        final end = src.indexOf('\n', pos);
        pos = end < 0 ? src.length : end + 1;
        continue;
      }
      break;
    }
  }

  String readWord() {
    final start = pos;
    while (pos < src.length) {
      final c = src[pos];
      if (_isLetter(c)) {
        pos++;
      } else if ((c == '-' || c == '_') &&
          pos > start &&
          _isLetter(peekAt(1))) {
        pos++;
      } else {
        break;
      }
    }
    return src.substring(start, pos);
  }

  int? readInt() {
    final start = pos;
    while (pos < src.length && _isDigit(src[pos])) {
      pos++;
    }
    if (pos == start) return null;
    final text = src.substring(start, pos);
    if (text.length > 9) fail('number $text is too large');
    return int.parse(text);
  }

  String readString() {
    // At the opening quote.
    pos++;
    final out = StringBuffer();
    while (pos < src.length) {
      final c = src[pos];
      if (c == '"') {
        pos++;
        return out.toString();
      }
      if (c == r'\' && pos + 1 < src.length) {
        final n = src[pos + 1];
        out.write(switch (n) {
          'n' => '\n',
          't' => '\t',
          _ => n,
        });
        pos += 2;
        continue;
      }
      out.write(c);
      pos++;
    }
    fail('unterminated string');
  }

  /// Skips a Scheme expression after `#` or `$` and returns its text.
  String readScheme() {
    final start = pos;
    pos++; // # or $
    if (starts('{')) {
      // #{ ... #}: LilyPond inside Scheme.
      final end = src.indexOf('#}', pos);
      pos = end < 0 ? src.length : end + 2;
      return src.substring(start, pos);
    }
    _datum();
    return src.substring(start, pos);
  }

  void _datum() {
    while (starts("'") || starts('`') || starts(',')) {
      pos++;
    }
    if (atEnd) return;
    final c = peek;
    if (c == '(') {
      enter();
      pos++;
      while (pos < src.length) {
        final d = src[pos];
        if (d == ')') {
          pos++;
          leave();
          return;
        }
        if (d == ';') {
          final end = src.indexOf('\n', pos);
          pos = end < 0 ? src.length : end;
          continue;
        }
        if (d == ' ' || d == '\n' || d == '\t' || d == '\r') {
          pos++;
          continue;
        }
        final before = pos;
        _datum();
        // A bracket Scheme does not read stops nothing: step over it.
        if (pos == before) pos++;
      }
      fail('unterminated Scheme expression');
    }
    if (c == '"') {
      readString();
      return;
    }
    if (c == '#') {
      pos++;
      if (starts(r'\')) {
        pos += 2; // #\a character
        return;
      }
      if (starts('(')) {
        _datum(); // vector
        return;
      }
      if (starts('{')) {
        final end = src.indexOf('#}', pos);
        pos = end < 0 ? src.length : end + 2;
        return;
      }
    }
    while (pos < src.length) {
      final d = src[pos];
      if (d == ' ' ||
          d == '\n' ||
          d == '\t' ||
          d == '\r' ||
          d == '(' ||
          d == ')' ||
          d == '}' ||
          d == '{' ||
          d == '"') {
        break;
      }
      pos++;
    }
  }

  /// Skips a `{ ... }` block (strings and comments respected).
  void skipBlock() {
    skipWs();
    if (!starts('{')) return;
    var level = 0;
    while (pos < src.length) {
      final c = src[pos];
      if (c == '"') {
        readString();
        continue;
      }
      if (c == '%') {
        skipWs();
        continue;
      }
      if (c == '#') {
        readScheme();
        continue;
      }
      if (c == '{') level++;
      if (c == '}') {
        level--;
        if (level == 0) {
          pos++;
          return;
        }
      }
      pos++;
    }
    fail('unterminated block');
  }

  // ------------------------------------------------------------ top level

  void parseFile() {
    while (true) {
      skipWs();
      takeMagic();
      if (atEnd) break;
      final start = pos;
      _topItem();
      if (pos == start) {
        warn('Unreadable input at top level was skipped.');
        pos++;
      }
    }
  }

  void _topItem() {
    if (starts(r'\')) {
      final save = pos;
      pos++;
      final name = readWord();
      switch (name) {
        case 'version':
          skipWs();
          if (starts('"')) readString();
          return;
        case 'language':
          skipWs();
          final lang = starts('"') ? readString() : readWord();
          final table = lyNoteNameTables[lang.toLowerCase()];
          if (table == null) {
            fail('note-name language "$lang" is not supported');
          }
          names = table;
          return;
        case 'include':
          skipWs();
          final file = starts('"') ? readString() : readWord();
          warn(
            '\\include "$file" was not followed: the importer never reads '
            'other files.',
          );
          return;
        case 'header':
          _header();
          return;
        case 'paper':
        case 'layout':
        case 'midi':
          skipBlock();
          return;
        case 'score':
          _score();
          return;
        case 'book':
        case 'bookpart':
          skipWs();
          if (!starts('{')) return;
          pos++;
          enter();
          while (true) {
            skipWs();
            if (atEnd) fail('unterminated \\$name');
            if (starts('}')) {
              pos++;
              break;
            }
            final at = pos;
            _topItem();
            if (pos == at) pos++;
          }
          leave();
          return;
        case 'markup':
        case 'markuplist':
          _markup();
          return;
        case 'pointAndClickOff':
        case 'pointAndClickOn':
          return;
      }
      pos = save;
    }
    if (starts('#') || starts(r'$')) {
      final text = readScheme();
      if (!text.contains('set-global-staff-size') &&
          !text.contains('set-default-paper-size') &&
          !text.contains('ly:set-option')) {
        warn('Scheme at top level was skipped, not evaluated.');
      }
      return;
    }
    // A variable definition.
    final save = pos;
    if (_isLetter(peek)) {
      final name = readWord();
      skipWs();
      if (starts('=') && !starts('==')) {
        pos++;
        skipWs();
        vars[name] = _value();
        return;
      }
      pos = save;
    }
    final music = parseMusic();
    if (music != null) topMusic.add(music);
  }

  /// The value of a variable: music, lyrics, markup, a string or number.
  Object _value() {
    skipWs();
    if (starts('"')) return readString();
    if (starts('#') || starts(r'$')) return readScheme();
    if (_isDigit(peek)) return readInt() ?? 0;
    if (starts(r'\markup')) {
      pos += 7;
      return _markup();
    }
    if (starts(r'\with')) {
      pos += 5;
      return _with();
    }
    final music = parseMusic();
    if (music == null) fail('a variable has no value');
    return music;
  }

  void _header() {
    skipWs();
    if (!starts('{')) return;
    pos++;
    while (true) {
      skipWs();
      if (atEnd) fail('unterminated \\header');
      if (starts('}')) {
        pos++;
        return;
      }
      final key = readWord();
      if (key.isEmpty) {
        if (starts('#') || starts(r'$')) {
          readScheme();
          continue;
        }
        pos++;
        continue;
      }
      skipWs();
      if (!starts('=')) continue;
      pos++;
      skipWs();
      String? value;
      if (starts('"')) {
        value = readString();
      } else if (starts(r'\markup')) {
        pos += 7;
        value = _markup().plain;
      } else if (starts('#') || starts(r'$')) {
        final s = readScheme();
        if (s.startsWith('#"')) value = s.substring(2, s.length - 1);
      } else if (starts(r'\')) {
        pos++;
        final ref = vars[readWord()];
        if (ref is String) value = ref;
        if (ref is _Markup) value = ref.plain;
      } else {
        value = readWord();
      }
      if (value != null) header.putIfAbsent(key, () => value!);
    }
  }

  void _score() {
    skipWs();
    if (!starts('{')) fail('\\score without a block');
    pos++;
    enter();
    _M? music;
    var layout = false;
    var midi = false;
    while (true) {
      skipWs();
      takeMagic();
      if (atEnd) fail('unterminated \\score');
      if (starts('}')) {
        pos++;
        break;
      }
      if (starts(r'\layout')) {
        pos += 7;
        skipBlock();
        layout = true;
        continue;
      }
      if (starts(r'\midi')) {
        pos += 5;
        skipBlock();
        midi = true;
        continue;
      }
      if (starts(r'\header')) {
        pos += 7;
        _header();
        continue;
      }
      final at = pos;
      final m = parseMusic();
      if (m != null) {
        if (music == null) {
          music = m;
        } else {
          music = _Seq([music, m]);
        }
      }
      if (pos == at) pos++;
    }
    leave();
    if (music != null) {
      scores.add(_ScoreDef(music, layout: layout, midi: midi));
    }
  }

  // ---------------------------------------------------------------- music

  /// Reads one music expression, or null at a closing bracket or the end.
  _M? parseMusic() {
    skipWs();
    if (atEnd) return null;
    final start = pos;
    final m = _music();
    if (m == null) return null;
    // \addlyrics after the music.
    final lyrics = <_Lyrics>[];
    while (true) {
      final save = pos;
      skipWs();
      if (starts(r'\addlyrics')) {
        pos += 10;
        lyrics.add(_lyricBlock());
        continue;
      }
      pos = save;
      break;
    }
    if (pos == start) return null;
    return lyrics.isEmpty ? m : _AddLyrics(m, lyrics);
  }

  _M? _music() {
    skipWs();
    final c = peek;
    if (c == '{') return _sequential();
    if (starts('<<')) return _simultaneous();
    if (c == '<') return _chord();
    if (c == '|') {
      pos++;
      return _BarCheck();
    }
    if (c == r'\') return _command();
    if (_isLetter(c)) return _event();
    if (c == '#' || c == r'$') {
      final text = readScheme();
      warn('Scheme in music was skipped, not evaluated ($text).');
      return _Seq(const []);
    }
    if (c == '"') {
      readString();
      warn('A string in music was skipped.');
      return _Seq(const []);
    }
    if (c == '}' || c == '>' || atEnd) return null;
    // A stray post-event or digit.
    final before = pos;
    final posts = _postEvents();
    if (posts.isNotEmpty || pos > before) {
      warn('Articulations with no note before them were dropped.');
      return _Seq(const []);
    }
    warn('An unreadable character in music was skipped.');
    pos++;
    return _Seq(const []);
  }

  List<_M> _drainMagic() {
    if (pendingMagic.isEmpty) return const [];
    final out = <_M>[];
    final list = takeMagic();
    for (final text in list) {
      out.add(_magic(text));
    }
    return out;
  }

  /// A `%{notemus:...%}` comment: a directive, or music to read.
  _Magic _magic(String text) {
    const directives = [
      'implicit',
      'counted',
      'irregular',
      'number=',
      'text=',
      'repeat=',
      'voltastart',
      'voltastop',
      '--',
      'syl=',
      'keep',
      'nonumber',
      'nonumbers',
      'pagebreak',
    ];
    if (directives.any(text.startsWith)) return _Magic(text, null);
    // Music LilyPond must not see (a second tempo at one moment...).
    final sub = _Parser(text, warnings, limits)
      ..names = names
      ..lastDur = lastDur;
    sub.vars.addAll(vars);
    final items = <_M>[];
    while (true) {
      sub.skipWs();
      if (sub.atEnd) break;
      final at = sub.pos;
      final m = sub.parseMusic();
      if (m != null) items.add(m);
      if (sub.pos == at) sub.pos++;
    }
    return _Magic(text, _Seq(items));
  }

  _Seq _sequential() {
    pos++; // {
    enter();
    final items = <_M>[];
    while (true) {
      skipWs();
      items.addAll(_drainMagic());
      if (atEnd) fail('unterminated { ... }');
      if (starts('}')) {
        pos++;
        break;
      }
      final at = pos;
      final m = parseMusic();
      items.addAll(_drainMagic());
      if (m != null) items.add(m);
      if (pos == at) {
        warn('An unreadable character in music was skipped.');
        pos++;
      }
    }
    leave();
    return _Seq(items);
  }

  _Sim _simultaneous() {
    pos += 2; // <<
    enter();
    final branches = <List<_M>>[[]];
    var separated = false;
    while (true) {
      skipWs();
      branches.last.addAll(_drainMagic());
      if (atEnd) fail('unterminated << ... >>');
      if (starts('>>')) {
        pos += 2;
        break;
      }
      if (starts(r'\\')) {
        pos += 2;
        separated = true;
        branches.add([]);
        continue;
      }
      final at = pos;
      final m = parseMusic();
      if (m != null) branches.last.add(m);
      if (pos == at) {
        warn('An unreadable character in music was skipped.');
        pos++;
      }
    }
    leave();
    if (separated) {
      return _Sim([for (final b in branches) _Seq(b)], separated: true);
    }
    return _Sim(branches.first);
  }

  // ------------------------------------------------------------- pitches

  /// A note name with octave marks, or null when [word] is not one.
  _Head? _headFromWord(String word) {
    final name = names[word];
    if (name == null) return null;
    var marks = 0;
    while (starts("'") || starts(',')) {
      marks += peek == "'" ? 1 : -1;
      pos++;
    }
    return _Head(name.step, name.alter, marks);
  }

  /// A pitch argument (`\relative c'`, `\key d`).
  _Head? _pitchArg() {
    skipWs();
    if (!_isLetter(peek)) return null;
    final save = pos;
    final word = _noteWord();
    final head = _headFromWord(word);
    if (head == null) {
      pos = save;
      return null;
    }
    return head;
  }

  /// A note-name word, falling back past a hyphen for English names.
  String _noteWord() {
    final start = pos;
    final word = readWord();
    if (names.containsKey(word)) return word;
    for (final sep in ['-', '_']) {
      final i = word.indexOf(sep);
      if (i > 0 && names.containsKey(word.substring(0, i))) {
        pos = start + i;
        return word.substring(0, i);
      }
    }
    return word;
  }

  // ------------------------------------------------------------ durations

  /// A written duration, or null when none is written here.
  _Dur? _duration() {
    DurationType? type;
    if (starts(r'\breve')) {
      pos += 6;
      type = DurationType.breve;
    } else if (starts(r'\longa')) {
      pos += 6;
      type = DurationType.long;
    } else if (starts(r'\maxima')) {
      pos += 7;
      type = DurationType.maxima;
    } else if (_isDigit(peek)) {
      final save = pos;
      final n = readInt()!;
      type = lyTypeForNumber(n);
      if (type == null) {
        pos = save;
        fail('$n is not a note value');
      }
    } else {
      return null;
    }
    var dots = 0;
    while (starts('.')) {
      dots++;
      pos++;
    }
    if (dots > lyMaxDots) fail('too many dots');
    var factor = LyFraction.one;
    var multiplied = false;
    while (true) {
      final save = pos;
      skipWsInline();
      if (!starts('*')) {
        pos = save;
        break;
      }
      pos++;
      skipWsInline();
      final n = readInt();
      if (n == null) fail('a multiplier needs a number');
      var d = 1;
      if (starts('/')) {
        pos++;
        d = readInt() ?? fail('a multiplier needs a denominator');
      }
      if (d == 0) fail('a multiplier divides by zero');
      factor = factor * LyFraction(n, d);
      multiplied = true;
    }
    return _Dur(type, dots, factor, multiplied: multiplied);
  }

  void skipWsInline() {
    while (starts(' ') || starts('\t')) {
      pos++;
    }
  }

  _Dur _useDuration(_Dur? written) {
    if (written != null) lastDur = written;
    return lastDur;
  }

  // --------------------------------------------------------------- events

  _M? _event() {
    final save = pos;
    final word = _noteWord();
    if (word == 'r' || word == 's' || word == 'R' || word == 'q') {
      if (word == 'q' && names.containsKey('q')) {
        // never: no language names q
      }
      final dur = _useDuration(_duration());
      int? tremolo;
      if (word == 'q') tremolo = _tremolo();
      final post = _postEvents();
      final kind = switch (word) {
        'r' => 'rest',
        's' => 'skip',
        'R' => 'mmrest',
        _ => 'q',
      };
      return _Ev(kind, const [], dur, post)..tremolo = tremolo;
    }
    final head = _headFromWord(word);
    if (head == null) {
      // A bare word: maybe a variable written without its backslash.
      pos = save + word.length;
      if (word.isEmpty) {
        pos++;
        return _Seq(const []);
      }
      warn('"$word" is not a note name; skipped.');
      return _Seq(const []);
    }
    _accidentalMarks(head);
    final dur = _useDuration(_duration());
    final tremolo = _tremolo();
    final post = _postEvents();
    if (post.any((p) => p.kind == 'rest')) {
      return _Ev('rest', const [], dur, post)..tremolo = tremolo;
    }
    return _Ev('note', [head], dur, post)..tremolo = tremolo;
  }

  void _accidentalMarks(_Head head) {
    if (starts('!')) {
      head.force = true;
      pos++;
    } else if (starts('?')) {
      head.cautionary = true;
      pos++;
    }
    if (starts('=')) {
      pos++;
      var marks = 0;
      while (starts("'") || starts(',')) {
        marks += peek == "'" ? 1 : -1;
        pos++;
      }
      head.check = marks;
    }
  }

  int? _tremolo() {
    if (!starts(':')) return null;
    pos++;
    return readInt() ?? 0;
  }

  _M _chord() {
    pos++; // <
    if (starts('>')) {
      pos++;
      // <>: an empty chord carrying post-events.
      return _Ev(
        'empty',
        const [],
        _Dur(DurationType.whole, 0, LyFraction.zero),
        _postEvents(),
      );
    }
    enter();
    final heads = <_Head>[];
    while (true) {
      skipWs();
      if (atEnd) fail('unterminated chord');
      if (starts('>')) {
        pos++;
        break;
      }
      if (_isLetter(peek)) {
        final word = _noteWord();
        final head = _headFromWord(word);
        if (head == null) {
          warn('"$word" in a chord is not a note name; skipped.');
          continue;
        }
        _accidentalMarks(head);
        head.post.addAll(_postEvents(inChord: true));
        heads.add(head);
        continue;
      }
      final before = pos;
      final post = _postEvents(inChord: true);
      if (post.isNotEmpty || pos > before) {
        if (heads.isNotEmpty) heads.last.post.addAll(post);
        continue;
      }
      if (starts(r'\')) {
        // A command inside a chord (\tweak, \parenthesize...): skip it.
        pos++;
        readWord();
        continue;
      }
      warn('An unreadable character in a chord was skipped.');
      pos++;
    }
    leave();
    final dur = _useDuration(_duration());
    final tremolo = _tremolo();
    final post = _postEvents();
    return _Ev('chord', heads, dur, post)..tremolo = tremolo;
  }

  // ---------------------------------------------------------- post-events

  static const Set<String> _ignoredPost = {
    'startTrillSpan',
    'stopTrillSpan',
    'startTextSpan',
    'stopTextSpan',
    'sustainOn',
    'sustainOff',
    'sostenutoOn',
    'sostenutoOff',
    'unaCorda',
    'treCorde',
    'laissezVibrer',
    'repeatTie',
    'harmonic',
    'noBeam',
    'startGroup',
    'stopGroup',
    'espressivo',
    'lheel',
    'rheel',
    'ltoe',
    'rtoe',
    'segno',
    'coda',
    'varcoda',
    'shortfermata',
    'longfermata',
    'verylongfermata',
    'henzeshortfermata',
    'henzelongfermata',
    'halfopen',
    'accentus',
    'circulus',
    'ictus',
    'semicirculus',
    'signumcongruentiae',
    'melisma',
    'melismaEnd',
    'bendAfter',
    'downprall',
    'upprall',
    'lineprall',
    'prallup',
    'pralldown',
    'reverseturn',
    'slashturn',
    'portato',
    'staccatissimo',
    'snappizzicato',
    'flageolet',
  };

  List<_Post> _postEvents({bool inChord = false}) {
    final out = <_Post>[];
    while (true) {
      final save = pos;
      skipWs();
      final c = peek;
      if (c == '~') {
        pos++;
        out.add(_Post('tie'));
        continue;
      }
      if (c == '(' || c == ')') {
        pos++;
        out.add(_Post('slur', (id: 1, start: c == '(', phrase: false)));
        continue;
      }
      if (c == '[' || c == ']') {
        pos++;
        out.add(_Post('beam', c == '['));
        continue;
      }
      if (c == '-' || c == '^' || c == '_') {
        final dir = c;
        final next = peekAt(1);
        // `--` and `__` are lyric syntax; in notes `--` is a tenuto.
        if ('.!>^-_+'.contains(next) && next.isNotEmpty) {
          pos += 2;
          final art = lyShorthandArticulation(next);
          if (art != null) out.add(_Post('art', art, dir));
          continue;
        }
        if (_isDigit(next)) {
          pos++;
          readInt(); // fingering
          continue;
        }
        if (next == '"') {
          pos++;
          final text = readString();
          out.add(_Post('text', _Markup()..text.write(text), dir));
          continue;
        }
        if (next == r'\') {
          pos++;
          final p = _postCommand(dir);
          if (p == null) {
            pos = save;
            break;
          }
          if (p.kind != 'none') out.add(p);
          continue;
        }
        if (next == '#') {
          pos++;
          readScheme();
          continue;
        }
        pos = save;
        break;
      }
      if (c == r'\') {
        // A post-event command, or the next music.
        final p = _postCommand('');
        if (p == null) {
          pos = save;
          break;
        }
        if (p.kind != 'none') out.add(p);
        continue;
      }
      if (c == ':' && inChord) {
        pos = save;
        break;
      }
      pos = save;
      break;
    }
    return out;
  }

  /// A post-event command at a backslash, or null when the command is
  /// music of its own (the position is then left unchanged).
  _Post? _postCommand(String dir) {
    final save = pos;
    pos++; // backslash
    if (starts('(') || starts(')')) {
      final start = peek == '(';
      pos++;
      return _Post('slur', (id: 101, start: start, phrase: true));
    }
    if (starts('<') || starts('>')) {
      final up = peek == '<';
      pos++;
      return _Post('hairpin', up ? 'cresc' : 'dim', dir);
    }
    if (starts('!')) {
      pos++;
      return _Post('end');
    }
    if (starts('=')) {
      // \=id( : a slur with an id.
      pos++;
      String id;
      if (_isDigit(peek)) {
        id = '${readInt()}';
      } else if (starts('"')) {
        id = readString();
      } else {
        id = readWord();
      }
      skipWs();
      var phrase = false;
      if (starts(r'\')) {
        phrase = true;
        pos++;
      }
      if (!starts('(') && !starts(')')) fail(r'\= with no slur after it');
      final start = peek == '(';
      pos++;
      final number = int.tryParse(id) ?? (id.hashCode.abs() % 50 + 2);
      return _Post('slur', (
        id: phrase ? 100 + number : number,
        start: start,
        phrase: phrase,
      ));
    }
    if (_isDigit(peek)) {
      final n = readInt()!;
      return _Post('string', n);
    }
    final name = readWord();
    if (name.isEmpty) {
      pos = save;
      return null;
    }
    final art = lyArticulationNames[name];
    if (art != null) return _Post('art', art, dir);
    if (name == 'arpeggio') return _Post('arpeggio');
    if (name == 'glissando') return _Post('glissando');
    final orn = lyOrnamentNames[name];
    if (orn != null) return _Post('orn', orn, dir);
    final dyn = lyDynamicTypes[name];
    if (dyn != null) return _Post('dyn', dyn, dir);
    if (lyCustomDynamicCommands.contains(name)) {
      return _Post('dyn', name, dir);
    }
    switch (name) {
      case 'cresc':
      case 'crescTextCresc':
        return _Post('span', 'cresc', dir);
      case 'dim':
      case 'decresc':
      case 'dimTextDim':
      case 'dimTextDecresc':
        return _Post('span', 'dim', dir);
      case 'crescHairpin':
      case 'dimHairpin':
        return _Post('none');
      case 'markup':
        final m = _markup();
        if (m.dynamic) return _Post('dyn', m.plain, dir);
        return _Post('text', m, dir);
      case 'rest':
        return _Post('rest');
      case 'tweak':
        _tweakArgs();
        return _Post('none');
      case 'breathe':
      case 'fermataMarkup':
        pos = save;
        return null;
    }
    if (_ignoredPost.contains(name)) return _Post('none');
    final ref = vars[name];
    if (ref is _Markup && dir.isNotEmpty) return _Post('text', ref, dir);
    pos = save;
    return null;
  }

  /// `\tweak path value`: read and ignored.
  void _tweakArgs() {
    skipWs();
    readWord();
    while (starts('.')) {
      pos++;
      readWord();
    }
    skipWs();
    _propertyValue();
  }

  Object? _propertyValue() {
    skipWs();
    if (starts('#') || starts(r'$')) return readScheme();
    if (starts('"')) return readString();
    if (starts(r'\markup')) {
      pos += 7;
      return _markup();
    }
    if (_isDigit(peek) || starts('-')) {
      final neg = starts('-');
      if (neg) pos++;
      final n = readInt();
      if (starts('.')) {
        pos++;
        readInt();
      }
      return n == null ? null : (neg ? -n : n);
    }
    if (starts(r'\')) {
      pos++;
      final name = readWord();
      if (name == 'stringTuning') {
        skipWs();
        final chord = _chord();
        return chord;
      }
      final v = vars[name];
      if (v != null) return v;
      return '\\$name';
    }
    if (starts('<')) return _chord();
    if (_isLetter(peek)) return readWord();
    return null;
  }

  // -------------------------------------------------------------- markup

  static const Set<String> _markupNoArg = {
    'null',
    'hspace',
    'vspace',
    'musicglyph',
    'fromproperty',
    'char',
    'draw-line',
    'draw-hline',
    'arrow-head',
    'doubleflat',
    'flat',
    'natural',
    'sharp',
    'doublesharp',
    'semiflat',
    'semisharp',
    'sesquiflat',
    'sesquisharp',
    'eyeglasses',
    'note-by-number',
    'strut',
    'epsfile',
    'filled-box',
    'triangle',
    'beam',
    'segno',
    'coda',
    'varcoda',
    'fermata',
    'tied-lyric',
  };

  static const Set<String> _markupTwoArgs = {'combine', 'overlay'};

  /// Reads one markup after `\markup`.
  _Markup _markup() {
    final m = _Markup();
    _markupItem(m);
    return m;
  }

  void _markupItem(_Markup m) {
    skipWs();
    if (atEnd) return;
    if (starts('{')) {
      pos++;
      enter();
      while (true) {
        skipWs();
        if (atEnd) fail('unterminated markup');
        if (starts('}')) {
          pos++;
          break;
        }
        final at = pos;
        _markupItem(m);
        if (pos == at) pos++;
      }
      leave();
      return;
    }
    if (starts('"')) {
      _word(m, readString());
      return;
    }
    if (starts('#') || starts(r'$')) {
      final s = readScheme();
      if (s.startsWith('#"') && s.endsWith('"')) {
        _word(m, s.substring(2, s.length - 1));
      }
      return;
    }
    if (starts(r'\')) {
      pos++;
      final name = _markupCommandName();
      if (name == 'score' || name == 'score-lines') {
        skipBlock();
        return;
      }
      final ref = vars[name];
      if (ref is _Markup) {
        _word(m, ref.plain);
        return;
      }
      if (ref is String) {
        _word(m, ref);
        return;
      }
      if (name.endsWith('column') && !name.startsWith('override')) {
        // Lines of a column: kept as lines.
        skipWs();
        if (starts('{')) {
          pos++;
          enter();
          final lines = <String>[];
          while (true) {
            skipWs();
            if (atEnd) fail('unterminated markup');
            if (starts('}')) {
              pos++;
              break;
            }
            final at = pos;
            final line = _Markup();
            _markupItem(line);
            m.italic = m.italic || line.italic;
            m.bold = m.bold || line.bold;
            if (line.text.isNotEmpty) lines.add(line.text.toString());
            if (pos == at) pos++;
          }
          leave();
          _word(m, lines.join('\n'));
          return;
        }
      }
      switch (name) {
        case 'italic':
          m.italic = true;
        case 'bold':
          m.bold = true;
        case 'box':
          m.box = true;
        case 'dynamic':
          m.dynamic = true;
      }
      // Scheme arguments, then markups.
      final args = <String>[];
      while (true) {
        skipWs();
        if (starts('#') || starts(r'$')) {
          args.add(readScheme());
          continue;
        }
        break;
      }
      if (name == 'musicglyph' && args.isNotEmpty) {
        m.glyph = args.first.replaceAll(RegExp(r'^#"|"$'), '');
        return;
      }
      if (name == 'musicglyph' && starts('"')) {
        m.glyph = readString();
        return;
      }
      if (name == 'note' || name == 'rest') {
        skipWs();
        if (starts('{')) skipBlock();
        if (starts('"')) readString();
        skipWs();
        if (starts('#')) readScheme();
        return;
      }
      if (_markupNoArg.contains(name)) return;
      if (name == 'with-url' || name == 'with-link') {
        skipWs();
        if (starts('"')) readString();
      }
      final count = _markupTwoArgs.contains(name) ? 2 : 1;
      for (var k = 0; k < count; k++) {
        _markupItem(m);
      }
      return;
    }
    // A bare word.
    final start = pos;
    while (pos < src.length && !' \t\n\r{}"\\#'.contains(src[pos])) {
      pos++;
    }
    if (pos > start) _word(m, src.substring(start, pos));
  }

  String _markupCommandName() {
    final start = pos;
    while (pos < src.length &&
        (_isLetter(src[pos]) || (src[pos] == '-' && _isLetter(peekAt(1))))) {
      pos++;
    }
    return src.substring(start, pos);
  }

  void _word(_Markup m, String text) {
    if (m.text.isNotEmpty && text.isNotEmpty) m.text.write(' ');
    m.text.write(text);
  }

  // ------------------------------------------------------------ commands

  _With _with() {
    final w = _With();
    skipWs();
    if (!starts('{')) return w;
    pos++;
    enter();
    while (true) {
      skipWs();
      if (atEnd) fail(r'unterminated \with');
      if (starts('}')) {
        pos++;
        break;
      }
      if (starts(r'\')) {
        pos++;
        final cmd = readWord();
        skipWs();
        switch (cmd) {
          case 'remove':
          case 'consists':
            final what = starts('"') ? readString() : readWord();
            if (cmd == 'remove') w.removes.add(what);
          case 'override':
          case 'revert':
          case 'set':
            final path = _propertyPath();
            skipWs();
            if (cmd != 'revert' && starts('=')) {
              pos++;
              final v = _propertyValue();
              w.props[path] = v;
            }
          default:
            final v = vars[cmd];
            if (v is _With) {
              w.props.addAll(v.props);
              w.removes.addAll(v.removes);
            } else {
              // \transposition and friends inside \with: read a pitch.
              _pitchArg();
            }
        }
        continue;
      }
      final save = pos;
      final path = _propertyPath();
      if (path.isEmpty) {
        pos = save + 1;
        continue;
      }
      skipWs();
      if (starts('=')) {
        pos++;
        w.props[path] = _propertyValue();
      }
    }
    leave();
    return w;
  }

  String _propertyPath() {
    final parts = <String>[readWord()];
    while (starts('.')) {
      pos++;
      parts.add(_markupCommandName());
    }
    return parts.join('.');
  }

  _Lyrics _lyricBlock() {
    skipWs();
    if (starts(r'\lyricmode')) {
      pos += 10;
      skipWs();
    }
    if (starts(r'\')) {
      final save = pos;
      pos++;
      final name = readWord();
      final v = vars[name];
      if (v is _Lyrics) return v;
      pos = save;
    }
    final syllables = <_Syl>[];
    _lyricItems(syllables);
    return _Lyrics(syllables);
  }

  void _lyricItems(List<_Syl> out) {
    skipWs();
    if (!starts('{')) {
      if (starts(r'\')) {
        pos++;
        final v = vars[readWord()];
        if (v is _Lyrics) out.addAll(v.syllables);
      }
      return;
    }
    pos++;
    enter();
    while (true) {
      skipWs();
      for (final m in takeMagic()) {
        if (m == '--' && out.isNotEmpty) out.last.hyphen = true;
        if (m.startsWith('syl=') && out.isNotEmpty) {
          out.last.type = SyllableType.values.asNameMap()[m.substring(4)];
        }
      }
      if (atEnd) fail('unterminated lyrics');
      if (starts('}')) {
        pos++;
        break;
      }
      if (starts('{')) {
        _lyricItems(out);
        continue;
      }
      if (starts('--') && _lyricSep(2)) {
        pos += 2;
        if (out.isNotEmpty) out.last.hyphen = true;
        continue;
      }
      if (starts('__') && _lyricSep(2)) {
        pos += 2;
        continue;
      }
      if (starts('_') && _lyricSep(1)) {
        pos++;
        final d = _useDuration(_duration());
        out.add(_Syl('', d)..skip = true);
        continue;
      }
      if (starts('"')) {
        final text = readString();
        final d = _useDuration(_duration());
        out.add(_Syl(text, d));
        continue;
      }
      if (starts(r'\')) {
        pos++;
        final name = readWord();
        switch (name) {
          case 'markup':
            final m = _markup();
            final d = _useDuration(_duration());
            out.add(_Syl(m.plain, d, italic: m.italic));
          case 'skip':
            skipWs();
            final d = _useDuration(_duration());
            out.add(_Syl('', d)..skip = true);
          case 'set':
          case 'override':
          case 'unset':
          case 'revert':
          case 'once':
            if (name != 'once') {
              _propertyPath();
              skipWs();
              if (starts('=')) {
                pos++;
                _propertyValue();
              }
            }
          case 'repeat':
            skipWs();
            readWord();
            skipWs();
            final n = (readInt() ?? 1).clamp(1, 64);
            final inner = <_Syl>[];
            _lyricItems(inner);
            for (var k = 0; k < n; k++) {
              out.addAll(inner);
            }
          default:
            final v = vars[name];
            if (v is _Lyrics) {
              out.addAll(v.syllables);
            } else if (v is _Markup) {
              out.add(_Syl(v.plain, lastDur));
            }
        }
        continue;
      }
      if (starts('#') || starts(r'$')) {
        readScheme();
        continue;
      }
      // A word, with an optional duration.
      final start = pos;
      while (pos < src.length && !' \t\n\r{}"'.contains(src[pos])) {
        pos++;
      }
      var word = src.substring(start, pos);
      final dm = RegExp(r'^(.*?[^0-9.])?(\d+\.*)$').firstMatch(word);
      _Dur? dur;
      if (dm != null && dm.group(2) != null) {
        word = dm.group(1) ?? '';
        final p = _Parser(dm.group(2)!, warnings, limits);
        dur = p._duration();
      }
      final d = _useDuration(dur);
      if (word.isEmpty) continue;
      word = word.replaceAll('_', ' ').replaceAll('~', ' ');
      out.add(_Syl(word, d));
    }
    leave();
  }

  bool _lyricSep(int length) {
    final next = peekAt(length);
    return next.isEmpty || ' \t\n\r}'.contains(next) || _isDigit(next);
  }

  _ChordMode _chordBlock() {
    final items = <_ChordName>[];
    String? override;
    // `%{notemus:harm%}`: the next chord is an analysis label.
    var analysis = false;
    void block() {
      skipWs();
      if (starts(r'\')) {
        pos++;
        final v = vars[readWord()];
        if (v is _ChordMode) items.addAll(v.items);
        return;
      }
      if (!starts('{')) return;
      pos++;
      enter();
      while (true) {
        skipWs();
        if (takeMagic().contains('harm')) analysis = true;
        if (atEnd) fail('unterminated chord names');
        if (starts('}')) {
          pos++;
          break;
        }
        if (starts('{')) {
          block();
          continue;
        }
        if (starts('|')) {
          pos++;
          continue;
        }
        if (starts(r'\')) {
          pos++;
          final name = readWord();
          if (name == 'once') continue;
          if (name == 'override' || name == 'set') {
            skipWs();
            final path = _propertyPath();
            skipWs();
            if (starts('=')) {
              pos++;
              final v = _propertyValue();
              if (path == 'ChordName.text') {
                override = v is _Markup ? v.plain : (v is String ? v : null);
              }
            }
            continue;
          }
          if (name == 'skip') {
            skipWs();
            items.add(_ChordName(null, _useDuration(_duration())));
            analysis = false;
            continue;
          }
          final v = vars[name];
          if (v is _ChordMode) items.addAll(v.items);
          continue;
        }
        if (starts('<')) {
          final ev = _chord() as _Ev;
          final text = override ?? '?';
          items.add(
            _ChordName(
              analysis ? HarmonicLabel(symbol: text) : ChordSymbol.parse(text),
              ev.dur,
            ),
          );
          override = null;
          analysis = false;
          continue;
        }
        if (_isLetter(peek)) {
          final word = _noteWord();
          if (word == 'r' || word == 's' || word == 'R') {
            // A rest in chord names prints "N.C."; a skip prints nothing.
            items.add(
              _ChordName(
                word == 'r' ? ChordSymbol.noChord() : null,
                _useDuration(_duration()),
              ),
            );
            override = null;
            analysis = false;
            continue;
          }
          final root = names[word];
          if (root == null) {
            warn('"$word" in chord names is not a note name; skipped.');
            continue;
          }
          while (starts("'") || starts(',')) {
            pos++;
          }
          final d = _useDuration(_duration());
          var modifiers = '';
          if (starts(':')) {
            pos++;
            final start = pos;
            while (pos < src.length &&
                RegExp(r'[0-9a-z.+\-^]').hasMatch(src[pos])) {
              pos++;
            }
            modifiers = src.substring(start, pos);
          }
          LyNoteName? bassNote;
          if (starts('/')) {
            pos++;
            if (starts('+')) pos++;
            bassNote = names[_noteWord()];
            while (starts("'") || starts(',')) {
              pos++;
            }
          }
          final MusicalElement element;
          if (analysis) {
            final bass = bassNote == null
                ? null
                : lyPitchName(lySteps[bassNote.step], bassNote.alter);
            final rootName = lyPitchName(lySteps[root.step], root.alter) ?? 'c';
            element = HarmonicLabel(
              symbol: override ?? lySymbolFromChord(rootName, modifiers, bass),
            );
          } else if (override != null) {
            // Printed text in place of the chord: the text is the symbol.
            element = ChordSymbol.parse(override!);
          } else {
            ChordStep step(LyNoteName n) =>
                ChordStep(lySteps[n.step], n.alter.round());
            element = lyChordSymbolFromChordMode(
              step(root),
              modifiers,
              bassNote == null ? null : step(bassNote),
            );
          }
          override = null;
          analysis = false;
          items.add(_ChordName(element, d));
          continue;
        }
        warn('An unreadable character in chord names was skipped.');
        pos++;
      }
      leave();
    }

    block();
    return _ChordMode(items);
  }

  _FigureMode _figureBlock() {
    final items = <_Figure>[];
    void block() {
      skipWs();
      if (starts(r'\')) {
        pos++;
        final v = vars[readWord()];
        if (v is _FigureMode) items.addAll(v.items);
        return;
      }
      if (!starts('{')) return;
      pos++;
      enter();
      while (true) {
        skipWs();
        takeMagic();
        if (atEnd) fail('unterminated figures');
        if (starts('}')) {
          pos++;
          break;
        }
        if (starts('{')) {
          block();
          continue;
        }
        if (starts('|')) {
          pos++;
          continue;
        }
        if (starts('<')) {
          pos++;
          final figures = <FigureElement>[];
          while (true) {
            skipWs();
            if (atEnd) fail('unterminated figure');
            if (starts('>')) {
              pos++;
              break;
            }
            if (starts('[') || starts(']')) {
              pos++;
              continue;
            }
            String? numeral;
            if (starts('_')) {
              pos++;
            } else if (_isDigit(peek)) {
              numeral = '${readInt()}';
            } else if (starts(r'\')) {
              pos++;
              readWord();
              continue;
            } else if (!'+-!'.contains(peek)) {
              pos++;
              continue;
            }
            var accidental = FigureAccidental.none;
            if (starts('++')) {
              accidental = FigureAccidental.doubleSharp;
              pos += 2;
            } else if (starts('--')) {
              accidental = FigureAccidental.doubleFlat;
              pos += 2;
            } else if (starts('+')) {
              accidental = FigureAccidental.sharp;
              pos++;
            } else if (starts('-')) {
              accidental = FigureAccidental.flat;
              pos++;
            } else if (starts('!')) {
              accidental = FigureAccidental.natural;
              pos++;
            }
            var suffix = FigureSuffix.none;
            if (starts('/')) {
              suffix = FigureSuffix.slash;
              pos++;
            } else if (starts(r'\\')) {
              suffix = FigureSuffix.tick;
              pos += 2;
            }
            figures.add(
              FigureElement(
                numeral: numeral,
                accidental: accidental,
                suffix: suffix,
              ),
            );
          }
          items.add(_Figure(figures, _useDuration(_duration())));
          continue;
        }
        if (_isLetter(peek)) {
          final word = readWord();
          if (word == 'r' || word == 's' || word == 'R') {
            items.add(_Figure(null, _useDuration(_duration())));
          }
          continue;
        }
        if (starts(r'\')) {
          pos++;
          final name = readWord();
          if (name == 'skip') {
            skipWs();
            items.add(_Figure(null, _useDuration(_duration())));
          }
          continue;
        }
        pos++;
      }
      leave();
    }

    block();
    return _FigureMode(items);
  }

  /// Reads `n/d`.
  (int, int)? _fraction() {
    skipWs();
    final n = readInt();
    if (n == null) return null;
    skipWsInline();
    if (!starts('/')) return (n, 1);
    pos++;
    skipWsInline();
    final d = readInt();
    if (d == null) return null;
    return (n, d);
  }

  _M _command() {
    // At the backslash.
    if (starts(r'\\')) {
      pos += 2;
      warn(r'A \\ outside << >> was ignored.');
      return _Seq(const []);
    }
    final save = pos;
    pos++;
    if (_isDigit(peek) ||
        starts('(') ||
        starts(')') ||
        starts('<') ||
        starts('>') ||
        starts('!') ||
        starts('=')) {
      pos = save;
      final posts = _postEvents();
      if (posts.isEmpty) pos = save + 1;
      warn('Articulations with no note before them were dropped.');
      return _Seq(const []);
    }
    final name = _markupCommandName();
    switch (name) {
      case 'relative':
        final ref = _pitchArg();
        return _Relative(ref, _musicArg());
      case 'fixed':
        final ref = _pitchArg();
        if (ref == null) fail(r'\fixed needs a pitch');
        return _Fixed(ref, _musicArg());
      case 'absolute':
        return _Fixed(null, _musicArg());
      case 'transpose':
        final from = _pitchArg();
        final to = _pitchArg();
        if (from == null || to == null) fail(r'\transpose needs two pitches');
        return _Transpose(from, to, _musicArg());
      case 'tuplet':
        final f = _fraction() ?? fail(r'\tuplet needs a fraction');
        // An optional span duration.
        skipWs();
        _duration();
        return _Tuplet(f.$1, f.$2, _musicArg());
      case 'times':
        final f = _fraction() ?? fail(r'\times needs a fraction');
        return _Tuplet(f.$2, f.$1, _musicArg());
      case 'scaleDurations':
        final f = _fraction() ?? fail(r'\scaleDurations needs a fraction');
        return _Tuplet(f.$2, f.$1, _musicArg());
      case 'grace':
      case 'acciaccatura':
      case 'appoggiatura':
      case 'slashedGrace':
        return _Grace(name, _musicArg());
      case 'afterGrace':
        skipWs();
        if (_isDigit(peek)) _fraction();
        if (starts('#')) readScheme();
        final main = _musicArg();
        final grace = _musicArg();
        return _AfterGrace(main, grace);
      case 'repeat':
        skipWs();
        final type = starts('"') ? readString() : readWord();
        skipWs();
        final count = readInt() ?? 2;
        final body = _musicArg();
        final alts = <_M>[];
        final s2 = pos;
        skipWs();
        if (starts(r'\alternative')) {
          pos += 12;
          skipWs();
          if (starts('{')) {
            pos++;
            enter();
            while (true) {
              skipWs();
              takeMagic();
              if (atEnd) fail(r'unterminated \alternative');
              if (starts('}')) {
                pos++;
                break;
              }
              final at = pos;
              final m = parseMusic();
              if (m != null) alts.add(m);
              if (pos == at) pos++;
            }
            leave();
          }
        } else {
          pos = s2;
        }
        return _Repeat(type, count, body, alts);
      case 'alternative':
        warn(r'An \alternative with no \repeat was read as plain music.');
        return _musicArg();
      case 'volta':
        skipWs();
        while (_isDigit(peek) || starts(',')) {
          pos++;
        }
        return _musicArg();
      case 'new':
      case 'context':
        return _contextCommand(name == 'new');
      case 'lyricmode':
      case 'lyrics':
        return _lyricBlock();
      case 'lyricsto':
        skipWs();
        final id = starts('"') ? readString() : readWord();
        return _LyricsTo(id, _lyricBlock());
      case 'addlyrics':
        final l = _lyricBlock();
        warn(r'An \addlyrics with no music before it was dropped.');
        return l;
      case 'chordmode':
        return _chordBlock();
      case 'chords':
        return _Context('ChordNames', null, true, null, _chordBlock());
      case 'figuremode':
        return _figureBlock();
      case 'figures':
        return _Context('FiguredBass', null, true, null, _figureBlock());
      case 'drummode':
      case 'drums':
        skipBlock();
        warn(
          'Drum notation (\\$name) is not in the supported subset; '
          'skipped.',
        );
        return _Seq(const []);
      case 'markup':
      case 'markuplist':
        _markup();
        warn('A markup in music was skipped.');
        return _Seq(const []);
      case 'with':
        _with();
        return _Seq(const []);
      case 'partCombine':
      case 'partcombine':
        final a = _musicArg();
        final b = _musicArg();
        return _Sim([a, b], separated: true);
      case 'tag':
      case 'keepWithTag':
      case 'removeWithTag':
        skipWs();
        if (starts('#') || starts(r'$')) {
          readScheme();
        } else {
          readWord();
        }
        return _musicArg();
      case 'unfoldRepeats':
      case 'void':
      case 'displayMusic':
      case 'compressMMRests':
      case 'compressEmptyMeasures':
        return _musicArg();
      case 'once':
      case 'temporary':
      case 'undo':
        return _Seq(const []);
      case 'clef':
        skipWs();
        final c = starts('"') ? readString() : _clefWord();
        return _Cmd('clef', [c]);
      case 'key':
        final p = _pitchArg();
        skipWs();
        var mode = 'major';
        if (starts(r'\')) {
          pos++;
          mode = readWord();
        }
        if (p == null) {
          return _Cmd('keyCancel');
        }
        return _Cmd('key', [p, mode]);
      case 'time':
        skipWs();
        // An optional beat structure: \time 2,2,3 7/8.
        final s3 = pos;
        final first = readInt();
        if (first != null && starts(',')) {
          while (starts(',')) {
            pos++;
            readInt();
          }
        } else {
          pos = s3;
        }
        final f = _fraction() ?? fail(r'\time needs a fraction');
        return _Cmd('time', [f.$1, f.$2]);
      case 'compoundMeter':
        skipWs();
        final s = starts('#') ? readScheme() : '';
        return _Cmd('compoundMeter', [s]);
      case 'partial':
        skipWs();
        final d = _duration() ?? fail(r'\partial needs a duration');
        return _Cmd('partial', [d]);
      case 'bar':
        skipWs();
        final b = starts('"') ? readString() : '|';
        return _Cmd('bar', [b]);
      case 'tempo':
        return _tempo();
      case 'mark':
      case 'textMark':
      case 'textEndMark':
      case 'sectionLabel':
      case 'segnoMark':
      case 'codaMark':
      case 'jump':
        skipWs();
        Object? arg;
        if (starts(r'\default')) {
          pos += 8;
          arg = null;
        } else if (starts(r'\markup')) {
          pos += 7;
          arg = _markup();
        } else if (starts('"')) {
          arg = readString();
        } else if (starts('#') || starts(r'$')) {
          arg = readScheme();
        } else if (_isDigit(peek)) {
          arg = readInt();
        } else if (starts(r'\')) {
          pos++;
          arg = vars[readWord()];
        }
        return _Cmd(name, [arg]);
      case 'ottava':
        skipWs();
        int? n;
        if (starts('#')) {
          final s = readScheme();
          n = int.tryParse(s.substring(1));
        } else {
          final neg = starts('-');
          if (neg) pos++;
          final v = readInt();
          n = v == null ? null : (neg ? -v : v);
        }
        return _Cmd('ottava', [n ?? 0]);
      case 'set':
      case 'unset':
      case 'override':
      case 'revert':
        skipWs();
        final path = _propertyPath();
        skipWs();
        Object? value;
        if ((name == 'set' || name == 'override') && starts('=')) {
          pos++;
          value = _propertyValue();
        }
        return _Cmd(name, [path, value]);
      case 'tweak':
        _tweakArgs();
        return _Seq(const []);
      case 'change':
        skipWs();
        final type = readWord();
        skipWs();
        if (starts('=')) pos++;
        skipWs();
        final id = starts('"') ? readString() : readWord();
        return _Cmd('change', [type, id]);
      case 'transposition':
        final p = _pitchArg();
        return _Cmd('transposition', [p]);
      case 'breathe':
      case 'caesura':
      case 'break':
      case 'pageBreak':
      case 'fine':
      case 'section':
      case 'cadenzaOn':
      case 'cadenzaOff':
      case 'numericTimeSignature':
      case 'defaultTimeSignature':
      case 'autoBeamOff':
      case 'autoBeamOn':
        return _Cmd(name);
      case 'stringTuning':
        _musicArg();
        return _Seq(const []);
      case 'skip':
        skipWs();
        final d = _useDuration(_duration());
        return _Ev('skip', const [], d, _postEvents());
      case 'fermata':
      case 'p':
      case 'pp':
      case 'f':
      case 'ff':
        pos = save;
        _postEvents();
        warn('Articulations with no note before them were dropped.');
        return _Seq(const []);
      case 'score':
        pos = save;
        warn(r'A \score inside music was skipped.');
        pos += 6;
        skipBlock();
        return _Seq(const []);
      case 'header':
        _header();
        return _Seq(const []);
      case 'layout':
      case 'midi':
      case 'paper':
        skipBlock();
        return _Seq(const []);
      case 'include':
        skipWs();
        if (starts('"')) readString();
        warn(r'\include was not followed: the importer never reads files.');
        return _Seq(const []);
      case 'language':
        skipWs();
        final lang = starts('"') ? readString() : readWord();
        final table = lyNoteNameTables[lang.toLowerCase()];
        if (table == null) {
          fail('note-name language "$lang" is not supported');
        }
        names = table;
        return _Seq(const []);
    }
    final v = vars[name];
    if (v is _M) return v;
    if (v != null) {
      warn('\\$name is not music; ignored here.');
      return _Seq(const []);
    }
    if (_ignoredCommands.contains(name) || name.isEmpty) {
      return _Seq(const []);
    }
    warn('\\$name is not in the supported subset; ignored.');
    return _Seq(const []);
  }

  static const Set<String> _ignoredCommands = {
    'voiceOne',
    'voiceTwo',
    'voiceThree',
    'voiceFour',
    'oneVoice',
    'stemUp',
    'stemDown',
    'stemNeutral',
    'slurUp',
    'slurDown',
    'slurNeutral',
    'slurDashed',
    'slurDotted',
    'slurSolid',
    'tieUp',
    'tieDown',
    'tieNeutral',
    'dynamicUp',
    'dynamicDown',
    'dynamicNeutral',
    'phrasingSlurUp',
    'phrasingSlurDown',
    'phrasingSlurNeutral',
    'tupletUp',
    'tupletDown',
    'tupletNeutral',
    'shiftOn',
    'shiftOff',
    'shiftOnn',
    'shiftOnnn',
    'hideNotes',
    'unHideNotes',
    'mergeDifferentlyDottedOn',
    'mergeDifferentlyDottedOff',
    'mergeDifferentlyHeadedOn',
    'mergeDifferentlyHeadedOff',
    'showStaffSwitch',
    'hideStaffSwitch',
    'easyHeadsOn',
    'easyHeadsOff',
    'improvisationOn',
    'improvisationOff',
    'xNotesOn',
    'xNotesOff',
    'harmonicsOn',
    'harmonicsOff',
    'textLengthOn',
    'textLengthOff',
    'markLengthOn',
    'markLengthOff',
    'bassFigureExtendersOn',
    'bassFigureExtendersOff',
    'accidentalStyle',
    'tabFullNotation',
    'cueDuring',
    'balloonLengthOn',
    'balloonLengthOff',
    'teeny',
    'tiny',
    'small',
    'normalsize',
    'large',
    'huge',
    'germanChords',
    'semiGermanChords',
    'italianChords',
    'frenchChords',
    'powerChords',
    'compressFullBarRests',
    'expandFullBarRests',
    'crescHairpin',
    'dimHairpin',
    'crescTextCresc',
    'dimTextDim',
    'dimTextDecresc',
    'dimTextDecr',
    'ignoreMelismata',
    'melisma',
    'melismaEnd',
    'startStaff',
    'stopStaff',
    'newSpacingSection',
    'noBreak',
    'noPageBreak',
    'allowPageTurn',
    'pageTurn',
    'noPageTurn',
    'sustainOn',
    'sustainOff',
    'arpeggioNormal',
    'arpeggioArrowUp',
    'arpeggioArrowDown',
    'arpeggioBracket',
    'arpeggioParenthesis',
    'override',
    'default',
    'deadNotesOn',
    'deadNotesOff',
    'predefinedFretboardsOff',
    'predefinedFretboardsOn',
    'autoLineBreaksOff',
    'autoLineBreaksOn',
    'autoPageBreaksOff',
    'autoPageBreaksOn',
    'set',
  };

  String _clefWord() {
    final start = pos;
    while (pos < src.length && !' \t\n\r}{|'.contains(src[pos])) {
      pos++;
    }
    return src.substring(start, pos);
  }

  _M _tempo() {
    skipWs();
    String? text;
    if (starts('"')) {
      text = readString();
    } else if (starts(r'\markup')) {
      pos += 7;
      text = _markup().plain;
    }
    skipWs();
    _Dur? unit;
    int? bpm;
    final save = pos;
    final d = _duration();
    if (d != null) {
      skipWs();
      if (starts('=')) {
        pos++;
        skipWs();
        bpm = readInt();
        skipWs();
        if (starts('-') || starts('~')) {
          pos++;
          skipWs();
          readInt();
        }
        unit = d;
      } else {
        pos = save;
      }
    }
    return _Cmd('tempo', [text, unit, bpm]);
  }

  _M _musicArg() {
    final m = parseMusic();
    if (m == null) fail('music expected');
    return m;
  }

  _M _contextCommand(bool isNew) {
    skipWs();
    final type = readWord();
    if (type.isEmpty) fail('a context type is expected');
    String? id;
    _With? withs;
    for (var k = 0; k < 3; k++) {
      skipWs();
      if (starts('=') && !starts('==')) {
        pos++;
        skipWs();
        id = starts('"') ? readString() : readWord();
        continue;
      }
      if (starts(r'\with')) {
        pos += 5;
        final w = _with();
        withs = withs == null ? w : (withs..props.addAll(w.props));
        continue;
      }
      break;
    }
    skipWs();
    final _M body;
    if (type == 'Lyrics') {
      if (starts(r'\lyricsto') || starts(r'\lyricmode') || starts('{')) {
        if (starts('{')) {
          body = _lyricBlock();
        } else {
          body = _musicArg();
        }
      } else {
        body = _musicArg();
      }
    } else if (type == 'ChordNames' && (starts('{'))) {
      body = _chordBlock();
    } else if (type == 'FiguredBass' && starts('{')) {
      body = _figureBlock();
    } else {
      body = _musicArg();
    }
    return _Context(type, id, isNew, withs, body);
  }
}

// ================================================================ walking

/// A staff being read.
class _StaffCtx {
  _StaffCtx(this.order, this.group);

  final int order;
  final _GroupCtx? group;
  String? id;
  String? name;
  String? shortName;
  bool tab = false;
  int lineCount = 5;
  List<Pitch>? tuning;
  Transposition? transposition;
  final Map<String, _VoiceCtx> voices = {};
  final List<_VoiceCtx> voiceList = [];
  final Set<int> numbers = {};

  /// `%{notemus:nonumbers%}`: no bar of this staff has a number.
  bool unnumbered = false;

  /// Annotation lanes that belong here (chord names, figures, dynamics).
  final List<_Item> lane = [];

  int nextNumber() {
    var n = 1;
    while (numbers.contains(n)) {
      n++;
    }
    return n;
  }
}

class _GroupCtx {
  _GroupCtx(this.type, this.withs);
  final String type;
  final _With? withs;
  String? name;
  String? shortName;
}

class _VoiceCtx {
  _VoiceCtx(this.staff, this.number, this.id);

  final _StaffCtx staff;
  final int number;
  final String? id;
  final List<_Item> items = [];
  bool noMelisma = false;
  String? pendingText;
  String? pendingRepeat;

  /// The staff `\change Staff` moved the voice to, by id.
  String? crossId;
  List<_PitchData>? lastChord;
  BreathType? breathType;
}

/// Lyrics and what they belong to: a voice by id, a voice, or their own
/// durations from a moment.
class _LyricLink {
  _LyricLink(this.lyrics, {this.id, this.voice, this.time, this.order});
  final _Lyrics lyrics;
  final String? id;
  final _VoiceCtx? voice;
  final LyFraction? time;
  final int? order;
}

/// One timed item of a voice.
class _Item {
  _Item(this.time, this.seq, this.kind, this.data, {this.grace = false});

  final LyFraction time;
  final int seq;

  /// note, chord, rest, skip, mmrest, element, tuplet, bar (bar check),
  /// timing, repeat.
  final String kind;
  final Object? data;
  final bool grace;

  /// Tuplets: their items.
  List<_Item>? children;
  int actual = 1;
  int normal = 1;

  /// Events: their length and whether they were written with a multiplier.
  LyFraction length = LyFraction.zero;
  bool multiplied = false;
}

/// A note or chord being read: everything the model's immutable Note needs.
class _NoteData {
  _NoteData(this.pitches, this.dur);

  final List<_PitchData> pitches;
  final _Dur dur;
  final List<ArticulationType> articulations = [];
  final List<Ornament> ornaments = [];
  final List<SlurEvent> slurs = [];
  BeamType? beamHint;
  bool tieStart = false;
  bool tieEnd = false;
  int tremolo = 0;
  String? crossId;
  int voice = 1;
  final List<Syllable> syllables = [];
  bool grace = false;
  bool isChord = false;
}

class _PitchData {
  _PitchData(this.pitch, this.force, this.cautionary);
  final Pitch pitch;
  final bool force;
  final bool cautionary;
  bool tie = false;
  bool tieEnd = false;
  int? string;
  final List<ArticulationType> articulations = [];
  final List<Ornament> ornaments = [];
}

/// A score-wide timing command.
class _Timing {
  _Timing(this.time, this.seq, this.kind, this.value, [this.staff]);
  final LyFraction time;
  final int seq;

  /// time, partial, length, number, cadenzaOn, cadenzaOff, break,
  /// pageBreak, and per staff: implicit, counted, irregular, staffNumber.
  final String kind;
  final Object? value;
  final _StaffCtx? staff;
}

/// Where the walk is: contexts and pitch state.
class _Scope {
  _Scope(this.group);

  _GroupCtx? group;
  _StaffCtx? staff;
  _VoiceCtx? voice;
}

class _Pitching {
  _Pitching({
    this.relative = false,
    this.last,
    this.fixedOctave,
    this.steps = 0,
    this.semis = 0,
  });

  bool relative;

  /// Diatonic number (octave * 7 + step) of the last note in relative mode.
  int? last;
  int? fixedOctave;
  int steps;
  int semis;

  _Pitching copy() => _Pitching(
    relative: relative,
    last: last,
    fixedOctave: fixedOctave,
    steps: steps,
    semis: semis,
  );
}

class _Builder {
  _Builder(this.p);

  final _Parser p;
  final List<_StaffCtx> staves = [];
  final List<_Timing> timings = [];
  final List<_LyricLink> lyricLinks = [];
  final List<(int, _Item, String)> lanes = []; // order, item, kind
  int seq = 0;
  int events = 0;
  int contextOrder = 0;

  /// Contexts in creation order: staves and lanes, to attach lanes.
  final List<Object> order = [];

  /// Steps of the walk and events: a few per character of input, so
  /// shared variables and `\repeat unfold` cannot turn a short file into
  /// a huge model.
  late final int budget = 4000 + p.src.length;

  void _count([int weight = 1]) {
    events += weight;
    if (events > budget) {
      throw ImportLimitException(
        'maxEvents',
        events,
        budget,
        'LilyPond expanded events',
      );
    }
  }

  // ------------------------------------------------------------- staves

  _StaffCtx _newStaff(_Scope scope, {String? id, String type = 'Staff'}) {
    if (staves.length >= p.limits.maxStaves) {
      throw ImportLimitException(
        'maxStaves',
        staves.length + 1,
        p.limits.maxStaves,
        'LilyPond staves',
      );
    }
    final s = _StaffCtx(contextOrder++, scope.group)..id = id;
    s.tab = type == 'TabStaff';
    if (s.tab) {
      s.lineCount = 6;
    }
    if (type == 'RhythmicStaff') s.lineCount = 1;
    staves.add(s);
    order.add(s);
    return s;
  }

  _StaffCtx _ensureStaff(_Scope scope) => scope.staff ??= _newStaff(scope);

  _VoiceCtx _ensureVoice(_Scope scope) {
    if (scope.voice != null) return scope.voice!;
    final staff = _ensureStaff(scope);
    return scope.voice = _voiceIn(staff, null);
  }

  _VoiceCtx _voiceIn(_StaffCtx staff, String? id) {
    if (id != null && staff.voices.containsKey(id)) return staff.voices[id]!;
    int number;
    final m = id == null ? null : RegExp(r'v(\d+)$').firstMatch(id);
    final plain = id == null ? null : int.tryParse(id);
    if (m != null && !staff.numbers.contains(int.parse(m.group(1)!))) {
      number = int.parse(m.group(1)!);
    } else if (plain != null && plain > 0 && plain < 100) {
      // `\\` voices are named "1", "2"...: the same number, sharing the
      // stream with an idle voice of that number.
      final existing = staff.voiceList
          .where((v) => v.number == plain)
          .firstOrNull;
      if (existing != null) {
        if (id != null) staff.voices[id] = existing;
        return existing;
      }
      number = plain;
    } else {
      number = staff.nextNumber();
    }
    number = number.clamp(1, 1 << 20);
    final v = _VoiceCtx(staff, number, id);
    staff.numbers.add(number);
    staff.voiceList.add(v);
    if (id != null) staff.voices[id] = v;
    return v;
  }

  _VoiceCtx? _findVoice(String id) {
    for (final s in staves) {
      final v = s.voices[id];
      if (v != null) return v;
    }
    return null;
  }

  // -------------------------------------------------------------- build

  Score build() {
    final def = _pickScore();
    if (def != null) {
      final scope = _Scope(null);
      walk(def, scope, LyFraction.zero, _Pitching(), _WalkCtx());
    }
    return _Model(this).score();
  }

  _M? _pickScore() {
    final layout = [
      for (final s in p.scores)
        if (s.layout || !s.midi) s,
    ];
    final candidates = layout.isNotEmpty ? layout : p.scores;
    if (candidates.length > 1) {
      p.warn('Only the first \\score of the file was imported.');
    }
    if (candidates.isNotEmpty) return candidates.first.music;
    if (p.topMusic.isEmpty) return null;
    if (p.topMusic.length > 1) {
      p.warn('Only the first music expression of the file was imported.');
    }
    return p.topMusic.first;
  }

  // --------------------------------------------------------------- walk

  /// Walks [m] from [time]; returns where it ends.
  LyFraction walk(
    _M m,
    _Scope scope,
    LyFraction time,
    _Pitching pitch,
    _WalkCtx ctx,
  ) {
    // Every step counts: shared variables can double the walk without a
    // single note.
    _count();
    switch (m) {
      case _Seq():
        var t = time;
        for (final item in m.items) {
          t = walk(item, scope, t, pitch, ctx);
        }
        return t;
      case _Sim():
        return _simultaneous(m, scope, time, pitch, ctx);
      case _Ev():
        return _event(m, scope, time, pitch, ctx);
      case _Cmd():
        _cmd(m, scope, time, pitch, ctx);
        return time;
      case _BarCheck():
        if (scope.voice != null) {
          scope.voice!.items.add(_Item(time, seq++, 'bar', null));
        }
        return time;
      case _Magic():
        return _magicWalk(m, scope, time, pitch, ctx);
      case _Tuplet():
        if (m.actual <= 0 ||
            m.normal <= 0 ||
            m.actual > 1024 ||
            m.normal > 1024) {
          p.warn(
            'A tuplet whose ratio is not in 1..1024 was read as plain music.',
          );
          return walk(m.body, scope, time, pitch, ctx);
        }
        final voice = _ensureVoice(scope);
        final item = _Item(time, seq++, 'tuplet', null, grace: ctx.grace)
          ..children = []
          ..actual = m.actual
          ..normal = m.normal;
        (ctx.target ?? voice.items).add(item);
        final inner = ctx.copy()
          ..target = item.children
          ..scale = ctx.scale * LyFraction(m.normal, m.actual);
        final end = walk(m.body, scope, time, pitch, inner);
        item.length = ctx.grace ? LyFraction.zero : end - time;
        return end;
      case _Grace():
        final inner = ctx.copy()
          ..grace = true
          ..graceKind = m.kind;
        walk(m.body, scope, time, pitch, inner);
        return time;
      case _AfterGrace():
        final end = walk(m.main, scope, time, pitch, ctx);
        final inner = ctx.copy()
          ..grace = true
          ..graceKind = 'grace';
        walk(m.grace, scope, end, pitch, inner);
        return end;
      case _Repeat():
        return _repeat(m, scope, time, pitch, ctx);
      case _Relative():
        final inner = pitch.copy()..relative = true;
        final ref = m.ref;
        if (ref != null) {
          // The reference pitch itself is absolute.
          inner.last = 7 * (3 + ref.marks) + ref.step;
        } else {
          // No reference: f, so the first note reads as absolute.
          inner.last = 7 * 3 + 3;
        }
        inner.fixedOctave = null;
        return walk(m.body, scope, time, inner, ctx);
      case _Fixed():
        final inner = pitch.copy()
          ..relative = false
          ..fixedOctave = m.ref == null ? null : 3 + m.ref!.marks;
        return walk(m.body, scope, time, inner, ctx);
      case _Transpose():
        final inner = pitch.copy()
          ..relative = false
          ..fixedOctave = null;
        final from = _abs(m.from, null);
        final to = _abs(m.to, null);
        inner.steps += (to.$1 - from.$1);
        inner.semis += (to.$2 - from.$2);
        return walk(m.body, scope, time, inner, ctx);
      case _Context():
        return _context(m, scope, time, pitch, ctx);
      case _AddLyrics():
        final end = walk(m.music, scope, time, pitch, ctx);
        final voice = scope.voice ?? ctx.lastVoice;
        for (final l in m.lyrics) {
          if (voice == null) {
            p.warn(r'\addlyrics with no voice before it was dropped.');
          } else {
            lyricLinks.add(_LyricLink(l, voice: voice));
          }
        }
        return end;
      case _LyricsTo():
        lyricLinks.add(_LyricLink(m.lyrics, id: m.voice));
        return time;
      case _Lyrics():
        // Lyrics with their own durations.
        lyricLinks.add(_LyricLink(m, time: time, order: contextOrder++));
        var t = time;
        for (final s in m.syllables) {
          t = t + s.dur.length;
        }
        return t;
      case _ChordMode():
        var t = time;
        final o = contextOrder++;
        order.add(o);
        for (final c in m.items) {
          _count();
          if (c.element != null) {
            lanes.add((o, _Item(t, seq++, 'element', c.element), 'chord'));
          }
          t = t + c.dur.length;
        }
        return t;
      case _FigureMode():
        var t = time;
        final o = contextOrder++;
        order.add(o);
        for (final f in m.items) {
          _count();
          final figures = f.figures;
          if (figures != null && figures.isNotEmpty) {
            lanes.add((
              o,
              _Item(t, seq++, 'element', FiguredBass(figures: figures)),
              'figure',
            ));
          }
          t = t + f.dur.length;
        }
        return t;
    }
    return time;
  }

  LyFraction _magicWalk(
    _Magic m,
    _Scope scope,
    LyFraction time,
    _Pitching pitch,
    _WalkCtx ctx,
  ) {
    final text = m.text;
    final music = m.music;
    if (music != null) {
      // Music LilyPond was not to see: it takes no time.
      walk(music, scope, time, pitch, ctx);
      return time;
    }
    final voice = scope.voice;
    final staff = scope.staff;
    if (text == 'implicit' || text == 'counted' || text == 'irregular') {
      timings.add(_Timing(time, seq++, text, true, staff));
    } else if (text == 'pagebreak') {
      timings.add(_Timing(time, seq++, 'pageBreak', true));
    } else if (text == 'nonumbers') {
      if (staff != null) staff.unnumbered = true;
    } else if (text == 'nonumber') {
      timings.add(_Timing(time, seq++, 'staffNumber', null, staff));
    } else if (text.startsWith('number=')) {
      final n = int.tryParse(text.substring(7));
      if (n != null) timings.add(_Timing(time, seq++, 'staffNumber', n, staff));
    } else if (text.startsWith('text=')) {
      if (voice != null) voice.pendingText = text.substring(5);
    } else if (text.startsWith('repeat=')) {
      if (voice != null) voice.pendingRepeat = text.substring(7);
    } else if (text == 'keep') {
      final v = _ensureVoice(scope);
      v.items.add(_Item(time, seq++, 'keep', null));
    } else if (text.startsWith('voltastart') || text.startsWith('voltastop')) {
      final v = _ensureVoice(scope);
      v.items.add(_Item(time, seq++, 'voltaLabel', text));
    }
    return time;
  }

  LyFraction _simultaneous(
    _Sim m,
    _Scope scope,
    LyFraction time,
    _Pitching pitch,
    _WalkCtx ctx,
  ) {
    var end = time;
    if (m.separated) {
      final staff = _ensureStaff(scope);
      final outer = scope.voice;
      for (var i = 0; i < m.items.length; i++) {
        final branch = _Scope(scope.group)
          ..staff = staff
          ..voice = _voiceIn(staff, '${i + 1}');
        // In relative mode each branch goes on from the last note of the
        // one before it, as LilyPond reads them in order.
        final bp = pitch;
        final e = walk(m.items[i], branch, time, bp, ctx.copy()..target = null);
        if (e > end) end = e;
      }
      scope.voice = outer;
      return end;
    }
    final plain = [
      for (final b in m.items)
        if (!_contextual(b) && _hasEvents(b)) b,
    ];
    if (plain.length >= 2) {
      _ensureVoice(scope);
    }
    var first = true;
    for (final b in m.items) {
      final bp = pitch;
      if (_contextual(b) || !_hasEvents(b)) {
        final branch = _Scope(scope.group)
          ..staff = scope.staff
          ..voice = scope.voice;
        final e = walk(b, branch, time, bp, ctx.copy()..target = null);
        if (e > end) end = e;
        // A voice or staff created for the first time stays in scope for
        // music after it (LilyPond keeps the context alive).
        scope.staff ??= branch.staff;
        continue;
      }
      if (first) {
        first = false;
        final e = walk(b, scope, time, bp, ctx);
        if (e > end) end = e;
        continue;
      }
      // A second plain branch in the same voice: a voice of its own.
      final staff = _ensureStaff(scope);
      final branch = _Scope(scope.group)
        ..staff = staff
        ..voice = _voiceIn(staff, null);
      final e = walk(b, branch, time, bp, ctx.copy()..target = null);
      if (e > end) end = e;
    }
    return end;
  }

  bool _contextual(_M m) => switch (m) {
    _Context() => true,
    _Seq(items: final items) =>
      items.isNotEmpty && items.where((x) => x is! _Magic).every(_contextual),
    _Relative(body: final b) => _contextual(b),
    _Fixed(body: final b) => _contextual(b),
    _Transpose(body: final b) => _contextual(b),
    _Sim(items: final items, separated: false) =>
      items.isNotEmpty && items.every(_contextual),
    _AddLyrics(music: final mm) => _contextual(mm),
    _LyricsTo() => true,
    _ChordMode() => true,
    _FigureMode() => true,
    _ => false,
  };

  bool _hasEvents(_M m) => switch (m) {
    _Ev() => true,
    _Seq(items: final items) => items.any(_hasEvents),
    _Sim(items: final items) => items.any(_hasEvents),
    _Relative(body: final b) => _hasEvents(b),
    _Fixed(body: final b) => _hasEvents(b),
    _Transpose(body: final b) => _hasEvents(b),
    _Tuplet(body: final b) => _hasEvents(b),
    _Grace(body: final b) => _hasEvents(b),
    _AfterGrace() => true,
    _Repeat() => true,
    _Context() => true,
    _AddLyrics(music: final mm) => _hasEvents(mm),
    _Cmd() => true,
    _ => false,
  };

  LyFraction _context(
    _Context m,
    _Scope scope,
    LyFraction time,
    _Pitching pitch,
    _WalkCtx ctx,
  ) {
    final type = m.type;
    final withs = m.withs;
    switch (type) {
      case 'Score':
        return walk(m.body, scope, time, pitch, ctx);
      case 'StaffGroup':
      case 'PianoStaff':
      case 'GrandStaff':
      case 'ChoirStaff':
        final g = _GroupCtx(type, withs);
        final name = withs?.props['instrumentName'];
        final short = withs?.props['shortInstrumentName'];
        g.name = _text(name);
        g.shortName = _text(short);
        final inner = _Scope(g);
        return walk(m.body, inner, time, pitch, ctx.copy()..target = null);
      case 'Staff':
      case 'TabStaff':
      case 'RhythmicStaff':
      case 'DrumStaff':
      case 'VaticanaStaff':
      case 'MensuralStaff':
      case 'PetrucciStaff':
      case 'KievanStaff':
        if (type == 'DrumStaff') {
          p.warn('Drum staves are read as ordinary staves.');
        }
        _StaffCtx? staff;
        if (!m.isNew && m.id != null) {
          staff = staves.where((s) => s.id == m.id).firstOrNull;
        }
        staff ??= _newStaff(scope, id: m.id, type: type);
        _applyStaffWith(staff, withs);
        final inner = _Scope(scope.group)..staff = staff;
        final end = walk(m.body, inner, time, pitch, ctx.copy()..target = null);
        if (scope.staff == null && scope.group == staff.group) {
          // Music after `\new Staff` in a sequence goes on in that staff.
        }
        return end;
      case 'Voice':
      case 'TabVoice':
      case 'DrumVoice':
      case 'CueVoice':
      case 'NullVoice':
        final staff = _ensureStaff(scope);
        _VoiceCtx voice;
        if (!m.isNew && m.id != null) {
          voice = _findVoice(m.id!) ?? _voiceIn(staff, m.id);
        } else {
          voice = _voiceIn(staff, m.id);
        }
        if (type == 'NullVoice') {
          p.warn('A NullVoice was read as an ordinary voice.');
        }
        final inner = _Scope(scope.group)
          ..staff = voice.staff
          ..voice = voice;
        final end = walk(m.body, inner, time, pitch, ctx.copy()..target = null);
        ctx.lastVoice = voice;
        return end;
      case 'Lyrics':
        final o = contextOrder++;
        final body = m.body;
        if (body is _LyricsTo) {
          lyricLinks.add(_LyricLink(body.lyrics, id: body.voice));
          return time;
        }
        if (body is _Lyrics) {
          final assoc = withs?.props['associatedVoice'];
          if (assoc is String) {
            lyricLinks.add(_LyricLink(body, id: assoc));
            return time;
          }
          lyricLinks.add(_LyricLink(body, time: time, order: o));
          var t = time;
          for (final s in body.syllables) {
            t = t + s.dur.length;
          }
          return t;
        }
        return walk(body, scope, time, pitch, ctx);
      case 'ChordNames':
      case 'FiguredBass':
        return walk(m.body, scope, time, pitch, ctx);
      case 'Dynamics':
        // Dynamics between the staves of a piano: they go to the staff
        // before them.
        final lane = _StaffCtx(-1, scope.group);
        final o = contextOrder++;
        order.add(o);
        final voice = _VoiceCtx(lane, 1, null);
        final inner = _Scope(scope.group)
          ..staff = lane
          ..voice = voice;
        final end = walk(m.body, inner, time, pitch, ctx.copy()..target = null);
        for (final item in voice.items) {
          if (item.kind == 'element') lanes.add((o, item, 'dynamics'));
        }
        return end;
      default:
        p.warn('The $type context is not in the supported subset; skipped.');
        return time;
    }
  }

  String? _text(Object? v) => switch (v) {
    String s => s,
    _Markup m => m.plain,
    _ => null,
  };

  void _applyStaffWith(_StaffCtx staff, _With? withs) {
    if (withs == null) return;
    final name = _text(withs.props['instrumentName']);
    final short = _text(withs.props['shortInstrumentName']);
    if (name != null) staff.name = name;
    if (short != null) staff.shortName = short;
    final lines = withs.props['StaffSymbol.line-count'];
    final n = lines is String ? int.tryParse(lines.replaceAll('#', '')) : null;
    if (n != null && n > 0 && n < 64) staff.lineCount = n;
    final tuning = withs.props['stringTunings'];
    if (tuning is _Ev) {
      staff.tuning = [
        for (final h in tuning.heads) _pitch(h, _Pitching(), absolute: true),
      ]..sort((a, b) => a.midiNumber.compareTo(b.midiNumber));
      staff.lineCount = staff.tuning!.length;
    } else if (tuning is String) {
      final strings = switch (tuning) {
        "#guitar-tuning" || "#guitar-seven-string-tuning" => 6,
        "#bass-tuning" => 4,
        _ => null,
      };
      if (strings != null) staff.lineCount = strings;
    }
  }

  // ------------------------------------------------------------ pitches

  /// Diatonic number and semitone of a written pitch, absolute.
  (int, int) _abs(_Head h, int? octave) {
    final o = octave ?? (3 + h.marks);
    const natural = [0, 2, 4, 5, 7, 9, 11];
    return (o * 7 + h.step, o * 12 + natural[h.step] + h.alter.round());
  }

  Pitch _pitch(_Head h, _Pitching st, {bool absolute = false}) {
    int diatonic;
    if (absolute) {
      diatonic = (3 + h.marks) * 7 + h.step;
    } else if (st.relative) {
      final last = st.last ?? (7 * 3 + 3);
      // The closest note with this step, then the marks.
      var d = last - ((last - h.step) % 7);
      if (last - d > 3) d += 7;
      d += 7 * h.marks;
      if (h.check != null) {
        final wanted = (3 + h.check!) * 7 + h.step;
        if (wanted != d) {
          p.warn('An octave check failed; the checked octave was used.');
          d = wanted;
        }
      }
      st.last = d;
      diatonic = d;
    } else if (st.fixedOctave != null) {
      diatonic = (st.fixedOctave! + h.marks) * 7 + h.step;
    } else {
      diatonic = (3 + h.marks) * 7 + h.step;
    }
    var alter = h.alter;
    if (st.steps != 0 || st.semis != 0) {
      const natural = [0, 2, 4, 5, 7, 9, 11];
      final before = natural[diatonic % 7] + 12 * (diatonic ~/ 7) + alter;
      diatonic += st.steps;
      final after = natural[diatonic % 7] + 12 * (diatonic ~/ 7);
      alter = before + st.semis - after;
    }
    final octave = diatonic ~/ 7 - (diatonic < 0 && diatonic % 7 != 0 ? 1 : 0);
    final step = diatonic % 7;
    if (octave < -1 || octave > 9) {
      throw FormatException(
        'LilyPond: a pitch is out of range (octave $octave)',
      );
    }
    return Pitch(
      step: lySteps[step],
      octave: octave,
      alter: alter,
      accidentalType: h.force || h.cautionary ? lyAccidentalFor(alter) : null,
    );
  }

  // ------------------------------------------------------------- events

  LyFraction _event(
    _Ev m,
    _Scope scope,
    LyFraction time,
    _Pitching pitch,
    _WalkCtx ctx,
  ) {
    _count();
    final voice = _ensureVoice(scope);
    ctx.lastVoice = voice;
    final target = ctx.target ?? voice.items;
    final grace = ctx.grace;
    final written = m.dur.length;
    // A sounding event longer than two maximas is no music, and its
    // ornaments alone would play for minutes.
    if (written * ctx.scale > LyFraction(16) &&
        (m.kind == 'note' ||
            m.kind == 'chord' ||
            m.kind == 'rest' ||
            m.kind == 'q')) {
      throw const FormatException(
        'LilyPond: a note or rest longer than 16 whole notes',
      );
    }
    final length = grace ? LyFraction.zero : written * ctx.scale;
    // Post-events that are elements of their own come first.
    final before = <MusicalElement>[];
    final hairpinStarts = <MusicalElement>[];
    for (final post in m.post) {
      final e = _postElement(post, voice);
      if (e != null) {
        if (post.kind == 'hairpin' || post.kind == 'span') {
          hairpinStarts.add(e);
        } else {
          before.add(e);
        }
      }
    }
    for (final e in [...before, ...hairpinStarts]) {
      target.add(_Item(time, seq++, 'element', e, grace: grace));
    }
    switch (m.kind) {
      case 'empty':
        return time;
      case 'skip':
        target.add(
          _Item(time, seq++, 'skip', m.dur, grace: grace)
            ..length = length
            ..multiplied = m.dur.multiplied,
        );
        return time + length;
      case 'rest':
        final ornaments = [
          for (final post in m.post)
            if (post.kind == 'orn') _ornament(post),
        ];
        target.add(
          _Item(time, seq++, 'rest', (m.dur, ornaments), grace: grace)
            ..length = length
            ..multiplied = m.dur.multiplied,
        );
        return time + length;
      case 'mmrest':
        final ornaments = [
          for (final post in m.post)
            if (post.kind == 'orn') _ornament(post),
        ];
        target.add(
          _Item(time, seq++, 'mmrest', (m.dur, ornaments), grace: grace)
            ..length = length
            ..multiplied = m.dur.multiplied,
        );
        return time + length;
    }
    // Notes and chords.
    List<_Head> heads = m.heads;
    List<_PitchData> pitches;
    if (m.kind == 'q') {
      final last = ctx.lastChord ?? voice.lastChord;
      if (last == null) {
        p.warn('A q with no chord before it was read as a rest.');
        target.add(
          _Item(time, seq++, 'rest', (m.dur, <Ornament>[]), grace: grace)
            ..length = length,
        );
        return time + length;
      }
      pitches = [for (final x in last) _PitchData(x.pitch, false, false)];
    } else {
      pitches = [];
      final st = pitch;
      int? firstLast;
      for (final h in heads) {
        final pd = _PitchData(_pitch(h, st), h.force, h.cautionary);
        firstLast ??= st.last;
        for (final post in h.post) {
          switch (post.kind) {
            case 'tie':
              pd.tie = true;
            case 'string':
              pd.string = post.value as int;
            case 'art':
              pd.articulations.add(post.value as ArticulationType);
            case 'orn':
              pd.ornaments.add(_ornament(post));
          }
        }
        pitches.add(pd);
      }
      // After a chord, the reference is its first note.
      if (m.kind == 'chord' && st.relative && firstLast != null) {
        st.last = firstLast;
      }
    }
    if (pitches.isEmpty) {
      p.warn('An empty chord with a duration was read as a rest.');
      target.add(
        _Item(time, seq++, 'rest', (m.dur, <Ornament>[]), grace: grace)
          ..length = length,
      );
      return time + length;
    }
    if (m.kind == 'chord' || m.kind == 'q') {
      ctx.lastChord = pitches;
      voice.lastChord = pitches;
    }
    final data = _NoteData(pitches, m.dur)
      ..grace = grace
      ..voice = voice.number
      ..crossId = voice.crossId
      ..isChord = m.kind != 'note';
    final tremolo = m.tremolo;
    if (tremolo != null) {
      data.tremolo = lyTremoloStrokes(tremolo == 0 ? 32 : tremolo, m.dur.type);
    }
    if (grace) {
      final kind = ctx.graceKind;
      if (kind == 'acciaccatura' || kind == 'slashedGrace') {
        data.ornaments.add(Ornament(type: OrnamentType.acciaccatura));
      } else if (kind == 'appoggiatura') {
        data.ornaments.add(Ornament(type: OrnamentType.appoggiaturaUp));
      }
    }
    for (final post in m.post) {
      switch (post.kind) {
        case 'tie':
          data.tieStart = true;
          for (final pd in pitches) {
            pd.tie = true;
          }
        case 'slur':
          final v = post.value as ({int id, bool start, bool phrase});
          data.slurs.add(
            SlurEvent(
              number: v.id,
              type: v.start ? SlurType.start : SlurType.end,
            ),
          );
        case 'beam':
          data.beamHint = (post.value as bool) ? BeamType.start : BeamType.end;
        case 'art':
          data.articulations.add(post.value as ArticulationType);
        case 'orn':
          data.ornaments.add(_ornament(post));
        case 'arpeggio':
          data.ornaments.add(Ornament(type: OrnamentType.arpeggio));
        case 'glissando':
          data.ornaments.add(Ornament(type: OrnamentType.glissando));
        case 'string':
          if (pitches.length == 1) pitches.first.string = post.value as int;
      }
    }
    // A trill or tremolo plays as many notes as fit in its length: it
    // weighs that much.
    if (data.ornaments.isNotEmpty || data.tremolo > 0) {
      _count((length.toDouble() * 128).ceil());
    }
    final item = _Item(
      time,
      seq++,
      data.isChord ? 'chord' : 'note',
      data,
      grace: grace,
    )..length = length;
    item.multiplied = m.dur.multiplied;
    target.add(item);
    return time + length;
  }

  Ornament _ornament(_Post post) {
    final type = post.value as OrnamentType;
    if (type == OrnamentType.fermata && post.dir == '_') {
      return Ornament(type: OrnamentType.fermataBelow);
    }
    return Ornament(type: type, above: post.dir != '_');
  }

  /// The element a post-event stands for (dynamics, texts), or null.
  MusicalElement? _postElement(_Post post, _VoiceCtx voice) {
    switch (post.kind) {
      case 'dyn':
        final v = post.value;
        if (v is DynamicType) return Dynamic(type: v);
        final text = v as String;
        final known = lyDynamicTypes[text];
        if (known != null) return Dynamic(type: known);
        return Dynamic(type: DynamicType.custom, customText: text);
      case 'hairpin':
        return Dynamic(
          type: post.value == 'cresc'
              ? DynamicType.crescendo
              : DynamicType.diminuendo,
          isHairpin: true,
        );
      case 'span':
        return Dynamic(
          type: post.value == 'cresc'
              ? DynamicType.crescendo
              : DynamicType.diminuendo,
        );
      case 'text':
        final m = post.value as _Markup;
        final text = m.plain;
        if (text.isEmpty) return null;
        final pending = voice.pendingText;
        voice.pendingText = null;
        final type = pending == null
            ? TextType.expression
            : TextType.values.asNameMap()[pending] ?? TextType.expression;
        if (type == TextType.chord) {
          // Files written before chord symbols went to a ChordNames lane
          // carried them as text marked as chords.
          return ChordSymbol.parse(
            text,
            placement: post.dir == '_'
                ? TextPlacement.below
                : TextPlacement.above,
          );
        }
        return MusicText(
          text: text,
          type: type,
          placement: post.dir == '_'
              ? TextPlacement.below
              : TextPlacement.above,
          italic: m.italic ? true : null,
          bold: m.bold ? true : null,
        );
    }
    return null;
  }

  void _element(_Scope scope, LyFraction time, MusicalElement e, _WalkCtx ctx) {
    final voice = _ensureVoice(scope);
    (ctx.target ?? voice.items).add(
      _Item(time, seq++, 'element', e, grace: ctx.grace),
    );
  }

  // ----------------------------------------------------------- commands

  bool numeric = false;

  void _cmd(
    _Cmd m,
    _Scope scope,
    LyFraction time,
    _Pitching pitch,
    _WalkCtx ctx,
  ) {
    final a = m.args;
    switch (m.name) {
      case 'clef':
        final name = a.first as String;
        final staff = _ensureStaff(scope);
        final type = lyClefType(name, strings: staff.lineCount);
        if (type == null) {
          p.warn('Clef "$name" is not one the model has; skipped.');
          return;
        }
        _element(scope, time, Clef(clefType: type), ctx);
      case 'key':
        final h = a[0] as _Head;
        final mode = a[1] as String;
        final modeType = lyModeFor(mode);
        // The tonic is transposed with the music.
        var step = h.step;
        var alter = h.alter;
        if (pitch.steps != 0 || pitch.semis != 0) {
          final t = _pitch(
            h,
            _Pitching(steps: pitch.steps, semis: pitch.semis),
            absolute: false,
          );
          step = lySteps.indexOf(t.step);
          alter = t.alter;
        }
        final fifths =
            lyFifthsOfMajor(step, alter) -
            (lyModeFifths[modeType ?? KeyMode.major] ?? 0);
        if (!{
          'major',
          'minor',
          'ionian',
          'aeolian',
          'dorian',
          'phrygian',
          'lydian',
          'mixolydian',
          'locrian',
        }.contains(mode)) {
          p.warn('Key mode \\$mode is not one the model has; read as major.');
        }
        _element(scope, time, KeySignature(fifths, mode: modeType), ctx);
      case 'keyCancel':
        _element(scope, time, KeySignature(0), ctx);
      case 'time':
        final n = a[0] as int;
        final d = a[1] as int;
        if (n <= 0 || d <= 0 || d & (d - 1) != 0) {
          p.warn('Time signature $n/$d is not one the model has; skipped.');
          return;
        }
        _element(
          scope,
          time,
          TimeSignature(
            numerator: n,
            denominator: d,
            displayCommonTimeSignatureGlyphs: !numeric,
          ),
          ctx,
        );
        timings.add(_Timing(time, seq++, 'time', LyFraction(n, d)));
      case 'compoundMeter':
        final text = a.first as String;
        final m2 = RegExp(r"^#'\(\(([0-9 ]+)\)\)$").firstMatch(text.trim());
        if (m2 == null) {
          p.warn(r'A \compoundMeter this importer cannot read was skipped.');
          return;
        }
        final numbers = m2
            .group(1)!
            .trim()
            .split(RegExp(r'\s+'))
            .map(int.parse)
            .toList();
        if (numbers.length < 2) return;
        final d = numbers.last;
        final groups = numbers.sublist(0, numbers.length - 1);
        final ts = TimeSignature.additive(groups: groups, denominator: d);
        _element(scope, time, ts, ctx);
        timings.add(_Timing(time, seq++, 'time', LyFraction(ts.numerator, d)));
      case 'partial':
        final d = a.first as _Dur;
        timings.add(_Timing(time, seq++, 'partial', d.length));
      case 'bar':
        final s = a.first as String;
        final type = lyBarlineType(s);
        if (type == null) {
          p.warn('Bar line "$s" is not one the model has; skipped.');
          return;
        }
        _element(scope, time, Barline(type: type), ctx);
      case 'tempo':
        final text = a[0] as String?;
        final unit = a[1] as _Dur?;
        final bpm = a[2] as int?;
        _element(
          scope,
          time,
          TempoMark(
            beatUnit: unit?.type ?? DurationType.quarter,
            bpm: bpm,
            text: text,
          ),
          ctx,
        );
      case 'mark':
      case 'sectionLabel':
        final arg = a.first;
        String text;
        if (arg == null) {
          text = _nextRehearsal();
        } else if (arg is int) {
          text = _letter(arg);
        } else {
          text = _text(arg) ?? '';
        }
        if (arg is _Markup && arg.glyph != null) {
          final g = arg.glyph!;
          if (g.contains('segno')) {
            _element(scope, time, RepeatMark(type: RepeatType.segno), ctx);
            return;
          }
          if (g.contains('coda')) {
            _element(scope, time, RepeatMark(type: RepeatType.coda), ctx);
            return;
          }
        }
        if (text.isEmpty) return;
        _element(
          scope,
          time,
          MusicText(text: text, type: TextType.rehearsal),
          ctx,
        );
      case 'textMark':
      case 'textEndMark':
      case 'jump':
        final arg = a.first;
        final text = _text(arg) ?? '';
        final voice = _ensureVoice(scope);
        final pending = voice.pendingRepeat;
        voice.pendingRepeat = null;
        if (pending != null) {
          final parts = pending.split(':');
          final type = RepeatType.values.asNameMap()[parts.first];
          if (type != null) {
            _element(
              scope,
              time,
              RepeatMark(type: type, label: parts.length > 1 ? text : null),
              ctx,
            );
            return;
          }
        }
        if (arg is _Markup && arg.glyph != null) {
          if (arg.glyph!.contains('segno')) {
            _element(scope, time, RepeatMark(type: RepeatType.segno), ctx);
            return;
          }
          if (arg.glyph!.contains('coda')) {
            _element(scope, time, RepeatMark(type: RepeatType.coda), ctx);
            return;
          }
        }
        if (text.isEmpty) return;
        final repeat = repeatTypeFromText(text);
        if (repeat != null) {
          _element(scope, time, RepeatMark(type: repeat, label: text), ctx);
        } else {
          _element(
            scope,
            time,
            MusicText(text: text, type: TextType.expression),
            ctx,
          );
        }
      case 'segnoMark':
        _element(scope, time, RepeatMark(type: RepeatType.segno), ctx);
      case 'codaMark':
        _element(scope, time, RepeatMark(type: RepeatType.coda), ctx);
      case 'fine':
        _element(scope, time, RepeatMark(type: RepeatType.fine), ctx);
      case 'section':
        _element(scope, time, Barline(type: BarlineType.double), ctx);
      case 'ottava':
        final n = a.first as int;
        final voice = _ensureVoice(scope);
        voice.items.add(_Item(time, seq++, 'ottava', n, grace: ctx.grace));
      case 'breathe':
        final voice = _ensureVoice(scope);
        final type = voice.breathType ?? BreathType.comma;
        voice.breathType = null;
        _element(scope, time, Breath(type: type), ctx);
      case 'caesura':
        _element(scope, time, Caesura(), ctx);
      case 'break':
      case 'pageBreak':
        timings.add(_Timing(time, seq++, m.name, true));
      case 'cadenzaOn':
      case 'cadenzaOff':
        timings.add(_Timing(time, seq++, m.name, true));
      case 'numericTimeSignature':
        numeric = true;
      case 'defaultTimeSignature':
        numeric = false;
      case 'change':
        final type = a[0] as String;
        final id = a[1] as String;
        if (type != 'Staff') return;
        final voice = scope.voice;
        if (voice == null) return;
        // Resolved once every staff exists.
        voice.crossId = id == voice.staff.id ? null : id;
      case 'transposition':
        final h = a.first as _Head?;
        if (h == null) return;
        final staff = _ensureStaff(scope);
        if (staff.transposition != null) return;
        final (d, s) = _abs(h, null);
        // Sounding pitch of a written middle C, relative to middle C.
        final steps = d - (4 * 7);
        final semis = s - 48;
        var octave = steps ~/ 7;
        if (steps < 0 && steps % 7 != 0) octave = -((-steps) ~/ 7);
        final diatonic = steps - 7 * octave;
        staff.transposition = Transposition(
          diatonic: diatonic,
          chromatic: semis - 12 * octave,
          octaveChange: octave,
        );
      case 'set':
      case 'override':
        _set(m.name, a[0] as String, a[1], scope, time, ctx);
      case 'unset':
      case 'revert':
      case 'autoBeamOff':
      case 'autoBeamOn':
        break;
    }
  }

  int _rehearsal = 0;

  String _nextRehearsal() => _letter(++_rehearsal);

  String _letter(int n) {
    // A, B, ... skipping I, as LilyPond's default marks do.
    const letters = 'ABCDEFGHJKLMNOPQRSTUVWXYZ';
    if (n < 1) return '$n';
    _rehearsal = n;
    var k = n - 1;
    final out = StringBuffer();
    do {
      out.write(letters[k % 25]);
      k = k ~/ 25 - 1;
    } while (k >= 0);
    return out.toString().split('').reversed.join();
  }

  void _set(
    String command,
    String path,
    Object? value,
    _Scope scope,
    LyFraction time,
    _WalkCtx ctx,
  ) {
    final property = path.contains('.') ? path.split('.').last : path;
    final context = path.contains('.') ? path.split('.').first : '';
    switch (property) {
      case 'instrumentName':
      case 'shortInstrumentName':
        final text = _text(value);
        if (text == null) return;
        if (context == 'PianoStaff' ||
            context == 'GrandStaff' ||
            context == 'StaffGroup' ||
            context == 'ChoirStaff') {
          final g = scope.group;
          if (g == null) return;
          if (property == 'instrumentName') {
            g.name ??= text;
          } else {
            g.shortName ??= text;
          }
          return;
        }
        final staff = _ensureStaff(scope);
        if (property == 'instrumentName') {
          staff.name ??= text;
        } else {
          staff.shortName ??= text;
        }
      case 'currentBarNumber':
        final n = value is String
            ? int.tryParse(value.replaceAll('#', ''))
            : (value is int ? value : null);
        if (n != null) timings.add(_Timing(time, seq++, 'number', n));
      case 'measureLength':
        if (value is String) {
          final m = RegExp(
            r'^#\(ly:make-moment\s+(\d+)(?:/(\d+))?\s*\)$',
          ).firstMatch(value.trim());
          if (m != null) {
            final n = int.parse(m.group(1)!);
            final d = int.parse(m.group(2) ?? '1');
            if (n > 0 && d > 0) {
              timings.add(_Timing(time, seq++, 'length', LyFraction(n, d)));
              return;
            }
          }
        }
        p.warn('A measureLength this importer cannot read was skipped.');
      case 'melismaBusyProperties':
        if (value is String && value.replaceAll(' ', '') == "#'()") {
          _ensureVoice(scope).noMelisma = true;
        }
      case 'breathMarkType':
        if (value is String) {
          final v = _ensureVoice(scope);
          v.breathType = switch (value) {
            "#'tickmark" => BreathType.tick,
            "#'upbow" => BreathType.upbow,
            _ => null,
          };
        }
      case 'repeatCommands':
        if (value is! String) return;
        final text = value.trim();
        final voice = _ensureVoice(scope);
        if (text.contains('start-repeat')) {
          _element(scope, time, Barline(type: BarlineType.repeatForward), ctx);
        }
        if (text.contains('end-repeat')) {
          _element(scope, time, Barline(type: BarlineType.repeatBackward), ctx);
        }
        for (final volta in RegExp(
          r'\(volta\s+("(?:[^"\\]|\\.)*"|#f)\s*\)',
        ).allMatches(text)) {
          final arg = volta.group(1)!;
          if (arg == '#f') {
            voice.items.add(
              _Item(time, seq++, 'voltaStopCmd', null, grace: ctx.grace),
            );
          } else {
            final label = arg
                .substring(1, arg.length - 1)
                .replaceAll(r'\"', '"');
            final number =
                int.tryParse(
                  RegExp(r'\d+').firstMatch(label)?.group(0) ?? '',
                ) ??
                1;
            _element(
              scope,
              time,
              VoltaBracket(number: number, length: 0, label: label),
              ctx,
            );
          }
        }
      case 'line-count':
        final n = value is int
            ? value
            : (value is String
                  ? int.tryParse(value.replaceAll('#', ''))
                  : null);
        if (n != null && n > 0 && n < 64 && context == 'StaffSymbol') {
          _ensureStaff(scope).lineCount = n;
        }
    }
  }

  // ------------------------------------------------------------ repeats

  LyFraction _repeat(
    _Repeat m,
    _Scope scope,
    LyFraction time,
    _Pitching pitch,
    _WalkCtx ctx,
  ) {
    final count = m.count.clamp(1, 1 << 16);
    if (m.type == 'volta' || m.type == 'segno') {
      if (m.type == 'segno') {
        p.warn(r'\repeat segno was read as \repeat volta.');
      }
      final voice = _ensureVoice(scope);
      voice.items.add(_Item(time, seq++, 'repeat', ('start', count, 0)));
      var t = walk(m.body, scope, time, pitch, ctx);
      final v2 = scope.voice ?? voice;
      if (m.alts.isEmpty) {
        v2.items.add(_Item(t, seq++, 'repeat', ('end', count, 0)));
        return t;
      }
      for (var i = 0; i < m.alts.length; i++) {
        v2.items.add(_Item(t, seq++, 'repeat', ('altStart', count, i + 1)));
        t = walk(m.alts[i], scope, t, pitch, ctx);
        final last = i == m.alts.length - 1;
        v2.items.add(
          _Item(t, seq++, 'repeat', (
            last ? 'altLast' : 'altEnd',
            count,
            i + 1,
          )),
        );
      }
      return t;
    }
    if (m.type != 'unfold' && m.type != 'percent' && m.type != 'tremolo') {
      p.warn('\\repeat ${m.type} is not in the supported subset; read once.');
      return walk(m.body, scope, time, pitch, ctx);
    }
    if (m.type == 'percent') {
      p.warn('Percent repeats were written out in full.');
    }
    if (m.type == 'tremolo') {
      p.warn('Tremolo repeats were written out as notes.');
      // Each pass lasts body * count / count: the written notes, scaled.
      final inner = ctx.copy();
      var t = time;
      for (var k = 0; k < count; k++) {
        t = walk(m.body, scope, t, pitch, inner);
      }
      return t;
    }
    var t = time;
    for (var k = 0; k < count; k++) {
      t = walk(m.body, scope, t, pitch, ctx);
      if (m.alts.isNotEmpty) {
        final alt = m.alts[k < m.alts.length ? k : 0];
        if (count - k <= m.alts.length || k < m.alts.length) {
          final index = m.alts.length - (count - k);
          final pick = index >= 0 ? m.alts[index] : alt;
          t = walk(pick, scope, t, pitch, ctx);
        }
      }
    }
    return t;
  }
}

class _WalkCtx {
  _WalkCtx({
    this.target,
    LyFraction? scale,
    this.grace = false,
    this.graceKind = 'grace',
  }) : scale = scale ?? LyFraction.one;

  List<_Item>? target;
  LyFraction scale;
  bool grace;
  String graceKind;
  _VoiceCtx? lastVoice;
  List<_PitchData>? lastChord;

  _WalkCtx copy() =>
      _WalkCtx(target: target, scale: scale, grace: grace, graceKind: graceKind)
        ..lastChord = lastChord;
}

// ================================================================== model

/// One element of a bar being built, with its onset.
typedef _Placed = (LyFraction, MusicalElement);

class _Model {
  _Model(this.b);

  final _Builder b;
  _Parser get p => b.p;
  List<_StaffCtx> get staves => b.staves;

  final List<LyFraction> starts = [];
  final List<LyFraction> lengths = [];
  final List<int> numbers = [];
  bool pickup = false;
  final Map<int, MeasureBreak> breaks = {};

  /// Spaces read from spacers with a multiplier: padding when nothing
  /// follows them in their bar.
  final Set<Space> _padding = Set.identity();

  Score score() {
    _ties();
    _lyrics();
    _grid();
    final lanes = _attachLanes();
    final models = <Staff>[
      for (final s in staves) _staff(s, lanes[s] ?? const []),
    ];
    final groups = <StaffGroup>[];
    var i = 0;
    while (i < staves.length) {
      final g = staves[i].group;
      var j = i + 1;
      while (g != null && j < staves.length && identical(staves[j].group, g)) {
        j++;
      }
      final members = models.sublist(i, j);
      if (g == null) {
        for (final m in members) {
          groups.add(StaffGroup(staves: [m], bracket: BracketType.none));
        }
      } else {
        groups.add(_group(g, members));
      }
      i = j;
    }
    String? h(String key) {
      final v = p.header[key];
      return v == null || v.trim().isEmpty ? null : v;
    }

    return Score(
      title: h('title'),
      subtitle: h('subtitle'),
      composer: h('composer'),
      lyricist: h('poet') ?? h('lyricist'),
      arranger: h('arranger'),
      copyright: h('copyright'),
      staffGroups: groups,
    );
  }

  StaffGroup _group(_GroupCtx g, List<Staff> members) {
    final withs = g.withs;
    final delimiter = withs?.props['systemStartDelimiter'];
    final removed =
        withs?.removes.contains('System_start_delimiter_engraver') ?? false;
    var bracket = switch (g.type) {
      'PianoStaff' || 'GrandStaff' => BracketType.brace,
      _ => BracketType.bracket,
    };
    if (delimiter is String && delimiter.contains('SystemStartBar')) {
      bracket = BracketType.line;
    }
    if (delimiter is String && delimiter.contains('SystemStartBrace')) {
      bracket = BracketType.brace;
    }
    if (removed) bracket = BracketType.none;
    return StaffGroup(
      staves: members,
      bracket: bracket,
      name: g.name,
      abbreviation: g.shortName,
      connectBarlines: g.type != 'ChoirStaff',
    );
  }

  // ---------------------------------------------------------------- items

  static Iterable<_Item> _flat(List<_Item> items) sync* {
    for (final i in items) {
      if (i.kind == 'tuplet') {
        yield* _flat(i.children ?? const []);
      } else {
        yield i;
      }
    }
  }

  static int _order(_Item a, _Item b) {
    final t = a.time.compareTo(b.time);
    return t != 0 ? t : a.seq.compareTo(b.seq);
  }

  List<_Item> _events(_VoiceCtx v, {bool grace = true}) => [
    for (final i in _flat(v.items))
      if ((i.kind == 'note' || i.kind == 'chord') && (grace || !i.grace)) i,
  ]..sort(_order);

  // ----------------------------------------------------------------- ties

  void _ties() {
    for (final s in staves) {
      for (final v in s.voiceList) {
        // Beams: what lies between `[` and `]` is inside the beam.
        for (final grace in [false, true]) {
          var open = false;
          for (final i in _events(v)) {
            if (i.grace != grace) continue;
            final d = i.data as _NoteData;
            if (d.beamHint == BeamType.start) {
              open = true;
            } else if (d.beamHint == BeamType.end) {
              open = false;
            } else if (open) {
              d.beamHint = BeamType.inner;
            }
          }
        }
        final all = [
          for (final i in _flat(v.items))
            if (const {
                  'note',
                  'chord',
                  'rest',
                  'skip',
                  'mmrest',
                }.contains(i.kind) &&
                !i.grace)
              i,
        ]..sort(_order);
        for (var k = 0; k < all.length; k++) {
          final item = all[k];
          final data = item.data;
          if (data is! _NoteData) continue;
          if (!data.pitches.any((x) => x.tie)) continue;
          final next = k + 1 < all.length ? all[k + 1] : null;
          final nd = next?.data;
          var found = false;
          if (next != null &&
              nd is _NoteData &&
              next.time == item.time + item.length) {
            for (final pd in data.pitches) {
              if (!pd.tie) continue;
              for (final q in nd.pitches) {
                if (q.pitch.midiNumber == pd.pitch.midiNumber) {
                  q.tieEnd = true;
                  found = true;
                }
              }
            }
          }
          if (!found) p.warn('A tie with no following note was kept open.');
        }
      }
    }
  }

  // --------------------------------------------------------------- lyrics

  void _lyrics() {
    for (final link in b.lyricLinks) {
      _VoiceCtx? voice = link.voice;
      if (link.id != null) {
        voice = b._findVoice(link.id!);
        if (voice == null) {
          p.warn('Lyrics for a voice named "${link.id}" found no such voice.');
          continue;
        }
      }
      if (link.time != null) {
        _timedLyrics(link);
        continue;
      }
      if (voice == null) continue;
      final notes = _events(voice, grace: false);
      final eligible = <_NoteData>[];
      var depth = 0;
      for (final n in notes) {
        final d = n.data as _NoteData;
        var busy = false;
        if (!voice.noMelisma) {
          busy = depth > 0 || d.pitches.every((x) => x.tieEnd);
        }
        for (final ev in d.slurs) {
          if (ev.type == SlurType.start) depth++;
          if (ev.type == SlurType.end && depth > 0) depth--;
        }
        if (!busy) eligible.add(d);
      }
      final syllables = link.lyrics.syllables;
      var k = 0;
      _Syl? previous;
      for (var i = 0; i < syllables.length; i++) {
        final syl = syllables[i];
        if (k >= eligible.length) {
          p.warn('Lyrics with more syllables than notes were cut.');
          break;
        }
        final target = eligible[k++];
        if (syl.skip) continue;
        final before = previous?.hyphen ?? false;
        final after = syl.hyphen;
        previous = syl;
        target.syllables.add(
          Syllable(
            text: syl.text,
            italic: syl.italic,
            type:
                syl.type ??
                (before && after
                    ? SyllableType.middle
                    : after
                    ? SyllableType.initial
                    : before
                    ? SyllableType.terminal
                    : SyllableType.single),
          ),
        );
      }
    }
  }

  void _timedLyrics(_LyricLink link) {
    _StaffCtx? staff;
    for (final s in staves) {
      if (s.order < link.order!) staff = s;
    }
    staff ??= staves.firstOrNull;
    final voice = staff?.voiceList.firstOrNull;
    if (voice == null) return;
    final byTime = <LyFraction, _NoteData>{};
    for (final n in _events(voice, grace: false)) {
      byTime.putIfAbsent(n.time, () => n.data as _NoteData);
    }
    var t = link.time!;
    _Syl? previous;
    for (final syl in link.lyrics.syllables) {
      final target = byTime[t];
      if (!syl.skip && target != null) {
        final before = previous?.hyphen ?? false;
        target.syllables.add(
          Syllable(
            text: syl.text,
            italic: syl.italic,
            type: before && syl.hyphen
                ? SyllableType.middle
                : syl.hyphen
                ? SyllableType.initial
                : before
                ? SyllableType.terminal
                : SyllableType.single,
          ),
        );
        previous = syl;
      }
      t = t + syl.dur.length;
    }
  }

  // ----------------------------------------------------------------- grid

  void _grid() {
    var end = LyFraction.zero;
    var any = false;
    for (final s in staves) {
      for (final v in s.voiceList) {
        for (final i in _flat(v.items)) {
          any = true;
          final e = i.time + i.length;
          if (e > end) end = e;
        }
      }
    }
    if (!any) return;
    final timing = [...b.timings]
      ..sort((a, c) {
        final t = a.time.compareTo(c.time);
        if (t != 0) return t;
        int rank(_Timing x) => x.kind == 'time' ? 0 : 1;
        final r = rank(a).compareTo(rank(c));
        return r != 0 ? r : a.seq.compareTo(c.seq);
      });
    final used = List.filled(timing.length, false);
    var length = LyFraction.one;
    var start = LyFraction.zero;
    var number = 1;
    var first = true;
    while (start < end || first) {
      LyFraction? partial;
      int? setNumber;
      for (var i = 0; i < timing.length; i++) {
        final x = timing[i];
        if (used[i] || x.time > start) continue;
        if (x.staff != null) continue;
        switch (x.kind) {
          case 'time':
          case 'length':
            length = x.value as LyFraction;
            used[i] = true;
          case 'partial':
            if (x.time == start) partial = x.value as LyFraction;
            used[i] = true;
          case 'number':
            setNumber = x.value as int;
            used[i] = true;
          case 'break':
          case 'pageBreak':
            breaks[starts.length] = x.kind == 'break'
                ? MeasureBreak.system
                : MeasureBreak.page;
            used[i] = true;
        }
      }
      var len = partial ?? length;
      if (len <= LyFraction.zero) len = LyFraction.one;
      for (var i = 0; i < timing.length; i++) {
        final x = timing[i];
        if (used[i] || x.staff != null) continue;
        if (x.time <= start || x.time >= start + len) continue;
        switch (x.kind) {
          case 'length':
            final v = x.value as LyFraction;
            length = v;
            len = v > x.time - start ? v : x.time - start;
            used[i] = true;
          case 'partial':
            len = x.time - start + (x.value as LyFraction);
            used[i] = true;
          case 'cadenzaOn':
            var off = end;
            for (var j = i + 1; j < timing.length; j++) {
              if (timing[j].kind == 'cadenzaOff' && !used[j]) {
                off = timing[j].time;
                used[j] = true;
                break;
              }
            }
            len = len + (off - x.time);
            used[i] = true;
        }
      }
      if (first && partial != null && start.isZero) pickup = true;
      if (first) {
        number = pickup ? 0 : 1;
      } else {
        number++;
      }
      if (setNumber != null) number = setNumber;
      starts.add(start);
      lengths.add(len);
      numbers.add(number);
      start = start + len;
      first = false;
      // Bars cost a model object each: a few characters (`R1*99999`) may
      // not ask for more than the input could write out.
      final maxBars =
          (p.src.length + 1000) ~/ (staves.isEmpty ? 1 : staves.length);
      if (starts.length > maxBars) {
        throw ImportLimitException(
          'maxBars',
          starts.length,
          maxBars,
          'LilyPond bars',
        );
      }
    }
  }

  int _measureAt(LyFraction t) {
    var lo = 0;
    var hi = starts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (starts[mid] <= t) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  // ---------------------------------------------------------------- lanes

  Map<_StaffCtx, List<_Item>> _attachLanes() {
    final result = <_StaffCtx, List<_Item>>{};
    for (final (order, item, kind) in b.lanes) {
      _StaffCtx? before;
      _StaffCtx? after;
      for (final s in staves) {
        if (s.order < order) before = s;
        if (s.order > order && after == null) after = s;
      }
      final staff = kind == 'chord' ? (after ?? before) : (before ?? after);
      if (staff == null) continue;
      (result[staff] ??= []).add(item);
    }
    return result;
  }

  // ---------------------------------------------------------------- staff

  bool _closing(_Item item) {
    switch (item.kind) {
      case 'element':
        final e = item.data;
        return e is Barline && e.type != BarlineType.repeatForward;
      case 'voltaLabel':
        return (item.data as String).startsWith('voltastop');
      case 'voltaStopCmd':
        return true;
      case 'ottava':
        return item.data == 0;
      case 'repeat':
        final kind = (item.data as (String, int, int)).$1;
        return kind == 'end' || kind == 'altEnd' || kind == 'altLast';
    }
    return false;
  }

  bool _timed(_Item i) =>
      !i.grace &&
      const {
        'note',
        'chord',
        'rest',
        'skip',
        'mmrest',
        'tuplet',
      }.contains(i.kind);

  /// The bar of each top-level item of a voice.
  Map<int, List<_Item>> _bucket(List<_Item> items) {
    final sorted = [...items]..sort(_order);
    final out = <int, List<_Item>>{};
    for (var i = 0; i < sorted.length; i++) {
      final item = sorted[i];
      var k = _measureAt(item.time);
      if (k > 0 && starts[k] == item.time && !_timed(item)) {
        // At a barline: with the bar before when a bar check or a closing
        // mark says so.
        // After a bar check at this moment: the new bar.
        var after = false;
        for (var j = i - 1; j >= 0; j--) {
          final prev = sorted[j];
          if (prev.time != item.time || _timed(prev)) break;
          if (prev.kind == 'bar') {
            after = true;
            break;
          }
        }
        var previous = !after && _closing(item);
        for (var j = i + 1; j < sorted.length && !previous && !after; j++) {
          final next = sorted[j];
          if (next.time != item.time) break;
          if (next.kind == 'bar') {
            previous = true;
            break;
          }
          if (_timed(next)) break;
        }
        if (previous) k--;
      }
      (out[k] ??= []).add(item);
    }
    return out;
  }

  /// Splits multi-measure rests at the barlines.
  List<_Item> _splitRests(List<_Item> items) {
    final out = <_Item>[];
    for (final item in items) {
      if (item.kind != 'mmrest' || item.length.isZero) {
        out.add(item);
        continue;
      }
      var t = item.time;
      final end = item.time + item.length;
      final (dur, ornaments) = item.data as (_Dur, List<Ornament>);
      var first = true;
      while (t < end) {
        final k = _measureAt(t);
        var stop = starts[k] + lengths[k];
        if (stop <= t || k == starts.length - 1) stop = end;
        if (stop > end) stop = end;
        out.add(
          _Item(t, item.seq, 'mmrest', (dur, first ? ornaments : <Ornament>[]))
            ..length = stop - t
            ..multiplied = item.multiplied,
        );
        first = false;
        t = stop;
      }
    }
    return out;
  }

  Staff _staff(_StaffCtx staff, List<_Item> lane) {
    final index = staves.indexOf(staff);
    final perVoice = <_VoiceCtx, Map<int, List<_Item>>>{};
    final markers = <String, _Item>{};
    final labels = <String, String?>{};
    final voltaNumbers = <String, int>{};
    for (final v in staff.voiceList) {
      final top = <_Item>[];
      for (final item in v.items) {
        if (item.kind == 'repeat') {
          final (kind, _, alt) = item.data as (String, int, int);
          markers.putIfAbsent('${item.time}/$kind/$alt', () => item);
          continue;
        }
        if (item.kind == 'voltaLabel') {
          // voltastart:N=label, voltastop:N (no label).
          final text = item.data as String;
          final stop = text.startsWith('voltastop');
          final m = RegExp(
            r'^volta(?:start|stop)(?::(\d+))?(?:=(.*))?$',
            dotAll: true,
          ).firstMatch(text);
          if (m == null) continue;
          final key = '${item.time}/${stop ? 'stop' : 'start'}';
          labels[key] = m.group(2);
          final n = int.tryParse(m.group(1) ?? '');
          if (n != null) voltaNumbers[key] = n;
          continue;
        }
        top.add(item);
      }
      perVoice[v] = _bucket(_splitRests(top));
    }
    final tuning = staff.tuning;
    final measures = <Measure>[];
    final ottavas = <_VoiceCtx, (List<_Placed>, int, OctaveType, int)>{};
    final openVolta = <int>[];
    for (var k = 0; k < starts.length; k++) {
      final voices = <(int, List<_Placed>)>[];
      for (final v in staff.voiceList) {
        final items = perVoice[v]![k];
        if (items == null) continue;
        final placed = <_Placed>[];
        _convert(items, placed, staff, index, k, v, ottavas, openVolta, tuning);
        _dropPadding(placed);
        if (placed.isEmpty && !items.any((i) => i.kind == 'keep')) continue;
        voices.add((v.number, placed));
      }
      voices.sort((a, c) => a.$1.compareTo(c.$1));
      // Repeat marks, endings and lanes go with the first voice.
      List<_Placed> firstVoice() {
        if (voices.isEmpty) voices.add((1, <_Placed>[]));
        return voices.first.$2;
      }

      final start = starts[k];
      final end = start + lengths[k];
      for (final item in markers.values) {
        final (kind, count, alt) = item.data as (String, int, int);
        final t = item.time;
        switch (kind) {
          case 'start':
            if (t != start || t.isZero) continue;
            final list = firstVoice();
            final already = list.any(
              (x) =>
                  x.$1 == start &&
                  x.$2 is Barline &&
                  (x.$2 as Barline).type == BarlineType.repeatForward,
            );
            if (!already) {
              list.insert(0, (start, Barline(type: BarlineType.repeatForward)));
            }
          case 'altStart':
            if (t != start) continue;
            final key = '$t/start';
            final label = labels.containsKey(key) ? labels[key] : '$alt.';
            firstVoice().insert(0, (
              start,
              VoltaBracket(
                number: voltaNumbers[key] ?? alt,
                length: 0,
                label: label,
              ),
            ));
          case 'end':
          case 'altEnd':
          case 'altLast':
            if (t != end) continue;
            final list = firstVoice();
            if (kind != 'altLast') {
              list.add((
                end,
                Barline(
                  type: BarlineType.repeatBackward,
                  repeatTimes: count == 2 ? null : count,
                ),
              ));
            }
            if (kind != 'end') {
              final key = '$t/stop';
              list.add((
                end,
                VoltaBracket(
                  number: voltaNumbers[key] ?? alt,
                  length: 0,
                  label: labels[key],
                  hasOpenEnd: false,
                ),
              ));
            }
        }
      }
      for (final item in lane) {
        if (_measureAt(item.time) != k) continue;
        final list = firstVoice();
        var at = list.length;
        for (var i = 0; i < list.length; i++) {
          final e = list[i].$2;
          final rhythmic =
              e is Note || e is Rest || e is Chord || e is Space || e is Tuplet;
          if (rhythmic && list[i].$1 >= item.time) {
            at = i;
            break;
          }
        }
        var element = item.data as MusicalElement;
        // A chord name that changes in the middle of a note stands before
        // the next one, and says how far into the bar it belongs.
        if (element is ChordSymbol &&
            (at == list.length || list[at].$1 != item.time)) {
          element = element.copyWith(offset: (item.time - start).toDouble());
        }
        list.insert(at, (item.time, element));
      }
      // Flags.
      var implicit = k == 0 && pickup;
      var irregular = false;
      int? number = staff.unnumbered ? null : numbers[k];
      for (final x in b.timings) {
        if (x.staff != staff || x.time != start) continue;
        switch (x.kind) {
          case 'implicit':
            implicit = true;
          case 'counted':
            implicit = false;
          case 'irregular':
            irregular = true;
          case 'staffNumber':
            number = x.value as int?;
        }
      }
      final Measure measure;
      if (voices.isEmpty || (voices.length == 1 && voices.first.$1 == 1)) {
        measure = Measure(number: number, isImplicit: implicit);
        if (voices.isNotEmpty) {
          measure.elements.addAll([for (final x in voices.first.$2) x.$2]);
        }
      } else {
        final multi = MultiVoiceMeasure()
          ..number = number
          ..isImplicit = implicit;
        for (final (n, list) in voices) {
          multi.addVoice(
            Voice(number: n, elements: [for (final x in list) x.$2]),
          );
        }
        measure = multi;
      }
      measure.isIrregular = irregular;
      measure.breakBefore = breaks[k] ?? MeasureBreak.none;
      measures.add(measure);
    }
    // Octave marks still open run to the end.
    for (final (list, i, type, from) in ottavas.values) {
      list[i] = (
        list[i].$1,
        OctaveMark(
          type: type,
          startMeasure: from,
          endMeasure: starts.isEmpty ? from : starts.length - 1,
        ),
      );
    }
    TabTuning? tabTuning;
    if (staff.tab) {
      final pitches =
          tuning ??
          [
            for (final s in TabTuning.defaultFor(staff.lineCount).strings)
              s.pitch,
          ];
      final sorted = [...pitches]
        ..sort((a, c) => c.midiNumber.compareTo(a.midiNumber));
      tabTuning = TabTuning(
        name: 'LilyPond',
        strings: [
          for (var i = 0; i < sorted.length; i++)
            TabString(
              number: i + 1,
              pitchName: sorted[i].step,
              octave: sorted[i].octave,
              alter: sorted[i].alter.round(),
            ),
        ],
      );
    }
    return Staff(
      measures: measures,
      lineCount: staff.tab ? (tabTuning?.stringCount ?? 6) : staff.lineCount,
      name: staff.name,
      abbreviation: staff.shortName,
      transposition: staff.transposition,
      tabTuning: tabTuning,
    );
  }

  void _dropPadding(List<_Placed> list) {
    for (var i = list.length - 1; i >= 0; i--) {
      final e = list[i].$2;
      if (e is Note || e is Chord || e is Rest || e is Tuplet) return;
      if (e is Space) {
        if (_padding.contains(e)) {
          list.removeAt(i);
          continue;
        }
        return;
      }
    }
  }

  void _convert(
    List<_Item> items,
    List<_Placed> out,
    _StaffCtx staff,
    int staffIndex,
    int k,
    _VoiceCtx voice,
    Map<_VoiceCtx, (List<_Placed>, int, OctaveType, int)> ottavas,
    List<int> openVolta,
    List<Pitch>? tuning, {
    bool top = true,
  }) {
    final sorted = [...items]..sort(_order);
    // A voice that starts after the bar does, or pauses, waits in spaces.
    var cursor = top ? starts[k] : null;
    for (final item in sorted) {
      if (cursor != null && _timed(item) && item.time > cursor) {
        for (final piece in _pieces(item.time - cursor)) {
          out.add((cursor!, Space(duration: piece)));
          cursor = cursor + lyDurationValue(piece);
        }
      }
      if (cursor != null && _timed(item)) {
        final end = item.time + item.length;
        if (end > cursor) cursor = end;
      }
      switch (item.kind) {
        case 'bar':
          break;
        case 'element':
          final e = item.data as MusicalElement;
          if (e is VoltaBracket) {
            openVolta
              ..clear()
              ..add(e.number);
          }
          out.add((item.time, e));
        case 'voltaStopCmd':
          // A stop with no ending open (`(volta #f)` before a new start)
          // marks nothing.
          if (openVolta.isEmpty) continue;
          final n = openVolta.first;
          openVolta.clear();
          out.add((
            item.time,
            VoltaBracket(number: n, length: 0, hasOpenEnd: false),
          ));
        case 'ottava':
          final n = item.data as int;
          final open = ottavas.remove(voice);
          if (open != null) {
            final (list, i, type, from) = open;
            list[i] = (
              list[i].$1,
              OctaveMark(type: type, startMeasure: from, endMeasure: k),
            );
          }
          if (n != 0) {
            final type = switch (n) {
              1 => OctaveType.va8,
              -1 => OctaveType.vb8,
              2 => OctaveType.va15,
              -2 => OctaveType.vb15,
              > 0 => OctaveType.va22,
              _ => OctaveType.vb22,
            };
            out.add((
              item.time,
              OctaveMark(type: type, startMeasure: k, endMeasure: k),
            ));
            ottavas[voice] = (out, out.length - 1, type, k);
          }
        case 'tuplet':
          final inner = <_Placed>[];
          _convert(
            item.children ?? const [],
            inner,
            staff,
            staffIndex,
            k,
            voice,
            ottavas,
            openVolta,
            tuning,
            top: false,
          );
          if (inner.isEmpty) continue;
          out.add((
            item.time,
            Tuplet(
              actualNotes: item.actual,
              normalNotes: item.normal,
              elements: [for (final x in inner) x.$2],
            ),
          ));
        case 'skip':
          final dur = item.data as _Dur;
          if (item.length.isZero) continue;
          if (item.multiplied) {
            for (final piece in _pieces(item.length)) {
              final s = Space(duration: piece);
              _padding.add(s);
              out.add((item.time, s));
            }
          } else {
            _place(
              out,
              item.time,
              Space(duration: MusicDuration(dur.type, dots: dur.dots)),
              dur,
            );
          }
        case 'rest':
          final (dur, ornaments) = item.data as (_Dur, List<Ornament>);
          final d = MusicDuration(dur.type, dots: dur.dots);
          _place(out, item.time, Rest(duration: d, ornaments: ornaments), dur);
        case 'mmrest':
          final (dur, ornaments) = item.data as (_Dur, List<Ornament>);
          final base = MusicDuration(dur.type, dots: dur.dots);
          final own = lyDurationValue(base);
          final d = item.length == own
              ? base
              : (item.multiplied || dur.type == DurationType.whole
                    ? const MusicDuration(DurationType.whole)
                    : lyDurationFor(item.length) ??
                          const MusicDuration(DurationType.whole));
          out.add((item.time, Rest(duration: d, ornaments: ornaments)));
        case 'note':
        case 'chord':
          final data = item.data as _NoteData;
          final element = _noteElement(data, staffIndex, tuning);
          _place(out, item.time, element, data.dur);
      }
    }
  }

  /// Adds [e], wrapped in a tuplet when its multiplier is no plain value.
  void _place(List<_Placed> out, LyFraction time, MusicalElement e, _Dur dur) {
    if (dur.factor == LyFraction.one) {
      out.add((time, e));
      return;
    }
    final f = dur.factor;
    out.add((
      time,
      Tuplet(
        actualNotes: f.denominator,
        normalNotes: f.numerator,
        elements: [e],
      ),
    ));
  }

  List<MusicDuration> _pieces(LyFraction length) {
    final out = <MusicDuration>[];
    var rest = length;
    while (rest.isPositive && out.length < 64) {
      MusicDuration? pick;
      for (final type in DurationType.values) {
        if (lyTypeValue(type) <= rest) {
          pick = MusicDuration(type);
          break;
        }
      }
      if (pick == null) break;
      out.add(pick);
      rest = rest - lyTypeValue(pick.type);
    }
    return out;
  }

  MusicalElement _noteElement(
    _NoteData d,
    int staffIndex,
    List<Pitch>? tuning,
  ) {
    final duration = MusicDuration(d.dur.type, dots: d.dur.dots);
    var cross = 0;
    if (d.crossId != null) {
      final target = staves.indexWhere((s) => s.id == d.crossId);
      if (target >= 0) cross = target - staffIndex;
    }
    // A note that ends one tie and starts the next reads as a start, as a
    // MusicXML <tie type="start"> after a stop does.
    TieType? tie(_PitchData pd) => pd.tie
        ? TieType.start
        : pd.tieEnd
        ? TieType.end
        : null;
    final strings = tuning == null
        ? null
        : ([...tuning]..sort((a, c) => c.midiNumber.compareTo(a.midiNumber)));
    int? fret(_PitchData pd) {
      final s = pd.string;
      if (s == null || strings == null || s < 1 || s > strings.length) {
        return null;
      }
      final f = pd.pitch.midiNumber - strings[s - 1].midiNumber;
      return f < 0 ? null : f;
    }

    Note note(_PitchData pd, {required bool head}) => Note(
      pitch: pd.pitch,
      duration: duration,
      beam: head ? d.beamHint : null,
      articulations: [if (!d.isChord) ...d.articulations, ...pd.articulations],
      tie: tie(pd),
      slur: head ? d.slurs.lastOrNull?.type : null,
      slurs: head ? d.slurs : const [],
      ornaments: [if (!d.isChord) ...d.ornaments, ...pd.ornaments],
      voice: d.voice,
      tremoloStrokes: d.tremolo,
      isGraceNote: d.grace,
      syllables: head && d.syllables.isNotEmpty ? d.syllables : null,
      accidentalParenthesis: pd.cautionary
          ? AccidentalParenthesis.parentheses
          : AccidentalParenthesis.none,
      crossStaffMove: cross,
      tabString: pd.string,
      tabFret: fret(pd),
    );

    if (!d.isChord) return note(d.pitches.first, head: true);
    final notes = [
      for (var i = 0; i < d.pitches.length; i++)
        note(d.pitches[i], head: i == 0),
    ];
    return Chord(
      notes: notes,
      duration: duration,
      articulations: d.articulations,
      tie: notes.first.tie,
      slur: notes.first.slur,
      beam: d.beamHint,
      ornaments: d.ornaments,
      voice: d.voice,
    );
  }
}
