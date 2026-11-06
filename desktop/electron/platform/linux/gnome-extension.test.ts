import { afterEach, describe, expect, it } from 'vitest';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { syncExtensionFiles } from './gnome-extension';

const meta = (version: string) => JSON.stringify({ uuid: 'clippy@io.clippy', 'version-name': version });

describe('syncExtensionFiles', () => {
  let root: string;
  const setup = () => {
    root = mkdtempSync(join(tmpdir(), 'clippy-ext-'));
    const src = join(root, 'bundled');
    mkdirSync(join(src, 'icons'), { recursive: true });
    writeFileSync(join(src, 'metadata.json'), meta('0.2.0'));
    writeFileSync(join(src, 'extension.js'), '// new: emits ClipboardChanged');
    writeFileSync(join(src, 'icons', 'clippy-symbolic.png'), 'png');
    writeFileSync(join(src, 'README.md'), 'not shipped');
    return { src, dest: join(root, 'installed') };
  };
  afterEach(() => rmSync(root, { recursive: true, force: true }));

  it('installs into an empty extensions dir', () => {
    const { src, dest } = setup();
    expect(syncExtensionFiles(src, dest)).toBe('installed');
    expect(readFileSync(join(dest, 'extension.js'), 'utf8')).toBe('// new: emits ClipboardChanged');
    expect(() => readFileSync(join(dest, 'README.md'))).toThrow();
  });

  // The 0.4.0 leak fix shipped a new extension.js under an unchanged
  // version-name, so a version-only check kept the old extension, which never
  // sends ClipboardChanged: the poller then stayed on its leaky 5 s fallback.
  it('updates an installed copy whose files differ even when version-name matches', () => {
    const { src, dest } = setup();
    mkdirSync(dest, { recursive: true });
    writeFileSync(join(dest, 'metadata.json'), meta('0.2.0'));
    writeFileSync(join(dest, 'extension.js'), '// old: no ClipboardChanged');
    expect(syncExtensionFiles(src, dest)).toBe('updated');
    expect(readFileSync(join(dest, 'extension.js'), 'utf8')).toBe('// new: emits ClipboardChanged');
    expect(readFileSync(join(dest, 'icons', 'clippy-symbolic.png'), 'utf8')).toBe('png');
  });

  it('leaves an identical copy alone', () => {
    const { src, dest } = setup();
    syncExtensionFiles(src, dest);
    expect(syncExtensionFiles(src, dest)).toBe('current');
  });
});
