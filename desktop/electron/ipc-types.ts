// Shared IPC channel + payload types between main and renderer.
// Imported by both via path alias in the renderer.

export type ContentType = 'text' | 'link' | 'code' | 'color' | 'emoji' | 'file' | 'image';

export const isTextShaped = (ct: ContentType): boolean =>
  ct === 'text' || ct === 'link' || ct === 'code' || ct === 'color' || ct === 'emoji';

export interface ClipDto {
  id: number;
  contentType: ContentType;
  mime: string;
  hash: string;
  preview: string;
  sourceApp: string | null;
  isFavorite: boolean;
  isPinned: boolean;
  createdAt: number;
  /** Stored content size in bytes (files/images show it on the card). */
  byteSize: number;
  /** Fetched page title for link clips (only when link previews are on). */
  linkTitle: string | null;
  hasFavicon: boolean;
}

export interface Settings {
  theme: string;
  layout: string;
  density: string;
  accent: string;
  panelPosition: string;
  hotkeyPanel: string;
  hotkeyPasteLast: string;
  hotkeyIncognito: string;
  /** '' = not bound. */
  hotkeyPickColor: string;
  /** '' = not bound. Opens the panel straight into the Codes view. */
  hotkeyCodes: string;
  historySize: number;
  pollingMs: number;
  soundOnCopy: boolean;
  notificationsOnCopy: boolean;
  linkPreviewsEnabled: boolean;
  autoSyncOutgoing: boolean;
  autoSyncIncoming: boolean;
  incognitoAutoDisableSecs: number;
  autostart: boolean;
  windowTransparent: boolean;
  errorReporting: boolean;
  /** 2FA: wipe the clipboard 30 s after pasting/copying a code (if it still holds it). */
  codesClearClipboard: boolean;
  /** 2FA: blur codes until a card is focused or hovered. */
  codesMask: boolean;
  /** 2FA: show the next code during the last 5 s of each period. */
  codesShowNext: boolean;
  /** Skip clipboard content flagged by password managers (x-kde-passwordManagerHint). */
  skipSensitive: boolean;
  /** Check GitHub Releases for a newer version once a day (network request). */
  autoUpdateCheck: boolean;
}

export const DEFAULT_SETTINGS: Settings = {
  theme: 'auto',
  layout: 'cards',
  density: 'comfortable',
  accent: '#E95678',
  panelPosition: 'bottom',
  hotkeyPanel: 'Ctrl+Alt+Shift+V',
  hotkeyPasteLast: 'Ctrl+Alt+V',
  hotkeyIncognito: 'Ctrl+Shift+I',
  hotkeyPickColor: '',
  hotkeyCodes: '',
  historySize: 500,
  pollingMs: 300,
  soundOnCopy: true,
  notificationsOnCopy: false,
  linkPreviewsEnabled: false,
  autoSyncOutgoing: true,
  autoSyncIncoming: true,
  incognitoAutoDisableSecs: 300,
  autostart: true,
  windowTransparent: true,
  errorReporting: true,
  codesClearClipboard: true,
  codesMask: false,
  codesShowNext: true,
  skipSensitive: true,
  autoUpdateCheck: false,
};

// IPC channel names — used by both sides.
export const IPC = {
  listClips: 'clip:list',
  getClipContent: 'clip:get-content',
  getThumbnail: 'clip:get-thumbnail',
  toggleFavorite: 'clip:toggle-favorite',
  togglePin: 'clip:toggle-pin',
  deleteClip: 'clip:delete',
  saveEditedClip: 'clip:save-edited',
  pasteById: 'clip:paste-by-id',
  pasteManyById: 'clip:paste-many',
  loadSettings: 'settings:load',
  saveSettings: 'settings:save',
  hidePanel: 'panel:hide',
  showPanel: 'panel:show',
  togglePanel: 'panel:toggle',
  // Pairing / sync
  pairingBegin: 'pair:begin',
  pairingCancel: 'pair:cancel',
  pairingState: 'pair:state',
  unpair: 'pair:unpair',
  // File transfer
  sendClipToPeer: 'sync:send-clip',
  sendClipToDevice: 'sync:send-clip-device',
  listSyncDevices: 'sync:list-devices',
  // Exclusions
  exclusionsList: 'excl:list',
  exclusionsAdd: 'excl:add',
  exclusionsRemove: 'excl:remove',
  // Per-type actions
  actionsList: 'action:list',
  actionRun: 'action:run',
  actionAdd: 'action:add',
  actionRemove: 'action:remove',
  // Color picker
  pickColor: 'color:pick',
  copyText: 'clip:copy-text',
  // Theme sync
  syncTheme: 'theme:sync',
  // Panel chrome
  clipCounts: 'clip:counts',
  incognitoState: 'incognito:state',
  toggleIncognito: 'incognito:toggle',
  getFavicon: 'clip:get-favicon',
  // Two-factor codes
  codesList: 'codes:list',
  codesNow: 'codes:now',
  codesPaste: 'codes:paste',
  codesCopy: 'codes:copy',
  codesHotpNext: 'codes:hotp-next',
  codesAdd: 'codes:add',
  codesPreviewUri: 'codes:preview-uri',
  codesUpdate: 'codes:update',
  codesDelete: 'codes:delete',
  codesReorder: 'codes:reorder',
  codesChooseFile: 'codes:choose-file',
  codesImportParse: 'codes:import-parse',
  codesImportCommit: 'codes:import-commit',
  codesImportCancel: 'codes:import-cancel',
  codesDeleteImportFile: 'codes:delete-import-file',
  codesStorage: 'codes:storage',
  screenSharing: 'screen:sharing',
  // Settings extras
  clearHistory: 'clip:clear-history',
  hotkeyConflict: 'hotkey:conflict',
  exclusionsDetect: 'excl:detect',
  renameDevice: 'sync:rename-device',
  unpairDevice: 'sync:unpair-device',
  appInfo: 'app:info',
  checkUpdate: 'app:check-update',
  // Multi-select + transfers
  mergeClips: 'clip:merge',
  cancelTransfer: 'sync:cancel-transfer',
  openExternal: 'shell:open-external',
  // Events from main → renderer
  EVT_CLIP_NEW: 'evt:clip-new',
  /** An existing clip gained metadata (e.g. a link preview) — re-list. */
  EVT_CLIP_UPDATED: 'evt:clip-updated',
  /** The code list changed (import, add, delete…). */
  EVT_CODES_CHANGED: 'evt:codes-changed',
  /** GNOME reports a screen cast / remote desktop session started or ended. */
  EVT_SCREEN_SHARING: 'evt:screen-sharing',
  /** Open-codes hotkey fired — show the Codes view. */
  EVT_OPEN_CODES: 'evt:open-codes',
  EVT_INCOGNITO_CHANGED: 'evt:incognito-changed',
  EVT_CONN_STATE: 'evt:conn-state',
  EVT_TRANSFER_PROGRESS: 'evt:transfer-progress',
} as const;

export interface TransferProgressEvent {
  transferId: string;
  direction: 'in' | 'out';
  name: string;
  kind: 'image' | 'file';
  sent: number;
  total: number;
  done: boolean;
  failed?: string;
}

export type ConnState = 'unpaired' | 'connecting' | 'connected' | 'disconnected';

export interface ConnStatus {
  state: ConnState;
  deviceName: string | null;
  /** Last envelope sent to / received from any phone (ms epoch). */
  lastSyncAt?: number | null;
}

/** Whole-history counts for the header chips (independent of the active filter). */
export interface ClipCounts {
  all: number;
  favorites: number;
  byType: Partial<Record<ContentType, number>>;
}

export interface IncognitoState {
  on: boolean;
  /** When auto-resume fires (ms epoch), null when off. */
  endsAt: number | null;
}

export interface ClipActionDto {
  id: number;
  contentType: string;
  label: string;
  kind: 'open_url' | 'run_command';
  command: string | null;
  args: string[];
  isDefault: boolean;
}

export interface PairingResult {
  qrSvg: string;
  shortCode: string;
  /** The QR / code stops being accepted at this time (ms epoch). */
  expiresAt: number;
}

export interface SyncDeviceDto {
  deviceId: string;
  name: string;
  isPrimary: boolean;
  isRevoked: boolean;
  isConnected: boolean;
  lastSeen: number;
  /** Reported by the phone in HELLO (Clippy Android ≥ 0.4). */
  os: string | null;
  appVersion: string | null;
}

export interface ListClipsArgs {
  search?: string | null;
  contentTypeFilter?: string | null;
  favoritesOnly?: boolean;
  limit?: number;
}

export type OtpKind = 'totp' | 'hotp' | 'steam';

/** A stored 2FA code — never carries the secret. */
export interface CodeDto {
  id: number;
  issuer: string;
  account: string;
  kind: OtpKind;
  algorithm: 'SHA1' | 'SHA256' | 'SHA512';
  digits: number;
  period: number;
  counter: number;
  pinned: boolean;
  tags: string[];
  note: string | null;
  createdAt: number;
}

/** Current (and next) code for one entry, computed in main. HOTP: next is null, remaining 0. */
export interface CodeNow {
  id: number;
  code: string;
  next: string | null;
  remaining: number;
}

export interface CodeInput {
  issuer: string;
  account: string;
  secret: string;
  kind: OtpKind;
  algorithm: 'SHA1' | 'SHA256' | 'SHA512';
  digits: number;
  period: number;
  counter?: number;
}

export interface ImportPreviewItem {
  key: string;
  issuer: string;
  account: string;
  kind: OtpKind;
  tags: string[];
  pinned: boolean;
  /** Same secret + issuer + account already stored. */
  duplicate: boolean;
}

/** A file picked in the import file chooser (main reads it, so the dialog stays main's). */
export type ChosenImportFile =
  | { name: string; size: number; content: string; path: string }
  | { name: string; size: number; tooLarge: true; path: string };

export type ImportParseResult =
  | { ok: true; token: string; encrypted: boolean; items: ImportPreviewItem[]; trashedSkipped: number; invalidSkipped: number }
  | { ok: false; error: 'share-link' | 'unrecognised' | 'needs-password' | 'wrong-password' | 'empty' | 'no-keyring' | 'failed'; message: string };

export interface CodesStorage {
  /** Secrets can be encrypted with an OS keyring-backed key. */
  ok: boolean;
  backend: string;
}

export interface CodePasteResult {
  ok: boolean;
  /** App the code was pasted into, when known. */
  app: string | null;
  /** When the clipboard will be wiped (ms epoch), null if not scheduled. */
  clearsAt: number | null;
  error?: string;
}

export interface AppInfo {
  version: string;
  electron: string;
  node: string;
  chrome: string;
  commit: string | null;
  platform: string;
  /** Bundled GNOME Shell extension version + running GNOME, Linux only. */
  shellExtension: string | null;
  gnome: string | null;
  dataDir: string;
  dbBytes: number;
  historyCount: number;
  codesCount: number;
  codesBackend: string;
  phones: Array<{ name: string; appVersion: string | null }>;
}

export interface UpdateInfo {
  ok: boolean;
  current: string;
  latest: string | null;
  newer: boolean;
  url: string | null;
  checkedAt: number;
  error?: string;
}
