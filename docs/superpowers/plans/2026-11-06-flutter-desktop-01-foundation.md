# Flutter desktop, plan 1: foundation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Flutter Clippy for Linux that captures the clipboard into the existing `clippy.db`, opens a bare cards strip on the pointer's monitor from the existing hotkey, pastes with Enter, and passes the memory gate. Nothing is styled beyond the tokens yet.

**Architecture:**
- **Shape:** one Flutter process, Linux GTK runner forced onto XWayland.
- **Native code (C++ in the runner):** only what touches the clipboard or full-size pixels, exposed on one method channel.
- **Dart:** owns the database (FFI `sqlite3`), type detection, the capture pipeline, the `io.clippy.App` D-Bus service and the panel.
- **Shared with Electron:** the D-Bus contract and the database file are unchanged, so the existing GNOME extension and shortcuts drive this app as they drive Electron v0.4.2.

**Tech Stack:**
- Flutter 3.41.2 / Dart 3.11 (Linux);
- `window_manager` and its `screen_retriever`;
- `dbus` (pure Dart);
- `sqlite3` + `sqlite3_flutter_libs`;
- `image` (dev only, for fixtures);
- C++/GTK3 in the runner;
- bash + headless mutter for integration loops.

**Spec:** `docs/superpowers/specs/2026-11-05-flutter-desktop-design.md`. The parity reference is tag `v0.4.2` (`desktop/`). The feature checklist is `docs/superpowers/specs/2026-11-06-flutter-parity-inventory.md`, and the roadmap is `docs/superpowers/plans/2026-11-06-flutter-desktop-roadmap.md`.

## Global Constraints

**Where it runs:**
- Linux only in this plan. The runner calls `gdk_set_allowed_backends("x11")` before GTK starts, so it always runs under XWayland (spec §5.3).
- New app in `desktop_flutter/` (project name `clippy_desktop`, org `io.clippy`). Do not modify `desktop/`, `mobile/` or `extension/`.

**Database (spec §5.2):**
- Same file: `${XDG_CONFIG_HOME:-$HOME/.config}/clippy/clippy/clippy.db`.
- Same schema as v0.4.2 `desktop/electron/db.ts` `SCHEMA_V1` plus its `runMigrations()`, applied idempotently. Any change must be additive.
- It must open a 0.3.1 database and a v0.4.2 database.
- Settings stay in the `settings` table: keys exactly as v0.4.2 `applySetting()` in `desktop/electron/ipc.ts`, with booleans stored as `'true'`/`'false'`.

**D-Bus contract (spec §5.1), unchanged:**
- Export `io.clippy.App` at `/io/clippy/App` with exactly: `TogglePanel()`, `Show()`, `Hide()`, `PasteLast()`, `ToggleIncognito()`, `SetFocusedApp(s)`, `PickColor()`, `ClipboardChanged()`, `SetScreenSharing(b)`, `OpenCodes()`, `Quit()`.
- Call `io.clippy.Shell` at `/io/clippy/Shell`: `PasteChord(b shifted)` and `PointerMonitor() → (iiii)`, with a 150 ms timeout.

**Memory (spec §2.1, §5.5):**
- **Budgets at rest:** ≤ 260 MB PSS on NVIDIA and ≤ 180 MB on Mesa, measured after showing the panel, scrolling a 500-clip history, hiding, and resting 60 s.
- **Images:** Dart may carry encoded bytes; it must never decode full-size images. Thumbnails are cut natively at ≤ 320 px. Images are decoded at the size shown (`cacheWidth`/`cacheHeight`).
- **Clipboard reads:** image reads happen only on change events, never on a timer.
- **Lists:** lazy.
- **On hide:** release memory with the six steps in spec §5.5 rule 7.

**Look:**
- Tokens only (spec §6; brief `docs/superpowers/specs/2026-11-06-claude-design-brief.md` §3).
- Canvas `#000`; Bone `#ECECF1`; meta text never below 50% Bone.
- `splashFactory: NoSplash.splashFactory`, and no seed colour.
- Real screens wait for the approved Claude Design mockups (plan 2).

**Test safety (spec §8):**
- Never run a dev build in the owner's desktop session, and never script the owner's Clippy.
- Every integration loop goes through `tool/it/session.sh`, which sets:
  - `env -i`;
  - HOME, XDG_CONFIG_HOME, XDG_DATA_HOME, XDG_CACHE_HOME, and XDG_RUNTIME_DIR (mode 700);
  - `GSETTINGS_BACKEND=memory`;
  - a private session bus;
  - headless mutter.
- It kills processes only by recorded PID, and unmounts `$T/run/doc` and `$T/run/gvfs` before `rm -rf`.
- It exports `CLIPPY_ISOLATED=1`. Test-only flags (`--mem-selftest`, `--clipboard-probe`) refuse to run without it, and `--mem-selftest` never opens `ClippyDb.defaultPath()`.
- **Headless limits, found 2026-11-06:**
  - `xdotool key` (XTEST) doesn't reach windows in the headless session, so no loop may depend on synthetic key presses.
  - xclip offers one target at a time; a multi-target copy uses `tool/it/clip_offer.c`.
  - The `python3` on PATH has no GTK bindings.

**Commits:** every commit message ends with:
```
Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01Gw4nqn9wApdomqLte1GQu8
```

## Review Focus

1. **Clippy's own clipboard writes:**
   - **Risk:** a paste writes the clipboard; reading that back would store a duplicate clip, and a re-encoded PNG hashes differently.
   - **Expected:** a change we own is ignored.
   - **Covers both paths:** the owner-change event, and the extension's `ClipboardChanged`, which reaches `markChanged()` with no ownership flag.
   - **Test:** Task 4 `owner-change while we own the clipboard reports ownedByUs`, Task 5 `pipeline ignores changes we own`, and Task 5 `our own write followed by markChanged makes no clip`.
2. **Existing databases whose "thumbnails" are full-size PNGs:**
   - **Risk:** Electron stored the whole image in `clip_thumbnails`.
   - **Expected:** the strip still decodes each at card size.
   - **Test:** Task 8 `strip decodes a 2560×1440 legacy thumbnail at card width`.
3. **Electron Clippy (or another instance) already owns `io.clippy.App`:**
   - **Expected:** the new process neither fights for the name nor writes the database. It asks the owner to `Show()` and exits 0.
   - **Test:** Task 6 `second instance hands off and exits`.
4. **No GNOME extension, or an old one:**
   - **Risk:** `PointerMonitor` returns ServiceUnknown or UnknownMethod.
   - **Expected:** the panel still opens, on the cursor's monitor, else the primary. Paste falls back to wtype/xdotool/ydotool.
   - **Test:** Task 7 placement cases `no-shell` and `old-shell`; Task 8 `paste falls back to wtype, then xdotool, then ydotool`.
5. **A test flag run outside the harness:**
   - **Risk:** `--mem-selftest` writes a 500-clip fixture, and against the real DB it would overwrite the owner's history.
   - **Expected:** without `CLIPPY_ISOLATED=1` it exits 2 before opening any database, and it only ever opens `<fixtures-dir>/clippy.db`.
   - **Test:** Task 8 `mem-selftest refuses outside the harness`.
6. **Copies that must never be stored:**
   - **What:** content flagged `x-kde-passwordManagerHint` while `skip_sensitive` is true; copies made while an excluded app is focused.
   - **Test:** Task 5 `sensitive copies are skipped` and `excluded app copies are skipped`.

---

### Task 1: Scaffold `desktop_flutter/` with the tokens and XWayland runner

**Files:**
- Create: `desktop_flutter/` (via `flutter create`), `desktop_flutter/lib/ui/tokens.dart`, `desktop_flutter/lib/app/args.dart`, `desktop_flutter/test/ui/tokens_test.dart`, `desktop_flutter/test/app/args_test.dart`
- Modify: `desktop_flutter/linux/runner/main.cc`, `desktop_flutter/linux/CMakeLists.txt` (add `-Wno-deprecated-declarations`), `desktop_flutter/pubspec.yaml`, `desktop_flutter/analysis_options.yaml`

**Interfaces:**
- **Produces:**
  - `abstract final class Bone`, with constants `color = Color(0xFFECECF1)`, `primary = 1.0`, `content = 0.72`, `meta = 0.55`, `hairline = 0.14`, `hover = 0.045`, `selected = 0.08`, `selectedOutline = 0.40`;
  - `Color bone(double alpha)`;
  - `double contrastOnBlack(Color c)`, the WCAG ratio against `#000`;
  - `ThemeData clippyTheme()`, OLED: canvas `#000`, `splashFactory: NoSplash.splashFactory`, no Material seed;
  - `class AppArgs { final bool hidden; final String? memSelftest; static AppArgs parse(List<String> argv); }`, for the flags `--hidden` and `--mem-selftest <fixtures-dir>`.

- [ ] **Step 1: Create the project and add the dependencies**

```bash
cd /home/parth/WebstormProjects/ext/clippy
flutter create --platforms=linux --project-name clippy_desktop --org io.clippy desktop_flutter
cd desktop_flutter
flutter pub add window_manager screen_retriever dbus sqlite3 sqlite3_flutter_libs path
flutter pub add --dev image
```
Expected: `flutter pub get` succeeds. Record the resolved versions in the commit message.

- [ ] **Step 2: Write the failing tests**

```dart
// test/ui/tokens_test.dart
test('meta text clears WCAG AA on black', () {
  expect(contrastOnBlack(bone(Bone.meta)), greaterThanOrEqualTo(4.5));
});
test('the selected outline clears the 3:1 non-text minimum', () {
  expect(contrastOnBlack(bone(Bone.selectedOutline)), greaterThanOrEqualTo(3.0));
});
test('theme is opaque black with no splash', () {
  final t = clippyTheme();
  expect(t.scaffoldBackgroundColor, const Color(0xFF000000));
  expect(t.splashFactory, NoSplash.splashFactory);
});
// test/app/args_test.dart
test('parses --hidden and --mem-selftest', () {
  final a = AppArgs.parse(['--hidden', '--mem-selftest', '/tmp/fx']);
  expect(a.hidden, isTrue);
  expect(a.memSelftest, '/tmp/fx');
});
```

- [ ] **Step 3: Run them and see them fail**

Run: `cd desktop_flutter && flutter test test/ui test/app`
Expected: FAIL (the libraries don't exist yet).

- [ ] **Step 4: Implement `tokens.dart` and `args.dart`, and force X11 in `linux/runner/main.cc`**

`contrastOnBlack` composites the colour over black, then applies the WCAG relative-luminance formula: `(L + 0.05) / 0.05`. In `main.cc`, call `gdk_set_allowed_backends("x11");` as the first statement of `main()`.

- [ ] **Step 5: Run the tests and the release build**

Run: `flutter test && flutter analyze && flutter build linux --release`
Expected: all tests pass, `No issues found!`, and `✓ Built build/linux/x64/release/bundle/clippy_desktop`.

- [ ] **Step 6: Commit**

```bash
git add desktop_flutter
git commit -m "feat(flutter): scaffold desktop_flutter with Bone tokens and an XWayland runner"
```

---

### Task 2: Database, opened in place

**Files:**
- Create:
  - `desktop_flutter/lib/data/schema.dart`: `const schemaV1`, copied verbatim from `git show v0.4.2:desktop/electron/db.ts`;
  - `desktop_flutter/lib/data/clippy_db.dart`;
  - `desktop_flutter/lib/data/clip.dart`;
  - `desktop_flutter/lib/data/settings.dart`;
  - `desktop_flutter/test/data/clippy_db_test.dart`;
  - `desktop_flutter/test/data/settings_test.dart`;
  - `desktop_flutter/test/fixtures/schema_v031.sql`: the `SCHEMA_V1` string from `git show v0.3.1:desktop/electron/db.ts`.
- `lib/data/` must not import Flutter, so `dart run` scripts can use it.

**Interfaces:**
- **Produces:**
  - `enum ContentType { text, image, link, code, color, emoji, file }` with `String get dbName`, plus `static ContentType fromDb(String)`;
  - `typedef InsertResult = ({int id, bool wasNew});`;
  - `class ClipSummary { int id; ContentType type; String preview; String? sourceApp; bool isFavorite; bool isPinned; int createdAt; String? sourceDeviceName; bool hasThumbnail; }`;
  - `class ClippyDb`:
    - `ClippyDb.open(String path)` creates the directories and runs `PRAGMA busy_timeout = 2000`, then the schema, then `runMigrations()`;
    - `static String defaultPath()`;
    - `InsertResult insertClip({required ContentType type, required Uint8List content, required String mime, required String preview, String? sourceApp, required int nowMs, String? sourceDeviceId, String? sourceDeviceName})` dedupes by the `content_hash` = lowercase hex sha256 of `content`;
    - `int prune(int historySize)` deletes the oldest non-favourites;
    - `void addRepresentation(int clipId, String mime, Uint8List content)`;
    - `void setThumbnail(int clipId, Uint8List png)`;
    - `Uint8List? thumbnailFor(int clipId)`;
    - `List<ClipSummary> listClips({int limit = 50, int offset = 0})`, ordered `is_pinned DESC, is_favorite DESC, created_at DESC`;
    - `({Uint8List content, String mime})? contentFor(int id)`;
    - `Map<String, String> settingsRows()`;
    - `void setSetting(String key, String value)`;
    - `List<String> excludedApps()`;
    - `void close()`.
  - `class Settings`: the fields and defaults of v0.4.2 `DEFAULT_SETTINGS`, with `factory Settings.fromRows(Map<String, String> rows)` using the `applySetting` keys:
    - `theme`, `layout`, `density`, `accent`, `panel_position`;
    - `hotkey_panel`, `hotkey_paste_last`, `hotkey_incognito`, `hotkey_pick_color`, `hotkey_codes`;
    - `history_size`, `polling_ms`;
    - `sound_on_copy`, `notifications_on_copy`, `link_previews_enabled`, `auto_sync_outgoing`, `auto_sync_incoming`, `incognito_auto_disable_secs`, `autostart`, `window_transparent`;
    - `codes_clear_clipboard`, `codes_mask`, `codes_show_next`, `skip_sensitive`, `auto_update_check`;
    - plus `Map<String, String> toRows()`.
  - **`errorReporting`:** keep this field with default `true`, but v0.4.2 doesn't store it in the `settings` table. Its storage moves with crash reports (roadmap M7). Don't invent a key for it.

- [ ] **Step 1: Write the failing tests**

```dart
test('opens a 0.3.1 database and applies v0.4.2 migrations', () {
  final path = tempDbFrom('test/fixtures/schema_v031.sql'); // executes the SQL into a temp file
  final db = ClippyDb.open(path);
  expect(columns(db, 'clips'), containsAll(['source_device_id', 'source_device_name']));
  expect(columns(db, 'paired_devices'), containsAll(['last_seen', 'device_os', 'app_version']));
  expect(tables(db), contains('otp_codes'));
  expect(db.excludedApps(), containsAll(['io.ente.auth', 'ente_auth', 'com.belmoussaoui.Authenticator']));
});
test('opening twice is idempotent', () { /* open, close, open: no throw, same columns */ });
test('insertClip dedupes by sha256 of content', () {
  final a = db.insertClip(type: ContentType.text, content: utf8('hi'), mime: 'text/plain', preview: 'hi', nowMs: 1);
  final b = db.insertClip(type: ContentType.text, content: utf8('hi'), mime: 'text/plain', preview: 'hi', nowMs: 2);
  expect(b, (id: a.id, wasNew: false));
});
test('prune keeps favourites', () { /* 5 clips, favourite the oldest, prune(2): favourite + newest 2 remain → 3 rows */ });
test('settings round-trip with Electron key names', () {
  final s = Settings.fromRows({'history_size': '800', 'sound_on_copy': 'false', 'panel_position': 'left'});
  expect((s.historySize, s.soundOnCopy, s.panelPosition), (800, false, 'left'));
  expect(Settings.fromRows({}).hotkeyPanel, 'Ctrl+Alt+Shift+V');
  expect(s.toRows()['sound_on_copy'], 'false');
});
```

- [ ] **Step 2: Run them and see them fail**

Run: `flutter test test/data`
Expected: FAIL (the libraries are missing).

- [ ] **Step 3: Implement `schema.dart`, `clip.dart`, `settings.dart` and `clippy_db.dart`**

Port `runMigrations()` line for line: the same `has(table, column)` checks and the `migr_excl_authenticators` marker.

- [ ] **Step 4: Run the tests and the fixture builder**

Run: `flutter test test/data`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add desktop_flutter/lib/data desktop_flutter/test/data desktop_flutter/test/fixtures
git commit -m "feat(flutter): open clippy.db in place with v0.4.2 schema and migrations"
```

---

### Task 3: Isolated session and memory harness in the repo

**Files:**
- Create:
  - `desktop_flutter/tool/it/session.sh`;
  - `desktop_flutter/tool/mem/make_fixture_db.dart`;
  - `desktop_flutter/tool/mem/run.sh`;
  - `desktop_flutter/tool/mem/README.md`.
- Port from `~/WebstormProjects/ext/clippy-spike/tool/run.sh` and `tool/electron-loops/import/run.sh`.

**Interfaces:**
- **Consumes:** `ClippyDb` from Task 2.
- **Produces:**
  - **`session.sh`:** `tool/it/session.sh [--mesa] [--dconf] [--monitors WxH[,WxH]] -- <command…>`.
    - Runs `<command>` inside an isolated headless mutter session. The default monitor is `2560x1440`.
    - Exports `T` (the temp root), `CLIPPY_DB=$T/cfg/clippy/clippy/clippy.db`, `APP=<release bundle binary>` and `CLIPPY_ISOLATED=1`.
    - Builds `tool/it/clip_offer` from `tool/it/clip_offer.c` if it's missing: `cc -o … $(pkg-config --cflags --libs gtk+-3.0)`. Copy the C source from `~/WebstormProjects/ext/clippy-spike/tool/electron-loops/helpers/clip_offer.c`. Usage: `clip_offer <seconds> <text> [extra-target…]` owns CLIPBOARD and offers the text plus each extra target.
    - Writes `$T/cfg/xdg-desktop-portal/portals.conf` with `default=gtk`.
    - `--dconf` drops `GSETTINGS_BACKEND=memory`.
    - On exit: sleep 2, unmount `$T/run/doc` and `$T/run/gvfs`, then `rm -rf $T`.
  - **`make_fixture_db.dart`:** `dart run tool/mem/make_fixture_db.dart <out.db>` writes 500 clips: 303 noisy 320-px PNG images (the clip and its thumbnail), the rest text, made with a fixed seed.
  - **`run.sh`:** `tool/mem/run.sh [--mesa] [--gate]` does the following:
    1. Builds the fixture DB into the session.
    2. Runs `$APP --hidden --mem-selftest`.
    3. Prints the `mem …` lines.
    4. With `--gate`, exits 1 if the round-3 rest figure exceeds 260 MB (NVIDIA) or 180 MB (Mesa), or if r3 − r2 > 8 MB.

- [ ] **Step 1: Write `session.sh`**
  - Use the env list in the Global Constraints.
  - Record the session PID; never `pkill`.
  - `--monitors` maps to repeated `--virtual-monitor` arguments.
  - **Smoke check:** `tool/it/session.sh -- xrandr --listmonitors` prints `Monitors: 1`, and `mount | grep -c /run/user/1000/doc` is unchanged afterwards.

- [ ] **Step 2: Write `make_fixture_db.dart` and `run.sh`, and check the fixture**

**Fixture check:** `dart run tool/mem/make_fixture_db.dart /tmp/claude-1000/fx.db && python3 -c "import sqlite3;print(sqlite3.connect('/tmp/claude-1000/fx.db').execute('select count(*), sum(content_type=\"image\") from clips').fetchone())"` prints `(500, 303)`.
  - Until Task 8 adds `--mem-selftest`, `run.sh` measures only the idle figure.
  - The app logs `mem fresh-hidden pss=… uss=…` after 8 s when `--mem-selftest` is passed; Task 8 extends this.

- [ ] **Step 3: Run the idle measurement**

Run: `tool/mem/run.sh`. Only the idle figure exists until Task 8 adds the panel rounds.
Expected: a `mem fresh-hidden pss=` line. Record the number in `tool/mem/README.md` as the baseline (spike: ~195 MB on NVIDIA).

- [ ] **Step 4: Commit**

```bash
git add desktop_flutter/tool
git commit -m "test(flutter): isolated session and memory harness"
```

---

### Task 4: Native clipboard channel in the runner

**Files:**
- Create: `desktop_flutter/linux/runner/clipboard_channel.h`, `desktop_flutter/linux/runner/clipboard_channel.cc`. Port from `~/WebstormProjects/ext/clippy-spike/linux/runner/my_application.cc`: the owner-change watch, the image thumbnail (≤ 320 px), `gtk_clipboard_set_with_data` with an `image/png` target, and `malloc_trim`.
- Create: `desktop_flutter/lib/capture/clipboard_channel.dart`, `desktop_flutter/tool/it/clipboard.sh`
- Modify: `desktop_flutter/linux/runner/my_application.cc` (register the channel), `desktop_flutter/linux/runner/CMakeLists.txt`

**Interfaces:**
- **Produces:**
  - **Method channel `clippy/clipboard`.**
    - Event (native → Dart): `onChange` with arguments `{targets: List<String>, ownedByUs: bool}`.
    - Methods (Dart → native):
      - `readText → String?`;
      - `readImage → {png: Uint8List, thumb: Uint8List, width: int, height: int}?`, where the thumb is a PNG with its longest side ≤ 320;
      - `hasTarget(String) → bool`;
      - `isOwnedByUs() → bool`, true while the clipboard holds data Clippy wrote;
      - `writeText(String)`;
      - `writeImage(Uint8List png)`, offered as `image/png` only;
      - `trim()`.
  - **Dart wrapper:**
    - `class ClipboardChange { final List<String> targets; final bool ownedByUs; }`;
    - `class ImageRead { final Uint8List png; final Uint8List thumb; final int width; final int height; }`;
    - `class ClipboardChannel { Stream<ClipboardChange> get changes; Future<String?> readText(); Future<ImageRead?> readImage(); Future<bool> hasTarget(String target); Future<bool> isOwnedByUs(); Future<void> writeText(String text); Future<void> writeImage(Uint8List png); Future<void> trim(); }`.
  - `--clipboard-probe` app flag: prints `[probe] change targets=… owned=…` and `[probe] text=…` or `[probe] image WxH thumb=WxH` for each change, so the loop can assert on stdout.

- [ ] **Step 1: Write the failing loop `tool/it/clipboard.sh`**
  - Inside `session.sh`, start `$APP --clipboard-probe` and record its PID.
  - `printf hello | xclip -selection clipboard`: expect `[probe] text=hello`.
  - `xclip -selection clipboard -t image/png -i <2560×1440 png>`: expect `[probe] image 2560x1440 thumb=320x180`.
  - Try `wl-copy wl-hello`: expect `[probe] text=wl-hello`, or print `SKIP wl-copy` if it can't own the selection headless.
  - **Review Focus 1, `owner-change while we own the clipboard reports ownedByUs`:** the probe writes `writeText('self')` on start-up; expect `[probe] change … owned=true`.

- [ ] **Step 2: Run it and see it fail**

Run: `tool/it/session.sh -- tool/it/clipboard.sh`
Expected: FAIL (no probe output).

- [ ] **Step 3: Implement the channel and the probe flag**

`ownedByUs` = `gtk_clipboard_get_owner(cb) == <our owner object>` at the time of the change. The image read decodes with GdkPixbuf natively, encodes the full PNG and a ≤ 320 px thumbnail, frees the pixbufs, then calls `malloc_trim(0)`.

- [ ] **Step 4: Run it and see it pass**

Run: `tool/it/session.sh -- tool/it/clipboard.sh`
Expected: every line matches; exit 0.

- [ ] **Step 5: Commit**

```bash
git add desktop_flutter/linux/runner desktop_flutter/lib/capture/clipboard_channel.dart desktop_flutter/tool/it/clipboard.sh
git commit -m "feat(flutter): native clipboard channel (change events, text, image + native thumbnail, write)"
```

---

### Task 5: Capture pipeline (detect, watch, store)

**Files:**
- Create:
  - `desktop_flutter/lib/capture/detect.dart`: a port of `desktop/electron/detect.ts`;
  - `desktop_flutter/lib/capture/watcher.dart`;
  - `desktop_flutter/lib/capture/pipeline.dart`;
  - `desktop_flutter/test/capture/detect_test.dart`, `watcher_test.dart`, `pipeline_test.dart`;
  - `desktop_flutter/tool/it/capture.sh`.

**Interfaces:**
- **Consumes:** `ClipboardChannel` (Task 4) and `ClippyDb` (Task 3).
- **Produces:**
  - **Detection:** `ContentType detectText(String text, String? sourceApp)`, with the same regexes, `CODE_APPS` and `CODE_HINTS` as detect.ts.
  - **Captured clips:** `sealed class CapturedClip`, with `CapturedText(String text, String mime)` and `CapturedImage(ImageRead image)`.
  - **`class ClipboardWatcher`:**
    - `ClipboardWatcher(ClipboardChannel ch, {required bool Function() isPaused, required bool Function() skipSensitive, Duration textPoll = const Duration(milliseconds: 300)})`;
    - `Stream<CapturedClip> get clips`;
    - `void markChanged()`;
    - `void ignoreText(String text)`;
    - `void dispose()`.
    - **Text** is read on every change event and by a text-only poll at `textPoll` (Settings `pollingMs`).
    - **Images** are read **only** on a change event or `markChanged()`, never on a timer.
    - **Sensitive copies:** if `skipSensitive()` and `hasTarget('x-kde-passwordManagerHint')`, nothing is emitted, and the text is remembered as already seen.
    - **Own writes:** changes with `ownedByUs` are ignored. Before **every** read, including after `markChanged()` and on the text poll, the watcher asks `isOwnedByUs()` and skips if true.
  - **`class CapturePipeline`:**
    - `CapturePipeline({required ClippyDb db, required List<String> Function() excludedApps, required int Function() historySize, required String? Function() focusedApp, required void Function(int id, ContentType type) onNewClip, int Function()? nowMs})`;
    - `void handle(CapturedClip clip)`.
    - **Behaviour:** the exclusion check compares the focused app case-insensitively. Text previews are the first 280 chars. Images get `preview = 'Image $width×$height'`, with the full PNG as content and the native thumb as the thumbnail. Prune after each new clip.

- [ ] **Step 1: Write the failing tests**

```dart
// detect_test.dart: the cases in v0.4.2 detect.ts
expect(detectText('https://example.com/a', null), ContentType.link);
expect(detectText('#E95678', null), ContentType.color);
expect(detectText('rgb(1, 2, 3)', null), ContentType.color);
expect(detectText('🎉🎉', null), ContentType.emoji);
expect(detectText('ls -la', 'kitty'), ContentType.code);
expect(detectText('a\nfunction x() {}', null), ContentType.code);
expect(detectText('hello world', null), ContentType.text);
// pipeline_test.dart (in-memory ClippyDb, fake clock)
test('sensitive copies are skipped', ...);        // watcher with fake channel: hasTarget hint → no clip
test('excluded app copies are skipped', ...);     // focusedApp 'KeePassXC', excluded 'keepassxc' → 0 rows
test('pipeline ignores changes we own', ...);     // ownedByUs: true → no emit
test('our own write followed by markChanged makes no clip', ...); // fake channel: isOwnedByUs → true; markChanged(); no emit, readText/readImage not called
test('long text keeps full content, 280-char preview', ...); // 5 MB string → preview.length == 280
test('image stores full png and the native thumbnail', ...);
test('images are never read on the text poll', ...); // fake channel counts readImage calls: 0 after 10 polls
```

- [ ] **Step 2: Run them and see them fail**

Run: `flutter test test/capture`
Expected: FAIL.

- [ ] **Step 3: Implement `detect.dart`, `watcher.dart` and `pipeline.dart`**

- [ ] **Step 4: Unit tests, then the end-to-end loop**

Run: `flutter test test/capture`, then `tool/it/session.sh -- tool/it/capture.sh`.

The loop does the following:
1. Starts `$APP --hidden`.
2. Copies text with `xclip`, then an image with `xclip -t image/png`, then a KeePassXC-style copy with `tool/it/clip_offer 4 secret-pw x-kde-passwordManagerHint`.
3. Asserts with Python's sqlite3 on `$CLIPPY_DB`: the text row and the image row exist, the sensitive text is absent, and the thumbnail's width ≤ 320.

Expected: PASS, and the loop exits 0.

- [ ] **Step 5: Commit**

```bash
git add desktop_flutter/lib/capture desktop_flutter/test/capture desktop_flutter/tool/it/capture.sh
git commit -m "feat(flutter): capture pipeline with v0.4.2 type detection, exclusions and sensitive skip"
```

---

### Task 6: `io.clippy.App` service, shell client, focused app

**Files:**
- Create:
  - `desktop_flutter/lib/shell/app_service.dart`, `shell_client.dart`, `focused_app.dart`;
  - `desktop_flutter/test/shell/app_service_test.dart`, `focused_app_test.dart`;
  - `desktop_flutter/tool/it/dbus.sh`.

**Interfaces:**
- **Produces:**
  - **`class AppHandlers`:** callbacks `onToggle`, `onShow`, `onHide`, `onPasteLast`, `onToggleIncognito`, `onSetFocusedApp(String)`, `onPickColor`, `onClipboardChanged`, `onScreenSharing(bool)`, `onOpenCodes`, `onQuit`.
  - **`class ClippyAppService extends DBusObject`:** exports the 11 methods with the exact signatures in Global Constraints. `Quit` replies first, then calls `onQuit` after 50 ms.
  - **Bus name:** `Future<bool> claimAppName(DBusClient bus)`.
    - It requests `io.clippy.App` with `doNotQueue`.
    - If the name is taken, it calls `Show` on the owner and returns false. `main` then exits 0.
  - **`class ShellClient`:**
    - `Future<bool> pasteChord(bool shifted)`, with an 800 ms timeout;
    - `Future<Rect?> pointerMonitor({Duration timeout = const Duration(milliseconds: 150)})`, which returns null on any error.
  - **`class FocusedApp`:**
    - `void pushFromShell(String appId)`, which ignores ids matching `/clippy/i` for the "last external app";
    - `String? current()`: the shell value if it's under 5 s old, else `xdotool getactivewindow getwindowname` with a 200 ms timeout;
    - `String? lastExternal`.
- **Wiring in this plan:**
  - Toggle, Show, Hide, PasteLast, SetFocusedApp, ClipboardChanged (→ `watcher.markChanged()`), SetScreenSharing (store the flag) and Quit are wired.
  - ToggleIncognito, PickColor and OpenCodes log `not yet: <method>` and are wired in later plans (see the roadmap).

- [ ] **Step 1: Write the failing tests**

```dart
test('exports exactly the v0.4.2 io.clippy.App methods', () {
  final names = ClippyAppService(handlers).introspect().first.methods.map((m) => '${m.name}(${sig(m)})');
  expect(names, unorderedEquals(['TogglePanel()', 'Show()', 'Hide()', 'PasteLast()', 'ToggleIncognito()',
    'SetFocusedApp(s)', 'PickColor()', 'ClipboardChanged()', 'SetScreenSharing(b)', 'OpenCodes()', 'Quit()']));
});
test('shell push wins for 5 s, then falls back', ...); // fake clock + injectable fallback
test('clippy ids are not the last external app', ...);
```

`tool/it/dbus.sh` (Review Focus 3, `second instance hands off and exits`):
1. Start `$APP --hidden` and record its PID.
2. Start a second `$APP --hidden`: it must exit 0 within 3 s, and the first must log `Show called`.
3. `gdbus call … Quit` → the first PID exits within 2 s.

- [ ] **Step 2: Run them and see them fail**

Run: `flutter test test/shell`, then `tool/it/session.sh -- tool/it/dbus.sh`.
Expected: FAIL.

- [ ] **Step 3: Implement it, and wire `main.dart`**

Startup order in `main.dart`:
1. Claim the name.
2. Open the DB.
3. Start the watcher and pipeline.
4. Start the window.
5. `runApp`.

- [ ] **Step 4: Run them and see them pass**

Expected: the unit tests PASS, and the loop exits 0.

- [ ] **Step 5: Commit**

```bash
git add desktop_flutter/lib/shell desktop_flutter/lib/main.dart desktop_flutter/test/shell desktop_flutter/tool/it/dbus.sh
git commit -m "feat(flutter): io.clippy.App over D-Bus with the v0.4.2 contract, single instance, shell client"
```

---

### Task 7: The panel window: placement, toggle, hide on blur, memory release

**Files:**
- Create:
  - `desktop_flutter/lib/panel/geometry.dart`: a port of `desktop/electron/panel-geometry.ts`;
  - `desktop_flutter/lib/panel/panel_window.dart`;
  - `desktop_flutter/lib/panel/panel_memory.dart`;
  - `desktop_flutter/test/panel/geometry_test.dart`: port all 13 cases of `panel-geometry.test.ts`;
  - `desktop_flutter/tool/it/placement.sh`, plus `tool/it/fake-shell.js` copied from `clippy-spike/tool/electron-loops/placement/`.

**Interfaces:**
- **Consumes:** `ShellClient.pointerMonitor` (Task 6).
- **Produces:**
  - **Geometry:**
    - `enum PanelPosition { bottom, top, left, right }`, from Settings `panelPosition`;
    - `Rect panelBounds(PanelPosition p, Rect display)`: strip height 380, column width 420;
    - `class ScreenDisplay { final String id; final Rect bounds; }`, mapped from `screen_retriever`. It has its own name to avoid `dart:ui`'s `Display`;
    - `({ScreenDisplay display, String source}) pickDisplay(List<ScreenDisplay> all, ScreenDisplay primary, {Rect? shellMonitor, Offset? cursor})`, where `source` ∈ `shell|cursor|primary`.
  - **`class PanelWindow`:**
    - `Future<void> show()`: re-measures every time, places the window before mapping, then shows and focuses it;
    - `Future<void> hide()`;
    - `Future<void> toggle()`: hide if visible **and** focused, else show;
    - `int dialogsOpen`: blur doesn't hide while it's > 0;
    - `ValueListenable<bool> mounted`: the panel tree is mounted only while shown.
  - **`class PanelMemory`:** `Future<void> release()` and `Future<void> restore(Size panelSize)`.
    - **`release()`:**
      1. Unmount (via `mounted`), then await `endOfFrame`.
      2. `imageCache.clear()` + `clearLiveImages()`.
      3. `setSize(1×1)`, a 200 ms delay, then `endOfFrame`.
      4. `Skia.setResourceCacheMaxBytes` 0.
      5. Hide (done by `PanelWindow`).
      6. Native `trim()` after 2 s.
    - **`restore()`:** sets the size, then the cache limit to `width*height*4*12`.

- [ ] **Step 1: Write the failing tests**
  - **Unit:** port the 13 geometry tests (strip/column bounds; shell monitor nearest centre; cursor display; primary fallback; monitor rect parsing).
  - **`placement.sh`** (port `electron-loops/placement/inner-shell.sh` and `inner-switch.sh`), monitors `2560x1440,1920x1080`. Cases:
    - **`shell`:** the fake shell answers Meta-1, so expect `1920x380+2560+700`.
    - **`old-shell`:** a fake shell without PointerMonitor, so expect the cursor's monitor.
    - **`no-shell`:** expect the cursor's monitor, else the primary `2560x380+0+1060`.
    - **`switch`:** apply a 1920-only layout with `ApplyMonitorsConfig`, reopen, and expect `1920x380+0+700`.
  - The app logs `[reanchor] … source=<shell|cursor|primary>` on every show.

- [ ] **Step 2: Run them and see them fail**

Run: `flutter test test/panel`, then `tool/it/session.sh --monitors 2560x1440,1920x1080 -- tool/it/placement.sh`.
Expected: FAIL.

- [ ] **Step 3: Implement `geometry.dart`, `panel_window.dart` and `panel_memory.dart`**

Use `window_manager` (frameless, `TitleBarStyle.hidden`) and `screen_retriever` for displays and the cursor. `onWindowBlur` → `hide()` unless `dialogsOpen > 0`.

- [ ] **Step 4: Run them and see them pass**

Expected: unit PASS, and every placement case prints `OK`.

- [ ] **Step 5: Commit**

```bash
git add desktop_flutter/lib/panel desktop_flutter/test/panel desktop_flutter/tool/it/placement.sh desktop_flutter/tool/it/fake-shell.js
git commit -m "feat(flutter): panel window on the pointer's monitor, toggle, blur-hide, memory release on hide"
```

---

### Task 8: Bare cards strip, paste, and the memory gate

**Files:**
- Create:
  - `desktop_flutter/lib/panel/strip.dart`;
  - `desktop_flutter/lib/paste/paste_service.dart`;
  - `desktop_flutter/lib/panel/mem_selftest.dart`;
  - `desktop_flutter/test/panel/strip_test.dart`;
  - `desktop_flutter/test/paste/paste_service_test.dart`;
  - `desktop_flutter/tool/it/paste.sh`.

**Interfaces:**
- **Consumes:** `ClippyDb.listClips`/`thumbnailFor`/`contentFor`, `PanelWindow`, `ClipboardChannel.write*`, `ShellClient.pasteChord`, and `FocusedApp.current`.
- **Produces:**
  - **`class CardsStrip extends StatefulWidget`**, constructed as `CardsStrip({required ClippyDb db, required void Function(int id, {bool shift}) onPaste})`.
    - A horizontal `ListView.builder` with `itemExtent` 252, loading pages of 50 as it scrolls.
    - **Image cards** use `Image.memory(thumb, cacheWidth: (240 * dpr).round(), fit: BoxFit.contain)`.
    - **Text cards** show up to 10 lines of the preview.
    - **Keys:** ←/→ select, Enter pastes, Esc hides.
  - **Paste:**
    - `bool isTerminalApp(String? app)`: the v0.4.2 `TERMINAL_APPS` set, plus the substrings `terminal`/`console`;
    - **`class PasteService`:** `Future<void> pasteClip(int id, {bool shift = false})` and `Future<void> pasteLast()`. The `pasteClip` sequence:
      1. Hide the panel and wait 50 ms.
      2. `shift = shift || isTerminalApp(focused.current())`.
      3. Wait 200 ms, write the clipboard (text via `writeText`, images via `writeImage`), then wait 60 ms.
      4. Call `ShellClient.pasteChord(shift)`.
      5. If that fails, try `wtype`, then `xdotool key --clearmodifiers ctrl+v` (or `ctrl+shift+v`), then `ydotool`, with the same arguments as v0.4.2 `paste.ts`.
  - **`--mem-selftest <fixtures-dir>`:**
    - It exits 2 unless `CLIPPY_ISOLATED=1`.
    - It opens `<fixtures-dir>/clippy.db`, a copy `run.sh` made, never `defaultPath()`. Then:
    1. Logs `mem fresh-hidden`.
    2. Does 3 rounds of show → scroll end to end in page jumps (waiting for decodes) → hide → rest 60 s.
    3. Logs `mem rN rest+60s pss= uss=`.
    4. Exits.

- [ ] **Step 1: Write the failing tests**

```dart
testWidgets('Enter pastes the selected clip', ...);          // fake onPaste records (id, shift)
testWidgets('strip decodes a 2560×1440 legacy thumbnail at card width', (t) async {
  // DB fixture whose clip_thumbnails row is a full 2560×1440 PNG (as Electron wrote it)
  // after pump: PaintingBinding.instance.imageCache.currentSizeBytes <= 240 * 135 * 4 * 2
});
test('terminals force the shifted chord', () {
  expect(isTerminalApp('com.mitchellh.ghostty'), isTrue);
  expect(isTerminalApp('user@host: ~ — Terminal'), isTrue);
  expect(isTerminalApp('firefox'), isFalse);
});
```

```dart
test('paste falls back to wtype, then xdotool, then ydotool', ...); // fake ShellClient.pasteChord → false; a fake process runner records the
                                                                   // command lines in order, with the exact v0.4.2 paste.ts arguments
test('mem-selftest refuses outside the harness', ...);             // without CLIPPY_ISOLATED: exit code 2, ClippyDb never opened
```

`tool/it/paste.sh`: the headless session can't inject keys, so the fake `io.clippy.Shell` stands in for the extension. Extend `fake-shell.js` to log each `PasteChord(b)` call.
1. Start the fake shell, then `$APP --hidden` with a seeded DB, recording both PIDs.
2. `gdbus call … PasteLast`. Expect the fake shell's log to show `PasteChord false`, and `xclip -selection clipboard -o` to print the newest text clip, within 3 s.
3. `gdbus call … SetFocusedApp kitty`, then `PasteLast`. Expect `PasteChord true`.

- [ ] **Step 2: Run them and see them fail**

Run: `flutter test test/panel test/paste`, then `tool/it/session.sh -- tool/it/paste.sh`.
Expected: FAIL.

- [ ] **Step 3: Implement `strip.dart`, `paste_service.dart` and `mem_selftest.dart`**

- [ ] **Step 4: Run the tests, then the memory gate on both drivers**

Run: `flutter test && flutter build linux --release && tool/mem/run.sh --gate && tool/mem/run.sh --mesa --gate`
Expected:
- tests PASS;
- NVIDIA: r3 rest ≤ 260 MB with r3 − r2 ≤ 8 MB;
- Mesa: r3 rest ≤ 180 MB with r3 − r2 ≤ 8 MB.

Paste both result tables into `tool/mem/README.md`.

- [ ] **Step 5: Commit**

```bash
git add desktop_flutter
git commit -m "feat(flutter): bare cards strip with paste, and the memory gate passing on NVIDIA and Mesa"
```

---

### Task 9: Tick the M1 rows in the parity inventory

**Files:**
- Modify: `docs/superpowers/specs/2026-11-06-flutter-parity-inventory.md`, by adding an `M1` evidence note to each row assigned to M1 in the roadmap.

**Interfaces:**
- **Consumes:** the roadmap's **M1** list (87 rows), and every test and loop from Tasks 1–8.

- [ ] **Step 1: Check the assignment is still whole**

Run: `python3 docs/superpowers/plans/roadmap_check.py`
Expected: `334 inventory rows, 334 assigned` and exit 0.

- [ ] **Step 2: Tick each M1 row with its evidence**

**Evidence** means a test name (`file::test`) or a loop line (`tool/it/<loop>.sh: <case>`) that shows the Flutter app does what the row says.

**Rows that M1 covers only as a hook** get the note `hook only → M3`:
- **P01-05:** the `isPaused` hook exists, and incognito arrives in M3.
- **PX-49 to PX-62:** settings read and written, but their behaviour lands in the milestone that owns them.

**A row with no evidence** means the task isn't done. Add the missing test to the task that owns that code, rather than ticking it.

- [ ] **Step 3: Commit**

```bash
git add docs/superpowers/specs/2026-11-06-flutter-parity-inventory.md
git commit -m "docs(flutter): tick M1 parity rows with their evidence"
```

## Outcome

Written by plan 8's audit (2026-11-07); progress was tracked in the ledger, so the boxes above stay unticked.

- **Built:** Tasks 1–9, 2ff0568..d1c8f0f. The final-review fixes are 076ef6c..2520ffd: a hidden second launch, minimising, the heap trim after an image read, two privacy holes carried over from v0.4.2, Electron's full-size thumbnails, and a memory gate that sees leaks.
- **Gates** (`tool/mem/README.md`): NVIDIA r8 248, legacy 250; Mesa r8 169, legacy 169. All OK.
- **Evidence:** the inventory's "M1 evidence": 57 done, 6 changed on purpose, 22 hook only and 2 holds by construction. Those 24 were built in later milestones, and plan 8's "Later evidence" table names their tests.
- **Carried:** the review's deferred minors went into the roadmap (bf3a51f). Plan 2a fixed six, plan 6 one, and plan 8 the last three: read limits, ownership, and the decode-memory check.
