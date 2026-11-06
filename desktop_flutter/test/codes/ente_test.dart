import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/codes/ente.dart';
import 'package:clippy_desktop/codes/otp.dart';
import 'package:flutter_test/flutter_test.dart';

/// Ported from desktop/electron/totp/ente.test.ts; the encrypted fixture
/// was made by libsodium-wrappers-sumo (v0.4.2's library), password
/// "correct horse", opsLimit 2, memLimit 8 MiB.
void main() {
  final fixture = File('test/codes/fixtures/ente-encrypted.json').readAsStringSync();

  test('the four inputs are told apart; a share link is named (P09-28)', () {
    expect(detectEnteInput(fixture), EnteInput.encrypted);
    expect(detectEnteInput('otpauth://totp/a?secret=JBSWY3DPEHPK3PXP\notpauth://totp/b?secret=JBSWY3DPEHPK3PXP'),
        EnteInput.plain);
    expect(detectEnteInput('{"items":[{"rawData":"otpauth://totp/a?secret=JBSWY3DPEHPK3PXP"}]}'), EnteInput.plain);
    expect(detectEnteInput('Look: https://auth.ente.io/share?data=abc#key'), EnteInput.shareLink);
    expect(detectEnteInput('hello world'), EnteInput.unrecognised);
    expect(detectEnteInput(''), EnteInput.unrecognised);
    expect(detectEnteInput('{"x":1}'), EnteInput.unrecognised);
  });

  test("libsodium's encrypted export decrypts, keeping pins and tags; trash and junk are counted (P09-29–P09-31)",
      () async {
    final text = await decryptInIsolate(fixture, 'correct horse');
    final r = parseEntePlain(text);
    expect([for (final p in r.items) p.issuer], ['Proton', 'GitHub']);
    expect(r.items.first.display?.pinned, true);
    expect(r.items.first.display?.tags, ['work']);
    expect((r.trashed, r.invalid), (1, 1));
    expect(generate(r.items[1], 59000).length, 6);
  });

  test('a wrong password or tampered data says so', () async {
    await expectLater(decryptInIsolate(fixture, 'wrong'), throwsA(isA<WrongPasswordError>()));
    final v = jsonDecode(fixture) as Map<String, dynamic>;
    final ct = base64.decode(v['encryptedData'] as String);
    ct[ct.length - 1] ^= 1;
    final tampered = jsonEncode({...v, 'encryptedData': base64.encode(ct)});
    expect(() => decryptEnteExport(tampered, 'correct horse'), throwsA(isA<WrongPasswordError>()));
  });

  test('malformed or hostile files are refused before any work (Review Focus 1)', () {
    final v = jsonDecode(fixture) as Map<String, dynamic>;
    final kdf = v['kdfParams'] as Map<String, dynamic>;
    for (final (bad, why) in [
      ('not json', 'valid JSON'),
      (jsonEncode({...v, 'kdfParams': {...kdf, 'salt': 'AAAA'}}), 'salt'),
      (jsonEncode({...v, 'kdfParams': {...kdf, 'memLimit': 4 * 1024 * 1024 * 1024}}), 'settings'),
      (jsonEncode({...v, 'encryptionNonce': 'AAAA'}), 'header'),
      (jsonEncode({...v, 'encryptedData': 'AA'}), 'truncated'),
      (jsonEncode({...v, 'version': 2}), 'version'),
    ]) {
      expect(() => decryptEnteExport(bad, 'x'), throwsA(isA<EnteError>().having((e) => e.message, 'message', contains(why))),
          reason: why);
    }
  });

  test('cancel and the timeout give up on the isolate', () async {
    final cancel = Completer<void>();
    final f = decryptInIsolate(fixture, 'correct horse', cancel: cancel.future);
    cancel.complete();
    await expectLater(f, throwsA(isA<EnteError>().having((e) => e.message, 'm', 'Cancelled.')));
    await expectLater(decryptInIsolate(fixture, 'correct horse', timeout: Duration.zero),
        throwsA(isA<EnteError>().having((e) => e.message, 'm', 'Decryption took too long.')));
  });

  test("plain JSON prefers the item's display", () {
    final r = parseEntePlain(jsonEncode({
      'items': [
        {'rawData': 'otpauth://totp/a?secret=JBSWY3DPEHPK3PXP', 'display': {'trashed': true}},
        {'rawData': 'otpauth://totp/b?secret=JBSWY3DPEHPK3PXP', 'display': {'pinned': true}},
        'junk',
      ],
    }));
    expect((r.items.single.display?.pinned, r.trashed, r.invalid), (true, 1, 1));
  });
}
