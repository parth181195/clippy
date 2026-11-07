# Flutter desktop M2a: the panel, v2 — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace plan 1's bare strip with the owner's Panel v2: the Cards strip with the stage, search with type tokens, favourites/pins/delete, paste modes, edit before paste, multi-select, the right-click menu and Ctrl+K palette (running custom actions), footer, toasts, empty states, onboarding tips and the shortcuts sheet. It must stay inside the memory gate.

**Architecture:**
- **State:** all panel state lives in a `PanelModel` (a `ChangeNotifier` owned by `main.dart`) outside the widget tree. M1 unmounts the tree on every hide (spec §5.5), and P03-08 needs search, filters, selection and the edit draft to survive.
- **Widgets:** they read the model, and keys reach it through one `Shortcuts`/`Actions` layer above the always-focused search field.
- **Layout:** card widths are computed from `ClipSummary` alone, so scrolling the selection into view never needs a layout pass.
- **Data:** every DB change goes through `ClippyDb`, with v0.4.2's rules.

**Tech Stack:**
- Flutter 3 on Linux (GTK, X11 backend) and `window_manager` 0.5.2;
- `sqlite3` ^3.5.2 with bundled FTS5;
- `dbus` 0.8.0;
- system fonts through fontconfig: Ubuntu Sans and Ubuntu Sans Mono, falling back to Adwaita Sans, Cantarell, then sans-serif. Nothing is bundled.

**Spec:**
- [`../specs/2026-11-06-design-extract.md`](../specs/2026-11-06-design-extract.md) is the exact values for Panel v2, cited below as **X§n**.
- [`../specs/2026-11-05-flutter-desktop-design.md`](../specs/2026-11-05-flutter-desktop-design.md) §6.1 records the owner's decisions.
- [`../specs/2026-11-06-flutter-parity-inventory.md`](../specs/2026-11-06-flutter-parity-inventory.md) holds the v0.4.2 rows.
- The [roadmap](2026-11-06-flutter-desktop-roadmap.md) holds "Changed on purpose" and the deferred minors.

## Global Constraints

- **The design.** Panel v2 is built as designed. Values come from X§2–§4, and the plan cites sections instead of copying them. When X and the brief disagree, X wins (spec §6.1). The only additions allowed are accessibility fixes: contrast and a focus state.
- **Focus state, one style everywhere [my call]:** a 2 px `ring` outline at offset 2 on keyboard focus only. It applies to buttons, tabs, menu and palette rows, and icon buttons.
- **Motion:** 150 ms `Cubic(.2,.9,.3,1)` for the stage expanding and for overlays appearing (X§2.8, brief). Hover changes are instant. Respect `MediaQuery.disableAnimations`.
- **Data the designs show but history doesn't store** (copy counts, first and last copied, per-clip delivery, colour names, file kinds beyond the mime, Undo on merge): the slot is hidden (spec §6.1). There is no schema change in M2a.
- **Surfaces of later milestones are hidden, never stubbed:**
  - Send and the sync caption (M5);
  - the incognito button (M3);
  - the settings button and Ctrl+, (M2b);
  - the Codes tab, Ctrl+N and Ctrl+I (M4);
  - colour detail and Space (M3);
  - "Pick colour", "Take screenshot" and "Pair" in Ctrl+K (M3, M6, M5).

  Each takes a nullable callback, and `null` hides it.
- **Memory:** a full-size image never decodes in Dart. Cards and the stage decode thumbnails (≤ 320 px) through `ResizeImage` at their drawn size. No icon assets are loaded; glyphs are painted. After Task 6 and again after Task 13, `tool/mem/run.sh --gate` must pass on NVIDIA (≤ 260 MB) and Mesa (≤ 180 MB).
- **Keys:**
  - Typing always searches.
  - Every other action is a chord: X§5's keymap, as amended under "Calls" below.
  - Actions that change something ignore key-repeat (deferred minor). Arrows repeat.
- **Copy:** product copy is verbatim from X wherever X gives it. New copy follows the brief: plain words, says what happened, no exclamation marks.
- **Never** run a dev build in the owner's session. Every run of the app goes through `tool/it/session.sh` or `tool/mem/run.sh`. Kill only by recorded PID.
- **Commits** end with:
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01Gw4nqn9wApdomqLte1GQu8
  ```

## Calls made for this plan (listed for the owner) **[my call]**

1. **Link stage with previews off.** Previews arrive in M3. Until then the stage title is the **domain** at 28/33/600 and the path is the mono line under it (X§7 #11).
2. **Stage content for files:** a 28 px file glyph, the name at 18/24/600 (3 lines), then "3.4 MB · JPEG" at 12 px.
3. **Stage content for emoji:** the glyph at 72 px in a 200 px box on the left, like a colour swatch.
4. **Stage image title:** the preview, or "Image" when the preview is v0.4.2's generated `Image W×H`. The `W × H` line comes from the content PNG's header, never from the thumbnail.
5. **Colour stage secondary:** "Copy only Ctrl ↵" until M3's colour detail brings Copy HEX and the 1–4 keys. A bare digit can't coexist with typing (X§7 #16).
6. **Bare keys.** `?` opens the sheet only when the query is empty and there's no token; otherwise it types. Space always types in M2a, and M3 binds it to colour detail under the same empty-query rule.
7. **Ctrl+1–9** pastes the clip at that position in list order (Ctrl+1 is the first listed). The band digit is that position. Hints follow X§3.2.1: never on the selected or hovered card.
8. **The date token is deferred**, because no key reaches it. There is one type token at a time, as v0.4.2 had one type filter.
9. **The stage gets the hover bar on mouse-over** (send, favourite, pin, edit, delete, at bottom-right), so P03-26's five actions stay reachable by mouse (X§7 #9). The bar's buttons keep v0.4.2's tooltips with their keys (P03-26), styled as X§3.10's tooltip.
10. **Onboarding tips 2 and 3** (X§7 #18):
    - "Keep what matters" / "Ctrl S keeps a clip in Favourites. Ctrl Shift P pins it to the front."
    - "Everything else is in Ctrl K" / "Every action for the selected clip, and Clippy's own, is one search away."

    The step is stored in a new `settings` key, `ui_tip_step` (0–3, where 3 means done). Electron's `applySetting` ignores unknown keys.
11. **The first-run empty state's chord** is read from `settings.hotkeyPanel` and shown with spaces ("Ctrl Alt Shift V"), not hard-coded.
12. **Save & paste pastes the edited copy**, not the original (fixes P05-05's ⚠).
13. **Deleting a pinned or favourite clip** shows the warn toast "Pinned and favourite clips stay. Shift Del deletes it anyway." Shift+Del forces.
14. **Copy only (Ctrl+↵)** writes the clipboard, keeps the panel open and toasts "Copied". Clippy's own write is never captured.
15. **Ctrl+O:**
    - **Links:** opens the URL (`xdg-open`, as clip action 1 does).
    - **Images and files:** writes the content to `$XDG_RUNTIME_DIR/clippy/open/<id>.<ext>` (mode 700 directory) and `xdg-open`s it. The directory is emptied at start-up.
    - **Anything else:** nothing.
16. **Shift+Enter (paste as plain text)** writes only `text/plain`. Today that's what every text paste writes, so it differs only once rich representations are pasted. Images can't be pasted as plain text: the action is disabled, with the reason in Ctrl+K. "Paste with Ctrl+Shift+V" stays in Ctrl+K (roadmap).
17. **What closes on hide, and what doesn't.**
    - **Closed on hide:** the type menu, context menu, palette, sheet and onboarding tip.
    - **Survives:** the edit view and its draft, the query, the token, the tab, the selection and the multi-selection.
18. **Shift+←/→ also extend** the multi-selection in the horizontal strip; X lists Shift+↑/↓, which stay.
19. **The footer's left side is empty until M5** brings the sync caption.
20. **Placeholder copy (P02-10):**
    - no filter: "Search 214 clips…";
    - Favourites tab: "Search favourites…";
    - type token: "Search 12 links…". The nouns: text clips, images, links, code clips, colours, emoji, files.

## Review Focus

1. **FTS syntax in the query.** `"`, `*`, `-`, `(`, `)`, `:`, `^`, `NEAR`, `AND`, `OR`, `NOT` and a lone `"` must list matches as plain words and never throw (P02-04 ⚠). Owned by Task 2.
2. **List keys while the search field has focus.** Arrows, Enter, Backspace and Esc must act on the list while the caret stays in the field, and Backspace must still delete text when there's a query. Tests run with the real `TextField` focused. Owned by Task 8.
3. **Hiding mid-flow.** Hiding with the palette, menu, sheet or editor open, then showing again: overlays are gone, the editor and its draft are back, and no toast timer fires into an unmounted tree. Owned by Tasks 4 and 9.
4. **A new clip arriving during multi-select or edit.** The multi-selection keeps its ids. The selection moves to the newest clip (P01-19) without touching the editor's clip. Owned by Task 4.
5. **Extreme clips.** A 1×10000 image, a 10 000-character single line, RTL text, and emoji ZWJ sequences under a search highlight. Widths stay clamped, nothing overflows, and the highlight never splits a grapheme. Owned by Tasks 3 and 6.

---

## Row dispositions (all 70 M2a rows)

`=` means parity. `~` means changed on purpose (roadmap table). `→` means it belongs to the milestone named.

| Task | Rows |
|---|---|
| 1 | P05-17 = (thumbnails for phone images too) |
| 2 | P02-01 =, P02-02 =, P02-03 =, P02-04 = (⚠ fixed), P02-16 ~, P04-16 =, P05-04 =, P05-08 =, PX-32 = |
| 3 | P02-20 ~, P03-28 =, P03-29 =, P03-30 ~ |
| 4 | P01-19 =, P02-11 =, P02-21 =, P03-08 =, P03-33 ~ |
| 5 | PX-65 ~ |
| 6 | P03-25 ~, P03-26 ~, P05-10 ~, P05-11 ~, P05-12 ~, P05-13 ~, P05-14 =, P05-15 ~, P05-16 = |
| 7 | P02-05 ~, P02-06 ~, P02-10 ~, P02-14 ~, P03-10 ~, P03-21 ~, P03-22 ~, P03-24 ~, P03-31 =, P04-02 =, P14-09 ~ |
| 8 | P02-07 ~, P02-08 =, P02-09 =, P02-12 ~, P04-03 ~, PX-18 ~, PX-19 ~, PX-20 ~, PX-21 ~ |
| 9 | P03-23 ~, P05-01 =, P05-02 =, P05-03 ~, P05-05 = (⚠ fixed), P05-06 =, P05-07 ~, P05-09 = |
| 10 | P03-27 =, PX-15 =, PX-16 = |
| 11 | P04-09 =, P04-10 ~, P04-11 ~, P04-12 ~ (chosen order, S6), P04-13 ~ (same), P04-14 = |
| 12 | P14-08 ~, P14-10 ~, P14-11 ~, PX-25 = |
| — | P04-15 → M5 (send needs a phone); PX-17 → M2b (Ctrl+,; Pair is Ctrl+K in M5) |

Task 13 records the evidence for every row in the inventory.

---

### Task 1: Plan 1 carry-overs and thumbnails for phone images

**Files:**
- Modify:
  - `lib/paste/paste_service.dart`
  - `lib/panel/panel_window.dart`
  - `lib/shell/app_service.dart`
  - `lib/main.dart`
  - `lib/capture/watcher.dart`
  - `lib/capture/thumbnail_backfill.dart`
  - `lib/data/clippy_db.dart`
  - `linux/runner/clipboard_channel.cc:145`
  - `tool/it/session.sh:17-18`
  - `tool/it/paste.sh`
- Test:
  - `test/paste/paste_service_test.dart`
  - `test/shell/app_service_test.dart`
  - `test/capture/watcher_test.dart`
  - `test/capture/thumbnail_backfill_test.dart`

**Interfaces:**
- Produces:
  - `ClippyAppService(Future<AppHandlers> handlers)`: calls wait for the handlers.
  - `List<int> ClippyDb.imageClipsWithoutThumbnail()`.
  - `backfillThumbnails` also creates missing thumbnails.
  - `PanelWindow.hideForPaste()`: unmaps now and releases memory after.

- [ ] **Step 1: Write the failing tests.**
  - `app_service_test.dart::a call that arrives before start-up finishes runs once the handlers are ready`: call `Show` on a service built with an uncompleted `Completer<AppHandlers>`; assert `onShow` has not run; complete it; assert `onShow` ran once.
  - `watcher_test.dart::an image already on the clipboard at start is captured once`: the fake holds an image and isn't owned by us. Start the watcher; expect one `CapturedImage`, and none after a later text-only poll.
  - `thumbnail_backfill_test.dart::an image clip with no thumbnail gets one cut from its content`: insert an image clip with no thumbnail row, run the backfill with a fake `cut`, and assert `thumbnailFor(id)` is the cut bytes.
  - `paste_service_test.dart::the chord is pressed within 320 ms of the paste starting`: use a fake clock that advances only through the injected `sleep` and a `hidePanel` that takes 0 ms. Sum the sleeps before `pasteChord`; assert ≤ 320 ms. Also assert the clipboard write happened before the chord.
- [ ] **Step 2: Run them.** `cd desktop_flutter && flutter test test/shell test/capture test/paste`. The four new tests fail.
- [ ] **Step 3: Implement.**
  - **Queued calls:** `ClippyAppService` awaits the handlers' future in each method. `main.dart` registers the object right after `claimAppName` and completes the handlers once the panel and paste exist.
  - **Image at start:** the watcher enqueues one read with an image at start.
  - **Backfill:** it also walks `imageClipsWithoutThumbnail()`, cutting from `contentFor(id)`.
  - **Paste latency:**
    - Measure first: add `[paste] +Nms <stage>` log lines and run `tool/it/paste.sh` to find where the ~620 ms goes.
    - The expected cause: `hide()` waits for the memory release (frames) before unmapping.
    - `hideForPaste()` unmaps at once and queues `_memory.release()` behind the paste on `_serial`.
    - `PasteService` takes `hidePanel: panel.hideForPaste`.
  - **Comments:** fix the three wrong comments the roadmap lists.
- [ ] **Step 4: Make paste.sh's own-write check able to fail.**
  - The watcher logs `[capture] emitted <kind>` on every emission. paste.sh counts those lines after `PasteLast` and requires 0, in place of the row count.
  - paste.sh also asserts the time from `PasteLast` to `PasteChord`, taken from `fake.log`'s timestamps (add `Date.now()` to fake-shell.js's log line), is ≤ 400 ms.
- [ ] **Step 5: Verify.** `flutter test` passes. `tool/it/session.sh tool/it/paste.sh` and `tool/it/session.sh tool/it/dbus.sh` print only `OK` lines.
- [ ] **Step 6: Commit.** `fix(flutter): plan 1's deferred minors — queued D-Bus calls, launch image, faster paste, phone thumbnails`

### Task 2: History queries and changes

**Files:**
- Modify:
  - `lib/data/clip.dart`
  - `lib/data/clippy_db.dart`
  - `lib/capture/pipeline.dart`: export its preview rule as `previewFor(String text)`.
- Create: `lib/data/fts.dart`
- Test:
  - `test/data/fts_test.dart`
  - `test/data/clippy_db_queries_test.dart`

**Interfaces:**
- Consumes: `ClippyDb.insertClip`, and `detectType` from `lib/capture/detect.dart`.
- Produces:
  - `ClipSummary` gains `String mime`, `int byteSize` (`length(content)`) and `int? thumbWidth, thumbHeight` (from the thumbnail's IHDR, the way `thumbnailSizes()` reads it).
  - `class ClipQuery { const ClipQuery({this.text = '', this.type, this.favouritesOnly = false}); final String text; final ContentType? type; final bool favouritesOnly; }`
  - `String? ftsQuery(String text)` in `fts.dart`.
  - `List<ClipSummary> ClippyDb.queryClips(ClipQuery q, {int limit = 500})`
  - `({int total, int favourites, Map<ContentType, int> byType}) ClippyDb.counts()`
  - `bool ClippyDb.toggleFavorite(int id)` and `bool ClippyDb.togglePin(int id)` return the new state.
  - `bool ClippyDb.deleteClip(int id, {bool force = false})` returns false when refused.
  - `({int deleted, int kept}) ClippyDb.deleteMany(Iterable<int> ids)`
  - `InsertResult ClippyDb.saveEdited(int originalId, String text, {required int nowMs})`
  - `InsertResult? ClippyDb.merge(List<int> idsInListOrder, {required int nowMs})` returns null with fewer than two text-shaped clips.
  - `List<ClipAction> ClippyDb.actionsFor(ContentType t)`, with `class ClipAction { final int id; final String label; final String kind; final String? command; final List<String> args; }` parsed from `params_json`.
  - `({int width, int height})? ClippyDb.imageSize(int id)` reads the content's IHDR.

- [ ] **Step 1: Write the failing tests.**
  - **`fts_test.dart`:**
    - `ftsQuery('')` is null;
    - `ftsQuery('react  three')` is `'"react"* "three"*'`;
    - `ftsQuery('a"b')` is `'"a""b"*'`;
    - `ftsQuery('NEAR(')`, `ftsQuery('-x')`, `ftsQuery('a:b')` and `ftsQuery('^')` each produce only quoted terms.
  - **`clippy_db_queries_test.dart`:**
    - `queryClips orders pinned, then favourites, then newest`
    - `queryClips caps at 500` (P02-01): insert 510, get 500.
    - `search is a prefix match over the preview` (P02-02): "reac" finds "react"; text past 280 characters isn't found.
    - `search, type and favourites combine` (P02-03).
    - `FTS syntax never throws` (Review Focus 1): each string from the fts tests returns a list.
    - `delete refuses pinned and favourite clips unless forced` (P02-16).
    - `deleteMany keeps pinned and favourites and counts them` (P04-14).
    - `saveEdited makes a new clip with the same type and mime, source "Clippy (edited)", and dedupes` (P05-04, P05-08).
    - `merge joins text clips in list order with newlines, detects the type, source "Clippy (merged)", and leaves the originals` (P04-13).
    - `merge skips images and files, and needs two text clips`.
    - `pasting an older clip doesn't reorder history` (P04-16): `insertClip` with existing content keeps `created_at`.
    - `actionsFor(link) returns the seeded "Open in browser"` (PX-32).
    - `imageSize reads the content PNG header`.
- [ ] **Step 2: Run them.** `flutter test test/data` fails on the missing symbols.
- [ ] **Step 3: Implement.**
  - **Search:** `queryClips` adds `id IN (SELECT rowid FROM clips_fts WHERE clips_fts MATCH ?)` when `ftsQuery` isn't null.
  - **Edited copies:** `saveEdited` uses `previewFor`. It does not call any new-clip callback (P05-08: no sound, sync or event).
- [ ] **Step 4: Verify.** `flutter test` passes, including plan 1's suites.
- [ ] **Step 5: Commit.** `feat(flutter): history queries — search, counts, favourite/pin/delete, edit and merge`

### Task 3: Clip meta — names, app colours, times, languages

**Files:**
- Create:
  - `lib/panel/clip_meta.dart`
  - `lib/ui/oklch.dart`
  - `test/ui/oklch_fixtures.json`, generated in Step 1.
- Test:
  - `test/panel/clip_meta_test.dart`
  - `test/ui/oklch_test.dart`

**Interfaces:**
- Produces:
  - `String? friendlyApp(String? appId)`: a port of `desktop/renderer/src/lib/clipMeta.ts` (P03-29), including the 28-character cut for window titles.
  - `class AppMark { final String name; final String initial; final Color color; }`
  - `AppMark? appMark(String? appId)`: null when there's no app.
  - `Color mixOklch(Color a, Color b, double amountOfA)`
  - `String? codeLanguage(String text)`: a port of `clipMeta.ts:48-63` (P03-28); null for the generic "code".
  - `String relativeTime(int createdAtMs, DateTime now)`
  - `({String domain, String path})? splitUrl(String url)`
  - `String fileLabel(int bytes, String mime, String name)`
  - `Color inkOn(Color fill)`

- [ ] **Step 1: Generate the OKLCH fixtures from Chromium.**
  - In the Playwright browser, for each app colour below, render a `div` with `background: color-mix(in oklch, <app> 36%, #0D0D10)`, and also with 18% against `#FFFFFF`.
  - Paint each computed colour to a 1×1 canvas and read `getImageData`.
  - Save the `[app, card, amount, r, g, b]` rows to `test/ui/oklch_fixtures.json`.
- [ ] **Step 2: Write the failing tests.**
  - **`oklch_test.dart::matches Chromium's color-mix within 2 per channel`:** for every fixture row. This settles how a near-achromatic card's hue is handled.
  - **`clip_meta_test.dart`:**
    - `friendlyApp` cases from clipMeta.ts: `org.gnome.Ptyxis` → "Ptyxis", `google-chrome` → "Chrome", and a 40-character window title is cut to 28.
    - `appMark('google-chrome')` is Chrome, `#3B6FD8`, "C".
    - An unknown id gets a stable hashed colour: the same id gives the same colour, and two ids give two colours.
    - `appMark(null)` is null.
    - `relativeTime`:
      - 20 s → "Just now";
      - 13 min → "13 min ago";
      - 3 h → "3 h ago";
      - yesterday 23:00, seen at 01:00 → "Yesterday";
      - 3 days → a weekday ("Sun");
      - 9 days → "28 Oct".
    - `codeLanguage`: the v0.4.2 cases (bash, json, sql, html, rust, go, py, ts, js, css, yaml).
    - `splitUrl('https://vercel.com/blog/x?y=1')` is (`vercel.com`, `/blog/x?y=1`); `www.` is dropped.
    - `fileLabel(3565158, 'image/jpeg', 'IMG.jpg')` is "3.4 MB · JPEG"; an unknown mime uses the extension, else "FILE".
    - `inkOn`: `#FFFFFF` → `#000`, `#000000` → `#fff`, with the 0.18 luminance threshold.
    - `clamps: a 10 000-character title and RTL text pass through friendlyApp without throwing` (Review Focus 5).
- [ ] **Step 3: Implement.**
  - **The app colour table:**
    - X§2.1's seven: Chrome, Slack, Ghostty, Figma, Files (`org.gnome.Nautilus`), Screenshot, VS Code.
    - Plus v0.4.2's SourceIcon set (P03-30):
      - Firefox `#E25920`;
      - terminals (`org.gnome.Console`, `org.gnome.Terminal`, `org.gnome.Ptyxis`, kitty, alacritty, wezterm) `#3A3A55`;
      - WebStorm and the other JetBrains IDEs `#087CFA`;
      - Obsidian `#7C3AED`;
      - Spotify `#1DB954`;
      - Zed `#084CCF`;
      - notes apps `#C9A227`;
      - Ente Auth `#8F33D6`.
    - **The fallback** for an unknown app: `oklch(0.55 0.12 h)` with `h = fnv1a(appId) % 360`, converted to sRGB.
  - **`relativeTime`:** calendar-day comparisons in local time.
- [ ] **Step 4: Verify.** `flutter test test/ui test/panel` passes.
- [ ] **Step 5: Commit.** `feat(flutter): clip meta — friendly names, app colours (OKLCH, checked against Chromium), times`

### Task 4: PanelModel — the panel's state, outside the tree

**Files:**
- Create:
  - `lib/panel/panel_model.dart`
  - `lib/panel/strip_layout.dart`
- Test:
  - `test/panel/panel_model_test.dart`
  - `test/panel/strip_layout_test.dart`

**Interfaces:**
- Consumes: Task 2's `ClippyDb` API and Task 3's `relativeTime`.
- Produces:
  - `enum PanelTab { all, favourites }` (M4 adds `codes`).
  - `enum PanelView { list, edit }`
  - `sealed class PanelOverlay`, with the cases `TypeMenu`, `ContextMenu(int clipId, Offset at)`, `Palette`, `Sheet` and `Tip(int step)`.
  - `enum ToastTone { ok, warn }`
  - `class Toast { final String text; final ToastTone tone; final String? action; final VoidCallback? onAction; }`
  - `class PanelModel extends ChangeNotifier`:
    - **Constructor:** `PanelModel({required ClippyDb db, DateTime Function()? now, Duration toastFor = const Duration(milliseconds: 2400)})`.
    - **Getters:**
      - `String query`
      - `ContentType? typeToken`
      - `PanelTab tab`
      - `List<ClipSummary> clips`
      - `int? selectedId`
      - `ClipSummary? get selected`
      - `List<int> chosen`: ids in list order
      - `PanelView view`
      - `int? editingId`
      - `String? editDraft`
      - `PanelOverlay? overlay`
      - `Toast? toast`
      - `({int total, int favourites, Map<ContentType, int> byType}) counts`
      - `bool get multi => chosen.isNotEmpty`
    - **Methods:**
      - `refresh()`
      - `setQuery(String)`
      - `setType(ContentType?)`
      - `bool removeLastToken()`
      - `setTab(PanelTab)`
      - `toggleFavouritesTab()`
      - `move(int delta)`: wraps (P02-21).
      - `select(int id)`
      - `toggleChosen(int id)`
      - `chooseRangeTo(int id)`
      - `extend(int delta)`
      - `clearChosen()`
      - `onNewClip(int id)`
      - `EscapeResult escape()`: `enum EscapeResult { cleared, closedOverlay, leftView, hide }`.
      - `openOverlay(PanelOverlay)` and `closeOverlay()`
      - `onHidden()`: closes overlays (Call 17).
      - `startEdit(int id)`, `setDraft(String)` and `endEdit()`
      - `showToast(String text, {ToastTone tone = ToastTone.ok, String? action, VoidCallback? onAction})`
  - `double cardWidth(ClipSummary c)`: X§3.2.1's table; images use `thumbWidth/thumbHeight × 224`, clamped 150–460, or 248 with no thumbnail.
  - `double stageWidth(double panelWidth)`: 620 at ≥ 1920, else 520.
  - `class StripLayout`:
    - `StripLayout.compute(List<ClipSummary> clips, {int? stageIndex, required double panelWidth})`
    - `List<double> lefts`, `List<double> widths`, `int? hairlineAfter` (the index of the last pinned clip), `double extent`
    - `double reveal(int index, {required double viewport, required double offset})`

- [ ] **Step 1: Write the failing tests.** All use a temporary DB and a fixed clock.
  - `the list re-queries on every query, token and tab change` (P02-03).
  - `refresh keeps the selected clip when it's still listed, else selects the first` (P02-11).
  - `a new clip re-lists and selects the newest, even while hidden` (P01-19).
  - `a new clip during multi-select keeps the chosen ids` (Review Focus 4).
  - `a new clip during edit leaves the editing id and draft alone` (Review Focus 4).
  - `move wraps at both ends` (P02-21).
  - `removeLastToken removes the type token, and returns false with nothing to remove` (P02-08).
  - `escape clears the multi-selection, then the query and token, then asks to hide` (PX-21 ~).
  - `escape in an overlay closes it; in edit it leaves edit`.
  - `onHidden closes overlays and keeps the query, token, tab, selection, multi-selection and edit draft` (P03-08, Review Focus 3).
  - `a toast clears itself after 2.4 s; dispose cancels the timer` (PX-25, Review Focus 3): fakeAsync, dispose at 1 s, elapse 5 s, no error.
  - **`strip_layout_test.dart`:**
    - widths per type from X§3.2.1;
    - a 1080×2400 thumbnail gives 150, and a 1280×400 gives 460 (X's own examples);
    - a 1×10000 thumbnail gives 150 (Review Focus 5);
    - the stage replaces its card's width;
    - `hairlineAfter` is the last pinned index, or null with no pins;
    - `reveal` scrolls the minimum distance to show an index.
- [ ] **Step 2: Run them.** `flutter test test/panel/panel_model_test.dart test/panel/strip_layout_test.dart` fails.
- [ ] **Step 3: Implement.** The selection is tracked by id. The edit draft and toast timer live in the model.
- [ ] **Step 4: Verify.** `flutter test` passes.
- [ ] **Step 5: Commit.** `feat(flutter): PanelModel — panel state that survives the unmount on hide`

### Task 5: v2 tokens, glyphs and primitives

**Files:**
- Modify: `lib/ui/tokens.dart` (keep `contrastOnBlack`; `Bone` goes once Task 7 replaces its last user).
- Create:
  - `lib/ui/glyphs.dart`
  - `lib/ui/primitives.dart`
- Test:
  - `test/ui/tokens_test.dart`
  - `test/ui/glyphs_test.dart`
  - `test/ui/primitives_test.dart`
- Create: `test/shots/shots.dart`. It loads the system fonts into the test engine for every later visual check.

**Interfaces:**
- Produces:
  - `class ClippyColors extends ThemeExtension<ClippyColors>`, with X§2.1's tokens as fields: `bg`, `card`, `pop`, `fg`, `t2`, `t3`, `hl`, `hv`, `sf`, `sel`, `pri`, `prifg`, `ring`, `stage`, `stagefg`, `stagebtn`, `stagebtnfg`, `stagering`, `bm`, `ok`, `warn`, `warnt`.
    - `ClippyColors.oled()`. M2b adds `dark()`, `light()` and `withAccent()`.
    - `Color ink(double alpha)` returns `fg` at that alpha.
  - `abstract final class ClippyText`:
    - `TextStyle sans(double size, {double? height, FontWeight weight = FontWeight.w400})` and `TextStyle mono(...)`.
    - Families: `Ubuntu Sans` with fallback `['Adwaita Sans', 'Cantarell', 'sans-serif']`; mono `Ubuntu Sans Mono` with `['monospace']`.
    - Always sets `fontVariations: [FontVariation('wght', weight.value)]`, because the fonts are variable, and tabular figures through `fontFeatures` when `tabular: true`.
  - `ThemeData clippyTheme(ClippyColors c)`
  - `enum Glyph { search, incog, settings, star, pin, phone, edit, trash, x, up, down, file, warn }`
  - `GlyphIcon(Glyph g, {double size = 16, Color? color, bool filled = false})`: painted from X§2.7's geometry on a 16-unit box, stroke 1.4 scaled with size.
  - **Primitives:**
    - `KeyHint(String label, String keys, {bool primary = false})`
    - `TextBtn(label, {keys, onPressed})`
    - `PrimaryBtn(label, {keys, onPressed})`
    - `IconBtn(Glyph, {tooltip, keys, onPressed, active})`: 32×32, radius 4.
    - `Popover(child, {width})`: `pop` surface, radius 8, X§2.5's menu shadow.
    - `StateDot(DotState)`: `ok`, `warn` or `hollow`.
    - `FocusRing(child)`: the Global Constraints focus style.
  - **`test/shots/shots.dart`:**
    - `Future<void> loadSystemFonts()` reads `fc-match -f '%{file}'` for the two families.
    - `Future<void> shoot(WidgetTester t, Widget w, Size size, String name)` writes `build/shots/<name>.png` through `RepaintBoundary.toImage`, under `t.runAsync`.

- [ ] **Step 1: Write the failing tests.**
  - `tokens_test.dart::t3 meta text clears 4.5:1 on the OLED background`: keep plan 1's contrast test, re-pointed at `ClippyColors.oled().t3`.
  - `glyphs_test.dart::every glyph paints at 12, 14, 16, 20 and 28 without throwing`.
  - `primitives_test.dart`:
    - `IconBtn shows its tooltip with the key`.
    - `FocusRing draws only on keyboard focus`: it appears after a Tab focus, not after a pointer press.
- [ ] **Step 2: Run them; they fail.**
- [ ] **Step 3: Implement.** `clippyTheme` installs `ClippyColors` as an extension and keeps NoSplash.
- [ ] **Step 4: Verify.** `flutter test` passes. `flutter test --tags shots test/shots` writes a glyph sheet PNG that looks like X§2.7: check it by eye against `render_preview` of Panel v2's A1.
- [ ] **Step 5: Commit.** `feat(flutter): v2 tokens, painted glyphs, primitives and a real-font shot harness`

### Task 6: Cards and the stage

**Files:**
- Create:
  - `lib/panel/cards/clip_card.dart`
  - `lib/panel/cards/card_body.dart`
  - `lib/panel/cards/stage.dart`
  - `lib/panel/cards/hover_bar.dart`
  - `lib/panel/cards/highlight.dart`
  - `lib/panel/clip_image.dart`: move `ClipThumbnail` here from `strip.dart`.
- Test:
  - `test/panel/cards_test.dart`
  - `test/panel/highlight_test.dart`
  - `test/shots/cards_shots_test.dart`, tagged `shots`.

**Interfaces:**
- Consumes:
  - Task 2's `ClipSummary` fields and `imageSize`;
  - Task 3's meta;
  - Task 4's `cardWidth` and `stageWidth`;
  - Task 5's tokens and primitives.
- Produces:
  - `ClipCard`:
    ```dart
    ClipCard({required ClippyDb db, required ClipSummary clip, required String query,
      int? hint, bool hovered = false, bool chosen = false, int? order,
      required ClipCardActions actions})
    ```
  - `ClipCardActions { VoidCallback? onSend; VoidCallback onFavourite; VoidCallback onPin; VoidCallback? onEdit; VoidCallback onDelete; }`
  - `Stage`:
    ```dart
    Stage({required ClippyDb db, required ClipSummary clip, required String query,
      required double width, required StageActions actions, bool hovered = false,
      required ClipCardActions bar})
    ```
  - `StageActions { VoidCallback onPaste; ({String label, String keys, VoidCallback run})? secondary; VoidCallback? onSend; }`
  - `List<InlineSpan> highlight(String text, String query, TextStyle base, TextStyle match)`: case-insensitive prefix matches of each query term, on grapheme boundaries.

- [ ] **Step 1: Write the failing tests.**
  - **`highlight_test.dart`:**
    - "React" in "react three fiber, React" marks both occurrences;
    - a ZWJ family emoji and Hebrew text are never split mid-grapheme (Review Focus 5);
    - an empty query returns one span.
  - **`cards_test.dart`:** widget tests with a fixture DB, view at 1×.
    - `the band shows the app name and "time · language"` (X§3.2.1, P03-28).
    - `a phone clip shows the device name, a neutral band and the phone glyph`.
    - `a clip with no app shows the time as the name and no tile`.
    - `the star shows only on favourites`.
    - `the Ctrl hint digit shows, except on the hovered card` (Call 7).
    - `the hover bar has send, favourite, pin, edit and delete; edit only for text, code and link; no send while onSend is null` (P03-26, Global Constraints).
    - `a chosen card shows its order badge and no hover bar` (X§3.2.1).
    - `text clamps to 9 lines, code to 9 lines with no wrap, and the link path to 8` (X§4).
    - `a colour card fills with the colour and inks the hex by luminance` (P05-13).
    - `an image card decodes its thumbnail at the card's size and shows a placeholder until then` (P05-16): assert the `ResizeImage` size.
    - `a file card shows the glyph, the name and "3.4 MB · JPEG"` (P05-14).
    - **The stage:**
      - `the stage shows Paste and the type's secondary from X§3.2.2, with Calls 1–5 applied`;
      - `the stage image box is min(aspect × 272, 340) wide`;
      - `the stage's W × H comes from imageSize, not the thumbnail` (Call 4).
    - `a 10 000-character text clip and a 1×10000 image render without overflow` (Review Focus 5): no `FlutterError`.
- [ ] **Step 2: Run them; they fail.**
- [ ] **Step 3: Implement** to X§3.2.1, X§3.2.2 and X§4.
  - **Band:** the colour is `mixOklch(appMark.color, card, bm)`; with no app it is `ink(.07)`.
  - **Sizes:** images decode through `ResizeImage(ClipThumbnail(db, id), width:, height:, policy: fit)` at the drawn size × dpr. The stage expands over 150 ms (Global Constraints).
- [ ] **Step 4: Shots.** `test/shots/cards_shots_test.dart` renders, at 1920×288:
  - the fixture strip: X§3.2's sample order, with link, code, text, the phone and wide shots, colour, emoji, file, JSON and no-app text;
  - the stage for each type.

  Run `flutter test --tags shots`. Compare `build/shots/*.png` with `render_preview` of Panel v2's B1, which is the same width. Fix spacing, type and colour until they match, up to the fixture differences.
- [ ] **Step 5: The memory gate.** Wire the cards into the existing `CardsStrip` temporarily, through a `ClipCard` per item. The real strip lands in Task 7. Then run `tool/mem/run.sh --gate` and `--mesa --gate`. Both must pass. If NVIDIA goes over 260, the usual suspects are the per-card `ClipRRect`s and shadow layers; prefer `DecoratedBox` with `borderRadius`.
- [ ] **Step 6: Verify.** `flutter test` passes.
- [ ] **Step 7: Commit.** `feat(flutter): v2 cards and the stage, per clip type`

### Task 7: The panel — header, strip, footer

**Files:**
- Create:
  - `lib/panel/panel_view.dart`
  - `lib/panel/header.dart`
  - `lib/panel/footer.dart`
  - `lib/panel/type_menu.dart`
- Replace: `lib/panel/strip.dart` (the `CardsStrip` from plan 1 goes).
- Modify:
  - `lib/panel/mem_selftest.dart`: drive `PanelView` through its `ScrollController`, as before.
- Test:
  - `test/panel/panel_view_test.dart`
  - `test/panel/strip_test.dart` (rewritten)
  - `test/shots/panel_shots_test.dart`

**Interfaces:**
- Consumes: Tasks 4 to 6.
- Produces:
  - `enum PasteMode { normal, plainText, shiftedChord }` in `lib/paste/paste_service.dart`, and `pasteClip(int id, {PasteMode mode = PasteMode.normal})`. Only `normal` behaves differently until Task 8 implements the other two.
  - `PanelView`:
    ```dart
    PanelView({required PanelModel model, required ClippyDb db, required PanelCallbacks on,
      ScrollController? controller, required String panelChord})
    ```
  - `PanelCallbacks`:
    ```dart
    PanelCallbacks { void Function(int id, PasteMode mode) paste; VoidCallback hide;
      void Function(int id)? send; VoidCallback? incognito; VoidCallback? settings; ... }
    ```
    Task 10 adds the action callbacks to this record.
  - `Strip`: `Strip({required PanelModel model, required ClippyDb db, required ScrollController controller, ...})`
  - `Header` and `Footer`, each reading the model.
  - `TypeMenu`: a popover listing the seven types with their whole-history counts; Enter or a click sets the token.

- [ ] **Step 1: Write the failing tests** (`panel_view_test.dart`, `strip_test.dart`).
  - `the placeholder carries the count, per Call 20` (P02-10).
  - `the token shows "type Link" with an x that removes it` (P02-05).
  - `tabs All and Favourites switch the list; the selected tab is underlined` (P02-06).
  - `no incognito or settings button while their callbacks are null` (P03-21, Global Constraints).
  - `pinned clips lead, followed by the hairline` (P02-14).
  - `a click selects and doesn't paste; the stage's Paste button pastes` (P04-02).
  - `the vertical wheel scrolls the strip sideways at 2× the delta` (P03-31).
  - `selecting past the right edge scrolls the minimum distance` (P03-10, P02-21).
  - `the footer shows "Actions Ctrl K · Shortcuts ?" while the stage shows, and the type's actions otherwise` (X§3.4, P14-09).
  - `right-click opens the context menu overlay for that clip` (the menu itself is Task 10).
  - `the strip lists 500 clips and builds only the visible ones`: count the built `ClipCard`s.
- [ ] **Step 2: Run them; they fail.**
- [ ] **Step 3: Implement** to X§2.3, X§3.1, X§3.2 and X§3.4.
  - **The strip:**
    - a `ListView.builder` with no extent;
    - per-item width from `StripLayout`;
    - a `Listener` turns `PointerScrollEvent.scrollDelta.dy` into horizontal `jumpTo` at 2×;
    - the 3 px scroll thumb is painted per X§2.5.
  - **The search field:**
    - a `TextField` with no decoration;
    - cursor 2×24 in `ring`;
    - text 20 px;
    - the placeholder from Call 20;
    - focused on every show (PX-18).
  - **Cleanup:** remove `Bone`, which now has no users.
- [ ] **Step 4: Shots.** Render at 1920×380 and 2560×380:
  - A1/B1 (stage + hover);
  - S1 (token + query + highlight);
  - B5 (1440).

  Compare each with `render_preview` of the same frame, and fix differences.
- [ ] **Step 5: Run the memory gate again.** `tool/mem/run.sh --gate` and `--mesa --gate` both pass. Add the row to `tool/mem/README.md`.
- [ ] **Step 6: Verify.** `flutter test` passes.
- [ ] **Step 7: Commit.** `feat(flutter): the v2 panel — search header with tokens and tabs, the strip, the footer`

### Task 8: Keys — typing always searches

**Files:**
- Create: `lib/panel/keymap.dart`
- Modify:
  - `lib/panel/panel_view.dart`
  - `lib/paste/paste_service.dart`: implement Task 7's `PasteMode`. `plainText` writes only `text/plain`, and `shiftedChord` forces Ctrl+Shift+V. Terminals still force it (P04-04).
- Test:
  - `test/panel/keymap_test.dart`
  - `test/paste/paste_service_test.dart`

**Interfaces:**
- Produces: the intents `MoveIntent(int)`, `PasteIntent(PasteMode)`, `CopyOnlyIntent`, `PickIntent(int n)`, `FavouriteIntent`, `PinIntent`, `EditIntent`, `DeleteIntent(bool force)`, `OpenIntent`, `MergeIntent`, `PaletteIntent`, `TypeMenuIntent`, `SheetIntent`, `EscapeIntent`, `RemoveTokenIntent`, `ToggleFavouritesTabIntent` and `ExtendIntent(int)`.
  - `Map<ShortcutActivator, Intent> panelShortcuts`
  - `Widget PanelKeys({required PanelModel model, required PanelCallbacks on, required Widget child})`

  The keymap is X§5, as amended by Calls 5–8:
  - **Moving:**
    - ←/→/↑/↓ move, and repeat;
    - Shift+arrows extend (Call 18);
    - Ctrl+1–9 pick.
  - **Pasting:**
    - ↵ pastes;
    - Shift+↵ pastes plain text;
    - Ctrl+↵ copies only.
  - **Clip actions:**
    - Ctrl+S favourite;
    - Ctrl+Shift+P pin;
    - Ctrl+E edit;
    - Del delete, and Shift+Del forces it;
    - Ctrl+O open;
    - Ctrl+M merge.
  - **Menus and filters:**
    - Ctrl+K palette;
    - Ctrl+P type menu;
    - `?` opens the sheet (Call 6);
    - Backspace on an empty query removes the token;
    - Alt pressed and released alone toggles Favourites;
    - Esc runs `model.escape()` and hides when it returns `hide`.

  Nothing that changes something includes repeats.

- [ ] **Step 1: Write the failing tests.** Each pumps `PanelView` and focuses the real search `TextField` before sending keys (Review Focus 2).
  - `arrows move the selection while the caret stays in the search field`.
  - `Enter pastes the selected clip in normal mode; held Enter pastes once` (deferred minor: key-repeat).
  - `Shift+Enter pastes as plain text; Ctrl+Enter copies only and toasts "Copied"` (P04-03 ~, Call 14).
  - `Backspace deletes query text; on an empty query it removes the token` (P02-08).
  - `typing a letter searches; Ctrl+S favourites without typing "s"` (PX-18, P02-12).
  - `Alt alone toggles Favourites; Alt+Tab doesn't` (P02-09).
  - `? opens the sheet only on an empty query` (Call 6).
  - `Ctrl+3 pastes the third clip in list order` (Call 7).
  - `Esc clears the query, then hides` (PX-21).
  - `Delete on a pinned clip toasts the warning; Shift+Delete deletes it` (Call 13, P02-16).
  - `Ctrl+O on a link runs the open action; on text it does nothing` (PX-20 ~).
  - **`paste_service_test.dart`:** `shiftedChord forces Ctrl+Shift+V`; `plainText writes text only`.
- [ ] **Step 2: Run them; they fail.**
- [ ] **Step 3: Implement.**
  - `Shortcuts` and `Actions` wrap the panel, above the `TextField`, so the field's own default actions are overridden for the arrow, Enter and Escape intents.
  - The field keeps its caret at the end.
  - Alt-alone uses a `HardwareKeyboard` handler that tracks an Alt down/up with no key between them.
- [ ] **Step 4: Verify.** `flutter test` passes.
- [ ] **Step 5: Commit.** `feat(flutter): the v2 keymap — typing always searches, every action is a chord`

### Task 9: Edit before paste

**Files:**
- Create: `lib/panel/edit_view.dart`
- Modify: `lib/panel/panel_view.dart`, so the body shows `EditView` while `model.view == PanelView.edit`.
- Test: `test/panel/edit_view_test.dart`

**Interfaces:**
- Consumes:
  - `ClippyDb.contentFor` and `ClippyDb.saveEdited`;
  - `PanelModel.startEdit`, `setDraft` and `endEdit`;
  - `PasteService.pasteClip`.
- Produces: `EditView({required PanelModel model, required ClippyDb db, required void Function(int id) pasteNew})`

- [ ] **Step 1: Write the failing tests.**
  - `Ctrl+E opens the editor for text, link, code and emoji` (P05-01).
  - `image, file and colour show "Edit isn't available for image clips"` (P05-09), and the same for file and colour. Colour detail arrives in M3.
  - `the editor shows the preview, then the full content; Save reads "Loading…" and is disabled until then; the caret ends at the end` (P05-02).
  - `the meta line and the counts read as in X§3.9` (P05-03 ~).
  - `code and links edit in Ubuntu Sans Mono; short content gets a one-line box` (P05-07).
  - `Ctrl+S saves an edited copy and returns to the list with it selected` (P05-04).
  - `Ctrl+Enter saves and pastes the new copy` (Call 12, P05-05).
  - `Esc and Cancel leave without saving` (P05-06).
  - `the draft survives hide and show` (Call 17, Review Focus 3): pump the editor, set text, unmount and remount; the text is back.
  - `while editing, typing goes to the editor and the search field doesn't take focus` (P03-23 ~).
- [ ] **Step 2: Run them; they fail.**
- [ ] **Step 3: Implement** to X§3.9. The search header stays, with its field read-only while editing.
- [ ] **Step 4: Shots.** Render S5 and compare it with `render_preview`.
- [ ] **Step 5: Verify.** `flutter test` passes.
- [ ] **Step 6: Commit.** `feat(flutter): edit before paste, with the draft kept across hide`

### Task 10: The right-click menu, the Ctrl+K palette, and running actions

**Files:**
- Create:
  - `lib/panel/context_menu.dart`
  - `lib/panel/palette.dart`
  - `lib/actions/run_action.dart`
  - `lib/actions/open_clip.dart`
- Modify:
  - `lib/panel/panel_view.dart`
  - `lib/main.dart`: empty `$XDG_RUNTIME_DIR/clippy/open/` at start-up.
- Test:
  - `test/panel/menus_test.dart`
  - `test/actions/run_action_test.dart`
  - `test/actions/open_clip_test.dart`

**Interfaces:**
- Consumes: `ClippyDb.actionsFor`, `ClippyDb.contentFor` and the `PanelCallbacks` from Task 7.
- Produces:
  - `typedef ActionRunner = Future<ActionOutcome> Function(ClipAction a, String content);`
  - `sealed ActionOutcome`, with the cases `ActionOk` and `ActionFailed(String message)`.
  - `ActionRunner runAction({ProcessRunner? run})`:
    - `open_url` runs `xdg-open <content>`;
    - `run_command` runs `command ...args <content>`;
    - no shell, and a 5 s timeout (PX-15, PX-16).
  - `Future<bool> openClip(ClippyDb db, ClipSummary c, {required String runtimeDir, ProcessRunner? run})` (Call 15).
  - `ContextMenu(model, db, clipId, at, on)` and `Palette(model, db, on)`.

- [ ] **Step 1: Write the failing tests.**
  - **`run_action_test.dart`:**
    - `runs the command with the content as the last argument, no shell`;
    - `a command that outlives 5 s fails with "Action failed: timed out"`;
    - `open_url calls xdg-open with the URL`.
  - **`open_clip_test.dart`:**
    - `an image is written as <id>.png in a 700 directory and opened`;
    - `a link opens its URL`;
    - `text does nothing`.
  - **`menus_test.dart`:**
    - `the menu lists the type's actions first, then Favourite, Pin to front, Edit, and Delete after a separator, each with its key` (P03-27, X§3.5 S2). Send is absent while `on.send` is null.
    - `choosing an action runs it; success hides the panel; failure toasts "Action failed: …"` (PX-15).
    - `Ctrl+K opens the palette with the groups Clip, This <type>, Clippy, per X§3.5 S3, minus later milestones' rows`.
    - `typing filters palette rows; ↵ runs the selected row; Esc closes it`.
    - `the palette's context line is the selected clip's title or preview, ellipsised`.
    - `"Paste as plain text" is disabled on an image, and the note says why` (Call 16).
    - `the palette lists "Paste with Ctrl+Shift+V" and "Keyboard shortcuts ?"`.
    - `an emoji clip has no type group` (PX-16).
- [ ] **Step 2: Run them; they fail.**
- [ ] **Step 3: Implement** to X§3.5 (S2, S3).
  - The menu opens at the pointer, kept inside the panel.
  - Both popovers close on hide (Call 17).
- [ ] **Step 4: Shots.** Render S2 and S3 and compare them with `render_preview`.
- [ ] **Step 5: Verify.** `flutter test` passes.
- [ ] **Step 6: Commit.** `feat(flutter): the right-click menu, the Ctrl+K palette, and custom actions`

### Task 11: Multi-select — merge, delete, paste all

**Files:**
- Create: `lib/panel/multi_footer.dart`
- Modify:
  - `lib/panel/strip.dart`: Ctrl+click and Shift+click go to the model.
  - `lib/panel/footer.dart`
  - `lib/paste/paste_service.dart`: `Future<void> pasteText(String text, {PasteMode mode})` (v0.4.2 `clip:paste-many`).
- Test: `test/panel/multi_test.dart`

**Interfaces:**
- Consumes: `PanelModel.toggleChosen`, `chooseRangeTo`, `extend` and `clearChosen`; `ClippyDb.merge` and `ClippyDb.deleteMany`.
- Produces: `MultiFooter(model, on)`.

- [ ] **Step 1: Write the failing tests.**
  - `Ctrl+click toggles a clip; Shift+click adds the range from the anchor; a plain click clears` (P04-09).
  - `chosen cards show order badges in list order; the stage gives way to the strip` (P04-10 ~, X§3.2.1).
  - `the footer becomes X§3.4's multi-select bar with "3 selected" and "Paste all in order ↵"` (P04-11 ~).
  - `Enter pastes the chosen text-shaped clips joined by newlines in list order, skipping images and files` (P04-12).
  - `Ctrl+M merges, toasts "Merged 3 clips into one", and selects the new clip; one text clip toasts a warning instead` (P04-13).
  - `Delete deletes the chosen clips and toasts "Deleted N · kept M pinned or favourite"` (P04-14).
  - `Esc clears the multi-selection first` (PX-21).
- [ ] **Step 2: Run them; they fail.**
- [ ] **Step 3: Implement** to X§3.4's multi-select footer. Send stays hidden until M5 (P04-15 → M5).
- [ ] **Step 4: Shots.** Render S6 and compare it with `render_preview`.
- [ ] **Step 5: Verify.** `flutter test` passes.
- [ ] **Step 6: Commit.** `feat(flutter): multi-select — merge, delete and paste all in order`

### Task 12: Empty states, onboarding tips, the shortcuts sheet, toasts

**Files:**
- Create:
  - `lib/panel/empty_state.dart`
  - `lib/panel/onboarding_tip.dart`
  - `lib/panel/shortcuts_sheet.dart`
  - `lib/panel/toast_view.dart`
- Modify:
  - `lib/panel/panel_view.dart`
  - `lib/data/settings.dart`: add `uiTipStep` under the `ui_tip_step` key, int, default 0.
- Test: `test/panel/surfaces_test.dart`

**Interfaces:**
- Consumes: `PanelModel.toast`, `overlay` and `counts`; `Settings.hotkeyPanel` and `Settings.hotkeyPasteLast`.
- Produces: `EmptyState(model, panelChord)`, `OnboardingTip(model, step, onNext, onSkip)`, `ShortcutsSheet(globalChords)` and `ToastView(model)`.

- [ ] **Step 1: Write the failing tests.**
  - **Empty states:**
    - `an empty history shows "Nothing copied yet" with the user's panel chord` (P14-10 ~, Call 11). The "Pair a phone" button is absent while pairing is null.
    - `no matches shows "No matches for “zzqxjv”" with "Clear search Esc"` (X§3.7 S9).
    - `an empty Favourites tab shows "No favourites yet" with "Show all clips Alt"` (S10).
    - `an empty type token shows "No links yet" and "Remove the Link filter Backspace"` (P14-11 ~, my copy).
  - **Tips:**
    - `the first open after a fresh history shows tip 1; Next shows tip 2; Skip tips stores step 3 and never shows again` (Call 10).
  - **The sheet:**
    - `? shows the sheet with X§3.11's six groups, minus rows of later milestones`;
    - `"Everything else" lists Open Clippy and Paste last with the chords from settings` (P14-08 ~);
    - `Esc, ? or a click outside closes it`.
  - **Toasts:**
    - `a toast shows bottom-right in its tone for 2.4 s` (PX-25, X§3.10).
- [ ] **Step 2: Run them; they fail.**
- [ ] **Step 3: Implement** to X§3.7, X§3.10 and X§3.11.
- [ ] **Step 4: Shots.** Render S8, S9, S10, S13, S14 and S15 and compare them with `render_preview`.
- [ ] **Step 5: Verify.** `flutter test` passes.
- [ ] **Step 6: Commit.** `feat(flutter): empty states, onboarding tips, the shortcuts sheet and toasts`

### Task 13: Wire it up, verify it end to end, record the evidence

**Files:**
- Modify:
  - `lib/main.dart`
  - `lib/panel/mem_selftest.dart`
  - `tool/mem/README.md`
  - `docs/superpowers/specs/2026-11-06-flutter-parity-inventory.md`
- Create: `tool/it/panel.sh`

**Interfaces:**
- Consumes everything above.
- Produces: `PanelWindow({..., VoidCallback? onHidden})`, called after every hide, including `hideForPaste`.

- [ ] **Step 1: Wire it up in `main.dart`.**
  - **The model:** `PanelModel(db: db)`, with `pipeline.onNewClip: (id, _) => model.onNewClip(id)`.
  - **The panel:** `panel.onHidden → model.onHidden()`.
  - **The view:** `PanelView` gets `PanelCallbacks`. The callbacks for later milestones are null.
  - **The theme:** `clippyTheme(ClippyColors.oled())`.
- [ ] **Step 2: Write `tool/it/panel.sh`**, run under `session.sh`. It:
  1. starts the app on a fixture DB of 30 clips, one of each type plus pins and favourites;
  2. calls `Show` and waits for `[reanchor]`;
  3. copies a new text with `clip_offer` and asserts the app log's `clip N text` and `[panel] selected N` (P01-19, through a log line the model emits at debug level);
  4. calls `Hide`, then `Show`, and asserts the log shows the same query and selection were kept (P03-08), through `[panel] state q= tok= sel=`;
  5. calls `Quit`.

  Keys can't be injected headless, which is why the key paths live in the widget tests (Task 8).
- [ ] **Step 3: Take a real-window screenshot.** Inside the session, take an `xwd -id <window>` of the panel on the fixture DB, convert it to PNG, and compare it by eye with `render_preview` of B1. This is the one check that the real app's fonts and colours match the shot harness.
- [ ] **Step 4: Run every check.** All must pass:
  - `flutter test`;
  - `flutter analyze`;
  - every loop in `tool/it/`: dbus, capture, clipboard, placement, paste, backfill, panel;
  - `tool/mem/run.sh --gate`, `--legacy --gate`, `--mesa --gate` and `--mesa --legacy --gate`.

  Add the four gate results to `tool/mem/README.md`.
- [ ] **Step 5: Record the evidence.**
  - In the inventory's evidence section, add an "M2a evidence (plan 2a)" table: every row in the disposition table, with `done` or `replaced` and the test names that prove it.
  - Then run `python3 -I docs/superpowers/plans/roadmap_check.py` from the repo root.
- [ ] **Step 6: Commit.** `feat(flutter): the v2 panel, wired in; M2a evidence and memory gates`

## Outcome

Written by plan 8's audit (2026-11-07); progress was tracked in the ledger, so the boxes above stay unticked.

- **Built:** Tasks 1–13, 166f806..940d6c3. The final-review fix pass is 9a6d101 (focus on Linux, menu targets, Enter, CRLF code, no blob reads in the list), and the deferred minors landed in plan 2b as a2631e8.
- **Gates** (after 9a6d101, `tool/mem/README.md`): NVIDIA r8 254, legacy 252: OK. Mesa r8 180 OK, legacy 183. The owner then raised Mesa's budget to 190 for Panel v2 (c8828ba).
- **Evidence:** the inventory's "M2a evidence": 30 done, 2 done with a v0.4.2 quirk fixed, and 38 changed on purpose.
- **Deferred:** the date token (Call 8) was built in plan 8, Task 4.
