import 'package:flutter/foundation.dart';

import '../actions/run_action.dart';
import '../data/clip.dart';
import '../paste/paste_service.dart';
import '../sync/delivery.dart';
import 'sync_caption.dart';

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
    this.phones,
    this.delivery,
    this.caption,
    this.retrySync,
    this.devices,
    this.transferRows,
    this.cancelTransfer,
    this.retryTransfer,
    this.incognito,
    this.settings,
    this.runAction,
    this.pair,
    this.copyText,
    this.pickColour,
    this.takeScreenshot,
    this.screenshotKeys,
  });

  /// Writes text to the clipboard as Clippy's own write, so it isn't captured
  /// as a new clip (colour detail; plan 3 Call 6, P07-03).
  final Future<void> Function(String text)? copyText;

  /// The screen colour picker, from the panel (plan 3 Task 6).
  final VoidCallback? pickColour;

  /// Take a screenshot (M6), and its chord for the hint, when one is set.
  final VoidCallback? takeScreenshot;
  final String Function()? screenshotKeys;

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

  /// Send to phone (M5, P11-19): one clip to one phone, the default one
  /// unless [deviceId] names another.
  final Future<SendResult> Function(int id, {String? deviceId})? send;

  /// The paired phones, for "Send to Pixel 8" and the menu's phone rows.
  final List<({String deviceId, String name, bool connected})> Function()? phones;

  /// What's known about a clip and the phone (Spotlight's Phone row).
  final Delivery? Function(int id)? delivery;

  /// The footer's sync caption (X§3.4).
  final SyncCaption Function()? caption;

  /// The caption's Retry: drains, or says what happens next.
  final Future<String?> Function()? retrySync;

  /// Settings → Devices.
  final VoidCallback? devices;

  /// Ctrl K "Cancel sending X" and "Retry sending X" (P12-06).
  final List<({String id, String name, bool failed})> Function()? transferRows;
  final void Function(String id)? cancelTransfer, retryTransfer;
  final VoidCallback? incognito;
  final VoidCallback? settings;
}
