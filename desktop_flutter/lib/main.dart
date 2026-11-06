import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'app/args.dart';
import 'app/clipboard_probe.dart';
import 'app/mem.dart';
import 'capture/clipboard_channel.dart';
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
  if (args.memSelftest != null) {
    // Idle figure only; Task 8 adds the show/scroll/hide rounds.
    await Future<void>.delayed(const Duration(seconds: 8));
    logLine('mem fresh-hidden ${memNow()}');
    exit(0);
  }
}
