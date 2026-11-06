import 'dart:async';
import 'dart:typed_data';

import 'package:dbus/dbus.dart';

/// Just enough of the freedesktop Secret Service to hold Clippy's key:
/// search, unlock, read and create an item, in a plain session over the
/// session bus (the same item libsecret, and so Chromium, uses).
class SecretServiceClient {
  SecretServiceClient(this.bus,
      {this.timeout = const Duration(seconds: 5), this.promptTimeout = const Duration(minutes: 2)});
  final DBusClient bus;
  final Duration timeout;

  /// How long a prompt (the keyring's password or permission dialog) may
  /// stay open: someone is typing.
  final Duration promptTimeout;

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
  /// many stayed locked. With [prompt], an unlock that needs the desktop's
  /// dialog runs it; without, it's left locked.
  Future<({List<DBusObjectPath> items, int stillLocked})> search(Map<String, String> attributes,
      {bool prompt = false}) async {
    final r = await _call('/org/freedesktop/secrets', _service, 'SearchItems', [stringDict(attributes)],
        reply: DBusSignature('aoao'));
    final unlocked = r.values[0].asObjectPathArray().toList();
    final locked = r.values[1].asObjectPathArray().toList();
    var stillLocked = 0;
    if (locked.isNotEmpty) {
      final opened = await unlock(locked, prompt: prompt);
      unlocked.addAll(opened);
      stillLocked = locked.length - opened.length;
    }
    return (items: unlocked, stillLocked: stillLocked);
  }

  /// Unlocks [paths]: those unlocked at once, plus, with [prompt], those the
  /// desktop's dialog unlocked.
  Future<List<DBusObjectPath>> unlock(List<DBusObjectPath> paths, {bool prompt = false}) async {
    final u = await _call('/org/freedesktop/secrets', _service, 'Unlock', [DBusArray.objectPath(paths)],
        reply: DBusSignature('aoo'));
    final opened = u.values[0].asObjectPathArray().toList();
    final promptPath = u.values[1].asObjectPath();
    if (prompt && promptPath.value != '/') {
      final result = await runPrompt(promptPath);
      if (result != null && result.signature == DBusSignature('ao')) opened.addAll(result.asObjectPathArray());
    }
    return opened;
  }

  /// Runs a prompt and waits for its Completed signal: the result, or null
  /// when it was dismissed or timed out.
  Future<DBusValue?> runPrompt(DBusObjectPath prompt) async {
    final done = Completer<DBusValue?>();
    final signals = DBusRemoteObjectSignalStream(
        object: _obj(prompt.value), interface: 'org.freedesktop.Secret.Prompt', name: 'Completed');
    final sub = signals.listen((s) {
      if (done.isCompleted || s.values.length < 2) return;
      done.complete(s.values[0].asBoolean() ? null : s.values[1].asVariant());
    });
    try {
      await _call(prompt.value, 'org.freedesktop.Secret.Prompt', 'Prompt', [const DBusString('')]);
      return await done.future.timeout(promptTimeout, onTimeout: () => null);
    } finally {
      await sub.cancel();
    }
  }

  /// The default collection, or null when there's none.
  Future<DBusObjectPath?> defaultCollection() async {
    final c = (await _call('/org/freedesktop/secrets', _service, 'ReadAlias', [const DBusString('default')],
            reply: DBusSignature('o')))
        .values[0]
        .asObjectPath();
    return c.value == '/' ? null : c;
  }

  /// Whether [collection] is locked. Some services (KeePassXC) answer a
  /// search with nothing while locked, so it's read before creating.
  Future<bool> isLocked(DBusObjectPath collection) async {
    final r = await _call(collection.value, 'org.freedesktop.DBus.Properties', 'Get',
        [const DBusString('org.freedesktop.Secret.Collection'), const DBusString('Locked')],
        reply: DBusSignature('v'));
    return r.values[0].asVariant().asBoolean();
  }

  Future<Uint8List?> secretOf(DBusObjectPath item) async {
    final session = await _openSession();
    final r = await _call('/org/freedesktop/secrets', _service, 'GetSecrets', [DBusArray.objectPath([item]), session],
        reply: DBusSignature('a{o(oayays)}'));
    final dict = r.values[0].asDict();
    final secret = dict[item]?.asStruct();
    return secret == null ? null : Uint8List.fromList(secret[2].asByteArray().toList());
  }

  /// Stores [value] in [collection]. A service that answers with a prompt
  /// (KeePassXC asks every time) runs it only with [prompt]; otherwise, or
  /// when it's dismissed, [PromptNeeded] is thrown: nothing was stored.
  Future<DBusObjectPath> create(DBusObjectPath collection,
      {required String label, required Map<String, String> attributes, required Uint8List value, bool prompt = false}) async {
    final session = await _openSession();
    final r = await _call(collection.value, 'org.freedesktop.Secret.Collection', 'CreateItem', [
      DBusDict.stringVariant({
        'org.freedesktop.Secret.Item.Label': DBusString(label),
        'org.freedesktop.Secret.Item.Attributes': stringDict(attributes),
      }),
      DBusStruct([session, DBusArray.byte(const []), DBusArray.byte(value), const DBusString('text/plain')]),
      const DBusBoolean(false),
    ], reply: DBusSignature('oo'));
    final item = r.values[0].asObjectPath(), promptPath = r.values[1].asObjectPath();
    if (item.value != '/') return item;
    if (!prompt || promptPath.value == '/') throw const PromptNeeded();
    final result = await runPrompt(promptPath);
    if (result == null || result.signature != DBusSignature('o') || result.asObjectPath().value == '/') {
      throw const PromptNeeded();
    }
    return result.asObjectPath();
  }
}

/// The service wants the person's OK (a dialog) before it stores anything.
class PromptNeeded implements Exception {
  const PromptNeeded();
}

/// An `a{ss}`: dbus 0.8 has no shorthand for one.
DBusDict stringDict(Map<String, String> m) =>
    DBusDict(DBusSignature('s'), DBusSignature('s'), {for (final e in m.entries) DBusString(e.key): DBusString(e.value)});

Map<String, String> readStringDict(DBusValue v) =>
    {for (final e in v.asDict().entries) e.key.asString(): e.value.asString()};
