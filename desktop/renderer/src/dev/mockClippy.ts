// Dev-only stand-in for the preload `window.clippy` API, so the renderer can
// run in a plain browser (`npm run dev` → http://localhost:5174) for design
// work and screenshots without touching the real DB, hotkeys or sync server.
// Loaded from main.tsx only when import.meta.env.DEV and no preload exists.
//
// Query params: ?theme=oled|dark|light  &accent=%23ECECF1  &layout=cards|spotlight|sectioned|mosaic
//               &conn=connected|disconnected|unpaired|connecting  &incognito=1  &empty=1

import {
  DEFAULT_SETTINGS,
  type ClipCounts,
  type ClipDto,
  type ConnStatus,
  type ContentType,
  type IncognitoState,
  type Settings,
} from '../../../electron/ipc-types';
import type { ClippyApi } from '../clippy.d';

const q = new URLSearchParams(location.search);
const now = Date.now();
const min = 60_000;

let nextId = 1;
const clip = (contentType: ContentType, preview: string, sourceApp: string | null, agoMs: number, extra: Partial<ClipDto> = {}): ClipDto => ({
  id: nextId,
  contentType,
  mime: contentType === 'image' ? 'image/png' : 'text/plain',
  hash: `h${nextId++}`,
  preview,
  sourceApp,
  isFavorite: false,
  isPinned: false,
  createdAt: now - agoMs,
  byteSize: new TextEncoder().encode(preview).length,
  linkTitle: null,
  hasFavicon: false,
  ...extra,
});

let clips: ClipDto[] = q.get('empty') ? [] : [
  clip('link', 'https://vercel.com/blog/building-an-interactive-3d-event-badge-with-react-three-fiber', 'google-chrome', 5_000, { isPinned: true, isFavorite: true, linkTitle: 'Building an interactive 3D event badge with React Three Fiber' }),
  clip('image', 'Image 214533 bytes', 'org.gnome.Screenshot', 7 * min, { byteSize: 214_533 }),
  clip('image', 'Image 1830211 bytes', 'google-chrome', 13 * min, { byteSize: 1_830_211 }),
  clip('code', 'cargo build --release\n./target/release/clippy --daemon\njournalctl --user -u clippy -f', 'com.mitchellh.ghostty', 26 * min),
  clip('link', 'https://github.com/parth181195/clippy', 'com.mitchellh.ghostty', 61 * min, { linkTitle: 'parth181195/clippy — LAN-only clipboard manager' }),
  clip('text', 'Live: https://clippy.parthjansari.dev\nDownloads: https://github.com/parth181195/clippy/releases', 'com.mitchellh.ghostty', 62 * min),
  clip('color', '#E95678', 'figma', 63 * min),
  clip('text', 'Electron, React, TypeScript, SQLite (desktop) · Flutter/Dart (Android) · GJS GNOME Shell extension + D-Bus · WebSocket + mDNS, libsodium encryption', 'slack', 64 * min, { isFavorite: true }),
  clip('emoji', '🫠', 'slack', 2 * 60 * min),
  clip('file', 'gcm-linux_amd64.2.4.1.deb', 'org.gnome.Nautilus', 2 * 60 * min + 1, { mime: 'application/vnd.debian.binary-package', byteSize: 4_812_000 }),
  clip('code', 'export async function syncClip(c: Clip) {\n  const box = await seal(c, peerKey);\n  return ws.send(box);\n}', 'code', 3 * 60 * min),
  clip('link', 'https://docs.google.com/forms/d/e/1FAIpQLScrkFf572s/viewform', 'google-chrome', 3 * 60 * min + 1, { linkTitle: 'Clippy beta feedback form' }),
  clip('text', 'parth@parth-ubuntu:~/projects$ ls\nIMG_20210303_183616__01.jpg  gcm-linux_amd64.2.4.1.deb', 'org.gnome.Terminal', 4 * 60 * min),
  clip('color', '#5BC0BE', 'figma', 5 * 60 * min),
];

let settings: Settings = {
  ...DEFAULT_SETTINGS,
  theme: q.get('theme') ?? 'oled',
  accent: q.get('accent') ?? '#ECECF1',
  layout: q.get('layout') ?? 'cards',
};

const connState = (q.get('conn') ?? 'connected') as ConnStatus['state'];
let conn: ConnStatus = {
  state: connState,
  deviceName: connState === 'unpaired' ? null : 'Pixel 8',
  lastSyncAt: connState === 'connected' ? now - 2_000 : now - 3 * 60 * min,
};
let incognito: IncognitoState = q.get('incognito') ? { on: true, endsAt: now + 12 * min + 4_000 } : { on: false, endsAt: null };

const listeners = { clipNew: new Set<(id: number) => void>(), incog: new Set<(on: boolean) => void>(), conn: new Set<(s: ConnStatus) => void>() };
const sorted = (cs: ClipDto[]) =>
  [...cs].sort((a, b) => Number(b.isPinned) - Number(a.isPinned) || Number(b.isFavorite) - Number(a.isFavorite) || b.createdAt - a.createdAt);
const enc = new TextEncoder();
const noop = async () => {};

// Generated stand-ins for real screenshots: a tall phone capture and a wide web page.
async function fakeShot(kind: 'phone' | 'web'): Promise<Uint8Array> {
  const [w, h] = kind === 'phone' ? [1080, 2400] : [2560, 1440];
  const cv = document.createElement('canvas');
  cv.width = w; cv.height = h;
  const g = cv.getContext('2d')!;
  if (kind === 'phone') {
    g.fillStyle = '#111216'; g.fillRect(0, 0, w, h);
    g.fillStyle = '#ffffffcc'; g.fillRect(90, 260, 700, 70);
    ['#E95678', '#7C7CFF', '#5BC0BE', '#C792EA', '#FFCB6B', '#7CE8B5'].forEach((c, i) => {
      g.fillStyle = c; g.beginPath(); g.roundRect(90, 460 + i * 260, 150, 150, 40); g.fill();
      g.fillStyle = '#ffffff30'; g.fillRect(300, 515 + i * 260, 640, 40);
    });
  } else {
    g.fillStyle = '#FAFAFC'; g.fillRect(0, 0, w, h);
    g.fillStyle = '#6D5DF5'; g.fillRect(200, 140, w - 400, 40);
    g.fillStyle = '#16161F'; g.font = 'bold 120px sans-serif'; g.fillText('Roda 2026 — Project brief', 200, 380);
    g.fillStyle = '#16161F22'; g.fillRect(200, 470, 1600, 34); g.fillRect(200, 540, 1280, 34);
    g.fillStyle = '#6D5DF522'; g.fillRect(200, 640, 1040, 420);
    g.fillStyle = '#16161F10'; g.fillRect(1320, 640, 1040, 420);
  }
  const blob = await new Promise<Blob>((r) => cv.toBlob((b) => r(b!), 'image/png'));
  return new Uint8Array(await blob.arrayBuffer());
}
const shots = new Map<number, Promise<Uint8Array>>();

const mock: ClippyApi = {
  listClips: async (args = {}) => sorted(clips.filter((c) =>
    (!args.search || c.preview.toLowerCase().includes(args.search.toLowerCase())) &&
    (!args.contentTypeFilter || c.contentType === args.contentTypeFilter) &&
    (!args.favoritesOnly || c.isFavorite))).slice(0, args.limit ?? 500),
  getClipContent: async (id) => enc.encode(clips.find((c) => c.id === id)?.preview ?? ''),
  getThumbnail: async (id) => {
    const c = clips.find((x) => x.id === id);
    if (c?.contentType !== 'image') return null;
    if (!shots.has(id)) shots.set(id, fakeShot(c.sourceApp?.includes('Screenshot') ? 'phone' : 'web'));
    return shots.get(id)!;
  },
  toggleFavorite: async (id) => { clips = clips.map((c) => (c.id === id ? { ...c, isFavorite: !c.isFavorite } : c)); return true; },
  togglePin: async (id) => { clips = clips.map((c) => (c.id === id ? { ...c, isPinned: !c.isPinned } : c)); return true; },
  deleteClip: async (id) => { clips = clips.filter((c) => c.id !== id); },
  saveEditedClip: async (originalId, newContent) => {
    const orig = clips.find((c) => c.id === originalId);
    const c = clip(orig?.contentType ?? 'text', newContent, orig?.sourceApp ?? null, 0);
    clips = [c, ...clips];
    return c.id;
  },
  pasteById: noop,
  pasteManyById: noop,
  loadSettings: async () => settings,
  saveSettings: async (s) => { settings = s; },
  hidePanel: noop,
  showPanel: noop,
  togglePanel: noop,
  pairingBegin: async () => ({ qrSvg: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="10" height="10" fill="#fff"/></svg>', shortCode: '482913' }),
  pairingCancel: noop,
  pairingState: async () => conn,
  unpair: async () => { conn = { state: 'unpaired', deviceName: null, lastSyncAt: null }; listeners.conn.forEach((f) => f(conn)); },
  onClipNew: (cb) => { listeners.clipNew.add(cb); return () => listeners.clipNew.delete(cb); },
  onIncognitoChanged: (cb) => { listeners.incog.add(cb); return () => listeners.incog.delete(cb); },
  onConnState: (cb) => { listeners.conn.add(cb); return () => listeners.conn.delete(cb); },
  onTransferProgress: () => () => {},
  sendClipToPeer: async () => 'mock-transfer',
  sendClipToDevice: noop,
  listSyncDevices: async () => (conn.state === 'unpaired' ? [] : [
    { deviceId: 'pixel', name: 'Pixel 8', isPrimary: true, isRevoked: false, isConnected: conn.state === 'connected', lastSeen: now - 3 * 60 * min },
  ]),
  exclusionsList: async () => ['org.keepassxc.KeePassXC', 'com.bitwarden.desktop', '1password', 'org.gnome.seahorse.Application'],
  exclusionsAdd: noop,
  exclusionsRemove: noop,
  actionsList: async () => [],
  actionRun: async () => ({ ok: true }),
  actionAdd: noop,
  actionRemove: noop,
  pickColor: async () => null,
  copyText: noop,
  syncTheme: noop,
  clipCounts: async (): Promise<ClipCounts> => {
    const byType: ClipCounts['byType'] = {};
    for (const c of clips) byType[c.contentType] = (byType[c.contentType] ?? 0) + 1;
    return { all: clips.length, favorites: clips.filter((c) => c.isFavorite).length, byType };
  },
  incognitoState: async () => incognito,
  getFavicon: async () => null,
  openExternal: async () => true,
  onClipUpdated: () => () => {},
  toggleIncognito: async () => {
    incognito = incognito.on ? { on: false, endsAt: null } : { on: true, endsAt: Date.now() + 5 * min };
    listeners.incog.forEach((f) => f(incognito.on));
    return incognito;
  },
};

window.clippy = mock;
