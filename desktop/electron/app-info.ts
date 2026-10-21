import { app } from 'electron';
import { execFile, execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import type { UpdateInfo } from './ipc-types';

const RELEASES_API = 'https://api.github.com/repos/parth181195/clippy/releases/latest';

/** Short commit of this build: build-info.json when packaged, git when running from source. */
export function buildCommit(): string | null {
  try {
    return (JSON.parse(readFileSync(join(__dirname, 'build-info.json'), 'utf8')) as { commit?: string }).commit ?? null;
  } catch {}
  if (app.isPackaged) return null;
  try {
    return execFileSync('git', ['rev-parse', '--short', 'HEAD'], { cwd: app.getAppPath(), encoding: 'utf8', timeout: 2000 }).trim() || null;
  } catch {
    return null;
  }
}

/** version-name of the bundled GNOME Shell extension (Linux). */
export function shellExtensionVersion(): string | null {
  const candidates = [
    join(process.resourcesPath ?? '', 'gnome-extension', 'metadata.json'),
    join(app.getAppPath(), 'extension-bundle', 'metadata.json'),
    join(app.getAppPath(), '..', 'extension', 'metadata.json'),
  ];
  for (const p of candidates) {
    try {
      const m = JSON.parse(readFileSync(p, 'utf8')) as { 'version-name'?: string; version?: number };
      return m['version-name'] ?? (m.version != null ? String(m.version) : null);
    } catch {}
  }
  return null;
}

let gnome: Promise<string | null> | null = null;
/** "50.1" from `gnome-shell --version`, cached; null off GNOME. */
export function gnomeVersion(): Promise<string | null> {
  if (process.platform !== 'linux') return Promise.resolve(null);
  gnome ??= new Promise((resolve) => {
    execFile('gnome-shell', ['--version'], { timeout: 3000 }, (err, out) => {
      resolve(err ? null : /([\d.]+)/.exec(out)?.[1] ?? null);
    });
  });
  return gnome;
}

/** Numeric semver compare ("0.10.0" > "0.9.3"); pre-release tags sort before the release. */
export function compareSemver(a: string, b: string): number {
  const parse = (v: string) => {
    const [core, pre] = v.trim().replace(/^v/i, '').split('-', 2);
    return { nums: core.split('.').map((n) => parseInt(n, 10) || 0), pre: pre ?? null };
  };
  const x = parse(a);
  const y = parse(b);
  for (let i = 0; i < Math.max(x.nums.length, y.nums.length); i++) {
    const d = (x.nums[i] ?? 0) - (y.nums[i] ?? 0);
    if (d !== 0) return Math.sign(d);
  }
  if (x.pre === y.pre) return 0;
  if (x.pre === null) return 1;
  if (y.pre === null) return -1;
  return x.pre < y.pre ? -1 : 1;
}

/** One request to GitHub Releases. Only called when the user asks or opted into auto-check. */
export async function checkLatestRelease(current = app.getVersion()): Promise<UpdateInfo> {
  const checkedAt = Date.now();
  try {
    const res = await fetch(RELEASES_API, {
      signal: AbortSignal.timeout(5000),
      headers: { accept: 'application/vnd.github+json', 'user-agent': `Clippy/${current}` },
    });
    if (!res.ok) return { ok: false, current, latest: null, newer: false, url: null, checkedAt, error: `GitHub answered ${res.status}` };
    const body = (await res.json()) as { tag_name?: string; html_url?: string };
    const latest = body.tag_name?.replace(/^v/i, '') ?? null;
    return { ok: true, current, latest, newer: !!latest && compareSemver(latest, current) > 0, url: body.html_url ?? null, checkedAt };
  } catch (e) {
    return { ok: false, current, latest: null, newer: false, url: null, checkedAt, error: (e as Error).name === 'TimeoutError' ? 'Timed out' : 'Offline or blocked' };
  }
}
