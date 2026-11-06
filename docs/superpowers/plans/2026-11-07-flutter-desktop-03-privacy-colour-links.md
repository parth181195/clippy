# Flutter desktop M3: privacy, colour, links, sound — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add M3 to the Flutter app:
- incognito, with the S7 banner and auto-off;
- the Exclusions section and password-app detection;
- masked secrets (Ctrl U), and screen-share state;
- colour detail (S4) and the screen colour picker;
- link previews, with the safety rules;
- sound and notifications on copy.

**Architecture:**
- Each feature is a small service in `lib/` that `main.dart` wires, as in M1–M2b. The panel reads them through `PanelModel` or `PanelCallbacks`.
- Colour detail is a new `PanelScreen`.
- Link previews live in v0.4.2's `link_previews` table, so either app reads the other's.

**Tech Stack:** Flutter 3.41 Linux, `sqlite3`, `dbus` (portal, notifications), `dart:io` `HttpClient`.

**Spec:**
- `docs/superpowers/specs/2026-11-05-flutter-desktop-design.md`;
- the parity inventory rows below (`docs/superpowers/specs/2026-11-06-flutter-parity-inventory.md`);
- Panel v2 values in `docs/superpowers/specs/2026-11-06-design-extract.md` (X§: §3.1 the incognito pill, §3.6 S7, §3.8 S4, §3.2.1 "Masked secret" and "Link, previews on", footer captions near line 679);
- brief §4A items 3, 6 and 10.

## Global Constraints

- **Isolation.** Never run a dev build in the owner's session or script their live Clippy. Runs go through `tool/it/session.sh` (its own HOME, XDG dirs, runtime dir and bus). Kill only by recorded PID.
- **Settings.** GNOME bindings and gsettings writes happen only in the real app, or under `session.sh --dconf`. Never touch the owner's dconf or database.
- **Commits** end with:
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01Gw4nqn9wApdomqLte1GQu8
  ```
- **Memory budgets:** NVIDIA ≤ 260 MB, Mesa ≤ 190 MB at rest (`tool/mem/run.sh --gate`). Never read whole blobs in list or `build()` paths. Never run gates while test suites load the CPU.
- **Tests:**
  - Widget tests that click use `kind: PointerDeviceKind.mouse` and `TargetPlatformVariant.only(TargetPlatform.linux)`.
  - Text fields keep `onTapOutside: (_) {}` and `onEditingComplete: () {}` semantics.
  - Records holding lists compare by identity.
- **Copy:** people's words, Panel v2's copy where it exists, sentence case, no "Hotkeys".
- **Formatting:** hand-formatted at about 120 columns. Don't run `dart format` on whole files.
- **No new pub dependencies** unless a task says so.

## Calls made for this plan **[my call]**

1. **Incognito.**
   - The auto-off duration applies live; v0.4.2 read it once at start (P06-03 ⚠ quirk, fixed on purpose).
   - It's off at every launch (P06-04).
   - It doesn't block the colour picker: picking is deliberate (P06-05 parity).
   - Phone clips and transfers are M5.
   - Choices are 1, 5, 15, 30 and 60 min, on Settings → General.
2. **Incognito's look (X§3.1, §3.6):**
   - **Header:** the incognito button becomes the pill.
   - **Banner:** 40 h, "Incognito", "Clippy isn't saving or syncing new copies.", "Resumes in m:ss", then "Resume capture" with Ctrl Shift I.
   - **Cards:** 232 high; the body is 248.
   - **Footer caption:** "Capture paused" in `--warnt` with the warn dot. The phone part of the caption is M5.
   - **Keys:** Ctrl+Shift+I in the panel toggles it.
3. **Exclusions:**
   - **Section:** a new Settings section between Shortcuts and Layout.
   - **Excluded apps:** a list with ×, "N apps excluded", and an Add field that trims and lower-cases.
   - **Detected:** chips for installed password managers that aren't excluded yet (v0.4.2's pattern and six directories, PN-11).
   - **Toggle:** "Skip what password managers mark as sensitive" (`skip_sensitive`) moves here from nowhere (M2b left it out).
4. **Masked secrets** (survey quick win; brief: "Secret-looking clips are masked and never sync").
   - **What's masked:** a text or code clip whose whole content is one token that `looksSecret` accepts. These are masked:
     - known prefixes: `ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_`, `github_pat_`, `glpat-`, `sk-`, `sk_live_`, `sk_test_`, `rk_live_`, `xox[abposr]-`, `AKIA` + 16 uppercase letters or digits, `AIza` + 35;
     - a JWT (`eyJ…` with three dot-separated parts);
     - a PEM private key block;
     - any single line of 16–128 characters, with no spaces, from at least 3 of these classes: lower, upper, digit, symbol. Its Shannon entropy must be at least 3.5 bits per character.
   - **Never masked:** URLs, paths, UUIDs, plain hex (git SHAs), and anything with a space.
   - **Look:** cards, the stage and rows draw X§3.2.1's masked look. The hover bar has no Send.
   - **Reveal:** Ctrl U reveals the selected clip until the panel hides. While the screen is shared, Ctrl U refuses with "Can't reveal while your screen is shared".
   - **Behaviour:** search still finds a masked clip, but shows no highlight. Paste pastes the real content.
   - **For M5:** `looksSecret` is the never-sync predicate.
5. **Screen sharing:** `SetScreenSharing` (already wired) feeds a `ValueNotifier<bool>` that the panel and M4 read. Codes masking arrives with M4 (P06-12, PN-07).
6. **Colour detail:**
   - **Opening:** Space with an empty query, or Ctrl+Space, on a selected colour clip. Ctrl E and the menu's Edit on a colour open it too (v0.4.2's E and Edit; it replaces plan 2a's "not available" toast).
   - **Other types:** Space and Ctrl+Space do nothing on them (no preview is designed). Space then types into the search as usual.
   - **Layout** follows S4 (X§3.8). Panel v2 changes from v0.4.2:
     - formats are `rgb(233 86 120)`, `hsl(346 77% 63%)`, `oklch(66% 0.17 5)`;
     - shades run dark to light;
     - contrast is on black and on white, graded "AAA", "AA", "large only" or "fails";
     - a "Copy as" column: CSS, Flutter, Tailwind, GTK CSS.
   - **Shades:** v0.4.2's algorithm: steps 12…92, keeping hue and saturation; the colour replaces its nearest step.
   - **Copy as names:** come from the HSL hue: red, orange, amber, yellow, lime, green, teal, cyan, sky, blue, indigo, violet, purple, fuchsia, pink, rose, or gray when saturation is under 10%.
   - **Keys:** 1–4 copy a format and toast "Copied HEX #E95678". A click copies a format, a shade's HEX or a Copy as line. Esc goes back to the list.
   - **Other parts:** "Pick another" sits under Copy as. The footer reads "Paste ↵ · Copy HEX 1 · Actions Ctrl K".
   - **Own copies:** a copy made from colour detail is the app's own write, never captured as a new clip. This fixes v0.4.2's P07-03 ⚠ verify on purpose.
   - **Non-hex colours:** `rgb()` and `hsl()` colour clips open too; `parseCssColor` already reads them (P07-06 ⚠ quirk, fixed on purpose).
7. **Colour picker** (P07-08–10, PN-10):
   - **Portal call:** `org.freedesktop.portal.Screenshot.PickColor` over D-Bus, waiting up to 60 s for the Request's `Response`.
   - **Storing:** a picked colour is stored as a colour clip, preview `#RRGGBB` upper-case, source app `color picker`. If that colour is already in history, it's bumped to the top. The sound plays.
   - **From the panel** (Ctrl+K "Pick colour from screen", or "Pick another"): toast "Pick a colour from the screen…", hide, pick, then show again with "Picked #HEX" and the clip selected.
   - **From the chord or D-Bus `PickColor`:** the panel doesn't open.
   - **Cancel or failure:** the panel comes back silently.
8. **Link previews** (P08-01–09): a port of `desktop/electron/link-preview.ts` with the same safety rules and limits:
   - 3 s, 512 KB HTML, 100 KB icon, 3 redirects;
   - every hop checked by `isPrivateAddress`;
   - statuses `ok`, `timeout`, `error` and `blocked`, never retried.

   How previews show and behave:
   - **The look** is X§3.2.1 "Link, previews on". The tile is filled with the favicon's average opaque colour (memoised per clip; letter white). The domain is 12 `--t3`, the title 16/22/500. Spotlight's list labels with the title and its detail shows the title.
   - **The setting** sits in General: "Link previews", with the note "Fetches page titles and icons, so it contacts those sites".
   - **Backfill:** turning it on, or any settings save while it's on, backfills the 60 newest unfetched links.
   - **Updates:** a finished fetch re-lists the panel in place.
   - **Open link** (P08-09): only http and https open; anything else toasts "Not a web link".
9. **Sound and notifications** (P10-01–04, P01-18):
   - **Sound:** `canberra-gtk-play -i message`, then `paplay`, then `aplay` on the bundled `assets/sounds/copy.ogg` (copied from `desktop/assets/sounds/`).
   - **Notifications:** `org.freedesktop.Notifications.Notify` over D-Bus:
     - app name "Clippy" and v0.4.2's titles ("Text captured" … "File path captured"; "Colour captured" in British spelling);
     - the body is the first 140 characters;
     - hints `suppress-sound: true`.
   - **When:** both run for new local captures only, and the sound also for picks. Both switches apply live. General gets "Sound on copy" and "Notifications on copy".

## Review Focus

1. **A hostile or slow link.** A redirect to `127.0.0.1` or `[::ffff:10.0.0.1]`, a 10 MB body, a server that never answers, a non-HTML type, or invalid UTF-8. Each ends with a stored status and no crash, and is never retried (Task 7 tests).
2. **Incognito across hide, show and D-Bus.** The countdown keeps running while hidden. Toggling over D-Bus with the panel hidden shows the banner at the next show. A restart is always off (Task 2 tests).
3. **Odd colour strings.** `#abc`, `#ABCDEF`, `#aabbccdd`, `rgb(…)`, `hsl(…)` and junk each open detail or are refused without a crash (Task 5 tests).
4. **Secret false positives.** UUIDs, git SHAs, words, URLs, paths, version strings, base64 of an image name and sentences stay unmasked (Task 4 table test).
5. **The picker's panel round trip.** A cancelled pick, a pick that times out, and a pick of a colour already in history leave the panel in a sane state (Task 6 tests).

---

### Task 1: Sound and notifications on copy

**Files:**
- Create: `lib/shell/copy_feedback.dart`, `assets/sounds/copy.ogg` (+ `pubspec.yaml` assets)
- Modify: `lib/main.dart` (pipeline `onNewClip`), `lib/settings/general_section.dart`
- Test: `test/shell/copy_feedback_test.dart`, `test/settings/general_test.dart`

**Interfaces:**
- Produces:
  ```dart
  typedef Spawn = Future<bool> Function(String exe, List<String> args); // false: couldn't start
  typedef Notify = Future<void> Function(String title, String body);
  class CopyFeedback {
    CopyFeedback({required Settings Function() settings, Spawn? spawn, Notify? notify, required String soundFile});
    Future<void> captured(ContentType type, String preview); // sound + notification, each if on
    Future<void> picked();                                     // sound only, if on
  }
  String captureTitle(ContentType t);
  ```

- [ ] **Tests:**
  - sound falls back canberra → paplay → aplay, each `false`;
  - off means no spawn;
  - notifications are off by default, then titles per type, body ≤ 140, live toggling;
  - `picked()` never notifies.
- [ ] **General:** "Sound on copy" and "Notifications on copy" toggles; a test that they save.
- [ ] **Implement:** the default `Notify` uses `org.freedesktop.Notifications` on the session bus.
- [ ] Commit `feat(flutter): sound and notifications on copy`.

### Task 2: Incognito

**Files:**
- Create: `lib/app/incognito.dart`, `lib/panel/incognito_banner.dart`
- Modify:
  - `lib/main.dart`: `isPaused`, `onToggleIncognito`, `PanelCallbacks.incognito`;
  - `lib/panel/header.dart` (the pill);
  - `lib/panel/footer.dart` (the caption);
  - `lib/panel/cards/clip_card.dart`, `strip_layout.dart` (232 / 248);
  - `lib/panel/keymap.dart` (Ctrl+Shift+I);
  - `lib/settings/general_section.dart` ("Incognito resumes after").
- Test: `test/app/incognito_test.dart`, `test/panel/incognito_view_test.dart`

**Interfaces:**
- Produces:
  ```dart
  class Incognito extends ChangeNotifier {
    Incognito({required Duration Function() autoOff, DateTime Function()? now});
    bool get on; Duration? get remaining;  // null when off
    void toggle(); void resume();           // resume = off
  }
  ```
  `PanelView` takes `Incognito? incognito`.

- [ ] **Tests:**
  - **Model:** off at start; toggle on, then auto-off after the duration (fake time); the duration is read when toggled on (live).
  - **Panel:**
    - the pill;
    - the banner text and "Resumes in 4:12" ticking;
    - Resume capture;
    - card height 232;
    - "Capture paused" caption;
    - Ctrl+Shift+I in the panel;
    - hidden toggles show at the next mount.
  - **Wiring:** a capture while on is dropped (the pipeline's `isPaused`).
- [ ] **Implement.**
- [ ] Commit `feat(flutter): incognito`.

### Task 3: Settings → Exclusions

**Files:**
- Create: `lib/settings/exclusions_section.dart`, `lib/shell/password_apps.dart` (a port of `lin/password-apps.ts`)
- Modify: `lib/data/clippy_db.dart` (`addExcludedApp`, `removeExcludedApp`), `lib/settings/sections.dart`
- Test: `test/settings/exclusions_test.dart`, `test/shell/password_apps_test.dart`

**Interfaces:**
- Produces:
  - `List<({String appId, String name})> detectPasswordApps({List<String>? dirs})`;
  - `bool addExcludedApp(String id)`, which trims, lower-cases and returns false when empty or already there;
  - `void removeExcludedApp(String id)`.

- [ ] **Tests:**
  - **Detection:** finds known names in temp dirs, reads `Name=`, skips `NoDisplay=true` without `Exec=`, dedupes across dirs.
  - **Section:**
    - add trims and lower-cases, and the count reads "3 apps excluded";
    - × removes;
    - a detected chip excludes in one click and disappears;
    - the skip-sensitive toggle saves.
  - **Wiring:** the capture pipeline reads the new list at the next capture (P06-06 is already done).
- [ ] **Implement.**
- [ ] Commit `feat(flutter): Settings → Exclusions`.

### Task 4: Masked secrets and screen sharing

**Files:**
- Create: `lib/capture/secret.dart`
- Modify:
  - `lib/panel/panel_model.dart` (`revealed`, `toggleReveal`, cleared on hide);
  - `lib/panel/keymap.dart` (Ctrl U);
  - `lib/panel/cards/card_body.dart`, `stage.dart`, `hover_bar.dart`;
  - `lib/panel/layouts/list_row.dart`;
  - `lib/main.dart` (`ValueNotifier<bool> screenSharing` into the model).
- Test: `test/capture/secret_test.dart`, `test/panel/secret_view_test.dart`

**Interfaces:**
- Produces:
  - `bool looksSecret(String text)`;
  - `bool isMaskedClip(ClipSummary c)` (text or code, and `looksSecret(c.preview)`);
  - `PanelModel.isMasked(ClipSummary c)` (masked and not revealed);
  - `PanelModel.toggleReveal()`;
  - `PanelModel({ValueListenable<bool>? screenSharing})`.

- [ ] **Tests:**
  - **`looksSecret`:** a table of masked and unmasked strings (Call 4's lists plus Review Focus 4).
  - **Card:** dots and "Hidden · Ctrl U to reveal" / "Never syncs to your phone"; no Send in the hover bar; no highlight while searching.
  - **Stage:** secondary "Reveal Ctrl U".
  - **Row:** `••` and the caption.
  - **Ctrl U:** reveals, and hides again after hide.
  - **While sharing:** Ctrl U toasts the refusal.
  - **Paste:** pastes the real content.
- [ ] **Implement.**
- [ ] Commit `feat(flutter): masked secrets`.

### Task 5: Colour detail

**Files:**
- Create: `lib/ui/colour_math.dart`, `lib/panel/colour_detail.dart`
- Modify:
  - `lib/panel/panel_model.dart` (`PanelScreen.colour`, `openColour(id)`, `escape`);
  - `lib/panel/keymap.dart` (Space with empty query, Ctrl+Space, 1–4 in the view);
  - `lib/panel/panel_view.dart`, `footer.dart`;
  - `lib/panel/panel_callbacks.dart` (`copyText(String)`, the app's own write);
  - `lib/main.dart`.
- Test: `test/ui/colour_math_test.dart`, `test/panel/colour_detail_test.dart`

**Interfaces:**
- Produces:
  - `({String hex, String rgb, String hsl, String oklch}) colourFormats(Color c)`;
  - `List<({Color colour, bool self})> shades(Color c)`;
  - `double contrastRatio(Color a, Color b)`;
  - `String contrastGrade(double r)`;
  - `String hueName(Color c)`;
  - `List<(String, String)> copyAs(Color c)`.

- [ ] **Tests:**
  - **Math:** S4's exact values for `#E95678`:
    - formats `rgb(233 86 120)`, `hsl(346 77% 63%)`, `oklch(66% 0.17 5)`;
    - the nine shades `#3B0F1B … #FACFD8`, the 6th is self;
    - "On black · 6.1:1 · AA", "On white · 3.5:1 · large only";
    - name `rose`;
    - grade thresholds 7, 4.5, 3.
  - **View:** opens by Space (empty query only) and Ctrl+Space; Ctrl E on a colour opens it.
  - **Keys and clicks:**
    - keys 1–4 copy with the toast;
    - a shade click copies its HEX;
    - Copy as rows copy;
    - Esc returns to the list with the selection kept;
    - Space on a text clip types a space.
  - **Odd strings:** `rgb()` opens; junk doesn't.
  - **Own copies:** a copy from the view isn't captured (the callback writes as paste's own write).
- [ ] **Implement.**
- [ ] Commit `feat(flutter): colour detail`.

### Task 6: The screen colour picker

**Files:**
- Create: `lib/shell/colour_picker.dart`
- Modify:
  - `lib/capture/pipeline.dart` (`addPicked(Color)`);
  - `lib/main.dart` (`onPickColor`, `PanelCallbacks.pickColour`);
  - `lib/panel/palette.dart` (the "Pick colour from screen" item);
  - `lib/panel/colour_detail.dart` (Pick another).
- Test: `test/shell/colour_picker_test.dart`, `test/capture/pipeline_test.dart`, `test/panel/pick_flow_test.dart`

**Interfaces:**
- Produces:
  - `Future<Color?> pickColour(DBusClient bus, {Duration timeout = const Duration(seconds: 60)})`;
  - `int addPicked(Color c)`, which inserts or bumps and returns the clip id;
  - `PanelCallbacks.pickColour`.

- [ ] **Tests:**
  - **Portal:** against a fake portal on a private `DBusServer`, the `Response` code 0 with `color (ddd)` maps to a `Color`; 1 or 2 gives null; no response by the timeout gives null.
  - **Pipeline:** a new pick inserts `#RRGGBB` with source `color picker`; a repeat bumps.
  - **From the panel:** toast, hide, show, then "Picked #HEX" and the clip selected; a cancel shows the panel without a toast.
  - **Chord:** doesn't show the panel.
- [ ] **Implement.**
- [ ] Commit `feat(flutter): the screen colour picker`.

### Task 7: Link previews

**Files:**
- Create: `lib/links/link_preview.dart` (fetch, safety and parse), `lib/links/previews.dart` (the queue, the store and backfill)
- Modify:
  - `lib/data/clippy_db.dart` (`previewFor(id)`, `savePreview`, `linksWithoutPreview(limit)`);
  - `lib/data/clip.dart` (`ClipSummary.previewTitle`, from a LEFT JOIN, no blobs);
  - the link card, stage, row and Spotlight;
  - `lib/settings/general_section.dart`;
  - `lib/actions/open_clip.dart` ("Not a web link");
  - `lib/main.dart`.
- Test: `test/links/link_preview_test.dart` (a local `HttpServer` with an injectable resolver), `test/links/previews_test.dart`, `test/panel/link_preview_view_test.dart`

**Interfaces:**
- Produces:
  - `bool isPrivateAddress(InternetAddress a)`;
  - `Future<PreviewResult> fetchPreview(Uri u, {Future<List<InternetAddress>> Function(String host)? resolve, HttpClient? client})`;
  - `record PreviewResult({String status, String? title, Uint8List? icon})`;
  - `class LinkPreviews { void onNewLink(int id, String url); Future<void> backfill(); }`;
  - `Color? faviconColour(int clipId)` (memoised).

- [ ] **Tests:**
  - **Safety:**
    - private and public IPv4/IPv6 (mapped, CGNAT, link-local, multicast);
    - `localhost`, `.local`, `ftp:` → blocked;
    - a redirect to a private address → blocked.
  - **Limits:**
    - a 4th redirect → error;
    - a slow server → timeout at 3 s (fake clock or short override);
    - the HTML cap at 512 KB;
    - the icon cap at 100 KB, and non-image icon types are dropped.
  - **Parsing:**
    - og:title beats `<title>`;
    - entities decoded, whitespace collapsed, cut at 300;
    - icon choice: apple-touch or PNG preferred, else `/favicon.ico`.
  - **Store:** once per clip, never retried; the backfill takes the 60 newest; off means no fetch.
  - **Panel:**
    - card, row and Spotlight show the title and the favicon-colour tile;
    - previews off shows the old look;
    - the panel re-lists when a fetch lands.
  - **Open:** a `javascript:` link toasts "Not a web link".
- [ ] **Implement.**
- [ ] Commit `feat(flutter): link previews`.

### Task 8: Wire, verify, evidence

- [ ] **Wire** `onNewClip`: feedback, then link preview, then the model. P01-18's sync step is M5.
- [ ] **Run everything:**
  - `flutter test` and `flutter analyze`;
  - every `tool/it` loop;
  - `capture.sh` gains incognito-drop and excluded-app checks via D-Bus `ToggleIncognito`;
  - the four memory gates, run alone, recorded in `tool/mem/README.md`.
- [ ] **Evidence:**
  - an "M3 evidence (plan 3)" table in the inventory for all 35 rows;
  - the roadmap's changed-on-purpose rows for Calls 1, 4, 6 and 7;
  - `roadmap_check.py`.
- [ ] **Shots:** `incognito`, `colour-detail` and `link-previews`, compared with S7, S4 and A4 by eye.
- [ ] Commit `feat(flutter): M3 wired in; evidence and memory gates`.

## Row dispositions (35 rows)

| Task | Rows |
|---|---|
| 1 | P10-01 =, P10-02 =, P10-03 =, P10-04 =, P01-18 ~ (sync is M5) |
| 2 | P06-01 ~ (no top-bar menu state; the extension keeps its menu item), P06-02 ~ (v2 banner), P06-03 ~ (live), P06-04 =, P06-05 = |
| 3 | P06-07 =, P06-08 =, PN-11 = |
| 4 | P06-12 ~ (state now; codes masking with M4), PN-07 = |
| 5 | P07-01 ~ (S4), P07-02 ~ (v2 formats), P07-03 ~ (own copy not captured), P07-04 ~ (dark→light), P07-05 ~ (black/white), P07-06 ~ (rgb/hsl open), P07-07 = |
| 6 | P07-08 ~ (no header pipette: Ctrl+K), P07-09 =, P07-10 =, PN-10 = |
| 7 | P08-01 =, P08-02 =, P08-03 =, P08-04 =, P08-05 =, P08-06 =, P08-07 =, P08-08 ~ (v2 tile look), P08-09 = |

## Rulings made while building (from the ledger)

- Task 2: Ruling: on Resume the watcher reads once and marks the clipboard as seen (skipCurrent); v0.4.2 captured a copy made during incognito on the first poll after resuming, against P06-02's "nothing is captured". Nothing is read while paused (plan 1's test kept) — cost if wrong: copying the same text again right after Resume isn't captured.
- Task 2: Ruling: Mosaic under the banner uses 111 / 232 rows (the body is 248); the design shows only Cards there — cost if wrong: two numbers.
- Task 2: Ruling: a Settings row's control keeps its natural width up to the row minus 132 px and scales down beyond it (the Incognito choices overflowed in the test font) — cost if wrong: none in real fonts.
- Task 4: Ruling: the generic secret rule also needs 2 digits or more (so camelCase identifiers like MyClass.someMethodName2 stay readable); a word-heavy identifier with two digits can still be masked — cost if wrong: Ctrl U reveals it, and paste works regardless.
- Task 4: Ruling: a masked stage draws no content (X§3.2.1 "No content drawn") but the shared dots-and-caption, so it doesn't look broken; revealed, its secondary reads "Hide Ctrl U" — cost if wrong: one label.
- Task 5: Ruling: S4's shade hexes and its OKLCH value are hand-drawn mock values (no formula reproduces them; OKLCH of #E95678 is 66% 0.18 10, not 0.17 5): the view computes them — shades by v0.4.2's algorithm, OKLCH exactly, in S4's formatting — cost if wrong: a formula swap.
- Task 5: Ruling: the stage's secondary for a colour is "Details · Space" (opens colour detail), not the design's "Copy HEX 1": in the list a digit types into the search — cost if wrong: one label.
- Task 5: Ruling: the swatch carries the HEX and "from <source> · time" in white or ink, whichever contrasts more (P07-01), since S4 has no breadcrumb — cost if wrong: one text block.
- Task 6: Ruling: a pick is stored lower-case (#e95678), v0.4.2's form, not the plan's upper-case — a colour picked in either app dedupes to one clip — cost if wrong: none.
- Task 7: Ruling: an icon over 100 KB is dropped (v0.4.2 stored it cut at 100 KB, which can't decode) — cost if wrong: a big icon's tile stays plain.
- Task 7: Ruling: with previews on, list rows label a link by its title everywhere, not only in Spotlight (X§3.2.1 names Spotlight because that frame shows it) — cost if wrong: one switch.
- Task 7: Ruling: turning previews off hides stored titles at once (the model asks for them only while on); v0.4.2 kept showing them — cost if wrong: none.
- Final review (fresh agent): 1 critical (regex stall on a crafted page), 5 important (slow icon lost the title, DNS rebinding, three masked-secret leaks, colour detail dead end, secret rule misses), 9 minor. Fixed all critical and important, and 8 minors. Left: none of substance (the review's "page title spoofing" is answered by showing the domain beside titles).

## Outcome

- **Built:** Tasks 1–8, then the final-review fix pass (4ed9e70), on `feat/flutter-desktop`. 488 tests pass, and analyze is clean.
- **Loops:** every `tool/it` loop passes except clipboard.sh's known flake. capture.sh now checks incognito and excluded apps.
- **Gates (df1c8ed):**
  - NVIDIA 253 and Mesa 176: pass.
  - Mesa legacy fails the slope check on single-round spikes (r8 172).
  - NVIDIA legacy is at 255–259 on most rounds, about 4 MB of Dart garbage above M2b, and failed at r8 261. Caching the secret check took about 2 MB off. **For the owner.**
- **Evidence:** the inventory's "M3 evidence" table (22 done, 13 changed on purpose), and the roadmap's M3 changed-on-purpose rows.
