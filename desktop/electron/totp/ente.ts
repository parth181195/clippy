import { parseEnteDisplay, parseOtpauth, type ParsedOtp } from './otpauth';

export type EnteInputKind = 'share-link' | 'encrypted' | 'plain' | 'unrecognised';

export class WrongPasswordError extends Error {
  constructor(message = 'Wrong password.') {
    super(message);
    this.name = 'WrongPasswordError';
  }
}

export interface EnteEncryptedExport {
  version: number;
  kdfParams: { memLimit: number; opsLimit: number; salt: string };
  encryptedData: string;
  encryptionNonce: string;
}

export interface EnteParseResult {
  items: ParsedOtp[];
  trashed: number;
  invalid: number;
}

// Ente's "sensitive" Argon2id limit. Real exports never exceed it (low-spec
// devices trade memory for ops instead), and the worker shares this process's
// address space, so a hostile file must not be able to ask for more.
const MAX_MEMLIMIT = 1024 * 1024 * 1024;

const SHARE_LINK = /\bhttps?:\/\/(?:[a-z0-9-]+\.)*ente\.(?:io|com)\/share(?:[/?#]|\s|$)/i;
const OTPAUTH_LINE = /^otpauth:\/\//i;
// Ente's own plain-text importer also accepts comma-separated URIs.
const ENTRY_SPLIT = /\r\n?|\n|,(?=\s*otpauth:\/\/)/i;

function stripBom(s: string): string {
  return s.charCodeAt(0) === 0xfeff ? s.slice(1) : s;
}

function tryJson(s: string): unknown {
  if (!s.startsWith('{')) return undefined;
  try {
    return JSON.parse(s);
  } catch {
    return undefined;
  }
}

function isObject(v: unknown): v is Record<string, unknown> {
  return !!v && typeof v === 'object' && !Array.isArray(v);
}

function rawItems(v: unknown): unknown[] | null {
  return isObject(v) && Array.isArray(v.items) ? v.items : null;
}

export function detectEnteInput(content: string): EnteInputKind {
  const t = stripBom(content).trim();
  if (!t) return 'unrecognised';

  const json = tryJson(t);
  if (isObject(json)) {
    if (typeof json.encryptedData === 'string' && isObject(json.kdfParams)) return 'encrypted';
    const items = rawItems(json);
    if (items?.some((i) => isObject(i) && typeof i.rawData === 'string')) return 'plain';
    return 'unrecognised';
  }

  const lines = t.split(/\r\n?|\n/).map((l) => l.trim()).filter(Boolean);
  const otp = lines.filter((l) => OTPAUTH_LINE.test(l)).length;
  if (otp > 0 && otp * 2 > lines.length) return 'plain';

  // Share links hold short-lived precomputed codes, never secrets.
  if (SHARE_LINK.test(t)) return 'share-link';
  return 'unrecognised';
}

/** Parse a plain Ente export: one otpauth:// URI per line, or `{"items":[{"rawData":…}]}`. */
export function parseEntePlain(text: string): EnteParseResult {
  const result: EnteParseResult = { items: [], trashed: 0, invalid: 0 };
  const add = (raw: unknown, display?: unknown): void => {
    if (typeof raw !== 'string') {
      result.invalid++;
      return;
    }
    let p: ParsedOtp;
    try {
      p = parseOtpauth(raw);
    } catch {
      // One bad line shouldn't sink the whole import (Ente's importer skips them too).
      result.invalid++;
      return;
    }
    // Ente's JSON importer prefers the item's sibling `display` over the URI's codeDisplay.
    const d = display === undefined ? null : parseEnteDisplay(display);
    if (d) p.display = d;
    // Ente exports trashed codes too; they're deleted as far as the user knows.
    if (p.display?.trashed) {
      result.trashed++;
      return;
    }
    result.items.push(p);
  };

  const t = stripBom(text).trim();
  const items = rawItems(tryJson(t));
  if (items) {
    for (const item of items) {
      if (isObject(item)) add(item.rawData, item.display);
      else result.invalid++;
    }
    return result;
  }

  for (const entry of t.split(ENTRY_SPLIT)) {
    const line = entry.trim();
    if (line) add(line);
  }
  return result;
}

type Sodium = typeof import('libsodium-wrappers-sumo');

// Loaded lazily: the sumo build is only needed inside the decrypt worker, so
// the main process never pays for instantiating it.
async function loadSodium(): Promise<Sodium> {
  const mod = (await import('libsodium-wrappers-sumo')) as Sodium & { default?: Sodium };
  const sodium = mod.default ?? mod;
  await sodium.ready;
  return sodium;
}

function parseEncryptedExport(json: string): EnteEncryptedExport {
  let v: unknown;
  try {
    v = JSON.parse(stripBom(json).trim());
  } catch {
    throw new Error('The export file isn’t valid JSON.');
  }
  if (
    !isObject(v) ||
    typeof v.encryptedData !== 'string' ||
    typeof v.encryptionNonce !== 'string' ||
    !isObject(v.kdfParams) ||
    typeof v.kdfParams.salt !== 'string' ||
    !Number.isSafeInteger(v.kdfParams.memLimit) ||
    !Number.isSafeInteger(v.kdfParams.opsLimit)
  ) {
    throw new Error('This isn’t an encrypted Ente Auth export.');
  }
  const version = v.version ?? 1;
  if (version !== 1) throw new Error(`Unsupported Ente Auth export version (${String(version)}).`);
  const kdf = v.kdfParams as EnteEncryptedExport['kdfParams'];
  return {
    version,
    kdfParams: { memLimit: kdf.memLimit, opsLimit: kdf.opsLimit, salt: kdf.salt },
    encryptedData: v.encryptedData,
    encryptionNonce: v.encryptionNonce,
  };
}

/**
 * Decrypt an Ente Auth encrypted export to its plain-text form. Argon2id at
 * Ente's default 1 GiB takes seconds and ~1 GB of RAM — call this through
 * decryptInWorker() from the main process, never directly.
 */
export async function decryptEnteExport(json: string, password: string): Promise<string> {
  const exp = parseEncryptedExport(json);
  const sodium = await loadSodium();

  // Buffer's base64 decoder also tolerates missing padding and the URL-safe alphabet.
  const salt = Buffer.from(exp.kdfParams.salt, 'base64');
  const header = Buffer.from(exp.encryptionNonce, 'base64');
  const ciphertext = Buffer.from(exp.encryptedData, 'base64');
  const { memLimit, opsLimit } = exp.kdfParams;

  if (salt.length !== sodium.crypto_pwhash_SALTBYTES) throw new Error('The export’s key salt is malformed.');
  if (header.length !== sodium.crypto_secretstream_xchacha20poly1305_HEADERBYTES) {
    throw new Error('The export’s encryption header is malformed.');
  }
  if (ciphertext.length < sodium.crypto_secretstream_xchacha20poly1305_ABYTES) {
    throw new Error('The export’s encrypted data is truncated.');
  }
  if (memLimit < sodium.crypto_pwhash_MEMLIMIT_MIN || memLimit > MAX_MEMLIMIT || opsLimit < sodium.crypto_pwhash_OPSLIMIT_MIN) {
    throw new Error('The export uses key-derivation settings Clippy doesn’t support.');
  }

  const key = sodium.crypto_pwhash(32, password, salt, opsLimit, memLimit, sodium.crypto_pwhash_ALG_ARGON2ID13);
  try {
    // Ente's "encryptionNonce" is really a secretstream header; the payload is one message.
    let pulled: { message: Uint8Array; tag: number } | false;
    try {
      const state = sodium.crypto_secretstream_xchacha20poly1305_init_pull(header, key);
      pulled = sodium.crypto_secretstream_xchacha20poly1305_pull(state, ciphertext, null) as typeof pulled;
    } catch {
      pulled = false;
    }
    if (!pulled) throw new WrongPasswordError();
    const okTags = [sodium.crypto_secretstream_xchacha20poly1305_TAG_FINAL, sodium.crypto_secretstream_xchacha20poly1305_TAG_MESSAGE];
    if (!okTags.includes(pulled.tag)) throw new Error('The export’s encrypted data is malformed.');
    return Buffer.from(pulled.message).toString('utf8');
  } finally {
    sodium.memzero(key);
  }
}
