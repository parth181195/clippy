import 'dart:async';
import 'dart:convert';

import 'package:dbus/dbus.dart';

import '../app/mem.dart' show logLine;

/// Tells phones on the network where this computer is (P11-08): they ask
/// only after two failed reconnects, to find a changed address.
abstract class Advertiser {
  /// False when nothing could advertise (no Avahi): sync still works by
  /// the QR's address.
  Future<bool> start({required String name, required String deviceId, required int port, required String version});
  Future<void> stop();
  bool get active;
}

/// A DNS-SD instance name: at most 63 bytes of UTF-8, cut on a character
/// (a longer one fails AddService, M5 review M8).
String mdnsName(String name) {
  final runes = name.runes.toList();
  var bytes = 0, n = 0;
  for (final r in runes) {
    final size = utf8.encode(String.fromCharCode(r)).length;
    if (bytes + size > 63) break;
    bytes += size;
    n++;
  }
  final cut = String.fromCharCodes(runes.take(n)).trim();
  return cut.isEmpty ? 'clippy-desktop' : cut;
}

/// `_clippy._tcp` through Avahi on the system bus (plan 5 Call 1): Avahi
/// answers on each interface with that interface's address, handles name
/// clashes and address changes, and shares 5353 with nothing of ours. The
/// bus exists only between [start] and [stop].
class AvahiAdvertiser implements Advertiser {
  AvahiAdvertiser({DBusClient Function()? systemBus, this.timeout = const Duration(seconds: 2)})
      : _connect = systemBus ?? DBusClient.system;
  final DBusClient Function() _connect;
  final Duration timeout;

  DBusClient? _bus;
  DBusObjectPath? _group;
  StreamSubscription<DBusSignal>? _state;
  StreamSubscription<DBusNameOwnerChangedEvent>? _owner;
  ({String name, String deviceId, int port, String version})? _service;
  bool _active = false;

  static const _avahi = 'org.freedesktop.Avahi';

  @override
  bool get active => _active;

  DBusRemoteObject _obj(DBusClient bus, String path) => DBusRemoteObject(bus, name: _avahi, path: DBusObjectPath(path));

  @override
  Future<bool> start({required String name, required String deviceId, required int port, required String version}) async {
    await stop();
    name = mdnsName(name);
    _service = (name: name, deviceId: deviceId, port: port, version: version);
    final bus = _bus = _connect();
    // Avahi restarting (a new owner) gets the service again.
    _owner = bus.nameOwnerChanged.listen((e) {
      if (e.name == _avahi && e.newOwner != null && _service != null) unawaited(_publish(name));
    });
    return _publish(name);
  }

  Future<bool> _publish(String name) async {
    final bus = _bus, s = _service;
    if (bus == null || s == null) return false;
    try {
      await _state?.cancel();
      // A clash re-publishes: the old group goes first, or Avahi keeps it.
      final old = _group;
      _group = null;
      if (old != null) {
        try {
          await _obj(bus, old.value).callMethod('$_avahi.EntryGroup', 'Free', const []).timeout(timeout);
        } catch (_) {}
      }
      final group = _group = (await _obj(bus, '/')
              .callMethod('$_avahi.Server', 'EntryGroupNew', const [], replySignature: DBusSignature('o'))
              .timeout(timeout))
          .values[0]
          .asObjectPath();
      _state = DBusRemoteObjectSignalStream(object: _obj(bus, group.value), interface: '$_avahi.EntryGroup', name: 'StateChanged')
          .listen((sig) async {
        // 3: another host has the name; take Avahi's alternative and add again.
        if (sig.values.isNotEmpty && sig.values[0].asInt32() == 3) {
          final alt = (await _obj(bus, '/').callMethod('$_avahi.Server', 'GetAlternativeServiceName', [DBusString(name)],
                  replySignature: DBusSignature('s')))
              .values[0]
              .asString();
          logLine('[sync] mdns name taken: now "$alt"');
          await _publish(mdnsName(alt));
        }
      });
      await _obj(bus, group.value).callMethod('$_avahi.EntryGroup', 'AddService', [
        const DBusInt32(-1), // every interface
        const DBusInt32(-1), // IPv4 and IPv6
        const DBusUint32(0),
        DBusString(name),
        const DBusString('_clippy._tcp'),
        const DBusString(''),
        const DBusString(''),
        DBusUint16(s.port),
        DBusArray(DBusSignature('ay'), [
          for (final t in ['device_id=${s.deviceId}', 'version=${s.version}']) DBusArray.byte(utf8.encode(t)),
        ]),
      ]).timeout(timeout);
      await _obj(bus, group.value).callMethod('$_avahi.EntryGroup', 'Commit', const []).timeout(timeout);
      _active = true;
      logLine('[sync] mdns: _clippy._tcp "$name" on ${s.port}');
      return true;
    } catch (e) {
      _active = false;
      logLine('[sync] mdns unavailable: ${e.runtimeType}');
      return false;
    }
  }

  @override
  Future<void> stop() async {
    final bus = _bus, group = _group;
    _service = null;
    _active = false;
    await _state?.cancel();
    await _owner?.cancel();
    _state = null;
    _owner = null;
    _group = null;
    _bus = null;
    if (bus == null) return;
    if (group != null) {
      try {
        await _obj(bus, group.value).callMethod('$_avahi.EntryGroup', 'Free', const []).timeout(timeout);
      } catch (_) {}
    }
    await bus.close();
  }
}
