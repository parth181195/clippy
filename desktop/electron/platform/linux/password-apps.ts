import { readdirSync, readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

// Installed password managers / authenticators, found via their .desktop
// entries. The app id is the desktop id without ".desktop" — the same string
// the GNOME extension reports as the focused app, which is what exclusions
// match against.

const KNOWN = /keepass|bitwarden|1password|proton[.-]?pass|me\.proton\.pass|enpass|keeper|dashlane|lastpass|nordpass|passbolt|roboform|seahorse|gnome\.secrets|authenticator|ente[._-]?auth|io\.ente\.auth|aegis|otpclient|yubico|keyguard/i;

const DIRS = [
  '/usr/share/applications',
  '/usr/local/share/applications',
  '/var/lib/flatpak/exports/share/applications',
  '/var/lib/snapd/desktop/applications',
  join(homedir(), '.local/share/applications'),
  join(homedir(), '.local/share/flatpak/exports/share/applications'),
];

export function detectPasswordApps(): Array<{ appId: string; name: string }> {
  const found = new Map<string, string>();
  for (const dir of DIRS) {
    let files: string[];
    try { files = readdirSync(dir); } catch { continue; }
    for (const f of files) {
      if (!f.endsWith('.desktop') || !KNOWN.test(f)) continue;
      const appId = f.slice(0, -'.desktop'.length);
      if (found.has(appId)) continue;
      let name = appId;
      try {
        const text = readFileSync(join(dir, f), 'utf8');
        if (/^NoDisplay=true/m.test(text) && !/^Exec=/m.test(text)) continue;
        name = /^Name=(.+)$/m.exec(text)?.[1]?.trim() || appId;
      } catch {}
      found.set(appId, name);
    }
  }
  return [...found].map(([appId, name]) => ({ appId, name }));
}
