// The playground's edit mode: the loaded score in `EditableScore`, with the
// Score Editor page's palette, undo/redo and keyboard shortcuts. Loaded on
// demand (`deferred as editor`).
//
// The session edits the playground's score in place, so leaving edit mode
// shows, plays and exports the edited music.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;

import '../widgets/editor_palette.dart';

class PlaygroundEditor extends StatefulWidget {
  const PlaygroundEditor({
    super.key,
    required this.score,
    required this.onChanged,
    this.dark = false,
    this.staffSpace = 11,
  });

  final Score score;

  /// Called after every edit (and undo/redo).
  final VoidCallback onChanged;
  final bool dark;
  final double staffSpace;

  @override
  State<PlaygroundEditor> createState() => _PlaygroundEditorState();
}

class _PlaygroundEditorState extends State<PlaygroundEditor> {
  late final ScoreEditorController _controller = ScoreEditorController(
    widget.score,
  );
  final FocusNode _focus = FocusNode(debugLabel: 'Score editor');
  int _staff = 0;
  int _revision = 0;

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

  void _onChange() {
    setState(() {});
    if (_controller.revision != _revision) {
      _revision = _controller.revision;
      widget.onChanged();
    }
  }

  void _run(void Function() action) {
    try {
      action();
    } on EditException catch (e) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final staves = widget.score.allStaves;
    final input = _controller.session.input;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (staves.length > 1)
                DropdownButton<int>(
                  value: _staff,
                  onChanged: (value) => setState(() => _staff = value ?? 0),
                  items: [
                    for (var i = 0; i < staves.length; i++)
                      DropdownMenuItem(
                        value: i,
                        child: Text(
                          'Staff ${i + 1}'
                          '${staves[i].name == null ? '' : ': ${staves[i].name}'}',
                        ),
                      ),
                  ],
                ),
              Text(
                input.isInserting
                    ? 'Insertion mode: voice ${input.voice}, next note '
                        '${input.duration.type.name}'
                        '${'.' * input.duration.dots}. Esc to select.'
                    : 'Selection mode: click a note, or press N to write. '
                        'Ctrl+Z / Ctrl+Y undo and redo.',
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: EditorPalette(
            controller: _controller,
            run: _run,
            accentColor: scheme.primary,
            dark: widget.dark,
          ),
        ),
        Expanded(
          child: Semantics(
            label: 'Editable score, staff ${_staff + 1}. '
                'Use the keyboard shortcuts to write and edit notes.',
            child: EditableScore(
              key: ValueKey(_staff),
              controller: _controller,
              staffIndex: _staff,
              focusNode: _focus,
              autofocus: true,
              staffSpace: widget.staffSpace,
              theme: widget.dark
                  ? MusicScoreTheme.dark()
                  : const MusicScoreTheme(),
            ),
          ),
        ),
      ],
    );
  }
}
