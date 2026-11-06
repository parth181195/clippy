import dbus from 'dbus-next';
import { sessionBus } from './session-bus';
import { app, Notification } from 'electron';
import { cpSync, existsSync, readdirSync, readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

// One-install GNOME integration: the .deb bundles the extension; on first run we
// drop it into the per-user extensions dir and enable it live over the Shell's
// D-Bus (exactly what Extension Manager does — no logout). Notification is only
// a fallback if the live-enable doesn't take.

const UUID = 'clippy@io.clippy';
const ENABLED = 1; // org.gnome.Shell ExtensionState.ENABLED

/** Resolve the bundled extension dir by probing candidates (don't trust app.isPackaged). */
function bundledDir(): string | null {
  const candidates = [
    join(process.resourcesPath, 'gnome-extension'), // packaged extraResources
    join(app.getAppPath(), '..', 'extension'), // dev: getAppPath() = desktop/
    join(app.getAppPath(), '..', '..', 'extension'),
  ];
  for (const c of candidates) {
    try {
      if (existsSync(join(c, 'metadata.json'))) return c;
    } catch {}
  }
  return null;
}

const NOT_SHIPPED = /(?:^|\/)(Makefile|README\.md|clippy\.zip|\.git)(?:$|\/)/;

/** Paths, relative to `dir`, of the files the extension ships. */
function shippedFiles(dir: string, sub = ''): string[] {
  const out: string[] = [];
  for (const entry of readdirSync(join(dir, sub), { withFileTypes: true })) {
    const rel = sub ? `${sub}/${entry.name}` : entry.name;
    if (NOT_SHIPPED.test(rel)) continue;
    if (entry.isDirectory()) out.push(...shippedFiles(dir, rel));
    else if (entry.isFile()) out.push(rel);
  }
  return out;
}

/**
 * Copy the bundled extension into `dest` unless every shipped file there already
 * matches it byte for byte. Compares contents, not version-name: 0.4.0 changed
 * extension.js without bumping it, and the stale copy never sent ClipboardChanged.
 */
export function syncExtensionFiles(src: string, dest: string): 'installed' | 'updated' | 'current' {
  const had = existsSync(join(dest, 'metadata.json'));
  const same =
    had &&
    shippedFiles(src).every((rel) => {
      try {
        return readFileSync(join(src, rel)).equals(readFileSync(join(dest, rel)));
      } catch {
        return false;
      }
    });
  if (same) return 'current';
  cpSync(src, dest, { recursive: true, filter: (s) => !NOT_SHIPPED.test(s) });
  return had ? 'updated' : 'installed';
}

/** Copy the bundled extension into ~/.local/share/... if missing/outdated. Returns true if present after. */
function installFiles(): boolean {
  const src = bundledDir();
  if (!src) {
    console.warn('[gnome-ext] bundled extension not found in any candidate path');
    return false;
  }
  const dest = join(homedir(), '.local', 'share', 'gnome-shell', 'extensions', UUID);
  const result = syncExtensionFiles(src, dest);
  if (result !== 'current') console.log(`[gnome-ext] ${result} extension from`, src, '→', dest);
  if (result === 'updated') notifyRelogin();
  return existsSync(join(dest, 'metadata.json'));
}

async function getState(iface: dbus.ClientInterface): Promise<number | null> {
  try {
    const info = (await iface.GetExtensionInfo(UUID)) as Record<string, { value?: unknown }>;
    if (!info || Object.keys(info).length === 0) return null; // shell doesn't know it yet
    const st = info.state;
    const v = st && typeof st === 'object' && 'value' in st ? st.value : st;
    return v == null ? null : Number(v);
  } catch {
    return null;
  }
}

function notifyEnable(): void {
  try {
    new Notification({
      title: 'Enable the Clippy GNOME extension',
      body: 'Open Extension Manager and turn on “Clippy” for the tray icon and app-aware capture — no logout needed.',
    }).show();
  } catch {}
}

// The Shell keeps running an enabled extension's old code until the next login.
function notifyRelogin(): void {
  try {
    new Notification({
      title: 'Log out and back in to finish updating Clippy',
      body: 'Clippy’s GNOME extension was updated; GNOME loads the new version at your next login.',
    }).show();
  } catch {}
}

export async function ensureGnomeExtension(): Promise<void> {
  // GNOME-only feature.
  if (!(process.env.XDG_CURRENT_DESKTOP || '').toUpperCase().includes('GNOME')) return;

  let present = false;
  try {
    present = installFiles();
  } catch (e) {
    console.warn('[gnome-ext] copy failed', e);
  }
  if (!present) return;

  let iface: dbus.ClientInterface;
  try {
    const obj = await sessionBus().getProxyObject('org.gnome.Shell', '/org/gnome/Shell');
    iface = obj.getInterface('org.gnome.Shell.Extensions');
  } catch {
    notifyEnable(); // no Shell D-Bus (unusual) → let the user enable it manually
    return;
  }

  // Wait for the shell's file-monitor to register the freshly-copied dir, then enable.
  for (let i = 0; i < 10; i++) {
    const st = await getState(iface);
    if (st === ENABLED) return; // already on
    if (st !== null) {
      try {
        await iface.EnableExtension(UUID);
      } catch {}
      if ((await getState(iface)) === ENABLED) return;
      break;
    }
    await new Promise((r) => setTimeout(r, 500));
  }
  notifyEnable();
}
