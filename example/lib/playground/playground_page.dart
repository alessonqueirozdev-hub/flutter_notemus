// The playground: the landing page of the example app. Open any score the
// library reads (file, drop, paste, bundled sample or deep link), view it as a
// continuous score or on pages, play it, edit it, and save it as any format
// the library writes.
//
// Load cost: the importers, the exporters (and the PDF library), the editor
// and the chant renderer are deferred libraries, fetched the first time they
// are needed; the samples are assets fetched when opened.
import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;

import 'chant_view.dart' deferred as chant;
import 'editor_panel.dart' deferred as editor;
import 'export_targets.dart';
import 'exports.dart' deferred as exports;
import 'formats.dart' deferred as formats;
import 'host/playground_host.dart';
import 'playback_controller.dart';
import 'playground_document.dart';
import 'samples.dart';

/// Issue #15: the package's web audio backend is a no-op.
const String kWebAudioIssueUrl =
    'https://github.com/alessonqueirozdev-hub/flutter_notemus/issues/15';

const Color _seed = Color(0xFF0F766E);

enum PlaygroundViewMode { continuous, pages }

/// Paper sizes offered in the page view.
const List<PaperSize> kPlaygroundPapers = [
  PaperSize.a4,
  PaperSize.letter,
  PaperSize.a3,
  PaperSize.a5,
  PaperSize.b4,
  PaperSize.legal,
  PaperSize.tabloid,
];

class PlaygroundPage extends StatefulWidget {
  const PlaygroundPage({
    super.key,
    this.host,
    this.onOpenExamples,
    this.prefetch = true,
  });

  /// The platform services; the real one when null. Tests pass a fake.
  final PlaygroundHost? host;

  /// Opens the gallery of focused example pages.
  final VoidCallback? onOpenExamples;

  /// Whether to fetch the deferred parts in the background once the first
  /// score is shown (see [preloadAll]).
  final bool prefetch;

  /// Starts fetching what the first screen will need (the importers and the
  /// deep-linked or default sample) while the fonts load, so the two
  /// downloads overlap. Safe to call more than once.
  static void warmUp(Uri uri) {
    _warmUp ??= () async {
      final sample =
          sampleById(uri.queryParameters['sample']) ?? kPlaygroundSamples.first;
      await Future.wait<Object?>([
        formats.loadLibrary(),
        _loadSampleBytes(sample),
      ]);
    }();
    _warmUp!.catchError((Object _) {});
  }

  static Future<void>? _warmUp;

  /// Loads every deferred part of the playground: the importers, the
  /// exporters, the editor and the chant renderer. The app calls it once the
  /// first score is on screen, so the first click on Edit or Download does
  /// not wait for a download; tests call it up front.
  static Future<void> preloadAll() => Future.wait<void>([
        formats.loadLibrary(),
        exports.loadLibrary(),
        editor.loadLibrary(),
        chant.loadLibrary(),
      ]);

  // The bytes, not the futures: a future keeps the zone it was created in,
  // and one zone's future handed to another can wait forever.
  static final Map<String, Uint8List> _sampleCache = {};

  static Future<Uint8List> _loadSampleBytes(PlaygroundSample sample) async {
    final cached = _sampleCache[sample.id];
    if (cached != null) return cached;
    final data = await rootBundle.load(sample.assetPath);
    return _sampleCache[sample.id] =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  @override
  State<PlaygroundPage> createState() => PlaygroundPageState();
}

class PlaygroundPageState extends State<PlaygroundPage> {
  late final PlaygroundHost _host = widget.host ?? PlaygroundHost.platform();
  late final PlaybackController _playback = PlaybackController(
    synth: _host.createSynth(),
  );
  final PagedScoreController _pages = PagedScoreController();
  final GlobalKey<ScaffoldMessengerState> _messenger = GlobalKey();
  final List<StreamSubscription<Object?>> _subscriptions = [];

  PlaygroundDocument? _doc;
  PlaygroundSample? _sample;
  PlaygroundOpenException? _error;
  bool _loading = false;
  String _loadingLabel = '';

  PlaygroundViewMode _view = PlaygroundViewMode.continuous;
  PaperSize _paper = PaperSize.a4;
  double _zoom = 1.0;
  bool _dark = false;
  bool _editing = false;
  bool _showTab = true;
  bool _showNotation = true;
  final Set<int> _hiddenParts = {};
  bool _dragging = false;
  bool _exporting = false;
  int _revision = 0;
  List<String> _exportWarnings = const [];
  String? _lastExport;

  // One future per deferred library: a new `loadLibrary()` future on every
  // build would restart its FutureBuilder each time.
  Future<void>? _editorLoaded;
  Future<void>? _chantLoaded;

  Score? _viewScoreCache;
  Object? _viewScoreKey;
  ScoreStats? _statsCache;
  Object? _statsKey;

  /// The document on screen (for tests).
  PlaygroundDocument? get document => _doc;

  /// The error banner's message, if any (for tests).
  PlaygroundOpenException? get error => _error;

  @override
  void initState() {
    super.initState();
    _subscriptions
      ..add(_host.droppedFiles.listen((file) => openFile(file)))
      ..add(_host.dragHover.listen((value) {
        if (mounted) setState(() => _dragging = value);
      }));
    _playback.addListener(_onPlayback);

    final query = _host.initialUri.queryParameters;
    if (query['view'] == 'pages') _view = PlaygroundViewMode.pages;
    if (query['theme'] == 'dark') _dark = true;
    final paper = query['paper']?.toLowerCase();
    for (final candidate in kPlaygroundPapers) {
      if (candidate.name?.toLowerCase() == paper) _paper = candidate;
    }
    final sample = sampleById(query['sample']) ?? kPlaygroundSamples.first;
    _loading = true;
    _loadingLabel = 'Opening ${sample.title}…';
    // After initState: opening calls setState.
    scheduleMicrotask(() {
      if (mounted) unawaited(openSample(sample, updateUrl: false));
    });
    if (query.containsKey('examples') && widget.onOpenExamples != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => widget.onOpenExamples!(),
      );
    }
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _playback.removeListener(_onPlayback);
    _playback.dispose();
    _pages.dispose();
    super.dispose();
  }

  void _onPlayback() {
    if (mounted) setState(() {});
  }

  // ---------------------------------------------------------------------
  // Opening
  // ---------------------------------------------------------------------

  /// Opens a bundled sample.
  Future<void> openSample(PlaygroundSample sample, {bool updateUrl = true}) {
    return _open(
      label: 'Opening ${sample.title}…',
      sample: sample,
      updateUrl: updateUrl,
      read: () async {
        final bytes = await PlaygroundPage._loadSampleBytes(sample);
        return formats.openDocument(sample.fileName, bytes);
      },
    );
  }

  /// Opens a picked or dropped file.
  Future<void> openFile(PickedFile file) => _open(
        label: 'Opening ${file.name}…',
        read: () async => formats.openDocument(file.name, file.bytes),
      );

  Future<void> _openPasted(String text, String formatName) => _open(
        label: 'Reading the pasted text…',
        read: () async {
          NotationFileFormat? format;
          for (final candidate in NotationFileFormat.values) {
            if (candidate.name == formatName) format = candidate;
          }
          return formats.openDocument(
            'Pasted text',
            Uint8List.fromList(utf8.encode(text)),
            format: format,
            chant: formatName == 'gabc',
          );
        },
      );

  Future<void> _openTune(int index) {
    final doc = _doc;
    if (doc == null) return Future.value();
    return _open(
      label: 'Opening tune ${index + 1}…',
      sample: _sample,
      read: () async => formats.openDocument(
        doc.name,
        doc.bytes,
        format: doc.format,
        tuneIndex: index,
      ),
    );
  }

  Future<void> _open({
    required String label,
    required Future<PlaygroundDocument> Function() read,
    PlaygroundSample? sample,
    bool updateUrl = true,
  }) async {
    setState(() {
      _loading = true;
      _loadingLabel = label;
    });
    try {
      await formats.loadLibrary();
      final doc = await read();
      if (doc.isChant) await chant.loadLibrary();
      if (!mounted) return;
      _playback.stop();
      setState(() {
        _doc = doc;
        _sample = sample;
        _error = null;
        _editing = false;
        _hiddenParts.clear();
        _showTab = true;
        _showNotation = true;
        _exportWarnings = const [];
        _lastExport = null;
        _revision++;
      });
      _reloadPlayback();
      if (updateUrl) _syncUrl();
      _markFirstScore();
    } on PlaygroundOpenException catch (e) {
      if (mounted) setState(() => _error = e);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = PlaygroundOpenException(
            'Something went wrong while opening this file.',
            detail: '$e',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _firstScoreMarked = false;

  void _markFirstScore() {
    if (_firstScoreMarked) return;
    _firstScoreMarked = true;
    // Two frames: the one that builds the view, and the one after the
    // engraving metadata future resolved and the score was painted.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _host.markFirstScore();
        // Then, with the score on screen, fetch the rest in the background.
        if (widget.prefetch) {
          PlaygroundPage.preloadAll().catchError((Object _) => <void>[]);
        }
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  void _syncUrl() {
    final query = <String, String>{
      if (_sample != null) 'sample': _sample!.id,
      if (_view == PlaygroundViewMode.pages) 'view': 'pages',
      if (_view == PlaygroundViewMode.pages && _paper != PaperSize.a4)
        'paper': (_paper.name ?? '').toLowerCase(),
      if (_dark) 'theme': 'dark',
    };
    _host.replaceQuery(query);
  }

  Future<void> _pickFile() async {
    try {
      await formats.loadLibrary();
      final file = await _host.pickFile(formats.readableExtensions());
      if (file != null) await openFile(file);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = PlaygroundOpenException(
            'The file could not be loaded.',
            detail: '$e',
          ),
        );
      }
    }
  }

  Future<void> _showPasteDialog() async {
    await formats.loadLibrary();
    if (!mounted) return;
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (context) => _PasteDialog(
        formats: [
          for (final format in formats.pasteFormats())
            (format.name, formatLabel(format)),
          ('gabc', 'GABC (Gregorian chant)'),
        ],
      ),
    );
    if (result != null && result.$1.trim().isNotEmpty) {
      await _openPasted(result.$1, result.$2);
    }
  }

  // ---------------------------------------------------------------------
  // The score on screen
  // ---------------------------------------------------------------------

  bool get _hasTabAndNotation {
    final staves = _doc?.score?.allStaves ?? const <Staff>[];
    return staves.any((s) => s.isTablature) &&
        staves.any((s) => !s.isTablature);
  }

  /// The score as shown: hidden parts and the tab or notation staves the
  /// toggles turned off are left out.
  Score? get _viewScore {
    final score = _doc?.score;
    if (score == null) return null;
    final key = (
      score,
      _revision,
      _showTab,
      _showNotation,
      Object.hashAllUnordered(_hiddenParts),
    );
    if (key == _viewScoreKey && _viewScoreCache != null) {
      return _viewScoreCache;
    }
    final filterStaves = _hasTabAndNotation;
    final groups = <StaffGroup>[];
    for (var i = 0; i < score.staffGroups.length; i++) {
      if (_hiddenParts.contains(i)) continue;
      final group = score.staffGroups[i];
      final staves = filterStaves
          ? group.staves
              .where((s) => s.isTablature ? _showTab : _showNotation)
              .toList()
          : group.staves;
      if (staves.isEmpty) continue;
      groups.add(
        staves.length == group.staves.length
            ? group
            : group.copyWith(staves: staves),
      );
    }
    final view = groups.isEmpty ? null : score.copyWith(staffGroups: groups);
    _viewScoreKey = key;
    _viewScoreCache = view;
    return view;
  }

  ScoreStats? get _stats {
    final score = _doc?.score;
    if (score == null) return null;
    final key = (score, _revision);
    if (key != _statsKey) {
      _statsKey = key;
      _statsCache = ScoreStats.of(score);
    }
    return _statsCache;
  }

  void _reloadPlayback() {
    final doc = _doc;
    if (doc == null) {
      _playback.load(null);
      return;
    }
    try {
      if (doc.isChant) {
        _playback.load(formats.chantSequence(doc.gabc!));
      } else {
        final view = _viewScore;
        _playback.load(view == null ? null : MidiMapper.fromScore(view));
      }
    } catch (_) {
      // A score the mapper cannot play still shows; Play stays disabled.
      _playback.load(null);
    }
  }

  void _setView(PlaygroundViewMode view) {
    setState(() => _view = view);
    _syncUrl();
  }

  void _zoomBy(double factor) {
    if (_view == PlaygroundViewMode.pages && !_editing && !_isChant) {
      _pages.zoomBy(factor);
      setState(() {});
      return;
    }
    setState(() => _zoom = (_zoom * factor).clamp(0.5, 2.5));
  }

  void _resetZoom() {
    if (_view == PlaygroundViewMode.pages && !_editing && !_isChant) {
      _pages.resetZoom();
    }
    setState(() => _zoom = 1.0);
  }

  double get _zoomShown =>
      _view == PlaygroundViewMode.pages && !_editing && !_isChant
          ? _pages.currentScale
          : _zoom;

  bool get _isChant => _doc?.isChant ?? false;

  void _toggleTheme() {
    setState(() => _dark = !_dark);
    _syncUrl();
  }

  void _toggleEdit() {
    if (_doc?.score == null) return;
    _playback.stop();
    setState(() => _editing = !_editing);
    if (!_editing) _reloadPlayback();
  }

  void _onEdited() {
    setState(() {
      _revision++;
      _lastExport = null;
    });
  }

  void _togglePlay() {
    if (!_playback.isLoaded || _editing) return;
    if (_playback.isPlaying) {
      _playback.pause();
    } else {
      _playback.play();
    }
  }

  // ---------------------------------------------------------------------
  // Export
  // ---------------------------------------------------------------------

  List<ExportTarget> get _exportTargets {
    final doc = _doc;
    if (doc == null) return const [];
    return doc.isChant ? chantExportTargets() : scoreExportTargets();
  }

  Future<void> _showExportMenu() async {
    final doc = _doc;
    if (doc == null) return;
    final target = await showDialog<ExportTarget>(
      context: context,
      builder: (context) => _ExportDialog(
        targets: _exportTargets,
        chant: doc.isChant,
      ),
    );
    if (target != null) await _export(target);
  }

  String get _baseFileName {
    final title = _doc?.title ?? 'score';
    final cleaned = title
        .replaceAll(RegExp(r'[^\w\s-]', unicode: true), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), '_');
    return cleaned.isEmpty ? 'score' : cleaned;
  }

  Future<void> _export(ExportTarget target) async {
    final doc = _doc;
    if (doc == null || _exporting) return;
    setState(() => _exporting = true);
    final messenger = _messenger.currentState;
    try {
      await exports.loadLibrary();
      // (A deferred library's types cannot annotate a variable here, hence
      // the record.)
      final (Uint8List, List<String>) output;
      final page = _view == PlaygroundViewMode.pages ? _pages.currentPage : 0;
      if (doc.isChant) {
        final chantOutput = exports.exportChant(target, doc.gabc!);
        output = (chantOutput.bytes, chantOutput.warnings);
      } else {
        // Formats get the whole score; the renderings show what is on screen.
        final score = target.rendered == null ? doc.score! : _viewScore!;
        final scoreOutput = await exports.exportScore(
          target,
          score,
          pageFormat: PageFormat(paper: _paper),
          page: page,
        );
        output = (scoreOutput.bytes, scoreOutput.warnings);
      }
      final (bytes, warnings) = output;
      final suffix = target.onePage ? '_page${page + 1}' : '';
      final name = '$_baseFileName$suffix.${target.extension}';
      final where = await _host.saveFile(name, bytes, target.mimeType);
      if (!mounted) return;
      setState(() {
        _exportWarnings = warnings;
        _lastExport = '$name (${_size(bytes.length)})';
      });
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            'Saved $name (${_size(bytes.length)})'
            '${where == null ? '' : ' to $where'}'
            '${warnings.isEmpty ? '' : ' · ${warnings.length} '
                'export note(s) in the info panel'}',
          ),
        ),
      );
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(content: Text('The ${target.label} export failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  static String _size(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(2)} MB';
  }

  // ---------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------

  ThemeData _theme() {
    final scheme = ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: _dark ? Brightness.dark : Brightness.light,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor:
          _dark ? const Color(0xFF0F1419) : const Color(0xFFF7F1E8),
      visualDensity: VisualDensity.compact,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: _theme(),
      child: ScaffoldMessenger(
        key: _messenger,
        child: Builder(builder: _buildScaffold),
      ),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 980;
    final scheme = Theme.of(context).colorScheme;
    final sidePanel = _SidePanel(
      samples: kPlaygroundSamples,
      selected: _sample,
      onSample: (sample) {
        if (!wide) Navigator.of(context).maybePop();
        openSample(sample);
      },
      onOpen: _host.canPickFiles ? _pickFile : null,
      onPaste: _showPasteDialog,
      info: _InfoPanel(
        doc: _doc,
        sample: _sample,
        stats: _stats,
        duration: _playback.duration,
        exportWarnings: _exportWarnings,
        lastExport: _lastExport,
      ),
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyO, control: true):
            _pickFile,
        const SingleActivator(LogicalKeyboardKey.keyO, meta: true): _pickFile,
        const SingleActivator(LogicalKeyboardKey.space): _togglePlay,
        const SingleActivator(LogicalKeyboardKey.equal, control: true): () =>
            _zoomBy(1.25),
        const SingleActivator(LogicalKeyboardKey.minus, control: true): () =>
            _zoomBy(0.8),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            titleSpacing: wide ? 16 : 0,
            title: Row(
              children: [
                Icon(
                  Icons.music_note,
                  color: scheme.primary,
                  semanticLabel: 'Notemus Playground',
                ),
                // A phone has room for the actions or the name, not both.
                if (MediaQuery.sizeOf(context).width >= 520) ...[
                  const SizedBox(width: 8),
                  const Flexible(
                    child: Text(
                      'Notemus Playground',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              if (_host.canPickFiles)
                IconButton(
                  key: const ValueKey('open-file'),
                  tooltip: 'Open a file (Ctrl+O)',
                  icon: const Icon(Icons.folder_open),
                  onPressed: _pickFile,
                ),
              IconButton(
                key: const ValueKey('paste'),
                tooltip: 'Paste MusicXML, MEI, ABC, kern…',
                icon: const Icon(Icons.content_paste),
                onPressed: _showPasteDialog,
              ),
              IconButton(
                key: const ValueKey('export'),
                tooltip: 'Download as…',
                icon: _exporting
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download),
                onPressed: _doc == null || _exporting || _editing
                    ? null
                    : _showExportMenu,
              ),
              IconButton(
                key: const ValueKey('theme'),
                tooltip: _dark ? 'Light theme' : 'Dark theme',
                icon: Icon(_dark ? Icons.light_mode : Icons.dark_mode),
                onPressed: _toggleTheme,
              ),
              if (widget.onOpenExamples != null)
                wide
                    ? TextButton.icon(
                        key: const ValueKey('examples'),
                        onPressed: widget.onOpenExamples,
                        icon: const Icon(Icons.grid_view),
                        label: const Text('Examples'),
                      )
                    : IconButton(
                        key: const ValueKey('examples'),
                        tooltip: 'Focused example pages',
                        icon: const Icon(Icons.grid_view),
                        onPressed: widget.onOpenExamples,
                      ),
              const SizedBox(width: 8),
            ],
          ),
          drawer: wide
              ? null
              : Drawer(width: 340, child: SafeArea(child: sidePanel)),
          body: Stack(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide)
                    SizedBox(
                      width: 340,
                      child: Material(
                        color: scheme.surfaceContainerLow,
                        child: sidePanel,
                      ),
                    ),
                  if (wide) const VerticalDivider(width: 1),
                  Expanded(child: _buildMain(context, wide)),
                ],
              ),
              if (_dragging)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Container(
                      color: scheme.primary.withValues(alpha: 0.18),
                      alignment: Alignment.center,
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            'Drop a score to open it',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMain(BuildContext context, bool wide) {
    final doc = _doc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Toolbar(
          wide: wide,
          title: doc?.title,
          subtitle: doc == null
              ? null
              : [
                  doc.formatName,
                  if (doc.score?.composer case final c? when c.isNotEmpty) c,
                ].join(' · '),
          view: _view,
          onView: doc == null || _editing || doc.isChant ? null : _setView,
          paper: _paper,
          onPaper: (paper) {
            setState(() => _paper = paper);
            _syncUrl();
          },
          zoom: _zoomShown,
          onZoomIn: () => _zoomBy(1.25),
          onZoomOut: () => _zoomBy(0.8),
          onZoomReset: _resetZoom,
          editing: _editing,
          onEdit: doc?.score == null ? null : _toggleEdit,
          tabToggles: _hasTabAndNotation && !_editing,
          showTab: _showTab,
          showNotation: _showNotation,
          onShowTab: (value) {
            setState(() => _showTab = value);
            _reloadPlayback();
          },
          onShowNotation: (value) {
            setState(() => _showNotation = value);
            _reloadPlayback();
          },
          parts: [
            if (doc?.score case final score?
                when score.staffGroups.length > 1 && !_editing)
              for (var i = 0; i < score.staffGroups.length; i++)
                score.staffGroups[i].name ??
                    score.staffGroups[i].staves.first.name ??
                    'Part ${i + 1}',
          ],
          hiddenParts: _hiddenParts,
          onPart: (index, visible) {
            setState(() {
              if (visible) {
                _hiddenParts.remove(index);
              } else if (_hiddenParts.length <
                  (doc?.score?.staffGroups.length ?? 0) - 1) {
                _hiddenParts.add(index);
              }
            });
            _reloadPlayback();
          },
          tunes: doc?.tuneTitles ?? const [],
          tune: doc?.tuneIndex ?? 0,
          onTune: _openTune,
        ),
        if (_error case final error?)
          _ErrorBanner(
            error: error,
            onDismiss: () => setState(() => _error = null),
          ),
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        Expanded(child: _buildScoreArea(context)),
        _PlaybackBar(
          controller: _playback,
          enabled: doc != null && !_editing,
          playheadShown: doc != null && !doc.isChant,
          onToggle: _togglePlay,
          onOpenIssue: () => _host.openUrl(kWebAudioIssueUrl),
        ),
      ],
    );
  }

  Widget _buildScoreArea(BuildContext context) {
    final doc = _doc;
    final scheme = Theme.of(context).colorScheme;
    if (doc == null) {
      return Center(
        child: _loading
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 12),
                  Text(_loadingLabel),
                ],
              )
            : const Text('Open a score, or pick a sample.'),
      );
    }

    if (doc.isChant) {
      return _deferred(
        _chantLoaded ??= chant.loadLibrary(),
        () => chant.PlaygroundChantView(
          gabc: doc.gabc!,
          dark: _dark,
          staffSpace: 22 * _zoom,
        ),
      );
    }

    if (_editing) {
      return _deferred(
        _editorLoaded ??= editor.loadLibrary(),
        () => editor.PlaygroundEditor(
          score: doc.score!,
          dark: _dark,
          staffSpace: 11 * _zoom,
          onChanged: _onEdited,
        ),
      );
    }

    final score = _viewScore;
    if (score == null) {
      return const Center(
        child: Text('Nothing to show: turn tab or notation back on.'),
      );
    }
    final stats = _stats;
    final semanticsLabel = 'Score: ${doc.title}. '
        '${stats?.measures ?? 0} bars on ${score.staffCount} staves.';

    if (_view == PlaygroundViewMode.pages) {
      return Semantics(
        label: semanticsLabel,
        container: true,
        child: ColoredBox(
          color: _dark ? const Color(0xFF1F2937) : const Color(0xFFE7E1D7),
          child: PagedScoreView(
            key: ValueKey(('pages', _revision, _paper, _viewScoreKey)),
            score: score,
            pageFormat: PageFormat(paper: _paper),
            controller: _pages,
            playbackPosition: _playback.position,
          ),
        ),
      );
    }

    return Semantics(
      label: semanticsLabel,
      container: true,
      child: Container(
        color: _dark ? const Color(0xFF111827) : Colors.white,
        child: Scrollbar(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (score.title != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      score.title!,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                ScoreView(
                  key: ValueKey(('score', _revision, _viewScoreKey)),
                  score: score,
                  staffSpace: 9 * _zoom,
                  theme:
                      _dark ? MusicScoreTheme.dark() : const MusicScoreTheme(),
                  playbackPosition: _playback.position,
                ),
                if (score.composer != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      score.composer!,
                      textAlign: TextAlign.end,
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _deferred(Future<void> load, Widget Function() build) {
    return FutureBuilder<void>(
      future: load,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text('Could not load: ${snapshot.error}'));
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        return build();
      },
    );
  }
}

// -------------------------------------------------------------------------
// Pieces
// -------------------------------------------------------------------------

class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.wide,
    required this.title,
    required this.subtitle,
    required this.view,
    required this.onView,
    required this.paper,
    required this.onPaper,
    required this.zoom,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onZoomReset,
    required this.editing,
    required this.onEdit,
    required this.tabToggles,
    required this.showTab,
    required this.showNotation,
    required this.onShowTab,
    required this.onShowNotation,
    required this.parts,
    required this.hiddenParts,
    required this.onPart,
    required this.tunes,
    required this.tune,
    required this.onTune,
  });

  final bool wide;
  final String? title;
  final String? subtitle;
  final PlaygroundViewMode view;
  final ValueChanged<PlaygroundViewMode>? onView;
  final PaperSize paper;
  final ValueChanged<PaperSize> onPaper;
  final double zoom;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onZoomReset;
  final bool editing;
  final VoidCallback? onEdit;
  final bool tabToggles;
  final bool showTab;
  final bool showNotation;
  final ValueChanged<bool> onShowTab;
  final ValueChanged<bool> onShowNotation;
  final List<String> parts;
  final Set<int> hiddenParts;
  final void Function(int index, bool visible) onPart;
  final List<String> tunes;
  final int tune;
  final ValueChanged<int> onTune;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controls = <Widget>[
      SegmentedButton<PlaygroundViewMode>(
        key: const ValueKey('view-mode'),
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(
            value: PlaygroundViewMode.continuous,
            icon: Icon(Icons.view_stream),
            label: Text('Scroll'),
            tooltip: 'Continuous view',
          ),
          ButtonSegment(
            value: PlaygroundViewMode.pages,
            icon: Icon(Icons.auto_stories),
            label: Text('Pages'),
            tooltip: 'Paged view',
          ),
        ],
        selected: {view},
        onSelectionChanged:
            onView == null ? null : (selection) => onView!(selection.first),
      ),
      if (view == PlaygroundViewMode.pages && onView != null)
        Tooltip(
          message: 'Paper size',
          child: DropdownButton<PaperSize>(
            key: const ValueKey('paper'),
            value: paper,
            underline: const SizedBox.shrink(),
            onChanged: (value) {
              if (value != null) onPaper(value);
            },
            items: [
              for (final size in kPlaygroundPapers)
                DropdownMenuItem(value: size, child: Text(size.name ?? '?')),
            ],
          ),
        ),
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Zoom out (Ctrl+-)',
            icon: const Icon(Icons.zoom_out),
            onPressed: onZoomOut,
          ),
          TextButton(
            onPressed: onZoomReset,
            child: Semantics(
              label: 'Reset zoom, now ${(zoom * 100).round()} percent',
              child: Text('${(zoom * 100).round()}%'),
            ),
          ),
          IconButton(
            tooltip: 'Zoom in (Ctrl+=)',
            icon: const Icon(Icons.zoom_in),
            onPressed: onZoomIn,
          ),
        ],
      ),
      if (tabToggles) ...[
        FilterChip(
          key: const ValueKey('show-notation'),
          label: const Text('Notation'),
          selected: showNotation,
          onSelected: (value) {
            if (value || showTab) onShowNotation(value);
          },
        ),
        FilterChip(
          key: const ValueKey('show-tab'),
          label: const Text('Tab'),
          selected: showTab,
          onSelected: (value) {
            if (value || showNotation) onShowTab(value);
          },
        ),
      ],
      for (var i = 0; i < parts.length; i++)
        FilterChip(
          key: ValueKey('part-$i'),
          avatar: const Icon(Icons.queue_music, size: 16),
          label: Text(parts[i]),
          selected: !hiddenParts.contains(i),
          tooltip: 'Show or hide this part',
          onSelected: (value) => onPart(i, value),
        ),
      if (tunes.length > 1)
        Tooltip(
          message: 'Tune of this ABC file',
          child: DropdownButton<int>(
            key: const ValueKey('tune'),
            value: tune,
            underline: const SizedBox.shrink(),
            onChanged: (value) {
              if (value != null && value != tune) onTune(value);
            },
            items: [
              for (var i = 0; i < tunes.length; i++)
                DropdownMenuItem(
                  value: i,
                  child: Text('${i + 1}. ${tunes[i]}'),
                ),
            ],
          ),
        ),
      editing
          ? FilledButton.icon(
              key: const ValueKey('edit'),
              onPressed: onEdit,
              icon: const Icon(Icons.check),
              label: const Text('Done'),
            )
          : OutlinedButton.icon(
              key: const ValueKey('edit'),
              onPressed: onEdit,
              icon: const Icon(Icons.edit),
              label: const Text('Edit'),
            ),
    ];

    return Material(
      color: theme.colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title != null)
              Semantics(
                header: true,
                child: Text(
                  title!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            if (subtitle != null)
              Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: controls,
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.error, required this.onDismiss});

  final PlaygroundOpenException error;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Material(
        key: const ValueKey('open-error'),
        color: scheme.errorContainer,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline, color: scheme.onErrorContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      error.message,
                      style: TextStyle(
                        color: scheme.onErrorContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (error.detail != null)
                      Text(
                        error.detail!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onErrorContainer,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Dismiss',
                icon: const Icon(Icons.close),
                color: scheme.onErrorContainer,
                onPressed: onDismiss,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaybackBar extends StatelessWidget {
  const _PlaybackBar({
    required this.controller,
    required this.enabled,
    required this.playheadShown,
    required this.onToggle,
    required this.onOpenIssue,
  });

  final PlaybackController controller;
  final bool enabled;
  final bool playheadShown;
  final VoidCallback onToggle;
  final VoidCallback onOpenIssue;

  static String _time(double seconds) {
    final s = seconds.isFinite ? seconds.floor() : 0;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ready = enabled && controller.isLoaded && controller.duration > 0;
    final note = controller.hasAudio
        ? 'Sound: a Web Audio synth in this playground. The library\'s own web '
            'audio backend is still a no-op'
        : 'No sound on this platform: the playhead runs silently. The '
            'library\'s web audio backend is still a no-op';
    final narrow = MediaQuery.sizeOf(context).width < 640;
    final tempo = <Widget>[
      Tooltip(
        message: 'Tempo',
        child: Icon(Icons.speed, size: 18, color: scheme.onSurfaceVariant),
      ),
      SizedBox(
        width: narrow ? null : 110,
        child: Slider(
          key: const ValueKey('tempo'),
          value: controller.speed,
          min: 0.5,
          max: 1.5,
          divisions: 20,
          label: '${(controller.speed * 100).round()}%',
          semanticFormatterCallback: (value) =>
              'Tempo ${(value * 100).round()} percent',
          onChanged: enabled ? controller.setSpeed : null,
        ),
      ),
      SizedBox(
        width: 44,
        child: Text(
          '${(controller.speed * 100).round()}%',
          style: theme.textTheme.bodySmall,
        ),
      ),
    ];
    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 12, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (narrow)
                Row(
                  children: [
                    tempo[0],
                    Expanded(child: tempo[1]),
                    tempo[2],
                  ],
                ),
              Row(
                children: [
                  IconButton.filled(
                    key: const ValueKey('play'),
                    tooltip:
                        controller.isPlaying ? 'Pause (Space)' : 'Play (Space)',
                    onPressed: ready ? onToggle : null,
                    icon: Icon(
                      controller.isPlaying ? Icons.pause : Icons.play_arrow,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('stop'),
                    tooltip: 'Stop',
                    onPressed: ready ? controller.stop : null,
                    icon: const Icon(Icons.stop),
                  ),
                  Expanded(
                    child: ValueListenableBuilder<double>(
                      valueListenable: controller.elapsed,
                      builder: (context, elapsed, _) => Row(
                        children: [
                          Text(_time(elapsed),
                              style: theme.textTheme.bodySmall),
                          Expanded(
                            child: Slider(
                              value: controller.duration <= 0
                                  ? 0
                                  : elapsed.clamp(0, controller.duration),
                              max: controller.duration <= 0
                                  ? 1
                                  : controller.duration,
                              semanticFormatterCallback: (value) =>
                                  'Position ${_time(value)} of '
                                  '${_time(controller.duration)}',
                              onChanged: ready ? controller.seek : null,
                            ),
                          ),
                          Text(
                            _time(controller.duration),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (!narrow) ...[
                    const SizedBox(width: 8),
                    ...tempo,
                  ],
                ],
              ),
              Row(
                children: [
                  Icon(
                    controller.hasAudio ? Icons.volume_up : Icons.volume_off,
                    size: 14,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        text: '$note (',
                        children: [
                          WidgetSpan(
                            alignment: PlaceholderAlignment.baseline,
                            baseline: TextBaseline.alphabetic,
                            child: InkWell(
                              onTap: onOpenIssue,
                              child: Text(
                                'issue #15',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.primary,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                          ),
                          TextSpan(
                            text: ').'
                                '${playheadShown ? '' : ' Chant plays without a moving playhead.'}',
                          ),
                        ],
                      ),
                      key: const ValueKey('audio-note'),
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidePanel extends StatelessWidget {
  const _SidePanel({
    required this.samples,
    required this.selected,
    required this.onSample,
    required this.onOpen,
    required this.onPaste,
    required this.info,
  });

  final List<PlaygroundSample> samples;
  final PlaygroundSample? selected;
  final ValueChanged<PlaygroundSample> onSample;
  final VoidCallback? onOpen;
  final VoidCallback onPaste;
  final Widget info;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (onOpen != null)
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: onOpen,
                          icon: const Icon(Icons.folder_open),
                          label: const Text('Open file'),
                        ),
                      ),
                    if (onOpen != null) const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: onPaste,
                        icon: const Icon(Icons.content_paste),
                        label: const Text('Paste'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  onOpen != null
                      ? 'MusicXML, .mxl, MEI, MuseScore, ABC, **kern, Guitar '
                          'Pro, JSON or GABC. Or drop a file anywhere.'
                      : 'Paste MusicXML, MEI, ABC, **kern, JSON or GABC.',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const TabBar(
            tabs: [
              Tab(text: 'Samples'),
              Tab(text: 'Info'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                ListView(
                  key: const ValueKey('sample-list'),
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                  children: [
                    for (final sample in samples)
                      _SampleCard(
                        sample: sample,
                        selected: sample.id == selected?.id,
                        onTap: () => onSample(sample),
                      ),
                  ],
                ),
                info,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SampleCard extends StatelessWidget {
  const _SampleCard({
    required this.sample,
    required this.selected,
    required this.onTap,
  });

  final PlaygroundSample sample;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      key: ValueKey('sample-${sample.id}'),
      elevation: 0,
      color: selected ? scheme.primaryContainer : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected ? scheme.primary : scheme.outlineVariant,
        ),
      ),
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Semantics(
          button: true,
          selected: selected,
          label: 'Open sample ${sample.title}, ${sample.kind}',
          excludeSemantics: true,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 52,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    sample.badge.toUpperCase(),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        sample.title,
                        style: theme.textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        sample.kind,
                        style: theme.textTheme.labelMedium
                            ?.copyWith(color: scheme.primary),
                      ),
                      const SizedBox(height: 2),
                      Text(sample.description,
                          style: theme.textTheme.bodySmall),
                      const SizedBox(height: 2),
                      Text(
                        sample.credit,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InfoPanel extends StatelessWidget {
  const _InfoPanel({
    required this.doc,
    required this.sample,
    required this.stats,
    required this.duration,
    required this.exportWarnings,
    required this.lastExport,
  });

  final PlaygroundDocument? doc;
  final PlaygroundSample? sample;
  final ScoreStats? stats;
  final double duration;
  final List<String> exportWarnings;
  final String? lastExport;

  @override
  Widget build(BuildContext context) {
    final doc = this.doc;
    final theme = Theme.of(context);
    if (doc == null) {
      return const Center(child: Text('Nothing open yet.'));
    }
    final score = doc.score;
    final stats = this.stats;
    final minutes = duration.floor() ~/ 60;
    final seconds = (duration.floor() % 60).toString().padLeft(2, '0');

    Widget row(String label, String? value) {
      if (value == null || value.trim().isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 96,
              child: Text(
                label,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            Expanded(child: SelectableText(value)),
          ],
        ),
      );
    }

    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 4),
          child: Semantics(
            header: true,
            child: Text(
              text,
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        );

    return ListView(
      key: const ValueKey('info-panel'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        heading('Metadata'),
        row('Title', doc.title),
        if (score != null) ...[
          row('Subtitle', score.subtitle),
          row('Composer', score.composer),
          row('Lyricist', score.lyricist),
          row('Arranger', score.arranger),
          row('Copyright', score.copyright),
        ],
        for (final entry in doc.chantHeaders.entries)
          if (entry.key != 'name') row(entry.key, entry.value),
        row('Source', sample?.credit),
        heading('File'),
        row('Name', doc.name),
        row('Format', doc.formatName),
        row('Size', '${doc.bytes.length} bytes'),
        if (doc.tuneTitles.length > 1)
          row('Tune', '${doc.tuneIndex + 1} of ${doc.tuneTitles.length}'),
        if (score != null && stats != null) ...[
          heading('Parts'),
          for (var i = 0; i < score.staffGroups.length; i++)
            row(
              'Part ${i + 1}',
              [
                score.staffGroups[i].name ??
                    score.staffGroups[i].staves.first.name ??
                    'Unnamed',
                '${score.staffGroups[i].staves.length} '
                    'staff${score.staffGroups[i].staves.length == 1 ? '' : 's'}',
                for (final staff in score.staffGroups[i].staves)
                  if (staff.isTablature)
                    'tab: ${staff.effectiveTabTuning.name}',
              ].join(' · '),
            ),
          heading('Counts'),
          row('Bars', '${stats.measures}'),
          row('Staves', '${stats.staves}'),
          row('Notes', '${stats.notes}'),
          row('Chords', '${stats.chords}'),
          row('Rests', '${stats.rests}'),
          if (stats.syllables > 0) row('Syllables', '${stats.syllables}'),
          if (duration > 0) row('Duration', '$minutes:$seconds'),
        ],
        heading('Import warnings (${doc.warnings.length})'),
        if (doc.warnings.isEmpty)
          const Text('None: the importer kept everything it read.')
        else
          for (final warning in doc.warnings.take(60))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('• $warning', style: theme.textTheme.bodySmall),
            ),
        if (doc.warnings.length > 60)
          Text('…and ${doc.warnings.length - 60} more.'),
        if (lastExport != null) ...[
          heading('Last export'),
          Text(lastExport!),
          const SizedBox(height: 4),
          if (exportWarnings.isEmpty)
            const Text('No export notes.')
          else
            for (final warning in exportWarnings.take(60))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('• $warning', style: theme.textTheme.bodySmall),
              ),
        ],
      ],
    );
  }
}

class _ExportDialog extends StatelessWidget {
  const _ExportDialog({required this.targets, required this.chant});

  final List<ExportTarget> targets;
  final bool chant;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Download as'),
      contentPadding: const EdgeInsets.fromLTRB(0, 12, 0, 0),
      content: SizedBox(
        width: 440,
        child: ListView(
          key: const ValueKey('export-list'),
          shrinkWrap: true,
          children: [
            if (chant)
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                  'Chant has its own model: it is saved as MIDI. The other '
                  'formats are offered for scores in common notation.',
                ),
              ),
            for (final target in targets)
              ListTile(
                key: ValueKey(target.id),
                leading: Icon(
                  target.rendered == RenderedExport.png ||
                          target.rendered == RenderedExport.svg
                      ? Icons.image
                      : target.rendered != null
                          ? Icons.picture_as_pdf
                          : target.format?.name == 'midi'
                              ? Icons.piano
                              : Icons.description,
                ),
                title: Text('${target.label}  (.${target.extension})'),
                subtitle: Text(target.description),
                onTap: () => Navigator.of(context).pop(target),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _PasteDialog extends StatefulWidget {
  const _PasteDialog({required this.formats});

  /// (enum name or "gabc", label).
  final List<(String, String)> formats;

  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  final TextEditingController _text = TextEditingController();
  String _format = '';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Paste a score'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              key: const ValueKey('paste-format'),
              initialValue: _format,
              decoration: const InputDecoration(labelText: 'Format'),
              items: [
                const DropdownMenuItem(
                  value: '',
                  child: Text('Detect automatically'),
                ),
                for (final (name, label) in widget.formats)
                  DropdownMenuItem(value: name, child: Text(label)),
              ],
              onChanged: (value) => setState(() => _format = value ?? ''),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('paste-text'),
              controller: _text,
              autofocus: true,
              minLines: 8,
              maxLines: 14,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'X:1\nT:My tune\nM:4/4\nK:C\nCDEF GABc|',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('paste-open'),
          onPressed: () => Navigator.of(context).pop((_text.text, _format)),
          child: const Text('Open'),
        ),
      ],
    );
  }
}
