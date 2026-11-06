import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'app/args.dart';
import 'app/mem.dart';
import 'ui/tokens.dart';

Future<void> main(List<String> argv) async {
  final args = AppArgs.parse(argv);
  // Test-only flags never run outside the isolated harness (spec §8).
  if (args.memSelftest != null && Platform.environment['CLIPPY_ISOLATED'] != '1') {
    stderr.writeln('--mem-selftest runs only inside tool/it/session.sh');
    exit(2);
  }
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  if (args.hidden) await windowManager.hide();
  runApp(MaterialApp(debugShowCheckedModeBanner: false, theme: clippyTheme(), home: const Scaffold()));
  if (args.memSelftest != null) {
    // Idle figure only; Task 8 adds the show/scroll/hide rounds.
    await Future<void>.delayed(const Duration(seconds: 8));
    logLine('mem fresh-hidden ${memNow()}');
    exit(0);
  }
}
