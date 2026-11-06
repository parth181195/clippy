import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../app/mem.dart';
import 'panel_window.dart';

/// `--mem-selftest` (test only; tool/mem/run.sh): the spec §2 "at rest after
/// real use" figure. Rounds of show → scroll the whole history (waiting for
/// every decode) → hide → rest, logging PSS after each rest.
Future<void> runMemSelftest({
  required PanelWindow panel,
  required ScrollController scroll,
  required Future<void> Function() trim,
}) async {
  final rest = Duration(seconds: int.tryParse(Platform.environment['CLIPPY_MEM_REST'] ?? '') ?? 60);
  await Future<void>.delayed(const Duration(seconds: 8));
  logLine('mem fresh-hidden ${memNow()}');
  for (var round = 1; round <= 3; round++) {
    await panel.show();
    await _settle();
    final pages = await _scrollThrough(scroll);
    logLine('mem r$round scrolled $pages pages ${memNow()}');
    await panel.hide();
    await Future<void>.delayed(rest);
    await trim();
    logLine('mem r$round rest+${rest.inSeconds}s ${memNow()}');
  }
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
