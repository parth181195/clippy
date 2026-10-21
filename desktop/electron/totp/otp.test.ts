import { describe, expect, it } from 'vitest';
import { base32Decode, generate, hotp, isValidBase32, secondsRemaining, steamCode, totp, type OtpAlgorithm } from './otp';

describe('hotp (RFC 4226 Appendix D)', () => {
  const secret = Buffer.from('12345678901234567890', 'ascii');
  const expected = ['755224', '287082', '359152', '969429', '338314', '254676', '287922', '162583', '399871', '520489'];
  it.each(expected.map((code, counter) => [counter, code] as const))('counter %i → %s', (counter, code) => {
    expect(hotp(secret, counter, { digits: 6, algorithm: 'SHA1' })).toBe(code);
  });

  it('rejects bad digits and counters', () => {
    expect(() => hotp(secret, 0, { digits: 0, algorithm: 'SHA1' })).toThrow(RangeError);
    expect(() => hotp(secret, 0, { digits: 11, algorithm: 'SHA1' })).toThrow(RangeError);
    expect(() => hotp(secret, -1, { digits: 6, algorithm: 'SHA1' })).toThrow(RangeError);
  });
});

describe('totp (RFC 6238 Appendix B, 8 digits, 30 s)', () => {
  const seeds: Record<OtpAlgorithm, Buffer> = {
    SHA1: Buffer.from('12345678901234567890', 'ascii'),
    SHA256: Buffer.from('12345678901234567890123456789012', 'ascii'),
    SHA512: Buffer.from('1234567890123456789012345678901234567890123456789012345678901234', 'ascii'),
  };
  const rows: [number, Record<OtpAlgorithm, string>][] = [
    [59, { SHA1: '94287082', SHA256: '46119246', SHA512: '90693936' }],
    [1111111109, { SHA1: '07081804', SHA256: '68084774', SHA512: '25091201' }],
    [1111111111, { SHA1: '14050471', SHA256: '67062674', SHA512: '99943326' }],
    [1234567890, { SHA1: '89005924', SHA256: '91819424', SHA512: '93441116' }],
    [2000000000, { SHA1: '69279037', SHA256: '90698825', SHA512: '38618901' }],
    [20000000000, { SHA1: '65353130', SHA256: '77737706', SHA512: '47863826' }],
  ];
  const cases = rows.flatMap(([t, codes]) =>
    (Object.keys(codes) as OtpAlgorithm[]).map((alg) => [t, alg, codes[alg]] as const),
  );
  it.each(cases)('T=%i %s → %s', (t, alg, code) => {
    expect(totp(seeds[alg], t * 1000, { digits: 8, period: 30, algorithm: alg })).toBe(code);
  });

  it('is stable within a window and changes across it', () => {
    const s = seeds.SHA1;
    const o = { digits: 6, period: 30, algorithm: 'SHA1' as const };
    expect(totp(s, 30_000, o)).toBe(totp(s, 59_999, o));
    expect(totp(s, 59_999, o)).not.toBe(totp(s, 60_000, o));
  });
});

describe('base32', () => {
  const hello = Buffer.concat([Buffer.from('Hello!'), Buffer.from([0xde, 0xad, 0xbe, 0xef])]);

  it('decodes a typical secret', () => {
    expect(base32Decode('JBSWY3DPEHPK3PXP').equals(hello)).toBe(true);
  });

  it('ignores case, spaces, hyphens and padding', () => {
    expect(base32Decode('jbsw y3dp-ehpk 3pxp').equals(hello)).toBe(true);
    expect(base32Decode('GEZDGNBV').toString()).toBe('12345');
    expect(base32Decode('MZXW6===').toString()).toBe('foo');
    expect(base32Decode('mzxw6').toString()).toBe('foo');
  });

  it('round-trips the RFC 4648 test vectors', () => {
    const vectors: [string, string][] = [
      ['f', 'MY======'], ['fo', 'MZXQ===='], ['foo', 'MZXW6==='],
      ['foob', 'MZXW6YQ='], ['fooba', 'MZXW6YTB'], ['foobar', 'MZXW6YTBOI======'],
    ];
    for (const [plain, enc] of vectors) expect(base32Decode(enc).toString()).toBe(plain);
  });

  it('rejects invalid input', () => {
    for (const bad of ['', '   ', '====', 'ABC1', 'ABC8', 'AB!C', 'A', 'MZ=XW6']) {
      expect(() => base32Decode(bad)).toThrow(Error);
      expect(isValidBase32(bad)).toBe(false);
    }
    expect(isValidBase32('JBSWY3DPEHPK3PXP')).toBe(true);
  });
});

describe('steamCode', () => {
  // Vectors from an independent Python 3 reference (hmac/hashlib/struct, not
  // kept in the repo): HMAC-SHA1 over the 8-byte big-endian floor(t/30),
  // RFC 4226 truncation to 31 bits, then 5× `alphabet[n % 26]; n //= 26`
  // with alphabet 23456789BCDFGHJKMNPQRTVWXY.
  const vectors: [string, number, string][] = [
    ['JBSWY3DPEHPK3PXP', 0, 'VH8YJ'],
    ['JBSWY3DPEHPK3PXP', 1111111109, 'CWDGV'],
    ['JBSWY3DPEHPK3PXP', 1700000000, '2KM2P'],
    ['GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ', 59, 'PV9M4'],
    ['GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ', 2000000000, '9N776'],
  ];
  it.each(vectors)('%s @ %i → %s', (secret, t, code) => {
    expect(steamCode(base32Decode(secret), t * 1000)).toBe(code);
  });

  it('uses only the Steam alphabet', () => {
    const key = base32Decode('JBSWY3DPEHPK3PXP');
    for (let t = 0; t < 50; t++) expect(steamCode(key, t * 30_000)).toMatch(/^[23456789BCDFGHJKMNPQRTVWXY]{5}$/);
  });
});

describe('generate', () => {
  const secret = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ'; // "12345678901234567890"
  const base = { secret, algorithm: 'SHA1' as const, digits: 6, period: 30, counter: 0 };

  it('dispatches on kind', () => {
    expect(generate({ ...base, kind: 'hotp', counter: 9 }, 0)).toBe('520489');
    expect(generate({ ...base, kind: 'totp', digits: 8 }, 59_000)).toBe('94287082');
    expect(generate({ ...base, kind: 'steam', digits: 5 }, 59_000)).toBe('PV9M4');
  });

  it('throws on an invalid secret', () => {
    expect(() => generate({ ...base, kind: 'totp', secret: 'not base32!' }, 0)).toThrow();
  });
});

describe('secondsRemaining', () => {
  it.each([
    [30, 0, 30],
    [30, 1, 30],
    [30, 999, 30],
    [30, 1000, 29],
    [30, 29_000, 1],
    [30, 29_999, 1],
    [30, 30_000, 30],
    [30, 59_500, 1],
    [60, 59_000, 1],
    [60, 1_234_567_890_123, 30],
    [1, 12_345, 1],
  ])('period %i at %i ms → %i', (period, t, expected) => {
    expect(secondsRemaining(period, t)).toBe(expected);
  });

  it('stays within 1..period', () => {
    for (let t = 0; t < 70_000; t += 250) {
      const r = secondsRemaining(30, t);
      expect(r).toBeGreaterThanOrEqual(1);
      expect(r).toBeLessThanOrEqual(30);
      expect(Number.isInteger(r)).toBe(true);
    }
  });

  it('rejects a non-positive period', () => {
    expect(() => secondsRemaining(0, 0)).toThrow(RangeError);
  });
});
