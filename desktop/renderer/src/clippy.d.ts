// Types for the preload-exposed `window.clippy` API.
// Mirror of electron/preload.ts. Keep in sync.

import type { AppInfo, ClipActionDto, ClipCounts, UpdateInfo, CodeDto, CodeInput, CodeNow, CodePasteResult, CodesStorage, ChosenImportFile, ImportParseResult, ClipDto, ConnStatus, IncognitoState, ListClipsArgs, PairingResult, Settings, SyncDeviceDto, TransferProgressEvent } from '../../electron/ipc-types.js';

export interface ClippyApi {
  listClips(args?: ListClipsArgs): Promise<ClipDto[]>;
  getClipContent(id: number, mime?: string): Promise<Uint8Array>;
  getThumbnail(id: number): Promise<Uint8Array | null>;
  toggleFavorite(id: number): Promise<boolean>;
  togglePin(id: number): Promise<boolean>;
  deleteClip(id: number, force?: boolean): Promise<void>;
  saveEditedClip(originalId: number, newContent: string): Promise<number>;
  pasteById(id: number, shiftForTerminal?: boolean): Promise<void>;
  pasteManyById(ids: number[], shiftForTerminal?: boolean): Promise<void>;
  loadSettings(): Promise<Settings>;
  saveSettings(s: Settings): Promise<void>;
  hidePanel(): Promise<void>;
  showPanel(): Promise<void>;
  togglePanel(): Promise<void>;
  pairingBegin(deviceName: string): Promise<PairingResult>;
  pairingCancel(): Promise<void>;
  pairingState(): Promise<ConnStatus>;
  unpair(): Promise<void>;
  onClipNew(cb: (id: number) => void): () => void;
  onIncognitoChanged(cb: (on: boolean) => void): () => void;
  onConnState(cb: (s: ConnStatus) => void): () => void;
  onTransferProgress(cb: (p: TransferProgressEvent) => void): () => void;
  sendClipToPeer(clipId: number): Promise<string | null>;
  sendClipToDevice(clipId: number, deviceId: string): Promise<void>;
  listSyncDevices(): Promise<SyncDeviceDto[]>;
  exclusionsList(): Promise<string[]>;
  exclusionsAdd(appId: string): Promise<void>;
  exclusionsRemove(appId: string): Promise<void>;
  actionsList(contentType: string): Promise<ClipActionDto[]>;
  actionRun(clipId: number, actionId: number): Promise<{ ok: boolean; error?: string }>;
  actionAdd(contentType: string, label: string, command: string, args: string[]): Promise<void>;
  actionRemove(id: number): Promise<void>;
  pickColor(): Promise<string | null>;
  copyText(text: string): Promise<void>;
  syncTheme(mode: string, accent: string): Promise<void>;
  clipCounts(): Promise<ClipCounts>;
  incognitoState(): Promise<IncognitoState>;
  toggleIncognito(): Promise<IncognitoState>;
  getFavicon(id: number): Promise<Uint8Array | null>;
  openExternal(url: string): Promise<boolean>;
  onClipUpdated(cb: (id: number) => void): () => void;
  codesList(): Promise<CodeDto[]>;
  codesNow(): Promise<CodeNow[]>;
  codesStorage(): Promise<CodesStorage>;
  codesPaste(id: number, shift?: boolean): Promise<CodePasteResult>;
  codesCopy(id: number): Promise<CodePasteResult>;
  codesHotpNext(id: number): Promise<string | null>;
  codesAdd(req: { uri?: string; input?: CodeInput }): Promise<{ ok: true; id: number } | { ok: false; error: string }>;
  codesPreviewUri(uri: string): Promise<
    | { ok: true; issuer: string; account: string; kind: CodeDto['kind']; algorithm: CodeDto['algorithm']; digits: number; period: number; code: string; remaining: number }
    | { ok: false; error: string }>;
  codesUpdate(id: number, patch: { issuer?: string; account?: string; pinned?: boolean }): Promise<void>;
  codesDelete(id: number): Promise<void>;
  codesReorder(ids: number[]): Promise<void>;
  codesChooseFile(): Promise<ChosenImportFile | null>;
  codesImportParse(req: { name: string; content: string; password?: string; path?: string | null }): Promise<ImportParseResult>;
  codesImportCommit(token: string, keys: string[]): Promise<{ ok: true; imported: number } | { ok: false; error: string }>;
  codesImportCancel(token: string): Promise<void>;
  codesDeleteImportFile(token: string): Promise<boolean>;
  pathForFile(f: File): string | null;
  screenSharing(): Promise<boolean>;
  onScreenSharing(cb: (on: boolean) => void): () => void;
  onCodesChanged(cb: () => void): () => void;
  platform: string;
  clearHistory(): Promise<{ deleted: number }>;
  hotkeyConflict(accel: string, which?: string): Promise<string | null>;
  exclusionsDetect(): Promise<Array<{ appId: string; name: string }>>;
  renameDevice(deviceId: string, label: string): Promise<void>;
  unpairDevice(deviceId: string): Promise<void>;
  appInfo(): Promise<AppInfo>;
  checkUpdate(force?: boolean): Promise<UpdateInfo | null>;
  mergeClips(ids: number[]): Promise<number | null>;
  cancelTransfer(transferId: string): Promise<void>;
  onOpenCodes(cb: () => void): () => void;
}

declare global {
  interface Window {
    clippy: ClippyApi;
  }
}

export {};
