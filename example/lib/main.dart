import 'dart:ui' show PointerDeviceKind;

// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart'
    show
        Theme,
        ThemeData,
        ColorScheme,
        ErrorWidget,
        FlutterErrorDetails,
        SelectableText;
import 'package:flutter_localizations/flutter_localizations.dart';

import 'gallery/gallery_loader.dart' as gallery;
import 'playground/playground_page.dart';
import 'showcase_bootstrap.dart';

/// The release this gallery was built from.
///
/// It was written out by hand in three places and said **2.6.0** for two
/// releases after that — a showcase advertising a version older than the
/// package it ships with, which is the first thing a visitor reads and the
/// last thing anyone remembers to update. One constant now.
///
/// It is still a constant rather than something read from `pubspec.yaml`,
/// because the example is a separate package and cannot see the parent's
/// pubspec at build time without a generator. Bumping it belongs in the
/// release checklist.
const String kShowcaseRelease = '3.0.0';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // In a release build Flutter's default ErrorWidget paints a plain GREY
  // RECTANGLE and says nothing. That is a reasonable default for a shipped app
  // and a terrible one for a showcase: a reviewer looking at this gallery on
  // GitHub Pages sees an empty panel and can only report "this page is blank",
  // which is exactly what happened. A demo whose whole purpose is to show what
  // the engine does must say what went wrong when it does not.
  ErrorWidget.builder = (FlutterErrorDetails details) => _ExampleErrorView(
        details: details,
      );

  // Start fetching the importers and the first sample while the fonts load.
  PlaygroundPage.warmUp(Uri.base);

  runApp(const MusicNotationApp());
}

/// Replaces the grey box with the exception and the first frames of its stack.
class _ExampleErrorView extends StatelessWidget {
  final FlutterErrorDetails details;

  const _ExampleErrorView({required this.details});

  @override
  Widget build(BuildContext context) {
    final stack = details.stack
        ?.toString()
        .split(String.fromCharCode(10))
        .where((l) => l.trim().isNotEmpty)
        .take(12)
        .join(String.fromCharCode(10));
    return Container(
      color: const Color(0xFFFEF2F2),
      padding: const EdgeInsets.all(20),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'This example failed to build',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: Color(0xFF991B1B),
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Please report this, with the text below.',
              style: TextStyle(fontSize: 13, color: Color(0xFF7F1D1D)),
            ),
            const SizedBox(height: 14),
            SelectableText(
              details.exceptionAsString(),
              style: const TextStyle(
                fontFamily: 'monospace',
                fontFamilyFallback: ['Menlo', 'Consolas', 'Courier New'],
                fontSize: 12,
                height: 1.5,
                color: Color(0xFF450A0A),
              ),
            ),
            if (stack != null) ...[
              const SizedBox(height: 14),
              SelectableText(
                stack,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontFamilyFallback: ['Menlo', 'Consolas', 'Courier New'],
                  fontSize: 11,
                  height: 1.45,
                  color: Color(0xFF7F1D1D),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class MusicNotationApp extends StatelessWidget {
  const MusicNotationApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const CupertinoApp(
      debugShowCheckedModeBanner: false,
      title: 'Notemus Playground',
      scrollBehavior: _AppScrollBehavior(),
      localizationsDelegates: [
        // ignore: deprecated_member_use
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        // ignore: deprecated_member_use
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: [
        Locale('en'),
        Locale('pt', 'BR'),
      ],
      theme: CupertinoThemeData(
        brightness: Brightness.light,
        primaryColor: Color(0xFF0F766E),
        scaffoldBackgroundColor: Color(0xFFF7F1E8),
        barBackgroundColor: Color(0xFFF7F1E8),
        textTheme: CupertinoTextThemeData(
          navTitleTextStyle: TextStyle(
            color: Color(0xFF111827),
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
          navLargeTitleTextStyle: TextStyle(
            color: Color(0xFF111827),
            fontSize: 32,
            fontWeight: FontWeight.w800,
          ),
          textStyle: TextStyle(
            color: Color(0xFF1F2937),
            fontSize: 16,
          ),
        ),
      ),
      builder: _materialBridge,
      home: _BootstrapGate(),
    );
  }

  static Widget _materialBridge(BuildContext context, Widget? child) {
    return Theme(
      data: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF7F1E8),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0F766E),
          brightness: Brightness.light,
          surface: const Color(0xFFF7F1E8),
        ),
      ),
      child: child ?? const SizedBox.shrink(),
    );
  }
}

class _BootstrapGate extends StatefulWidget {
  const _BootstrapGate();

  @override
  State<_BootstrapGate> createState() => _BootstrapGateState();
}

class _BootstrapGateState extends State<_BootstrapGate> {
  late Future<void> _bootstrapFuture;

  @override
  void initState() {
    super.initState();
    _bootstrapFuture = ensureShowcaseAssetsLoaded();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _bootstrapFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const _BootstrapLoadingView();
        }

        if (snapshot.hasError) {
          return _BootstrapErrorView(
            error: snapshot.error,
            onRetry: _retryBootstrap,
          );
        }

        return PlaygroundPage(
          onOpenExamples: () => Navigator.of(context).push(
            CupertinoPageRoute<void>(
              builder: (context) => MainScreen(
                onBack: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
        );
      },
    );
  }

  void _retryBootstrap() {
    setState(() {
      invalidateShowcaseAssetsCache();
      _bootstrapFuture = ensureShowcaseAssetsLoaded();
    });
  }
}

class _BootstrapLoadingView extends StatelessWidget {
  const _BootstrapLoadingView();

  @override
  Widget build(BuildContext context) {
    final theme = CupertinoTheme.of(context);

    return DecoratedBox(
      decoration: const BoxDecoration(color: Color(0xFFF7F1E8)),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CupertinoActivityIndicator(radius: 16),
            const SizedBox(height: 18),
            Text(
              'Preparing the $kShowcaseRelease showcase...',
              style: theme.textTheme.navTitleTextStyle.copyWith(
                color: const Color(0xFF111827),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Loading engraving assets and notation metadata.',
              style: theme.textTheme.textStyle.copyWith(
                color: const Color(0xFF4B5563),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BootstrapErrorView extends StatelessWidget {
  final Object? error;
  final VoidCallback onRetry;

  const _BootstrapErrorView({
    required this.error,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final theme = CupertinoTheme.of(context);

    return DecoratedBox(
      decoration: const BoxDecoration(color: Color(0xFFF7F1E8)),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Container(
            margin: const EdgeInsets.all(24),
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBF7),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: const Color(0x1F0F172A)),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x140F172A),
                  blurRadius: 24,
                  offset: Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'The example gallery could not finish loading.',
                  style: theme.textTheme.navTitleTextStyle.copyWith(
                    color: const Color(0xFF111827),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'The app stayed responsive, but one of the required notation assets failed during startup.',
                  style: theme.textTheme.textStyle.copyWith(
                    color: const Color(0xFF4B5563),
                    height: 1.4,
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8E8E0),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Text(
                      '$error',
                      style: theme.textTheme.textStyle.copyWith(
                        color: const Color(0xFF7C2D12),
                        fontSize: 14,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                CupertinoButton.filled(
                  onPressed: onRetry,
                  child: const Text('Retry loading'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The gallery of focused example pages, one feature each. Reached from the
/// playground's "Examples" button (or `?examples`); the pages themselves are
/// a deferred library, fetched when the gallery first opens.
class MainScreen extends StatefulWidget {
  const MainScreen({super.key, this.onBack});

  /// Goes back to the playground; no back button when null.
  final VoidCallback? onBack;

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  late final List<_ExampleEntry> _entries = [
    _ExampleEntry(
      category: 'Fundamentals',
      title: 'Clefs',
      subtitle: 'Treble, bass, alto, tenor, percussion, and tablature.',
      icon: CupertinoIcons.music_note,
      accentColor: const Color(0xFFB45309),
      builder: () => gallery.buildExample('ClefsExample'),
    ),
    _ExampleEntry(
      category: 'Fundamentals',
      title: 'Key Signatures',
      subtitle: 'Sharps, flats, and modal signature layouts.',
      icon: CupertinoIcons.plusminus,
      accentColor: const Color(0xFF7C3AED),
      builder: () => gallery.buildExample('KeySignaturesExample'),
    ),
    _ExampleEntry(
      category: 'Fundamentals',
      title: 'Rhythmic Figures',
      subtitle: 'Core durations and readability across note values.',
      icon: CupertinoIcons.clock,
      accentColor: const Color(0xFF0369A1),
      builder: () => gallery.buildExample('RhythmicFiguresExample'),
    ),
    _ExampleEntry(
      category: 'Fundamentals',
      title: 'Dots and Ledger Lines',
      subtitle: 'Augmentation dots and staff extensions.',
      icon: CupertinoIcons.ellipsis_circle,
      accentColor: const Color(0xFF4F46E5),
      builder: () => gallery.buildExample('DotsAndLedgersExample'),
    ),
    _ExampleEntry(
      category: 'Fundamentals',
      title: 'Accidentals',
      subtitle: 'Chromatic signs with optical spacing.',
      icon: CupertinoIcons.add_circled_solid,
      accentColor: const Color(0xFF0F766E),
      builder: () => gallery.buildExample('AccidentalsExample'),
    ),
    _ExampleEntry(
      category: 'Fundamentals',
      title: 'Cautionary Accidentals',
      subtitle: 'Reminder accidentals in parentheses and editorial brackets.',
      icon: CupertinoIcons.exclamationmark_circle,
      accentColor: const Color(0xFF9333EA),
      builder: () => gallery.buildExample('CautionaryAccidentalsExample'),
    ),
    _ExampleEntry(
      category: 'Fundamentals',
      title: 'Chords',
      subtitle: 'Clusters, intervals, stems, and notehead offsets.',
      icon: CupertinoIcons.square_grid_2x2,
      accentColor: const Color(0xFF9333EA),
      builder: () => gallery.buildExample('ChordsExample'),
    ),
    _ExampleEntry(
      category: 'Fundamentals',
      title: 'Beaming',
      subtitle: 'Grouped beams and slope handling.',
      icon: CupertinoIcons.link_circle,
      accentColor: const Color(0xFF2563EB),
      builder: () => gallery.buildExample('BeamingShowcase'),
    ),
    _ExampleEntry(
      category: 'Fundamentals',
      title: 'Compound Meters',
      subtitle: '3/8, 6/8, 9/8 and 12/8 with their 3+3 beam grouping.',
      icon: CupertinoIcons.chart_bar_alt_fill,
      accentColor: const Color(0xFF0369A1),
      builder: () => gallery.buildExample('CompoundMeterExample'),
    ),
    _ExampleEntry(
      category: 'Fundamentals',
      title: 'Tuplets',
      subtitle: 'Clear bracket clearance, ratios, rests, and beam groupings.',
      icon: CupertinoIcons.number_circle,
      accentColor: const Color(0xFFB45309),
      builder: () => gallery.buildExample('TupletsExample'),
    ),
    _ExampleEntry(
      category: 'Expression',
      title: 'Articulations',
      subtitle: 'Accent families, tenuto, staccato, and stem-aware placement.',
      icon: CupertinoIcons.star_fill,
      accentColor: const Color(0xFF0EA5E9),
      builder: () => gallery.buildExample('ArticulationsExample'),
    ),
    _ExampleEntry(
      category: 'Expression',
      title: 'Ornaments',
      subtitle: 'Trills, mordents, arpeggios, fermatas, and jazz effects.',
      icon: CupertinoIcons.music_note_2,
      accentColor: const Color(0xFF16A34A),
      builder: () => gallery.buildExample('OrnamentsExample'),
    ),
    _ExampleEntry(
      category: 'Expression',
      title: 'Grace Notes',
      subtitle: 'Compact grace slurs, accidentals, and chord resolutions.',
      icon: CupertinoIcons.music_note,
      accentColor: const Color(0xFF0F766E),
      builder: () => gallery.buildExample('GraceNotesExample'),
    ),
    _ExampleEntry(
      category: 'Expression',
      title: 'Slurs and Ties',
      subtitle: 'Head-to-head phrasing, chord ties, and arcs that no longer '
          'run off the top of the page.',
      icon: CupertinoIcons.link,
      accentColor: const Color(0xFF0F4C81),
      builder: () => gallery.buildExample('SlursTiesExample'),
    ),
    _ExampleEntry(
      category: 'Expression',
      title: 'Dynamics',
      subtitle: 'Dynamic marks and expressive contrast.',
      icon: CupertinoIcons.speaker_3,
      accentColor: const Color(0xFFC2410C),
      builder: () => gallery.buildExample('DynamicsExample'),
    ),
    _ExampleEntry(
      category: 'Expression',
      title: 'Tempo and Agogics',
      subtitle: 'Tempo text, breath marks, and agogic signs.',
      icon: CupertinoIcons.speedometer,
      accentColor: const Color(0xFFF97316),
      builder: () => gallery.buildExample('TempoAgogicsExample'),
    ),
    _ExampleEntry(
      category: 'Expression',
      title: 'Lyrics and Text',
      subtitle: 'Syllabification, verses, tempo text, and expressive marks.',
      icon: CupertinoIcons.text_quote,
      accentColor: const Color(0xFF2563EB),
      builder: () => gallery.buildExample('LyricsTextExample'),
    ),
    _ExampleEntry(
      category: 'Expression',
      title: 'Repeats',
      subtitle: 'Repeat signs, navigation symbols, and form cues.',
      icon: CupertinoIcons.repeat,
      accentColor: const Color(0xFFB91C1C),
      builder: () => gallery.buildExample('RepeatsExample'),
    ),
    _ExampleEntry(
      category: 'Advanced',
      title: 'Polyphony',
      subtitle: 'Two-voice notation and independent stem directions.',
      icon: CupertinoIcons.square_stack_3d_up,
      accentColor: const Color(0xFF0D9488),
      builder: () => gallery.buildExample('PolyphonyExampleWidget'),
    ),
    _ExampleEntry(
      category: 'Advanced',
      title: 'Grand Staff & Scores',
      subtitle: 'Brace/bracket groups, full scores, and cross-staff beaming.',
      icon: CupertinoIcons.rectangle_stack,
      accentColor: const Color(0xFF7C2D12),
      builder: () => gallery.buildExample('GrandStaffExample'),
    ),
    _ExampleEntry(
      category: 'Advanced',
      title: 'Cross-Staff Alignment',
      subtitle: 'Different rhythms per hand, aligned on a shared onset grid.',
      icon: CupertinoIcons.arrow_left_right,
      accentColor: const Color(0xFF7C3AED),
      builder: () => gallery.buildExample('CrossStaffAlignmentExample'),
    ),
    _ExampleEntry(
      category: 'Advanced',
      title: 'Octave Marks',
      subtitle: 'Ottava lines with improved contrast and bracket visibility.',
      icon: CupertinoIcons.arrow_up_arrow_down,
      accentColor: const Color(0xFF4338CA),
      builder: () => gallery.buildExample('OctaveMarksExample'),
    ),
    _ExampleEntry(
      category: 'Advanced',
      title: 'Volta Brackets',
      subtitle: 'Alternate endings and navigation spans.',
      icon: CupertinoIcons.return_icon,
      accentColor: const Color(0xFFBE185D),
      builder: () => gallery.buildExample('VoltaBracketsExample'),
    ),
    _ExampleEntry(
      category: 'Advanced',
      title: 'Complete Piece',
      subtitle: 'A polished end-to-end engraving walkthrough.',
      icon: CupertinoIcons.music_albums,
      accentColor: const Color(0xFF0F766E),
      builder: () => gallery.buildExample('CompleteMusicPieceExample'),
    ),
    _ExampleEntry(
      category: 'Advanced',
      title: 'JSON Import',
      subtitle: 'Professional JSON-driven score rendering.',
      icon: CupertinoIcons.doc_text,
      accentColor: const Color(0xFF1D4ED8),
      builder: () => gallery.buildExample('ProfessionalJsonExample'),
    ),
    _ExampleEntry(
      category: 'Notation Systems',
      title: 'Jianpu (Numbered Notation)',
      subtitle: 'GB/T 46845-2025 numbered notation rendered from the model.',
      icon: CupertinoIcons.number,
      accentColor: const Color(0xFFB91C1C),
      builder: () => gallery.buildExample('JianpuExample'),
    ),
    _ExampleEntry(
      category: 'Notation Systems',
      title: 'Gregorian Chant',
      subtitle: 'Square notation in the Greciliae font, imported from GABC.',
      icon: CupertinoIcons.book,
      accentColor: const Color(0xFF92400E),
      builder: () => gallery.buildExample('GregorianChantExample'),
    ),
    _ExampleEntry(
      category: 'Scores & Layout',
      title: 'Ensemble Scores',
      subtitle: 'Several StaffGroups on one grid, with braces and brackets.',
      icon: CupertinoIcons.rectangle_grid_1x2,
      accentColor: const Color(0xFF1D4ED8),
      builder: () => gallery.buildExample('EnsembleScoreExample'),
    ),
    _ExampleEntry(
      category: 'Scores & Layout',
      title: 'Long Scores and Wrapping',
      subtitle: 'Multi-system breaks, restated clefs, and paginated export.',
      icon: CupertinoIcons.doc_on_doc,
      accentColor: const Color(0xFF0F766E),
      builder: () => gallery.buildExample('LongScoreExportExample'),
    ),
    _ExampleEntry(
      category: 'Scores & Layout',
      title: 'Theming',
      subtitle: 'Every colour role, switchable live, and the text-font hatch.',
      icon: CupertinoIcons.paintbrush,
      accentColor: const Color(0xFF0891B2),
      builder: () => gallery.buildExample('ThemingExample'),
    ),
    _ExampleEntry(
      category: 'Interoperability',
      title: 'Score Editor',
      subtitle: 'Select, write and edit notes with the pointer or keyboard; '
          'undo, redo and export to MusicXML.',
      icon: CupertinoIcons.music_note_2,
      accentColor: const Color(0xFF7C3AED),
      builder: () => gallery.buildExample('ScoreEditorExample'),
    ),
    _ExampleEntry(
      category: 'Interoperability',
      title: 'Live Editor',
      subtitle: 'Type JSON, MusicXML or MEI and watch the staff re-render.',
      icon: CupertinoIcons.pencil_outline,
      accentColor: const Color(0xFF7C3AED),
      builder: () => gallery.buildExample('LiveEditorExample'),
    ),
    _ExampleEntry(
      category: 'Interoperability',
      title: 'MusicXML Import and Export',
      subtitle: 'A document in, a document out, and the round trip shown.',
      icon: CupertinoIcons.arrow_2_squarepath,
      accentColor: const Color(0xFF047857),
      builder: () => gallery.buildExample('MusicXmlInteropExample'),
    ),
    _ExampleEntry(
      category: 'Interoperability',
      title: 'MEI Import',
      subtitle: 'CMN from MEI v5, with octave clefs and transposing parts.',
      icon: CupertinoIcons.arrow_down_doc,
      accentColor: const Color(0xFF6D28D9),
      builder: () => gallery.buildExample('MeiInteropExample'),
    ),
    _ExampleEntry(
      category: 'Interoperability',
      title: 'MIDI Export',
      subtitle: 'Staff to MidiSequence to the bytes of a .mid file.',
      icon: CupertinoIcons.waveform,
      accentColor: const Color(0xFFB91C1C),
      builder: () => gallery.buildExample('MidiExportExample'),
    ),
    _ExampleEntry(
      category: 'Interoperability',
      title: 'Transposing Parts and Tablature',
      subtitle: 'Written pitch against sounding pitch, and fret notation.',
      icon: CupertinoIcons.arrow_up_arrow_down,
      accentColor: const Color(0xFF9333EA),
      builder: () => gallery.buildExample('TransposingAndTabExample'),
    ),
    _ExampleEntry(
      category: 'Interoperability',
      title: 'Diagnostics and Warnings',
      subtitle: 'What the engine says when it cannot do what you asked.',
      icon: CupertinoIcons.exclamationmark_triangle,
      accentColor: const Color(0xFFC2410C),
      builder: () => gallery.buildExample('DiagnosticsExample'),
    ),
    _ExampleEntry(
      category: 'Interaction & Playback',
      title: 'Selection & Hit-Testing',
      subtitle: 'Tap to select; pick a whole bar or a whole voice.',
      icon: CupertinoIcons.hand_point_right,
      accentColor: const Color(0xFF1D4ED8),
      builder: () => gallery.buildExample('SelectionHitTestExample'),
    ),
    _ExampleEntry(
      category: 'Interaction & Playback',
      title: 'Per-Voice Playback',
      subtitle: 'MIDI tracks per voice, with mute and solo.',
      icon: CupertinoIcons.slider_horizontal_3,
      accentColor: const Color(0xFF16A34A),
      builder: () => gallery.buildExample('VoicePlaybackExample'),
    ),
  ];

  int _selectedIndex = 0;
  bool _pagesReady = gallery.isLoaded;
  Object? _pagesError;

  @override
  void initState() {
    super.initState();
    if (!_pagesReady) {
      gallery.load().then(
        (_) {
          if (mounted) setState(() => _pagesReady = true);
        },
        onError: (Object error) {
          if (mounted) setState(() => _pagesError = error);
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentEntry = _entries[_selectedIndex];
    final isWide = MediaQuery.sizeOf(context).width >= 1120;
    final page = AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: KeyedSubtree(
        key: ValueKey(currentEntry.title),
        child: _pagesReady
            ? currentEntry.builder()
            : Center(
                child: _pagesError == null
                    ? const CupertinoActivityIndicator()
                    : Text('The example pages failed to load: $_pagesError'),
              ),
      ),
    );

    if (isWide) {
      return DecoratedBox(
        decoration: const BoxDecoration(color: Color(0xFFF7F1E8)),
        child: Row(
          children: [
            SizedBox(
              width: 360,
              child: _CatalogSidebar(
                onBack: widget.onBack,
                entries: _entries,
                selectedIndex: _selectedIndex,
                onSelect: _selectIndex,
              ),
            ),
            Expanded(child: page),
          ],
        ),
      );
    }

    return DecoratedBox(
      decoration: const BoxDecoration(color: Color(0xFFF7F1E8)),
      child: Stack(
        children: [
          Positioned.fill(child: page),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.topLeft,
                child: CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: _showCatalogSheet,
                  child: Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: const Color(0xF7FFFDFC),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0x1F0F172A)),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x140F172A),
                          blurRadius: 20,
                          offset: Offset(0, 10),
                        ),
                      ],
                    ),
                    child: const Icon(
                      CupertinoIcons.sidebar_left,
                      color: Color(0xFF111827),
                      size: 22,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showCatalogSheet() {
    return showCupertinoModalPopup<void>(
      context: context,
      builder: (context) {
        return Container(
          height: MediaQuery.sizeOf(context).height * 0.82,
          decoration: const BoxDecoration(
            color: Color(0xFFF7F1E8),
            borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
          ),
          child: SafeArea(
            top: false,
            child: _CatalogSidebar(
              onBack: widget.onBack,
              entries: _entries,
              selectedIndex: _selectedIndex,
              onSelect: (index) {
                Navigator.of(context).pop();
                _selectIndex(index);
              },
            ),
          ),
        );
      },
    );
  }

  void _selectIndex(int index) {
    if (index == _selectedIndex) {
      return;
    }
    setState(() => _selectedIndex = index);
  }
}

class _CatalogSidebar extends StatefulWidget {
  final List<_ExampleEntry> entries;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback? onBack;

  const _CatalogSidebar({
    this.onBack,
    required this.entries,
    required this.selectedIndex,
    required this.onSelect,
  });

  @override
  State<_CatalogSidebar> createState() => _CatalogSidebarState();
}

class _CatalogSidebarState extends State<_CatalogSidebar> {
  late final ScrollController _scrollController;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final groupedEntries = <String, List<MapEntry<int, _ExampleEntry>>>{};
    for (int index = 0; index < widget.entries.length; index++) {
      groupedEntries.putIfAbsent(widget.entries[index].category, () => []).add(
            MapEntry(index, widget.entries[index]),
          );
    }

    final textTheme = CupertinoTheme.of(context).textTheme;

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Color(0xFFF8F3EA),
            Color(0xFFF0E8DB),
          ],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: SafeArea(
        child: CupertinoScrollbar(
          controller: _scrollController,
          thumbVisibility: true,
          thickness: 7,
          radius: const Radius.circular(999),
          child: ListView(
            controller: _scrollController,
            primary: false,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
            children: [
              if (widget.onBack != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: CupertinoButton(
                    padding: const EdgeInsets.fromLTRB(4, 0, 12, 12),
                    onPressed: widget.onBack,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(CupertinoIcons.back, size: 20),
                        SizedBox(width: 4),
                        Text('Playground'),
                      ],
                    ),
                  ),
                ),
              _CatalogHeader(totalExamples: widget.entries.length),
              const SizedBox(height: 20),
              for (final category in groupedEntries.entries) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                  child: Text(
                    category.key,
                    style: textTheme.tabLabelTextStyle.copyWith(
                      color: const Color(0xFF6B7280),
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
                for (final entry in category.value)
                  _CatalogTile(
                    entry: entry.value,
                    selected: entry.key == widget.selectedIndex,
                    onTap: () => widget.onSelect(entry.key),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CatalogHeader extends StatelessWidget {
  final int totalExamples;

  const _CatalogHeader({required this.totalExamples});

  @override
  Widget build(BuildContext context) {
    final textTheme = CupertinoTheme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: const LinearGradient(
          colors: [
            Color(0xFF0F766E),
            Color(0xFF0F4C81),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1F0F4C81),
            blurRadius: 28,
            offset: Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0x33FFFFFF),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              'Release $kShowcaseRelease',
              style: textTheme.tabLabelTextStyle.copyWith(
                color: const Color(0xFFFFFFFF),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Curated Showcase',
            style: textTheme.navLargeTitleTextStyle.copyWith(
              color: const Color(0xFFFFFFFF),
              fontSize: 30,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'A curated catalog spanning the fundamentals, expression, '
            'multi-staff scores, interoperability and alternative notation '
            'systems — refreshed for the $kShowcaseRelease release.',
            style: textTheme.textStyle.copyWith(
              color: const Color(0xF2FFFFFF),
              fontSize: 15,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _HeaderChip(label: '$totalExamples focused demos'),
              const _HeaderChip(label: 'Cupertino shell'),
              const _HeaderChip(label: 'White score canvas'),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeaderChip extends StatelessWidget {
  final String label;

  const _HeaderChip({required this.label});

  @override
  Widget build(BuildContext context) {
    final textTheme = CupertinoTheme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0x33FFFFFF),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: textTheme.tabLabelTextStyle.copyWith(
          color: const Color(0xFFFFFFFF),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _CatalogTile extends StatelessWidget {
  final _ExampleEntry entry;
  final bool selected;
  final VoidCallback onTap;

  const _CatalogTile({
    required this.entry,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = selected
        ? entry.accentColor.withValues(alpha: 0.45)
        : const Color(0x120F172A);
    final backgroundColor = selected
        ? entry.accentColor.withValues(alpha: 0.10)
        : const Color(0xEFFFFFFC);
    final textTheme = CupertinoTheme.of(context).textTheme;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor),
      ),
      child: CupertinoButton(
        padding: const EdgeInsets.all(14),
        borderRadius: BorderRadius.circular(20),
        alignment: Alignment.centerLeft,
        onPressed: onTap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: entry.accentColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(entry.icon, color: entry.accentColor, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    style: textTheme.navTitleTextStyle.copyWith(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF111827),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    entry.subtitle,
                    style: textTheme.textStyle.copyWith(
                      fontSize: 14,
                      color: const Color(0xFF4B5563),
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExampleEntry {
  final String category;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accentColor;
  final Widget Function() builder;

  const _ExampleEntry({
    required this.category,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
    required this.builder,
  });
}

class _AppScrollBehavior extends CupertinoScrollBehavior {
  const _AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
        PointerDeviceKind.unknown,
      };
}
