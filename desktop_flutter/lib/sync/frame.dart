import 'dart:convert';
import 'dart:typed_data';

import '../native/sodium.dart';

/// One WebSocket text frame (P11-07): standard padded base64 of
/// nonce (24 bytes) ‖ crypto_secretbox_easy(plaintext, nonce, psk), as
/// v0.4.2's encryptEnvelope. [nonce] is for tests; a fresh one otherwise.
String sealFrame(Uint8List psk, List<int> plaintext, {Uint8List? nonce}) {
  final s = Sodium.instance;
  final n = nonce ?? s.randomBytes(Sodium.secretboxNonceBytes);
  return base64.encode([...n, ...s.secretboxEasy(plaintext, n, psk)]);
}

/// The plaintext, or null: bad base64, under 24 bytes, or the wrong key.
Uint8List? openFrame(Uint8List psk, String frame) {
  final Uint8List bytes;
  try {
    bytes = base64.decode(frame.trim());
  } on FormatException {
    return null;
  }
  if (bytes.length < Sodium.secretboxNonceBytes || psk.length != Sodium.secretboxKeyBytes) return null;
  return Sodium.instance.secretboxOpenEasy(
      Uint8List.sublistView(bytes, Sodium.secretboxNonceBytes), Uint8List.sublistView(bytes, 0, Sodium.secretboxNonceBytes), psk);
}
