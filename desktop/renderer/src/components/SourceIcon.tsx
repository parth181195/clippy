// Inline SVGs for common source apps. Matches the design's hand-built icons.
// Match against lowercased substring of the source-app id (which on Wayland
// arrives from the GNOME extension as a desktop-id-shaped string like
// "firefox", "org.gnome.Terminal", "code", "slack", etc.).

import { hashColor, sourceName } from '../lib/clipMeta';

const APPS: Record<string, React.ReactNode> = {
  chrome: (
    <svg width="14" height="14" viewBox="0 0 14 14">
      <circle cx="7" cy="7" r="6.5" fill="#fff" stroke="#d0d0d8" strokeWidth=".5" />
      <circle cx="7" cy="7" r="2.4" fill="#4285F4" />
      <path d="M7 4.6L11.3 4.6 9.5 7.7" stroke="#EA4335" strokeWidth="2.4" fill="none" strokeLinecap="round" />
      <path d="M5 5.7L2.8 9.5 6.1 9.5" stroke="#34A853" strokeWidth="2.4" fill="none" strokeLinecap="round" />
      <path d="M9.1 8L7 11.3 5 8" stroke="#FBBC04" strokeWidth="2.4" fill="none" strokeLinecap="round" />
    </svg>
  ),
  firefox: (
    <svg width="14" height="14" viewBox="0 0 14 14">
      <circle cx="7" cy="7" r="6.5" fill="#FF7139" />
      <circle cx="7" cy="7" r="3" fill="#FFA64D" />
    </svg>
  ),
  terminal: (
    <svg width="14" height="14" viewBox="0 0 14 14">
      <rect width="14" height="14" rx="3" fill="#2D2D38" />
      <path d="M3.5 4.5l2 2-2 2M7 9h3" stroke="#7CE8B5" strokeWidth="1.2" fill="none" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  ),
  figma: (
    <svg width="14" height="14" viewBox="0 0 14 14">
      <circle cx="4.7" cy="2.3" r="2.3" fill="#F24E1E" />
      <circle cx="9.3" cy="2.3" r="2.3" fill="#FF7262" />
      <circle cx="4.7" cy="7" r="2.3" fill="#A259FF" />
      <circle cx="9.3" cy="7" r="2.3" fill="#1ABCFE" />
      <circle cx="4.7" cy="11.7" r="2.3" fill="#0ACF83" />
    </svg>
  ),
  vscode: (
    <svg width="14" height="14" viewBox="0 0 14 14">
      <rect width="14" height="14" rx="2" fill="#0078D4" />
      <path d="M10 3v8L6 9.5 3.5 11.5V2.5L6 4.5z" fill="#fff" />
    </svg>
  ),
  slack: (
    <svg width="14" height="14" viewBox="0 0 14 14">
      <rect x="2.5" y="2.5" width="3" height="6" rx="1.5" fill="#E01E5A" />
      <rect x="2.5" y="9" width="3" height="2.5" rx="1.25" fill="#36C5F0" />
      <rect x="8.5" y="5.5" width="3" height="6" rx="1.5" fill="#2EB67D" />
      <rect x="8.5" y="2.5" width="3" height="2.5" rx="1.25" fill="#ECB22E" />
    </svg>
  ),
  notes: (
    <svg width="14" height="14" viewBox="0 0 14 14">
      <rect x="2" y="2" width="10" height="10" rx="1.5" fill="#F7E07E" stroke="#D9B43C" strokeWidth=".5" />
      <line x1="4" y1="5" x2="10" y2="5" stroke="#A8862C" strokeWidth=".8" />
      <line x1="4" y1="7" x2="10" y2="7" stroke="#A8862C" strokeWidth=".8" />
      <line x1="4" y1="9" x2="8" y2="9" stroke="#A8862C" strokeWidth=".8" />
    </svg>
  ),
  files: (
    // Nautilus / file manager — folder glyph
    <svg width="14" height="14" viewBox="0 0 14 14">
      <path d="M1.5 4a1 1 0 0 1 1-1h3l1.2 1.5h5.3a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1H2.5a1 1 0 0 1-1-1z" fill="#5B9BD5" stroke="#3A77B0" strokeWidth=".5" />
      <path d="M2.5 3h3l1.2 1.5h5.3v1H2.5z" fill="#7BB5E5" />
    </svg>
  ),
  obsidian: (
    <svg width="14" height="14" viewBox="0 0 14 14">
      <path d="M7 1L2 4v6l5 3 5-3V4z" fill="#7C3AED" />
      <path d="M7 1v12M2 4l5 3 5-3" stroke="#fff" strokeWidth=".4" fill="none" opacity=".5" />
    </svg>
  ),
  spotify: (
    <svg width="14" height="14" viewBox="0 0 14 14">
      <circle cx="7" cy="7" r="6.5" fill="#1ED760" />
      <path d="M4 6c2-.6 4-.5 6 .5M4 8c1.5-.4 3-.3 4.5.4M4.5 10c1-.3 2-.2 3 .3" stroke="#000" strokeWidth=".9" fill="none" strokeLinecap="round" />
    </svg>
  ),
  ghostty: (
    <svg width="14" height="14" viewBox="0 0 14 14">
      <rect width="14" height="14" rx="3.5" fill="#3B3B5C" />
      <path d="M4 4.5l2.5 2.5L4 9.5M7.5 9.5H10" stroke="#fff" strokeWidth="1.3" fill="none" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  ),
  screenshot: (
    <svg width="14" height="14" viewBox="0 0 14 14">
      <rect width="14" height="14" rx="3.5" fill="#3584E4" />
      <circle cx="7" cy="7" r="2.6" fill="none" stroke="#fff" strokeWidth="1.3" />
      <path d="M3 5V3.5A.5.5 0 0 1 3.5 3H5M9 3h1.5a.5.5 0 0 1 .5.5V5M11 9v1.5a.5.5 0 0 1-.5.5H9M5 11H3.5a.5.5 0 0 1-.5-.5V9" stroke="#fff" strokeWidth="1" fill="none" strokeLinecap="round" />
    </svg>
  ),
  zed: (
    <svg width="14" height="14" viewBox="0 0 14 14">
      <rect width="14" height="14" rx="3" fill="#0A0A14" />
      <path d="M3 4h8L3 10h8" stroke="#FFB73D" strokeWidth="1.4" fill="none" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  ),
};

function matchApp(sourceApp: string): React.ReactNode | null {
  const s = sourceApp.toLowerCase();
  if (/ghostty/.test(s)) return APPS.ghostty;
  if (/screenshot/.test(s)) return APPS.screenshot;
  if (/chrome|chromium/.test(s)) return APPS.chrome;
  if (/firefox/.test(s)) return APPS.firefox;
  if (/terminal|gnome-terminal|kitty|alacritty|wezterm|kgx|console/.test(s)) return APPS.terminal;
  if (/figma/.test(s)) return APPS.figma;
  if (/code|vscode|codium/.test(s)) return APPS.vscode;
  if (/slack/.test(s)) return APPS.slack;
  if (/notes|gedit|text\-editor/.test(s)) return APPS.notes;
  if (/nautilus|files|nemo|caja|dolphin/.test(s)) return APPS.files;
  if (/obsidian/.test(s)) return APPS.obsidian;
  if (/spotify/.test(s)) return APPS.spotify;
  if (/^zed$|dev\.zed/.test(s)) return APPS.zed;
  return null;
}

/** App icon for a clip's source; falls back to a tinted initial so every clip gets one. */
export function SourceIcon({ sourceApp, size = 14 }: { sourceApp: string | null | undefined; size?: number }) {
  if (!sourceApp) return null;
  const icon = matchApp(sourceApp);
  const name = sourceName(sourceApp) ?? sourceApp;
  if (icon) return <span className="src-icon" title={sourceApp} style={{ width: size, height: size }}>{icon}</span>;
  return (
    <span
      className="src-icon"
      title={sourceApp}
      style={{
        width: size, height: size, borderRadius: 4, background: hashColor(name), color: '#fff',
        alignItems: 'center', justifyContent: 'center',
        font: `700 ${Math.round(size * 0.6)}px var(--cm-mono)`,
      }}
    >
      {name[0]?.toUpperCase()}
    </span>
  );
}
