// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' show Colors, Tooltip;
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;

/// The editor palette shared by the Score Editor page and the playground:
/// every button calls the same `EditSession` command as its keyboard
/// shortcut.
class EditorPalette extends StatelessWidget {
  const EditorPalette({
    super.key,
    required this.controller,
    required this.run,
    this.accentColor = const Color(0xFF7C3AED),
    this.dark = false,
    this.trailing = const [],
  });

  /// The editor whose session the buttons drive.
  final ScoreEditorController controller;

  /// Runs a command; the owner reports an [EditException] and gives the
  /// keyboard back to the score.
  final void Function(void Function() action) run;

  final Color accentColor;

  /// Light buttons on a dark page.
  final bool dark;

  /// Buttons appended after the editing ones (export, done...).
  final List<Widget> trailing;

  static const _durations = [
    (7, 'Whole', DurationType.whole),
    (6, 'Half', DurationType.half),
    (5, 'Quarter', DurationType.quarter),
    (4, 'Eighth', DurationType.eighth),
    (3, '16th', DurationType.sixteenth),
    (2, '32nd', DurationType.thirtySecond),
  ];

  Widget _button(
    String label, {
    required VoidCallback? onPressed,
    String? tooltip,
    bool selected = false,
  }) {
    final idle = dark ? const Color(0xFF334155) : const Color(0xFFF1F5F9);
    final ink = dark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
    final button = CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      minimumSize: Size.zero,
      color: selected ? accentColor : idle,
      onPressed: onPressed,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 14,
          color: selected ? Colors.white : ink,
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(right: 6, bottom: 6),
      child:
          tooltip == null ? button : Tooltip(message: tooltip, child: button),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = controller.session;
    final input = session.input;
    final inserting = input.isInserting;
    return Wrap(
      children: [
        _button(
          inserting ? 'Esc  Select' : 'N  Write',
          selected: inserting,
          onPressed: () => run(
            inserting ? session.exitInsertMode : session.enterInsertMode,
          ),
        ),
        for (final (key, name, type) in _durations)
          _button(
            '$key  $name',
            selected: input.duration.type == type,
            onPressed: () => run(() => session.durationKey(key)),
          ),
        _button('.  Dot', onPressed: () => run(session.toggleDot)),
        _button(
          '0  Rest',
          onPressed: inserting ? () => run(session.enterRest) : null,
        ),
        _button('♯',
            tooltip: 'Sharpen', onPressed: () => run(session.raiseAccidental)),
        _button('♭',
            tooltip: 'Flatten', onPressed: () => run(session.lowerAccidental)),
        _button('♮',
            tooltip: 'Natural',
            onPressed: () => run(() => session.setAlter(0))),
        _button('T  Tie', onPressed: () => run(session.toggleTie)),
        _button('3  Triplet',
            onPressed: () => run(() => session.makeTuplet(3, 2))),
        _button(
          'Staccato',
          onPressed: () => run(
            () => session.toggleArticulation(ArticulationType.staccato),
          ),
        ),
        _button(
          'Accent',
          onPressed: () => run(
            () => session.toggleArticulation(ArticulationType.accent),
          ),
        ),
        _button('p',
            onPressed: () => run(() => session.addDynamic(DynamicType.p))),
        _button('f',
            onPressed: () => run(() => session.addDynamic(DynamicType.f))),
        _button('Slur', onPressed: () => run(session.addSlur)),
        _button('Delete', onPressed: () => run(session.deleteSelection)),
        for (var v = 1; v <= 2; v++)
          _button(
            'Voice $v',
            selected: input.voice == v,
            onPressed: () => run(() => session.setVoice(v)),
          ),
        _button('+ Bar', onPressed: () => run(() => session.appendMeasures(1))),
        _button(
          '3/4',
          tooltip: 'Change the meter from the selected bar',
          onPressed: () => run(() => session.setTimeSignature(3, 4)),
        ),
        _button(
          '↶  Undo',
          tooltip: session.undoLabel,
          onPressed: session.canUndo ? () => run(() => session.undo()) : null,
        ),
        _button(
          '↷  Redo',
          tooltip: session.redoLabel,
          onPressed: session.canRedo ? () => run(() => session.redo()) : null,
        ),
        _button(
          'Colour selection',
          tooltip: 'Per-note colour (#23)',
          onPressed: () => run(() {
            controller.highlight(
              session.selectedElements().map((r) => r.element),
              const Color(0xFFDC2626),
            );
          }),
        ),
        ...trailing,
      ],
    );
  }
}
