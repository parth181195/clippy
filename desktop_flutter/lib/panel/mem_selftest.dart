import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../app/mem.dart';
import 'panel_window.dart';

/// `--mem-selftest` (test only; tool/mem/run.sh): the spec §2 "at rest after
/// real use" figure. Rounds of show → scroll the whole history (waiting for
/// every decode) → hide → rest, logging PSS after each rest.
///
/// Environment: CLIPPY_MEM_ROUNDS (default 8); CLIPPY_MEM_REST, seconds
/// between rounds (default 30; the last round always rests 60, the spec's
/// "at rest"); CLIPPY_MEM_LEAK_MB, a deliberate leak per round, only to
/// prove the gate catches one; CLIPPY_MEM_HIDE=paste, hide as a paste does.
Future<void> runMemSelftest({
  required PanelWindow panel,
  required ScrollController scroll,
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
    // No extra trim here: real use only gets the one PanelMemory schedules.
    await Future<void>.delayed(rest);
    logLine('mem r$round rest+${rest.inSeconds}s ${memNow()}');
  }
  if (leaked.isNotEmpty) logLine('leaked ${leaked.length * leakMb} MB on purpose');
  exit(0);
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
