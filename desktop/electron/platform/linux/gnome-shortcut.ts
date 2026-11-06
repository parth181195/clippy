import { execFileSync } from 'node:child_process';
import { appendFileSync } from 'node:fs';
import { join } from 'node:path';
import { app } from 'electron';

/**
 * Register Clippy hotkeys as GNOME *custom* keyboard shortcuts that call
 * `io.clippy.App` D-Bus methods. This is the only reliable global-hotkey path
 * on GNOME Wayland for non-extension apps — Mutter's portal-based shortcuts
 * API silently fails. Same effective wiring as Pano (which registers via
 * shell-internal addKeybinding), just routed through gdbus.
 */

const BASE = '/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/clippy-';
const SCHEMA_PARENT = 'org.gnome.settings-daemon.plugins.media-keys';
const SCHEMA_CUSTOM = 'org.gnome.settings-daemon.plugins.media-keys.custom-keybinding';

export type ShortcutAction = 'toggle' | 'paste-last' | 'toggle-incognito' | 'pick-color' | 'codes';

const ACTION_TO_DBUS: Record<ShortcutAction, string> = {
  'toggle': 'TogglePanel',
  'paste-last': 'PasteLast',
  'toggle-incognito': 'ToggleIncognito',
  'pick-color': 'PickColor',
  'codes': 'OpenCodes',
};
const ALL_ACTIONS = Object.keys(ACTION_TO_DBUS) as ShortcutAction[];

function pathFor(action: ShortcutAction): string {
  return `${BASE}${action}/`;
}

function log(msg: string) {
  try {
    appendFileSync(
      join(app.getPath('userData'), 'clippy', 'dbus.log'),
      `[${new Date().toISOString()}] [gnome-shortcut] ${msg}\n`
    );
  } catch {}
  console.log('[gnome-shortcut]', msg);
}

function gsettings(...args: string[]): string {
  return execFileSync('gsettings', args, { encoding: 'utf8' }).trim();
}

/** "Ctrl+Alt+Shift+V" → "<Control><Alt><Shift>v" */
function toGnomeBinding(accel: string): string {
  return accel
    .split('+')
    .map((p) => {
      const s = p.trim();
      if (/^(ctrl|control)$/i.test(s)) return '<Control>';
      if (/^(alt|option)$/i.test(s)) return '<Alt>';
      if (/^(shift)$/i.test(s)) return '<Shift>';
      if (/^(super|meta|cmd|command)$/i.test(s)) return '<Super>';
      return s.toLowerCase();
    })
    .join('');
}

function currentList(): string[] {
  try {
    const raw = gsettings('get', SCHEMA_PARENT, 'custom-keybindings');
    const m = raw.match(/'([^']+)'/g);
    return m ? m.map((s) => s.slice(1, -1)) : [];
  } catch { return []; }
}

function setList(paths: string[]): void {
  const arrStr = paths.length === 0 ? '@as []' : '[' + paths.map((p) => `'${p}'`).join(', ') + ']';
  gsettings('set', SCHEMA_PARENT, 'custom-keybindings', arrStr);
}

export function installShortcut(action: ShortcutAction, accel: string): boolean {
  try {
    const path = pathFor(action);
    const list = currentList();
    if (!list.includes(path)) {
      list.push(path);
      setList(list);
    }
    const dbusMethod = ACTION_TO_DBUS[action];
    const call = `gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method io.clippy.App.${dbusMethod}`;
    // Toggle doubles as "start Clippy": if nothing owns io.clippy.App (crashed
    // or never started) launch it — a fresh instance opens with the panel up.
    // gsd-media-keys spawns without a shell, hence the sh -c.
    const command = action === 'toggle' ? `sh -c '${call} >/dev/null 2>&1 || gtk-launch clippy'` : call;
    gsettings('set', `${SCHEMA_CUSTOM}:${path}`, 'name', `Clippy: ${action}`);
    gsettings('set', `${SCHEMA_CUSTOM}:${path}`, 'command', command);
    gsettings('set', `${SCHEMA_CUSTOM}:${path}`, 'binding', toGnomeBinding(accel));
    log(`${action} → ${accel} (${toGnomeBinding(accel)}) → io.clippy.App.${dbusMethod}`);
    return true;
  } catch (e) {
    log(`install ${action} failed: ${(e as Error).message}`);
    return false;
  }
}

export function installAll(opts: {
  panel: string;
  pasteLast: string;
  incognito: string;
  pickColor?: string;
  codes?: string;
}): void {
  const purged = purgeLegacy();
  installShortcut('toggle', opts.panel);
  installShortcut('paste-last', opts.pasteLast);
  installShortcut('toggle-incognito', opts.incognito);
  // Optional chords: an empty value removes the binding.
  for (const [action, accel] of [['pick-color', opts.pickColor], ['codes', opts.codes]] as const) {
    if (accel) installShortcut(action, accel);
    else removeShortcut(action);
  }
  if (purged) {
    rearm({
      'toggle': opts.panel,
      'paste-last': opts.pasteLast,
      'toggle-incognito': opts.incognito,
      'pick-color': opts.pickColor,
      'codes': opts.codes,
    });
  }
}

/** Long enough for gsd-media-keys to act on the blank before the restore. */
const REARM_DELAY_MS = 500;

/**
 * gsd-media-keys grabs each custom shortcut when it starts (at login) and
 * never retries one that failed. A legacy entry holding the same chord makes
 * ours fail; purgeLegacy() then frees the chord, but nothing grabs it again,
 * and rewriting an identical binding emits no change, so the hotkey stays
 * dead until the next login. Blank our bindings, then restore them once gsd
 * has seen the blank, so it ungrabs and grabs afresh.
 */
function rearm(chords: Partial<Record<ShortcutAction, string>>): void {
  const live = (Object.entries(chords) as Array<[ShortcutAction, string | undefined]>)
    .filter((e): e is [ShortcutAction, string] => !!e[1]);
  const setBinding = (action: ShortcutAction, value: string) =>
    gsettings('set', `${SCHEMA_CUSTOM}:${pathFor(action)}`, 'binding', value);
  try {
    for (const [action] of live) setBinding(action, '');
  } catch {}
  setTimeout(() => {
    try {
      for (const [action, accel] of live) setBinding(action, toGnomeBinding(accel));
      log(`re-armed ${live.map(([a]) => a).join(', ')} after removing legacy bindings`);
    } catch (e) {
      log(`re-arm failed: ${(e as Error).message}`);
    }
  }, REARM_DELAY_MS);
}

/** Clippy-owned custom keybinding paths (current or from older versions). */
const isOurs = (path: string) => path.includes('/custom-keybindings/clippy');

/**
 * Older builds registered under …/custom-keybindings/clippy/ and clippy-toggle/;
 * left in place they bind the same chord twice and gsd-media-keys logs
 * "Failed to grab accelerator" at every login.
 */
function purgeLegacy(): boolean {
  try {
    const current = ALL_ACTIONS.map(pathFor);
    const list = currentList();
    const kept = list.filter((p) => !isOurs(p) || current.includes(p));
    if (kept.length !== list.length) {
      setList(kept);
      log(`removed legacy bindings: ${list.filter((p) => !kept.includes(p)).join(', ')}`);
      return true;
    }
  } catch {}
  return false;
}

function removeShortcut(action: ShortcutAction): void {
  try {
    const path = pathFor(action);
    const list = currentList();
    if (list.includes(path)) setList(list.filter((p) => p !== path));
  } catch {}
}

export function uninstallAll(): void {
  try {
    const ours = ALL_ACTIONS.map(pathFor);
    const remaining = currentList().filter((p) => !ours.includes(p));
    setList(remaining);
    log('uninstalled all');
  } catch {}
}

// Shell / WM schemas whose bindings a Clippy chord could shadow.
const CONFLICT_SCHEMAS: Array<[string, string]> = [
  ['org.gnome.desktop.wm.keybindings', 'GNOME'],
  ['org.gnome.shell.keybindings', 'GNOME Shell'],
  ['org.gnome.mutter.keybindings', 'GNOME'],
  ['org.gnome.settings-daemon.plugins.media-keys', 'GNOME'],
];

const human = (key: string) => key.replace(/-/g, ' ').replace(/^./, (c) => c.toUpperCase());

/** "<Primary><Alt>t" / "<Alt><Control>T" → "alt+control+t" (order- and alias-insensitive). */
function normBinding(b: string): string {
  const mods = new Set<string>();
  const key = b.replace(/<([^>]+)>/g, (_, m: string) => {
    const k = m.toLowerCase();
    mods.add(k === 'primary' || k === 'ctrl' ? 'control' : k === 'meta' ? 'super' : k);
    return '';
  }).trim().toLowerCase();
  return [...[...mods].sort(), key].join('+');
}

/**
 * Name of an existing GNOME binding that already uses `accel` — e.g.
 * "GNOME Shell: Toggle message tray". Our own custom keybindings are ignored.
 */
export function findConflict(accel: string): string | null {
  const want = normBinding(toGnomeBinding(accel));
  for (const [schema, label] of CONFLICT_SCHEMAS) {
    try {
      for (const line of gsettings('list-recursively', schema).split('\n')) {
        const m = /^\S+\s+(\S+)\s+(.*)$/.exec(line);
        if (!m) continue;
        const bindings = (m[2].match(/'([^']*)'/g) ?? []).map((b) => normBinding(b.slice(1, -1)));
        if (bindings.includes(want)) return `${label}: ${human(m[1])}`;
      }
    } catch {} // schema not installed on this GNOME version
  }
  try {
    for (const path of currentList()) {
      if (isOurs(path)) continue;
      const binding = gsettings('get', `${SCHEMA_CUSTOM}:${path}`, 'binding').replace(/^'|'$/g, '');
      if (normBinding(binding) === want) {
        return `Custom shortcut “${gsettings('get', `${SCHEMA_CUSTOM}:${path}`, 'name').replace(/^'|'$/g, '')}”`;
      }
    }
  } catch {}
  return null;
}
