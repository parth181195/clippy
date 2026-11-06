import 'dart:convert';
import 'dart:typed_data';

import 'package:clippy_desktop/codes/otp.dart';
import 'package:flutter_test/flutter_test.dart';

/// Ported from desktop/electron/totp/otp.test.ts (P09-13, P09-14).
void main() {
  Uint8List ascii(String s) => Uint8List.fromList(utf8.encode(s));

  test('hotp: RFC 4226 Appendix D', () {
    final secret = ascii('12345678901234567890');
    const expected = ['755224', '287082', '359152', '969429', '338314', '254676', '287922', '162583', '399871', '520489'];
    for (final (counter, code) in expected.indexed) {
      expect(hotp(secret, counter, digits: 6, algorithm: OtpAlgorithm.sha1), code);
    }
    expect(() => hotp(secret, 0, digits: 0, algorithm: OtpAlgorithm.sha1), throwsRangeError);
    expect(() => hotp(secret, 0, digits: 11, algorithm: OtpAlgorithm.sha1), throwsRangeError);
    expect(() => hotp(secret, -1, digits: 6, algorithm: OtpAlgorithm.sha1), throwsRangeError);
  });

  test('totp: RFC 6238 Appendix B, 8 digits, 30 s', () {
    final seeds = {
      OtpAlgorithm.sha1: ascii('12345678901234567890'),
      OtpAlgorithm.sha256: ascii('12345678901234567890123456789012'),
      OtpAlgorithm.sha512: ascii('1234567890123456789012345678901234567890123456789012345678901234'),
    };
    const rows = [
      (59, ['94287082', '46119246', '90693936']),
      (1111111109, ['07081804', '68084774', '25091201']),
      (1111111111, ['14050471', '67062674', '99943326']),
      (1234567890, ['89005924', '91819424', '93441116']),
      (2000000000, ['69279037', '90698825', '38618901']),
      (20000000000, ['65353130', '77737706', '47863826']),
    ];
    for (final (t, codes) in rows) {
      for (final (i, alg) in [OtpAlgorithm.sha1, OtpAlgorithm.sha256, OtpAlgorithm.sha512].indexed) {
        expect(totp(seeds[alg]!, t * 1000, digits: 8, period: 30, algorithm: alg), codes[i], reason: '$t $alg');
      }
    }
    final s = seeds[OtpAlgorithm.sha1]!;
    String at(int ms) => totp(s, ms, digits: 6, period: 30, algorithm: OtpAlgorithm.sha1);
    expect(at(30000), at(59999));
    expect(at(59999), isNot(at(60000)));
  });

  test('base32: lenient about case, spaces, hyphens and padding; strict otherwise', () {
    final hello = Uint8List.fromList([...utf8.encode('Hello!'), 0xde, 0xad, 0xbe, 0xef]);
    expect(base32Decode('JBSWY3DPEHPK3PXP'), hello);
    expect(base32Decode('jbsw y3dp-ehpk 3pxp'), hello);
    expect(utf8.decode(base32Decode('GEZDGNBV')), '12345');
    expect(utf8.decode(base32Decode('MZXW6===')), 'foo');
    expect(utf8.decode(base32Decode('mzxw6')), 'foo');
    for (final (plain, enc) in [('f', 'MY======'), ('fo', 'MZXQ===='), ('foo', 'MZXW6==='), ('foob', 'MZXW6YQ='),
      ('fooba', 'MZXW6YTB'), ('foobar', 'MZXW6YTBOI======')]) {
      expect(utf8.decode(base32Decode(enc)), plain);
    }
    for (final bad in ['', '   ', '====', 'ABC1', 'ABC8', 'AB!C', 'A', 'MZ=XW6']) {
      expect(() => base32Decode(bad), throwsFormatException, reason: bad);
      expect(isValidBase32(bad), false);
    }
    expect(isValidBase32('JBSWY3DPEHPK3PXP'), true);
  });

  test('steam: 5 characters of Steam\'s alphabet', () {
    const vectors = [
      ('JBSWY3DPEHPK3PXP', 0, 'VH8YJ'),
      ('JBSWY3DPEHPK3PXP', 1111111109, 'CWDGV'),
      ('JBSWY3DPEHPK3PXP', 1700000000, '2KM2P'),
      ('GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ', 59, 'PV9M4'),
      ('GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ', 2000000000, '9N776'),
    ];
    for (final (secret, t, code) in vectors) {
      expect(steamCode(base32Decode(secret), t * 1000), code);
    }
    final key = base32Decode('JBSWY3DPEHPK3PXP');
    for (var t = 0; t < 50; t++) {
      expect(steamCode(key, t * 30000), matches(RegExp(r'^[23456789BCDFGHJKMNPQRTVWXY]{5}$')));
    }
  });

  test('generate dispatches on kind; a bad secret throws', () {
    const secret = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';
    OtpParams p(OtpKind kind, {int digits = 6, int counter = 0}) =>
        OtpParams(kind: kind, secret: secret, algorithm: OtpAlgorithm.sha1, digits: digits, period: 30, counter: counter);
    expect(generate(p(OtpKind.hotp, counter: 9), 0), '520489');
    expect(generate(p(OtpKind.totp, digits: 8), 59000), '94287082');
    expect(generate(p(OtpKind.steam, digits: 5), 59000), 'PV9M4');
    expect(() => generate(OtpParams(kind: OtpKind.totp, secret: 'not base32!', algorithm: OtpAlgorithm.sha1, digits: 6,
        period: 30, counter: 0), 0), throwsFormatException);
  });

  test('secondsRemaining: 1..period, period at an exact boundary (Review Focus 5)', () {
    const cases = [(30, 0, 30), (30, 1, 30), (30, 999, 30), (30, 1000, 29), (30, 29000, 1), (30, 29999, 1),
      (30, 30000, 30), (30, 59500, 1), (60, 59000, 1), (60, 1234567890123, 30), (1, 12345, 1)];
    for (final (period, t, want) in cases) {
      expect(secondsRemaining(period, t), want, reason: '$period $t');
    }
  });
}
