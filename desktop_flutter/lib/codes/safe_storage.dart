import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dbus/dbus.dart';

import '../app/mem.dart' show logLine;
import 'native/openssl.dart';
import 'secret_service.dart';

export 'native/openssl.dart' show SafeStorageError;

/// 2FA secrets in Electron's safeStorage format on Linux (design doc §5.2,
/// P09-23, plan 4 Call 1): Chromium os_crypt `v11` blobs, AES-128-CBC with a
/// key derived from a password the Secret Service holds for v0.4.2 ("clippy").
/// Either app reads what the other wrote.
class SafeStorage {
  SafeStorage._(this._key, this.backend, {this.locked = false});

  final Uint8List? _key;

  /// No key because the keyring is locked, or wants the person's OK: the
  /// codes are fine, and opening Codes asks again (final review, M4).
  final bool locked;

  /// `gnome_libsecret`, as Electron reports it, or `none`.
  final String backend;

  bool get available => _key != null;

  /// A key from [password] directly (tests, and the import flow's checks).
  factory SafeStorage.withPassword(String password) => SafeStorage._(_derive(utf8.encode(password)), 'gnome_libsecret');

  /// No keyring.
  factory SafeStorage.none({bool locked = false}) => SafeStorage._(null, 'none', locked: locked);

  static const _v2 = 'chrome_libsecret_os_crypt_password_v2';
  static const _v1 = 'chrome_libsecret_os_crypt_password';
  static final _iv = Uint8List.fromList(List.filled(16, 0x20));

  /// PBKDF2-HMAC-SHA1 with Chromium's salt and one iteration: the first
  /// block is all there is.
  static Uint8List _derive(List<int> password) {
    final block = Hmac(sha1, password).convert([...utf8.encode('saltysalt'), 0, 0, 0, 1]).bytes;
    return Uint8List.fromList(block.sublist(0, 16));
  }

  /// Chromium's hard-coded key for `v10`, read but never written.
  static final _peanuts = _derive(utf8.encode('peanuts'));

  /// Finds v0.4.2's key item, or creates one like it; without a Secret
  /// Service there's no keyring and codes can't be stored (P09-24, PN-14).
  ///
  /// Never a second key (a second key splits the codes): a locked item, a
  /// locked default collection (KeePassXC hides items then), or a service
  /// that wants the person's OK means [locked], and nothing is created.
  /// [interactive] (opening Codes) runs the keyring's dialog instead; start
  /// never does. A created item is read back before it's used.
  static Future<SafeStorage> open(
      {DBusClient? bus, Duration timeout = const Duration(seconds: 5), bool interactive = false}) async {
    final client = bus ?? DBusClient.session();
    final secrets = SecretServiceClient(client, timeout: timeout);
    SafeStorage locked(String why) {
      logLine('[codes] keyring locked: $why');
      return SafeStorage._(null, 'none', locked: true);
    }

    try {
      Future<(SafeStorage?, int)> find() async {
        var stillLocked = 0;
        for (final (schema, app) in [(_v2, 'clippy'), (_v2, 'Clippy'), (_v1, 'clippy'), (_v1, 'Clippy')]) {
          final found = await secrets.search({'xdg:schema': schema, 'application': app}, prompt: interactive);
          stillLocked += found.stillLocked;
          for (final item in found.items) {
            final password = await secrets.secretOf(item);
            if (password != null && password.isNotEmpty) {
              return (SafeStorage._(_derive(password), 'gnome_libsecret'), stillLocked);
            }
          }
        }
        return (null, stillLocked);
      }

      var (found, stillLocked) = await find();
      if (found != null) return found;
      if (stillLocked > 0) return locked('the item is locked');
      final collection = await secrets.defaultCollection();
      if (collection == null) throw StateError('no default collection');
      if (await secrets.isLocked(collection)) {
        if (!interactive) return locked('the default collection is locked');
        await secrets.unlock([collection], prompt: true);
        if (await secrets.isLocked(collection)) return locked('the unlock was dismissed');
        // Unlocked now: v0.4.2's item may have been hidden while locked.
        (found, stillLocked) = await find();
        if (found != null) return found;
        if (stillLocked > 0) return locked('the item is locked');
      }
      // None yet: create one as Chromium would, so v0.4.2 can read 0.5's.
      final rnd = Random.secure();
      final password = Uint8List.fromList(utf8.encode(base64.encode([for (var i = 0; i < 16; i++) rnd.nextInt(256)])));
      final item = await secrets.create(collection,
          label: 'clippy Safe Storage',
          attributes: {'xdg:schema': _v2, 'application': 'clippy'},
          value: password,
          prompt: interactive);
      // Only a key that's really stored is used: one that isn't would lose
      // every code added with it at the next start.
      final stored = await secrets.secretOf(item);
      if (stored == null || !_same(stored, password)) throw StateError('the keyring didn\'t keep the item');
      logLine('[codes] created the keyring item');
      return SafeStorage._(_derive(password), 'gnome_libsecret');
    } on PromptNeeded {
      return locked('the keyring wants your OK');
    } catch (e) {
      logLine('[codes] no keyring: ${e.runtimeType}');
      return SafeStorage._(null, 'none');
    }
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Uint8List encrypt(String plain) {
    final key = _key;
    if (key == null) throw const SafeStorageError('No system keyring — codes can’t be stored');
    return Uint8List.fromList([...utf8.encode('v11'), ...aes128Cbc(key, _iv, Uint8List.fromList(utf8.encode(plain)), encrypt: true)]);
  }

  String decrypt(Uint8List blob) {
    if (blob.length < 3) throw const SafeStorageError('not a safeStorage blob');
    final prefix = String.fromCharCodes(blob.sublist(0, 3));
    final key = switch (prefix) {
      'v11' => _key,
      'v10' => _peanuts,
      _ => null,
    };
    if (key == null) throw SafeStorageError(prefix == 'v11' ? 'no keyring' : 'not a safeStorage blob');
    return utf8.decode(aes128Cbc(key, _iv, blob.sublist(3), encrypt: false));
  }
}
