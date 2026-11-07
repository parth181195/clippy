import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

import '../app/mem.dart' show logLine;
import '../shell/shell_client.dart';
import 'geometry.dart';
import 'panel_memory.dart';
import 'screen_channel.dart';
import '../shot/editor_layout.dart';

/// What the one window shows (plan 6 Call 3).
enum WindowMode { hidden, panel, editor }

/// What the screenshot flow needs of the window.
abstract interface class EditorWindow {
  ValueListenable<WindowMode> get mode;
  Future<void> show();
  Future<void> hide();
  Future<({Rect window, Size canvas, double scale})> layoutEditor(Size shot);
  Future<void> showEditor(Rect window);
  Future<void> focusEditor();
  Future<void> closeEditor();
}

/// The panel window (spec §5.3): opened on the pointer's monitor, sized to
/// it, re-measured on every show; hidden on blur unless a dialog it opened is
/// up; its memory released on hide.
class PanelWindow with WindowListener implements EditorWindow {
  PanelWindow({
    required ShellClient shell,
    required ScreenChannel screen,
    required PanelPosition Function() position,
    required Future<void> Function() trim,
    this.onHidden,
  })  : _shell = shell,
        _screen = screen,
        _position = position {
    _memory = PanelMemory(mounted: _mounted, trim: trim);
  }

  /// After every hide, a paste's too: overlays close, state stays (P03-08).
  final VoidCallback? onHidden;

  final ShellClient _shell;
  final ScreenChannel _screen;
  final PanelPosition Function() _position;

  /// Where the panel was last shown: a new position applies at the next
  /// show (P03-19), and until then the panel keeps the shape it has.
  PanelPosition? get shownAt => _shownAt;
  PanelPosition? _shownAt;
  final _mounted = ValueNotifier<bool>(false);
  final _mode = ValueNotifier(WindowMode.hidden);
  late final PanelMemory _memory;

  @override
  ValueListenable<WindowMode> get mode => _mode;
  bool get _editing => _mode.value == WindowMode.editor;
  Future<void> _busy = Future.value();

  /// Native dialogs the panel has open (v0.4.2 panel-dialogs.ts): while any
  /// is, losing focus to it mustn't hide the panel.
  int dialogsOpen = 0;

  /// The panel's tree is mounted only while it's shown.
  ValueListenable<bool> get mounted => _mounted;

  /// The editor's answer to the window manager's close.
  VoidCallback? onCloseWhileEditing;

  Future<void> init() async {
    await windowManager.setAsFrameless();
    await windowManager.setResizable(false);
    // Closing the one window would end the app (and capture with it): the
    // close request is ours to handle (M6 review C1).
    await windowManager.setPreventClose(true);
    windowManager.addListener(this);
  }

  @override
  void onWindowClose() {
    if (_editing) {
      onCloseWhileEditing?.call();
    } else {
      unawaited(hide());
    }
  }

  /// Show/hide run one at a time, in order. A step that hangs is abandoned
  /// after 5 s, so nothing queues behind it for good.
  Future<void> _serial(Future<void> Function() f) =>
      _busy = _busy.then((_) => f().timeout(const Duration(seconds: 5))).catchError((Object e) {
        logLine('panel: $e');
      });

  @override
  Future<void> show({Duration shellTimeout = const Duration(milliseconds: 150)}) => _serial(() async {
        // While editing, the panel's chord and Show bring the editor forward;
        // nothing drops the marks (plan 6 Call 3, Review Focus 2).
        if (_editing) return windowManager.focus();
        final screens = await _screen.displays();
        final shellMonitor = await _shell.pointerMonitor(timeout: shellTimeout);
        final cursor = shellMonitor == null ? await _screen.cursor() : null;
        final pick = pickDisplay(screens.all, screens.primary, shellMonitor: shellMonitor, cursor: cursor);
        final at = _shownAt = _position();
        final b = panelBounds(at, pick.display.bounds);
        // Placed before mapping, so it never flashes on the old monitor.
        await _memory.restore(b.size);
        if (await windowManager.isMinimized()) await windowManager.restore();
        await windowManager.setBounds(b);
        await windowManager.show();
        await windowManager.focus();
        // The WM may move a window when it maps it; anchor it again.
        await windowManager.setBounds(b);
        _mode.value = WindowMode.panel;
        logLine('[reanchor] bounds ${b.width.round()}x${b.height.round()}+${b.left.round()}+${b.top.round()} '
            'display=${pick.display.id} source=${pick.source}');
      });

  @override
  Future<void> hide() => _serial(() async {
        if (_editing || !await windowManager.isVisible()) return;
        await _memory.release();
        await windowManager.hide();
        _mode.value = WindowMode.hidden;
        onHidden?.call();
      });

  /// For a paste: unmap at once, so focus goes back to the app underneath
  /// and the chord can follow on Electron's timing, then give the memory
  /// back while hidden (plan 1 minor: ~620 ms Enter → chord).
  Future<void> hideForPaste() => _serial(() async {
        if (_editing || !await windowManager.isVisible()) return;
        await windowManager.hide();
        _mode.value = WindowMode.hidden;
        onHidden?.call();
        unawaited(_serial(_memory.release));
      });

  /// Hide only if visible and focused; otherwise show (v0.4.2 P03-02).
  Future<void> toggle() async {
    await _busy;
    if (_editing) return focusEditor();
    if (await windowManager.isVisible() && await windowManager.isFocused()) {
      await hide();
    } else {
      await show();
    }
  }

  @override
  void onWindowBlur() {
    if (_editing) return; // clicking another window keeps the editor
    if (dialogsOpen == 0) unawaited(hide());
  }

  /// The editor's place on the pointer's monitor (plan 6 Call 8).
  @override
  Future<({Rect window, Size canvas, double scale})> layoutEditor(Size shot) async {
    final screens = await _screen.displays();
    final shellMonitor = await _shell.pointerMonitor(timeout: const Duration(milliseconds: 150));
    final cursor = shellMonitor == null ? await _screen.cursor() : null;
    final pick = pickDisplay(screens.all, screens.primary, shellMonitor: shellMonitor, cursor: cursor);
    return editorLayout(shot, pick.display.bounds);
  }

  @override
  Future<void> showEditor(Rect window) => _serial(() async {
        await _memory.restore(window.size);
        _mode.value = WindowMode.editor;
        await windowManager.setTitle('Clippy screenshot');
        if (await windowManager.isMinimized()) await windowManager.restore();
        await windowManager.setBounds(window);
        await windowManager.show();
        await windowManager.focus();
        await windowManager.setBounds(window);
        logLine('[shot] editor ${window.width.round()}x${window.height.round()}');
      });

  @override
  Future<void> focusEditor() async {
    if (_editing) await windowManager.focus();
  }

  /// The panel's hide recipe, then hidden (spec §5.5 rule 7).
  @override
  Future<void> closeEditor() => _serial(() async {
        try {
          await _memory.release();
          await windowManager.hide();
          await windowManager.setTitle('Clippy');
        } finally {
          // Even if a step failed, Show and Toggle mustn't think it's editing
          // (M6 review m7).
          _mode.value = WindowMode.hidden;
          logLine('[shot] editor closed');
        }
      });
}
