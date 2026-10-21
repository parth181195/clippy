import { createHmac } from 'node:crypto';

export type OtpKind = 'totp' | 'hotp' | 'steam';
export type OtpAlgorithm = 'SHA1' | 'SHA256' | 'SHA512';

export interface OtpParams {
  kind: OtpKind;
  secret: string; // base32
  algorithm: OtpAlgorithm;
  digits: number;
  period: number;
  counter: number;
}

const BASE32_ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
const STEAM_ALPHABET = '23456789BCDFGHJKMNPQRTVWXY';
const HMAC_NAME: Record<OtpAlgorithm, string> = { SHA1: 'sha1', SHA256: 'sha256', SHA512: 'sha512' };

/**
 * RFC 4648 base32. Lenient about what people paste: case, spaces, hyphens
 * (secrets are often shown in groups) and trailing '=' padding are ignored.
 * Leftover bits that don't fill a byte are dropped, as other authenticators do.
 */
export function base32Decode(s: string): Buffer {
  const clean = s.replace(/[\s-]/g, '').replace(/=+$/, '').toUpperCase();
  if (!clean) throw new Error('Empty base32 string');
  const out: number[] = [];
  let bits = 0;
  let value = 0;
  for (const ch of clean) {
    const idx = BASE32_ALPHABET.indexOf(ch);
    if (idx < 0) throw new Error('Invalid base32 character');
    value = ((value << 5) | idx) & 0xffff;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      out.push((value >>> bits) & 0xff);
    }
  }
  if (out.length === 0) throw new Error('Base32 string too short');
  return Buffer.from(out);
}

export function isValidBase32(s: string): boolean {
  try {
    base32Decode(s);
    return true;
  } catch {
    return false;
  }
}

/** RFC 4226 §5.3 dynamic truncation → 31-bit integer. */
function truncatedHmac(secret: Buffer, counter: number, algorithm: OtpAlgorithm): number {
  if (!Number.isSafeInteger(counter) || counter < 0) throw new RangeError('Counter must be a non-negative integer');
  const msg = Buffer.alloc(8);
  msg.writeBigUInt64BE(BigInt(counter));
  const digest = createHmac(HMAC_NAME[algorithm], secret).update(msg).digest();
  const offset = digest[digest.length - 1] & 0x0f;
  return digest.readUInt32BE(offset) & 0x7fffffff;
}

function assertPositiveInt(n: number, what: string, max = Number.MAX_SAFE_INTEGER): void {
  if (!Number.isInteger(n) || n < 1 || n > max) throw new RangeError(`Invalid ${what}: ${n}`);
}

export function hotp(secret: Buffer, counter: number, opts: { digits: number; algorithm: OtpAlgorithm }): string {
  // A 31-bit value has at most 10 decimal digits; more would just be zero padding.
  assertPositiveInt(opts.digits, 'digits', 10);
  const n = truncatedHmac(secret, counter, opts.algorithm);
  return String(n % 10 ** opts.digits).padStart(opts.digits, '0');
}

function timeCounter(timeMs: number, period: number): number {
  assertPositiveInt(period, 'period');
  return Math.floor(timeMs / (period * 1000));
}

export function totp(
  secret: Buffer,
  timeMs: number,
  opts: { digits: number; period: number; algorithm: OtpAlgorithm },
): string {
  return hotp(secret, timeCounter(timeMs, opts.period), opts);
}

/** Steam Guard: the HOTP integer rendered as 5 characters of Steam's alphabet. */
export function steamCode(secret: Buffer, timeMs: number, period = 30): string {
  let n = truncatedHmac(secret, timeCounter(timeMs, period), 'SHA1');
  let code = '';
  for (let i = 0; i < 5; i++) {
    code += STEAM_ALPHABET[n % STEAM_ALPHABET.length];
    n = Math.floor(n / STEAM_ALPHABET.length);
  }
  return code;
}

export function generate(p: OtpParams, timeMs: number): string {
  const key = base32Decode(p.secret);
  switch (p.kind) {
    case 'hotp':
      return hotp(key, p.counter, p);
    case 'steam':
      return steamCode(key, timeMs, p.period || 30);
    case 'totp':
      return totp(key, timeMs, p);
    default:
      throw new Error(`Unsupported OTP kind: ${String((p as { kind: unknown }).kind)}`);
  }
}

/** Whole seconds until the current code rolls over, 1..period (period at an exact boundary). */
export function secondsRemaining(period: number, timeMs: number): number {
  assertPositiveInt(period, 'period');
  const windowMs = period * 1000;
  const elapsed = ((timeMs % windowMs) + windowMs) % windowMs;
  return Math.ceil((windowMs - elapsed) / 1000);
}
