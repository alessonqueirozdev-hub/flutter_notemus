// The playground host in a browser: an <input type="file"> chooser, drag and
// drop on the whole page, downloads through a Blob URL, the address bar for
// deep links, and a small Web Audio synthesiser.
import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'playground_host.dart';

PlaygroundHost createPlaygroundHost() => _WebPlaygroundHost();

class _WebPlaygroundHost implements PlaygroundHost {
  _WebPlaygroundHost() {
    web.window.addEventListener('dragover', _onDragOver.toJS);
    web.window.addEventListener('dragleave', _onDragLeave.toJS);
    web.window.addEventListener('drop', _onDrop.toJS);
  }

  final StreamController<PickedFile> _drops = StreamController.broadcast();
  final StreamController<bool> _hover = StreamController.broadcast();
  bool _hovering = false;

  void _setHover(bool value) {
    if (_hovering == value) return;
    _hovering = value;
    _hover.add(value);
  }

  void _onDragOver(web.DragEvent event) {
    event.preventDefault();
    _setHover(true);
  }

  void _onDragLeave(web.DragEvent event) {
    // Leaving one element for another inside the page also fires dragleave;
    // only a leave with no element on the other side leaves the page.
    if (event.relatedTarget == null) _setHover(false);
  }

  void _onDrop(web.DragEvent event) {
    event.preventDefault();
    _setHover(false);
    final files = event.dataTransfer?.files;
    if (files == null || files.length == 0) return;
    final file = files.item(0);
    if (file == null) return;
    _read(file).then(_drops.add, onError: (Object _) {});
  }

  static Future<PickedFile> _read(web.File file) async {
    final buffer = await file.arrayBuffer().toDart;
    return PickedFile(file.name, buffer.toDart.asUint8List());
  }

  @override
  bool get canPickFiles => true;

  @override
  Future<PickedFile?> pickFile(List<String> extensions) {
    final completer = Completer<PickedFile?>();
    final input = web.HTMLInputElement()
      ..type = 'file'
      ..accept = extensions.map((e) => '.$e').join(',');
    input.addEventListener(
      'change',
      ((web.Event _) {
        final file = input.files?.item(0);
        if (file == null) {
          if (!completer.isCompleted) completer.complete(null);
          return;
        }
        _read(file).then((picked) {
          if (!completer.isCompleted) completer.complete(picked);
        }, onError: (Object error) {
          if (!completer.isCompleted) completer.completeError(error);
        });
      }).toJS,
    );
    input.addEventListener(
      'cancel',
      ((web.Event _) {
        if (!completer.isCompleted) completer.complete(null);
      }).toJS,
    );
    input.click();
    return completer.future;
  }

  @override
  Future<String?> saveFile(
    String fileName,
    Uint8List bytes,
    String mimeType,
  ) async {
    final blob = web.Blob(
      <JSAny>[bytes.toJS].toJS,
      web.BlobPropertyBag(type: mimeType),
    );
    final url = web.URL.createObjectURL(blob);
    final anchor = web.HTMLAnchorElement()
      ..href = url
      ..download = fileName
      ..style.display = 'none';
    web.document.body?.append(anchor);
    anchor.click();
    anchor.remove();
    // Revoked later: some browsers start the download asynchronously.
    Timer(const Duration(seconds: 30), () => web.URL.revokeObjectURL(url));
    return null;
  }

  @override
  Stream<PickedFile> get droppedFiles => _drops.stream;

  @override
  Stream<bool> get dragHover => _hover.stream;

  @override
  Uri get initialUri => Uri.parse(web.window.location.href);

  @override
  void replaceQuery(Map<String, String> query) {
    final current = Uri.parse(web.window.location.href);
    final next = current.replace(queryParameters: query.isEmpty ? null : query);
    var text = next.toString();
    if (query.isEmpty && text.endsWith('?')) {
      text = text.substring(0, text.length - 1);
    }
    web.window.history.replaceState(null, '', text);
  }

  @override
  void openUrl(String url) {
    web.window.open(url, '_blank', 'noopener');
  }

  @override
  PlaygroundSynth? createSynth() {
    try {
      return _WebAudioSynth();
    } catch (_) {
      return null;
    }
  }

  bool _marked = false;

  @override
  void markFirstScore() {
    if (_marked) return;
    _marked = true;
    final now = web.window.performance.now();
    web.window.performance.mark('notemus-first-score');
    web.console.log('NOTEMUS_FIRST_SCORE ${now.round()}'.toJS);
  }
}

/// Triangle-wave voices with a short attack and a decaying sustain, through
/// one master gain per playback run so that [stopAll] can cut them at once.
class _WebAudioSynth implements PlaygroundSynth {
  _WebAudioSynth() : _context = web.AudioContext();

  final web.AudioContext _context;
  web.GainNode? _master;

  web.GainNode get _bus {
    final existing = _master;
    if (existing != null) return existing;
    final bus = _context.createGain();
    bus.gain.value = 0.22;
    bus.connect(_context.destination);
    return _master = bus;
  }

  @override
  double get currentTime => _context.currentTime;

  @override
  Future<void> resume() async {
    await _context.resume().toDart;
  }

  @override
  void schedule(int midi, double at, double duration, double velocity) {
    final start = math.max(at, _context.currentTime);
    final end = start + math.max(duration, 0.05);
    final osc = _context.createOscillator()
      ..type = 'triangle'
      ..frequency.value = 440.0 * math.pow(2, (midi - 69) / 12);
    final gain = _context.createGain();
    final peak = 0.15 + 0.85 * velocity.clamp(0.0, 1.0);
    gain.gain
      ..setValueAtTime(0, start)
      ..linearRampToValueAtTime(peak, start + 0.012)
      ..setTargetAtTime(peak * 0.45, start + 0.012, 0.25)
      ..setTargetAtTime(0, end, 0.04);
    osc.connect(gain);
    gain.connect(_bus);
    osc.start(start);
    osc.stop(end + 0.3);
  }

  @override
  void stopAll() {
    final bus = _master;
    _master = null;
    if (bus == null) return;
    bus.gain.setTargetAtTime(0, _context.currentTime, 0.015);
    Timer(const Duration(milliseconds: 200), () => bus.disconnect());
  }

  @override
  void dispose() {
    stopAll();
    _context.close();
  }
}
