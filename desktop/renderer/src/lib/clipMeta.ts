// Display helpers for clips: friendly source-app names, code-language guess,
// sizes, hosts. Pure — no DOM, no IPC.

const APP_NAMES: [RegExp, string][] = [
  [/chromium/, 'Chromium'],
  [/chrome/, 'Chrome'],
  [/firefox/, 'Firefox'],
  [/brave/, 'Brave'],
  [/ghostty/, 'Ghostty'],
  [/kgx|org\.gnome\.console/, 'Console'],
  [/gnome[.-]terminal|^terminal$/, 'Terminal'],
  [/kitty/, 'kitty'],
  [/alacritty/, 'Alacritty'],
  [/wezterm/, 'WezTerm'],
  [/codium/, 'VSCodium'],
  [/^code$|vscode|visual-studio-code/, 'VS Code'],
  [/webstorm/, 'WebStorm'],
  [/intellij|jetbrains-idea/, 'IntelliJ IDEA'],
  [/^zed$|dev\.zed/, 'Zed'],
  [/slack/, 'Slack'],
  [/discord/, 'Discord'],
  [/telegram/, 'Telegram'],
  [/figma/, 'Figma'],
  [/nautilus|org\.gnome\.files/, 'Files'],
  [/screenshot/, 'Screenshot'],
  [/obsidian/, 'Obsidian'],
  [/spotify/, 'Spotify'],
  [/thunderbird/, 'Thunderbird'],
  [/ente/, 'Ente Auth'],
  [/text-editor|gedit/, 'Text Editor'],
];

/** "com.mitchellh.ghostty" → "Ghostty"; unknown ids → last segment, title-cased. */
export function sourceName(app: string | null | undefined): string | null {
  if (!app) return null;
  const s = app.toLowerCase();
  for (const [re, name] of APP_NAMES) if (re.test(s)) return name;
  // xdotool window titles ("Foo — Mozilla Firefox") are already human-readable.
  if (/\s/.test(app)) return app.length > 28 ? app.slice(0, 27) + '…' : app;
  const last = app.split('.').pop() ?? app;
  return last.replace(/[-_]+/g, ' ').replace(/\b\w/g, (c) => c.toUpperCase());
}

/** True when the clip came from a web browser (drives the image browser-frame treatment). */
export const isBrowser = (app: string | null | undefined) => !!app && /chrom|firefox|brave|safari|edge|vivaldi|opera/i.test(app);

/** Best-effort language label for a code clip's badge. */
export function guessLanguage(code: string): string {
  const src = code.trim();
  if (/^#!.*\b(ba|z)?sh\b/.test(src) || /^\s*[$#]\s/m.test(src) ||
      /^(sudo|cd|ls|cat|grep|curl|echo|export|apt|git|npm|npx|pnpm|yarn|cargo|docker|kubectl|journalctl|systemctl|ssh|make)\b/m.test(src)) return 'bash';
  if (/^[[{]/.test(src)) { try { JSON.parse(src); return 'json'; } catch {} }
  if (/^\s*(select|insert\s+into|update\s+\w+\s+set|create\s+(table|index)|delete\s+from)\b/im.test(src)) return 'sql';
  if (/^\s*<(!doctype|html|div|span|[a-z]+[\s>])/i.test(src)) return 'html';
  if (/\b(fn|impl|pub\s+fn|let\s+mut)\b|::\w+|->\s*Result</.test(src)) return 'rust';
  if (/^\s*(package\s+\w+|func\s+\w+\()|:=/m.test(src)) return 'go';
  if (/^\s*(def\s+\w+\(|from\s+\w+(\.\w+)*\s+import|import\s+\w+$|class\s+\w+(\(.*\))?:)/m.test(src)) return 'py';
  if (/\b(interface|type)\s+\w+|:\s*(string|number|boolean|\w+\[\])\b|\w+<\w+>\(/.test(src)) return 'ts';
  if (/\b(const|let|var|function|import|export|=>|async|await)\b/.test(src)) return 'js';
  if (/^[\w.#:-]+\s*\{[^}]*:[^}]*;/m.test(src)) return 'css';
  if (/^\s*[\w-]+:\s+\S/m.test(src) && !/[;{}]/.test(src)) return 'yaml';
  return 'code';
}

/** 4812000 → "4.8 MB". */
export function fmtBytes(n: number): string {
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(n < 10 * 1024 ? 1 : 0)} KB`;
  return `${(n / (1024 * 1024)).toFixed(1)} MB`;
}

/** "https://www.github.com/x" → "github.com". */
export function hostOf(url: string): string {
  return url.trim().replace(/^[a-z][\w+.-]*:\/\/(www\.)?/i, '').split(/[/?#]/)[0] || url;
}

/** "#E95678" → [233, 86, 120]; null if not a 3/6-digit hex. */
export function hexRgb(hex: string): [number, number, number] | null {
  const m = hex.trim().match(/^#?([\da-f]{6}|[\da-f]{3})$/i);
  if (!m) return null;
  const h = m[1].length === 3 ? m[1].split('').map((c) => c + c).join('') : m[1];
  const n = parseInt(h, 16);
  return [(n >> 16) & 0xff, (n >> 8) & 0xff, n & 0xff];
}

/** Stable pleasant colour for a monogram/fallback icon. */
export function hashColor(s: string): string {
  let h = 0;
  for (let i = 0; i < s.length; i++) h = (h * 31 + s.charCodeAt(i)) | 0;
  return `hsl(${Math.abs(h) % 360} 45% 42%)`;
}

export function fileExt(name: string, mime: string): string {
  const m = name.match(/\.([a-z0-9]{1,6})$/i);
  if (m) return m[1].toUpperCase();
  if (mime.includes('pdf')) return 'PDF';
  if (mime.includes('zip') || mime.includes('gzip')) return 'ZIP';
  return 'FILE';
}

/** "now" / "26m" / "3h" / "2d" — card timestamps. */
export function relTime(ms: number, now = Date.now()): string {
  const d = now - ms;
  if (d < 60_000) return 'now';
  if (d < 3_600_000) return `${Math.floor(d / 60_000)}m`;
  if (d < 86_400_000) return `${Math.floor(d / 3_600_000)}h`;
  return `${Math.floor(d / 86_400_000)}d`;
}
