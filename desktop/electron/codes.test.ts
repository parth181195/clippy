// Runs under Electron's Node (better-sqlite3 is built for Electron's ABI):
//   ELECTRON_RUN_AS_NODE=1 ./node_modules/.bin/electron ./node_modules/vitest/vitest.mjs run --root . electron/codes.test.ts
import { beforeEach, describe, expect, it, vi } from 'vitest';

const keyring = vi.hoisted(() => ({ backend: 'gnome_libsecret' }));
vi.mock('electron', () => ({
  ipcMain: { handle: vi.fn() },
  safeStorage: {
    isEncryptionAvailable: () => true,
    getSelectedStorageBackend: () => keyring.backend,
    // Reversible stand-in for the keyring-backed cipher: never the plaintext bytes.
    encryptString: (s: string) => Buffer.from(Buffer.from(s, 'utf8').map((b) => b ^ 0x5a)),
    decryptString: (b: Buffer) => Buffer.from(b.map((x) => x ^ 0x5a)).toString('utf8'),
  },
}));

import { Db } from './db';
import { CodesService } from './codes';
import { generate } from './totp/otp';

const SECRET = 'JBSWY3DPEHPK3PXP';
const github = { issuer: 'GitHub', account: 'parth', secret: SECRET, kind: 'totp' as const, algorithm: 'SHA1' as const, digits: 6, period: 30 };
const display = (o: object) => encodeURIComponent(JSON.stringify({ pinned: false, trashed: false, tags: [], note: '', position: 0, ...o }));

let db: Db;
let svc: CodesService;
beforeEach(() => {
  keyring.backend = 'gnome_libsecret';
  db = Db.openInMemory();
  svc = new CodesService(db);
});

describe('CodesService', () => {
  it('stores secrets encrypted and never returns them', () => {
    const r = svc.add(github);
    expect(r.ok).toBe(true);
    const row = db.raw().prepare('SELECT secret_enc FROM otp_codes').get() as { secret_enc: Buffer };
    expect(row.secret_enc.toString('utf8')).not.toContain(SECRET);
    expect(JSON.stringify(svc.list())).not.toContain(SECRET);
  });

  it('refuses to store secrets without a real keyring (basic_text)', () => {
    keyring.backend = 'basic_text';
    expect(svc.storage().ok).toBe(false);
    expect(svc.add(github).ok).toBe(false);
  });

  it('generates the same code as the OTP core', () => {
    svc.add(github);
    const t = 1_700_000_000_000;
    const [now] = svc.now(t);
    expect(now.code).toBe(generate({ ...github, counter: 0 }, t));
    expect(now.next).toBe(generate({ ...github, counter: 0 }, t + 30_000));
    expect(now.remaining).toBeGreaterThan(0);
  });

  it('rejects a duplicate (same secret + issuer + account)', () => {
    svc.add(github);
    expect(svc.add({ ...github, secret: 'jbsw y3dp ehpk 3pxp' })).toEqual({ ok: false, error: 'This code is already in Clippy.' });
    expect(svc.add({ ...github, account: 'someone-else' }).ok).toBe(true);
  });

  it('imports a plain Ente export: skips trash, flags duplicates, commits only the selection', async () => {
    svc.add(github);
    const text = [
      `otpauth://totp/GitHub:parth?secret=${SECRET}&issuer=GitHub&codeDisplay=${display({})}`,
      `otpauth://totp/Google:me@gmail.com?secret=GEZDGNBVGY3TQOJQ&issuer=Google&codeDisplay=${display({ pinned: true, tags: ['personal'] })}`,
      `otpauth://totp/Old:x?secret=MFRGGZDFMZTWQ2LK&issuer=Old&codeDisplay=${display({ trashed: true })}`,
      `otpauth://hotp/Yubi:demo?secret=MZXW6YTBOI======&issuer=Yubi&counter=14`,
    ].join('\n');
    const r = await svc.importParse({ name: 'ente.txt', content: text });
    if (!r.ok) throw new Error(r.message);
    expect(r.trashedSkipped).toBe(1);
    expect(r.items.map((i) => [i.issuer, i.duplicate])).toEqual([['GitHub', true], ['Google', false], ['Yubi', false]]);
    expect(r.items[1].pinned).toBe(true);

    const c = svc.importCommit(r.token, r.items.map((i) => i.key)); // asks for the duplicate too
    expect(c).toEqual({ ok: true, imported: 2 });
    expect(svc.list().map((x) => x.issuer).sort()).toEqual(['GitHub', 'Google', 'Yubi']);
    expect(svc.list().find((x) => x.issuer === 'Google')?.tags).toEqual(['personal']);
    // Staged plaintext is dropped: a second commit imports nothing.
    expect(svc.importCommit(r.token, ['1'])).toEqual({ ok: true, imported: 0 });
  });

  it('explains share links and unrecognised files', async () => {
    const link = await svc.importParse({ name: 'pasted', content: 'https://auth.ente.com/share?data=abc&header=def#key' });
    expect(link.ok === false && link.error).toBe('share-link');
    const csv = await svc.importParse({ name: 'pw.csv', content: 'url,username,password\nx,y,z' });
    expect(csv.ok === false && csv.error).toBe('unrecognised');
  });

  it('advances HOTP counters', () => {
    const r = svc.add({ ...github, kind: 'hotp', counter: 0 });
    if (!r.ok) throw new Error(r.error);
    const next = svc.hotpNext(r.id);
    expect(next).toBe(generate({ ...github, kind: 'hotp', counter: 1 }, 0));
    expect(svc.list()[0].counter).toBe(1);
  });
});
