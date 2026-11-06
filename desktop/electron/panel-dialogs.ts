import { readFile, stat } from 'node:fs/promises';
import { basename } from 'node:path';
import type { ChosenImportFile } from './ipc-types';

/**
 * Native dialogs the panel has open, such as the Ente import file chooser.
 *
 * The panel hides when it loses focus, and a dialog takes its focus. Hiding
 * then orphaned the dialog: its request stayed pending, Chromium queued every
 * later file chooser behind it, and the picker never appeared again until
 * Clippy restarted. So the panel stays up while one of these is open.
 */
let open = 0;

export const panelDialogOpen = (): boolean => open > 0;

export async function whilePanelDialog<T>(run: () => Promise<T>): Promise<T> {
  open++;
  try {
    return await run();
  } finally {
    open--;
  }
}

/** Ente exports are small: anything bigger isn't one (same limit as a dropped file). */
export const MAX_IMPORT_BYTES = 4 * 1024 * 1024;

export async function readImportFile(path: string): Promise<ChosenImportFile> {
  const { size } = await stat(path);
  const name = basename(path);
  if (size > MAX_IMPORT_BYTES) return { name, size, tooLarge: true, path };
  return { name, size, content: await readFile(path, 'utf8'), path };
}
