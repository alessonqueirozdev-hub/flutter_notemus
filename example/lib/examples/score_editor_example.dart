// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart'
    show SelectableText, showDialog, AlertDialog, TextButton;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;

import '../widgets/editor_palette.dart';
import '../widgets/showcase_shell.dart';

/// A notation editor built on [EditableScore] and [ScoreEditorController].
///
/// Everything here goes through the `EditSession` in `notemus_core`: the
/// palette buttons call the same commands as the keyboard shortcuts, undo and
/// redo restore the exact score, and "Export MusicXML" writes the edited
/// staff out with the package's own exporter.
class ScoreEditorExample extends StatefulWidget {
  const ScoreEditorExample({super.key});

  @override
  State<ScoreEditorExample> createState() => _ScoreEditorExampleState();
}

class _ScoreEditorExampleState extends State<ScoreEditorExample> {
  static const _accent = Color(0xFF7C3AED);

  late final ScoreEditorController _controller = ScoreEditorController.forStaff(
    _seed(),
  );
  final FocusNode _focus = FocusNode();

  EditSession get _session => _controller.session;

  static Staff _seed() {
    final staff = Staff();
    for (var bar = 0; bar < 4; bar++) {
      final m = Measure();
      if (bar == 0) {
        m.elements
          ..add(Clef(clefType: ClefType.treble))
          ..add(KeySignature(1))
          ..add(TimeSignature(numerator: 4, denominator: 4));
      }
      m.elements.add(Rest(duration: const MusicDuration(DurationType.whole)));
      staff.add(m);
    }
    return staff;
  }

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChange);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChange);
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChange() => setState(() {});

  /// Runs [action], ignoring a command that does not apply here, and gives
  /// the keyboard back to the score.
  void _run(void Function() action) {
    try {
      action();
    } on EditException catch (e) {
      _toast(e.message);
    }
    _focus.requestFocus();
  }

  void _toast(String message) {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _export() {
    final xml = MusicXMLParser.staffToMusicXML(_session.staves.first);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('MusicXML'),
        content: SizedBox(
          width: 560,
          height: 420,
          child: SingleChildScrollView(
            child: SelectableText(
              xml,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: xml)),
            child: const Text('Copy'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final input = _session.input;
    final inserting = input.isInserting;
    return ExampleShowcasePage(
      title: 'Score Editor',
      subtitle:
          'Select, enter and edit notes with the pointer or the keyboard. '
          'Every change is one undo step.',
      accentColor: _accent,
      children: [
        const ShowcaseInfoBanner(
          title: 'Two states, as in every notation editor',
          description:
              'In selection mode a click selects and letters are commands '
              '(F fermata, B breath, G grace note, S slur, T tie). Press N for '
              'insertion mode: a caret shows where the next note goes, A–G '
              'write pitches in the nearest octave and with the key, 1–7 set '
              'the duration (7 = whole), 0 writes a rest, . a dot, ↑/↓ move by '
              'semitone, Ctrl+↑/↓ by octave. Esc goes back. Drag a note to '
              'change its pitch; drag on empty space to select a range. '
              'Ctrl+Z / Ctrl+Y undo and redo, Ctrl+C / X / V copy, cut and '
              'paste.',
          accentColor: _accent,
        ),
        ExampleSectionCard(
          title: 'Palette',
          description: inserting
              ? 'Insertion mode — voice ${input.voice}, next note: '
                  '${input.duration.type.name}${'.' * input.duration.dots}'
              : 'Selection mode — click a note, or press N to write.',
          accentColor: _accent,
          child: EditorPalette(
            controller: _controller,
            run: _run,
            accentColor: _accent,
            trailing: [
              Padding(
                padding: const EdgeInsets.only(right: 6, bottom: 6),
                child: CupertinoButton(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: Size.zero,
                  color: const Color(0xFFF1F5F9),
                  onPressed: _export,
                  child: const Text(
                    'Export MusicXML',
                    style: TextStyle(fontSize: 14, color: Color(0xFF0F172A)),
                  ),
                ),
              ),
            ],
          ),
        ),
        ExampleSectionCard(
          title: 'Score',
          description: 'Click to focus, then use the keyboard.',
          accentColor: _accent,
          child: SizedBox(
            height: 340,
            child: EditableScore(
              controller: _controller,
              focusNode: _focus,
              autofocus: true,
              staffSpace: 11,
            ),
          ),
        ),
      ],
    );
  }
}
