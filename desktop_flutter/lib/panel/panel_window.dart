import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';

import '../app/mem.dart' show logLine;
import '../shell/shell_client.dart';
import 'geometry.dart';
import 'panel_memory.dart';
import 'screen_channel.dart';

/// The panel window (spec §5.3): opened on the pointer's monitor, sized to
/// it, re-measured on every show; hidden on blur unless a dialog it opened is
/// up; its memory released on hide.
class PanelWindow with WindowListener {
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
  late final PanelMemory _memory;
  Future<void> _busy = Future.value();

  /// Native dialogs the panel has open (v0.4.2 panel-dialogs.ts): while any
  /// is, losing focus to it mustn't hide the panel.
  int dialogsOpen = 0;

  /// The panel's tree is mounted only while it's shown.
  ValueListenable<bool> get mounted => _mounted;

  Future<void> init() async {
    await windowManager.setAsFrameless();
    await windowManager.setResizable(false);
    windowManager.addListener(this);
  }

  /// Show/hide run one at a time, in order. A step that hangs is abandoned
  /// after 5 s, so nothing queues behind it for good.
  Future<void> _serial(Future<void> Function() f) =>
      _busy = _busy.then((_) => f().timeout(const Duration(seconds: 5))).catchError((Object e) {
        logLine('panel: $e');
      });

  Future<void> show({Duration shellTimeout = const Duration(milliseconds: 150)}) => _serial(() async {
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
        logLine('[reanchor] bounds ${b.width.round()}x${b.height.round()}+${b.left.round()}+${b.top.round()} '
            'display=${pick.display.id} source=${pick.source}');
      });

  Future<void> hide() => _serial(() async {
        if (!await windowManager.isVisible()) return;
        await _memory.release();
        await windowManager.hide();
        onHidden?.call();
      });

  /// For a paste: unmap at once, so focus goes back to the app underneath
  /// and the chord can follow on Electron's timing, then give the memory
  /// back while hidden (plan 1 minor: ~620 ms Enter → chord).
  Future<void> hideForPaste() => _serial(() async {
        if (!await windowManager.isVisible()) return;
        await windowManager.hide();
        onHidden?.call();
        unawaited(_serial(_memory.release));
      });

  /// Hide only if visible and focused; otherwise show (v0.4.2 P03-02).
  Future<void> toggle() async {
    await _busy;
    if (await windowManager.isVisible() && await windowManager.isFocused()) {
      await hide();
    } else {
      await show();
    }
  }

  @override
  void onWindowBlur() {
    if (dialogsOpen == 0) unawaited(hide());
  }
}
