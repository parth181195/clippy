import { isValidBase32, type OtpAlgorithm, type OtpKind, type OtpParams } from './otp';

/** Ente Auth's per-code metadata, carried in the `codeDisplay` query param. */
export interface EnteDisplay {
  pinned: boolean;
  trashed: boolean;
  tags: string[];
  note: string | null;
  position: number | null;
  iconSrc: string | null;
  iconID: string | null;
}

export interface ParsedOtp extends OtpParams {
  issuer: string;
  account: string;
  display: EnteDisplay | null;
}

/** Messages are user-facing and never include the secret. */
export class OtpauthError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'OtpauthError';
  }
}

const KINDS: readonly OtpKind[] = ['totp', 'hotp', 'steam'];

/**
 * Percent-decode without throwing. Ente sometimes writes raw labels, so a
 * stray '%' (e.g. "100% Corp") must not lose the valid escapes around it.
 */
function safeDecode(s: string): string {
  try {
    return decodeURIComponent(s);
  } catch {
    return s.replace(/(?:%[0-9a-f]{2})+/gi, (run) => {
      try {
        return decodeURIComponent(run);
      } catch {
        return run;
      }
    });
  }
}

/**
 * Hand-rolled instead of `new URL`: raw '#', spaces and '%' in labels (all seen
 * in Ente exports) would otherwise become fragments or parse errors. First
 * occurrence of a key wins, keys are case-insensitive, '+' means space.
 */
function parseQuery(q: string): Map<string, string> {
  const params = new Map<string, string>();
  for (const part of q.split('&')) {
    if (!part) continue;
    const eq = part.indexOf('=');
    const rawKey = eq < 0 ? part : part.slice(0, eq);
    const rawVal = eq < 0 ? '' : part.slice(eq + 1);
    const key = safeDecode(rawKey.replace(/\+/g, ' ')).trim().toLowerCase();
    if (key && !params.has(key)) params.set(key, safeDecode(rawVal.replace(/\+/g, ' ')));
  }
  return params;
}

function parseAlgorithm(v: string | undefined): OtpAlgorithm {
  // Ente's legacy exports write the Dart enum name, e.g. "Algorithm.sha256".
  const a = (v ?? '').trim().toLowerCase().replace(/^algorithm\./, '').replace(/[^a-z0-9]/g, '');
  if (a === '' || a === 'sha1') return 'SHA1';
  if (a === 'sha256') return 'SHA256';
  if (a === 'sha512') return 'SHA512';
  // Falling back to SHA1 here (as Ente does) would show plausible but wrong codes.
  throw new OtpauthError(`Unsupported algorithm “${v}”.`);
}

function parseUint(v: string | undefined): number | null {
  const s = (v ?? '').trim();
  if (!/^\d+$/.test(s)) return null;
  const n = Number(s);
  return Number.isSafeInteger(n) ? n : null;
}

/**
 * Old Ente builds could glue the period param onto the issuer
 * ("Example&period=30"); strip that the way Ente's own web client does.
 */
function cleanIssuer(issuer: string): string {
  const i = issuer.search(/&?period=\d+$/);
  if (i > 0 && !/\s/.test(issuer.charAt(i - 1))) return issuer.slice(0, i);
  return issuer;
}

function str(v: unknown): string | null {
  return typeof v === 'string' ? v : null;
}

/** Normalise an Ente `codeDisplay` object (from JSON); null if it isn't one. */
export function parseEnteDisplay(v: unknown): EnteDisplay | null {
  if (!v || typeof v !== 'object' || Array.isArray(v)) return null;
  const o = v as Record<string, unknown>;
  return {
    pinned: o.pinned === true,
    trashed: o.trashed === true,
    tags: Array.isArray(o.tags) ? o.tags.filter((t): t is string => typeof t === 'string') : [],
    note: str(o.note),
    position: typeof o.position === 'number' && Number.isFinite(o.position) ? o.position : null,
    iconSrc: str(o.iconSrc),
    iconID: str(o.iconID),
  };
}

function parseCodeDisplay(raw: string): EnteDisplay | null {
  const attempts = [raw];
  // Double-encoded values decode to "%7B…" after one pass.
  if (/^%7b/i.test(raw)) attempts.push(safeDecode(raw));
  // Legacy Ente data can have an unescaped '#…' fragment after the JSON.
  const m = /^(\{.*\})#/s.exec(raw);
  if (m) attempts.push(m[1]);
  for (const a of attempts) {
    try {
      const d = parseEnteDisplay(JSON.parse(a));
      if (d) return d;
    } catch {
      // try the next form
    }
  }
  return null;
}

export function parseOtpauth(uri: string): ParsedOtp {
  const s = uri.trim();
  if (!/^otpauth:\/\//i.test(s)) throw new OtpauthError('Not an otpauth:// link.');
  const rest = s.slice('otpauth://'.length);

  const typeEnd = rest.search(/[/?]/);
  const typeRaw = typeEnd < 0 ? rest : rest.slice(0, typeEnd);
  const afterType = typeEnd < 0 ? '' : rest.slice(typeEnd);
  const q = afterType.indexOf('?');
  const labelRaw = (q < 0 ? afterType : afterType.slice(0, q)).replace(/^\/+/, '');
  const params = parseQuery(q < 0 ? '' : afterType.slice(q + 1));

  const type = safeDecode(typeRaw).trim().toLowerCase();
  if (!(KINDS as readonly string[]).includes(type)) {
    throw new OtpauthError(type ? `Unsupported code type “${type}”.` : 'The link is missing its code type.');
  }

  // Decode first so "Issuer%3Aaccount" splits too; '+' is literal in a path.
  const label = safeDecode(labelRaw);
  const colon = label.indexOf(':');
  const labelIssuer = colon < 0 ? '' : label.slice(0, colon).trim();
  const account = (colon < 0 ? label : label.slice(colon + 1)).trim();
  const issuer = cleanIssuer((params.get('issuer') ?? '').trim()) || labelIssuer;

  const secretRaw = params.get('secret');
  if (!secretRaw || !secretRaw.trim()) throw new OtpauthError('The link has no secret.');
  const secret = secretRaw.replace(/[\s-]/g, '').replace(/=+$/, '').toUpperCase();
  if (!isValidBase32(secret)) throw new OtpauthError('The secret isn’t valid base32.');

  // Ente generates Steam codes for any TOTP entry issued by "Steam".
  const kind: OtpKind = type === 'totp' && issuer.toLowerCase() === 'steam' ? 'steam' : (type as OtpKind);
  const algorithm = parseAlgorithm(params.get('algorithm'));

  let digits = parseUint(params.get('digits')) ?? 6;
  let period = parseUint(params.get('period')) || 30;
  if (kind === 'steam') {
    // Steam codes are always 5 characters on a 30 s step, whatever the link says.
    digits = 5;
    period = 30;
  } else if (digits < 1 || digits > 10) {
    throw new OtpauthError(`Unsupported number of digits (${digits}).`);
  }
  const counter = parseUint(params.get('counter')) ?? 0;

  const cd = params.get('codedisplay');
  const display = cd ? parseCodeDisplay(cd) : null;

  return { kind, secret, algorithm, digits, period, counter, issuer, account, display };
}
