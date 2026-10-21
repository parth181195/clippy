import { clipboard, nativeImage } from 'electron';
import { createHash } from 'node:crypto';

export type ClipboardEvent =
  | { kind: 'text'; content: string; mime: string }
  | { kind: 'image'; pngBytes: Buffer };

/** The slice of Electron's `clipboard` the poller uses (injectable for tests). */
export interface ClipboardReader {
  readText(): string;
  availableFormats(): string[];
  readImage(): { isEmpty(): boolean; toPNG(): Buffer };
}

export interface PollHandle {
  stop: () => void;
  /**
   * The shell saw a new clipboard owner (GNOME extension → D-Bus). Forces an
   * image re-read on the next tick and switches off the periodic recheck.
   */
  markChanged: () => void;
  /**
   * Treat `text` as already seen: when the clipboard next shows exactly this
   * text it's not emitted. Clippy calls this before writing a 2FA code, so the
   * code never becomes a clip (and so is never auto-synced to a phone).
   */
  ignoreText: (text: string) => void;
}

export interface PollOptions {
  /**
   * Max gap between image re-reads while no change signal has arrived. 0 =
   * every tick. Catches image → image copies with identical formats.
   */
  imageRecheckMs?: number;
  reader?: ClipboardReader;
  /** When true, skip copies carrying the password-manager hint target. */
  skipSensitive?: () => boolean;
}

/** Clipboard target KeePassXC, Bitwarden, KDE and others set on secrets. */
export const SENSITIVE_FORMAT = 'x-kde-passwordManagerHint';

/**
 * Polls Electron's clipboard at `intervalMs` and emits events on change.
 *
 * Text is read every tick. Image data is NOT: every image read on Chromium's
 * X11 clipboard leaks native memory (~0.5 GB/h at 300 ms — main hit 14 GB RSS
 * and SIGTRAP'd). So image bytes are fetched only when the format list
 * changes, the shell reports a new owner, or `imageRecheckMs` elapses.
 */
export function startPolling(
  intervalMs: number,
  isPaused: () => boolean,
  onEvent: (e: ClipboardEvent) => void,
  opts: PollOptions = {}
): PollHandle {
  const reader = opts.reader ?? clipboard;
  const imageRecheckMs = opts.imageRecheckMs ?? 0;
  let lastText: string | null = null;
  let lastImageHash: string | null = null;
  let lastFormats: string | null = null;
  let imageDirty = false;
  let shellDriven = false;
  let lastImageReadAt = 0;
  let stopped = false;
  const ignored = new Set<string>();
  const timer = setInterval(() => {
    if (stopped || isPaused()) return;

    let formats: string[] = [];
    try { formats = reader.availableFormats(); } catch {}
    if (opts.skipSensitive?.() && formats.includes(SENSITIVE_FORMAT)) {
      // Remember it as seen so it isn't captured if the setting flips later.
      try { lastText = reader.readText() || lastText; } catch {}
      lastFormats = formats.join('\n');
      imageDirty = false;
      return;
    }

    try {
      const text = reader.readText();
      if (text && text !== lastText) {
        lastText = text;
        if (ignored.delete(text)) return;
        onEvent({ kind: 'text', content: text, mime: 'text/plain' });
      }
    } catch {}

    try {
      const sig = formats.join('\n');
      if (sig !== lastFormats) {
        lastFormats = sig;
        imageDirty = true;
      }
      if (!formats.some((f) => f.startsWith('image/'))) {
        imageDirty = false;
        return;
      }
      const now = Date.now();
      const recheckDue = !shellDriven && now - lastImageReadAt >= imageRecheckMs;
      if (!imageDirty && !recheckDue) return;
      imageDirty = false;
      lastImageReadAt = now;

      const img = reader.readImage();
      if (img && !img.isEmpty()) {
        const png = img.toPNG();
        if (png.length > 0) {
          const hash = createHash('sha256').update(png).digest('hex');
          if (hash !== lastImageHash) {
            lastImageHash = hash;
            onEvent({ kind: 'image', pngBytes: png });
          }
        }
      }
    } catch {}
  }, intervalMs);
  return {
    stop: () => {
      stopped = true;
      clearInterval(timer);
    },
    markChanged: () => {
      shellDriven = true;
      imageDirty = true;
    },
    ignoreText: (text) => {
      ignored.add(text);
    },
  };
}

export { nativeImage };
