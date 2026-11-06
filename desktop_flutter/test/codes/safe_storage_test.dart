import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/codes/native/openssl.dart';
import 'package:clippy_desktop/codes/safe_storage.dart';
import 'package:clippy_desktop/codes/secret_service.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List hex(String h) => Uint8List.fromList([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);

/// The parts of the Secret Service API Clippy uses, in memory.
class FakeSecrets {
  FakeSecrets(this.client, {this.locked = false, this.unlockWorks = true});
  final DBusClient client;
  final bool locked;

  /// False: Unlock needs the desktop's prompt and leaves the item locked.
  final bool unlockWorks;
  final items = <String, ({Map<String, String> attrs, Uint8List value, String label})>{};
  var unlockCalls = 0;

  Future<void> register() async {
    await client.requestName('org.freedesktop.secrets');
    await client.registerObject(_Service(this));
    await client.registerObject(_Collection(this));
  }
}

class _Service extends DBusObject {
  _Service(this.f) : super(DBusObjectPath('/org/freedesktop/secrets'));
  final FakeSecrets f;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    switch (call.name) {
      case 'OpenSession':
        return DBusMethodSuccessResponse([DBusVariant(const DBusString('')), DBusObjectPath('/org/freedesktop/secrets/session/s1')]);
      case 'SearchItems':
        final want = readStringDict(call.values[0]);
        final hits = [
          for (final MapEntry(:key, :value) in f.items.entries)
            if (want.entries.every((e) => value.attrs[e.key] == e.value)) DBusObjectPath(key)
        ];
        final stillLocked = f.locked && (f.unlockCalls == 0 || !f.unlockWorks);
        return DBusMethodSuccessResponse([
          DBusArray.objectPath(stillLocked ? const [] : hits),
          DBusArray.objectPath(stillLocked ? hits : const []),
        ]);
      case 'Unlock':
        f.unlockCalls++;
        return f.unlockWorks
            ? DBusMethodSuccessResponse([call.values[0], DBusObjectPath('/')])
            : DBusMethodSuccessResponse([DBusArray.objectPath(const []), DBusObjectPath('/org/freedesktop/secrets/prompt/p1')]);
      case 'GetSecrets':
        final session = call.values[1];
        return DBusMethodSuccessResponse([
          DBusDict(DBusSignature('o'), DBusSignature('(oayays)'), {
            for (final p in call.values[0].asObjectPathArray())
              p: DBusStruct([session, DBusArray.byte(const []), DBusArray.byte(f.items[p.value]!.value), const DBusString('text/plain')]),
          }),
        ]);
      case 'ReadAlias':
        return DBusMethodSuccessResponse([DBusObjectPath('/org/freedesktop/secrets/collection/login')]);
    }
    return DBusMethodErrorResponse.unknownMethod();
  }
}

class _Collection extends DBusObject {
  _Collection(this.f) : super(DBusObjectPath('/org/freedesktop/secrets/collection/login'));
  final FakeSecrets f;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.name != 'CreateItem') return DBusMethodErrorResponse.unknownMethod();
    final props = call.values[0].asStringVariantDict();
    final secret = call.values[1].asStruct();
    final path = '/org/freedesktop/secrets/collection/login/${f.items.length + 1}';
    f.items[path] = (
      attrs: readStringDict(props['org.freedesktop.Secret.Item.Attributes']!),
      value: Uint8List.fromList(secret[2].asByteArray().toList()),
      label: props['org.freedesktop.Secret.Item.Label']!.asString(),
    );
    return DBusMethodSuccessResponse([DBusObjectPath(path), DBusObjectPath('/')]);
  }
}

void main() {
  DBusServer? server;
  late DBusClient serviceSide, appSide;
  late FakeSecrets secrets;

  Future<void> start({bool locked = false, bool register = true, bool unlockWorks = true}) async {
    final srv = server = DBusServer();
    final address = await srv.listenAddress(DBusAddress.unix(dir: Directory.systemTemp));
    serviceSide = DBusClient(address);
    appSide = DBusClient(address);
    secrets = FakeSecrets(serviceSide, locked: locked, unlockWorks: unlockWorks);
    if (register) await secrets.register();
  }

  tearDown(() async {
    final srv = server;
    if (srv == null) return; // the AES test needs no bus
    await appSide.close();
    await serviceSide.close();
    await srv.close();
    server = null;
  });

  test('AES-128-CBC matches openssl enc (16-space IV, PKCS#7)', () {
    final iv = Uint8List.fromList(List.filled(16, 0x20));
    final key = hex('dc6f1515028e28d4ad95080420e735ff'); // PBKDF2-SHA1("testpassword", "saltysalt", 1)
    final enc = hex('e7434c352d12e314e70eab24d83e103b6fd0e47967e7f4a47502b01619dfb1fc');
    expect(utf8.decode(aes128Cbc(key, iv, enc, encrypt: false)), 'JBSWY3DPEHPK3PXP');
    expect(aes128Cbc(key, iv, Uint8List.fromList(utf8.encode('JBSWY3DPEHPK3PXP')), encrypt: true), enc);
    expect(() => aes128Cbc(key, iv, Uint8List(16), encrypt: false), throwsA(isA<SafeStorageError>()));
  });

  test("v0.4.2's key item (v2 schema, application clippy) decrypts Electron's v11 blobs (Review Focus 3)", () async {
    await start();
    secrets.items['/org/freedesktop/secrets/collection/login/9'] = (
      attrs: {'xdg:schema': 'chrome_libsecret_os_crypt_password_v2', 'application': 'clippy'},
      value: Uint8List.fromList(utf8.encode('testpassword')),
      label: 'Chromium Safe Storage',
    );
    final s = await SafeStorage.open(bus: appSide);
    expect((s.available, s.backend), (true, 'gnome_libsecret'));
    final blob = Uint8List.fromList([...utf8.encode('v11'), ...hex('e7434c352d12e314e70eab24d83e103b6fd0e47967e7f4a47502b01619dfb1fc')]);
    expect(s.decrypt(blob), 'JBSWY3DPEHPK3PXP');
    expect(s.decrypt(s.encrypt('GEZDGNBVGY3TQOJQ')), 'GEZDGNBVGY3TQOJQ');
    expect(String.fromCharCodes(s.encrypt('x').sublist(0, 3)), 'v11');
    expect(secrets.items, hasLength(1)); // found, not created
  });

  test("v10 blobs (Chromium's hard-coded key) are read", () async {
    await start();
    final s = await SafeStorage.open(bus: appSide);
    final blob = Uint8List.fromList([...utf8.encode('v10'), ...hex('c02d9171c4feccb1b8f6dc8cd949a37dade7a0cf7ac4c77479ef60d657096d13')]);
    expect(s.decrypt(blob), 'GEZDGNBVGY3TQOJQ');
  });

  test("no item: one is created with v0.4.2's schema and attributes, and found next time", () async {
    await start();
    final s = await SafeStorage.open(bus: appSide);
    expect(s.available, true);
    final item = secrets.items.values.single;
    expect(item.attrs, {'xdg:schema': 'chrome_libsecret_os_crypt_password_v2', 'application': 'clippy'});
    expect(base64.decode(utf8.decode(item.value)), hasLength(16));
    final again = await SafeStorage.open(bus: appSide);
    expect(again.decrypt(s.encrypt('JBSWY3DPEHPK3PXP')), 'JBSWY3DPEHPK3PXP');
    expect(secrets.items, hasLength(1));
  });

  test('a locked item is unlocked first', () async {
    await start(locked: true);
    secrets.items['/org/freedesktop/secrets/collection/login/9'] = (
      attrs: {'xdg:schema': 'chrome_libsecret_os_crypt_password_v2', 'application': 'clippy'},
      value: Uint8List.fromList(utf8.encode('testpassword')),
      label: 'x',
    );
    final s = await SafeStorage.open(bus: appSide);
    expect(secrets.unlockCalls, 1);
    expect(s.available, true);
    expect(secrets.items, hasLength(1));
  });

  test('no Secret Service: no keyring, and nothing to encrypt with (P09-24, Review Focus 2)', () async {
    await start(register: false);
    final s = await SafeStorage.open(bus: appSide, timeout: const Duration(milliseconds: 300));
    expect((s.available, s.backend), (false, 'none'));
    expect(() => s.encrypt('x'), throwsA(isA<SafeStorageError>()));
  });

  test("an item that stays locked means no keyring for now, never a second key", () async {
    await start(locked: true, unlockWorks: false);
    secrets.items['/org/freedesktop/secrets/collection/login/9'] = (
      attrs: {'xdg:schema': 'chrome_libsecret_os_crypt_password_v2', 'application': 'clippy'},
      value: Uint8List.fromList(utf8.encode('testpassword')),
      label: 'x',
    );
    final s = await SafeStorage.open(bus: appSide);
    expect(s.available, false);
    expect(secrets.items, hasLength(1));
  });
}
