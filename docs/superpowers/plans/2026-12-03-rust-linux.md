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

| Task | Commits | Notes |
|---|---|---|
| 1, 2 | 197c9a9 | XWayland (Call 1); the panel is an ordinary frameless window restyled by its X id (Call 2) |
| 3 | 959f0fc | wl-copy/wl-paste can't be tested headless |
| 4 | fea1cbf | dev and preview have their own bus name and keyring item |
| 5, 7 | e8bf033 | |
| 6 | 1a67542 | Portal route only |
| 8 | db398a1, 2c74826 | Found through Avahi; `mdns-sd` is now a dependency off Linux only. 0.5's upgrade test passes |
| Parity | 685d831, c3762fa, d8d90be, 4106df8 | Compared with 0.5 screen by screen. The screenshot editor was not compared |
| 9 | 4996646 | Below |

**Task 9, one machine (VMware SVGA3D, Mesa GL), 500 clips, `tool/it/mem.sh`:**

| | Before 4996646 | 4996646 | 0.5 |
|---|---|---|---|
| Hidden, never shown | 264 MB | 96 MB | 78 MB |
| At rest after use | 350 MB | 116 MB | 103 MB |
| CPU in 20 s, hidden (10 ms ticks) | 22 | 17 | 15 |
| CPU in 20 s, panel open | 274 | 39 | 30 |

- The cause was one thing: every card of the history was built each frame (56 ms with 500 clips, 8 ms with 12), and the
  caret redraws twice a second. Lists now build what is near the view, as 0.5's do. Renders before and after are the same
  in all five layouts but for the caret.
- The owner's limit for this app is 400 MB (2026-12-03). The CPU marks in `mem.sh` (25 and 60) are not the owner's: they
  sit above 0.5's 15 and 30. The hidden mark was first 10, which 0.5 fails too.
- 0.5's run had five rounds and failed the script's typing check in four of them, cause unknown, so its figures are a
  guide. Not measured on NVIDIA, on real hardware, or on Windows.
- **Text:** GPUI has no letter spacing, so 0.5's 0.25 px can't be matched.
- **Accessibility:** a screen reader gets a code's issuer and account, not its digits.

**Every check on 4996646's build (2026-12-03):** unit tests: core 47, platform 27, desktop 65 (2 ignored), sync 14 and 2
(in `netns.sh`). Scripts, all passing: placement and screenshot (two monitors), panel (1920x1080), focus, dbus, paste,
capture, codes, extension, backfill, shortcuts (`--dconf`), upgrade, sync in full, and this port's clipboard, window, a11y,
keys and mem. Not checked: the Windows side doesn't compile here (its Rust target isn't installed).

**Corrections to Task 9, after 4996646:**

- 116 MB at rest only covered the newest clips. After walking all 500 it rested at 219 MB: nothing was released on a hide,
  and GPUI kept the image of a deleted clip too, about 0.35 MB each, for as long as the app ran. Images are now released on
  a hide, as 0.5's. Six walks then rest at 131, 136, 126, 121, 121 and 131 MB, with the peak steady at 220. Over 30 ordinary
  rounds it went from 117 to 128 MB, the last 21 rounds adding about 2.
- Single CPU readings vary from run to run: 17 to 27 ticks hidden and 38 to 55 shown (0.5 once: 15 and 30). It does not
  grow with use. `mem.sh`'s marks are 40 and 80, and are not the owner's.
- The code digits were 1 px too far apart in 4106df8. At 34 px they are now within 1 px of 0.5's; the docked 28 px ones are
  not measured. The strip's scroll bar differs from 0.5's when scrolled: 0.5 estimates the length of cards not yet built.
- The checks above ran on 4996646. This commit was checked with the unit tests, renders of all five layouts and `mem.sh`
  (before the digits), not with every script.
