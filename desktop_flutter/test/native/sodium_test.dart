import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/native/sodium.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final v = jsonDecode(File('test/sync/fixtures/vectors.json').readAsStringSync()) as Map<String, Object?>;
  Uint8List b(String k) => base64.decode(v[k] as String);
  final s = Sodium.instance;

  test("ed25519: Electron's signature verifies, a flipped bit doesn't; the seed gives the same key", () {
    final msg = utf8.encode(v['signed'] as String);
    expect(s.signVerifyDetached(b('signature'), msg, b('public_key')), true);
    final bad = Uint8List.fromList(b('signature'))..[10] ^= 1;
    expect(s.signVerifyDetached(bad, msg, b('public_key')), false);
    expect(s.signVerifyDetached(b('signature'), utf8.encode('${v['signed']}x'), b('public_key')), false);
    final kp = s.signKeypair(seed: b('seed'));
    expect(kp.publicKey, b('public_key'));
    expect(s.signDetached(msg, kp.secretKey), b('signature')); // ed25519 is deterministic
    expect(s.signVerifyDetached(Uint8List(3), msg, b('public_key')), false);
  });

  test('secretbox round-trips; a wrong key, nonce or byte fails; random bytes vary', () {
    final key = s.randomBytes(32), nonce = s.randomBytes(24);
    final box = s.secretboxEasy(utf8.encode('hi'), nonce, key);
    expect(box.length, 2 + 16);
    expect(s.secretboxOpenEasy(box, nonce, key), utf8.encode('hi'));
    expect(s.secretboxOpenEasy(box, nonce, s.randomBytes(32)), isNull);
    expect(s.secretboxOpenEasy(box, s.randomBytes(24), key), isNull);
    expect(s.secretboxOpenEasy(Uint8List.fromList(box)..[0] ^= 1, nonce, key), isNull);
    expect(s.secretboxOpenEasy(Uint8List(5), nonce, key), isNull);
    expect(s.secretboxOpenEasy(s.secretboxEasy(const [], nonce, key), nonce, key), isEmpty);
    expect(s.randomBytes(16), isNot(s.randomBytes(16)));
  });
}
