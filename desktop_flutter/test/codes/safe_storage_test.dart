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
  bool locked;

  /// False: Unlock needs the desktop's prompt and leaves the item locked.
  final bool unlockWorks;
  final items = <String, ({Map<String, String> attrs, Uint8List value, String label})>{};
  var unlockCalls = 0, prompts = 0;

  /// KeePassXC's ways: a locked collection whose search answers nothing,
  /// and a CreateItem that always returns a prompt.
  bool collectionLocked = false, hideWhenLocked = false, createNeedsPrompt = false;

  /// What the dialog's person does; and a store that keeps a different value.
  bool promptAccepts = true, corruptStore = false;
  void Function()? _pending;
  late final _prompt = _Prompt(this);

  Future<void> register() async {
    await client.requestName('org.freedesktop.secrets');
    await client.registerObject(_Service(this));
    await client.registerObject(_Collection(this));
    await client.registerObject(_prompt);
  }

  String store(Map<String, String> attrs, Uint8List value, String label) {
    final path = '/org/freedesktop/secrets/collection/login/${items.length + 1}';
    items[path] = (attrs: attrs, value: corruptStore ? Uint8List.fromList([...value, 1]) : value, label: label);
    return path;
  }
}

/// The desktop's dialog: Prompt answers at once with Completed.
class _Prompt extends DBusObject {
  _Prompt(this.f) : super(DBusObjectPath('/org/freedesktop/secrets/prompt/p1'));
  final FakeSecrets f;
  DBusValue result = DBusArray.objectPath(const []);

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.name != 'Prompt') return DBusMethodErrorResponse.unknownMethod();
    f.prompts++;
    Future<void>.delayed(const Duration(milliseconds: 20), () async {
      if (f.promptAccepts) f._pending?.call();
      await emitSignal('org.freedesktop.Secret.Prompt', 'Completed', [DBusBoolean(!f.promptAccepts), DBusVariant(result)]);
    });
    return DBusMethodSuccessResponse();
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
        if (f.collectionLocked && f.hideWhenLocked) {
          return DBusMethodSuccessResponse([DBusArray.objectPath(const []), DBusArray.objectPath(const [])]);
        }
        final stillLocked = f.locked && (f.unlockCalls == 0 || !f.unlockWorks);
        return DBusMethodSuccessResponse([
          DBusArray.objectPath(stillLocked ? const [] : hits),
          DBusArray.objectPath(stillLocked ? hits : const []),
        ]);
      case 'Unlock':
        f.unlockCalls++;
        if (f.unlockWorks) {
          f.collectionLocked = false;
          return DBusMethodSuccessResponse([call.values[0], DBusObjectPath('/')]);
        }
        f._prompt.result = call.values[0];
        f._pending = () {
          f.locked = false;
          f.collectionLocked = false;
        };
        return DBusMethodSuccessResponse([DBusArray.objectPath(const []), DBusObjectPath('/org/freedesktop/secrets/prompt/p1')]);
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
  Future<DBusMethodResponse> getProperty(String interface, String name) async =>
      interface == 'org.freedesktop.Secret.Collection' && name == 'Locked'
          ? DBusGetPropertyResponse(DBusBoolean(f.collectionLocked))
          : DBusMethodErrorResponse.unknownProperty();

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.name != 'CreateItem') return DBusMethodErrorResponse.unknownMethod();
    final props = call.values[0].asStringVariantDict();
    final secret = call.values[1].asStruct();
    String create() => f.store(readStringDict(props['org.freedesktop.Secret.Item.Attributes']!),
        Uint8List.fromList(secret[2].asByteArray().toList()), props['org.freedesktop.Secret.Item.Label']!.asString());
    if (f.createNeedsPrompt) {
      // KeePassXC: no item, a prompt; the item exists only once it's accepted.
      f._pending = () => f._prompt.result = DBusObjectPath(create());
      f._prompt.result = DBusObjectPath('/');
      return DBusMethodSuccessResponse([DBusObjectPath('/'), DBusObjectPath('/org/freedesktop/secrets/prompt/p1')]);
    }
    return DBusMethodSuccessResponse([DBusObjectPath(create()), DBusObjectPath('/')]);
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
    expect((s.available, s.locked), (false, true));
    expect(secrets.items, hasLength(1));
    // Opening Codes runs the keyring's dialog (I4): unlocked, the same key.
    final opened = await SafeStorage.open(bus: appSide, interactive: true);
    expect((opened.available, secrets.prompts, secrets.items.length), (true, 1, 1));
    expect(opened.decrypt(SafeStorage.withPassword('testpassword').encrypt('A')), 'A');
  });

  // Final review (M4), C1: a key that was never stored lost every code at
  // the next start.
  test('a service that asks before storing (KeePassXC): locked at start, stored once accepted', () async {
    await start();
    secrets.createNeedsPrompt = true;
    final atStart = await SafeStorage.open(bus: appSide);
    expect((atStart.available, atStart.locked, secrets.items.length, secrets.prompts), (false, true, 0, 0));
    secrets.promptAccepts = false;
    final dismissed = await SafeStorage.open(bus: appSide, interactive: true);
    expect((dismissed.available, dismissed.locked, secrets.items.length), (false, true, 0));
    secrets.promptAccepts = true;
    final accepted = await SafeStorage.open(bus: appSide, interactive: true);
    expect((accepted.available, secrets.items.length), (true, 1));
    final blob = accepted.encrypt('JBSWY3DPEHPK3PXP');
    expect((await SafeStorage.open(bus: appSide)).decrypt(blob), 'JBSWY3DPEHPK3PXP'); // really stored
  });

  test("a locked collection hiding v0.4.2's item (KeePassXC) is locked, never a second key", () async {
    await start();
    secrets.items['/org/freedesktop/secrets/collection/login/9'] = (
      attrs: {'xdg:schema': 'chrome_libsecret_os_crypt_password_v2', 'application': 'clippy'},
      value: Uint8List.fromList(utf8.encode('testpassword')),
      label: 'clippy Safe Storage',
    );
    secrets
      ..collectionLocked = true
      ..hideWhenLocked = true;
    final atStart = await SafeStorage.open(bus: appSide);
    expect((atStart.available, atStart.locked, secrets.items.length), (false, true, 1));
    // Opening Codes runs the unlock dialog; then the old item is found.
    final s = await SafeStorage.open(bus: appSide, interactive: true);
    expect((s.available, secrets.items.length), (true, 1));
    expect(s.decrypt(SafeStorage.withPassword('testpassword').encrypt('JBSWY3DPEHPK3PXP')), 'JBSWY3DPEHPK3PXP');
  });

  test('a created key the keyring returns changed is not used', () async {
    await start();
    secrets.corruptStore = true;
    final s = await SafeStorage.open(bus: appSide);
    expect((s.available, s.locked), (false, false));
  });
}
