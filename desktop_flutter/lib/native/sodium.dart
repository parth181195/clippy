import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// libsodium over FFI, loaded on first use: Ente's encrypted exports
/// (Argon2id and the XChaCha20-Poly1305 secretstream pull, P09-29) and the
/// sync wire (secretbox frames, ed25519 HELLO signatures, random bytes).
/// Pure Dart, so tool/ scripts can use it too.
class Sodium {
  Sodium._(this._lib) {
    if (_init() < 0) throw StateError('libsodium failed to start');
  }

  static Sodium? _instance;
  static Sodium get instance => _instance ??= Sodium._(DynamicLibrary.open('libsodium.so.23'));

  final DynamicLibrary _lib;

  late final _init = _lib.lookupFunction<Int32 Function(), int Function()>('sodium_init');
  late final int saltBytes = _lib.lookupFunction<Size Function(), int Function()>('crypto_pwhash_saltbytes')();
  late final int memLimitMin = _lib.lookupFunction<Size Function(), int Function()>('crypto_pwhash_memlimit_min')();
  late final int opsLimitMin = _lib.lookupFunction<Uint64 Function(), int Function()>('crypto_pwhash_opslimit_min')();
  late final int argon2id13 = _lib.lookupFunction<Int32 Function(), int Function()>('crypto_pwhash_alg_argon2id13')();
  late final int headerBytes =
      _lib.lookupFunction<Size Function(), int Function()>('crypto_secretstream_xchacha20poly1305_headerbytes')();
  late final int aBytes = _lib.lookupFunction<Size Function(), int Function()>('crypto_secretstream_xchacha20poly1305_abytes')();
  late final int _stateBytes =
      _lib.lookupFunction<Size Function(), int Function()>('crypto_secretstream_xchacha20poly1305_statebytes')();
  late final int tagMessage =
      _lib.lookupFunction<Uint8 Function(), int Function()>('crypto_secretstream_xchacha20poly1305_tag_message')();
  late final int tagFinal =
      _lib.lookupFunction<Uint8 Function(), int Function()>('crypto_secretstream_xchacha20poly1305_tag_final')();

  late final _pwhash = _lib.lookupFunction<
      Int32 Function(Pointer<Uint8>, Uint64, Pointer<Uint8>, Uint64, Pointer<Uint8>, Uint64, Size, Int32),
      int Function(Pointer<Uint8>, int, Pointer<Uint8>, int, Pointer<Uint8>, int, int, int)>('crypto_pwhash');
  late final _initPull = _lib.lookupFunction<Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>),
      int Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>)>('crypto_secretstream_xchacha20poly1305_init_pull');
  late final _pull = _lib.lookupFunction<
      Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint64>, Pointer<Uint8>, Pointer<Uint8>, Uint64, Pointer<Uint8>,
          Uint64),
      int Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint64>, Pointer<Uint8>, Pointer<Uint8>, int, Pointer<Uint8>,
          int)>('crypto_secretstream_xchacha20poly1305_pull');
  late final _randombytes =
      _lib.lookupFunction<Void Function(Pointer<Uint8>, Size), void Function(Pointer<Uint8>, int)>('randombytes_buf');
  late final _secretboxEasy = _lib.lookupFunction<
      Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Uint64, Pointer<Uint8>, Pointer<Uint8>),
      int Function(Pointer<Uint8>, Pointer<Uint8>, int, Pointer<Uint8>, Pointer<Uint8>)>('crypto_secretbox_easy');
  late final _secretboxOpenEasy = _lib.lookupFunction<
      Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Uint64, Pointer<Uint8>, Pointer<Uint8>),
      int Function(Pointer<Uint8>, Pointer<Uint8>, int, Pointer<Uint8>, Pointer<Uint8>)>('crypto_secretbox_open_easy');
  late final _signKeypair = _lib.lookupFunction<Int32 Function(Pointer<Uint8>, Pointer<Uint8>),
      int Function(Pointer<Uint8>, Pointer<Uint8>)>('crypto_sign_keypair');
  late final _signSeedKeypair = _lib.lookupFunction<Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>),
      int Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>)>('crypto_sign_seed_keypair');
  late final _signDetached = _lib.lookupFunction<
      Int32 Function(Pointer<Uint8>, Pointer<Uint64>, Pointer<Uint8>, Uint64, Pointer<Uint8>),
      int Function(Pointer<Uint8>, Pointer<Uint64>, Pointer<Uint8>, int, Pointer<Uint8>)>('crypto_sign_detached');
  late final _signVerifyDetached = _lib.lookupFunction<
      Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Uint64, Pointer<Uint8>),
      int Function(Pointer<Uint8>, Pointer<Uint8>, int, Pointer<Uint8>)>('crypto_sign_verify_detached');

  static const secretboxKeyBytes = 32, secretboxNonceBytes = 24, secretboxMacBytes = 16;
  static const signPublicKeyBytes = 32, signSecretKeyBytes = 64, signSeedBytes = 32, signBytes = 64;

  late final _memzero =
      _lib.lookupFunction<Void Function(Pointer<Void>, Size), void Function(Pointer<Void>, int)>('sodium_memzero');

  Pointer<Uint8> _copy(List<int> bytes) {
    final p = calloc<Uint8>(bytes.isEmpty ? 1 : bytes.length);
    p.asTypedList(bytes.length).setAll(0, bytes);
    return p;
  }

  /// Argon2id 1.3, 32 bytes.
  Uint8List pwhash(List<int> password, List<int> salt, {required int opsLimit, required int memLimit}) {
    final out = calloc<Uint8>(32), pw = _copy(password), s = _copy(salt);
    try {
      final r = _pwhash(out, 32, pw, password.length, s, opsLimit, memLimit, argon2id13);
      if (r != 0) throw StateError('Argon2id failed (out of memory?)');
      return Uint8List.fromList(out.asTypedList(32));
    } finally {
      _memzero(out.cast(), 32);
      _memzero(pw.cast(), password.isEmpty ? 1 : password.length);
      calloc.free(out);
      calloc.free(pw);
      calloc.free(s);
    }
  }

  /// One secretstream message: null when the key or the data is wrong.
  ({Uint8List message, int tag})? pull(Uint8List key, Uint8List header, Uint8List cipher) {
    final state = calloc<Uint8>(_stateBytes), k = _copy(key), h = _copy(header), c = _copy(cipher);
    final m = calloc<Uint8>(cipher.length), len = calloc<Uint64>(), tag = calloc<Uint8>();
    try {
      if (_initPull(state, h, k) != 0) return null;
      if (_pull(state, m, len, tag, c, cipher.length, nullptr, 0) != 0) return null;
      return (message: Uint8List.fromList(m.asTypedList(len.value)), tag: tag.value);
    } finally {
      _memzero(k.cast(), key.length);
      _memzero(m.cast(), cipher.length);
      for (final p in [state, k, h, c, m, tag]) {
        calloc.free(p);
      }
      calloc.free(len);
    }
  }

  Uint8List _take(Pointer<Uint8> p, int n) => Uint8List.fromList(p.asTypedList(n));

  Uint8List randomBytes(int n) {
    final p = calloc<Uint8>(n == 0 ? 1 : n);
    try {
      _randombytes(p, n);
      return _take(p, n);
    } finally {
      calloc.free(p);
    }
  }

  /// MAC ‖ ciphertext, as crypto_secretbox_easy: nonce 24 bytes, key 32.
  Uint8List secretboxEasy(List<int> message, Uint8List nonce, Uint8List key) {
    _expect(nonce, secretboxNonceBytes, 'nonce');
    _expect(key, secretboxKeyBytes, 'key');
    final out = calloc<Uint8>(message.length + secretboxMacBytes), m = _copy(message), n = _copy(nonce), k = _copy(key);
    try {
      if (_secretboxEasy(out, m, message.length, n, k) != 0) throw StateError('secretbox failed');
      return _take(out, message.length + secretboxMacBytes);
    } finally {
      _memzero(k.cast(), key.length);
      _memzero(m.cast(), message.isEmpty ? 1 : message.length);
      for (final p in [out, m, n, k]) {
        calloc.free(p);
      }
    }
  }

  /// The message, or null when the key, nonce or data is wrong.
  Uint8List? secretboxOpenEasy(Uint8List cipher, Uint8List nonce, Uint8List key) {
    if (cipher.length < secretboxMacBytes || nonce.length != secretboxNonceBytes || key.length != secretboxKeyBytes) {
      return null;
    }
    final n = cipher.length - secretboxMacBytes;
    final out = calloc<Uint8>(n == 0 ? 1 : n), c = _copy(cipher), nn = _copy(nonce), k = _copy(key);
    try {
      if (_secretboxOpenEasy(out, c, cipher.length, nn, k) != 0) return null;
      return _take(out, n);
    } finally {
      _memzero(k.cast(), key.length);
      _memzero(out.cast(), n == 0 ? 1 : n);
      for (final p in [out, c, nn, k]) {
        calloc.free(p);
      }
    }
  }

  /// An ed25519 key pair: public 32 bytes, secret 64; from [seed] when given.
  ({Uint8List publicKey, Uint8List secretKey}) signKeypair({Uint8List? seed}) {
    if (seed != null) _expect(seed, signSeedBytes, 'seed');
    final pk = calloc<Uint8>(signPublicKeyBytes), sk = calloc<Uint8>(signSecretKeyBytes);
    final sd = seed == null ? null : _copy(seed);
    try {
      final r = sd == null ? _signKeypair(pk, sk) : _signSeedKeypair(pk, sk, sd);
      if (r != 0) throw StateError('ed25519 key pair failed');
      return (publicKey: _take(pk, signPublicKeyBytes), secretKey: _take(sk, signSecretKeyBytes));
    } finally {
      _memzero(sk.cast(), signSecretKeyBytes);
      if (sd != null) {
        _memzero(sd.cast(), signSeedBytes);
        calloc.free(sd);
      }
      calloc.free(pk);
      calloc.free(sk);
    }
  }

  Uint8List signDetached(List<int> message, Uint8List secretKey) {
    _expect(secretKey, signSecretKeyBytes, 'secret key');
    final sig = calloc<Uint8>(signBytes), m = _copy(message), sk = _copy(secretKey);
    try {
      if (_signDetached(sig, nullptr, m, message.length, sk) != 0) throw StateError('ed25519 sign failed');
      return _take(sig, signBytes);
    } finally {
      _memzero(sk.cast(), signSecretKeyBytes);
      for (final p in [sig, m, sk]) {
        calloc.free(p);
      }
    }
  }

  /// False for a wrong signature, message or key, and for bad lengths.
  bool signVerifyDetached(Uint8List signature, List<int> message, Uint8List publicKey) {
    if (signature.length != signBytes || publicKey.length != signPublicKeyBytes) return false;
    final sig = _copy(signature), m = _copy(message), pk = _copy(publicKey);
    try {
      return _signVerifyDetached(sig, m, message.length, pk) == 0;
    } finally {
      for (final p in [sig, m, pk]) {
        calloc.free(p);
      }
    }
  }

  static void _expect(List<int> b, int n, String what) {
    if (b.length != n) throw ArgumentError('$what must be $n bytes, not ${b.length}');
  }
}
