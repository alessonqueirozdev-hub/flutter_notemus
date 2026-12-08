// Errors the CLI reports as a message and an exit code, never as a stack.

/// Exit codes, following BSD `sysexits.h` where one fits.
///
/// `validate` has its own scale (0 valid, 1 warnings, 2 errors); see
/// `ValidateCommand`.
abstract final class ExitCode {
  /// Success.
  static const int ok = 0;

  /// The command line was wrong: unknown option, missing argument.
  static const int usage = 64;

  /// The input could not be read as music notation.
  static const int data = 65;

  /// An input file does not exist or cannot be opened.
  static const int noInput = 66;

  /// A feature is not available in this build (`render` before the SVG
  /// writer lands, for example).
  static const int unavailable = 69;

  /// A bug in notemus: an error nobody anticipated.
  static const int software = 70;

  /// An output file could not be written.
  static const int cantCreate = 73;
}

/// An error with a message for the user and the exit code to leave with.
class CliException implements Exception {
  CliException(this.message, {this.exitCode = ExitCode.data});

  /// A usage error: the arguments themselves are wrong.
  CliException.usage(this.message) : exitCode = ExitCode.usage;

  final String message;
  final int exitCode;

  @override
  String toString() => message;
}
