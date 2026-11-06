import 'dart:async';
import 'dart:ui';

import 'package:dbus/dbus.dart';

/// Calls into the GNOME extension's `io.clippy.Shell` (spec §5.1).
class ShellClient {
  ShellClient(DBusClient bus)
      : _shell = DBusRemoteObject(bus, name: 'io.clippy.Shell', path: DBusObjectPath('/io/clippy/Shell'));

  final DBusRemoteObject _shell;

  /// Presses Ctrl+V (Ctrl+Shift+V when [shifted]) through the Shell's virtual
  /// keyboard. False if the extension isn't there or doesn't answer in time.
  Future<bool> pasteChord(bool shifted) async {
    try {
      await _shell
          .callMethod('io.clippy.Shell', 'PasteChord', [DBusBoolean(shifted)], replySignature: DBusSignature(''))
          .timeout(const Duration(milliseconds: 800));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The monitor under the pointer, as the Shell sees it. Null on any error:
  /// no extension (ServiceUnknown), an older one (UnknownMethod), or a timeout.
  Future<Rect?> pointerMonitor({Duration timeout = const Duration(milliseconds: 150)}) async {
    try {
      final reply = await _shell
          .callMethod('io.clippy.Shell', 'PointerMonitor', const [], replySignature: DBusSignature('iiii'))
          .timeout(timeout);
      final v = [for (final x in reply.values) x.asInt32().toDouble()];
      return Rect.fromLTWH(v[0], v[1], v[2], v[3]);
    } catch (_) {
      return null;
    }
  }
}
