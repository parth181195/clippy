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
  openExternal: 'shell:open-external',
  // Events from main → renderer
  EVT_CLIP_NEW: 'evt:clip-new',
  /** An existing clip gained metadata (e.g. a link preview) — re-list. */
  EVT_CLIP_UPDATED: 'evt:clip-updated',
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
}

export interface SyncDeviceDto {
  deviceId: string;
  name: string;
  isPrimary: boolean;
  isRevoked: boolean;
  isConnected: boolean;
  lastSeen: number;
}

export interface ListClipsArgs {
  search?: string | null;
  contentTypeFilter?: string | null;
  favoritesOnly?: boolean;
  limit?: number;
}
