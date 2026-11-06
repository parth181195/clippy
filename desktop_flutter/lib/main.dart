import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'app/args.dart';
import 'app/clipboard_probe.dart';
import 'app/mem.dart';
import 'capture/clipboard_channel.dart';
import 'capture/pipeline.dart';
import 'capture/watcher.dart';
import 'data/clippy_db.dart';
import 'data/settings.dart';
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
  await windowManager.ensureInitialized();
  if (args.hidden) await windowManager.hide();
  runApp(MaterialApp(debugShowCheckedModeBanner: false, theme: clippyTheme(), home: const Scaffold()));
  if (args.clipboardProbe) {
    await runClipboardProbe(ClipboardChannel());
    return;
  }
  if (args.memSelftest == null) startCapture();
  if (args.memSelftest != null) {
    // Idle figure only; Task 8 adds the show/scroll/hide rounds.
    await Future<void>.delayed(const Duration(seconds: 8));
    logLine('mem fresh-hidden ${memNow()}');
    exit(0);
  }
}

/// Capture into the shared database (spec §5.2): watcher → pipeline.
void startCapture() {
  final db = ClippyDb.open(ClippyDb.defaultPath());
  final settings = Settings.fromRows(db.settingsRows());
  final watcher = ClipboardWatcher(
    ClipboardChannel(),
    isPaused: () => false, // incognito arrives in roadmap M3
    skipSensitive: () => settings.skipSensitive,
    textPoll: Duration(milliseconds: settings.pollingMs),
  );
  final pipeline = CapturePipeline(
    db: db,
    excludedApps: db.excludedApps,
    historySize: () => settings.historySize,
    focusedApp: () => null, // the shell's focused app arrives in Task 6
    onNewClip: (id, type) => logLine('clip $id ${type.name}'),
  );
  watcher.clips.listen(pipeline.handle);
}
