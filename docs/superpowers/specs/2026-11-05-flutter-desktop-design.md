# Clippy desktop on Flutter (Windows + Linux): design

| | |
|---|---|
| **Status** | Draft for the owner's review; decisions of 2026-11-06 applied |
| **Owner** | Parth |
| **Date** | 2026-11-05 |
| **Replaces** | The Electron desktop app (`desktop/`): on Linux from 0.5.0, on Windows from 0.6.0 |
| **Parity reference** | Tag `v0.4.2` (branch `release/0.4.2`): the app's behaviour is the spec wherever this document is silent |
| **Look reference** | [`reports/Clipboard manager UI survey.md`](../../../reports/Clipboard%20manager%20UI%20survey.md) |

Marked **[owner]** = decided by Parth. Marked **[my call]** = proposed by Claude and not objected to; easy to revisit. Marked **[open]** = waiting for Parth.

---

## 1. Why

Clippy has to run comfortably on a PC with 8 GB of RAM **[owner]**. Memory is the only reason for the rewrite **[owner]**. No feature is being added or changed because of the rewrite itself. Features change only where §4.2 says so.

What we measured on 2026-11-03, on the owner's Ubuntu 26.04 PC (NVIDIA), in an isolated headless GNOME session:

| | Memory at rest (PSS) | With a screenshot left on the clipboard |
|---|---|---|
| Electron Clippy 0.4.0 | ~390 MB | grows; it leaks ~10 MB per image read on X11 |
| Flutter test app (clipboard watcher, list, tray) | ~200 MB (~130 MB with Mesa graphics) | flat |
| Flutter test app after real use (2026-11-05: 500-clip strip shown, scrolled, hidden, 60 s rest, ×3) | ~255 MB on NVIDIA, ~160 MB on Mesa | levels off |

Electron's cost is mostly Chromium: several processes plus a renderer. The multi-GB growth that crashed Clippy (it reached 9–14 GB) is Chromium's X11 `clipboard.readImage` leak. A GTK or Win32 clipboard read in native code doesn't leak.

## 2. Goals

1. **Memory: one app, about 255 MB [owner, 2026-11-06].** Parth chose a single Flutter process over a split design, which measured ~30–60 MB at rest but opens the panel in 0.3–0.7 s.
   - **Budgets at rest:**
     - ≤ 260 MB on the reference PC (NVIDIA);
     - ≤ 190 MB on Mesa **[owner, 2026-11-06: raised from 180 MB]**. The Panel v2 UI costs ~10 MB more on Mesa than plan 1's bare strip, and settled at 180–183 MB after plan 2a;
     - ≤ 300 MB on Mesa with a phone paired **[owner, 2026-11-08]**. A ~13 MB block follows large phone transfers there; it read 179–200 MB since plan 6, over the 190 MB budget. The owner said 300–400 MB would also work;
     - **no growth** over a 24-hour soak that includes 50 copied screenshots.
   - **The spike measured** 246–257 MB on NVIDIA and 149–160 MB on Mesa. On NVIDIA the driver keeps ~45 MB after the first show whatever the app does.
   - **"At rest" means after real use.** Open the panel, scroll a 500-clip history with thumbnails, hide it, then wait 60 s. A fresh hidden launch isn't enough.
   - **The panel gives back its memory on hide** using the recipe in §5.5 rule 7, which the spike proved. Without it, memory crept round over round.
   - **Integrated graphics.** On Intel/AMD integrated GPUs, image memory lives in GPU buffers that PSS doesn't count. There the harness adds the per-client `drm-total-*` figures from `/proc/<pid>/fdinfo` **[my call]**.
   - **The measuring script goes into the repo** with the new app and is the official measure. It sums PSS across the app's processes in an isolated headless session. Today it exists only in a temp folder.
2. **All 14 parts of today's app in the first version** **[owner]** (§4.1), behaving as v0.4.2 does unless §4.2 changes them. The first version is Linux only; Windows follows as 0.6 **[owner]**.
3. **The new, quieter look** **[owner]** (§6), replacing the v0.4 look.
4. **A seamless upgrade.** The upgrade keeps history, favourites, settings, 2FA codes and phone pairing **[my call]**. The phone keeps syncing with no phone update.

## 3. Non-goals and anti-goals

**Non-goals:**
- **macOS.** It stays on the Electron app (0.4.x line) for now **[my call]**.
- **Windows in 0.5.** It follows as 0.6, once it can be tested on a real PC or VM **[owner]**. Until then Windows keeps the Electron build.
- **The Android app.** No changes; it must keep working against the new desktop app as it is.
- **New sync features or a new protocol.** The LAN protocol in `shared-protocol/README.md` is fixed.
- **Cloud accounts or internet sync.**
- **Native Wayland windows on GNOME.** Linux keeps running the window under XWayland (§5.3).

**Anti-goals.** Any of these makes it a failure even if every feature works:
- Memory creeps up over a day, or full-size images end up held in Dart or the GPU cache (§5.5).
- It still reads as "made by AI" (§6).
- An upgrade loses clips, favourites, 2FA secrets or the phone pairing.
- The phone needs an update to keep syncing.
- Any regression to the clipboard-image leak, which caused the self-closing crashes.

## 4. Scope

### 4.1 The 14 parts **[owner]**

Parity with v0.4.2. The Electron code is the reference for every detail, and [`2026-11-06-flutter-parity-inventory.md`](2026-11-06-flutter-parity-inventory.md) lists every behaviour (334 rows). The [roadmap](../plans/2026-11-06-flutter-desktop-roadmap.md) assigns each row to a milestone.

1. **Capture:** text, links, code, colours, emoji and images, with the source app. File clips arrive only from the phone; local copies never make one (v0.4.2 behaviour, corrected 2026-11-06).
2. **History:**
   - full-text search and filter by type;
   - favourites, kept forever, and pins;
   - a size limit.
3. **Panel:**
   - opened with a hotkey;
   - 4 selectable layouts (cards strip, mosaic, sectioned, spotlight), plus vertical, which the panel uses when docked left or right;
   - density, theme and accent;
   - position on screen and transparency.
4. **Pasting:**
   - Enter pastes into the previous app; a click selects;
   - a "paste last" hotkey;
   - multi-select with merge / paste-all.
5. **Preview and edit** a clip before pasting.
6. **Privacy:**
   - incognito mode with its own hotkey and auto-off timer;
   - skipping copies from password managers;
   - excluded apps;
   - skipping sensitive copies;
   - screen-share detection.
7. **Colour detail:**
   - HEX, RGB, HSL and OKLCH;
   - shades and a contrast check;
   - a screen colour-picker hotkey.
8. **Link previews:** page title and favicon (v0.4.2 never fetches a page image).
9. **2FA codes:**
   - live TOTP codes;
   - Ente Auth import, both plain and encrypted exports;
   - masking and clipboard auto-clear;
   - their own hotkey;
   - codes never become clips and never sync.
10. **Sound and notifications** on copy.
11. **Pairing and sync:**
    - pair by QR;
    - encrypted sync over the local network;
    - automatic text sync both ways;
    - several paired phones.
12. **File transfer:** images and files to and from the phone, up to 10 MB, with a progress banner.
13. **Tray and GNOME top-bar icon.** The GNOME extension also reports the front app, the clipboard change and the pointer's monitor, and does the paste on Wayland.
14. **Housekeeping:**
    - autostart and an update check;
    - crash reports, as today: on by default, with any choice already made kept;
    - the shortcuts sheet and onboarding hints.

### 4.2 Behaviour that changes

- **The look** **[owner]**: §6.
- **The panel opens on the monitor the mouse is on** **[owner]**, sized to that monitor. Electron 0.4.1+ already does this, via the extension's `io.clippy.Shell.PointerMonitor` on GNOME.
- **The screenshot tool** **[owner]**: in v1 as a 15th part, Linux only in 0.5 (§7).
- **Improvements from the UI survey** **[owner]**: the first group in §10 is in v1.

## 5. How it's built

### 5.1 Shape

**One Flutter app with two runners:**
- **Linux:** the GTK runner, `.deb`.
- **Windows:** the Win32 runner, an installer.

**Dart owns:**
- the UI;
- the history logic;
- settings;
- the sync client and server, from the shared package (§5.4).

**Native code owns everything that touches the OS or full-size pixels.** It lives in the runners, or in small FFI or method-channel plugins:

| Job | Linux | Windows |
|---|---|---|
| Clipboard change | GNOME extension `ClipboardChanged` D-Bus signal (as today), plus the GTK `owner-change` fallback under XWayland | `AddClipboardFormatListener` |
| Clipboard read | GTK; images decoded and thumbnailed natively | Win32 clipboard; WIC for images |
| Writing the clipboard | GTK; images offered as `image/png` | Win32 clipboard |
| Paste into the previous app | Extension `io.clippy.Shell.PasteChord` (as today) | `SendInput` |
| Front app / source app | Extension (as today) | `GetForegroundWindow` + process image name |
| Global hotkeys | GNOME custom keybindings → `io.clippy.App` D-Bus methods (as today, see `platform/linux/gnome-shortcut.ts`) | `RegisterHotKey` |
| Tray | Extension top-bar menu (as today; Electron has no Linux tray) | Notification-area icon |
| Pointer's monitor | Extension `PointerMonitor` | `GetCursorPos` + `MonitorFromPoint` |
| Secrets (2FA, pairing keys if moved) | libsecret | DPAPI or Credential Manager |
| Screen colour picker | as today (`platform/linux/color-picker.ts`) | none today; new if Windows parity is full |
| Autostart | `~/.config/autostart` entry with the XWayland flag | Run key / startup entry |

**Windows today is stopgaps, never tested on a Windows PC:**
- paste goes through PowerShell;
- there is no colour picker;
- there is no password-manager or screen-share detection;
- skipping sensitive copies is Linux-only.

Windows is 0.6 **[owner]**. Its scope and test setup are decided then. Until then, 0.5 keeps every OS-specific piece behind a per-OS seam, so Windows slots in without reshaping the app.

**Linux reach [my call]:** the Electron fallbacks below are part of parity, so they're ported. Testing is on GNOME 50, the reference, plus a GNOME 46 VM. KDE is best-effort.
- **What needs the extension:** the extension loads on GNOME 47–50. Electron has fallbacks for everything else: other paste tools, a second way to find the front app, a timed image re-check, and its own hotkeys.
- **Where that leaves people:** Ubuntu 24.04 (GNOME 46), 22.04 and KDE would be on those fallbacks.
- **Also on fallbacks:** the first session after any upgrade that changes the extension, until the user logs out and back in. There the panel falls back to the primary monitor.

**The D-Bus contract with the GNOME extension doesn't change.** The new app exports `io.clippy.App` at `/io/clippy/App` with the same methods. It calls `io.clippy.Shell` exactly as Electron does. The same extension serves both apps, so a user can move between 0.4.x and 0.5 without touching it.

### 5.2 Storage and upgrade

- **The database stays as it is.** Same SQLite schema (`desktop/electron/db.ts`) and same file:
  - Linux: `~/.config/clippy/clippy/clippy.db`;
  - Windows: the matching `%APPDATA%` path.

  Use it in place rather than copying, so a downgrade to 0.4.x still works **[my call]**. Any schema change in 0.5 must be additive.
- **Any database from 0.3.1 or 0.4.x must open.** The public release is 0.3.1, which has no `otp_codes` table and none of the v0.4 columns. Apply the same migrations v0.4.2's `db.ts` applies.
- **2FA secrets keep Electron's format, both ways** **[my call]**. They are stored as Electron `safeStorage` blobs in `otp_codes.secret_enc`. The new app reimplements that format natively, for reading and writing:
  - on Linux, a key from the Secret Service item Electron created for this app, with `v10`/`v11`-prefixed AES-CBC blobs;
  - on Windows, a DPAPI-wrapped key in Electron's `Local State` file.

  Then no conversion step is needed, and a downgrade to 0.4.x keeps every code, including ones added in 0.5. The builder must confirm the exact formats against the Electron version in `desktop/package.json`, with real blobs from a test profile. Never test against the owner's profile. If a blob can't be decrypted, show that code as "needs re-import" rather than dropping it silently.
- **Pairing survives untouched.** The device identity and paired devices live in the same database. Check whether any of it is in safeStorage too; if so, convert it the same way.

### 5.3 Window

- **Linux runs the window under XWayland** (`GDK_BACKEND=x11`, set by the launcher and the autostart entry). GNOME doesn't let native Wayland clients place their own windows, and the panel must sit flush on a screen edge of the right monitor.
- **The panel is a frameless, non-resizable window**, re-anchored every time it opens:
  - **Monitor:** the one the pointer is on (§4.2).
  - **Size:** that monitor's full width (top or bottom) or full height (left or right).
  - **Re-measured on every open:** 0.3.1 cached the width at launch, which broke after a layout change. Electron 0.4.0 fixed that, and the regression loop in §8 covers it.
- **Clicking outside hides it**, as today.

### 5.4 Sync

**`mobile/` isn't touched in v1** **[my call]**:
- Only `crypto_service` and `envelope` in the phone app are platform-neutral. The rest depends on Android packages.
- The phone is only a client. The desktop is the server, so its side must be ported from Electron's `desktop/electron/sync/` anyway.

**The desktop app carries its own protocol code:**
- the frame crypto and envelope, ported from the phone's Dart;
- the server, ported from Electron:
  - it listens on TCP 43117 and advertises `_clippy._tcp`;
  - pairing, the outbox, and clipboard and file-transfer plugins;
  - files go as encrypted chunks over the WebSocket, as today.

A shared package can come after v1.

**Wire compatibility with Electron v0.4.2 is the test.** The new app must pair and sync with both the released phone app (0.3.1) and `mobile/` at 0.4.0. The two differ in what HELLO carries.

### 5.5 Memory rules

These come from the spikes. Break one and the budget goes.

1. **Full-size images are never decoded in Dart or drawn by Flutter.**
   - Encoded bytes (PNG, file contents) may pass through Dart as opaque buffers, to store, send or chunk **[my call]**.
   - Decoded full-size pixels and full-size GPU textures may not.
   - Native code cuts thumbnails, at most 320 px. The test app does this.
   - Previews are decoded at the size they're shown.
2. **Image clipboard reads happen only on a change event**, never on a timer.
3. **Images go on the clipboard as encoded PNG bytes**, not decoded pixels.
4. **Whatever needs decoded full-size pixels is done in native code**: writing an image to the clipboard in other formats, a colour pick from an image, and the screenshot editor's final render. Free the memory deterministically and call `malloc_trim` on Linux.

   Flutter's GPU path isn't safe for this. In the test app, repeated 2560×1440 edits settled about 100 MB above the resting level, and capping Flutter's resource cache didn't help.
5. **Lists are lazy.** Only visible cards build, and the history list isn't kept in memory beyond a page or two.
6. **Memory is part of the definition of done** (§8).
7. **On hide, give the panel's memory back.** The spike's best arm ("e") runs these steps in order:
   1. Unmount the panel's widget tree and await a frame.
   2. Clear `imageCache` and its live images.
   3. Shrink the window to 1×1 and render one frame, so the full-width surfaces are reallocated small.
   4. Set `Skia.setResourceCacheMaxBytes` to 0 while hidden. Restore it on show.
   5. Hide the window.
   6. Call `malloc_trim(0)`.

   Without these steps, memory crept up round over round (Mesa 250 → 259 → 281 MB). The spike's harness and logs are in `~/WebstormProjects/ext/clippy-spike/tool/`.

## 6. Look **[owner]**

**Direction:** "quiet the chrome, let clips lead". The survey report has the reasoning, the token table and the per-layout references. The essentials:

- **Monochrome chrome.**
  - Bone `#ECECF1` at a few opacities on black (OLED) or near-black.
  - Text contrast meets WCAG AA. Today's tertiary `#5C5C6B` at 3.2:1 fails.
- **Colour only from content and state.**
  - **Content:** thumbnails, colour swatches, site icons.
  - **State:** sync failed, incognito on, a 2FA code about to expire, an error.
  - No per-type colours.
- **Drop the v0.4 tells:**
  - the Geist / Geist Mono fonts;
  - all-caps tinted type pills;
  - an outline star on every card;
  - identical bordered cards;
  - stock icons such as the Shield for codes;
  - a 9-chip filter row with counts;
  - a 7-keycap footer.
- **Platform fit:**
  - the platform font: the GTK system font on Linux, Segoe UI Variable on Windows;
  - radii 8 / 4 / 0;
  - sentence case.
- **Theme and accent settings stay**, applied within this direction.

Mockups come before the UI is built (plan step 1). They are reviewed in a browser tab against the owner's live theme: OLED, Bone accent.

### 6.1 The chosen design: Panel v2 **[owner, 2026-11-06]**

The owner designed the panel in Claude Design (project "Clippy design brief"). [`2026-11-06-design-extract.md`](2026-11-06-design-extract.md) records it exactly.
- **What's built:** `Clippy Panel v2` (direction "2a+2c"): uniform filled cards with a band in the source app's colour, and the selected clip expanding in place into an inverted "stage". It is **built as designed**, and where it differs from §6 above and the brief's §3 tokens, v2 wins. The differences: card fill and border, 8 px card radius, a 2 px selection ring, unselected text at 100%, 28 px stage titles, app-colour bands. Only accessibility fixes are kept on top: text contrast and a visible focus state.
- **Screens the designs don't cover:** Settings, 2FA codes, pairing, the screenshot editor and the top-bar menu are designed by Claude in v2's style from the brief, each in its milestone.
- **Data the designs show but history doesn't store** (copy counts, first and last copied, per-clip delivery, colour names, file kinds, Undo on merge): the slot is hidden. No schema change for it.

## 7. Screenshot tool **[owner]: in v1, Linux only in 0.5**

A throwaway prototype (`~/WebstormProjects/ext/clippy-spike/`) proved the Linux flow:

1. Open GNOME's own screenshot picker through the desktop portal (`org.freedesktop.portal.Screenshot`, interactive).
2. Open the shot in an editor with pen and highlighter, four colours and undo.
3. Copy as `image/png` (Enter) or save next to the original (Ctrl+S).

**In v1:**
- **Linux capture [my call]:**
  - **First choice:** spike the GNOME extension taking the shot inside the shell, which avoids the portal's side effects.
  - **Fallback:** the portal route. It always saves a file to `~/Pictures/Screenshots` and puts the unmarked shot on the clipboard. Clippy must then skip the clipboard copy of a capture it asked for, so one capture makes one clip.
- **Ways in [my call]:**
  - a "Take screenshot…" item in the top-bar menu;
  - an action in the panel;
  - an optional hotkey, unset by default like the colour picker's.
- **Final render:** done natively (§5.5 rule 4). The editor shows a screen-size preview.
- **Windows capture:** with Windows in 0.6: Windows.Graphics.Capture or a GDI grab with Clippy's own area picker.

## 8. Verification

- **Memory.**
  - Use the isolated harness: headless mutter, own HOME / XDG / runtime dir / session bus. It sums PSS across the app's processes.
  - Gates: at rest under 250 MB, and a 24-hour soak with 50 screenshots copied shows no upward trend.
  - Run on NVIDIA and on Mesa.
  - On Intel/AMD integrated graphics, add the `drm-total-*` fdinfo figures (§2).
  - On Windows (0.6), measure private working set over the same script.
- **Panel placement loop.**
  - The isolated session has two virtual monitors (2560×1440 and 1920×1080). The layout switches with `ApplyMonitorsConfig`, and a fake `io.clippy.Shell` answers `PointerMonitor`.
  - `xwininfo` must show the panel at the expected size and position.
  - It exists for Electron 0.4.1+ in `~/WebstormProjects/ext/clippy-spike/tool/electron-loops/` (outside git); port it into the repo.
- **Protocol.**
  - Pair and sync the unchanged Android app with the new desktop app.
  - Run the same script against Electron v0.4.2 to confirm the expected behaviour.
- **Parity.** Walk `docs/test-checklist.md` plus a feature-by-feature pass of §4.1 on Linux. Windows gets the same pass in 0.6.
- **Upgrade.** Install 0.5 over a v0.4.2 test profile that has clips, favourites, 2FA codes (secrets!) and a pairing. Everything must still be there and the codes must still generate.
- **Safety for test runs.** Never run a dev build in the owner's desktop session and never script the owner's live Clippy. Isolated runs must:
  - set HOME, XDG_CONFIG_HOME, XDG_DATA_HOME, XDG_CACHE_HOME and XDG_RUNTIME_DIR (mode 700), plus `GSETTINGS_BACKEND=memory`;
  - unmount the private document portal (`fusermount3 -u …/run/doc`) before deleting the temp dir.

## 9. Rollout **[my call]**

- **Version 0.5.0, Linux only [owner].**
  - Same Debian package name, `clippy`, so `apt install` replaces 0.4.x.
  - Windows follows as 0.6.0, with an installer that upgrades the existing Electron install.
- The GNOME extension ships inside the package, as now. Its `version-name` is bumped only if its files change. (The app now compares file contents, not the version, since the 0.4.0 fix.)
- **macOS stays at its last Electron build.** The Mac installer has 0 downloads. **[my call]**
- **Electron's update check reads GitHub's latest release.** On Mac, and on Windows until 0.6, it must never offer a release that has no build for that OS. **[my call]**
- **Releases so far:** the latest public release is 0.3.1 (`.deb` 24 downloads, Android 22, Windows 0, Mac 0). 0.4.x has only been built locally. Whether v0.4.2 is published before 0.5 is **[open]** (not blocking the plan). Either way, 0.5 must upgrade from 0.3.1 data (§5.2).
- **Parity reference:** done. Tag `v0.4.2` on branch `release/0.4.2`, committed 2026-11-06 **[owner]**.

## 10. Survey improvements **[owner]: the first group is in v1**

**First group, in v1:**
- Typing searches straight away; the search box is focused on open.
- Shift+Enter pastes as plain text.
- Ctrl+1–9 pastes the nth clip.
- Type, app and device filters as tokens inside the search box, replacing the 9-chip row.
- A contextual action bar plus a Ctrl+K palette for everything else.
- A visible "didn't reach the phone" state with retry.
- Masked secrets never sync.

**Later, after v1:**
- text recognition (OCR) on screenshots;
- a "paste next" stack;
- time-based retention instead of a fixed 500;
- encrypting history at rest;
- sound on copy off by default;
- the name clash with another "Clippy" on Flathub.

**Hotkeys to avoid as defaults:** Win+V, Win+Shift+V, Ctrl+\`, and Ctrl+Shift+I (browser devtools).

## 11. Left to the builder

- **Choices:**
  - the state-management approach;
  - the SQLite package (FFI `sqlite3` is fine);
  - the HTTP / WebSocket server package;
  - the Windows installer technology.
- **Code layout**, beyond the shared sync package.
- **How native pieces are packaged:** runner code vs plugins vs FFI.
- **The order of work**, as long as the memory harness exists before the UI grows. Measure at every step, not at the end.
