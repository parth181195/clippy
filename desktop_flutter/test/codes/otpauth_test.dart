import 'dart:convert';

import 'package:clippy_desktop/codes/otp.dart';
import 'package:clippy_desktop/codes/otpauth.dart';
import 'package:flutter_test/flutter_test.dart';

/// Ported from desktop/electron/totp/otpauth.test.ts (P09-20).
const secret = 'JBSWY3DPEHPK3PXP';

void main() {
  test('a GitHub-style link', () {
    final p = parseOtpauth('otpauth://totp/GitHub:octocat?secret=$secret&issuer=GitHub');
    expect([p.kind, p.secret, p.algorithm, p.digits, p.period, p.counter, p.issuer, p.account, p.display],
        [OtpKind.totp, secret, OtpAlgorithm.sha1, 6, 30, 0, 'GitHub', 'octocat', null]);
  });

  test('a label-only link with every parameter', () {
    final p = parseOtpauth('otpauth://totp/alice%40example.com?secret=$secret&algorithm=SHA512&digits=8&period=60');
    expect([p.issuer, p.account, p.algorithm, p.digits, p.period], ['', 'alice@example.com', OtpAlgorithm.sha512, 8, 60]);
  });

  test('the issuer parameter beats the label prefix; both trimmed', () {
    final p = parseOtpauth('otpauth://totp/Old%20Name:%20bob?secret=$secret&issuer=%20New%20Name%20');
    expect([p.issuer, p.account], ['New Name', 'bob']);
    expect(parseOtpauth('otpauth://totp/%20Acme%20:bob?secret=$secret').issuer, 'Acme');
  });

  test('an encoded colon splits the label', () {
    final p = parseOtpauth('otpauth://totp/Example%3Aalice%40google.com?secret=$secret');
    expect([p.issuer, p.account], ['Example', 'alice@google.com']);
  });

  test('raw spaces, # and a stray % in the label', () {
    final p = parseOtpauth('otpauth://totp/My Bank 100% Club:john doe#1234?secret=$secret&issuer=My+Bank');
    expect([p.issuer, p.account], ['My Bank', 'john doe#1234']);
    final q = parseOtpauth('otpauth://totp/50%%20off:a%40b?secret=$secret');
    expect([q.issuer, q.account], ['50% off', 'a@b']);
    expect(parseOtpauth('otpauth://totp/Google+:me?secret=$secret').issuer, 'Google+');
  });

  test("Ente's legacy Algorithm.sha256, any case; MD5 refused", () {
    expect(parseOtpauth('otpauth://totp/x?secret=$secret&algorithm=Algorithm.sha256').algorithm, OtpAlgorithm.sha256);
    expect(parseOtpauth('otpauth://totp/x?secret=$secret&algorithm=sha1').algorithm, OtpAlgorithm.sha1);
    expect(parseOtpauth('otpauth://totp/x?secret=$secret&algorithm=Sha512').algorithm, OtpAlgorithm.sha512);
    expect(() => parseOtpauth('otpauth://totp/x?secret=$secret&algorithm=MD5'), throwsA(isA<OtpauthError>()));
  });

  test('HOTP with a counter', () {
    final p = parseOtpauth('otpauth://HOTP/Acme:dev?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&counter=9&issuer=Acme');
    expect([p.kind, p.counter, p.issuer, p.account], [OtpKind.hotp, 9, 'Acme', 'dev']);
    expect(generate(p, 0), '520489');
  });

  test('a TOTP issued by Steam is a Steam code', () {
    final p = parseOtpauth('otpauth://totp/Steam:gaben?secret=$secret&issuer=steam');
    expect([p.kind, p.digits, p.period, p.issuer], [OtpKind.steam, 5, 30, 'steam']);
    expect(generate(p, 0), 'VH8YJ');
    expect(parseOtpauth('otpauth://totp/STEAM:gaben?secret=$secret').kind, OtpKind.steam);
    final s = parseOtpauth('otpauth://steam/gaben?secret=$secret');
    expect([s.kind, s.digits], [OtpKind.steam, 5]);
  });

  test('an Ente export line with codeDisplay', () {
    final display = {'pinned': true, 'trashed': false, 'tags': ['work'], 'note': '', 'position': 0, 'iconSrc': '', 'iconID': ''};
    final cd = Uri.encodeComponent(jsonEncode(display)).replaceAll(',', '%2C');
    final p = parseOtpauth(
        'otpauth://totp/Proton:me@proton.me?algorithm=SHA1&digits=6&issuer=Proton&period=30&secret=$secret&codeDisplay=$cd');
    expect(p.display, const EnteDisplay(pinned: true, tags: ['work'], note: '', position: 0, iconSrc: '', iconId: ''));
    expect([p.issuer, p.account, p.kind], ['Proton', 'me@proton.me', OtpKind.totp]);
  });

  test('missing codeDisplay keys are filled; malformed JSON is ignored', () {
    final partial = Uri.encodeComponent('{"trashed":true,"tags":["a",3]}');
    expect(parseOtpauth('otpauth://totp/x?secret=$secret&codeDisplay=$partial').display,
        const EnteDisplay(trashed: true, tags: ['a']));
    expect(parseOtpauth('otpauth://totp/x?secret=$secret&codeDisplay=%7Bnope').display, isNull);
    final plus = parseOtpauth('otpauth://totp/x?secret=$secret&codeDisplay=%7B%22note%22%3A%22two+words%22%7D');
    expect(plus.display?.note, 'two words');
  });

  test('the secret is normalised', () {
    expect(parseOtpauth('otpauth://totp/x?secret=jbsw%20y3dp+ehpk3pxp').secret, secret);
  });

  test("Ente's legacy period suffix leaves the issuer", () {
    expect(parseOtpauth('otpauth://totp/x?secret=$secret&issuer=Example%26period%3D30').issuer, 'Example');
  });

  test('unknown parameters are ignored; junk numbers fall back', () {
    final p = parseOtpauth('otpauth://totp/x?secret=$secret&image=https%3A%2F%2Fx%2Fy.png&digits=abc&period=0&foo');
    expect([p.digits, p.period], [6, 30]);
  });

  test('bad input throws OtpauthError, never with the secret in it', () {
    for (final uri in [
      'otpauth://totp/x?secret=NOT-BASE32!',
      'otpauth://totp/x?secret=',
      'otpauth://totp/x?issuer=Acme',
      'otpauth://yotp/x?secret=$secret',
      'otpauth://totp/x?secret=$secret&digits=12',
      'https://example.com/?secret=$secret',
      'otpauth-migration://offline?data=abc',
      '',
    ]) {
      expect(() => parseOtpauth(uri), throwsA(isA<OtpauthError>()), reason: uri);
    }
    for (final (uri, s) in [
      ('otpauth://totp/x?secret=SECRETVALUEXYZ&algorithm=bogus', 'SECRETVALUEXYZ'),
      ('otpauth://totp/x?secret=SECRET1VALUE', 'SECRET1VALUE'),
      // A pasted export in a one-line field: the next secret in a parameter
      // (final review, M4, I2).
      ('otpauth://totp/A:alice?secret=JBSWY3DPEHPK3PXP&algorithm=SHA1otpauth://totp/B:bob?secret=GEZDGNBVGY3TQOJQ',
          'GEZDGNBVGY3TQOJQ'),
      ('otpauth://totp/A:alice?secret=JBSWY3DPEHPK3PXP&issuer=Aotpauth://totp/B:bob?secret=GEZDGNBVGY3TQOJQ',
          'GEZDGNBVGY3TQOJQ'),
    ]) {
      try {
        parseOtpauth(uri);
        fail('no error for $uri');
      } on OtpauthError catch (e) {
        expect(e.message, isNot(contains(s)));
      }
    }
  });
}
