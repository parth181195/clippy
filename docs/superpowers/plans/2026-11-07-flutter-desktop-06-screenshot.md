# Flutter desktop M6: the screenshot tool — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Spec §7's screenshot tool on Linux:
- capture with GNOME's own picker through the portal, or inside the shell if the spike earns it;
- an editor with pen, highlighter, four colours and undo;
- Enter copies the result as `image/png` and makes one clip, and Ctrl+S saves it next to the original;
- reached from the top-bar menu, Ctrl+K, or an optional shortcut.

**Architecture:**
- **Capture:** a `ShotSource` interface. `PortalShots` always exists; `ShellShots` (the extension) joins only if Task 1 passes. While a portal capture runs, the watcher holds image reads, so GNOME's own clipboard copy never becomes a second clip.
- **Editor:** a third mode of the one window. Strokes are vectors in image pixels, in Dart. The shot shows as a preview that native code decodes at the canvas's size.
- **Render:** a new `clippy/shot` runner channel. Cairo draws the strokes on the full-size shot on a worker thread, encodes the PNG and a 320 px thumbnail, frees and trims. Dart only ever holds encoded PNG bytes.

**Tech Stack:** Flutter 3.41 Linux, `dbus`, GTK3 runner C++ with cairo and GdkPixbuf (already linked through GTK), gjs for the extension.

**Spec:**
- `docs/superpowers/specs/2026-11-05-flutter-desktop-design.md`:
  - §7 (the checklist, mapped at the end);
  - §5.5 rules 1–4 and 7;
  - §8;
  - §5.1.
- The roadmap:
  - M6's line;
  - "D-Bus contract additions";
  - plan 1's carried minor for M6.
- Brief §4E (the editor) and §4F (the top-bar menu).
- Panel v2 tokens and primitives (design extract §2).
- The editor has no design frame (extract §7.1 item 5). It's designed here in v2's language, under plan 2a's ruling.
- M6 has no inventory rows.

## Global Constraints

Plan 3's Global Constraints apply unchanged, plus:
- **Pixels (§5.5 rules 1, 4).**
  - Dart holds a shot only as encoded PNG bytes.
  - The preview is decoded natively at the size shown, never above 1:1.
  - The final render is native and off the GTK main thread; it frees its pixels, then calls `malloc_trim(0)`.
- **One capture makes at most one clip** (§7), and none while incognito is on.
- **D-Bus additions are additive** (§5.1). They are `io.clippy.App.TakeScreenshot()`, plus `io.clippy.Shell.CaptureArea()` only if Task 8 lands. Electron 0.4.x and the old extension keep working.
- **The extension:**
  - targets GNOME 47–50 and uses exported shell APIs only (no `_`-private members);
  - its `version-name` becomes `0.5.0`;
  - is never installed or enabled in the owner's session. Its checks run under gjs, or in the spike's isolated `gnome-shell --headless`.
- **No new native dependencies.** The portal route Recommends `xdg-desktop-portal-gnome` (a note for M7).

## Calls made for this plan **[my call]**

1. **Capture route: the portal is the baseline, and the spike decides whether a shell route goes in front of it.**
   - **Why the portal is always built (Task 3):** GNOME 46, KDE, a disabled extension, and the first session after an extension upgrade (§5.1) never see a new `io.clippy.Shell` method. Until Task 1 rules, every task assumes the portal.
   - **The call:**
     - `org.freedesktop.portal.Screenshot.Screenshot('', {handle_token, interactive: true, modal: true})`;
     - then the Request's `Response` within 5 min: 0 carries `uri`, 1 is cancelled, 2 failed.
     - First the panel hides (with its memory release), then 250 ms passes. This keeps the panel, and the top-bar menu's fade-out, out of the shot. The spike used 350 ms.
   - **Side effects** (GNOME 50 `ui/screenshot.js`, `_storeScreenshot`): GNOME puts the PNG on the clipboard, saves the same bytes to `~/Pictures/Screenshots/Screenshot From <date time>.png`, and shows "Screenshot captured". Call 2 handles the clipboard copy.
   - **Inside the shell (Task 1 spikes it; Task 8 builds it if the spike passes and the owner accepts its picker):**
     - **APIs:** `SelectArea` (exported from `resource:///org/gnome/shell/ui/screenshot.js`; `selectAsync()` returns a stage rectangle in physical px) and `Shell.Screenshot.screenshot_area(x, y, w, h, stream)`. Neither writes a file, touches the clipboard, or notifies.
     - **The cost:** it's a rubber band only. GNOME's own UI (area, window, screen) always reaches `_storeScreenshot`; avoiding that would mean patching the private `ScreenshotUI._saveScreenshot`.
     - **Choice:** made per capture. `ShellShots` when `io.clippy.Shell`'s introspection lists `CaptureArea`, else `PortalShots`.
2. **One capture, one clip.**
   - **The ordering problem:** GNOME sets the clipboard before it saves the file, so the raw copy usually reaches Clippy before the Response.
   - **The hold** (`ClipboardWatcher.holdImages()`) starts just before the portal call:
     - image reads wait; text is read and kept as usual;
     - on the Response, the waiting image is read once:
       - with the shot's size (from the file's PNG header, no decode), it's marked seen and dropped;
       - with any other size, it's captured;
     - a copy of the shot's size up to 2 s after the Response is skipped once;
     - a cancel, an error or 5 min releases the hold, and whatever waited is captured.
   - **Size, not hash:** Clippy stores re-encoded PNGs as v0.4.2 does (`readImage().toPNG()`), so a read never hashes like GNOME's file. The accepted loss is a same-size copy made while the modal picker is up.
   - **Which clip** goes in, through `CapturePipeline.storeOwnImage` (it prunes and notifies like a capture). Source `screenshot` shows as "Screenshot", with X§2.1's teal tile. Rule: history records what the capture leaves on the clipboard.

     | Editor outcome | Portal route | Shell route |
     |---|---|---|
     | Copied (Enter, Copy, or Ctrl C before closing) | the last copied render | the same |
     | Closed without copying (Esc, or Ctrl S then Esc) | GNOME's raw shot (the original bytes), only if the hold dropped its copy (`droppedShotCopy`); a portal that copied nothing (KDE, GNOME's `disable-save-to-disk`) gives none | none: the clipboard is untouched |
     | Picker cancelled | none | none |
     | Incognito on | none; the clipboard still gets the copy | the same |
3. **The editor lives in the one window**, since Flutter on Linux has one.
   - **Modes:** `PanelWindow` gains `hidden`, `panel` and `editor`, and the root swaps `PanelView` for `ShotEditorView`.
   - **Placement:**
     - centred on the pointer's monitor (`PointerMonitor`, as for the panel), sized by `editorLayout` (Call 8);
     - titled "Clippy screenshot" for Alt+Tab;
     - dragged by the toolbar's empty middle.
   - **While editing:**
     - focus loss doesn't hide it;
     - `TogglePanel`, `Show`, `OpenCodes` and `TakeScreenshot` raise and focus it;
     - `PasteLast` and `Hide` are logged and ignored.

     No call drops the marks.
   - **On close:** the panel's hide recipe (§5.5 rule 7), with `restore` taking the editor's size on open. The editor paints opaque even when the window has an RGBA visual.
4. **Preview and render, natively.**
   - **Reading:** the flow reads the shot's file once into an encoded `Uint8List` (rule 1 allows it). A shell-route temp file is deleted then.
   - **`clippy/shot`** (`linux/runner/shot_channel.cc`): each call runs on a GTask worker, frees its pixels, and trims after replying.
     - `preview(png, maxWidth, maxHeight)`: a GdkPixbuf decode, scaled to fit (never up), returned as a PNG at compression 1. Dart decodes it at most at canvas × device pixel ratio.
     - `render(png, strokes)`: a cairo surface from the PNG, then the strokes. Out come the PNG, a ≤ 320 px thumbnail and its SHA-256.
   - **Strokes on the wire, pinned on both sides:** `{tool: 0 pen | 1 highlighter, argb: int, width: double, points: Float32List [x0, y0, x1, y1, …]}`, in image pixels.
     - One path per stroke, so a highlighter crossing itself doesn't darken.
     - The pen: round caps and joins, at alpha 1.
     - The highlighter: square caps, round joins, at alpha 0.38 (`highlighterAlpha` on each side).
     - One point draws a dot.
   - **No marks:** Copy writes the original bytes, with no render.
   - **Too big:** over 32767 px on a side (cairo's limit) or over 100 MP gives "This screenshot is too large to edit".
5. **Tools and keys** (brief §4E). Bare keys are safe because the editor has no text field; the panel's chord rule (PX-18/PX-20) exists for its search box.

   | Action | Key |
   |---|---|
   | Pen / Highlighter | P / H |
   | Colour 1–4 | 1 2 3 4 |
   | Undo / Redo | Ctrl Z / Ctrl Shift Z or Ctrl Y |
   | Copy and close / copy, stay | Enter (or Copy) / Ctrl C |
   | Save | Ctrl S |
   | Close | Esc (Call 6) |

   - **Colours** (the spike's): red `#FF453A`, yellow `#FFD60A`, green `#32D74B` and blue `#0A84FF`. Each tool keeps its own; the pen starts red, the highlighter yellow.
   - **Widths are fixed on screen:** the pen 4 logical px and the highlighter 22, stored divided by the preview scale. There's no width control: the brief's toolbar has no slot for one.
   - **Redo** is keyboard-only, a stack that a new stroke clears.
   - **Repeats and focus:** action keys don't repeat (plan 2a). Enter or Space on a Tab-focused button presses that button (plan 2b).
6. **Copy, save, close.**
   - **Copy** writes the render as Clippy's own `image/png` (never captured) and remembers it as the session's clip. Ctrl C shows "Copied" for 2 s.
   - **Ctrl S, portal route:** next to the original, as `<stem> (annotated).png`, else `(annotated 2)`, and so on.
   - **Ctrl S, shell route (no original):** `<Pictures>/Screenshots/Screenshot From YYYY-MM-DD HH-MM-SS.png`, GNOME's pattern, else ` (2)`. Pictures comes from `user-dirs.dirs`, else `~/Pictures`.
   - **Repeat saves:** a later save in the same session overwrites the first save's file.
   - **Writing:** to `<name>.part`, then a rename. A failure shows "Couldn't save: <reason>", and the editor stays open.
   - **Esc:** closes at once when nothing is unsaved (no marks, or all copied or saved). Otherwise it shows "Esc again to discard your marks" for 3 s, and only a second Esc then closes.
   - **While rendering:** Copy reads "Copying…" and keys wait, so a second Enter makes no second clip.
7. **Ways in.**
   - **`io.clippy.App.TakeScreenshot()`:** ignored during a capture; focuses the editor while one is open.
   - **The top-bar menu:** "Take screenshot…" sits between "Toggle incognito" and the status line (brief §4F). It's shown only when `Introspect` on `/io/clippy/App` lists the method, checked on each menu open and in the 5 s status poll; Electron 0.4.x doesn't list it.
   - **Ctrl K:** "Take screenshot" in the Clippy group, with its chord as the hint. A cancelled pick from the panel brings the panel back, as Pick colour does. A capture that reaches the editor doesn't bring it back.
   - **The optional shortcut:**
     - "Take a screenshot" under Settings → Shortcuts → Optional, unset by default (`hotkey_screenshot`);
     - the GNOME binding `clippy-screenshot` calls `TakeScreenshot` and is appended after v0.4.2's five;
     - v0.4.2's `purgeLegacy` removes it on a downgrade;
     - the shortcuts sheet lists it under "Everything else" when it's set.
   - **Errors:**
     - shown as a notification (`dbusNotify`) from a shortcut or the menu, and a toast from the panel;
     - the messages are "Screenshots need the desktop portal" and "Couldn't open the screenshot".
8. **Layout and copy** (designed here, with v2's tokens).
   - **`editorLayout(shot, monitor)`:**
     - **Bounds:** at most 1200 × 800 logical (brief §4E), or 90% of the monitor (floored) if that's smaller; at least 640 × 240.
     - **Fit:** the shot fits (never enlarged) inside the window minus the 52 px toolbar and 12 px padding all round, and the window is rounded up.
     - **Examples:**
       - a 2560×1440 shot on a 2560×1440 monitor: scale 0.459375, canvas 1176 × 661.5, window 1200 × 738 at (680, 351);
       - a 400×300 shot: 1:1, window 640 × 376;
       - a 1366×768 shot on a 1366×768 monitor: window 1118 × 691.
   - **Window:** `--bg`, with a 1 px `rgba(fg,.14)` edge (the popover ring), because a frameless black window vanishes on a dark desktop.
   - **Toolbar:** 52 h, padding `0 12px`, gap 8, with a bottom hairline `--hl`.
     - **Left:**
       - Pen | Highlighter as `SettingsSegmented`, with tooltips "P" and "H";
       - then a 12 gap;
       - then four 20 px swatches, radius 4; the current one gets a 2 px `--ring` at offset 2. Tooltips "1"–"4".
     - **Middle:** the drag area, holding a caption at 12/400 `--t3`, or `--warnt` for warnings, middle-truncated. The captions:
       - "Copied";
       - "Saved to <file name>";
       - "Esc again to discard your marks";
       - "Couldn't save: <reason>";
       - "Copying…".
     - **Right:**
       - `TextBtn` "Undo" (tooltip "Ctrl Z · redo Ctrl Shift Z"; disabled: "Nothing to undo");
       - `TextBtn` "Save" ("Ctrl S · next to the original" or "Ctrl S · to Pictures/Screenshots");
       - `PrimaryBtn` "Copy" ("Enter · copies and closes").
   - **Canvas:** the preview centred, with a 1 px `rgba(fg,.13)` edge and `SystemMouseCursors.precise`; strokes draw live.
   - **Elsewhere:** the palette says "Take screenshot", Settings "Take a screenshot", and the menu "Take screenshot…".
9. **The carried minor** (plan 1: "re-encoded on the GTK main thread and hashed twice in Dart"):
   - **On the main thread:** image reads only fetch the raw target, `image/png` when offered, else the first type GdkPixbuf reads.
   - **On a worker:** the decode, the re-encode (kept for parity), the thumbnail and the SHA-256 (lowercase hex, as Dart's).
   - **Hashed once:** the watcher and `insertClip(contentHash:)` use that hash.
10. **Proving it headless.**
    - **A fake portal** (`tool/it/fake-portal.js`) owns `org.freedesktop.portal.Desktop` before the app starts; otherwise bus activation would start the real one. It mimics GNOME's order:
      - the file;
      - the same bytes on the clipboard (`clip_offer`);
      - the Response.
    - **Probes:** keys can't be injected, so `--shot-probe <dir>` drives the open editor through its model and actions. `--shot-render <dir>` renders with no window, for pixel checks.
    - **Memory:** `tool/mem/run.sh --shots` adds editor sessions to each round.
    - **Owner checks,** which need a real session:
      - the editor has focus after GNOME's picker closes;
      - the shell picker, by hand, if Task 8 lands.

### Drafting questions, settled **[my call]** (the owner asked for M3–M7 without check-ins)

1. **The capture route for 0.5 is the portal, and Tasks 1 and 8 (the shell spike and route) are deferred to after 0.5.** The shell route is a rubber band only, which gives up GNOME's window and screen modes. The portal's side effects are handled by Call 2: one capture makes one clip. GNOME's saved file stays, and it's where Ctrl S saves next to. Cost if wrong: a later spike, with nothing here to undo. This is recorded on the roadmap.
2. **Esc keeps GNOME's raw shot as the clip** when the hold dropped its copy: it's on the clipboard, and history records what's on the clipboard (Call 2).
3. **The owner's hand checks:** whether the editor has keyboard focus after GNOME's picker closes. They're in the final report.
4. **The editor keeps the brief's 1200 × 800 cap**, or 90% of the monitor if that's smaller.

## Review Focus

1. **Two clips, or none, from one capture.** GNOME's copy can land before or after the Response, the pick can be cancelled, or another copy can happen mid-pick. Exactly one clip comes out (none on a cancel), and an unrelated copy is kept (Task 3 tests).
2. **Lost marks.** These must lose nothing without a second Esc: an accidental Esc, the panel's chord, `PasteLast`, a second "Take screenshot", or clicking another window (Task 5 and Task 6 tests).
3. **The copy doesn't match the screen.** On a scaled preview or HiDPI, strokes land where drawn, at the drawn thickness, clamped to the image. This holds for 1×1, 300×4000 and 5120×1440 shots too (Task 4's pixel loop, Task 5's mapping tests).
4. **A stuck flow.** No portal, a portal error or the 5-min timeout must clear `busy`, end the hold, and bring the panel back if it was open, so a new capture can start (Task 6 tests).
5. **Memory after repeated edits.** Closing the editor disposes its preview image (Task 5 test). After 16 editor sessions the at-rest figure stays within budget, with no climb (Task 9 gate).

---

### Task 1: Spike — capture inside the shell (time-boxed)

**Files:**
- **Throwaway, outside git:** `~/WebstormProjects/ext/clippy-spike/shell-shot/` (a copy of `extension/` with `CaptureArea`, plus a runner).
- **In the repo:** only this plan's "Spike outcome" and, on a pass, the roadmap's D-Bus additions.

**Box:** one working day. Running out counts as a fail.

**Harness:**
- `gnome-shell --headless --wayland --virtual-monitor 2560x1440 --virtual-monitor 1920x1080` under `dbus-run-session`, with `session.sh`'s isolation (own HOME, XDG dirs and 0700 runtime dir; `GSETTINGS_BACKEND=memory`).
- The extension sits in `$XDG_DATA_HOME/gnome-shell/extensions/clippy@io.clippy`, enabled with `gnome-extensions enable` on that private bus. Never the owner's session.

**Candidate:** `io.clippy.Shell.CaptureArea() → (s path)`:
1. `await new SelectArea().selectAsync()`;
2. `new Shell.Screenshot().screenshot_area(…)` into `$XDG_RUNTIME_DIR/clippy/shot-<ms>.png` (0600).

Esc gives the error `io.clippy.Shell.Error.Cancelled`. A test-only `CaptureRect(iiii)` skips the picker.

- [ ] **A pass needs all of:**
  1. **Symbols:** `SelectArea` is exported by `ui/screenshot.js`, and `Shell.Screenshot.screenshot_area` exists, at gnome-shell tags 47.0, 48.0, 49.0 and 50.0 (read `js/ui/screenshot.js` at each; only 50 runs here).
  2. **No side effects:**
     - `CaptureRect` writes a non-blank PNG of exactly w × h physical px (a test window under it);
     - nothing appears under `$HOME/Pictures`;
     - a fake `io.clippy.App` counts no `ClipboardChanged`;
     - no notification shows.
  3. **The picker:**
     - covers both monitors;
     - Esc cancels with the error;
     - a drag returns its area;
     - what a plain click returns is noted.

     Drive it with `org.gnome.Mutter.RemoteDesktop` pointer and keysym calls, if that works within the box. Otherwise this becomes the owner's by-hand check: they install the spike's extension themselves if they choose. We never do.
  4. **Small:** at most 120 added lines in `extension.js`, with no `_`-private shell members.
  5. **The owner accepts the rubber band:** no window or screen mode, in return for no file, no extra clipboard copy and no "Screenshot captured".
- [ ] **Record "Spike outcome"** below:
  - pass or fail per criterion, with the 47–49 evidence;
  - on a pass, add `io.clippy.Shell.CaptureArea()` to the roadmap's D-Bus additions ("old extension → UnknownMethod → portal");
  - on a fail, mark Task 8 skipped.
- [ ] Commit `docs: plan 6's capture spike outcome`.

### Task 2: Image reads off the GTK main thread, hashed once (carried from plan 1)

**Files:**
- Modify:
  - `linux/runner/clipboard_channel.cc` (Call 9);
  - `lib/capture/clipboard_channel.dart`;
  - `lib/capture/watcher.dart`;
  - `lib/capture/pipeline.dart`;
  - `lib/data/clippy_db.dart`;
  - `lib/app/clipboard_probe.dart`;
  - `tool/it/clipboard.sh`;
  - `test/capture/fake_clipboard.dart`.
- Test: `test/capture/watcher_test.dart`, `test/data/clippy_db_test.dart`, and `test/capture/pipeline_test.dart` plus every other `ImageRead(` construction (the new required field)

**Interfaces:**
- Produces:
  ```dart
  ImageRead({required png, required thumb, required width, required height, required String sha256});
  InsertResult insertClip({..., String? contentHash});  // a given hash is stored as is; null hashes in Dart
  ```

- [x] **Tests:**
  - `the watcher dedupes images by the native hash`:
    - the same `sha256` with different `png` bytes emits once;
    - the same bytes with different hashes emit twice.
  - `insertClip stores a given contentHash and dedupes on it`: `'h'` is stored, and a second insert with `'h'` gives `wasNew == false`.
  - `clipboard.sh`:
    - a `readText` issued during a 2560×1440 `readImage` answers in < 100 ms (the probe logs the latency);
    - `image 2560x1440 thumb=320x180` still passes.
- [x] **Implement.** The pipeline passes `image.sha256` to `insertClip`.
- [x] Commit `fix(flutter): image reads off the GTK main thread, hashed once`.

### Task 3: The portal capture, and one capture → one clip

**Files:**
- Create:
  - `lib/shell/portal_request.dart` (the Request/Response round trip, moved out of `pickColour`);
  - `lib/shot/shot_source.dart`;
  - `lib/shot/portal_shots.dart`;
  - `lib/shot/png_info.dart`.
- Modify: `lib/shell/colour_picker.dart`, `lib/capture/watcher.dart`
- Test:
  - `test/shell/portal_request_test.dart`;
  - `test/shot/portal_shots_test.dart`;
  - `test/shot/png_info_test.dart`;
  - `test/capture/watcher_test.dart`;
  - `test/shell/colour_picker_test.dart`, which passes unchanged.

**Interfaces:**
- Produces:
  ```dart
  Future<PortalAnswer?> portalRequest(DBusClient bus, {required String interface, required String method,
      required List<DBusValue> args, required Map<String, DBusValue> options, required Duration timeout});
  class PortalAnswer { final int code; final Map<String, DBusValue> results; }  // null: no portal, or timeout
  sealed class ShotResult {}  // ShotTaken(String path, {bool temporary = false}), ShotCancelled(), ShotFailed(String reason)
  abstract interface class ShotSource { bool get leavesClipboardCopy; Future<ShotResult> capture(); }
  class PortalShots implements ShotSource { PortalShots(DBusClient bus, {Duration timeout = const Duration(minutes: 5)}); }
  (int, int)? pngSize(Uint8List bytes);  // the IHDR only; null if not a PNG
  ImageHold ClipboardWatcher.holdImages();
  class ImageHold {
    void end({(int, int)? shot});  // shot: the capture's size; omitted on a cancel or failure
    bool get droppedShotCopy;  // a copy of the shot's size was dropped, before the Response or in the 2 s after
  }
  ```

- [x] **Tests:**
  - **Portal** (a fake portal on a private `DBusServer`, as `colour_picker_test` does):
    - `a shot returns the uri's path, asked with interactive and modal`: the fixture URI is `file:///home/u/Pictures/Screenshots/Screenshot%20From%202026-11-07%2010-11-12%20%C3%A9.png`, and the path comes back decoded (`Uri.parse(uri).toFilePath()`), with spaces and the `é`;
    - `code 1 is ShotCancelled; code 2, no portal and no answer in time are ShotFailed`;
    - `a Response that beats the call's reply is still matched`.
  - `pngSize reads 2560x1440 from the header and refuses a JPEG`.
  - **The hold** (FakeClipboard; RF 1):
    - `the portal's copy before the Response is dropped when it has the shot's size`;
    - `the portal's copy up to 2 s after the Response is dropped once` (a third same-size copy is captured);
    - `a different-size image copied during the hold is captured when it ends`;
    - `text copied during the hold is captured at once`;
    - `a cancel releases a held image as a normal clip`;
    - `a portal that leaves no copy ends the hold with droppedShotCopy false`, and `droppedShotCopy` is true after either drop above;
    - `a hold left open ends itself after 5 minutes` (fake clock);
    - `no image is read on a timer while held` (`imageReads` counts change events and the one read at the end).
- [x] **Implement.**
- [x] Commit `feat(flutter): the portal screenshot, and one capture makes one clip`.

### Task 4: The native preview and render

**Files:**
- Create:
  - `linux/runner/shot_channel.cc` and `shot_channel.h`;
  - `lib/shot/shot_channel.dart`;
  - `lib/shot/stroke.dart`;
  - `tool/it/shot-render.sh`.
- Modify:
  - `linux/runner/CMakeLists.txt`;
  - `linux/runner/my_application.cc`;
  - `lib/app/args.dart` (`--shot-render <dir>`, in `testFlagGuard`);
  - `lib/main.dart` (the flag's branch, before the bus, like `--clipboard-probe`).
- Test: `test/shot/shot_channel_test.dart`, `test/app/args_test.dart`

**Interfaces:**
- Produces:
  ```dart
  enum ShotTool { pen, highlighter }
  const shotColours = [Color(0xFFFF453A), Color(0xFFFFD60A), Color(0xFF32D74B), Color(0xFF0A84FF)];
  const highlighterAlpha = 0.38;
  class ShotStroke { final ShotTool tool; final Color colour; final double width; final Float32List points; }  // image px
  class ShotChannel {
    Future<ShotPreview> preview(Uint8List png, {required int maxWidth, required int maxHeight});
    Future<ShotRender> render(Uint8List png, List<ShotStroke> strokes);
  }  // PlatformException 'unreadable' | 'too-large'
  class ShotPreview { final Uint8List png; final int width, height; }  // width, height: the source's
  class ShotRender { final Uint8List png, thumb; final int width, height; final String sha256; }
  ```

- [x] **Tests:**
  - **Dart side:**
    - `render sends each stroke as {tool, argb, width, points: Float32List} in image pixels` (mock channel);
    - replies decode into `ShotPreview` and `ShotRender`;
    - `'too-large'` becomes "This screenshot is too large to edit";
    - `--shot-render` is refused outside the harness.
  - **`shot-render.sh`** (PIL fixtures; RF 3):
    - **A 2560×1440 render:**
      - keeps its size;
      - the pen's centre pixel is `#FF453A` (±2);
      - the highlighter's centre is `round(base × 0.62 + yellow × 0.38)` (±2), with the same value where it crosses itself;
      - a pixel 40 px from any mark is unchanged.
    - **Thumbnail and preview:**
      - the thumbnail's longest side is 320;
      - `preview(…, 1176, 662)` fits within 1176 × 662;
      - a 400×300 preview stays 400×300.
    - **Odd sizes:** 1×1, 300×4000 and 5120×1440 render at their own size; 32768 px wide is refused.
- [x] **Implement:**
  - one GTask per call;
  - `cairo_image_surface_create_from_png_stream` in, `cairo_surface_write_to_png_stream` out;
  - free, then `malloc_trim(0)` on idle after the reply, as `clipboard_channel.cc` does.
- [x] Commit `feat(flutter): native screenshot preview and render`.

### Task 5: The editor

**Files:**
- Create:
  - `lib/shot/editor_model.dart`;
  - `lib/shot/editor_view.dart` (toolbar, canvas, painter, keys);
  - `lib/shot/editor_layout.dart`;
  - `test/shots/editor_shots_test.dart`: the fresh state, a highlighter over text, and "Saved to …", on OLED.
- Test: `test/shot/editor_model_test.dart`, `test/shot/editor_view_test.dart`, `test/shot/editor_layout_test.dart`

**Interfaces:**
- Consumes: Task 4's `ShotStroke`, `ShotTool`, `shotColours` and `highlighterAlpha`.
- Produces:
  ```dart
  ({Rect window, Size canvas, double scale}) editorLayout(Size shot, Rect monitor);
  class EditorModel extends ChangeNotifier {
    EditorModel({required Size shot, required double scale});  // canvas px per image px
    ShotTool get tool; Color colourOf(ShotTool t); void setTool(ShotTool t); void setColour(int index);
    void begin(Offset canvas); void extend(Offset canvas); void end();
    List<ShotStroke> get strokes; bool get canUndo; bool get canRedo; void undo(); void redo();
    bool get unsaved;  // marks since the last copy or save
    EditorStatus get status;  // idle, busy, copied, saved(name), confirmDiscard, error(message)
  }
  class EditorActions { final Future<void> Function({required bool close}) copy; final Future<void> Function() save, close; }
  class ShotEditorView extends StatefulWidget {  // owns preview; disposes it on unmount
    const ShotEditorView({required EditorModel model, required ui.Image preview, required bool hasOriginal,
        required EditorActions on});
  }
  ```

- [x] **Tests:**
  - **Layout:**
    - Call 8's three cases, exactly;
    - the window always fits the monitor;
    - a 300×4000 shot gets a 640 × 800 window.
  - **Model:**
    - at scale 0.459375, (100, 50) → (217.69, 108.84), and (−5, 9000) clamps to (0, 1440);
    - the pen stores 4 / 0.459375 ≈ 8.71 image px;
    - each tool keeps its colour, and 1–4 set the current tool's;
    - undo and redo work, and a new stroke clears redo;
    - `unsaved` is false after a copy or save, and true after the next mark.
  - **View** (RF 2):
    - P, H, 1–4, Ctrl Z, Ctrl Shift Z, Ctrl Y, Ctrl C, Ctrl S and Enter reach their actions, and a held Enter copies once;
    - Esc with nothing unsaved closes. With marks, it shows "Esc again to discard your marks", and only a second Esc within 3 s closes;
    - Enter on a Tab-focused Save saves;
    - a disabled Undo says "Nothing to undo";
    - `disposes its preview image on unmount` (`debugDisposed`; RF 5);
    - the painted stroke uses Task 4's widths, caps and alpha.
- [x] **Implement** with v2's `SettingsSegmented`, `TextBtn`, `PrimaryBtn` and `KeyTooltip`. The painter draws the preview scaled to the canvas, then each stroke as one path.
- [x] Commit `feat(flutter): the screenshot editor`.

### Task 6: The flow, and the window's editor mode

**Files:**
- Create: `lib/shot/screenshot_flow.dart`, `lib/shot/save_path.dart`
- Modify:
  - `lib/panel/panel_window.dart` (`WindowMode`, the editor's layout, show and close, and the calls while editing);
  - `lib/capture/pipeline.dart`;
  - `lib/main.dart` (the flow, and the root swapping views by mode).
- Test: `test/shot/screenshot_flow_test.dart`, `test/shot/save_path_test.dart`, `test/capture/pipeline_test.dart`

**Interfaces:**
- Consumes:
  - Task 3's `ShotSource`, `holdImages` and `pngSize`;
  - Task 4's `ShotChannel`;
  - Task 5's `EditorModel`, `editorLayout` and `EditorActions`;
  - `ClipboardChannel.writeImage` and `ClipboardChannel.thumbnail`.
- Produces:
  ```dart
  enum WindowMode { hidden, panel, editor }
  ValueListenable<WindowMode> get PanelWindow.mode;
  Future<({Rect window, Size canvas, double scale})> PanelWindow.layoutEditor(Size shot);  // the pointer's monitor
  Future<void> PanelWindow.showEditor(Rect window);  Future<void> PanelWindow.closeEditor();
  class EditorSession { final EditorModel model; final ui.Image preview; final bool hasOriginal; }
  class ScreenshotFlow {
    ScreenshotFlow({required Future<ShotSource> Function() source, required ClipboardWatcher watcher,
        required ShotChannel shots, required ClipboardChannel clipboard, required CapturePipeline pipeline,
        required PanelWindow window, required PanelModel model, required bool Function() incognito,
        required Notify notify, Duration settle = const Duration(milliseconds: 250),
        DateTime Function()? now, Map<String, String>? env});
    Future<void> take({bool fromPanel = false});  bool get busy;  bool get editing;  Future<void> focusEditor();
    ValueListenable<EditorSession?> get session;  EditorActions get actions;
  }
  int? CapturePipeline.storeOwnImage({required Uint8List png, required Uint8List thumb, required int width,
      required int height, String? sha256, required String sourceApp});  // inserts, thumbnails, notifies, prunes
  String annotatedPath({String? original, required String pictures, required DateTime now,
      required bool Function(String) exists});
  String picturesDir(Map<String, String> env);  // user-dirs.dirs, else $HOME/Pictures
  ```

- [x] **Tests:**
  - **Order** (RF 4), with the window opening only after the capture returns:
    1. hide the panel;
    2. 250 ms;
    3. hold;
    4. capture;
    5. read the file;
    6. end the hold with the shot's size;
    7. open the editor.
  - **One clip** (Call 2's table):
    - Enter gives one clip, the render, from `screenshot`;
    - Esc stores the original bytes (thumbnail from `ClipboardChannel.thumbnail`) only when the hold dropped a copy (`droppedShotCopy`);
    - Esc gives none when the portal left no copy, or when the source's `leavesClipboardCopy == false` (no hold); a cancel gives none;
    - incognito gives none, while the clipboard still gets the copy;
    - an identical clip already in history adds no row;
    - `storeOwnImage` prunes to the history size.
  - **Stuck** (RF 4):
    - no portal gives `ShotFailed`, which shows a toast from the panel or a notification otherwise;
    - after it, `busy` is false, the hold has ended, and the panel is back if it was open;
    - a cancel brings the panel back only when the capture came from it.
  - **While editing** (RF 2):
    - `take` focuses the editor and starts nothing;
    - a `take` during a capture is ignored;
    - blur, `show`, `toggle`, `hide` and `hideForPaste` leave the editor as it is.
  - **Save:**
    - `…/Screenshot From 2026-11-07 10-11-12.png` → `… (annotated).png`, then `(annotated 2)`;
    - with no original: `<Pictures>/Screenshots/Screenshot From 2026-11-07 10-11-12.png`;
    - `XDG_PICTURES_DIR="$HOME/Bilder"` is honoured;
    - a second save overwrites the first's file;
    - a read-only folder gives "Couldn't save: Permission denied", with the editor still open;
    - no `.part` is left behind.
  - **No marks:** Enter copies the original bytes without calling `render`.
  - **A `ShotTaken(temporary: true)`** file is deleted once read.
- [x] **Implement.** While editing:
  - `onWindowBlur` does nothing;
  - `show` and `toggle` focus the editor;
  - `hide` and `hideForPaste` return.

  `closeEditor` runs `PanelMemory.release`, then hides.
- [x] Commit `feat(flutter): capture, edit, copy or save`.

### Task 7: Ways in: D-Bus, the top bar, Ctrl K, the shortcut

**Files:**
- Create:
  - `extension/introspect.js` (`listsMethod(xml, iface, name)`, Gio only, no shell imports);
  - `extension/test/introspect.test.js`.
- Modify:
  - `lib/shell/app_service.dart` (the comment becomes "v0.4.2's contract, plus M6's TakeScreenshot (additive)");
  - `lib/panel/panel_callbacks.dart`, `lib/panel/palette.dart`, `lib/panel/shortcuts_sheet.dart`;
  - `lib/data/settings.dart` (`hotkeyScreenshot` → `hotkey_screenshot`, default `''`);
  - `lib/settings/shortcuts_section.dart`, `lib/shell/gnome_shortcuts.dart`;
  - `lib/main.dart`;
  - `tool/it/dbus.sh` (the exact METHODS string gains `TakeScreenshot`);
  - `extension/extension.js`;
  - `extension/metadata.json` (`version-name` `0.5.0`);
  - `extension/Makefile` (`pack` lists `introspect.js`; a `test` target).
- Test:
  - `test/shell/app_service_test.dart`;
  - `test/panel/menus_test.dart`;
  - `test/settings/shortcuts_test.dart`;
  - `test/shell/gnome_shortcuts_test.dart`;
  - `test/data/settings_test.dart`.

**Interfaces:**
- Consumes: `ScreenshotFlow.take` (Task 6).
- Produces:
  - `AppHandlers.onTakeScreenshot`;
  - `PanelCallbacks.takeScreenshot`;
  - `Settings.hotkeyScreenshot`;
  - `shortcutActions['screenshot'] == 'TakeScreenshot'`, also in `optionalShortcuts`.

- [x] **Tests:**
  - **D-Bus:**
    - `exports exactly the v0.4.2 io.clippy.App methods plus TakeScreenshot()`;
    - `TakeScreenshot` reaches its handler.
  - **Ctrl K:** "Take screenshot" sits in the Clippy group, closes the palette and calls `takeScreenshot`. Its hint is the chord, when one is set.
  - **Shortcuts:**
    - the row is under Optional, with Clear;
    - `hotkey_screenshot` round-trips;
    - an empty chord removes `clippy-screenshot`;
    - a set chord writes name `'Clippy: screenshot'` and command `'gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method io.clippy.App.TakeScreenshot'`, after the five v0.4.2 actions;
    - the sheet lists it only when it's set.
  - **Extension** (`make -C extension test`, gjs): `listsMethod` is true for the app's XML, and false for v0.4.2's XML and for garbage.
- [x] **Implement.** The extension's item:
  - sits after "Toggle incognito", hidden at first;
  - runs `Introspect` on each menu open, and in `_refreshStatus` while the name has an owner, and shows when the method is listed;
  - calls `TakeScreenshot` when activated.
- [x] Commit `feat(flutter): take a screenshot from the top bar, Ctrl K or a shortcut`.

### Task 8: Capture inside the shell (only if Task 1 passed)

**Files:**
- Create: `lib/shot/shell_shots.dart`
- Modify:
  - `extension/extension.js` (`CaptureArea`, the spike's code tidied);
  - `lib/shell/shell_client.dart`;
  - `lib/main.dart` (the source is chosen per capture);
  - `tool/it/fake-shell.js` (`--capture <png>`);
  - `tool/it/screenshot.sh`.
- Test: `test/shot/shell_shots_test.dart`

**Interfaces:**
- Produces:
  ```dart
  Future<bool> ShellClient.lists(String method);  // Introspect on /io/clippy/Shell, 150 ms; false on any error
  Future<String> ShellClient.captureArea({Duration timeout = const Duration(minutes: 5)});  // the PNG's path
  class ShotCancelledException implements Exception {}  // thrown by captureArea on io.clippy.Shell.Error.Cancelled
  class ShellShots implements ShotSource { ... }  // leavesClipboardCopy == false; ShotTaken(temporary: true)
  ```

- [ ] **Tests:**
  - the shell is used when it lists `CaptureArea`; otherwise the portal is (`fake-shell --old`, and with no shell);
  - `Cancelled` gives `ShotCancelled`, and a timeout `ShotFailed`;
  - `screenshot.sh` gives one clip, with no hold, and the 0600 temp file is gone once read.
- [ ] **Implement.** The extension's method:
  - `SelectArea`, then `screenshot_area` into `$XDG_RUNTIME_DIR/clippy/shot-<ms>.png` (0600);
  - plays GNOME's `screen-capture` sound;
  - takes the monitor under the pointer for an area under 8 × 8 px (a click).
- [ ] Commit `feat: capture screenshots inside the shell`.

### Task 9: Wire, verify, evidence

**Files:**
- Create:
  - `tool/it/fake-portal.js`, with modes `ok`, `late` (Response first, clipboard 800 ms later), `cancel` and `nocopy` (the file and the Response only). Owning `org.freedesktop.portal.Desktop` takes every portal interface, and the Flutter embedder reads `org.freedesktop.portal.Settings` at start. So the fake also answers `ReadAll`, `Read` and `ReadOne` with what the real portal returns in an isolated session (captured once with `gdbus call … ReadAll` and checked in). `screenshot.sh` then starts the app the way every other loop does.
  - `tool/it/screenshot.sh`.
- Modify:
  - `lib/app/args.dart` (`--shot-probe <dir>`, guarded; steps from `<dir>/steps`);
  - `lib/main.dart`;
  - `lib/panel/mem_selftest.dart` (`CLIPPY_MEM_SHOTS`, with a test-only `FileShots`);
  - `tool/mem/run.sh` (`--shots`, and its fixtures);
  - `tool/it/session.sh` (passes `CLIPPY_MEM_SHOTS`);
  - `tool/mem/README.md`;
  - the roadmap.

- [x] **`screenshot.sh`.** Setup: monitors `2560x1440,1920x1080`; fake-shell answers the 1920 one; the fake portal starts first.
  - **`TakeScreenshot` with portal `ok`, steps `strokes; save; copy`:**
    - **Window:** `xwininfo -name 'Clippy screenshot'` matches `editorLayout` on the 1920 monitor. The logged preview is ≤ canvas × DPR.
    - **Pixels:** the annotated file in `~/Pictures/Screenshots` and the clipboard's `image/png` both have the fixture's size and Task 4's pixels.
    - **History:** exactly one image clip, from `screenshot`. The log shows the hold dropping the portal's copy, and no `[capture] emitted image`.
  - **Portal `late`:** one clip.
  - **`cancel`:** no editor and no clip.
  - **Steps `escape`:** one clip, the fixture's size, and no annotated file.
  - **Portal `nocopy`, steps `escape`:** no clip.
  - **`TogglePanel` while editing:** the editor keeps its geometry.
  - **Focus (`isFocused`):** logged, not gated.
- [x] **Run everything, alone** (nothing loading the CPU during gates):
  - `flutter test`, `analyze`, and `make -C extension test`;
  - every `tool/it` loop;
  - **the four existing gates, then in the same sitting `tool/mem/run.sh --shots --gate` and `--shots --mesa --gate`:**
    - **Workload:** 2 editor sessions a round × 8 rounds (16), alternating Enter and Esc, on a ~0.3 MB 2560×1440 UI-like fixture. Round 1 adds a 5120×1440 shot.
    - **Pass:** within budget (260 / 190), with no climb over 2 MB a round.
    - **Record** each `--shots` r8 against the plain run's (expect within ~8 MB; Mesa swings ±7). NVIDIA legacy already sits at 259–262 (plan 4), so an edge result there isn't M6's.
- [x] **Evidence:**
  - README's M6 row (plain and `--shots`);
  - this plan's checklist ticked;
  - **the roadmap:**
    - M6 done;
    - D-Bus additions (`TakeScreenshot` landed, plus `CaptureArea` if Task 8);
    - the carried minor ✓ (Task 2);
    - **M7's notes:**
      - Recommends `xdg-desktop-portal-gnome`;
      - extension 0.5.0 is installed by M7's upkeep;
      - the soak's 50 screenshots run as `CLIPPY_MEM_SHOTS` with longer rests;
  - **the owner checks in Call 10.**
- [x] Commit `feat(flutter): M6 wired in; evidence and memory gates`.

## Spec §7 checklist

| Spec | Task |
|---|---|
| §4.2: a 15th part, Linux only in 0.5 | all |
| §7.1: GNOME's own picker through the portal, interactive | 3 |
| §7.2: editor with pen and highlighter, four colours, undo | 5 |
| §7.3: copy as `image/png` (Enter) | 4, 6 |
| §7.3: save next to the original (Ctrl+S) | 6 |
| Capture, first choice: spike the extension taking the shot in the shell | 1, then 8 if it passes |
| Fallback: the portal; skip the clipboard copy of a capture Clippy asked for; one capture, one clip | 3, 6 |
| Ways in: "Take screenshot…" in the top-bar menu | 7 |
| Ways in: an action in the panel | 7 (Ctrl K) |
| Ways in: an optional hotkey, unset by default | 7 |
| Final render natively (§5.5 rule 4) | 4 |
| The editor shows a screen-size preview | 4, 5 |
| Windows capture | 0.6 (the `ShotSource` seam, Task 3) |
| §5.5 rule 1: no full-size pixels in Dart; previews decoded at the size shown | 4, 5, 6 |
| §5.5 rule 2: image reads only on a change event | 3 (the hold reads once, at its end) |
| §5.5 rule 3: PNG bytes on the clipboard | 6 |
| §5.5 rule 4: native, freed, `malloc_trim` | 2, 4 |
| §5.5 rule 7: memory given back on hide | 6 (`closeEditor`) |
| §8: memory gates; the 24 h soak with 50 screenshots is M7's | 9 (`--shots`) |
| Roadmap: additive `TakeScreenshot`; item shown only when introspection lists it; exact-methods test | 7 |
| Roadmap: "re-encoded on the GTK main thread and hashed twice in Dart" | 2 |
| Brief §4E: toolbar and states (fresh, drawing, highlighter over text, "Copied", "Saved to …") | 5 |
| Brief §4F: the menu's order | 7 |

## Spike outcome

Not run. Settled question 1 put 0.5 on the portal route and deferred the shell spike (Tasks 1 and 8) to after 0.5; the
roadmap's "Not planned for 0.5" carries it. Task 8 is not built.

## Rulings made while building (from the ledger)

- Task 1: Deferred to after 0.5 (settled question 1): 0.5 ships the portal route; Task 8 goes with it.
- Task 2: clipboard.sh: a text read during a 2560x1440 image read answers in 9 ms; the decode-memory line still varies by run (23 MB kept), as before.
- Task 3: Ruling: the portal round trip lives in lib/shell/portal_request.dart for both PickColor and Screenshot, and a timed-out Request is now closed (the M3 review's minor); the portal tests sit in test/shot/portal_shots_test.dart (no separate portal_request_test).
- Task 4: Ruling: the size limits are read from the PNG's IHDR before anything is decoded (a 32768-wide shot never allocates); preview and render both refuse "too-large" and "unreadable". shot-render.sh passed first run: pen #FF453A exact, the highlighter base×0.62+yellow×0.38 within 1, the same where it crosses itself.
- Task 5: Ruling: no editor screenshot test (test/shots/editor_shots_test.dart): there's no design frame to compare with, and the widget tests cover the states; the real-window look is checked in Task 9's loop — cost if wrong: a later shot.
- Task 6: Ruling: the flow talks to the window through an EditorWindow interface (PanelWindow implements it), so its tests use a fake window; the root shows ShotEditorView while a session is open, under the same mount as the panel.
- Task 7: Ruling: the sheet's screenshot chord is a PanelView parameter like the panel and paste-last chords (not read from the store); a cleared binding leaves the list only, as v0.4.2's removal does; dbus.sh's method check runs in Task 9's loops.
- Task 9: Found by dbus.sh: a second image from the same owner was never read (M6 Task 2's targets-first read: a contents request made inside GTK's synchronous cached-targets callback fails at once). Fixed by deferring it to idle (a261cb7); bisected (a direct request and the deferred one both read it).
- Task 9: Found by the --shots gates: 16 editor sessions held +54 MB on NVIDIA and grew ~15 MB a round on Mesa (r8 307 / 328). Diagnosed with CLIPPY_MEM_SHOTS_MODE (enter / esc / window / image) and a PSS breakdown by mapping: neither the window alone nor the image alone grew; Dart's heap was flat (12–21 MB); the growth was unnamed native memory in glibc's per-thread arenas (raster, IO, llvmpipe threads), then fragmentation in the main heap once glibc's dynamic mmap threshold rose. Ruling: the runner sets M_ARENA_MAX 2 and a fixed 128 KB M_MMAP_THRESHOLD before any thread starts; Enter-only Mesa went from 209→246 to 169–178 flat — cost if wrong: more malloc lock contention (an idle app; not measured as a problem).
- Task 9: Ruling: the PanelWindow title goes back to "Clippy" on closeEditor (placement.sh finds the panel by it).
- Task 9: Ruling: screenshot.sh gives runs 4 and 5 their own fixture image: an identical shot only bumps the earlier clip (history dedupes), which is right but can't show a new clip.
- Final review (fresh agent): 1 critical (the window manager's close quit Clippy), 4 important (a click on the tool switch took the editor's keys; strokes up to ~8 image px off because the borders inset the canvas; a mark made during a copy or save counted as taken; a quick Esc kept no clip), 9 minor. Fixed all critical and important, and 7 minors (f9c247b).
- Fix pass: Ruling: the 128 KB mmap threshold stays (the measured setting); the reviewer's 512 KB–1 MB alternative and frame-time evidence on Mesa are left for the owner — cost if wrong: more mmap/munmap during decodes on a mostly idle app.
- Fix pass: Ruling: no `test/shots/editor_shots_test.dart` (Task 5's ruling stands); the editor's real-window look is checked by screenshot.sh, its pointer mapping and focus by widget tests.
- Fix pass: Ruling: the Electron 0.4.x build's staging copying `extension/test/` isn't fixed (0.4.x isn't built for release any more); the Flutter bundle's CMake install excludes it.

## Outcome

- **Built:** Tasks 2–7 and 9 (8f9a05a..0717895). The fixes found by the loops and gates are a261cb7 (a second image from the same owner) and d527155 (malloc arenas). The final-review fix pass is f9c247b. Tasks 1 and 8 were deferred (settled question 1).
- **Tests:** 675 pass and analyze is clean. `make -C extension test` passes.
- **Loops:** every `tool/it` loop passes, including the new `screenshot.sh` (six runs, the window manager's close among them). The exception is `clipboard.sh`'s decode-memory line, which varies by run (23–24 MB), as it has since M3.
- **Gates (with d527155, alone):**
  - NVIDIA 244, Mesa 156, Mesa legacy 163;
  - paired 254 and 183;
  - `--shots` 247 and 189.

  All pass. NVIDIA legacy is under budget at r8 (257) but fails the slope rule (243 → 255): left for the owner with plan 3's edge.
- **For the owner (plan 6 Call 10):**
  - the editor's focus after GNOME's picker on a real session;
  - the shell route (Tasks 1 and 8), deferred to after 0.5.
