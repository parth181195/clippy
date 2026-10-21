import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import sodium from 'libsodium-wrappers-sumo';
import ts from 'typescript';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { decryptEnteExport, detectEnteInput, parseEntePlain, WrongPasswordError } from './ente';
import { decryptInWorker as decryptInWorkerFromSource } from './ente-worker';

const SECRET = 'JBSWY3DPEHPK3PXP';
const cd = (d: object) => encodeURIComponent(JSON.stringify(d)).replace(/,/g, '%2C');
const display = (over: object = {}) =>
  cd({ pinned: false, trashed: false, lastUsedAt: 0, tapCount: 0, tags: [], note: '', position: 0, iconSrc: '', iconID: '', ...over });

const LIVE = `otpauth://totp/GitHub:octocat?algorithm=SHA1&digits=6&issuer=GitHub&period=30&secret=${SECRET}&codeDisplay=${display({ pinned: true, tags: ['work'] })}`;
const TRASHED = `otpauth://totp/Old:me?algorithm=SHA1&digits=6&issuer=Old&period=30&secret=GEZDGNBVGY3TQOJQ&codeDisplay=${display({ trashed: true })}`;
const BROKEN = 'otpauth://totp/Broken:me?secret=not*base32&issuer=Broken';
const PLAIN_EXPORT = `${LIVE}\n${TRASHED}\n${BROKEN}\n`;

/** Build an encrypted export the way Ente's export_widget.dart does, with cheap KDF limits. */
async function makeEncryptedExport(text: string, password: string, limits = { opsLimit: 2, memLimit: 8 * 1024 * 1024 }) {
  await sodium.ready;
  const salt = sodium.randombytes_buf(sodium.crypto_pwhash_SALTBYTES);
  const key = sodium.crypto_pwhash(32, password, salt, limits.opsLimit, limits.memLimit, sodium.crypto_pwhash_ALG_ARGON2ID13);
  const { state, header } = sodium.crypto_secretstream_xchacha20poly1305_init_push(key);
  const ct = sodium.crypto_secretstream_xchacha20poly1305_push(
    state, sodium.from_string(text), null, sodium.crypto_secretstream_xchacha20poly1305_TAG_FINAL,
  );
  const b64 = (u: Uint8Array) => sodium.to_base64(u, sodium.base64_variants.ORIGINAL);
  return JSON.stringify({
    version: 1,
    kdfParams: { memLimit: limits.memLimit, opsLimit: limits.opsLimit, salt: b64(salt) },
    encryptedData: b64(ct),
    encryptionNonce: b64(header),
  });
}

describe('detectEnteInput', () => {
  it('spots share links on both hosts', () => {
    expect(detectEnteInput('https://auth.ente.com/share?data=abc&header=def#key')).toBe('share-link');
    expect(detectEnteInput('  \nhttps://auth.ente.io/share?data=abc&header=def#key  \n')).toBe('share-link');
    expect(detectEnteInput('Codes: https://auth.ente.com/share?data=x&header=y#z')).toBe('share-link');
  });

  it('spots encrypted exports', async () => {
    const json = await makeEncryptedExport(PLAIN_EXPORT, 'pw');
    expect(detectEnteInput(json)).toBe('encrypted');
    expect(detectEnteInput(`﻿  ${JSON.stringify(JSON.parse(json), null, 2)}\n`)).toBe('encrypted');
  });

  it('spots plain exports, text and JSON', () => {
    expect(detectEnteInput(PLAIN_EXPORT)).toBe('plain');
    expect(detectEnteInput(`${LIVE}\r\n${TRASHED}\r\n`)).toBe('plain');
    expect(detectEnteInput(`  ${LIVE}  `)).toBe('plain');
    expect(detectEnteInput(JSON.stringify({ items: [{ rawData: LIVE }] }))).toBe('plain');
  });

  it('rejects everything else', () => {
    for (const s of [
      '', '   ', 'hello world', '{"foo":1}', '{"items":[{"name":"x"}]}', '{not json',
      'https://example.com/share?data=x', 'https://notente.com/share?data=x', 'https://auth.ente.com.evil.io/share?data=x',
      'https://auth.ente.com/photos', `notes\nmore notes\n${LIVE}`,
    ]) {
      expect(detectEnteInput(s), s).toBe('unrecognised');
    }
  });
});

describe('parseEntePlain', () => {
  it('skips trashed and invalid lines and counts them', () => {
    const r = parseEntePlain(`\n${LIVE}\r\n\r\n${TRASHED}\n${BROKEN}\n\n`);
    expect(r.trashed).toBe(1);
    expect(r.invalid).toBe(1);
    expect(r.items).toHaveLength(1);
    expect(r.items[0]).toMatchObject({ issuer: 'GitHub', account: 'octocat', secret: SECRET });
    expect(r.items[0].display).toMatchObject({ pinned: true, trashed: false, tags: ['work'] });
  });

  it('accepts comma-separated URIs like Ente does', () => {
    const r = parseEntePlain(`${LIVE}, ${LIVE.replace('octocat', 'hubot')}`);
    expect(r.items.map((i) => i.account)).toEqual(['octocat', 'hubot']);
  });

  it('accepts the {"items":[{"rawData"}]} variant, preferring the sibling display', () => {
    const json = JSON.stringify({
      items: [
        { rawData: `otpauth://totp/A:a?secret=${SECRET}&issuer=A` },
        { rawData: `otpauth://totp/B:b?secret=${SECRET}&issuer=B`, display: { trashed: true } },
        { rawData: LIVE, display: { pinned: false, tags: ['home'] } },
        { rawData: BROKEN },
        { rawData: 42 },
        'junk',
      ],
    });
    const r = parseEntePlain(json);
    expect(r.items.map((i) => i.issuer)).toEqual(['A', 'GitHub']);
    expect(r.items[0].display).toBeNull();
    expect(r.items[1].display).toMatchObject({ pinned: false, tags: ['home'] });
    expect(r.trashed).toBe(1);
    expect(r.invalid).toBe(3);
  });
});

describe('decryptEnteExport', () => {
  it('round-trips an export built like Ente builds it', async () => {
    const json = await makeEncryptedExport(PLAIN_EXPORT, 'correct horse ✓');
    const text = await decryptEnteExport(json, 'correct horse ✓');
    expect(text).toBe(PLAIN_EXPORT);
    expect(parseEntePlain(text)).toMatchObject({ trashed: 1, invalid: 1 });
  });

  it('throws WrongPasswordError for a wrong password or tampered data', async () => {
    const json = await makeEncryptedExport(PLAIN_EXPORT, 'right');
    await expect(decryptEnteExport(json, 'wrong')).rejects.toBeInstanceOf(WrongPasswordError);

    const e = JSON.parse(json);
    const ct = Buffer.from(e.encryptedData, 'base64');
    ct[ct.length - 1] ^= 1;
    const tampered = JSON.stringify({ ...e, encryptedData: ct.toString('base64') });
    await expect(decryptEnteExport(tampered, 'right')).rejects.toBeInstanceOf(WrongPasswordError);
  });

  it('throws a plain Error for malformed or unsupported files', async () => {
    const e = JSON.parse(await makeEncryptedExport('x', 'pw'));
    const cases = [
      '{nope',
      JSON.stringify({ items: [] }),
      JSON.stringify({ ...e, version: 2 }),
      JSON.stringify({ ...e, kdfParams: { ...e.kdfParams, salt: 'AAAA' } }),
      JSON.stringify({ ...e, encryptionNonce: 'AAAA' }),
      JSON.stringify({ ...e, kdfParams: { ...e.kdfParams, memLimit: 4 * 1024 * 1024 * 1024 } }),
    ];
    for (const c of cases) {
      const err = await decryptEnteExport(c, 'pw').catch((x: unknown) => x);
      expect(err, c).toBeInstanceOf(Error);
      expect(err, c).not.toBeInstanceOf(WrongPasswordError);
    }
  });
});

// A Worker can't execute the .ts source vitest gives us, so this transpiles the
// four totp modules with the app's own tsconfig.electron.json options (as `tsc`
// would for dist-electron/totp) and drives the compiled ente-worker.js, exactly
// as the packaged app does. The output goes under desktop/node_modules/.cache
// so the compiled files resolve libsodium-wrappers-sumo through normal Node
// module lookup; transpiling only these files keeps other in-progress files out.
describe('decryptInWorker (compiled)', () => {
  const here = path.dirname(fileURLToPath(import.meta.url));
  const desktop = path.resolve(here, '../..');
  let outDir = '';
  let compiled: { decryptInWorker: typeof decryptInWorkerFromSource };
  let CompiledWrongPasswordError: typeof WrongPasswordError;

  beforeAll(() => {
    const cfgPath = path.join(desktop, 'tsconfig.electron.json');
    const { options } = ts.parseJsonConfigFileContent(ts.readConfigFile(cfgPath, ts.sys.readFile).config, ts.sys, desktop);
    const cache = path.join(desktop, 'node_modules', '.cache');
    mkdirSync(cache, { recursive: true });
    outDir = mkdtempSync(path.join(cache, 'clippy-totp-worker-'));
    for (const name of ['otp', 'otpauth', 'ente', 'ente-worker']) {
      const fileName = path.join(here, `${name}.ts`);
      const { outputText } = ts.transpileModule(readFileSync(fileName, 'utf8'), { compilerOptions: options, fileName });
      writeFileSync(path.join(outDir, `${name}.js`), outputText);
    }
    const req = createRequire(import.meta.url);
    compiled = req(path.join(outDir, 'ente-worker.js'));
    CompiledWrongPasswordError = req(path.join(outDir, 'ente.js')).WrongPasswordError;
  });

  afterAll(() => {
    if (outDir) rmSync(outDir, { recursive: true, force: true });
  });

  it('decrypts in a worker thread', async () => {
    const json = await makeEncryptedExport(PLAIN_EXPORT, 'hunter2');
    await expect(compiled.decryptInWorker(json, 'hunter2')).resolves.toBe(PLAIN_EXPORT);
  });

  it('re-creates WrongPasswordError from the worker reply', async () => {
    const json = await makeEncryptedExport(PLAIN_EXPORT, 'hunter2');
    const err = await compiled.decryptInWorker(json, 'hunter3').catch((e: unknown) => e);
    expect(err).toBeInstanceOf(CompiledWrongPasswordError);
  });

  it('passes other failures through as plain Errors', async () => {
    const err = await compiled.decryptInWorker('{"version":1}', 'pw').catch((e: unknown) => e);
    expect(err).toBeInstanceOf(Error);
    expect(err).not.toBeInstanceOf(CompiledWrongPasswordError);
  });

  it('times out', async () => {
    const json = await makeEncryptedExport(PLAIN_EXPORT, 'pw');
    await expect(compiled.decryptInWorker(json, 'pw', 1)).rejects.toThrow(/timed out/);
  });

  it('refuses to spawn from the .ts source', async () => {
    await expect(decryptInWorkerFromSource('{}', 'pw')).rejects.toThrow(/compiled/);
  });
});
