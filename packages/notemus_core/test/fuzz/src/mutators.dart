// Deterministic mutations of a seed document.
//
// Every mutator takes the document and a seeded Random, so a (seed, iteration)
// pair always reproduces the same input. Text mutators work on any of the text
// formats; the JSON ones parse the document first and fall back to the text
// mutators when it does not parse.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'targets.dart';

typedef TextMutator = String Function(String doc, math.Random r);

T pick<T>(math.Random r, List<T> items) => items[r.nextInt(items.length)];

/// Numbers that break arithmetic: zero, negatives, overflow, NaN, fractions.
const List<String> extremeNumbers = <String>[
  '0',
  '-0',
  '-1',
  '1',
  '2',
  '3',
  '7',
  '-2147483648',
  '2147483647',
  '4294967296',
  '9223372036854775807',
  '-9223372036854775808',
  '99999999999999999999999',
  '1e308',
  '-1e308',
  '1e-308',
  'NaN',
  'Infinity',
  '-Infinity',
  '0.5',
  '1.5',
  '-0.25',
  '1/3',
  '0x10',
  '',
  ' ',
  '+5',
  '1e9',
  '65536',
  '1024',
];

/// Strings that break decoding and text handling.
const List<String> hostileStrings = <String>[
  '\u0000',
  '\uFFFE',
  '\uFFFF',
  '\uD800',
  '\uDFFF',
  '\u202E',
  '&#0;',
  '&#x110000;',
  '&#xD800;',
  '&#99999999999999999999;',
  '&#x;',
  '&#;',
  '&amp;&lt;&gt;',
  '&undefined;',
  ']]>',
  '<![CDATA[x]]>',
  '<!-- c -->',
  '<?pi x?>',
  '%%',
  '(',
  ')',
  '\r\n',
  '\t',
];

final RegExp _openTag = RegExp(r'<([A-Za-z][\w:.-]*)');
final RegExp _attribute = RegExp(r'([\w:.-]+)="([^"]*)"');
final RegExp _number = RegExp(r'-?\d+(\.\d+)?');
final RegExp _textNode = RegExp(r'>([^<>]+)<');

/// Tag names, attribute names and attribute values harvested from the seed
/// corpus, used to insert plausible markup.
class Dictionary {
  final Set<String> tags = <String>{};
  final Set<String> attributes = <String>{};
  final Set<String> values = <String>{};

  void harvest(String doc) {
    for (final m in _openTag.allMatches(doc)) {
      tags.add(m.group(1)!);
    }
    for (final m in _attribute.allMatches(doc)) {
      attributes.add(m.group(1)!);
      if (m.group(2)!.length < 24) values.add(m.group(2)!);
    }
    for (final m in _textNode.allMatches(doc)) {
      final text = m.group(1)!.trim();
      if (text.isNotEmpty && text.length < 24) values.add(text);
    }
  }

  late final List<String> tagList = tags.toList()..sort();
  late final List<String> attributeList = attributes.toList()..sort();
  late final List<String> valueList = values.toList()..sort();
}

/// Bounds of one element `<tag ...>...</tag>` (or `<tag/>`), found naively.
({int start, int end})? _randomElement(String doc, math.Random r) {
  final opens = _openTag.allMatches(doc).toList();
  if (opens.isEmpty) return null;
  final open = opens[r.nextInt(opens.length)];
  final name = open.group(1)!;
  final tagEnd = doc.indexOf('>', open.start);
  if (tagEnd < 0) return null;
  if (doc[tagEnd - 1] == '/') return (start: open.start, end: tagEnd + 1);
  // Find the matching close, counting nested opens of the same name.
  var depth = 1;
  var i = tagEnd + 1;
  final opener = '<$name';
  final closer = '</$name>';
  while (i < doc.length) {
    final nextOpen = doc.indexOf(opener, i);
    final nextClose = doc.indexOf(closer, i);
    if (nextClose < 0) return null;
    if (nextOpen >= 0 && nextOpen < nextClose) {
      final end = doc.indexOf('>', nextOpen);
      if (end > 0 && doc[end - 1] != '/') depth++;
      i = nextOpen + opener.length;
      continue;
    }
    depth--;
    i = nextClose + closer.length;
    if (depth == 0) return (start: open.start, end: i);
  }
  return null;
}

String _replaceRange(String s, int start, int end, String with_) =>
    s.substring(0, start) + with_ + s.substring(end);

/// Mutators that make sense for any text format (XML, JSON, GABC).
List<TextMutator> textMutators(Dictionary dict, List<String> sameKindSeeds) =>
    <TextMutator>[
      // Truncation.
      (s, r) => s.isEmpty ? s : s.substring(0, r.nextInt(s.length)),
      // Delete a random span.
      (s, r) {
        if (s.isEmpty) return s;
        final a = r.nextInt(s.length);
        final b = math.min(s.length, a + 1 + r.nextInt(64));
        return _replaceRange(s, a, b, '');
      },
      // Duplicate a random span in place.
      (s, r) {
        if (s.isEmpty) return s;
        final a = r.nextInt(s.length);
        final b = math.min(s.length, a + 1 + r.nextInt(128));
        final chunk = s.substring(a, b);
        return _replaceRange(s, a, b, chunk * (2 + r.nextInt(3)));
      },
      // Replace a number with an extreme value.
      (s, r) {
        final numbers = _number.allMatches(s).toList();
        if (numbers.isEmpty) return s;
        final m = numbers[r.nextInt(numbers.length)];
        return _replaceRange(s, m.start, m.end, pick(r, extremeNumbers));
      },
      // Replace every occurrence of one number (keeps a document consistent,
      // e.g. all durations or all divisions at once).
      (s, r) {
        final numbers = _number.allMatches(s).toList();
        if (numbers.isEmpty) return s;
        final m = numbers[r.nextInt(numbers.length)].group(0)!;
        return s.replaceAll(
          RegExp('(?<![\\w.])${RegExp.escape(m)}(?![\\w.])'),
          pick(r, extremeNumbers),
        );
      },
      // Insert a hostile string.
      (s, r) {
        final at = s.isEmpty ? 0 : r.nextInt(s.length);
        return _replaceRange(s, at, at, pick(r, hostileStrings));
      },
      // Splice a chunk of another seed of the same kind.
      (s, r) {
        if (sameKindSeeds.isEmpty || s.isEmpty) return s;
        final other = pick(r, sameKindSeeds);
        if (other.isEmpty) return s;
        final a = r.nextInt(other.length);
        final b = math.min(other.length, a + 1 + r.nextInt(400));
        final at = r.nextInt(s.length);
        return _replaceRange(s, at, at, other.substring(a, b));
      },
      // Flip one character.
      (s, r) {
        if (s.isEmpty) return s;
        final at = r.nextInt(s.length);
        return _replaceRange(
          s,
          at,
          at + 1,
          String.fromCharCode(32 + r.nextInt(95)),
        );
      },
    ];

/// Mutators that understand XML markup.
List<TextMutator> xmlMutators(Dictionary dict) => <TextMutator>[
  // Delete a whole element.
  (s, r) {
    final e = _randomElement(s, r);
    return e == null ? s : _replaceRange(s, e.start, e.end, '');
  },
  // Duplicate an element, possibly many times.
  (s, r) {
    final e = _randomElement(s, r);
    if (e == null) return s;
    final copies = r.nextInt(4) == 0 ? 50 + r.nextInt(200) : 1;
    return _replaceRange(s, e.end, e.end, s.substring(e.start, e.end) * copies);
  },
  // Move an element somewhere else.
  (s, r) {
    final e = _randomElement(s, r);
    if (e == null) return s;
    final element = s.substring(e.start, e.end);
    final rest = _replaceRange(s, e.start, e.end, '');
    final tags = _openTag.allMatches(rest).toList();
    if (tags.isEmpty) return rest;
    final at = tags[r.nextInt(tags.length)].start;
    return _replaceRange(rest, at, at, element);
  },
  // Swap the values of two attributes.
  (s, r) {
    final attrs = _attribute.allMatches(s).toList();
    if (attrs.length < 2) return s;
    final a = attrs[r.nextInt(attrs.length)];
    final b = attrs[r.nextInt(attrs.length)];
    if (a.start == b.start) return s;
    final first = a.start < b.start ? a : b;
    final second = a.start < b.start ? b : a;
    if (first.end > second.start) return s;
    return '${s.substring(0, first.start)}'
        '${first.group(1)}="${second.group(2)}"'
        '${s.substring(first.end, second.start)}'
        '${second.group(1)}="${first.group(2)}"'
        '${s.substring(second.end)}';
  },
  // Replace an attribute value with a dictionary value or an extreme number.
  (s, r) {
    final attrs = _attribute.allMatches(s).toList();
    if (attrs.isEmpty) return s;
    final a = attrs[r.nextInt(attrs.length)];
    final value = r.nextBool()
        ? pick(r, dict.valueList)
        : pick(r, extremeNumbers);
    return _replaceRange(s, a.start, a.end, '${a.group(1)}="$value"');
  },
  // Replace a text node.
  (s, r) {
    final texts = _textNode.allMatches(s).toList();
    if (texts.isEmpty) return s;
    final t = texts[r.nextInt(texts.length)];
    final value = switch (r.nextInt(3)) {
      0 => pick(r, dict.valueList),
      1 => pick(r, extremeNumbers),
      _ => pick(r, hostileStrings),
    };
    return _replaceRange(s, t.start + 1, t.end - 1, value);
  },
  // Insert a dictionary tag (open, close, or empty) at a tag boundary.
  (s, r) {
    final tags = _openTag.allMatches(s).toList();
    if (tags.isEmpty || dict.tagList.isEmpty) return s;
    final at = tags[r.nextInt(tags.length)].start;
    final name = pick(r, dict.tagList);
    final attr = dict.attributeList.isEmpty || r.nextBool()
        ? ''
        : ' ${pick(r, dict.attributeList)}="${pick(r, extremeNumbers)}"';
    final markup = switch (r.nextInt(4)) {
      0 => '<$name$attr>',
      1 => '</$name>',
      2 => '<$name$attr/>',
      _ => '<$name$attr>${pick(r, extremeNumbers)}</$name>',
    };
    return _replaceRange(s, at, at, markup);
  },
  // Add a dictionary attribute to an element.
  (s, r) {
    final tags = _openTag.allMatches(s).toList();
    if (tags.isEmpty || dict.attributeList.isEmpty) return s;
    final t = tags[r.nextInt(tags.length)];
    final value = r.nextBool()
        ? pick(r, dict.valueList)
        : pick(r, extremeNumbers);
    return _replaceRange(
      s,
      t.end,
      t.end,
      ' ${pick(r, dict.attributeList)}="$value"',
    );
  },
  // Rename a tag (open and close alike).
  (s, r) {
    final tags = _openTag.allMatches(s).toList();
    if (tags.isEmpty || dict.tagList.isEmpty) return s;
    final name = tags[r.nextInt(tags.length)].group(1)!;
    final other = pick(r, dict.tagList);
    return s
        .replaceAll('<$name>', '<$other>')
        .replaceAll('<$name ', '<$other ')
        .replaceAll('<$name/', '<$other/')
        .replaceAll('</$name>', '</$other>');
  },
  // Deep nesting: wrap an element in many copies of a container.
  (s, r) {
    final e = _randomElement(s, r);
    if (e == null || dict.tagList.isEmpty) return s;
    final name = pick(r, dict.tagList);
    final depth = pick(r, <int>[64, 500, 3000, 20000]);
    return _replaceRange(
      s,
      e.start,
      e.end,
      '<$name>' * depth + s.substring(e.start, e.end) + '</$name>' * depth,
    );
  },
  // Entity attacks: billion laughs, external entities, parameter entities.
  (s, r) => injectEntities(s, r),
  // Strip the declaration or the namespace.
  (s, r) => s
      .replaceFirst(RegExp(r'<\?xml[^>]*\?>'), '')
      .replaceFirst(RegExp(r' xmlns="[^"]*"'), ''),
];

/// Prepends a hostile DOCTYPE and references its entities from the body.
String injectEntities(String s, math.Random r) {
  final root = _openTag.firstMatch(
    s.replaceFirst(RegExp(r'<\?xml[^>]*\?>'), ''),
  );
  final rootName = root?.group(1) ?? 'x';
  final body = s
      .replaceFirst(RegExp(r'<\?xml[^>]*\?>'), '')
      .replaceFirst(RegExp(r'<!DOCTYPE[^>]*>'), '');
  final dtd = StringBuffer();
  final String reference;
  switch (r.nextInt(4)) {
    case 0:
      dtd.write('<!ENTITY lol0 "lollollollollollollollollollol">');
      for (var i = 1; i <= 9; i++) {
        dtd.write('<!ENTITY lol$i "${'&lol${i - 1};' * 10}">');
      }
      reference = '&lol9;';
    case 1:
      dtd.write('<!ENTITY xxe SYSTEM "file:///etc/passwd">');
      reference = '&xxe;';
    case 2:
      dtd.write('<!ENTITY xxe SYSTEM "http://127.0.0.1:9/fuzz">');
      reference = '&xxe;';
    default:
      dtd.write(
        '<!ENTITY % p SYSTEM "http://127.0.0.1:9/p.dtd"> %p; '
        '<!ENTITY q "&q;">',
      );
      reference = '&q;';
  }
  final texts = _textNode.allMatches(body).toList();
  var withRef = body;
  if (texts.isNotEmpty) {
    final t = texts[r.nextInt(texts.length)];
    withRef = _replaceRange(body, t.start + 1, t.end - 1, reference);
  }
  return '<?xml version="1.0"?>\n<!DOCTYPE $rootName [$dtd]>\n$withRef';
}

/// Mutators that work on the parsed JSON tree.
List<TextMutator> jsonMutators() => <TextMutator>[
  (s, r) => _mutateJsonTree(s, r, _replaceValue),
  (s, r) => _mutateJsonTree(s, r, _deleteKey),
  (s, r) => _mutateJsonTree(s, r, _duplicateItem),
  (s, r) => _mutateJsonTree(s, r, _swapType),
  // Deep nesting.
  (s, r) {
    final depth = pick(r, <int>[64, 1000, 10000, 100000]);
    final open = r.nextBool() ? '[' : '{"elements":';
    final close = open == '[' ? ']' : '}';
    if (s.isEmpty) return open * depth + close * depth;
    final at = r.nextInt(s.length);
    return _replaceRange(s, at, at, '${open * depth}1${close * depth}');
  },
];

String _mutateJsonTree(
  String s,
  math.Random r,
  Object? Function(Object? node, math.Random r) mutate,
) {
  Object? tree;
  try {
    tree = jsonDecode(s);
  } on FormatException {
    return s;
  }
  // Collect every container, then mutate one of its children. The walk is
  // iterative (pre-order, as the recursive one was): a mutated document can
  // nest thousands of levels deep, which the importers refuse by
  // ImportLimits.maxNestingDepth but a recursive walk here overflowed the
  // harness's own stack first.
  // jsonEncode below recurses too, so a tree deeper than any importer reads
  // is returned unmutated.
  final containers = <Object>[];
  final pending = <(Object?, int)>[(tree, 0)];
  while (pending.isNotEmpty) {
    final (node, depth) = pending.removeLast();
    if (depth > 1000) return s;
    if (node is Map<String, dynamic>) {
      containers.add(node);
      pending.addAll([for (final v in node.values) (v, depth + 1)].reversed);
    } else if (node is List<dynamic>) {
      containers.add(node);
      pending.addAll([for (final v in node) (v, depth + 1)].reversed);
    }
  }
  // A number like 1e999 decodes to Infinity, which jsonEncode refuses: keep
  // the input as it was rather than fail the campaign on its own mutator.
  String encode(Object? value) {
    try {
      return jsonEncode(value);
    } on JsonUnsupportedObjectError {
      return s;
    } on StackOverflowError {
      return s; // the encoder recurses; a very deep tree stays as it was
    }
  }

  if (containers.isEmpty) {
    final result = mutate(tree, r);
    if (identical(result, _delete)) return '';
    if (result is _Duplicate) {
      return encode(List<dynamic>.filled(result.times, result.item));
    }
    return encode(result);
  }
  final container = pick(r, containers);
  if (container is Map<String, dynamic> && container.isNotEmpty) {
    final key = pick(r, container.keys.toList());
    final result = mutate(container[key], r);
    if (identical(result, _delete)) {
      container.remove(key);
    } else if (result is _Duplicate) {
      container[key] = List<dynamic>.filled(result.times, result.item);
    } else {
      container[key] = result;
    }
  } else if (container is List<dynamic> && container.isNotEmpty) {
    final index = r.nextInt(container.length);
    final result = mutate(container[index], r);
    if (identical(result, _delete)) {
      container.removeAt(index);
    } else if (result is _Duplicate) {
      container.insertAll(
        index,
        List<dynamic>.filled(result.times, result.item),
      );
    } else {
      container[index] = result;
    }
  }
  return encode(tree);
}

const Object _delete = Object();

class _Duplicate {
  _Duplicate(this.item, this.times);
  final Object? item;
  final int times;
}

const List<Object?> _jsonExtremes = <Object?>[
  null,
  true,
  false,
  0,
  -1,
  1,
  -2147483648,
  9223372036854775807,
  -9223372036854775808,
  1e308,
  -1e308,
  0.5,
  1.5,
  '',
  'NaN',
  'Infinity',
  '-1',
  'abc',
  'quarter',
  'C',
  'H',
  '\u0000',
  '\uD800',
  <Object?>[],
  <String, Object?>{},
];

Object? _replaceValue(Object? node, math.Random r) => pick(r, _jsonExtremes);

Object? _deleteKey(Object? node, math.Random r) => _delete;

Object? _duplicateItem(Object? node, math.Random r) =>
    _Duplicate(node, pick(r, <int>[1, 2, 50, 1000]));

Object? _swapType(Object? node, math.Random r) => switch (node) {
  final String s => r.nextBool() ? int.tryParse(s) ?? s.length : <Object?>[s],
  final num n => r.nextBool() ? '$n' : <String, Object?>{'value': n},
  final List<dynamic> l => <String, Object?>{'items': l},
  final Map<String, dynamic> m => m.values.toList(),
  _ => pick(r, _jsonExtremes),
};

/// ABC-specific mutations: music tokens, fields, extreme numbers.
List<TextMutator> abcMutators() => <TextMutator>[
  // Insert a burst of music tokens.
  (s, r) {
    final at = s.isEmpty ? 0 : r.nextInt(s.length);
    const tokens = <String>[
      'a',
      'B,',
      "c'",
      '^f',
      '__e',
      '=g',
      '^/a',
      'z',
      'x',
      'y',
      'Z',
      'X3',
      '2',
      '/',
      '//',
      '3/2',
      '>',
      '<<',
      '-',
      '(',
      ')',
      '(3',
      '(5:4:7',
      '{',
      '{/',
      '}',
      '[',
      ']',
      '[CEG]',
      '|',
      '||',
      '|]',
      '[|',
      '|:',
      ':|',
      '::',
      '|1',
      ':|2',
      '[2',
      '&',
      r'$',
      '\\',
      '!trill!',
      '!p!',
      '!<(!',
      '!xstaff+1!',
      '+fermata+',
      '"G7"',
      '"^text"',
      '.',
      '~',
      'H',
      'T',
      'u',
      '[K:Bb]',
      '[M:3/4]',
      '[L:1/16]',
      '[Q:1/4=90]',
      '[V:2]',
      '[I:setbarnb 9]',
      '[P:A]',
      ' ',
      '\n',
      '\nw:la-la_ * | ~\n',
    ];
    final b = StringBuffer();
    for (var i = 0, n = 1 + r.nextInt(16); i < n; i++) {
      b.write(tokens[r.nextInt(tokens.length)]);
    }
    return _replaceRange(s, at, at, b.toString());
  },
  // Insert a field line.
  (s, r) {
    final lines = s.split('\n');
    final at = lines.isEmpty ? 0 : r.nextInt(lines.length + 1);
    lines.insert(
      at.clamp(0, lines.length),
      pick(r, <String>[
        'X:${r.nextInt(5)}',
        'K:${pick(r, ['C', 'F#m', 'Bbdor', 'none', 'HP', 'Hp', 'D exp ^c', 'Q', 'clef=bass middle=d', 'G octave=9'])}',
        'M:${pick(r, ['C', 'C|', 'none', '0/0', '9999/1', '3+2/8', '1/1024', '(2+2)/4'])}',
        'L:${pick(r, ['1/8', '0/1', '1/9999', '3/7', 'x'])}',
        'Q:${pick(r, ['1/4=120', '"x"', '0', '99999', '1/0=1', 'C=60'])}',
        'V:${pick(r, ['1', '2 clef=bass', 'A name="a\\nb"', 'Z transpose=99'])}',
        '%%score ${pick(r, ['(1 2)', '{1 | 2}', '[1 (2 3)] 4', '(((', '}'])}',
        'w:${pick(r, ['a-b c', '_ _ _', '* | *', '\\- ~ -- x'])}',
        'U:${pick(r, ['W=!trill!', 'h=+p+', '~=!none!'])}',
        'I:linebreak ${pick(r, [r'$', '<none>', '<EOL>'])}',
        '%%notemus-voice 1 ${r.nextInt(2000)}',
        '%%notemus-group ${r.nextInt(3)} name="g" bracket=line',
        '+:more',
      ]),
    );
    return lines.join('\n');
  },
  // An extreme number after a note or in a tuplet.
  (s, r) {
    final at = s.isEmpty ? 0 : r.nextInt(s.length);
    final n = pick(r, <String>['0', '999999999', '4096', '-1', '65']);
    return _replaceRange(
      s,
      at,
      at,
      pick(r, <String>[
        'a$n',
        '($n',
        '(3:$n:$n',
        'Z$n',
        'a/$n',
        '[I:setbarnb $n]',
      ]),
    );
  },
];

/// GABC-specific mutations: note alphabet, clefs, brackets.
List<TextMutator> gabcMutators() => <TextMutator>[
  (s, r) {
    final at = s.isEmpty ? 0 : r.nextInt(s.length);
    const alphabet =
        'abcdefghijklmABCDEFGHIJKLMvwosVWOS~<>._\'xy#@/!,;:`|'
        'zZr-[]{}0123456789%';
    final noteCount = 1 + r.nextInt(12);
    final notes = StringBuffer();
    for (var i = 0; i < noteCount; i++) {
      notes.write(alphabet[r.nextInt(alphabet.length)]);
    }
    return _replaceRange(s, at, at, 'x(${notes.toString()})');
  },
  (s, r) {
    final at = s.isEmpty ? 0 : r.nextInt(s.length);
    final clef = pick(r, <String>[
      'c1',
      'c4',
      'f3',
      'cb3',
      'fb2',
      'c9',
      'c0',
      'c-1',
      'c',
      'f',
      'c3@c1',
      'cb',
      'c99999999999999999999',
    ]);
    return _replaceRange(s, at, at, '($clef)');
  },
  // Unbalance the brackets.
  (s, r) => s.replaceFirst(pick(r, <String>['(', ')', '[', ']', '<', '>']), ''),
  // A very long neume.
  (s, r) => '$s x(${'gh' * pick(r, <int>[100, 5000, 50000])})',
  // Many lines of header.
  (s, r) => '${'k: v;\n' * pick(r, <int>[10, 10000])}%%\n$s',
];

/// Builds an `.mxl` archive: `META-INF/container.xml` naming [scorePath], and
/// the score itself.
Uint8List buildMxl(
  String score, {
  String scorePath = 'score.musicxml',
  String? container,
  bool compress = true,
  List<ArchiveFile> extra = const <ArchiveFile>[],
}) {
  final archive = Archive()
    ..add(
      ArchiveFile.string(
        'META-INF/container.xml',
        container ??
            '<?xml version="1.0" encoding="UTF-8"?>'
                '<container><rootfiles><rootfile full-path="$scorePath" '
                'media-type="application/vnd.recordare.musicxml+xml"/>'
                '</rootfiles></container>',
      ),
    )
    ..add(ArchiveFile.string(scorePath, score));
  for (final file in extra) {
    archive.add(file);
  }
  if (!compress) {
    for (final file in archive) {
      file.compression = CompressionType.none;
    }
  }
  return ZipEncoder().encodeBytes(archive);
}

/// Byte-level mutations of an `.mxl` (or plain MusicXML bytes).
Uint8List mutateBytes(Uint8List bytes, math.Random r) {
  final out = Uint8List.fromList(bytes);
  if (out.isEmpty) return out;
  switch (r.nextInt(6)) {
    case 0: // flip bytes
      for (var i = 0, n = 1 + r.nextInt(8); i < n; i++) {
        out[r.nextInt(out.length)] = r.nextInt(256);
      }
      return out;
    case 1: // truncate
      return Uint8List.sublistView(out, 0, r.nextInt(out.length));
    case 2: // overwrite a 4-byte field with an extreme value (sizes, offsets)
      final at = r.nextInt(math.max(1, out.length - 4));
      final value = pick(r, <int>[0, 0xFFFFFFFF, 0x7FFFFFFF, 0x80000000, 1]);
      for (var k = 0; k < 4 && at + k < out.length; k++) {
        out[at + k] = (value >> (8 * k)) & 0xFF;
      }
      return out;
    case 3: // overwrite a 2-byte field (counts, name lengths, methods)
      final at = r.nextInt(math.max(1, out.length - 2));
      final value = pick(r, <int>[0, 0xFFFF, 0x7FFF, 8, 12, 99]);
      out[at] = value & 0xFF;
      if (at + 1 < out.length) out[at + 1] = value >> 8;
      return out;
    case 4: // invalid UTF-8 sequences
      final at = r.nextInt(out.length);
      final junk = pick(r, <List<int>>[
        <int>[0xC0, 0x80],
        <int>[0xED, 0xA0, 0x80],
        <int>[0xF8, 0x88, 0x80, 0x80, 0x80],
        <int>[0xFF],
        <int>[0xE2, 0x82],
        <int>[0xFE, 0xFF],
        <int>[0xFF, 0xFE, 0x41],
      ]);
      return Uint8List.fromList(<int>[
        ...out.sublist(0, at),
        ...junk,
        ...out.sublist(at),
      ]);
    default: // duplicate a slice
      final a = r.nextInt(out.length);
      final b = math.min(out.length, a + 1 + r.nextInt(256));
      return Uint8List.fromList(<int>[
        ...out.sublist(0, b),
        ...out.sublist(a, b),
        ...out.sublist(b),
      ]);
  }
}

/// Encodes text for a byte target, sometimes as UTF-16 with a byte-order mark.
Uint8List textToBytes(String text, math.Random r) {
  switch (r.nextInt(5)) {
    case 0:
      final units = text.codeUnits;
      final out = BytesBuilder()..add(<int>[0xFF, 0xFE]);
      for (final u in units) {
        out.add(<int>[u & 0xFF, u >> 8]);
      }
      if (r.nextBool()) out.addByte(0x41); // odd length
      return out.toBytes();
    case 1:
      return Uint8List.fromList(<int>[0xEF, 0xBB, 0xBF, ...utf8.encode(text)]);
    default:
      return Uint8List.fromList(utf8.encode(text));
  }
}

/// Picks and stacks 1..[maxStack] mutators for [kind].
String mutateText(
  String doc,
  InputKind kind,
  math.Random r,
  Dictionary dict,
  List<String> sameKindSeeds, {
  int maxStack = 3,
}) {
  final pool = <TextMutator>[
    ...textMutators(dict, sameKindSeeds),
    if (kind.isXml) ...xmlMutators(dict),
    if (kind.isXml) ...xmlMutators(dict),
    if (kind == InputKind.json || kind == InputKind.simpleJson)
      ...jsonMutators(),
    if (kind == InputKind.json || kind == InputKind.simpleJson)
      ...jsonMutators(),
    if (kind == InputKind.gabc) ...gabcMutators(),
    if (kind == InputKind.gabc) ...gabcMutators(),
    if (kind == InputKind.abc) ...abcMutators(),
    if (kind == InputKind.abc) ...abcMutators(),
    if (kind == InputKind.kern) ...kernMutators(),
    if (kind == InputKind.kern) ...kernMutators(),
    if (kind == InputKind.lilyPond) ...lilyPondMutators(),
    if (kind == InputKind.lilyPond) ...lilyPondMutators(),
  ];
  var out = doc;
  final stack = 1 + r.nextInt(maxStack);
  for (var i = 0; i < stack; i++) {
    out = pick(r, pool)(out, r);
    // Keep inputs within a size the harness can afford.
    if (out.length > 4 * 1024 * 1024) {
      out = out.substring(0, 4 * 1024 * 1024);
    }
  }
  return out;
}

/// Humdrum mutators: whole records of manipulators, fields added or dropped,
/// tabs turned into spaces, durations pushed to the edge.
List<TextMutator> kernMutators() => <TextMutator>[
  (s, r) {
    // Insert a record of spine manipulators of a random width.
    final lines = s.split('\n');
    final at = r.nextInt(lines.length + 1);
    final width = 1 + r.nextInt(6);
    final record = [
      for (var i = 0; i < width; i++)
        pick(r, <String>['*^', '*v', '*x', '*+', '*-', '*', '**kern']),
    ].join('\t');
    lines.insert(at, record);
    return lines.join('\n');
  },
  (s, r) {
    // Drop or duplicate one field of one record.
    final lines = s.split('\n');
    if (lines.isEmpty) return s;
    final i = r.nextInt(lines.length);
    final fields = lines[i].split('\t');
    final f = r.nextInt(fields.length);
    if (r.nextBool() && fields.length > 1) {
      fields.removeAt(f);
    } else {
      fields.insert(f, fields[f]);
    }
    lines[i] = fields.join('\t');
    return lines.join('\n');
  },
  (s, r) {
    // A run of splits (spine explosion) or joins.
    final op = r.nextBool() ? '*^' : '*v';
    final lines = s.split('\n');
    final at = r.nextInt(lines.length + 1);
    final width = lines.isEmpty ? 1 : lines.last.split('\t').length;
    for (var k = 0, n = 1 + r.nextInt(8); k < n; k++) {
      lines.insert(at, List.filled(width, op).join('\t'));
    }
    return lines.join('\n');
  },
  (s, r) {
    // Push a duration or a pitch to the edge.
    final m = RegExp(r'\d+').allMatches(s).toList();
    if (m.isEmpty) return s;
    final hit = pick(r, m);
    return _replaceRange(
      s,
      hit.start,
      hit.end,
      pick(r, <String>[
        '0',
        '000',
        '99999999999999999999',
        '65536',
        '3%0',
        '1%9',
      ]),
    );
  },
  (s, r) => s.replaceAll('\t', r.nextBool() ? ' ' : '\t\t'),
];

/// LilyPond mutators: brackets opened or closed, commands and Scheme
/// dropped in, variables made to refer to themselves, numbers pushed to the
/// edge.
List<TextMutator> lilyPondMutators() => <TextMutator>[
  (s, r) {
    // Insert a bracket, a command or a construct anywhere.
    final at = s.isEmpty ? 0 : r.nextInt(s.length + 1);
    final token = pick(r, <String>[
      '{',
      '}',
      '<<',
      '>>',
      '<',
      '>',
      r'\\',
      '|',
      '~',
      '(',
      ')',
      '[',
      ']',
      r'\(',
      r'\)',
      r'\<',
      r'\!',
      r'\>',
      '#(',
      '#',
      r'$',
      '"',
      '%{',
      '%{notemus:',
      '%}',
      r'\relative',
      r'\transpose c d',
      r'\fixed c',
      r'\tuplet 3/2',
      r'\times 0/0',
      r'\grace',
      r'\repeat volta 2',
      r'\repeat unfold 99',
      r'\alternative',
      r'\new Staff',
      r'\new Voice',
      r'\context Voice = "a"',
      r'\lyricsto "a"',
      r'\addlyrics',
      r'\lyricmode',
      r'\chordmode',
      r'\figuremode',
      r'\partial 4',
      r'\time 0/4',
      r'\key c \minor',
      r'\clef foo',
      r'\bar ":|."',
      r'\include "x.ly"',
      r'\change Staff = "s9"',
      r'\set Timing.measureLength = #(ly:make-moment 0/1)',
      r'\set Score.repeatCommands = '
          "#'((volta #f))",
      'R1*99999',
      'q',
      's1*0',
      'c4*0',
      "c''",
      'c,,,,,,,,',
      r'\ottava #9',
      r'\markup {',
    ]);
    return _replaceRange(s, at, at, ' $token ');
  },
  (s, r) {
    // A variable that refers to itself or to a later one.
    final name = pick(r, <String>['music', 'a', 'b', 'x']);
    return '$name = { \\$name c4 \\$name }\n$s\n\\$name';
  },
  (s, r) {
    // Push a duration or a number to the edge.
    final m = RegExp(r'\d+').allMatches(s).toList();
    if (m.isEmpty) return s;
    final hit = pick(r, m);
    return _replaceRange(
      s,
      hit.start,
      hit.end,
      pick(r, <String>['0', '3', '1024', '4096', '99999999999', '1/0', '0/0']),
    );
  },
  (s, r) {
    // Nest a slice in more brackets.
    if (s.isEmpty) return s;
    final a = r.nextInt(s.length);
    final b = a + r.nextInt(s.length - a + 1);
    final open = pick(r, <String>['{', '<<', r'\relative {', r'\grace {']);
    final close = open == '<<' ? '>>' : '}';
    return '${s.substring(0, a)}$open ${s.substring(a, b)} $close${s.substring(b)}';
  },
];
