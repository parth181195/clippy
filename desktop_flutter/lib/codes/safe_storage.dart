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
  SafeStorage._(this._key, this.backend);

  final Uint8List? _key;

  /// `gnome_libsecret`, as Electron reports it, or `none`.
  final String backend;

  bool get available => _key != null;

  /// A key from [password] directly (tests, and the import flow's checks).
  factory SafeStorage.withPassword(String password) => SafeStorage._(_derive(utf8.encode(password)), 'gnome_libsecret');

  /// No keyring.
  factory SafeStorage.none() => SafeStorage._(null, 'none');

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
  static Future<SafeStorage> open({DBusClient? bus, Duration timeout = const Duration(seconds: 5)}) async {
    final client = bus ?? DBusClient.session();
    final secrets = SecretServiceClient(client, timeout: timeout);
    try {
      var locked = 0;
      for (final (schema, app) in [(_v2, 'clippy'), (_v2, 'Clippy'), (_v1, 'clippy'), (_v1, 'Clippy')]) {
        final found = await secrets.search({'xdg:schema': schema, 'application': app});
        locked += found.stillLocked;
        for (final item in found.items) {
          final password = await secrets.secretOf(item);
          if (password != null && password.isNotEmpty) return SafeStorage._(_derive(password), 'gnome_libsecret');
        }
      }
      // v0.4.2's key exists but stays locked: a second key would split the
      // codes between them, so there's no keyring for now.
      if (locked > 0) {
        logLine('[codes] the keyring item is locked');
        return SafeStorage._(null, 'none');
      }
      // None yet: create one as Chromium would, so v0.4.2 can read 0.5's.
      final rnd = Random.secure();
      final password = utf8.encode(base64.encode([for (var i = 0; i < 16; i++) rnd.nextInt(256)]));
      await secrets.create(
          label: 'clippy Safe Storage',
          attributes: {'xdg:schema': _v2, 'application': 'clippy'},
          value: Uint8List.fromList(password));
      logLine('[codes] created the keyring item');
      return SafeStorage._(_derive(password), 'gnome_libsecret');
    } catch (e) {
      logLine('[codes] no keyring: ${e.runtimeType}');
      return SafeStorage._(null, 'none');
    }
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
