import { app, BrowserWindow, clipboard, dialog, globalShortcut, Tray, Menu, nativeImage } from 'electron';
import { join } from 'node:path';
import { appendFileSync, existsSync } from 'node:fs';
import { Db } from './db';
import { readSettings, registerIpc } from './ipc';
import { DEFAULT_SETTINGS, IPC, type ContentType, type Settings } from './ipc-types';
import { startPolling, type PollHandle } from './clipboard-poll';
import { makeHandler } from './pipeline';
import { Notifier } from './notifications';
import { Incognito } from './incognito';
import { SyncService } from './sync/sync-service';
import { initSentryMain, setReportingEnabled } from './sentry';
import { getDeviceIdentity } from './device-identity';
import { purgeStale as purgeOutboxStale } from './sync/outbox';
import { LinkPreviews } from './link-preview';
import { PAIRING_QR_TTL_MS } from './sync/pairing';
import { CodesService, registerCodesIpc } from './codes';
import { panelDialogOpen, readImportFile, whilePanelDialog } from './panel-dialogs';
import { registerExtrasIpc } from './settings-extras';
import type { CodePasteResult } from './ipc-types';
import { getPlatformAdapter, type SoundPlayer } from './platform';
import { panelBounds, pickDisplay, type Point, type Rect } from './panel-geometry';

const platform = getPlatformAdapter();

// Initialize crash/error reporting as early as possible (gated at runtime by
// the user's `errorReporting` setting once the DB loads).
initSentryMain(true);

let mainWindow: BrowserWindow | null = null;
let tray: Tray | null = null;
let db: Db | null = null;
let incognito: Incognito | null = null;
let sound: SoundPlayer | null = null;
let notifier: Notifier | null = null;
let syncService: SyncService | null = null;
let linkPreviews: LinkPreviews | null = null;
let codes: CodesService | null = null;
let poll: PollHandle | null = null;
/** App that had focus when the panel was summoned — "Pasted into Firefox". */
let appBeforeShow: string | null = null;
/** Last non-Clippy app the GNOME extension reported focused (no subprocess on the hotkey path). */
let lastExternalApp: string | null = null;
/** GNOME reports an active screen cast / remote desktop session (auto-masks codes). */
let screenSharing = false;
/** Settings as last loaded/saved — for hot paths (poll ticks) that shouldn't hit SQLite. */
let liveSettings: Settings = DEFAULT_SETTINGS;
/** Set once hotkey registration is wired (inside whenReady). */
let applyHotkeys: ((s: Settings) => void) | null = null;
/** Set by createWindow: snap the panel to its configured edge. */
let reanchorNow: (() => void) | null = null;
/** Display the panel opens on, chosen at each summon (choosePanelDisplay); null = primary. */
let panelDisplayId: number | null = null;
/** How that display was chosen, for the reanchor log line. */
let panelDisplayWhy = 'src=primary';

const isDev = !app.isPackaged;
const VITE_URL = 'http://localhost:5174';

function loadSettingsFromDb(): Settings {
  // Shared parser — this used to be a second, partial copy that silently
  // ignored auto-sync and link-preview settings (always their defaults).
  const defaults: Settings = {
    ...DEFAULT_SETTINGS,
    hotkeyPanel: platform.defaultHotkeys.panel,
    hotkeyPasteLast: platform.defaultHotkeys.pasteLast,
    hotkeyIncognito: platform.defaultHotkeys.incognito,
  };
  return db ? readSettings(db.raw(), defaults) : defaults;
}


/**
 * The panel's display, measured now: monitor layouts change while Clippy runs,
 * so bounds are never cached. Primary if the chosen display has gone away.
 */
function currentPanelDisplay(): Electron.Display {
  const { screen } = require('electron') as typeof import('electron');
  return screen.getAllDisplays().find((d) => d.id === panelDisplayId) ?? screen.getPrimaryDisplay();
}

/**
 * Choose the display under the pointer. Linux asks the GNOME extension first
 * (XWayland's cursor point is stale over Wayland windows); then Electron's
 * cursor point; then the primary display.
 */
async function choosePanelDisplay(shellTimeoutMs?: number): Promise<void> {
  const { screen } = require('electron') as typeof import('electron');
  let shellMonitor: Rect | null = null;
  let shellError = '';
  if (platform.pointerMonitor) {
    try {
      shellMonitor = await platform.pointerMonitor(shellTimeoutMs);
    } catch (e) {
      shellError = ` shell=${(e as { type?: string }).type ?? (e as Error).message}`;
    }
  }
  let cursor: Point | null = null;
  try { cursor = screen.getCursorScreenPoint(); } catch {}
  const { display, source } = pickDisplay(screen.getAllDisplays(), screen.getPrimaryDisplay(), { shellMonitor, cursor });
  panelDisplayId = display.id;
  const hint = shellMonitor
    ? ` monitor=${shellMonitor.width}x${shellMonitor.height}+${shellMonitor.x}+${shellMonitor.y}`
    : cursor ? ` cursor=${cursor.x},${cursor.y}` : '';
  panelDisplayWhy = `src=${source}${hint}${shellError}`;
}

/**
 * Every way of opening the panel comes through here, so it opens on the
 * monitor the pointer is on, sized to that monitor.
 */
async function showPanel(shellTimeoutMs?: number): Promise<void> {
  try {
    await choosePanelDisplay(shellTimeoutMs);
  } catch (e) {
    console.warn('choosePanelDisplay failed', e);
  }
  if (!mainWindow) createWindow();
  if (!mainWindow) return;
  // Place it before mapping so it never flashes on the old monitor; and show()
  // on an already-visible window fires no 'show', so this is the only reanchor then.
  reanchorNow?.();
  mainWindow.show();
  mainWindow.focus();
}

/** Bring the panel up straight into the Codes view (open-codes hotkey / D-Bus). */
async function openCodesView() {
  appBeforeShow = lastExternalApp;
  await showPanel();
  mainWindow?.webContents.send(IPC.EVT_OPEN_CODES);
}

function createWindow() {
  const settings = loadSettingsFromDb();
  // Full-width strip like Pano (bottom/top), or a 420 px column (left/right),
  // flush against the chosen screen edge.
  const initial = panelBounds(settings.panelPosition, currentPanelDisplay().bounds);
  mainWindow = new BrowserWindow({
    ...initial,
    icon: join(process.cwd(), 'assets', 'icons', 'icon.png'),
    frame: false,
    transparent: settings.windowTransparent,
    backgroundColor: settings.windowTransparent ? '#00000000' : '#0E0E15',
    resizable: false,
    skipTaskbar: false,
    alwaysOnTop: false,
    // Shown by showPanel(), which picks the monitor first.
    show: false,
    webPreferences: {
      preload: join(__dirname, 'preload.js'),
      nodeIntegration: false,
      contextIsolation: true,
      sandbox: false,
    },
  });
  if (isDev) mainWindow.loadURL(VITE_URL);
  else mainWindow.loadFile(join(__dirname, '..', 'dist', 'index.html'));

  const reanchor = () => {
    if (!mainWindow) return;
    try {
      const [actualW, actualH] = mainWindow.getSize();
      const display = currentPanelDisplay();
      const p = panelBounds(liveSettings.panelPosition, display.bounds);
      const targetW = p.width;
      const targetH = p.height;
      // setBounds forces both size + position in one call; setPosition alone
      // sometimes lets the WM keep an oversized width on first show.
      mainWindow.setBounds(p);
      const fs = require('node:fs') as typeof import('node:fs');
      const path = require('node:path') as typeof import('node:path');
      fs.appendFileSync(
        path.join(app.getPath('userData'), 'clippy', 'dbus.log'),
        `[${new Date().toISOString()}] [reanchor] actual=${actualW}x${actualH} target=${targetW}x${targetH} → bounds (${p.x},${p.y}) ${targetW}x${targetH} display=${display.id} ${panelDisplayWhy}\n`
      );
    } catch (e) {
      console.warn('reanchor failed', e);
    }
  };

  reanchorNow = reanchor;
  // Re-apply on ready-to-show in case Wayland positioned it elsewhere first.
  mainWindow.once('ready-to-show', reanchor);
  // Re-anchor every time we show the window so it doesn't drift to wherever
  // the compositor last placed it.
  mainWindow.on('show', reanchor);

  // Pano-style click-outside-to-close: when the window loses focus, hide it.
  // (Implemented via blur event because Electron has no "click outside window"
  // event for a frameless top-level window.)
  // Not while the panel has a native dialog open: the dialog took the focus,
  // and hiding would orphan it (see panel-dialogs.ts).
  mainWindow.on('blur', () => {
    if (mainWindow && mainWindow.isVisible() && !panelDialogOpen()) mainWindow.hide();
  });

  mainWindow.on('closed', () => {
    mainWindow = null;
  });
}

function toggleWindow() {
  if (mainWindow?.isVisible() && mainWindow.isFocused()) {
    mainWindow.hide();
  } else {
    appBeforeShow = lastExternalApp;
    void showPanel();
  }
}

// ── Two-factor codes: paste/copy without ever becoming a clip ──

/** The Ente import file chooser, owned by main so the panel knows it's open. */
async function chooseImportFile() {
  if (!mainWindow || panelDialogOpen()) return null;
  const win = mainWindow;
  return whilePanelDialog(async () => {
    const r = await dialog.showOpenDialog(win, {
      title: 'Choose your Ente Auth export',
      properties: ['openFile'],
      filters: [
        { name: 'Ente Auth export', extensions: ['json', 'txt'] },
        { name: 'All files', extensions: ['*'] },
      ],
    });
    return r.canceled || !r.filePaths[0] ? null : readImportFile(r.filePaths[0]);
  });
}

/** Wipe the clipboard 30 s from now if it still holds `code` (setting-gated). */
function scheduleCodeClear(code: string): number | null {
  if (!loadSettingsFromDb().codesClearClipboard) return null;
  const ms = 30_000;
  setTimeout(() => { if (clipboard.readText() === code) clipboard.clear(); }, ms);
  return Date.now() + ms;
}

async function pasteCode(id: number, shift: boolean): Promise<CodePasteResult> {
  const code = codes?.codeFor(id);
  if (!code) return { ok: false, app: null, clearsAt: null, error: 'Code not found' };
  // Tell the poller first so the write below is never captured or synced.
  poll?.ignoreText(code);
  mainWindow?.hide();
  await new Promise((r) => setTimeout(r, 50));
  await platform.paste(Buffer.from(code, 'utf8'), 'text/plain', shift || shouldForceShiftedPaste());
  return { ok: true, app: appBeforeShow, clearsAt: scheduleCodeClear(code) };
}

function copyCode(id: number): CodePasteResult {
  const code = codes?.codeFor(id);
  if (!code) return { ok: false, app: null, clearsAt: null, error: 'Code not found' };
  poll?.ignoreText(code);
  clipboard.writeText(code);
  return { ok: true, app: null, clearsAt: scheduleCodeClear(code) };
}

function createTray() {
  const iconPath = join(process.cwd(), 'assets', 'icons', 'tray.png');
  const icon = existsSync(iconPath)
    ? nativeImage.createFromPath(iconPath)
    : nativeImage.createEmpty();
  tray = new Tray(icon);
  const menu = Menu.buildFromTemplate([
    {
      label: 'Show panel',
      click: () => { void showPanel(); },
    },
    { label: 'Hide panel', click: () => mainWindow?.hide() },
    { type: 'separator' },
    {
      label: 'Quit Clippy',
      click: () => {
        app.quit();
      },
    },
  ]);
  tray.setToolTip('Clippy');
  tray.setContextMenu(menu);
  tray.on('click', () => toggleWindow());
}

// Known terminal emulator app IDs / window names — we auto-force Ctrl+Shift+V
// when any of these has focus at paste time. Users pressing plain Enter on a
// history row shouldn't have to remember Shift+Enter for terminals.
const TERMINAL_APPS = new Set([
  'org.gnome.terminal',
  'gnome-terminal-server',
  'gnome-terminal',
  'org.gnome.console',
  'kgx', // GNOME Console binary name
  'kitty',
  'alacritty',
  'wezterm',
  'org.wezfurlong.wezterm',
  'terminator',
  'tilix',
  'com.gexperts.tilix',
  'konsole',
  'org.kde.konsole',
  'xterm',
  'urxvt',
  'foot',
  'org.contourterminal.contour',
  'com.mitchellh.ghostty',
  'ghostty',
]);

function shouldForceShiftedPaste(): boolean {
  const app = (platform.getFocusedApp() ?? '').toLowerCase();
  if (!app) return false;
  if (TERMINAL_APPS.has(app)) return true;
  // Substring safety net for window-title fallbacks (e.g. "user@host: ~" from xdotool).
  return app.includes('terminal') || app.includes('console');
}

// Paste several text-shaped clips at once, joined by newlines, in the given
// order. Non-text clips (image/file) are skipped. Used by multi-select.
async function pasteManyById(ids: number[], shiftForTerminal: boolean): Promise<void> {
  if (!db || ids.length === 0) return;
  const parts: string[] = [];
  for (const id of ids) {
    const row = db.raw()
      .prepare('SELECT content, mime FROM clips WHERE id = ?')
      .get(id) as { content: Buffer; mime: string } | undefined;
    if (row && row.mime.startsWith('text/')) parts.push(row.content.toString('utf8'));
  }
  if (parts.length === 0) return;
  mainWindow?.hide();
  await new Promise((r) => setTimeout(r, 50));
  const shift = shiftForTerminal || shouldForceShiftedPaste();
  await platform.paste(Buffer.from(parts.join('\n'), 'utf8'), 'text/plain', shift);
}

async function pasteById(id: number, shiftForTerminal: boolean): Promise<void> {
  if (!db) return;
  const row = db
    .raw()
    .prepare('SELECT content, mime FROM clips WHERE id = ?')
    .get(id) as { content: Buffer; mime: string } | undefined;
  if (!row) return;
  // Hide window so the synthesised Ctrl+V lands in the previously-focused app.
  mainWindow?.hide();
  await new Promise((r) => setTimeout(r, 50));
  const shift = shiftForTerminal || shouldForceShiftedPaste();
  await platform.paste(row.content, row.mime, shift);
}

// Launch the system screen color picker, store the result as a color clip,
// and notify the renderer. Returns the picked hex or null.
async function doPickColor(): Promise<string | null> {
  if (!db) return null;
  const hex = await platform.pickColor();
  if (!hex) return null;
  const { id, wasNew } = db.insertClip(
    'color',
    Buffer.from(hex, 'utf8'),
    'text/plain',
    hex,
    'color picker',
    Date.now()
  );
  if (!wasNew) {
    db.raw().prepare('UPDATE clips SET created_at = ? WHERE id = ?').run(Date.now(), id);
  }
  mainWindow?.webContents.send(IPC.EVT_CLIP_NEW, id);
  sound?.play();
  return hex;
}

// One instance only. A relaunch (app grid, the hotkey's launch fallback, an
// autostart race) hands off to the running copy instead of starting a second
// poller + sync server on the same DB and port.
if (!app.requestSingleInstanceLock()) {
  app.exit(0);
}
app.on('second-instance', (_e, argv) => {
  if (argv.includes('--hidden')) return;
  void showPanel();
});

app.whenReady().then(() => {
  db = Db.openDefault();
  const settings = loadSettingsFromDb();
  setReportingEnabled(settings.errorReporting);

  // Ensure this desktop has an ed25519 identity (lazy-generates on first run).
  // Awaiting this guarantees later sync code can sign HELLOs synchronously.
  getDeviceIdentity(db).catch((e) => console.warn('device-identity init failed', e));
  // Drop outbox entries older than 24 h on every cold start (PRD §9 / D8).
  try { purgeOutboxStale(db); } catch (e) { console.warn('outbox purge failed', e); }

  sound = platform.createSoundPlayer(settings.soundOnCopy);
  notifier = new Notifier(settings.notificationsOnCopy);

  codes = new CodesService(db);
  registerCodesIpc(codes, {
    paste: pasteCode,
    copy: copyCode,
    chooseFile: chooseImportFile,
    onChanged: () => mainWindow?.webContents.send(IPC.EVT_CODES_CHANGED),
    screenSharing: () => screenSharing,
  });

  const extras = registerExtrasIpc({
    db,
    platform,
    sync: () => syncService,
    codes: () => codes,
    settings: () => liveSettings,
    onHistoryCleared: () => mainWindow?.webContents.send(IPC.EVT_CLIP_UPDATED, 0),
  });
  // Opt-in daily update check (one GitHub Releases request).
  setTimeout(() => extras.maybeAutoCheck(), 30_000);
  setInterval(() => extras.maybeAutoCheck(), 6 * 60 * 60 * 1000);

  linkPreviews = new LinkPreviews({
    db,
    enabled: () => loadSettingsFromDb().linkPreviewsEnabled,
    onUpdated: (id) => mainWindow?.webContents.send(IPC.EVT_CLIP_UPDATED, id),
  });

  incognito = new Incognito(settings.incognitoAutoDisableSecs, (on) => {
    mainWindow?.webContents.send(IPC.EVT_INCOGNITO_CHANGED, on);
  });

  // Sync service must exist before IPC + pipeline so the pairing handlers
  // and the clipboard-pipeline hook can talk to it.
  syncService = new SyncService({
    db,
    isOutgoingEnabled: () => loadSettingsFromDb().autoSyncOutgoing,
    isIncomingEnabled: () => loadSettingsFromDb().autoSyncIncoming,
    onConnStateChange: (state, deviceName) => {
      mainWindow?.webContents.send(IPC.EVT_CONN_STATE, {
        state, deviceName, lastSyncAt: syncService?.lastSyncAt() ?? null,
      });
    },
    onRemoteClipInserted: (id) => {
      mainWindow?.webContents.send(IPC.EVT_CLIP_NEW, id);
      void linkPreviews?.ensure(id);
    },
    onTransferProgress: (p) => {
      mainWindow?.webContents.send(IPC.EVT_TRANSFER_PROGRESS, p);
    },
  });
  syncService.start().catch((e) => console.warn('sync start failed', e));

  registerIpc({
    db,
    loadSettings: loadSettingsFromDb,
    onPaste: pasteById,
    onPasteMany: pasteManyById,
    onHidePanel: () => mainWindow?.hide(),
    onShowPanel: () => { void showPanel(); },
    onTogglePanel: toggleWindow,
    onSettingsSaved: (next) => {
      const prev = liveSettings;
      liveSettings = next;
      applyHotkeys?.(next);
      if (next.autostart !== prev.autostart) {
        if (next.autostart) platform.installAutostart(); else platform.uninstallAutostart();
      }
      if (next.panelPosition !== prev.panelPosition) reanchorNow?.();
      sound?.setEnabled(next.soundOnCopy);
      notifier?.setEnabled(next.notificationsOnCopy);
      setReportingEnabled(next.errorReporting);
      if (next.linkPreviewsEnabled) void linkPreviews?.backfill();
    },
    onPairingBegin: async (deviceName) => {
      // No name given → the computer's hostname, which the phone shows.
      const r = await syncService!.beginPairing(deviceName.trim() || require('node:os').hostname());
      return { qrSvg: r.qrSvg, shortCode: r.shortCode, expiresAt: (r.payload.ts ?? Date.now()) + PAIRING_QR_TTL_MS };
    },
    onPairingCancel: () => syncService?.cancelPairing(),
    onUnpair: async () => { await syncService?.unpair(); },
    onPairingState: () => ({
      state: syncService?.state_() ?? 'unpaired',
      deviceName: syncService?.pairedDeviceName() ?? null,
      lastSyncAt: syncService?.lastSyncAt() ?? null,
    }),
    onSendClipToPeer: async (clipId) => (await syncService?.sendClipToPeer(clipId)) ?? null,
    onSendClipToDevice: async (clipId, deviceId) => {
      await syncService?.sendClipToDevice(clipId, deviceId);
    },
    onListSyncDevices: async () => syncService?.listDevices() ?? [],
    onPickColor: () => doPickColor(),
    onSyncTheme: (mode, accent) => { void syncService?.sendTheme(mode, accent); },
    onIncognitoState: () => ({ on: incognito?.isActive() ?? false, endsAt: incognito?.resumesAt() ?? null }),
    onCancelTransfer: (id) => syncService?.cancelTransfer(id),
    onToggleIncognito: () => {
      incognito?.toggle();
      return { on: incognito?.isActive() ?? false, endsAt: incognito?.resumesAt() ?? null };
    },
  });

  liveSettings = settings;
  if (settings.autostart) platform.installAutostart();
  createWindow();
  // Cold start: the main thread is busy loading the window, so the hotkey's
  // 150 ms cap on the shell's answer would always run out here.
  if (!process.argv.includes('--hidden')) void showPanel(1000);
  // Linux skips the Electron Tray — the GNOME shell extension is our
  // canonical panel presence, and a Tray would duplicate it (also renders
  // oddly via SNI on GNOME Wayland). Mac + Win own their menu-bar/tray
  // presence directly, so they create one.
  if (process.platform !== 'linux') createTray();

  // Wire clipboard polling pipeline
  const handle = makeHandler({
    db,
    excludedApps: () => (db!.raw().prepare('SELECT app_id FROM excluded_apps').all() as Array<{ app_id: string }>).map((r) => r.app_id),
    historySize: () => liveSettings.historySize,
    getFocusedApp: () => platform.getFocusedApp(),
    onNewClip: (id, ct) => {
      sound?.play();
      const row = db!
        .raw()
        .prepare('SELECT preview FROM clips WHERE id = ?')
        .get(id) as { preview: string } | undefined;
      notifier?.notifyCapture(ct as ContentType, row?.preview ?? '');
      mainWindow?.webContents.send(IPC.EVT_CLIP_NEW, id);
      // Forward to sync (silent text auto-sync to peer; files won't fire here)
      syncService?.onLocalClip(id, ct as ContentType);
      if (ct === 'link') void linkPreviews?.ensure(id);
    },
  });
  // Linux: image reads leak on Chromium's X11 clipboard, so they're gated on
  // change signals (format change / GNOME owner-changed) with a slow fallback.
  // Mac/Win keep the per-tick image check.
  poll = startPolling(settings.pollingMs, () => incognito?.isActive() ?? false, handle, {
    imageRecheckMs: process.platform === 'linux' ? 5000 : 0,
    skipSensitive: () => liveSettings.skipSensitive,
  });

  // Hotkeys — log to a file in userData so we can diagnose Wayland registration
  // failures regardless of how Electron was launched (npx, npm, .desktop, etc.).
  const logPath = join(app.getPath('userData'), 'clippy', 'hotkeys.log');
  const logHk = (msg: string) => {
    const line = `[${new Date().toISOString()}] ${msg}\n`;
    try {
      appendFileSync(logPath, line);
    } catch {}
    console.log(line.trim());
  };
  logHk(`startup: hotkeyPanel=${settings.hotkeyPanel} pasteLast=${settings.hotkeyPasteLast} incognito=${settings.hotkeyIncognito}`);
  const reg = (chord: string, fn: () => void, label: string) => {
    try {
      const ok = globalShortcut.register(chord, () => { logHk(`fired: ${label} (${chord})`); fn(); });
      logHk(`register ${label} ${chord}: ${ok ? 'OK' : 'FAILED'}`);
    } catch (e) {
      logHk(`register ${label} ${chord} threw: ${(e as Error).message}`);
    }
  };
  const doPasteLast = () => {
    if (!db) return;
    const row = db.raw().prepare('SELECT id FROM clips ORDER BY created_at DESC LIMIT 1')
      .get() as { id: number } | undefined;
    if (row) pasteById(row.id, false).catch((e) => logHk('paste-last failed: ' + e));
  };
  // (Re)register every chord — at startup and whenever Settings change, so a
  // rebind applies immediately on every platform.
  applyHotkeys = (s: Settings) => {
    globalShortcut.unregisterAll();
    reg(s.hotkeyPanel, toggleWindow, 'panel');
    reg(s.hotkeyPasteLast, doPasteLast, 'paste-last');
    reg(s.hotkeyIncognito, () => {
      const on = incognito?.toggle();
      logHk('incognito: ' + (on ? 'ON' : 'OFF'));
    }, 'incognito');
    if (s.hotkeyPickColor) reg(s.hotkeyPickColor, () => { void doPickColor(); }, 'pick-color');
    if (s.hotkeyCodes) reg(s.hotkeyCodes, () => { void openCodesView(); }, 'codes');
    // Linux: GNOME custom keybindings (the reliable path on Wayland). Mac/Win: no-op.
    platform.reinstallShellHotkeys?.({
      panel: s.hotkeyPanel,
      pasteLast: s.hotkeyPasteLast,
      incognito: s.hotkeyIncognito,
      pickColor: s.hotkeyPickColor,
      codes: s.hotkeyCodes,
    });
  };

  // Shell integration:
  //  - Linux: exposes io.clippy.App on the session bus so the GNOME extension's
  //    custom-keybindings can drive the panel (Mutter's portal-based global
  //    shortcuts are silently dropped on Wayland), then auto-installs the
  //    bundled extension. The adapter handles setFocusedAppFromShell internally.
  //  - Mac/Win: no-op (Electron globalShortcut covers the same ground).
  void platform.initShellIntegration?.({
    onToggle: () => toggleWindow(),
    onShow: () => { void showPanel(); },
    onHide: () => mainWindow?.hide(),
    onPasteLast: () => doPasteLast(),
    onToggleIncognito: () => incognito?.toggle(),
    onSetFocusedApp: (id) => { if (id && !/clippy/i.test(id)) lastExternalApp = id; },
    onPickColor: () => { void doPickColor(); },
    onClipboardChanged: () => poll?.markChanged(),
    onScreenSharing: (on) => {
      screenSharing = on;
      mainWindow?.webContents.send(IPC.EVT_SCREEN_SHARING, on);
    },
    onOpenCodes: () => { void openCodesView(); },
    onQuit: () => app.quit(),
  });
  applyHotkeys(settings);
});

app.on('will-quit', () => {
  globalShortcut.unregisterAll();
});

app.on('window-all-closed', () => {
  // Stay alive in tray.
});
