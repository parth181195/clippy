import 'package:dbus/dbus.dart';

import '../shell/portal_request.dart';
import 'shot_source.dart';

/// GNOME's own picker through `org.freedesktop.portal.Screenshot`
/// (interactive, modal): it saves the shot to ~/Pictures/Screenshots and
/// puts it on the clipboard too (plan 6 Call 1).
class PortalShots implements ShotSource {
  PortalShots(this.bus, {this.timeout = const Duration(minutes: 5)});
  final DBusClient bus;
  final Duration timeout;

  @override
  bool get leavesClipboardCopy => true;

  @override
  Future<ShotResult> capture() async {
    final a = await portalRequest(bus,
        interface: 'org.freedesktop.portal.Screenshot',
        method: 'Screenshot',
        args: const [DBusString('')],
        options: const {'interactive': DBusBoolean(true), 'modal': DBusBoolean(true)},
        timeout: timeout);
    if (a == null) return const ShotFailed('Screenshots need the desktop portal');
    if (a.code == 1) return const ShotCancelled();
    final uri = a.results['uri']?.asString();
    if (a.code != 0 || uri == null) return const ShotFailed('Couldn’t open the screenshot');
    try {
      return ShotTaken(Uri.parse(uri).toFilePath());
    } on UnsupportedError {
      return const ShotFailed('Couldn’t open the screenshot');
    }
  }
}
