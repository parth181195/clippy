import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:window_manager/window_manager.dart';

import '../app/mem.dart' show logLine;
import 'screenshot_flow.dart';
import 'stroke.dart';

/// `--shot-probe <dir>` (test only; tool/it/screenshot.sh): in each editor
/// that opens, runs `<dir>/steps` (re-read each time), separated by `;`:
/// `strokes` (shot-render.sh's pen and highlighter, in image pixels), `save`,
/// `copy` (Enter), `escape`, `wait <ms>`.
void runShotProbe(String dir, ScreenshotFlow flow) {
  EditorSession? last;
  flow.session.addListener(() {
    final s = flow.session.value;
    if (s == null || s == last) return;
    last = s;
    unawaited(_run(dir, flow, s));
  });
}

Future<void> _run(String dir, ScreenshotFlow flow, EditorSession s) async {
  await Future<void>.delayed(const Duration(milliseconds: 800)); // shown and painted
  logLine('[shot-probe] editor open, focused=${await windowManager.isFocused()}');
  final m = s.model;
  Offset at(double x, double y) => Offset(x * m.scale, y * m.scale);
  final steps = File('$dir/steps').readAsStringSync().split(';').map((x) => x.trim()).where((x) => x.isNotEmpty);
  for (final step in steps) {
    if (flow.session.value != s) break;
    switch (step.split(' ')) {
      case ['strokes']:
        m
          ..setTool(ShotTool.pen)
          ..begin(at(100, 100))
          ..extend(at(600, 100))
          ..end()
          ..setTool(ShotTool.highlighter)
          ..begin(at(1000, 700))
          ..extend(at(1600, 700))
          ..extend(at(1300, 400))
          ..extend(at(1300, 1000))
          ..end();
      case ['save']:
        await flow.actions.save();
      case ['copy']:
        await flow.actions.copy(close: true);
      case ['escape']:
        await flow.actions.close();
      case ['wait', final ms]:
        await Future<void>.delayed(Duration(milliseconds: int.parse(ms)));
      default:
        logLine('[shot-probe] unknown step "$step"');
    }
    final st = m.status;
    logLine('[shot-probe] $step: ${st.kind.name}${st.text.isEmpty ? '' : ' ${st.text}'}');
  }
}
