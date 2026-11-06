import 'dart:typed_data';

import 'package:dbus/dbus.dart';

/// Just enough of the freedesktop Secret Service to hold Clippy's key:
/// search, unlock, read and create an item, in a plain session over the
/// session bus (the same item libsecret, and so Chromium, uses).
class SecretServiceClient {
  SecretServiceClient(this.bus, {this.timeout = const Duration(seconds: 5)});
  final DBusClient bus;
  final Duration timeout;

  static const _name = 'org.freedesktop.secrets';
  static const _service = 'org.freedesktop.Secret.Service';

  DBusRemoteObject _obj(String path) => DBusRemoteObject(bus, name: _name, path: DBusObjectPath(path));

  Future<DBusMethodSuccessResponse> _call(String path, String iface, String method, List<DBusValue> args,
          {DBusSignature? reply}) =>
      _obj(path).callMethod(iface, method, args, replySignature: reply).timeout(timeout);

  DBusObjectPath? _session;

  Future<DBusObjectPath> _openSession() async =>
      _session ??= (await _call('/org/freedesktop/secrets', _service, 'OpenSession',
              [const DBusString('plain'), DBusVariant(const DBusString(''))], reply: DBusSignature('vo')))
          .values[1]
          .asObjectPath();

  /// Items whose attributes match, unlocked if they were locked; and how
  /// many stayed locked (their unlock needs the desktop's prompt).
  Future<({List<DBusObjectPath> items, int stillLocked})> search(Map<String, String> attributes) async {
    final r = await _call('/org/freedesktop/secrets', _service, 'SearchItems', [stringDict(attributes)],
        reply: DBusSignature('aoao'));
    final unlocked = r.values[0].asObjectPathArray().toList();
    final locked = r.values[1].asObjectPathArray().toList();
    var stillLocked = 0;
    if (locked.isNotEmpty) {
      final u = await _call('/org/freedesktop/secrets', _service, 'Unlock', [DBusArray.objectPath(locked)],
          reply: DBusSignature('aoo'));
      final opened = u.values[0].asObjectPathArray().toList();
      unlocked.addAll(opened);
      // A prompt (the keyring's password dialog) is left to the desktop.
      stillLocked = locked.length - opened.length;
    }
    return (items: unlocked, stillLocked: stillLocked);
  }

  Future<Uint8List?> secretOf(DBusObjectPath item) async {
    final session = await _openSession();
    final r = await _call('/org/freedesktop/secrets', _service, 'GetSecrets', [DBusArray.objectPath([item]), session],
        reply: DBusSignature('a{o(oayays)}'));
    final dict = r.values[0].asDict();
    final secret = dict[item]?.asStruct();
    return secret == null ? null : Uint8List.fromList(secret[2].asByteArray().toList());
  }

  /// Stores [value] in the default collection.
  Future<DBusObjectPath> create(
      {required String label, required Map<String, String> attributes, required Uint8List value}) async {
    final session = await _openSession();
    final collection = (await _call('/org/freedesktop/secrets', _service, 'ReadAlias', [const DBusString('default')],
            reply: DBusSignature('o')))
        .values[0]
        .asObjectPath();
    if (collection.value == '/') throw StateError('no default collection');
    final r = await _call(collection.value, 'org.freedesktop.Secret.Collection', 'CreateItem', [
      DBusDict.stringVariant({
        'org.freedesktop.Secret.Item.Label': DBusString(label),
        'org.freedesktop.Secret.Item.Attributes': stringDict(attributes),
      }),
      DBusStruct([session, DBusArray.byte(const []), DBusArray.byte(value), const DBusString('text/plain')]),
      const DBusBoolean(false),
    ], reply: DBusSignature('oo'));
    return r.values[0].asObjectPath();
  }
}

/// An `a{ss}`: dbus 0.8 has no shorthand for one.
DBusDict stringDict(Map<String, String> m) =>
    DBusDict(DBusSignature('s'), DBusSignature('s'), {for (final e in m.entries) DBusString(e.key): DBusString(e.value)});

Map<String, String> readStringDict(DBusValue v) =>
    {for (final e in v.asDict().entries) e.key.asString(): e.value.asString()};
