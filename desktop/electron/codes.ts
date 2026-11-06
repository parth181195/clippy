import { ipcMain, safeStorage } from 'electron';
import { createHash, randomUUID } from 'node:crypto';
import { stat, unlink } from 'node:fs/promises';
import type { Db } from './db';
import {
  IPC,
  type CodeDto,
  type CodeInput,
  type CodeNow,
  type CodePasteResult,
  type CodesStorage,
  type ChosenImportFile,
  type ImportParseResult,
  type OtpKind,
} from './ipc-types';
import { generate, isValidBase32, secondsRemaining, type OtpAlgorithm, type OtpParams } from './totp/otp';
import { OtpauthError, parseOtpauth, type ParsedOtp } from './totp/otpauth';
import { detectEnteInput, parseEntePlain, WrongPasswordError } from './totp/ente';
import { decryptInWorker } from './totp/ente-worker';

// Two-factor codes. Secrets live only in otp_codes.secret_enc (safeStorage,
// i.e. an OS-keyring-held key) and only ever leave this module as generated
// codes — the renderer sees issuer/account metadata and current codes, never
// a secret. Nothing here touches the clip history or the sync outbox.

interface CodeRow {
  id: number; issuer: string; account: string; kind: OtpKind; algorithm: OtpAlgorithm;
  digits: number; period: number; counter: number; secret_enc: Buffer; pinned: number;
  tags_json: string; note: string | null; created_at: number;
}

interface PendingImport {
  items: ParsedOtp[];
  duplicates: boolean[];
  path: string | null;
  expiresAt: number;
}

const normSecret = (s: string) => s.replace(/[\s-]/g, '').replace(/=+$/, '').toUpperCase();
const fingerprint = (secret: string) => createHash('sha256').update(normSecret(secret)).digest('hex');

export class CodesService {
  private pending = new Map<string, PendingImport>();

  constructor(private db: Db) {}

  /** Whether secrets can be stored encrypted with a keyring-backed key. */
  storage(): CodesStorage {
    const available = safeStorage.isEncryptionAvailable();
    const backend = process.platform === 'linux' ? safeStorage.getSelectedStorageBackend() : process.platform;
    // basic_text = Chromium's hard-coded fallback key: obfuscation, not encryption.
    return { ok: available && backend !== 'basic_text' && backend !== 'unknown', backend };
  }

  private rows(): CodeRow[] {
    return this.db.raw().prepare('SELECT * FROM otp_codes ORDER BY pinned DESC, position ASC, issuer COLLATE NOCASE ASC').all() as CodeRow[];
  }

  private params(r: CodeRow): OtpParams {
    return {
      kind: r.kind, algorithm: r.algorithm, digits: r.digits, period: r.period, counter: r.counter,
      secret: safeStorage.decryptString(r.secret_enc),
    };
  }

  list(): CodeDto[] {
    return this.rows().map((r) => ({
      id: r.id, issuer: r.issuer, account: r.account, kind: r.kind, algorithm: r.algorithm,
      digits: r.digits, period: r.period, counter: r.counter, pinned: r.pinned === 1,
      tags: safeJson<string[]>(r.tags_json, []), note: r.note, createdAt: r.created_at,
    }));
  }

  count(): number {
    return (this.db.raw().prepare('SELECT count(*) AS n FROM otp_codes').get() as { n: number }).n;
  }

  /** Current + next codes for every entry. */
  now(t = Date.now()): CodeNow[] {
    return this.rows().map((r) => {
      try {
        const p = this.params(r);
        if (p.kind === 'hotp') return { id: r.id, code: generate(p, t), next: null, remaining: 0 };
        return { id: r.id, code: generate(p, t), next: generate(p, t + p.period * 1000), remaining: secondsRemaining(p.period, t) };
      } catch {
        return { id: r.id, code: '------', next: null, remaining: 0 };
      }
    });
  }

  /** The code to paste/copy right now; stamps last_used_at. */
  codeFor(id: number, t = Date.now()): string | null {
    const r = this.db.raw().prepare('SELECT * FROM otp_codes WHERE id = ?').get(id) as CodeRow | undefined;
    if (!r) return null;
    this.db.raw().prepare('UPDATE otp_codes SET last_used_at = ? WHERE id = ?').run(t, id);
    return generate(this.params(r), t);
  }

  /** HOTP: advance the counter and return the new code. */
  hotpNext(id: number): string | null {
    const raw = this.db.raw();
    const r = raw.prepare("SELECT * FROM otp_codes WHERE id = ? AND kind = 'hotp'").get(id) as CodeRow | undefined;
    if (!r) return null;
    raw.prepare('UPDATE otp_codes SET counter = counter + 1 WHERE id = ?').run(id);
    return generate({ ...this.params(r), counter: r.counter + 1 }, Date.now());
  }

  private isDuplicate(p: { secret: string; issuer: string; account: string }): boolean {
    return !!this.db.raw().prepare(
      'SELECT 1 FROM otp_codes WHERE secret_fp = ? AND issuer = ? COLLATE NOCASE AND account = ? COLLATE NOCASE'
    ).get(fingerprint(p.secret), p.issuer.trim(), p.account.trim());
  }

  private insert(p: ParsedOtp | (CodeInput & { display?: null })): number {
    const raw = this.db.raw();
    const d = 'display' in p ? p.display : null;
    const nextPos = (raw.prepare('SELECT coalesce(max(position), -1) + 1 AS n FROM otp_codes').get() as { n: number }).n;
    const info = raw.prepare(
      `INSERT INTO otp_codes(issuer, account, kind, algorithm, digits, period, counter, secret_enc, secret_fp, pinned, position, tags_json, note, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
    ).run(
      p.issuer.trim() || p.account.trim() || 'Unnamed', p.account.trim(), p.kind, p.algorithm, p.digits, p.period, p.counter ?? 0,
      safeStorage.encryptString(normSecret(p.secret)), fingerprint(p.secret),
      d?.pinned ? 1 : 0, nextPos + (d?.position ?? 0), JSON.stringify(d?.tags ?? []), d?.note || null, Date.now(),
    );
    return Number(info.lastInsertRowid);
  }

  /** Manual add from fields. */
  add(input: CodeInput): { ok: true; id: number } | { ok: false; error: string } {
    if (!this.storage().ok) return { ok: false, error: 'No system keyring available to encrypt the secret.' };
    if (!isValidBase32(input.secret)) return { ok: false, error: 'The secret isn’t valid base32.' };
    if (this.isDuplicate(input)) return { ok: false, error: 'This code is already in Clippy.' };
    return { ok: true, id: this.insert({ ...input, display: null }) };
  }

  /** Parse an otpauth:// link for the Add form's live preview (no secret returned). */
  previewUri(uri: string): { ok: true; issuer: string; account: string; kind: OtpKind; algorithm: OtpAlgorithm; digits: number; period: number; code: string; remaining: number } | { ok: false; error: string } {
    try {
      const p = parseOtpauth(uri.trim());
      const t = Date.now();
      return { ok: true, issuer: p.issuer, account: p.account, kind: p.kind, algorithm: p.algorithm, digits: p.digits, period: p.period,
        code: generate(p, t), remaining: p.kind === 'hotp' ? 0 : secondsRemaining(p.period, t) };
    } catch (e) {
      return { ok: false, error: e instanceof OtpauthError ? e.message : 'Not an otpauth:// link.' };
    }
  }

  addUri(uri: string): { ok: true; id: number } | { ok: false; error: string } {
    if (!this.storage().ok) return { ok: false, error: 'No system keyring available to encrypt the secret.' };
    let p: ParsedOtp;
    try { p = parseOtpauth(uri.trim()); } catch (e) { return { ok: false, error: e instanceof OtpauthError ? e.message : 'Not an otpauth:// link.' }; }
    if (this.isDuplicate(p)) return { ok: false, error: 'This code is already in Clippy.' };
    return { ok: true, id: this.insert(p) };
  }

  update(id: number, patch: { issuer?: string; account?: string; pinned?: boolean }): void {
    const raw = this.db.raw();
    if (patch.issuer !== undefined) raw.prepare('UPDATE otp_codes SET issuer = ? WHERE id = ?').run(patch.issuer.trim() || 'Unnamed', id);
    if (patch.account !== undefined) raw.prepare('UPDATE otp_codes SET account = ? WHERE id = ?').run(patch.account.trim(), id);
    if (patch.pinned !== undefined) raw.prepare('UPDATE otp_codes SET pinned = ? WHERE id = ?').run(patch.pinned ? 1 : 0, id);
  }

  delete(id: number): void {
    this.db.raw().prepare('DELETE FROM otp_codes WHERE id = ?').run(id);
  }

  reorder(ids: number[]): void {
    const st = this.db.raw().prepare('UPDATE otp_codes SET position = ? WHERE id = ?');
    this.db.raw().transaction(() => ids.forEach((id, i) => st.run(i, id)))();
  }

  /** Step 1/2 of import: detect, decrypt if needed, parse, stage. */
  async importParse(req: { name: string; content: string; password?: string; path?: string | null }): Promise<ImportParseResult> {
    if (!this.storage().ok) return { ok: false, error: 'no-keyring', message: 'No system keyring is available, so Clippy can’t encrypt imported secrets.' };
    const kind = detectEnteInput(req.content);
    if (kind === 'share-link') return { ok: false, error: 'share-link', message: 'Share links carry only temporary codes, not the secret.' };
    if (kind === 'unrecognised') return { ok: false, error: 'unrecognised', message: 'This doesn’t look like an Ente Auth export.' };
    let text = req.content;
    if (kind === 'encrypted') {
      if (!req.password) return { ok: false, error: 'needs-password', message: 'This export is encrypted.' };
      try {
        text = await decryptInWorker(req.content, req.password);
      } catch (e) {
        if (e instanceof WrongPasswordError) return { ok: false, error: 'wrong-password', message: 'Wrong password — the export couldn’t be decrypted.' };
        return { ok: false, error: 'failed', message: `Decryption failed: ${(e as Error).message}` };
      }
    }
    const parsed = parseEntePlain(text);
    if (parsed.items.length === 0) return { ok: false, error: 'empty', message: 'No codes found in this export.' };
    const token = randomUUID();
    const duplicates = parsed.items.map((p) => this.isDuplicate(p));
    // Plain-text secrets are held only until commit/cancel (or 10 min).
    this.pending.set(token, { items: parsed.items, duplicates, path: req.path ?? null, expiresAt: Date.now() + 10 * 60_000 });
    this.sweep();
    return {
      ok: true, token, encrypted: kind === 'encrypted',
      trashedSkipped: parsed.trashed, invalidSkipped: parsed.invalid,
      items: parsed.items.map((p, i) => ({
        key: String(i), issuer: p.issuer, account: p.account, kind: p.kind,
        tags: p.display?.tags ?? [], pinned: p.display?.pinned ?? false, duplicate: duplicates[i],
      })),
    };
  }

  /** Step 3 → 4: store the selected, non-duplicate items. */
  importCommit(token: string, keys: string[]): { ok: true; imported: number } | { ok: false; error: string } {
    const job = this.pending.get(token);
    if (!job || job.expiresAt < Date.now()) return { ok: false, error: 'This import expired — choose the file again.' };
    const want = new Set(keys);
    let imported = 0;
    this.db.raw().transaction(() => {
      job.items.forEach((p, i) => {
        if (!want.has(String(i)) || job.duplicates[i] || this.isDuplicate(p)) return;
        this.insert(p);
        imported++;
      });
    })();
    job.items = []; // drop plaintext secrets; keep the path for "Delete export file"
    return { ok: true, imported };
  }

  importCancel(token: string): void {
    this.pending.delete(token);
  }

  /** Delete the export file that this import came from (only that exact path). */
  async deleteImportFile(token: string): Promise<boolean> {
    const job = this.pending.get(token);
    if (!job?.path || !/\.(json|txt)$/i.test(job.path)) return false;
    try {
      if (!(await stat(job.path)).isFile()) return false;
      await unlink(job.path);
      this.pending.delete(token);
      return true;
    } catch {
      return false;
    }
  }

  private sweep(): void {
    const t = Date.now();
    for (const [k, v] of this.pending) if (v.expiresAt < t) this.pending.delete(k);
  }
}

function safeJson<T>(s: string, fallback: T): T {
  try { return JSON.parse(s) as T; } catch { return fallback; }
}

/** IPC surface. paste/copy live in main.ts (they need the window, poller and platform). */
export function registerCodesIpc(
  svc: CodesService,
  deps: {
    paste: (id: number, shift: boolean) => Promise<CodePasteResult>;
    copy: (id: number) => CodePasteResult;
    chooseFile: () => Promise<ChosenImportFile | null>;
    onChanged: () => void;
    screenSharing: () => boolean;
  },
): void {
  const changed = <T>(v: T): T => { deps.onChanged(); return v; };
  ipcMain.handle(IPC.codesList, () => svc.list());
  ipcMain.handle(IPC.codesNow, () => svc.now());
  ipcMain.handle(IPC.codesStorage, () => svc.storage());
  ipcMain.handle(IPC.codesPaste, (_e, id: number, shift = false) => deps.paste(id, shift));
  ipcMain.handle(IPC.codesCopy, (_e, id: number) => deps.copy(id));
  ipcMain.handle(IPC.codesHotpNext, (_e, id: number) => changed(svc.hotpNext(id)));
  ipcMain.handle(IPC.codesAdd, (_e, req: { uri?: string; input?: CodeInput }) => {
    const r = req.uri ? svc.addUri(req.uri) : req.input ? svc.add(req.input) : { ok: false as const, error: 'Nothing to add.' };
    if (r.ok) deps.onChanged();
    return r;
  });
  ipcMain.handle(IPC.codesPreviewUri, (_e, uri: string) => svc.previewUri(uri));
  ipcMain.handle(IPC.codesUpdate, (_e, id: number, patch: { issuer?: string; account?: string; pinned?: boolean }) => changed(svc.update(id, patch)));
  ipcMain.handle(IPC.codesDelete, (_e, id: number) => changed(svc.delete(id)));
  ipcMain.handle(IPC.codesReorder, (_e, ids: number[]) => changed(svc.reorder(ids)));
  ipcMain.handle(IPC.codesChooseFile, () => deps.chooseFile());
  ipcMain.handle(IPC.codesImportParse, (_e, req: { name: string; content: string; password?: string; path?: string | null }) => svc.importParse(req));
  ipcMain.handle(IPC.codesImportCommit, (_e, token: string, keys: string[]) => {
    const r = svc.importCommit(token, keys);
    if (r.ok) deps.onChanged();
    return r;
  });
  ipcMain.handle(IPC.codesImportCancel, (_e, token: string) => svc.importCancel(token));
  ipcMain.handle(IPC.codesDeleteImportFile, (_e, token: string) => svc.deleteImportFile(token));
  ipcMain.handle(IPC.screenSharing, () => deps.screenSharing());
}
