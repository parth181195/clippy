import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../capture/clipboard_channel.dart';
import '../data/clippy_db.dart';

/// Terminal app ids and window names (v0.4.2 main.ts TERMINAL_APPS): a paste
/// into one of these uses Ctrl+Shift+V.
const _terminalApps = {
  'org.gnome.terminal', 'gnome-terminal-server', 'gnome-terminal', 'org.gnome.console', 'kgx',
  'kitty', 'alacritty', 'wezterm', 'org.wezfurlong.wezterm', 'terminator', 'tilix', 'com.gexperts.tilix',
  'konsole', 'org.kde.konsole', 'xterm', 'urxvt', 'foot', 'org.contourterminal.contour',
  'com.mitchellh.ghostty', 'ghostty',
};

bool isTerminalApp(String? app) {
  final a = (app ?? '').toLowerCase();
  if (a.isEmpty) return false;
  // Substring safety net for window-title fallbacks ("user@host: ~ — Terminal").
  return _terminalApps.contains(a) || a.contains('terminal') || a.contains('console');
}

/// How a paste goes in (X§5 keymap, plan 2a Call 16): Enter, Shift+Enter
/// (as plain text), or Ctrl+K's "Paste with Ctrl+Shift+V". Terminals always
/// get Ctrl+Shift+V (P04-04).
enum PasteMode { normal, plainText, shiftedChord }

typedef ProcessRunner = Future<bool> Function(String command, List<String> args);

Future<bool> _runOk(String command, List<String> args) async {
  try {
    return (await Process.run(command, args)).exitCode == 0;
  } catch (_) {
    return false;
  }
}

/// Pastes a clip into the app that had focus (v0.4.2 pasteById + linux/paste.ts):
/// hide the panel, write the clipboard, then one Ctrl+V chord through the
/// GNOME extension, falling back to wtype, xdotool, ydotool.
class PasteService {
  PasteService({
    required this.db,
    required this.clipboard,
    required this.hidePanel,
    required this.focusedApp,
    required this.pasteChord,
    ProcessRunner? run,
    Future<void> Function(Duration)? sleep,
  })  : _run = run ?? _runOk,
        _sleep = sleep ?? ((d) => Future<void>.delayed(d));

  final ClippyDb db;
  final ClipboardChannel clipboard;
  final Future<void> Function() hidePanel;
  final String? Function() focusedApp;
  final Future<bool> Function(bool shifted) pasteChord;
  final ProcessRunner _run;
  final Future<void> Function(Duration) _sleep;

  Future<void> pasteClip(int id, {PasteMode mode = PasteMode.normal}) async {
    final clip = db.contentFor(id);
    if (clip == null) return;
    // Plain text has nothing to give for an image (plan 2a Call 16).
    if (mode == PasteMode.plainText && !clip.mime.startsWith('text/')) return;
    await _deliver(
      () => clip.mime.startsWith('image/')
          ? clipboard.writeImage(clip.content)
          // Text, and (a v0.4.2 quirk, P04-06) file bytes as UTF-8 text.
          : clipboard.writeText(utf8.decode(clip.content, allowMalformed: true)),
      mode,
    );
  }

  /// Paste all (v0.4.2 `clip:paste-many`, P04-12): text the panel joined.
  Future<void> pasteText(String text, {PasteMode mode = PasteMode.normal}) =>
      _deliver(() => clipboard.writeText(text), mode);

  /// Hide, write while focus returns, then one chord: the extension's, else
  /// whichever tool exists.
  Future<void> _deliver(Future<void> Function() write, PasteMode mode) async {
    // Hide so the chord lands in the previously focused app.
    await hidePanel();
    // Write while focus returns, so a slow write doesn't delay the chord.
    final written = write();
    await _sleep(const Duration(milliseconds: 50));
    final shifted = mode == PasteMode.shiftedChord || isTerminalApp(focusedApp());
    // Give focus a beat to return before pressing.
    await _sleep(const Duration(milliseconds: 200));
    await written;
    await _sleep(const Duration(milliseconds: 60));
    if (await pasteChord(shifted)) return;
    if (await _run('wtype', shifted
        ? ['-M', 'ctrl', '-M', 'shift', 'v', '-m', 'shift', '-m', 'ctrl']
        : ['-M', 'ctrl', 'v', '-m', 'ctrl'])) {
      return;
    }
    if (await _run('xdotool', ['key', '--clearmodifiers', shifted ? 'ctrl+shift+v' : 'ctrl+v'])) return;
    await _run('ydotool', shifted
        ? ['key', '29:1', '42:1', '47:1', '47:0', '42:0', '29:0']
        : ['key', '29:1', '47:1', '47:0', '29:0']);
  }

  /// Ctrl+Enter (plan 2a Call 14): the clip onto the clipboard, nothing
  /// pressed, the panel left open. Clippy's own write is never captured.
  Future<void> copyOnly(int id) async {
    final clip = db.contentFor(id);
    if (clip == null) return;
    await (clip.mime.startsWith('image/')
        ? clipboard.writeImage(clip.content)
        : clipboard.writeText(utf8.decode(clip.content, allowMalformed: true)));
  }

  /// Text onto the clipboard as Clippy's own write (colour detail's formats):
  /// never captured as a new clip (plan 3 Call 6, P07-03).
  Future<void> copyText(String text) => clipboard.writeText(text);

  /// The newest clip by capture time, without opening the panel (P04-07).
  Future<void> pasteLast() async {
    final id = db.newestClipId();
    if (id != null) await pasteClip(id);
  }
}
