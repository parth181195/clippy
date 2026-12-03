# Clippy desktop: Flutter 0.5 → Rust + GPUI

> **Source of truth (corrected 2026-12-02):** the desktop to port is **Clippy 0.5, the Flutter
> app in `desktop_flutter/` ("Panel v2")**, not the Electron app in `desktop/` (v0.4.2). 0.5 is
> a deliberate redesign of v0.4.2 plus new features; its specs are
> `docs/superpowers/specs/2026-11-06-design-extract.md` (look),
> `docs/superpowers/specs/2026-11-06-flutter-parity-inventory.md` (feature rows) and the
> "Changed on purpose" table in `docs/superpowers/plans/2026-11-06-flutter-desktop-roadmap.md`.
> 0.5 shipped on Linux; Windows was planned as 0.6, which this port becomes. The sections below
> were written against Electron and are being revised to 0.5; the core (schema, sync wire,
> safeStorage) is shared, since 0.5 itself stayed compatible with v0.4.2's data and phones.

One-to-one port. Every feature moves; the UI looks and behaves exactly as 0.5 does. Nothing is
redesigned. When the port is done, the next feature is pairing several desktops with each other.

The spike in `spikes/gpui-panel/` showed GPUI can do the panel on Windows and runs without the
WebKit hang on GNOME Wayland that ended the Tauri version.

## Rules

1. **Same data, opened in place.** The Rust app opens the existing `clippy.db` (schema below) and
   runs the same idempotent migrations. No export/import step for users.
   - Windows: `%APPDATA%\clippy\clippy\clippy.db`
   - Linux: `~/.config/clippy/clippy/clippy.db`
2. **Same wire protocol.** Paired phones keep working without re-pairing: WebSocket on TCP 43117,
   mDNS `_clippy._tcp`, libsodium `crypto_secretbox` frames, JSON envelopes, ed25519 HELLO.
3. **Same secrets.** 2FA secrets stay in Electron's `safeStorage` format
   (Windows: DPAPI-wrapped key in `Local State` + AES-256-GCM `v10`; Linux: libsecret `v11`
   AES-128-CBC). `desktop_flutter/lib/codes/safe_storage.dart` already ports this; reuse its
   test vectors.
4. **Same UI.** Colours, spacing, radii, fonts, icons, copy text, keyboard map and states come
   from `renderer/src` (tokens in `styles/tokens.css`, layout CSS inline in each component).
5. **Develop on copies.** During development the app uses its own data folder
   (`%APPDATA%\clippy-dev`), seeded from a copy of the real one. Cutover is a release decision.
6. **Golden tests first** for anything with a wire or file format: the Electron `*.test.ts` files
   and the Flutter port's vectors (`desktop_flutter/test`) become Rust tests.

## Architecture

```
desktop-rs/
  crates/
    clippy-core/      no UI, no OS calls: db, settings, detect, pipeline, codes (otp, otpauth,
                      ente), safe_storage, sync (protocol, crypto, transport, discovery,
                      pairing, clipboard + file-transfer plugins, outbox, identity),
                      link previews, incognito, update check, events
    clippy-platform/  OS edges: clipboard watch/read/write, paste injection, focused app,
                      sound, notifications, autostart, hotkeys, tray, panel window placement,
                      color picker; Windows first, Linux (GNOME extension + D-Bus) after
    clippy-desktop/   the GPUI app: theme tokens, panel shell, layouts, every view
```

- The core runs its own threads: a tokio runtime for sync and link previews, SQLite behind a
  single owner. It talks to the UI through an event channel that mirrors Electron's `EVT_*`
  events (clip new/updated, codes changed, conn state, transfer progress, incognito,
  screen sharing, open codes).
- The UI calls the core through one `Core` handle whose methods mirror the IPC channels in
  `electron/ipc-types.ts`, with the same DTOs.

## Feature matrix

| Area | Electron source | Port |
|---|---|---|
| Schema + migrations, FTS5 search | `db.ts` | core::db |
| Settings (26 keys, string-typed rows) | `ipc.ts` applySetting/saveSettings | core::settings |
| Capture: poll text/image, sensitive-hint skip, ignore-once | `clipboard-poll.ts` | platform::clipboard |
| Type detection (link/color/emoji/code) | `detect.ts` | core::detect |
| Pipeline: exclusions, insert/dedupe, thumbnail, prune | `pipeline.ts`, `db.ts` | core::pipeline |
| List/search/filter/counts, favorite, pin, delete, edit, merge, paste one/many | `ipc.ts`, `main.ts` | core + platform::paste |
| Terminal-aware Shift paste | `main.ts` TERMINAL_APPS | core + platform |
| Per-type actions (open URL, run command) | `ipc.ts` | core::actions |
| Exclusions + password-app detection | `ipc.ts`, `platform/*/password-apps` | core + platform |
| Incognito with auto-resume | `incognito.ts` | core::incognito |
| Sound, notifications on copy | `platform/*/sound`, `notifications.ts` | platform |
| Hotkeys: panel, paste last, incognito, pick color, codes; conflict check | `main.ts`, `platform` | platform::hotkeys |
| Panel: monitor under pointer, 4 docking edges, hide on blur, single instance, `--hidden` | `main.ts`, `panel-geometry.ts` | platform::panel |
| Tray (Win/Mac), autostart | `main.ts`, `platform/*/autostart` | platform |
| Color picker + color detail | `platform/linux/color-picker`, `ColorDetail.tsx` | platform + UI |
| Link previews (SSRF-safe fetch, title + favicon) | `link-preview.ts` | core::link_preview |
| 2FA codes: TOTP/HOTP/Steam, otpauth, Ente import (Argon2id + secretstream), manage, clear clipboard after 30 s, mask, screen-share auto-mask | `codes.ts`, `totp/*` | core::codes |
| Sync: transport, mDNS, pairing QR + short code, HELLO verify, CLIP_NEW, history backfill, THEME, UNPAIR | `sync/*` | core::sync |
| File transfer (32 KB chunks, 10 MB cap, progress, cancel) | `sync/plugins/file-transfer-plugin.ts` | core::sync |
| Outbox per device, 24 h purge | `sync/outbox.ts` | core::sync |
| Devices: list, rename, unpair | `settings-extras.ts`, `sync-service.ts` | core::sync |
| About + update check (GitHub Releases) | `app-info.ts`, `settings-extras.ts` | core::app_info |
| Clear history | `settings-extras.ts` | core |
| Linux shell: GNOME extension, D-Bus `io.clippy.App`, custom keybindings, pointer monitor, Wayland paste | `platform/linux/*` | platform::linux |
| UI: header, chips, search, footer, conn chip, hints, toasts, multi-select bar, shortcuts sheet, transfer banner, incognito banner | `App.tsx`, `components/*` | desktop |
| UI: layouts Cards, Mosaic, Sectioned, Spotlight, Vertical; ClipCard, ClipPreview, EmptyState | `layouts/*`, `components/*` | desktop |
| UI: Edit, Color detail, Pairing, Settings (General, Appearance, Hotkeys, Exclusions, Actions, Devices, Two-factor codes, About), Codes view, Import, Manage, Add | `components/*` | desktop |
| Themes: auto/dark/oled/light, accent with derived inks, density, transparency | `tokens.css`, `lib/store.ts` | desktop::theme |

Additions beyond Electron (asked for during the port):

| Addition | Notes |
|---|---|
| Win+V opens Clippy (Windows, opt-in) | Win+V is the shell's own; a low-level keyboard hook takes it while Clippy runs (no system change). Registry `DisabledHotkeys` only as a fallback, never without asking. |

Crash reports go to Sentry from a stable build only (`crash.rs`). Not ported: the macOS adapter (no Mac to test on yet; the structure leaves room).

## Windows packaging

`packaging/windows/package.ps1` builds the installer. `CLIPPY_RELEASE`, compiled in, picks the
channel (`profile.rs`): none is development (`clippy-dev`), `preview` installs beside the real
Clippy with its own everything (`clippy-preview`), `stable` is the real one (`clippy`). Stable
won't start while Electron's Clippy runs, and copies the history to `clippy\before-rust` before it
first opens it. `.github/workflows/release.yml` still builds Electron for Windows: changing it is
part of cutover.

## Linux

The GNOME side of 0.5, on the same contract: `io.clippy.App` and `io.clippy.Shell`, the custom
keybindings, the GNOME extension, the keyring item, `clippy.db`, port 43117 and Avahi. Only the
stable channel uses those names; dev and preview have their own bus name and keyring item and
leave the desktop's settings alone. Claiming `io.clippy.App` is the single-instance check, so
Electron's, Flutter's and this Clippy never run together on one profile.

- **XWayland, always**, as 0.5: GNOME gives a Wayland window no position, focus or keep-above.
  GPUI's `PopUp` is made an ordinary frameless window by its X window id
  (`clippy-platform/src/linux/window.rs`).
- **Fonts** (`assets/fonts`, `tool/make_linux_fonts.py`): static cuts of 0.5's ("derivative …"), under their own
  names, because GPUI's text on Linux takes no variable fonts. Text is drawn with
  `ZED_FONTS_GRAYSCALE_ENHANCED_CONTRAST=0`, or it comes out heavier than 0.5's. GPUI has no letter
  spacing, so text is a little narrower than in 0.5.
- **Build:** `sudo apt install libxkbcommon-x11-dev libx11-xcb-dev`, then
  `CLIPPY_RELEASE=stable cargo build --release --locked -p clippy-desktop && tool/bundle.sh`
  → `target/bundle/` (the binary with `data/` beside it). The `.deb` is phase 9.
- **Tests** are 0.5's, in an isolated GNOME session, never the one in use:
  `cd ../desktop_flutter && CLIPPY_APP=$PWD/../desktop-rs/target/bundle/clippy tool/it/session.sh -- tool/it/<x>.sh`,
  and this port's own in `tool/it/` (clipboard, window, a11y, keys, mem). `cargo test -p clippy-sync`
  binds 43117: run its binaries in `desktop_flutter/tool/it/netns.sh`.
- **Not here:** the screenshot route through the shell; screenshots use the portal.

## Phases

0. Workspace; open `clippy.db` in place with migrations; settings; DTOs; golden tests.
1. Capture on Windows: clipboard listener, detection, pipeline, exclusions, incognito, sound.
2. Panel shell: theme tokens, header/chips/search/footer, Cards layout, keyboard map, paste,
   focus return, hotkeys, tray, autostart, single instance.
3. Remaining layouts, preview, edit, color detail, multi-select, toasts, shortcuts sheet,
   docking edges.
4. Settings, every section.
5. Two-factor codes: OTP, otpauth, safeStorage, Ente import; codes view, import, manage, add.
6. Sync: transport, mDNS, pairing, plugins, outbox; pairing view, devices, transfer banner.
7. Link previews, actions, About/update check, color picker.
8. Linux platform layer (GNOME extension contract, D-Bus, XWayland panel and paste, pointer monitor):
   done, `docs/superpowers/plans/2026-12-03-rust-linux.md`.
9. Packaging (Windows installer, .deb), side-by-side parity pass against Electron, cutover.
10. Multiple paired desktops.
