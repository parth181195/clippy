import 'package:flutter/foundation.dart';

import '../actions/run_action.dart';
import '../data/clip.dart';
import '../paste/paste_service.dart';

/// What the panel asks of the rest of the app. A null callback hides its
/// control (plan 2a Global Constraints): Send until M5, incognito until M3,
/// settings until M2b.
class PanelCallbacks {
  const PanelCallbacks({
    required this.paste,
    required this.hide,
    this.pasteText,
    this.copyOnly,
    this.open,
    this.send,
    this.sendLabel,
    this.incognito,
    this.settings,
    this.runAction,
    this.pair,
    this.copyText,
    this.pickColour,
  });

  /// Writes text to the clipboard as Clippy's own write, so it isn't captured
  /// as a new clip (colour detail; plan 3 Call 6, P07-03).
  final Future<void> Function(String text)? copyText;

  /// The screen colour picker, from the panel (plan 3 Task 6).
  final VoidCallback? pickColour;

  /// "Pair a phone" (M5).
  final VoidCallback? pair;

  /// Runs a custom action on a clip (PX-15).
  final Future<ActionOutcome> Function(int clipId, ClipAction action)? runAction;

  final void Function(int id, PasteMode mode) paste;

  /// Paste all (P04-12): text the panel joined from the multi-selection.
  final void Function(String text, PasteMode mode)? pasteText;
  final VoidCallback hide;

  /// Ctrl+Enter: the clipboard only, the panel stays (Call 14).
  final void Function(int id)? copyOnly;

  /// Ctrl+O: a link, image or file in its app (Call 15).
  final void Function(int id)? open;

  /// Send to the paired phone (M5), and its label: "Send to Pixel 8".
  final void Function(int id)? send;
  final String? sendLabel;
  final VoidCallback? incognito;
  final VoidCallback? settings;
}
