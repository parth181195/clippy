import { describe, expect, it } from 'vitest';
import { generate } from './otp';
import { OtpauthError, parseOtpauth } from './otpauth';

const SECRET = 'JBSWY3DPEHPK3PXP';

describe('parseOtpauth', () => {
  it('parses a GitHub-style URI', () => {
    const p = parseOtpauth(`otpauth://totp/GitHub:octocat?secret=${SECRET}&issuer=GitHub`);
    expect(p).toEqual({
      kind: 'totp', secret: SECRET, algorithm: 'SHA1', digits: 6, period: 30, counter: 0,
      issuer: 'GitHub', account: 'octocat', display: null,
    });
  });

  it('accepts a label-only URI with all parameters spelled out', () => {
    const p = parseOtpauth(`otpauth://totp/alice%40example.com?secret=${SECRET}&algorithm=SHA512&digits=8&period=60`);
    expect(p.issuer).toBe('');
    expect(p.account).toBe('alice@example.com');
    expect(p).toMatchObject({ algorithm: 'SHA512', digits: 8, period: 60 });
  });

  it('prefers the issuer param over the label prefix, and trims both', () => {
    const p = parseOtpauth(`otpauth://totp/Old%20Name:%20bob?secret=${SECRET}&issuer=%20New%20Name%20`);
    expect(p.issuer).toBe('New Name');
    expect(p.account).toBe('bob');
    expect(parseOtpauth(`otpauth://totp/%20Acme%20:bob?secret=${SECRET}`).issuer).toBe('Acme');
  });

  it('splits an encoded colon in the label', () => {
    const p = parseOtpauth(`otpauth://totp/Example%3Aalice%40google.com?secret=${SECRET}`);
    expect(p.issuer).toBe('Example');
    expect(p.account).toBe('alice@google.com');
  });

  it('copes with an unencoded label containing spaces, # and a stray %', () => {
    const p = parseOtpauth(`otpauth://totp/My Bank 100% Club:john doe#1234?secret=${SECRET}&issuer=My+Bank`);
    expect(p.issuer).toBe('My Bank');
    expect(p.account).toBe('john doe#1234');
    // Valid escapes next to a stray '%' are still decoded.
    expect(parseOtpauth(`otpauth://totp/50%%20off:a%40b?secret=${SECRET}`)).toMatchObject({ issuer: '50% off', account: 'a@b' });
    // '+' is literal in the label, a space only in query values.
    expect(parseOtpauth(`otpauth://totp/Google+:me?secret=${SECRET}`).issuer).toBe('Google+');
  });

  it("understands Ente's legacy algorithm=Algorithm.sha256 and any case", () => {
    expect(parseOtpauth(`otpauth://totp/x?secret=${SECRET}&algorithm=Algorithm.sha256`).algorithm).toBe('SHA256');
    expect(parseOtpauth(`otpauth://totp/x?secret=${SECRET}&algorithm=sha1`).algorithm).toBe('SHA1');
    expect(parseOtpauth(`otpauth://totp/x?secret=${SECRET}&algorithm=Sha512`).algorithm).toBe('SHA512');
    expect(() => parseOtpauth(`otpauth://totp/x?secret=${SECRET}&algorithm=MD5`)).toThrow(OtpauthError);
  });

  it('parses HOTP with a counter', () => {
    const p = parseOtpauth('otpauth://HOTP/Acme:dev?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&counter=9&issuer=Acme');
    expect(p).toMatchObject({ kind: 'hotp', counter: 9, issuer: 'Acme', account: 'dev' });
    expect(generate(p, 0)).toBe('520489'); // RFC 4226 counter 9
  });

  it('turns a TOTP issued by Steam into a Steam code', () => {
    const p = parseOtpauth(`otpauth://totp/Steam:gaben?secret=${SECRET}&issuer=steam`);
    expect(p).toMatchObject({ kind: 'steam', digits: 5, period: 30, issuer: 'steam' });
    expect(generate(p, 0)).toBe('VH8YJ');
    // The label prefix counts too, and so does the steam:// type.
    expect(parseOtpauth(`otpauth://totp/STEAM:gaben?secret=${SECRET}`).kind).toBe('steam');
    expect(parseOtpauth(`otpauth://steam/gaben?secret=${SECRET}`)).toMatchObject({ kind: 'steam', digits: 5 });
  });

  it('parses an Ente export line with codeDisplay', () => {
    const display = { pinned: true, trashed: false, tags: ['work'], note: '', position: 0, iconSrc: '', iconID: '' };
    // Ente's export writes the JSON URL-encoded, with ',' additionally as %2C.
    const cd = encodeURIComponent(JSON.stringify(display)).replace(/,/g, '%2C');
    const line = `otpauth://totp/Proton:me@proton.me?algorithm=SHA1&digits=6&issuer=Proton&period=30&secret=${SECRET}&codeDisplay=${cd}`;
    const p = parseOtpauth(line);
    expect(p.display).toEqual({ pinned: true, trashed: false, tags: ['work'], note: '', position: 0, iconSrc: '', iconID: '' });
    expect(p).toMatchObject({ issuer: 'Proton', account: 'me@proton.me', kind: 'totp' });
  });

  it('fills missing codeDisplay keys and ignores malformed JSON', () => {
    const partial = encodeURIComponent('{"trashed":true,"tags":["a",3]}');
    expect(parseOtpauth(`otpauth://totp/x?secret=${SECRET}&codeDisplay=${partial}`).display).toEqual({
      pinned: false, trashed: true, tags: ['a'], note: null, position: null, iconSrc: null, iconID: null,
    });
    expect(parseOtpauth(`otpauth://totp/x?secret=${SECRET}&codeDisplay=%7Bnope`).display).toBeNull();
    // Notes with spaces arrive as '+' (Dart's query encoding).
    const plus = parseOtpauth(`otpauth://totp/x?secret=${SECRET}&codeDisplay=%7B%22note%22%3A%22two+words%22%7D`);
    expect(plus.display?.note).toBe('two words');
  });

  it('normalises the secret', () => {
    expect(parseOtpauth('otpauth://totp/x?secret=jbsw%20y3dp+ehpk3pxp').secret).toBe(SECRET);
  });

  it('strips the legacy Ente period suffix from the issuer', () => {
    expect(parseOtpauth(`otpauth://totp/x?secret=${SECRET}&issuer=Example%26period%3D30`).issuer).toBe('Example');
  });

  it('ignores unknown params and falls back on junk numbers', () => {
    const p = parseOtpauth(`otpauth://totp/x?secret=${SECRET}&image=https%3A%2F%2Fx%2Fy.png&digits=abc&period=0&foo`);
    expect(p).toMatchObject({ digits: 6, period: 30 });
  });

  it('throws OtpauthError for bad input', () => {
    const bad = [
      `otpauth://totp/x?secret=NOT-BASE32!`,
      'otpauth://totp/x?secret=',
      'otpauth://totp/x?issuer=Acme',
      `otpauth://yotp/x?secret=${SECRET}`,
      `otpauth://totp/x?secret=${SECRET}&digits=12`,
      `https://example.com/?secret=${SECRET}`,
      'otpauth-migration://offline?data=abc',
      '',
    ];
    for (const uri of bad) expect(() => parseOtpauth(uri), uri).toThrow(OtpauthError);
  });

  it('never echoes the secret in error messages', () => {
    for (const [uri, secret] of [
      ['otpauth://totp/x?secret=SECRETVALUEXYZ&algorithm=bogus', 'SECRETVALUEXYZ'],
      ['otpauth://totp/x?secret=SECRET1VALUE', 'SECRET1VALUE'],
    ]) {
      const err = (() => {
        try {
          parseOtpauth(uri);
        } catch (e) {
          return e;
        }
        return null;
      })();
      expect(err).toBeInstanceOf(OtpauthError);
      expect((err as Error).message).not.toContain(secret);
    }
  });
});
