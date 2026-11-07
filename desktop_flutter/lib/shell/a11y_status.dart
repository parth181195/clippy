import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../app/mem.dart';

const a11yStatusInterface = 'org.a11y.Status';

/// Whether assistive technology wants this app's accessibility tree:
/// AT-SPI's own switch (`org.a11y.Status` on the session bus: IsEnabled, the
/// desktop's accessibility setting, or ScreenReaderEnabled, Orca), watched
/// live. Off when there is no accessibility bus.
///
/// Why: Flutter's Linux embedder turns semantics on at start and keeps an ATK
/// node for every semantics node it is ever sent (fl_view_accessible.cc never
/// removes one, through Flutter 3.41 and master). Each panel show builds its
/// cards afresh with new node ids, so ~1 KB of native heap stayed behind per
/// card until the 16-bit ids wrap: ~57 MB at worst (plan 7, Task 11's soak).
/// [SemanticsGate] sends no tree while this is off, as Chromium (v0.4.2's
/// Electron) builds none until an assistive tool asks.
class A11yStatus {
  A11yStatus._(this._object);
  final DBusRemoteObject _object;
  final active = ValueNotifier(false);
  StreamSubscription<DBusPropertiesChangedSignal>? _changes;
  bool _enabled = false, _screenReader = false;

  static Future<A11yStatus> watch(DBusClient bus, {Duration timeout = const Duration(seconds: 2)}) async {
    final s = A11yStatus._(DBusRemoteObject(bus, name: 'org.a11y.Bus', path: DBusObjectPath('/org/a11y/bus')));
    try {
      s._changes = s._object.propertiesChanged.listen((signal) {
        if (signal.propertiesInterface != a11yStatusInterface) return;
        s._apply(signal.changedProperties);
        if (signal.invalidatedProperties.isNotEmpty) unawaited(s._read(timeout));
      }, onError: (_) {});
      await s._read(timeout);
    } catch (_) {
      // No accessibility bus: nothing can read the tree, so it stays off.
    }
    return s;
  }

  Future<void> _read(Duration timeout) async {
    try {
      _apply(await _object.getAllProperties(a11yStatusInterface).timeout(timeout));
    } catch (_) {}
  }

  void _apply(Map<String, DBusValue> props) {
    if (props['IsEnabled'] case DBusBoolean(:final value)) _enabled = value;
    if (props['ScreenReaderEnabled'] case DBusBoolean(:final value)) _screenReader = value;
    final on = _enabled || _screenReader;
    if (on == active.value) return;
    active.value = on;
    logLine('[a11y] accessibility tree ${on ? 'on' : 'off'}');
  }

  Future<void> close() async {
    await _changes?.cancel();
    active.dispose();
  }
}

/// The app's semantics, only while [active]: off, the engine is sent no
/// nodes below this; on again, the whole tree is sent afresh.
class SemanticsGate extends StatelessWidget {
  const SemanticsGate({super.key, required this.active, required this.child});
  final ValueListenable<bool> active;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: active,
        builder: (context, on, child) => ExcludeSemantics(excluding: !on, child: child),
        child: child,
      );
}
