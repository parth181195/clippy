
import 'package:flutter/services.dart';

import 'geometry.dart';

/// The `clippy/screen` channel: GDK's monitors and pointer, in XWayland's
/// global coordinates (what the window is placed in).
class ScreenChannel {
  const ScreenChannel([this._channel = const MethodChannel('clippy/screen')]);
  final MethodChannel _channel;

  Future<({List<ScreenDisplay> all, ScreenDisplay primary})> displays() async {
    final raw = await _channel.invokeListMethod<Map<Object?, Object?>>('monitors') ?? const [];
    final all = <ScreenDisplay>[];
    ScreenDisplay? primary;
    for (final m in raw) {
      final d = ScreenDisplay(
        m['id'] as String,
        Rect.fromLTWH((m['x'] as int).toDouble(), (m['y'] as int).toDouble(), (m['width'] as int).toDouble(),
            (m['height'] as int).toDouble()),
      );
      all.add(d);
      if (m['primary'] == true) primary ??= d;
    }
    return (all: all, primary: primary ?? (all.isEmpty ? const ScreenDisplay('none', Rect.zero) : all.first));
  }

  Future<Offset?> cursor() async {
    final p = await _channel.invokeMapMethod<String, Object?>('cursor');
    if (p == null) return null;
    return Offset((p['x'] as int).toDouble(), (p['y'] as int).toDouble());
  }
}
