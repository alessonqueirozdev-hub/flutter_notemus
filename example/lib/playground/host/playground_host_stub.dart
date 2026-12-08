// The playground host outside the browser: no file chooser or drag and drop
// (a desktop or mobile build would need a plugin for those), files saved to
// the temporary directory, and no sound.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'playground_host.dart';

PlaygroundHost createPlaygroundHost() => _IoPlaygroundHost();

class _IoPlaygroundHost implements PlaygroundHost {
  @override
  bool get canPickFiles => false;

  @override
  Future<PickedFile?> pickFile(List<String> extensions) async => null;

  @override
  Future<String?> saveFile(
    String fileName,
    Uint8List bytes,
    String mimeType,
  ) async {
    final file = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}$fileName',
    );
    await file.writeAsBytes(bytes);
    return file.path;
  }

  @override
  Stream<PickedFile> get droppedFiles => const Stream.empty();

  @override
  Stream<bool> get dragHover => const Stream.empty();

  @override
  Uri get initialUri => Uri.base;

  @override
  void replaceQuery(Map<String, String> query) {}

  @override
  void openUrl(String url) {}

  @override
  PlaygroundSynth? createSynth() => null;

  @override
  void markFirstScore() {}
}
