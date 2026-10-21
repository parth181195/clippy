import { create } from 'zustand';
import type { ClipCounts, ClipDto, CodeDto, CodeNow, Settings } from '../../../electron/ipc-types';
import '../clippy.d';

interface ClipsState {
  clips: ClipDto[];
  /** Whole-history counts for the header chips (not affected by the active filter). */
  counts: ClipCounts | null;
  loading: boolean;
  refreshCounts: () => Promise<void>;
  refresh: (search?: string, contentTypeFilter?: string | null, favoritesOnly?: boolean) => Promise<void>;
  toggleFavorite: (id: number) => Promise<void>;
  togglePin: (id: number) => Promise<void>;
  delete: (id: number, force?: boolean) => Promise<void>;
}

export const useClipsStore = create<ClipsState>((set, get) => ({
  clips: [],
  counts: null,
  loading: false,
  refreshCounts: async () => {
    try { set({ counts: await window.clippy.clipCounts() }); } catch {}
  },
  refresh: async (search, contentTypeFilter, favoritesOnly = false) => {
    set({ loading: true });
    try {
      const clips = await window.clippy.listClips({
        search: search || null,
        contentTypeFilter: contentTypeFilter ?? null,
        favoritesOnly,
      });
      set({ clips });
      void get().refreshCounts();
    } finally {
      set({ loading: false });
    }
  },
  toggleFavorite: async (id) => {
    await window.clippy.toggleFavorite(id);
    set({
      clips: get().clips.map((c) => (c.id === id ? { ...c, isFavorite: !c.isFavorite } : c)),
    });
    void get().refreshCounts();
  },
  togglePin: async (id) => {
    await window.clippy.togglePin(id);
    const next = get().clips.map((c) => (c.id === id ? { ...c, isPinned: !c.isPinned } : c));
    next.sort(
      (a, b) =>
        Number(b.isPinned) - Number(a.isPinned) ||
        Number(b.isFavorite) - Number(a.isFavorite) ||
        b.createdAt - a.createdAt
    );
    set({ clips: next });
  },
  delete: async (id, force = false) => {
    await window.clippy.deleteClip(id, force);
    set({ clips: get().clips.filter((c) => c.id !== id) });
    void get().refreshCounts();
  },
}));

interface SettingsState {
  s: Settings | null;
  load: () => Promise<void>;
  save: (patch: Partial<Settings>) => Promise<void>;
}

export const useSettingsStore = create<SettingsState>((set, get) => ({
  s: null,
  load: async () => {
    const s = await window.clippy.loadSettings();
    applyTheme(s);
    set({ s });
  },
  save: async (patch) => {
    const cur = get().s;
    if (!cur) return;
    const next = { ...cur, ...patch };
    await window.clippy.saveSettings(next);
    applyTheme(next);
    set({ s: next });
  },
}));

/** Relative luminance (0–1) of a #rrggbb colour; null if unparseable. */
function luminance(hex: string): number | null {
  const m = /^#?([0-9a-f]{6})$/i.exec(hex.trim());
  if (!m) return null;
  const [r, g, b] = [0, 2, 4].map((i) => parseInt(m[1].slice(i, i + 2), 16) / 255);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function applyTheme(s: Settings): void {
  const theme =
    s.theme === 'auto'
      ? window.matchMedia('(prefers-color-scheme: dark)').matches
        ? 'dark'
        : 'light'
      : s.theme;
  const root = document.documentElement;
  root.dataset.theme = theme;
  root.style.setProperty('--cm-accent', s.accent);
  // Accent-derived inks (v0.4 DS): when the accent is too close to the
  // background (Bone on light), focus rings / selection borders / active
  // icons fall back to text ink; text on an accent fill flips dark on light
  // accents.
  const css = getComputedStyle(root);
  const bg = css.getPropertyValue('--cm-bg').trim();
  const text = css.getPropertyValue('--cm-text').trim();
  const la = luminance(s.accent);
  const lb = luminance(bg);
  root.style.setProperty('--cm-acc-ink', la != null && lb != null && Math.abs(la - lb) < 0.3 ? text : s.accent);
  root.style.setProperty('--cm-on-acc', la != null && la > 0.6 ? '#16161F' : '#FFFFFF');
  // Push the resolved theme + accent to the paired phone so it matches.
  window.clippy.syncTheme?.(theme, s.accent).catch(() => {});
}

interface FilterState {
  search: string;
  type: string | null;
  favoritesOnly: boolean;
  setSearch: (v: string) => void;
  setType: (v: string | null) => void;
  setFavoritesOnly: (v: boolean) => void;
  cycleType: () => void;
  cycleTypeReverse: () => void;
}

const TYPE_ORDER: (string | null)[] = [null, 'text', 'image', 'link', 'code', 'color', 'emoji', 'file'];

export const useFilterStore = create<FilterState>((set, get) => ({
  search: '',
  type: null,
  favoritesOnly: false,
  setSearch: (v) => set({ search: v }),
  setType: (v) => set({ type: v }),
  setFavoritesOnly: (v) => set({ favoritesOnly: v }),
  cycleType: () => {
    const i = TYPE_ORDER.indexOf(get().type);
    set({ type: TYPE_ORDER[(i + 1) % TYPE_ORDER.length] });
  },
  cycleTypeReverse: () => {
    const i = TYPE_ORDER.indexOf(get().type);
    set({ type: TYPE_ORDER[(i - 1 + TYPE_ORDER.length) % TYPE_ORDER.length] });
  },
}));

interface SelectionState {
  hash: string | null;
  setByHash: (h: string | null) => void;
}

export const useSelectionStore = create<SelectionState>((set) => ({
  hash: null,
  setByHash: (h) => set({ hash: h }),
}));

// ── Two-factor codes ──

interface CodesState {
  codes: CodeDto[];
  /** Current codes by id, refreshed once a second while the Codes view is open. */
  now: Record<number, CodeNow>;
  loaded: boolean;
  /** GNOME reports screen sharing → codes are masked regardless of the setting. */
  sharing: boolean;
  load: () => Promise<void>;
  tick: () => Promise<void>;
  setSharing: (on: boolean) => void;
}

export const useCodesStore = create<CodesState>((set) => ({
  codes: [],
  now: {},
  loaded: false,
  sharing: false,
  load: async () => {
    try { set({ codes: await window.clippy.codesList(), loaded: true }); } catch { set({ loaded: true }); }
  },
  tick: async () => {
    try {
      const list = await window.clippy.codesNow();
      set({ now: Object.fromEntries(list.map((c) => [c.id, c])) });
    } catch {}
  },
  setSharing: (on) => set({ sharing: on }),
}));
