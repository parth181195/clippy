# Clippy in Rust on Linux (MIGRATION.md phase 8)

> Executed natively, task by task, on `feat/rust-linux` (from `main` at 72f533f).

**Goal:** the Rust + GPUI app does on GNOME what Clippy 0.5 (`desktop_flutter/`) does there. One-to-one; nothing redesigned.

**Spec:** `desktop-rs/MIGRATION.md`; the 0.5 files named in each task; `docs/superpowers/specs/2026-11-06-flutter-parity-inventory.md`.

## Calls

1. **XWayland, as 0.5.** GNOME gives a Wayland window no position, focus or keep-above. GPUI is started on X11 explicitly
   (`GraphicalEnvironment` without `wayland_display`); the process keeps `WAYLAND_DISPLAY`, so apps it opens don't change.
2. **A managed window.** GPUI's X11 `PopUp` is override-redirect: GNOME gives it no keyboard focus and no FocusOut. The
   panel is created as a 1 × 1 `PopUp` (GPUI maps every window it creates, so nothing flashes and focus isn't taken),
   unmapped at once, then made an ordinary frameless window. Shown, placed and hidden by its X window id, on a connection
   of ours, as the HWND is on Windows.
3. **Same contract.** `io.clippy.App` / `io.clippy.Shell`, the same GNOME custom keybindings, the same extension, the same
   keyring item and `clippy.db`. Claiming `io.clippy.App` is the single-instance check: Electron, Flutter and Rust never
   run together on one profile.
4. **Channels.** Only stable uses `io.clippy.App`, writes keybindings and autostart, and installs the extension. Dev and
   preview use `io.clippy.App.Dev` / `.Preview` and leave the desktop alone.
5. **`clippy-platform/src/linux/` exports the Windows module's names** where the job is the same, so most
   `#[cfg(windows)]` gates go away. Windows code paths are only added to.
6. **Tests are 0.5's `desktop_flutter/tool/it/*.sh`,** run with `CLIPPY_APP=<stable-channel build>`. The app prints 0.5's log
   lines. It never runs outside `session.sh`. `CLIPPY_ISOLATED=1`: no crash reports, no update check.

## Tasks

| # | What | 0.5's source | Check |
|---|---|---|---|
| 1 | Compile and start: XDG profile, bus name, `prepare`, isolation guard | `app_service.dart`, `args.dart` | `cargo test`; dbus.sh (names, second instance) |
| 2 | Window: monitors, geometry, show, hide, focus | `panel_window.dart`, `geometry.dart`, `screen_channel.cc` | placement.sh, focus.sh |
| 3 | Clipboard: watch, read, write; paste | `clipboard_channel.cc`, `watcher.dart`, `paste_service.dart`, `focused_app.dart` | clipboard.sh, dbus.sh, paste.sh |
| 4 | Codes: Secret Service, safeStorage v11 | `secret_service.dart`, `safe_storage.dart` | codes.sh |
| 5 | Shortcuts, extension, autostart | `gnome_shortcuts.dart`, `extension_upkeep.dart`, `autostart.dart` | shortcuts.sh, extension.sh |
| 6 | Portal colour picker and screenshot | `portal_request.dart`, `colour_picker.dart`, `portal_shots.dart`, `screenshot_flow.dart` | screenshot.sh |
| 7 | Notifications, sound, open, password apps, defaults, words | `copy_feedback.dart`, `password_apps.dart`, `open_clip.dart`, `copy.dart` | unit tests |
| 8 | Sync | `sync/` | `cargo test -p clippy-sync` and sync.sh, inside netns.sh only |
| 9 | Memory at rest and idle CPU | `tool/mem` | ≤ 300 MB |

Not here: the screenshot shell route (waits for the owner), packaging a .deb and cutover (phase 9), several desktops (10).

## Global constraints

- The owner's Clippy is live in this session: nothing here runs the app, binds 43117, uses mDNS, or touches dconf or the
  keyring outside the isolated session. `cargo test -p clippy-sync` only inside `netns.sh`. `live_release` is never run.
- Hand-formatted; no `cargo fmt` over whole files. No warnings on either system.
- A Windows build by the owner before this merges to `main`.

## Ledger
