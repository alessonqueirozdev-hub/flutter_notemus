// What the playground needs from the platform it runs on: files in and out,
// the page URL and a sound source. On the web this is the browser
// (playground_host_web.dart); elsewhere, and in tests, a stand-in.
import 'dart:async';
import 'dart:typed_data';

import 'playground_host_stub.dart'
    if (dart.library.js_interop) 'playground_host_web.dart' as impl;

/// A file the user picked, dropped or pasted.
class PickedFile {
  const PickedFile(this.name, this.bytes);

  final String name;
  final Uint8List bytes;
}

/// A tiny synthesiser on the platform's audio clock.
///
/// This is the playground's own sound, not the library's: the package's web
/// audio backend is still a no-op (issue #15), so the web build plays the
/// notes through the browser's Web Audio API from here.
abstract class PlaygroundSynth {
  /// Seconds on the audio clock.
  double get currentTime;

  /// Starts the clock (browsers keep audio suspended until a user gesture).
  Future<void> resume();

  /// Plays MIDI note [midi] at [at] seconds on the audio clock, for
  /// [duration] seconds, at [velocity] (0 to 1).
  void schedule(int midi, double at, double duration, double velocity);

  /// Silences everything scheduled so far.
  void stopAll();

  void dispose();
}

/// The platform services of the playground.
abstract class PlaygroundHost {
  /// The host of the platform the app runs on.
  static PlaygroundHost platform() => impl.createPlaygroundHost();

  /// Whether [pickFile] can open a file chooser here.
  bool get canPickFiles;

  /// Asks the user for one file, offering [extensions] (without dots).
  /// Null when the user cancels.
  Future<PickedFile?> pickFile(List<String> extensions);

  /// Hands [bytes] to the user as a file named [fileName]: a download in a
  /// browser. Returns where the file went when there is a path to show.
  Future<String?> saveFile(String fileName, Uint8List bytes, String mimeType);

  /// Files dropped on the page.
  Stream<PickedFile> get droppedFiles;

  /// True while a file is dragged over the page.
  Stream<bool> get dragHover;

  /// The address the app was opened at, for deep links (`?sample=…`).
  Uri get initialUri;

  /// Rewrites the query of the address bar without reloading.
  void replaceQuery(Map<String, String> query);

  /// Opens [url] in a new tab or the system browser.
  void openUrl(String url);

  /// A synthesiser, or null when this platform has no sound for the
  /// playground.
  PlaygroundSynth? createSynth();

  /// Records the moment the first score was painted (for load measurements).
  void markFirstScore();
}
