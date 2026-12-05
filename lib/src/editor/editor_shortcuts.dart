// The keyboard of a notation editor, on desktop and web.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show KeyEventResult;
import 'package:notemus_core/notemus_core.dart'
    show
        ClipboardCommands,
        DurationType,
        EditException,
        EditorMode,
        MarkCommands,
        MusicDuration,
        NoteEntryCommands,
        NoteInputState,
        OrnamentType,
        Pitch,
        ScoreClipboard;

import 'score_editor_controller.dart';

/// Turns key presses into editor commands, following the conventions every
/// notation editor shares.
///
/// The rule that resolves the rest: **in insertion mode a letter is always a
/// pitch; in selection mode the same letter is a command.** That is how `F`
/// is "F" in one state and "fermata" in the other without ambiguity.
///
/// | Key | Selection mode | Insertion mode |
/// |---|---|---|
/// | `N` | enter insertion mode | — |
/// | `Esc` | clear the selection | leave insertion mode |
/// | `A`–`G` | `F` fermata, `G` grace note, `B` breath | write that pitch |
/// | Shift+`A`–`G` | — | add the pitch to the chord |
/// | Ctrl+Shift+`A`–`G` | — | insert the pitch, pushing the music on |
/// | `1`–`8` | set the selected duration | set the next duration |
/// | `.` | toggle a dot | toggle a dot |
/// | `0` | — | write a rest |
/// | `T` | tie | tie |
/// | `S` | slur | — |
/// | `J` | respell | respell |
/// | `Q` | triplet | triplet |
/// | Alt+`1`–`9` | add an interval above (Shift: below) | same |
/// | ↑ / ↓ | semitone up / down | same, on the last note |
/// | Ctrl+↑ / ↓ | octave up / down | same |
/// | Alt+Shift+↑ / ↓ | diatonic step up / down | same |
/// | Alt+↑ / ↓ | next note up / down in the chord | — |
/// | ← / → | previous / next element (Shift extends) | move the cursor |
/// | Ctrl+← / → | previous / next measure | same |
/// | Delete, Backspace | delete (rests remain) | — |
/// | `+` / `-` | sharpen / flatten | same |
/// | Ctrl+Z, Ctrl+Y, Ctrl+Shift+Z | undo, redo | same |
/// | Ctrl+C / X / V | copy / cut / paste | — |
/// | Ctrl+A | select all | — |
/// | Ctrl+Alt+`1`–`4` | voice 1–4 | same |
///
/// On macOS, Cmd works wherever Ctrl is listed.
class ScoreEditorShortcuts {
  /// The controller the keys act on.
  final ScoreEditorController controller;

  /// The last copied or cut block, pasted by Ctrl+V.
  ScoreClipboard? clipboard;

  ScoreEditorShortcuts(this.controller);

  static final _letters = {
    LogicalKeyboardKey.keyA: 'A',
    LogicalKeyboardKey.keyB: 'B',
    LogicalKeyboardKey.keyC: 'C',
    LogicalKeyboardKey.keyD: 'D',
    LogicalKeyboardKey.keyE: 'E',
    LogicalKeyboardKey.keyF: 'F',
    LogicalKeyboardKey.keyG: 'G',
  };

  static final _digits = {
    LogicalKeyboardKey.digit0: 0,
    LogicalKeyboardKey.digit1: 1,
    LogicalKeyboardKey.digit2: 2,
    LogicalKeyboardKey.digit3: 3,
    LogicalKeyboardKey.digit4: 4,
    LogicalKeyboardKey.digit5: 5,
    LogicalKeyboardKey.digit6: 6,
    LogicalKeyboardKey.digit7: 7,
    LogicalKeyboardKey.digit8: 8,
    LogicalKeyboardKey.digit9: 9,
    LogicalKeyboardKey.numpad0: 0,
    LogicalKeyboardKey.numpad1: 1,
    LogicalKeyboardKey.numpad2: 2,
    LogicalKeyboardKey.numpad3: 3,
    LogicalKeyboardKey.numpad4: 4,
    LogicalKeyboardKey.numpad5: 5,
    LogicalKeyboardKey.numpad6: 6,
    LogicalKeyboardKey.numpad7: 7,
    LogicalKeyboardKey.numpad8: 8,
    LogicalKeyboardKey.numpad9: 9,
  };

  /// Handles [event] with the modifier state of [keyboard] (the hardware
  /// keyboard by default). Returns whether the key was used.
  KeyEventResult handle(KeyEvent event, {HardwareKeyboard? keyboard}) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final kb = keyboard ?? HardwareKeyboard.instance;
    return handleKey(
      event.logicalKey,
      ctrl: kb.isControlPressed || kb.isMetaPressed,
      shift: kb.isShiftPressed,
      alt: kb.isAltPressed,
      character: event.character,
    );
  }

  /// Handles [key] with the given modifiers. Separate from [handle] so the
  /// mapping can be driven without a keyboard.
  KeyEventResult handleKey(
    LogicalKeyboardKey key, {
    bool ctrl = false,
    bool shift = false,
    bool alt = false,
    String? character,
  }) {
    try {
      return _dispatch(key, ctrl, shift, alt, character)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    } on EditException {
      // A command that does not apply here (a pitch outside insertion mode, a
      // tuplet that cannot be made) is a no-op for the keyboard.
      return KeyEventResult.handled;
    }
  }

  bool _dispatch(
    LogicalKeyboardKey key,
    bool ctrl,
    bool shift,
    bool alt,
    String? character,
  ) {
    final s = controller.session;
    final inserting = s.input.mode == EditorMode.insertion;

    // Undo, redo, clipboard, select all, voices.
    if (ctrl && !alt) {
      if (key == LogicalKeyboardKey.keyZ) {
        shift ? s.redo() : s.undo();
        return true;
      }
      if (key == LogicalKeyboardKey.keyY) {
        s.redo();
        return true;
      }
      if (key == LogicalKeyboardKey.keyC) {
        clipboard = s.copy() ?? clipboard;
        return true;
      }
      if (key == LogicalKeyboardKey.keyX) {
        clipboard = s.cut() ?? clipboard;
        return true;
      }
      if (key == LogicalKeyboardKey.keyV) {
        final clip = clipboard;
        if (clip != null) s.paste(clip);
        return true;
      }
      if (key == LogicalKeyboardKey.keyA) {
        s.selectAll();
        return true;
      }
    }
    if (ctrl && alt) {
      final d = _digits[key];
      if (d != null && d >= 1 && d <= 4) {
        s.setVoice(d);
        return true;
      }
    }

    // Arrows.
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      final up = key == LogicalKeyboardKey.arrowUp;
      if (ctrl) {
        s.transposeOctave(up ? 1 : -1);
      } else if (alt && shift) {
        s.transposeDiatonic(up ? 1 : -1);
      } else if (alt) {
        s.moveInChord(up ? 1 : -1);
      } else {
        s.transposeChromatic(up ? 1 : -1);
      }
      return true;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      final right = key == LogicalKeyboardKey.arrowRight;
      if (ctrl) {
        right ? s.nextMeasure() : s.previousMeasure();
      } else {
        right ? s.selectNext(extend: shift) : s.selectPrevious(extend: shift);
      }
      return true;
    }

    if (key == LogicalKeyboardKey.escape) {
      if (inserting) {
        s.exitInsertMode();
      } else {
        s.clearSelection();
      }
      return true;
    }
    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      if (!inserting) s.deleteSelection();
      return true;
    }

    // Digits: durations, rests, intervals.
    final digit = _digits[key];
    if (digit != null && !ctrl) {
      if (alt) {
        if (digit >= 1) s.addInterval(shift ? -digit : digit);
        return true;
      }
      if (digit == 0) {
        if (inserting) s.enterRest(shift: false);
        return true;
      }
      final type = NoteInputState.durationForKey(digit);
      if (type != null) {
        s.setDuration(MusicDuration(type));
        return true;
      }
      return false;
    }
    if (key == LogicalKeyboardKey.period ||
        key == LogicalKeyboardKey.numpadDecimal) {
      s.toggleDot();
      return true;
    }
    if (character == '+' || key == LogicalKeyboardKey.numpadAdd) {
      s.raiseAccidental();
      return true;
    }
    if (character == '-' || key == LogicalKeyboardKey.numpadSubtract) {
      s.lowerAccidental();
      return true;
    }

    // Letters.
    final letter = _letters[key];
    if (letter != null && !alt) {
      if (inserting) {
        if (ctrl && shift) {
          s.enterNote(letter, shift: true);
        } else if (shift) {
          s.addNoteToChord(letter);
        } else if (!ctrl) {
          s.enterNote(letter);
        } else {
          return false;
        }
        return true;
      }
      if (ctrl) return false;
      switch (letter) {
        case 'F':
          s.toggleOrnament(OrnamentType.fermata);
          return true;
        case 'G':
          final target = s.selectedElements();
          final note = target.isEmpty ? null : target.first.targetNote;
          s.addGraceNote(note?.pitch ?? const Pitch(step: 'D', octave: 5));
          return true;
        case 'B':
          s.addBreathMark();
          return true;
      }
      return false;
    }
    if (ctrl || alt) return false;
    if (key == LogicalKeyboardKey.keyN) {
      if (!inserting) s.enterInsertMode();
      return true;
    }
    if (key == LogicalKeyboardKey.keyT) {
      s.toggleTie();
      return true;
    }
    if (key == LogicalKeyboardKey.keyS && !inserting) {
      s.addSlur();
      return true;
    }
    if (key == LogicalKeyboardKey.keyJ) {
      s.respell();
      return true;
    }
    if (key == LogicalKeyboardKey.keyQ) {
      s.makeTuplet(3, 2);
      return true;
    }
    return false;
  }

  /// The duration a number key gives, for a palette's tooltip.
  static DurationType? durationOfKey(int key) =>
      NoteInputState.durationForKey(key);
}
