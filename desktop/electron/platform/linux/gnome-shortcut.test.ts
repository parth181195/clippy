import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

// An in-memory gsettings, recording every write to a custom binding.
const store = new Map<string, string>();
const bindingWrites: Array<[string, string]> = [];
const PARENT = 'org.gnome.settings-daemon.plugins.media-keys';
const DIR = '/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/';

vi.mock('electron', () => ({ app: { getPath: () => '/nonexistent' } }));
vi.mock('node:child_process', () => ({
  execFileSync: (_cmd: string, args: string[]) => {
    const [verb, schema, key, value] = args;
    const id = `${schema}|${key}`;
    if (verb === 'get') return store.get(id) ?? (key === 'custom-keybindings' ? '@as []' : "''");
    if (verb === 'set') {
      store.set(id, value);
      if (key === 'binding') bindingWrites.push([schema.split(':')[1], value]);
      return '';
    }
    if (verb === 'list-recursively') return '';
    throw new Error(`unexpected gsettings ${args.join(' ')}`);
  },
}));

const { installAll } = await import('./gnome-shortcut');

const opts = { panel: 'Ctrl+Alt+Shift+V', pasteLast: 'Ctrl+Alt+V', incognito: 'Ctrl+Shift+I' };
const CHORD = '<Control><Alt><Shift>v';
const TOGGLE = `${DIR}clippy-toggle/`;
const writesTo = (path: string) => bindingWrites.filter(([p]) => p === path).map(([, v]) => v);

describe('installAll', () => {
  beforeEach(() => {
    store.clear();
    bindingWrites.length = 0;
    vi.useFakeTimers();
  });
  afterEach(() => vi.useRealTimers());

  // 2026-11-06: an old …/custom-keybindings/clippy/ entry held the same chord,
  // so gsd-media-keys failed to grab clippy-toggle at login. Purging the legacy
  // entry freed the chord, but gsd never retries a failed grab and rewriting an
  // identical value emits no change: the hotkey stayed dead all session.
  it('re-arms its bindings after removing a legacy entry that held the same chord', () => {
    store.set(`${PARENT}|custom-keybindings`, `['${DIR}clippy/', '${TOGGLE}', '${DIR}other/']`);
    store.set(`${PARENT}.custom-keybinding:${TOGGLE}|binding`, CHORD);

    installAll(opts);
    expect(store.get(`${PARENT}|custom-keybindings`)).not.toContain(`${DIR}clippy/`);
    expect(store.get(`${PARENT}|custom-keybindings`)).toContain(`${DIR}other/`);
    expect(writesTo(TOGGLE).at(-1)).toBe('');

    vi.runAllTimers();
    const writes = writesTo(TOGGLE);
    expect(writes.slice(-2)).toEqual(['', CHORD]);
    expect(store.get(`${PARENT}.custom-keybinding:${TOGGLE}|binding`)).toBe(CHORD);
  });

  it('leaves the bindings alone when there was nothing legacy to remove', () => {
    store.set(`${PARENT}|custom-keybindings`, `['${TOGGLE}']`);
    installAll(opts);
    vi.runAllTimers();
    expect(writesTo(TOGGLE)).toEqual([CHORD]);
  });
});
