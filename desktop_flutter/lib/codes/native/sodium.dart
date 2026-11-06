import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// The libsodium calls Ente's encrypted exports need (P09-29): Argon2id
/// (crypto_pwhash) and the XChaCha20-Poly1305 secretstream pull.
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
}
