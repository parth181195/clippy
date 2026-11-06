import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

/// Gives the panel's memory back when it hides, and sets it up again on show
/// (spec §5.5 rule 7: the best arm of the 2026-11-05 panel spike).
class PanelMemory {
  PanelMemory({required this.mounted, required this.trim});

  /// The panel's widget tree is mounted only while this is true.
  final ValueNotifier<bool> mounted;

  /// Native `malloc_trim` (ClipboardChannel.trim).
  final Future<void> Function() trim;

  Timer? _trimTimer;

  /// Steps 1–4 and 6; the caller hides the window (step 5) after this returns.
  Future<void> release() async {
    // 1. Unmount, and let the frame that drops the tree run.
    mounted.value = false;
    await SchedulerBinding.instance.endOfFrame;
    // 2. Forget decoded images.
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    // 3. Render one frame small, so the full-width surfaces are reallocated.
    await windowManager.setSize(const Size(1, 1));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await SchedulerBinding.instance.endOfFrame;
    // 4. Empty Flutter's GPU resource cache while hidden.
    await SystemChannels.skia.invokeMethod<void>('Skia.setResourceCacheMaxBytes', 0);
    // 6. Hand freed heap pages back once the hide has settled.
    _trimTimer?.cancel();
    _trimTimer = Timer(const Duration(seconds: 2), () => unawaited(trim()));
  }

  /// Before showing: the GPU cache limit back to roughly the engine's own
  /// default for this surface, and the tree mounted again.
  Future<void> restore(Size panelSize) async {
    _trimTimer?.cancel();
    await SystemChannels.skia
        .invokeMethod<void>('Skia.setResourceCacheMaxBytes', (panelSize.width * panelSize.height * 4 * 12).round());
    mounted.value = true;
  }
}
