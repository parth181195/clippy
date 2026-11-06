import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'app/args.dart';
import 'app/clipboard_probe.dart';
import 'app/mem.dart';
import 'app/state.dart';
import 'capture/clipboard_channel.dart';
import 'capture/pipeline.dart';
import 'capture/watcher.dart';
import 'data/clippy_db.dart';
import 'data/settings.dart';
import 'panel/geometry.dart';
import 'panel/panel_window.dart';
import 'panel/screen_channel.dart';
import 'shell/app_service.dart';
import 'shell/focused_app.dart';
import 'shell/shell_client.dart';
import 'ui/tokens.dart';

Future<void> main(List<String> argv) async {
  final args = AppArgs.parse(argv);
  // Test-only flags never run outside the isolated harness (spec §8).
  final testOnly = args.memSelftest != null || args.clipboardProbe;
  if (testOnly && Platform.environment['CLIPPY_ISOLATED'] != '1') {
    stderr.writeln('test-only flags run only inside tool/it/session.sh');
    exit(2);
  }
  WidgetsFlutterBinding.ensureInitialized();

  if (testOnly) {
    await _startWindow(hidden: args.hidden);
    _runShell();
    if (args.clipboardProbe) return runClipboardProbe(ClipboardChannel());
    // Idle figure only; Task 8 adds the show/scroll/hide rounds.
    await Future<void>.delayed(const Duration(seconds: 8));
    logLine('mem fresh-hidden ${memNow()}');
    exit(0);
  }

  // 1. Claim the name. A second Clippy hands off to the first and exits
  //    before it touches the database (Review Focus 3).
  final bus = DBusClient.session();
  if (!await claimAppName(bus)) {
    logLine('another Clippy owns $appBusName; asked it to show its panel');
    exit(0);
  }
  // 2. Open the database in place (spec §5.2).
  final db = ClippyDb.open(ClippyDb.defaultPath());
  final settings = Settings.fromRows(db.settingsRows());
  // 3. Capture.
  final focused = FocusedApp();
  final clipboard = ClipboardChannel();
  final watcher = ClipboardWatcher(
    clipboard,
    isPaused: () => false, // incognito arrives in roadmap M3
    skipSensitive: () => settings.skipSensitive,
    textPoll: Duration(milliseconds: settings.pollingMs),
  );
  final pipeline = CapturePipeline(
    db: db,
    excludedApps: db.excludedApps,
    historySize: () => settings.historySize,
    focusedApp: focused.current,
    onNewClip: (id, type) => logLine('clip $id ${type.name}'),
  );
  watcher.clips.listen(pipeline.handle);
  // 4. The panel window, and the D-Bus service that drives it.
  await windowManager.ensureInitialized();
  final panel = PanelWindow(
    shell: ShellClient(bus),
    screen: const ScreenChannel(),
    position: () => PanelPosition.parse(settings.panelPosition),
    trim: clipboard.trim,
  );
  await panel.init();
  await bus.registerObject(ClippyAppService(AppHandlers(
    onToggle: panel.toggle,
    onShow: panel.show,
    onHide: panel.hide,
    onPasteLast: () => logLine('not yet: PasteLast (plan 1, Task 8)'),
    onToggleIncognito: () => logLine('not yet: ToggleIncognito (roadmap M3)'),
    onSetFocusedApp: focused.pushFromShell,
    onPickColor: () => logLine('not yet: PickColor (roadmap M3)'),
    onClipboardChanged: watcher.markChanged,
    onScreenSharing: (on) => screenSharing = on,
    onOpenCodes: () => logLine('not yet: OpenCodes (roadmap M4)'),
    onQuit: () {
      watcher.dispose();
      db.close();
      exit(0);
    },
  )));
  logLine('ready');
  // 5. The UI. A cold start without --hidden opens the panel; the main
  //    thread is busy then, so the shell gets 1 s to answer (P03-32).
  _runPanel(panel);
  if (!args.hidden) unawaited(panel.show(shellTimeout: const Duration(seconds: 1)));
}

void _runPanel(PanelWindow panel) => runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: clippyTheme(),
      home: Scaffold(
        body: ValueListenableBuilder<bool>(
          valueListenable: panel.mounted,
          // The cards strip arrives in Task 8.
          builder: (context, mounted, _) => mounted ? const SizedBox.expand() : const SizedBox.shrink(),
        ),
      ),
    ));

Future<void> _startWindow({required bool hidden}) async {
  await windowManager.ensureInitialized();
  if (hidden) await windowManager.hide();
}

void _runShell() =>
    runApp(MaterialApp(debugShowCheckedModeBanner: false, theme: clippyTheme(), home: const Scaffold()));
