import { app, ipcMain } from 'electron';
import { statSync } from 'node:fs';
import { join } from 'node:path';
import type { Db } from './db';
import type { PlatformAdapter } from './platform';
import type { SyncService } from './sync/sync-service';
import type { CodesService } from './codes';
import { IPC, type AppInfo, type Settings, type UpdateInfo } from './ipc-types';
import { buildCommit, checkLatestRelease, gnomeVersion, shellExtensionVersion } from './app-info';

const DAY = 24 * 60 * 60 * 1000;

/** IPC for the v0.4 Settings extras: clear history, hotkey conflicts, detected apps, devices, About. */
export function registerExtrasIpc(deps: {
  db: Db;
  platform: PlatformAdapter;
  sync: () => SyncService | null;
  codes: () => CodesService | null;
  settings: () => Settings;
  onHistoryCleared: () => void;
}): { maybeAutoCheck: () => void } {
  const raw = deps.db.raw();
  const getCache = (): UpdateInfo | null => {
    const row = raw.prepare("SELECT value FROM settings WHERE key = 'update_info'").get() as { value: string } | undefined;
    try { return row ? (JSON.parse(row.value) as UpdateInfo) : null; } catch { return null; }
  };
  const check = async (): Promise<UpdateInfo> => {
    const info = await checkLatestRelease();
    raw.prepare("INSERT OR REPLACE INTO settings(key, value) VALUES ('update_info', ?)").run(JSON.stringify(info));
    return info;
  };

  ipcMain.handle(IPC.clearHistory, () => {
    // Favorites are permanent by definition; pinned clips are kept too so a
    // clear never silently drops something the user pinned on purpose.
    const r = raw.prepare('DELETE FROM clips WHERE is_favorite = 0 AND is_pinned = 0').run();
    deps.onHistoryCleared();
    return { deleted: r.changes };
  });

  ipcMain.handle(IPC.hotkeyConflict, (_e, accel: string) => (accel ? deps.platform.hotkeyConflict?.(accel) ?? null : null));

  ipcMain.handle(IPC.exclusionsDetect, () => {
    const have = new Set((raw.prepare('SELECT app_id FROM excluded_apps').all() as Array<{ app_id: string }>).map((r) => r.app_id.toLowerCase()));
    return (deps.platform.detectPasswordApps?.() ?? []).filter((a) => !have.has(a.appId.toLowerCase()));
  });

  ipcMain.handle(IPC.renameDevice, (_e, deviceId: string, label: string) => deps.sync()?.renameDevice(deviceId, label));
  ipcMain.handle(IPC.unpairDevice, (_e, deviceId: string) => deps.sync()?.unpairDevice(deviceId));

  ipcMain.handle(IPC.appInfo, async (): Promise<AppInfo> => {
    const dataDir = join(app.getPath('userData'), 'clippy');
    const size = (f: string) => { try { return statSync(join(dataDir, f)).size; } catch { return 0; } };
    const devices = (await deps.sync()?.listDevices()) ?? [];
    return {
      version: app.getVersion(),
      electron: process.versions.electron,
      node: process.versions.node,
      chrome: process.versions.chrome,
      commit: buildCommit(),
      platform: process.platform,
      shellExtension: process.platform === 'linux' ? shellExtensionVersion() : null,
      gnome: await gnomeVersion(),
      dataDir,
      dbBytes: size('clippy.db') + size('clippy.db-wal'),
      historyCount: (raw.prepare('SELECT count(*) AS n FROM clips').get() as { n: number }).n,
      codesCount: deps.codes()?.count() ?? 0,
      codesBackend: deps.codes()?.storage().backend ?? 'unknown',
      phones: devices.filter((d) => !d.isRevoked).map((d) => ({ name: d.name, appVersion: d.appVersion })),
    };
  });

  // force=false → last known result (no network); force=true → ask GitHub now.
  ipcMain.handle(IPC.checkUpdate, async (_e, force = false) => (force ? check() : getCache()));

  return {
    /** Once a day at most, and only when the user opted in. */
    maybeAutoCheck: () => {
      if (!deps.settings().autoUpdateCheck) return;
      const last = getCache();
      if (!last || Date.now() - last.checkedAt > DAY) void check();
    },
  };
}
