import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../app/mem.dart';
import '../shot/screenshot_flow.dart';
import '../shot/shot_source.dart';
import '../shot/stroke.dart';
import 'panel_window.dart';

/// `CLIPPY_MEM_SHOTS=<dir>` (test only): screenshots from the fixtures there,
/// `ui.png` (2560×1440) and `wide.png` (5120×1440), copied for each take
/// since the flow deletes a temporary shot once read.
class MemShots {
  MemShots(this.dir);
  final String dir;
  String fixture = 'ui.png';
  ShotSource get source => FileShots('$dir/$fixture');
}

/// A shot that's a file already (test only).
class FileShots implements ShotSource {
  FileShots(this.path);
  final String path;

  @override
  bool get leavesClipboardCopy => false;

  @override
  Future<ShotResult> capture() async {
    final copy = '$path.${DateTime.now().microsecondsSinceEpoch}.png';
    File(path).copySync(copy);
    return ShotTaken(copy, temporary: true);
  }
}

/// `--mem-selftest` (test only; tool/mem/run.sh): the spec §2 "at rest after
/// real use" figure. Rounds of show → scroll the whole history (waiting for
/// every decode) → hide → rest, logging PSS after each rest.
///
/// Environment: CLIPPY_MEM_ROUNDS (default 8); CLIPPY_MEM_REST, seconds
/// between rounds (default 30; the last round always rests 60, the spec's
/// "at rest"); CLIPPY_MEM_LEAK_MB, a deliberate leak per round, only to
/// prove the gate catches one; CLIPPY_MEM_HIDE=paste, hide as a paste does;
/// CLIPPY_MEM_SHOTS (see [MemShots]), two editor sessions a round after the
/// hide, alternating Enter (with marks) and Esc; round 1 adds a 5120×1440
/// shot (plan 6 Task 9).
Future<void> runMemSelftest({
  required PanelWindow panel,
  required ScrollController scroll,
  (MemShots, ScreenshotFlow)? shots,
}) async {
  final env = Platform.environment;
  final rounds = int.tryParse(env['CLIPPY_MEM_ROUNDS'] ?? '') ?? 8;
  final between = Duration(seconds: int.tryParse(env['CLIPPY_MEM_REST'] ?? '') ?? 30);
  final leakMb = int.tryParse(env['CLIPPY_MEM_LEAK_MB'] ?? '') ?? 0;
  // CLIPPY_MEM_HIDE=paste hides the way a paste does: unmap first, release after.
  final pasteHide = env['CLIPPY_MEM_HIDE'] == 'paste';
  final leaked = <Uint8List>[];
  await Future<void>.delayed(const Duration(seconds: 8));
  logLine('mem fresh-hidden ${memNow()}');
  for (var round = 1; round <= rounds; round++) {
    final rest = round == rounds ? const Duration(seconds: 60) : between;
    if (leakMb > 0) leaked.add(Uint8List(leakMb << 20)..fillRange(0, leakMb << 20, 1));
    await panel.show();
    await _settle();
    final pages = await _scrollThrough(scroll);
    logLine('mem r$round scrolled $pages pages ${memNow()}');
    await (pasteHide ? panel.hideForPaste() : panel.hide());
    if (shots case (final files, final flow)) {
      // CLIPPY_MEM_SHOTS_MODE=enter|esc (diagnosis): every editor ends that way.
      final mode = env['CLIPPY_MEM_SHOTS_MODE'];
      for (var i = 0; i < (round == 1 ? 3 : 2); i++) {
        files.fixture = i == 2 ? 'wide.png' : 'ui.png';
        switch (mode) {
          case 'window': // the editor's window alone, no image
            await panel.showEditor(const Rect.fromLTWH(680, 351, 1200, 738));
            await _settle();
            await Future<void>.delayed(const Duration(milliseconds: 500));
            await panel.closeEditor();
            await Future<void>.delayed(const Duration(seconds: 1));
          case 'image': // the preview alone, no window
            final png = File('${files.dir}/${files.fixture}').readAsBytesSync();
            final prev = await flow.shots.preview(png, maxWidth: 1176, maxHeight: 662);
            final codec = await ui.instantiateImageCodec(prev.png);
            final img = (await codec.getNextFrame()).image;
            codec.dispose();
            img.dispose();
            await Future<void>.delayed(const Duration(seconds: 1));
          default:
            await _editOnce(flow, enter: mode == null ? i.isEven : mode == 'enter');
        }
      }
      logLine('mem r$round shots ${memNow()} ${memBreakdown()}');
    }
    // No extra trim here: real use only gets the one PanelMemory schedules.
    await Future<void>.delayed(rest);
    logLine('mem r$round rest+${rest.inSeconds}s ${memNow()}${env['CLIPPY_MEM_SHOTS'] == null ? '' : ' ${memBreakdown()}'}');
  }
  if (leaked.isNotEmpty) logLine('leaked ${leaked.length * leakMb} MB on purpose');
  exit(0);
}

/// One editor session: open, a pen mark and Enter, or Esc.
Future<void> _editOnce(ScreenshotFlow flow, {required bool enter}) async {
  await flow.take();
  final s = flow.session.value;
  if (s == null) return logLine('mem shot: no editor');
  await _settle();
  await Future<void>.delayed(const Duration(milliseconds: 500));
  if (enter) {
    s.model
      ..setTool(ShotTool.pen)
      ..begin(const Offset(40, 40))
      ..extend(const Offset(400, 200))
      ..end();
    await flow.actions.copy(close: true);
  } else {
    await flow.actions.close();
  }
  await Future<void>.delayed(const Duration(seconds: 1));
}

/// Wait until what's on screen has really decoded and been drawn.
Future<void> _settle() async {
  await SchedulerBinding.instance.endOfFrame;
  final cache = PaintingBinding.instance.imageCache;
  for (var i = 0; i < 100 && cache.pendingImageCount > 0; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  await SchedulerBinding.instance.endOfFrame;
  await Future<void>.delayed(const Duration(milliseconds: 40));
}

/// End to end in page-sized jumps; the strip loads more pages as it nears the end.
Future<int> _scrollThrough(ScrollController scroll) async {
  for (var i = 0; i < 50 && !scroll.hasClients; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  var pages = 0, stuck = 0;
  while (scroll.hasClients && stuck < 3) {
    final p = scroll.position;
    if (p.pixels >= p.maxScrollExtent) {
      stuck++; // the end, unless another page arrives
    } else {
      stuck = 0;
      scroll.jumpTo(math.min(p.pixels + p.viewportDimension, p.maxScrollExtent));
      pages++;
    }
    await _settle();
  }
  return pages;
}
