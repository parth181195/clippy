import { afterEach, describe, expect, it } from 'vitest';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { panelDialogOpen, readImportFile, whilePanelDialog, MAX_IMPORT_BYTES } from './panel-dialogs';

describe('whilePanelDialog', () => {
  // 2026-11-06: the Ente import picker took the panel's focus, the panel hid on
  // blur, and the orphaned chooser stayed pending: Chromium queued every later
  // chooser behind it, so the picker never appeared again.
  it('reports a dialog as open for exactly as long as it runs', async () => {
    let release!: () => void;
    const shown = whilePanelDialog(() => new Promise<string>((r) => { release = () => r('picked'); }));
    expect(panelDialogOpen()).toBe(true);
    release();
    await expect(shown).resolves.toBe('picked');
    expect(panelDialogOpen()).toBe(false);
  });

  it('closes even when the dialog fails', async () => {
    await expect(whilePanelDialog(() => Promise.reject(new Error('portal gone')))).rejects.toThrow('portal gone');
    expect(panelDialogOpen()).toBe(false);
  });
});

describe('readImportFile', () => {
  let dir: string;
  afterEach(() => rmSync(dir, { recursive: true, force: true }));

  it('reads a chosen export', async () => {
    dir = mkdtempSync(join(tmpdir(), 'clippy-import-'));
    const path = join(dir, 'ente-auth-codes.txt');
    writeFileSync(path, 'otpauth://totp/x?secret=JBSWY3DP');
    await expect(readImportFile(path)).resolves.toEqual({ name: 'ente-auth-codes.txt', size: 32, content: 'otpauth://totp/x?secret=JBSWY3DP', path });
  });

  it('refuses a file too large to be an export without reading it', async () => {
    dir = mkdtempSync(join(tmpdir(), 'clippy-import-'));
    const path = join(dir, 'big.json');
    writeFileSync(path, Buffer.alloc(MAX_IMPORT_BYTES + 1));
    await expect(readImportFile(path)).resolves.toEqual({ name: 'big.json', size: MAX_IMPORT_BYTES + 1, tooLarge: true, path });
  });
});
