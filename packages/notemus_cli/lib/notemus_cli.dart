/// The `notemus` command-line tool as a library: run it in-process with
/// [runNotemus], or embed its commands in your own `CommandRunner`.
///
/// ```dart
/// final console = BufferConsole();
/// final code = await runNotemus(['info', 'score.musicxml'], console: console);
/// print(console.stdout);
/// ```
///
/// Pure Dart, on top of `package:notemus_core`.
library;

export 'src/console.dart' show BufferConsole, Console, IoConsole;
export 'src/errors.dart' show CliException, ExitCode;
export 'src/render/renderer.dart'
    show
        RenderedPage,
        RenderOptions,
        Renderers,
        ScoreRenderer,
        UnavailableRenderer;
export 'src/runner.dart' show NotemusCommandRunner, runNotemus;
export 'src/unfold.dart' show PlayedBar, UnfoldedScore, unfoldScore;
export 'src/version.dart' show notemusCliVersion;
