import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Thrown when a secret can't be stored or read (no keyring, a bad blob).
class SafeStorageError implements Exception {
  const SafeStorageError(this.message);
  final String message;
  @override
  String toString() => 'SafeStorageError: $message';
}

typedef _Ctx = Pointer<Void>;

final DynamicLibrary _crypto = DynamicLibrary.open('libcrypto.so.3');
final _new = _crypto.lookupFunction<_Ctx Function(), _Ctx Function()>('EVP_CIPHER_CTX_new');
final _free = _crypto.lookupFunction<Void Function(_Ctx), void Function(_Ctx)>('EVP_CIPHER_CTX_free');
final _aes128cbc = _crypto.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>('EVP_aes_128_cbc');

typedef _InitC = Int32 Function(_Ctx, Pointer<Void>, Pointer<Void>, Pointer<Uint8>, Pointer<Uint8>);
typedef _InitD = int Function(_Ctx, Pointer<Void>, Pointer<Void>, Pointer<Uint8>, Pointer<Uint8>);
typedef _UpdateC = Int32 Function(_Ctx, Pointer<Uint8>, Pointer<Int32>, Pointer<Uint8>, Int32);
typedef _UpdateD = int Function(_Ctx, Pointer<Uint8>, Pointer<Int32>, Pointer<Uint8>, int);
typedef _FinalC = Int32 Function(_Ctx, Pointer<Uint8>, Pointer<Int32>);
typedef _FinalD = int Function(_Ctx, Pointer<Uint8>, Pointer<Int32>);

final _encInit = _crypto.lookupFunction<_InitC, _InitD>('EVP_EncryptInit_ex');
final _encUpdate = _crypto.lookupFunction<_UpdateC, _UpdateD>('EVP_EncryptUpdate');
final _encFinal = _crypto.lookupFunction<_FinalC, _FinalD>('EVP_EncryptFinal_ex');
final _decInit = _crypto.lookupFunction<_InitC, _InitD>('EVP_DecryptInit_ex');
final _decUpdate = _crypto.lookupFunction<_UpdateC, _UpdateD>('EVP_DecryptUpdate');
final _decFinal = _crypto.lookupFunction<_FinalC, _FinalD>('EVP_DecryptFinal_ex');

/// AES-128-CBC with PKCS#7 padding through OpenSSL's libcrypto, as
/// Chromium's os_crypt uses it.
Uint8List aes128Cbc(Uint8List key, Uint8List iv, Uint8List data, {required bool encrypt}) {
  if (key.length != 16 || iv.length != 16) throw const SafeStorageError('bad key or IV');
  final ctx = _new();
  final k = calloc<Uint8>(16), v = calloc<Uint8>(16);
  final input = calloc<Uint8>(data.isEmpty ? 1 : data.length);
  final output = calloc<Uint8>(data.length + 32);
  final len = calloc<Int32>(), tail = calloc<Int32>();
  try {
    k.asTypedList(16).setAll(0, key);
    v.asTypedList(16).setAll(0, iv);
    input.asTypedList(data.length).setAll(0, data);
    final ok = encrypt
        ? _encInit(ctx, _aes128cbc(), nullptr, k, v) == 1 &&
            _encUpdate(ctx, output, len, input, data.length) == 1 &&
            _encFinal(ctx, output + len.value, tail) == 1
        : _decInit(ctx, _aes128cbc(), nullptr, k, v) == 1 &&
            _decUpdate(ctx, output, len, input, data.length) == 1 &&
            _decFinal(ctx, output + len.value, tail) == 1;
    if (!ok) throw const SafeStorageError('decryption failed');
    return Uint8List.fromList(output.asTypedList(len.value + tail.value));
  } finally {
    _free(ctx);
    k.asTypedList(16).fillRange(0, 16, 0);
    for (final p in [k, v, input, output]) {
      calloc.free(p);
    }
    calloc.free(len);
    calloc.free(tail);
  }
}
