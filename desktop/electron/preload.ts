import { contextBridge, ipcRenderer, webUtils } from 'electron';
import { IPC, type AppInfo, type ClipActionDto, type ClipCounts, type SyncDeviceDto, type UpdateInfo, type CodeDto, type CodeInput, type CodeNow, type CodePasteResult, type CodesStorage, type ChosenImportFile, type ImportParseResult, type ClipDto, type ConnStatus, type IncognitoState, type ListClipsArgs, type PairingResult, type Settings, type TransferProgressEvent } from './ipc-types';

const api = {
  listClips: (args?: ListClipsArgs) => ipcRenderer.invoke(IPC.listClips, args ?? {}) as Promise<ClipDto[]>,
  getClipContent: (id: number, mime?: string) =>
    ipcRenderer.invoke(IPC.getClipContent, id, mime) as Promise<Uint8Array>,
  getThumbnail: (id: number) =>
    ipcRenderer.invoke(IPC.getThumbnail, id) as Promise<Uint8Array | null>,
  toggleFavorite: (id: number) => ipcRenderer.invoke(IPC.toggleFavorite, id) as Promise<boolean>,
  togglePin: (id: number) => ipcRenderer.invoke(IPC.togglePin, id) as Promise<boolean>,
  deleteClip: (id: number, force = false) => ipcRenderer.invoke(IPC.deleteClip, id, force) as Promise<void>,
  saveEditedClip: (originalId: number, newContent: string) =>
    ipcRenderer.invoke(IPC.saveEditedClip, originalId, newContent) as Promise<number>,
  pasteById: (id: number, shiftForTerminal = false) =>
    ipcRenderer.invoke(IPC.pasteById, id, shiftForTerminal) as Promise<void>,
  pasteManyById: (ids: number[], shiftForTerminal = false) =>
    ipcRenderer.invoke(IPC.pasteManyById, ids, shiftForTerminal) as Promise<void>,
  loadSettings: () => ipcRenderer.invoke(IPC.loadSettings) as Promise<Settings>,
  saveSettings: (s: Settings) => ipcRenderer.invoke(IPC.saveSettings, s) as Promise<void>,
  hidePanel: () => ipcRenderer.invoke(IPC.hidePanel) as Promise<void>,
  showPanel: () => ipcRenderer.invoke(IPC.showPanel) as Promise<void>,
  togglePanel: () => ipcRenderer.invoke(IPC.togglePanel) as Promise<void>,

  onClipNew: (cb: (id: number) => void) => {
    const h = (_e: any, id: number) => cb(id);
    ipcRenderer.on(IPC.EVT_CLIP_NEW, h);
    return () => ipcRenderer.off(IPC.EVT_CLIP_NEW, h);
  },
  onIncognitoChanged: (cb: (on: boolean) => void) => {
    const h = (_e: any, on: boolean) => cb(on);
    ipcRenderer.on(IPC.EVT_INCOGNITO_CHANGED, h);
    return () => ipcRenderer.off(IPC.EVT_INCOGNITO_CHANGED, h);
  },

  // Pairing + sync state
  pairingBegin: (deviceName: string) =>
    ipcRenderer.invoke(IPC.pairingBegin, deviceName) as Promise<PairingResult>,
  pairingCancel: () => ipcRenderer.invoke(IPC.pairingCancel) as Promise<void>,
  pairingState: () => ipcRenderer.invoke(IPC.pairingState) as Promise<ConnStatus>,
  unpair: () => ipcRenderer.invoke(IPC.unpair) as Promise<void>,
  sendClipToPeer: (clipId: number) =>
    ipcRenderer.invoke(IPC.sendClipToPeer, clipId) as Promise<string | null>,
  sendClipToDevice: (clipId: number, deviceId: string) =>
    ipcRenderer.invoke(IPC.sendClipToDevice, clipId, deviceId) as Promise<void>,
  listSyncDevices: () =>
    ipcRenderer.invoke(IPC.listSyncDevices) as Promise<import('./ipc-types').SyncDeviceDto[]>,

  exclusionsList: () => ipcRenderer.invoke(IPC.exclusionsList) as Promise<string[]>,
  exclusionsAdd: (appId: string) => ipcRenderer.invoke(IPC.exclusionsAdd, appId) as Promise<void>,
  exclusionsRemove: (appId: string) => ipcRenderer.invoke(IPC.exclusionsRemove, appId) as Promise<void>,

  actionsList: (contentType: string) =>
    ipcRenderer.invoke(IPC.actionsList, contentType) as Promise<ClipActionDto[]>,
  actionRun: (clipId: number, actionId: number) =>
    ipcRenderer.invoke(IPC.actionRun, clipId, actionId) as Promise<{ ok: boolean; error?: string }>,
  actionAdd: (contentType: string, label: string, command: string, args: string[]) =>
    ipcRenderer.invoke(IPC.actionAdd, contentType, label, command, args) as Promise<void>,
  actionRemove: (id: number) => ipcRenderer.invoke(IPC.actionRemove, id) as Promise<void>,

  pickColor: () => ipcRenderer.invoke(IPC.pickColor) as Promise<string | null>,
  copyText: (text: string) => ipcRenderer.invoke(IPC.copyText, text) as Promise<void>,
  syncTheme: (mode: string, accent: string) => ipcRenderer.invoke(IPC.syncTheme, mode, accent) as Promise<void>,
  clipCounts: () => ipcRenderer.invoke(IPC.clipCounts) as Promise<ClipCounts>,
  incognitoState: () => ipcRenderer.invoke(IPC.incognitoState) as Promise<IncognitoState>,
  toggleIncognito: () => ipcRenderer.invoke(IPC.toggleIncognito) as Promise<IncognitoState>,
  getFavicon: (id: number) => ipcRenderer.invoke(IPC.getFavicon, id) as Promise<Uint8Array | null>,
  openExternal: (url: string) => ipcRenderer.invoke(IPC.openExternal, url) as Promise<boolean>,
  // Two-factor codes (secrets never cross this bridge — only metadata + current codes)
  codesList: () => ipcRenderer.invoke(IPC.codesList) as Promise<CodeDto[]>,
  codesNow: () => ipcRenderer.invoke(IPC.codesNow) as Promise<CodeNow[]>,
  codesStorage: () => ipcRenderer.invoke(IPC.codesStorage) as Promise<CodesStorage>,
  codesPaste: (id: number, shift = false) => ipcRenderer.invoke(IPC.codesPaste, id, shift) as Promise<CodePasteResult>,
  codesCopy: (id: number) => ipcRenderer.invoke(IPC.codesCopy, id) as Promise<CodePasteResult>,
  codesHotpNext: (id: number) => ipcRenderer.invoke(IPC.codesHotpNext, id) as Promise<string | null>,
  codesAdd: (req: { uri?: string; input?: CodeInput }) =>
    ipcRenderer.invoke(IPC.codesAdd, req) as Promise<{ ok: true; id: number } | { ok: false; error: string }>,
  codesPreviewUri: (uri: string) => ipcRenderer.invoke(IPC.codesPreviewUri, uri) as Promise<
    | { ok: true; issuer: string; account: string; kind: CodeDto['kind']; algorithm: CodeDto['algorithm']; digits: number; period: number; code: string; remaining: number }
    | { ok: false; error: string }>,
  codesUpdate: (id: number, patch: { issuer?: string; account?: string; pinned?: boolean }) =>
    ipcRenderer.invoke(IPC.codesUpdate, id, patch) as Promise<void>,
  codesDelete: (id: number) => ipcRenderer.invoke(IPC.codesDelete, id) as Promise<void>,
  codesReorder: (ids: number[]) => ipcRenderer.invoke(IPC.codesReorder, ids) as Promise<void>,
  codesChooseFile: () => ipcRenderer.invoke(IPC.codesChooseFile) as Promise<ChosenImportFile | null>,
  codesImportParse: (req: { name: string; content: string; password?: string; path?: string | null }) =>
    ipcRenderer.invoke(IPC.codesImportParse, req) as Promise<ImportParseResult>,
  codesImportCommit: (token: string, keys: string[]) =>
    ipcRenderer.invoke(IPC.codesImportCommit, token, keys) as Promise<{ ok: true; imported: number } | { ok: false; error: string }>,
  codesImportCancel: (token: string) => ipcRenderer.invoke(IPC.codesImportCancel, token) as Promise<void>,
  codesDeleteImportFile: (token: string) => ipcRenderer.invoke(IPC.codesDeleteImportFile, token) as Promise<boolean>,
  /** Absolute path of a dropped/picked file (Electron ≥ 32 removed File.path). */
  pathForFile: (f: File) => { try { return webUtils.getPathForFile(f) || null; } catch { return null; } },
  screenSharing: () => ipcRenderer.invoke(IPC.screenSharing) as Promise<boolean>,
  // Settings extras
  platform: process.platform as string,
  clearHistory: () => ipcRenderer.invoke(IPC.clearHistory) as Promise<{ deleted: number }>,
  hotkeyConflict: (accel: string, _which?: string) => ipcRenderer.invoke(IPC.hotkeyConflict, accel) as Promise<string | null>,
  exclusionsDetect: () => ipcRenderer.invoke(IPC.exclusionsDetect) as Promise<Array<{ appId: string; name: string }>>,
  renameDevice: (deviceId: string, label: string) => ipcRenderer.invoke(IPC.renameDevice, deviceId, label) as Promise<void>,
  unpairDevice: (deviceId: string) => ipcRenderer.invoke(IPC.unpairDevice, deviceId) as Promise<void>,
  appInfo: () => ipcRenderer.invoke(IPC.appInfo) as Promise<AppInfo>,
  mergeClips: (ids: number[]) => ipcRenderer.invoke(IPC.mergeClips, ids) as Promise<number | null>,
  cancelTransfer: (transferId: string) => ipcRenderer.invoke(IPC.cancelTransfer, transferId) as Promise<void>,
  checkUpdate: (force = false) => ipcRenderer.invoke(IPC.checkUpdate, force) as Promise<UpdateInfo | null>,
  onOpenCodes: (cb: () => void) => {
    const h = () => cb();
    ipcRenderer.on(IPC.EVT_OPEN_CODES, h);
    return () => ipcRenderer.off(IPC.EVT_OPEN_CODES, h);
  },
  onScreenSharing: (cb: (on: boolean) => void) => {
    const h = (_e: any, on: boolean) => cb(on);
    ipcRenderer.on(IPC.EVT_SCREEN_SHARING, h);
    return () => ipcRenderer.off(IPC.EVT_SCREEN_SHARING, h);
  },
  onCodesChanged: (cb: () => void) => {
    const h = () => cb();
    ipcRenderer.on(IPC.EVT_CODES_CHANGED, h);
    return () => ipcRenderer.off(IPC.EVT_CODES_CHANGED, h);
  },
  onClipUpdated: (cb: (id: number) => void) => {
    const h = (_e: any, id: number) => cb(id);
    ipcRenderer.on(IPC.EVT_CLIP_UPDATED, h);
    return () => ipcRenderer.off(IPC.EVT_CLIP_UPDATED, h);
  },
  onConnState: (cb: (s: ConnStatus) => void) => {
    const h = (_e: any, s: ConnStatus) => cb(s);
    ipcRenderer.on(IPC.EVT_CONN_STATE, h);
    return () => ipcRenderer.off(IPC.EVT_CONN_STATE, h);
  },
  onTransferProgress: (cb: (p: TransferProgressEvent) => void) => {
    const h = (_e: any, p: TransferProgressEvent) => cb(p);
    ipcRenderer.on(IPC.EVT_TRANSFER_PROGRESS, h);
    return () => ipcRenderer.off(IPC.EVT_TRANSFER_PROGRESS, h);
  },
};

export type ClippyApi = typeof api;
contextBridge.exposeInMainWorld('clippy', api);
