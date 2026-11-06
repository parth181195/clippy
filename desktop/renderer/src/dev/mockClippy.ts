// Dev-only stand-in for the preload `window.clippy` API, so the renderer can
// run in a plain browser (`npm run dev` → http://localhost:5174) for design
// work and screenshots without touching the real DB, hotkeys or sync server.
// Loaded from main.tsx only when import.meta.env.DEV and no preload exists.
//
// Query params: ?theme=oled|dark|light  &accent=%23ECECF1  &layout=cards|spotlight|sectioned|mosaic
//               &conn=connected|disconnected|unpaired|connecting  &incognito=1  &empty=1  &codes=0  &sharing=1
//               &position=bottom|top|left|right  &transfer=1  &pairExpired=1

import {
  DEFAULT_SETTINGS,
  type ClipCounts,
  type ClipDto,
  type CodeDto,
  type CodeNow,
  type ImportParseResult,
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
  panelPosition: q.get('position') ?? 'bottom',
};

const connState = (q.get('conn') ?? 'connected') as ConnStatus['state'];
let conn: ConnStatus = {
  state: connState,
  deviceName: connState === 'unpaired' ? null : 'Pixel 8',
  lastSyncAt: connState === 'connected' ? now - 2_000 : now - 3 * 60 * min,
};
let incognito: IncognitoState = q.get('incognito') ? { on: true, endsAt: now + 12 * min + 4_000 } : { on: false, endsAt: null };

// ── 2FA mock: deterministic pseudo-codes from (id, time step) ──
const mkCode = (id: number, issuer: string, account: string, extra: Partial<CodeDto> = {}): CodeDto => ({
  id, issuer, account, kind: 'totp', algorithm: 'SHA1', digits: 6, period: 30, counter: 0, pinned: false, tags: [], note: null, createdAt: now, ...extra,
});
let codes: CodeDto[] = q.get('codes') === '0' ? [] : [
  mkCode(1, 'GitHub', 'parth181195', { pinned: true, tags: ['work'] }),
  mkCode(2, 'Google', 'parth.jansari@gmail.com', { pinned: true, tags: ['personal'] }),
  mkCode(3, 'Cloudflare', 'ops@clippy.dev', { pinned: true, tags: ['work', 'infra'] }),
  mkCode(4, 'AWS', 'root · clippy-prod', { tags: ['infra'] }),
  mkCode(5, 'Proton', 'parth@proton.me', { tags: ['personal'] }),
  mkCode(6, 'Steam', 'parthj', { kind: 'steam', digits: 5, tags: ['games'] }),
  mkCode(7, 'Yubico demo', 'hotp · counter', { kind: 'hotp', counter: 14 }),
  mkCode(8, 'Discord', 'parth#0420', { tags: ['personal'] }),
];
const fakeDigits = (seed: number, n: number, steam = false) => {
  let x = Math.abs(Math.imul(seed ^ 0x9e3779b9, 2654435761)) >>> 0;
  let out = '';
  for (let i = 0; i < n; i++) { x = Math.imul(x ^ (x >>> 15), 2246822519) >>> 0; out += steam ? '23456789BCDFGHJKMNPQRTVWXY'[x % 26] : String(x % 10); }
  return out;
};
const codeAt = (c: CodeDto, t: number) => fakeDigits(c.id * 7919 + (c.kind === 'hotp' ? c.counter : Math.floor(t / 1000 / c.period)), c.digits, c.kind === 'steam');
const codesNowMock = (): CodeNow[] => {
  const t = Date.now();
  return codes.map((c) => c.kind === 'hotp'
    ? { id: c.id, code: codeAt(c, t), next: null, remaining: 0 }
    : { id: c.id, code: codeAt(c, t), next: codeAt(c, t + c.period * 1000), remaining: c.period - (Math.floor(t / 1000) % c.period) });
};
const IMPORT_ITEMS = ['GitHub', 'Google', 'Cloudflare', 'AWS', 'Proton', 'Steam', 'Yubico demo', 'Notion', 'Figma'];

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
  pairingBegin: async () => ({
    qrSvg: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 25 25"><rect width="25" height="25" fill="#fff"/>' +
      Array.from({ length: 625 }, (_, i) => ((i * 7 + (i / 25 | 0) * 13 + (i % 25) * (i / 25 | 0)) % 5 < 2 ? `<rect x="${i % 25}" y="${i / 25 | 0}" width="1" height="1" fill="#16161F"/>` : '')).join('') + '</svg>',
    shortCode: 'k7qm-2fxa-9wnd-3tpe-hv6r-ycu8-bz4j-ms2k-e5qa-wr7n-dp3x-6tlv-8u',
    expiresAt: Date.now() + (q.get('pairExpired') ? 0 : 60_000),
  }),
  pairingCancel: noop,
  pairingState: async () => conn,
  unpair: async () => { conn = { state: 'unpaired', deviceName: null, lastSyncAt: null }; listeners.conn.forEach((f) => f(conn)); },
  onClipNew: (cb) => { listeners.clipNew.add(cb); return () => listeners.clipNew.delete(cb); },
  onIncognitoChanged: (cb) => { listeners.incog.add(cb); return () => listeners.incog.delete(cb); },
  onConnState: (cb) => { listeners.conn.add(cb); return () => listeners.conn.delete(cb); },
  onTransferProgress: (cb) => {
    if (!q.get('transfer')) return () => {};
    const total = 24_300_000;
    let sent = 0;
    const t = setInterval(() => { sent = Math.min(total * 0.42, sent + 1_700_000); cb({ transferId: 't1', direction: 'out', name: 'staging-dump.sql.gz', kind: 'file', sent, total, done: false }); }, 200);
    return () => clearInterval(t);
  },
  sendClipToPeer: async () => 'mock-transfer',
  sendClipToDevice: noop,
  listSyncDevices: async () => (conn.state === 'unpaired' ? [] : [
    { deviceId: 'pixel', name: 'Pixel 8', isPrimary: true, isRevoked: false, isConnected: conn.state === 'connected', lastSeen: now - 3 * 60 * min, os: 'Android 15', appVersion: '0.4.1' },
    { deviceId: 'tab', name: 'Galaxy Tab S9', isPrimary: false, isRevoked: false, isConnected: false, lastSeen: now - 26 * 60 * min, os: 'Android 14', appVersion: '0.4.0' },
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
  codesList: async () => [...codes].sort((a, b) => Number(b.pinned) - Number(a.pinned)),
  codesNow: async () => codesNowMock(),
  codesStorage: async () => ({ ok: true, backend: 'gnome_libsecret' }),
  codesPaste: async () => ({ ok: true, app: 'firefox', clearsAt: Date.now() + 30_000 }),
  codesCopy: async () => ({ ok: true, app: null, clearsAt: Date.now() + 30_000 }),
  codesHotpNext: async (id) => { codes = codes.map((c) => (c.id === id ? { ...c, counter: c.counter + 1 } : c)); return null; },
  codesAdd: async () => ({ ok: true, id: 99 }),
  codesPreviewUri: async (uri) => /^otpauth:\/\//i.test(uri) && /secret=/i.test(uri)
    ? { ok: true, issuer: /issuer=([^&]+)/i.exec(uri)?.[1] ?? 'GitHub', account: decodeURIComponent(/otpauth:\/\/\w+\/(?:[^:]+:)?([^?]+)/i.exec(uri)?.[1] ?? ''), kind: 'totp', algorithm: 'SHA1', digits: 6, period: 30,
        code: fakeDigits(Math.floor(Date.now() / 30000), 6), remaining: 30 - (Math.floor(Date.now() / 1000) % 30) }
    : { ok: false, error: 'That isn’t an otpauth:// link with a secret.' },
  codesUpdate: async (id, patch) => { codes = codes.map((c) => (c.id === id ? { ...c, ...patch } : c)); },
  codesDelete: async (id) => { codes = codes.filter((c) => c.id !== id); },
  codesReorder: async (ids) => { codes = ids.map((id) => codes.find((c) => c.id === id)!).filter(Boolean); },
  // No native dialog in the browser mock: a throwaway file input stands in.
  codesChooseFile: () => new Promise((resolve) => {
    const input = Object.assign(document.createElement('input'), { type: 'file', accept: '.json,.txt' });
    input.addEventListener('cancel', () => resolve(null));
    input.addEventListener('change', async () => {
      const f = input.files?.[0];
      if (!f) return resolve(null);
      resolve(f.size > 4 * 1024 * 1024
        ? { name: f.name, size: f.size, tooLarge: true, path: f.name }
        : { name: f.name, size: f.size, content: await f.text(), path: f.name });
    });
    input.click();
  }),
  codesImportParse: async ({ content, password }): Promise<ImportParseResult> => {
    if (/auth\.ente\.(io|com)\/share/.test(content)) return { ok: false, error: 'share-link', message: 'Share links carry only temporary codes.' };
    const encrypted = content.includes('encryptedData');
    if (!encrypted && !content.includes('otpauth://')) return { ok: false, error: 'unrecognised', message: 'Not an Ente export.' };
    if (encrypted && !password) return { ok: false, error: 'needs-password', message: 'Encrypted.' };
    if (encrypted) await new Promise((r) => setTimeout(r, 3000));
    if (password === 'wrong') return { ok: false, error: 'wrong-password', message: 'Wrong password.' };
    return {
      ok: true, token: 'mock', encrypted, trashedSkipped: 3, invalidSkipped: 0,
      items: IMPORT_ITEMS.map((iss, i) => ({ key: String(i), issuer: iss, account: `${iss.toLowerCase().replace(/\s/g, '')}@clippy.dev`, kind: iss === 'Steam' ? 'steam' : 'totp', tags: i % 3 ? ['work'] : [], pinned: i < 3, duplicate: i === 1 || i === 4 })),
    };
  },
  codesImportCommit: async (_t, keys) => ({ ok: true, imported: keys.length }),
  codesImportCancel: async () => {},
  codesDeleteImportFile: async () => true,
  pathForFile: () => '/home/parth/Downloads/ente-auth-codes-2026-10-21.json',
  screenSharing: async () => !!q.get('sharing'),
  onScreenSharing: () => () => {},
  onCodesChanged: () => () => {},
  platform: 'linux',
  clearHistory: async () => { const n = clips.filter((c) => !c.isFavorite && !c.isPinned).length; clips = clips.filter((c) => c.isFavorite || c.isPinned); return { deleted: n }; },
  hotkeyConflict: async (accel) => (accel === 'Ctrl+Alt+T' ? 'GNOME: Terminal' : accel === 'Super+L' ? 'GNOME: Screensaver' : null),
  exclusionsDetect: async () => [{ appId: 'me.proton.Pass', name: 'Proton Pass' }, { appId: 'io.enpass.Enpass', name: 'Enpass' }],
  renameDevice: noop,
  unpairDevice: noop,
  appInfo: async () => ({
    version: '0.4.0', electron: '32.3.3', node: '20.18.1', chrome: '128.0', commit: '71871c5', platform: 'linux',
    shellExtension: '0.2.0', gnome: '50.1', dataDir: '/home/parth/.config/clippy/clippy', dbBytes: 87_620_000,
    historyCount: clips.length, codesCount: codes.length, codesBackend: 'gnome_libsecret', phones: [{ name: 'Pixel 8', appVersion: '0.4.0' }],
  }),
  checkUpdate: async (force) => ({ ok: true, current: '0.4.0', latest: '0.4.0', newer: false, url: null, checkedAt: force ? Date.now() : Date.now() - 2 * min }),
  onOpenCodes: () => () => {},
  mergeClips: async (ids) => {
    const text = ids.map((id) => clips.find((c) => c.id === id)?.preview ?? '').join('\n');
    const c = clip('text', text, 'Clippy (merged)', 0);
    clips = [c, ...clips];
    return c.id;
  },
  cancelTransfer: noop,
  openExternal: async () => true,
  onClipUpdated: () => () => {},
  toggleIncognito: async () => {
    incognito = incognito.on ? { on: false, endsAt: null } : { on: true, endsAt: Date.now() + 5 * min };
    listeners.incog.forEach((f) => f(incognito.on));
    return incognito;
  },
};

window.clippy = mock;
