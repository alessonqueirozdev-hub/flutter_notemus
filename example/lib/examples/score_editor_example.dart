// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart'
    show Colors, SelectableText, Tooltip, showDialog, AlertDialog, TextButton;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;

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

  Widget _button(
    String label, {
    required VoidCallback? onPressed,
    String? tooltip,
    bool selected = false,
  }) {
    final button = CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      minimumSize: Size.zero,
      color: selected ? _accent : const Color(0xFFF1F5F9),
      onPressed: onPressed,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 14,
          color: selected ? Colors.white : const Color(0xFF0F172A),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(right: 6, bottom: 6),
      child:
          tooltip == null ? button : Tooltip(message: tooltip, child: button),
    );
  }

  static const _durations = [
    (7, 'Whole', DurationType.whole),
    (6, 'Half', DurationType.half),
    (5, 'Quarter', DurationType.quarter),
    (4, 'Eighth', DurationType.eighth),
    (3, '16th', DurationType.sixteenth),
    (2, '32nd', DurationType.thirtySecond),
  ];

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
          child: Wrap(
            children: [
              _button(
                inserting ? 'Esc  Select' : 'N  Write',
                selected: inserting,
                onPressed: () => _run(
                  inserting
                      ? _session.exitInsertMode
                      : _session.enterInsertMode,
                ),
              ),
              for (final (key, name, type) in _durations)
                _button(
                  '$key  $name',
                  selected: input.duration.type == type,
                  onPressed: () => _run(() => _session.durationKey(key)),
                ),
              _button('.  Dot', onPressed: () => _run(_session.toggleDot)),
              _button(
                '0  Rest',
                onPressed: inserting ? () => _run(_session.enterRest) : null,
              ),
              _button('♯',
                  tooltip: 'Sharpen',
                  onPressed: () => _run(_session.raiseAccidental)),
              _button('♭',
                  tooltip: 'Flatten',
                  onPressed: () => _run(_session.lowerAccidental)),
              _button('♮',
                  tooltip: 'Natural',
                  onPressed: () => _run(() => _session.setAlter(0))),
              _button('T  Tie', onPressed: () => _run(_session.toggleTie)),
              _button('3  Triplet',
                  onPressed: () => _run(() => _session.makeTuplet(3, 2))),
              _button(
                'Staccato',
                onPressed: () => _run(
                  () => _session.toggleArticulation(ArticulationType.staccato),
                ),
              ),
              _button(
                'Accent',
                onPressed: () => _run(
                  () => _session.toggleArticulation(ArticulationType.accent),
                ),
              ),
              _button('p',
                  onPressed: () =>
                      _run(() => _session.addDynamic(DynamicType.p))),
              _button('f',
                  onPressed: () =>
                      _run(() => _session.addDynamic(DynamicType.f))),
              _button('Slur', onPressed: () => _run(_session.addSlur)),
              _button('Delete',
                  onPressed: () => _run(_session.deleteSelection)),
              for (var v = 1; v <= 2; v++)
                _button(
                  'Voice $v',
                  selected: input.voice == v,
                  onPressed: () => _run(() => _session.setVoice(v)),
                ),
              _button('+ Bar',
                  onPressed: () => _run(() => _session.appendMeasures(1))),
              _button(
                '3/4',
                tooltip: 'Change the meter from the selected bar',
                onPressed: () => _run(() => _session.setTimeSignature(3, 4)),
              ),
              _button(
                '↶  Undo',
                tooltip: _session.undoLabel,
                onPressed:
                    _session.canUndo ? () => _run(() => _session.undo()) : null,
              ),
              _button(
                '↷  Redo',
                tooltip: _session.redoLabel,
                onPressed:
                    _session.canRedo ? () => _run(() => _session.redo()) : null,
              ),
              _button(
                'Colour selection',
                tooltip: 'Per-note colour (#23)',
                onPressed: () => _run(() {
                  _controller.highlight(
                    _session.selectedElements().map((r) => r.element),
                    const Color(0xFFDC2626),
                  );
                }),
              ),
              _button('Export MusicXML', onPressed: _export),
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
