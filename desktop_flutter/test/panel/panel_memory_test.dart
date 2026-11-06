import 'dart:async';
import 'dart:ui';

import 'package:clippy_desktop/panel/panel_memory.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // A minimised window draws no frames (AppLifecycleState.hidden): release()
  // must not wait for one forever, or every later show/hide/paste queues
  // behind it (final review, Important 1).
  test('release finishes even when no frame ever comes', () async {
    final memory = PanelMemory(
      mounted: ValueNotifier(true),
      trim: () async {},
      frame: () => Completer<void>().future, // never completes
      setSize: (_) async {},
      setGpuCacheBytes: (_) async {},
    );
    await expectLater(memory.release().timeout(const Duration(seconds: 3)), completes);
  });

  test('release unmounts the panel and empties the GPU cache', () async {
    final mounted = ValueNotifier(true);
    final sizes = <Size>[];
    final caches = <int>[];
    await PanelMemory(
      mounted: mounted,
      trim: () async {},
      frame: () async {},
      setSize: (s) async => sizes.add(s),
      setGpuCacheBytes: (b) async => caches.add(b),
    ).release();
    expect(mounted.value, isFalse);
    expect(sizes, [const Size(1, 1)]);
    expect(caches, [0]);
  });
}
