// The robustness contract shared by every importer in notemus_core.
//
// Every public import entry point (MusicXML text and `.mxl`, MEI, JSON, simple
// JSON, GABC) either returns a result or throws a [FormatException]: a plain
// one for a document it cannot read, an [ImportLimitException] for one that
// exceeds an [ImportLimits] bound, or a [NotationImportError] when the
// last-resort guard caught an internal error. Nothing else escapes: no
// RangeError, TypeError, null-check error, StateError or stack overflow.
//
// The guard is a safety net on top of real fixes, not a substitute for them.
// Every crash the fuzzers found was fixed in the importer itself (see
// test/fuzz/regressions/); the guard only exists so that a crash nobody has
// found yet still honours the contract. It is never silent:
// [ImportGuard.unexpectedErrors] counts what it caught and
// [ImportGuard.onUnexpectedError] reports it, so the test suites fail on it.

import 'package:xml/xml.dart';

/// Bounds on what an importer will read, so that a hostile document cannot
/// make it run for an unbounded time or allocate without bound.
///
/// The defaults sit far above what real scores need: a large orchestral
/// MusicXML file is a few MiB, has well under a hundred staves and nests about
/// ten elements deep. Exceeding a bound throws an [ImportLimitException].
class ImportLimits {
  const ImportLimits({
    this.maxInputLength = 64 * 1024 * 1024,
    this.maxNestingDepth = 512,
    this.maxStaves = 256,
    this.maxArchiveEntries = 1024,
    this.maxEntryBytes = 64 * 1024 * 1024,
    this.maxCompressionRatio = 200,
  });

  /// The limits every importer applies unless told otherwise.
  static const ImportLimits defaults = ImportLimits();

  /// Longest text document accepted, in UTF-16 code units (64 Mi). Also the
  /// largest `.mxl`/plain MusicXML input accepted by the bytes entry points.
  final int maxInputLength;

  /// Deepest element (XML) or container (JSON) nesting accepted. Real
  /// documents stay under 20; recursion over a deeper tree risks a stack
  /// overflow and is never needed.
  final int maxNestingDepth;

  /// Most staves one score (or one MusicXML part) may declare. Each staff
  /// costs a pass over its part, so an unbounded `<staves>` value multiplied
  /// the import time by whatever number the document asked for.
  final int maxStaves;

  /// Most entries a `.mxl` archive may hold.
  final int maxArchiveEntries;

  /// Largest uncompressed size of an archive entry that is read
  /// (`META-INF/container.xml` and the score), in bytes. Enforced while
  /// inflating, so an entry that lies about its size in the ZIP headers is
  /// stopped at the limit rather than after it has filled memory.
  final int maxEntryBytes;

  /// Highest uncompressed/compressed ratio accepted for an entry larger than
  /// 1 MiB. MusicXML compresses about 6:1 to 20:1; deflate peaks near
  /// 1032:1, which is what a zip bomb uses.
  final int maxCompressionRatio;
}

/// A document exceeded one of the [ImportLimits].
class ImportLimitException extends FormatException {
  ImportLimitException(this.limit, this.actual, this.maximum, String what)
    : super('$what: $actual exceeds the limit of $maximum ($limit).');

  /// Name of the [ImportLimits] field that was exceeded.
  final String limit;

  /// The value the document asked for (a lower bound when the importer
  /// stopped counting at the limit).
  final int actual;

  /// The limit in force.
  final int maximum;
}

/// The last-resort guard caught an internal error while importing.
///
/// This is always a bug in notemus_core, never a property of the document:
/// please report it with the input that caused it. [cause] and
/// [causeStackTrace] are the original error.
class NotationImportError extends FormatException {
  NotationImportError(this.format, this.cause, this.causeStackTrace)
    : super(
        'Internal error while importing $format '
        '(${cause.runtimeType}: $cause). This is a notemus_core bug; '
        'please report it with the document.',
      );

  /// The importer that failed, e.g. `MusicXML`.
  final String format;

  /// The error the importer threw.
  final Object cause;

  /// Where [cause] was thrown.
  final StackTrace causeStackTrace;
}

/// Observability of the last-resort guard.
abstract final class ImportGuard {
  /// How many unexpected errors the guard has converted into
  /// [NotationImportError] in this isolate. Test suites assert it stays 0.
  static int unexpectedErrors = 0;

  /// Called with every unexpected error before it is converted. Tests set it
  /// to fail loudly.
  static void Function(String format, Object error, StackTrace stack)?
  onUnexpectedError;

  /// When true, an unexpected error is rethrown unchanged instead of being
  /// converted. The fuzzers set this so a crash surfaces with its real type
  /// and stack, not as the guard's FormatException.
  static bool rethrowUnexpected = false;
}

/// Runs an importer [body], letting [FormatException]s through and turning
/// anything else into a [NotationImportError].
T guardImport<T>(String format, T Function() body) {
  try {
    return body();
  } on FormatException {
    rethrow;
  } catch (error, stack) {
    ImportGuard.unexpectedErrors++;
    ImportGuard.onUnexpectedError?.call(format, error, stack);
    if (ImportGuard.rethrowUnexpected) rethrow;
    throw NotationImportError(format, error, stack);
  }
}

/// Throws an [ImportLimitException] when [source] is longer than
/// [ImportLimits.maxInputLength].
void checkInputLength(
  int length,
  String format, [
  ImportLimits limits = ImportLimits.defaults,
]) {
  if (length > limits.maxInputLength) {
    throw ImportLimitException(
      'maxInputLength',
      length,
      limits.maxInputLength,
      '$format input length',
    );
  }
}

/// Throws an [ImportLimitException] when JSON [source] nests arrays and
/// objects deeper than [ImportLimits.maxNestingDepth].
///
/// One linear scan, before decoding: the importers walk the decoded tree
/// recursively (a tuplet inside a tuplet inside a tuplet), so depth is stack.
void checkJsonNesting(
  String source,
  String format, [
  ImportLimits limits = ImportLimits.defaults,
]) {
  var depth = 0;
  var inString = false;
  for (var i = 0; i < source.length; i++) {
    final unit = source.codeUnitAt(i);
    if (inString) {
      if (unit == 0x5C) {
        i++; // backslash: skip the escaped character
      } else if (unit == 0x22) {
        inString = false;
      }
      continue;
    }
    switch (unit) {
      case 0x22: // "
        inString = true;
      case 0x5B: // [
      case 0x7B: // {
        if (++depth > limits.maxNestingDepth) {
          throw ImportLimitException(
            'maxNestingDepth',
            depth,
            limits.maxNestingDepth,
            '$format nesting depth',
          );
        }
      case 0x5D: // ]
      case 0x7D: // }
        depth--;
    }
  }
}

/// Throws an [ImportLimitException] when the element tree under [root] is
/// deeper than [ImportLimits.maxNestingDepth]. Iterative, so it cannot itself
/// overflow the stack it protects.
void checkXmlNesting(
  XmlNode root,
  String format, [
  ImportLimits limits = ImportLimits.defaults,
]) {
  final nodes = <XmlNode>[root];
  final depths = <int>[0];
  while (nodes.isNotEmpty) {
    final node = nodes.removeLast();
    final depth = depths.removeLast();
    if (depth > limits.maxNestingDepth) {
      throw ImportLimitException(
        'maxNestingDepth',
        depth,
        limits.maxNestingDepth,
        '$format element nesting depth',
      );
    }
    for (final child in node.children) {
      if (child is XmlElement) {
        nodes.add(child);
        depths.add(depth + 1);
      }
    }
  }
}

/// Parses XML [source] for an importer: bounded in length and depth.
///
/// The `xml` package never resolves a DTD: an internal entity (`&lol9;`,
/// billion laughs) and an external one (`SYSTEM "file:///etc/passwd"`) both
/// stay unexpanded text, and nothing is fetched. The fuzz suite checks both.
XmlDocument parseXmlForImport(
  String source,
  String format, [
  ImportLimits limits = ImportLimits.defaults,
]) {
  checkInputLength(source.length, format, limits);
  final XmlDocument document;
  try {
    document = XmlDocument.parse(source);
  } on FormatException {
    rethrow; // XmlParserException and XmlTagException are FormatExceptions
  } on XmlException catch (error) {
    // The other XmlExceptions are not: `<!DOCTYPE a><!DOCTYPE b>` throws an
    // XmlNodeTypeException, which escaped every importer as itself.
    throw FormatException('Malformed $format XML: $error');
  }
  checkXmlNesting(document, format, limits);
  if (document.children.whereType<XmlElement>().isEmpty) {
    // `rootElement` would throw a StateError on a document that is only a
    // declaration, a comment or a DOCTYPE.
    throw FormatException('$format document has no root element.');
  }
  return document;
}
