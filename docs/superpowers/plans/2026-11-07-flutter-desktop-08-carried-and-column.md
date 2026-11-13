# Flutter desktop plan 8: the carried items and the column — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** close what the 2026-11-07 audit of plans 1–7 found unbuilt, before 0.5.0 ships:
- the four roadmap rows carried to M3 that plan 3 never took up (clipboard read limits, ownership, the decode-memory check, a clip starting with `-`);
- the column's missing forms (roadmap "Carried from plan 2b": "when designed"), which overflow today;
- plan 2a's deferred date token (Call 8);
- the inventory rows M1 left as "hook only" and never re-ticked.

Then the whole of 0.5 is verified again, the `.deb` rebuilt and the 24 h soak restarted on the build that ships.

**Architecture:**
- **Reads** stay in `ClipboardWatcher` (Dart) and `clipboard_channel.cc` (native). The watcher keeps at most one read waiting, times out each channel call, and pauses polling while a timed-out call is still outstanding. Capture's reads ask the native side for foreign data only: they answer null while Clippy owns the clipboard, checked when asked and when the data arrives. Other readers (2FA's clear-if-unchanged, Ente import's paste, the probe) still read Clippy's own writes.
- **Actions:** a `DashGuard` in `lib/actions/` asks once before a clip starting with `-` reaches a command.
- **The column:** each surface that overflows at 420 px gets a `vertical` form, chosen by `PanelView` as Settings, Pair and transfers already are.
- **The date token** is a second token beside the type token, held in `PanelModel` (P03-08: state outside the tree), set from Ctrl+P's menu and filtering `created_at` in `ClippyDb.queryClips`.

**Tech Stack:** Flutter 3.41 Linux, GTK3 X11, `dart:ffi`, Xlib (one new loop helper in C).

**Spec:**
- `docs/superpowers/specs/2026-11-05-flutter-desktop-design.md` §5.5 (reads), §10.
- The roadmap: "Carried from plan 1's final review" (rows 5, 6, 8), "Carried from plan 2b's final review" (rows 3, 5).
- `docs/superpowers/specs/2026-11-06-design-extract.md`: §3.5 S1 (the `date Today` token), §3.12 (V1), §7 caveats 19 and 43.
- The owner, 2026-11-07: stop the soak, build, re-soak; a clip starting with `-` asks before running.

## Global Constraints

Plan 7's Global Constraints apply unchanged, plus:
- **The column is 420 wide** (V1). Every surface must lay out without overflow at 420 × 1000 in OLED and Light.
- **The strip changes only where Task 4 says:** Ctrl+P's menu gains its When group and the header its date chip in every layout. Every other strip form stays as it is, and the other shots still match.
- **No new packages.**

## Review Focus

1. **A clipboard owner that never answers** (an INCR stall, a hung app): capture resumes once it goes, the panel keeps answering, and memory doesn't grow while it waits. Task 1's tests and Task 2's loop.
2. **A copy made by Clippy right as a read starts:** never captured. Task 2.
3. **Pressing an action twice by accident on a `-` clip:** the second press within 10 s runs it, which is the point; after 10 s it asks again. Task 3.
4. **The date token with a type token and a query together**, and Backspace removing tokens one at a time (date first, then type). Task 4.
5. **Docked right as well as left:** the same forms; menus and popovers stay inside the column. Task 5.

## Calls made for this plan **[my call]**

1. **Read limits.**
   - **Coalescing:** a poll tick or a change event while a read waits only widens the waiting read (`withImage` ORed). At most one read waits; skip steps (`skipCurrent`) keep their order.
   - **Timeouts:** 5 s for a text, target or ownership call; 15 s for an image read (it includes the worker's decode). A timeout ends that read; it's logged as `[capture] clipboard read timed out (<what>)`.
   - **After a timeout:** poll ticks are skipped until the timed-out call finally answers (GTK's own 30 s on X11). A change event still reads at once: a new owner is a new transfer.
2. **Ownership:** capture's `readText`, `readImage` and `hasTarget` pass `foreign: true`, and the native side then answers null or false when Clippy owns the clipboard, both when asked and when the data arrives. Without the flag the reads are unchanged: `CodesService` reads back its own code to clear it only if it's still there (P09-08/09), and Ente import may paste text Clippy itself put there. The watcher also checks ownership again before the image read.
   - **GTK on X11 makes a fresh widget for each request** (`gtk_clipboard_real_request_contents`), so requests don't wait on each other: once the Dart side stops waiting, a new owner's copy is read at once, and the hung request ends when GTK gives it up (30 s idle). A change-event read that completes also resumes polling, in case a hung call never answers.
3. **A clip starting with `-`** (after leading spaces): the first run shows the toast "“<label>” would take this clip as an option. Run it again to go ahead." (warn tone) and doesn't hide. The same action on the same clip within 10 s runs. `open_url` actions are guarded too.
4. **The date token:** Ctrl+P's menu gains a "When" group under the types: Today, Yesterday, Last 7 days, Last 30 days. It filters `created_at` (when the clip was first copied, the list's order) in local time. The chip reads `date Today`, like `type Link` (X §3.5 S1). One date token at a time; choosing another replaces it. Backspace on an empty query removes the date token first, then the type. Esc clears both with the query. The placeholder's count follows both tokens.
5. **The column's forms** (designed here, in V1's language; X caveat 43):
   - **Palette:** the box spans the column, inset 8 left and right, 14 top and bottom. The "for “…”" context moves under the input as its own line (12, `--t3`, one line, ellipsis). Keys drop their 72 px minimum.
   - **Shortcuts sheet:** one scrolling column. The six groups stack, each with its head; rows put the label left and the keys right.
   - **Editor:** the meta line keeps one line with an ellipsis. The counts sit on their own line above the buttons, which stay right-aligned.
   - **Colour detail:** stacked. The swatch (full width, 140 high), then the formats list, then shades, then contrast, scrolling when they don't fit.
   - **Onboarding tip:** under the column's two-row header (top 106), 16 from each side.
   - **Codes:** a list of full-width cards, 104 high, as V1 lists clips: the monogram, issuer and account on the left, the code in mono 28/600 on the right, the 2 px countdown bar along the bottom, "next" under the code when it's on.
   - **Manage codes:** the code list fills the column. The commands sit below it as two columns of label and key.
   - Popovers (type menu, right-click menu) keep their size and are clamped inside the column.

## Tasks

### Task 1: Bounded reads with timeouts (Dart)

**Files:**
- Modify: `desktop_flutter/lib/capture/watcher.dart`
- Test: `desktop_flutter/test/capture/watcher_test.dart`

**Interfaces:**
- Produces: `ClipboardWatcher(..., {Duration callTimeout = const Duration(seconds: 5), Duration imageTimeout = const Duration(seconds: 15)})`.

- [x] **Tests** (fake channel whose calls can hang, `fakeAsync`):
  - `a hung read leaves one read waiting: 100 ticks call readText once`;
  - `a read that times out logs it and the next change event reads at once`;
  - `after a timeout, ticks wait until the hung call answers, then reading resumes`;
  - `a change event while a text read waits widens it to an image read`;
  - `the image read checks ownership again: owned by then → no image`;
  - the existing watcher tests still pass.
- [x] **Implement** Call 1 and the Dart half of Call 2.
- [x] Commit `fix(flutter): one clipboard read waits at most, and every read times out`.

### Task 2: Native reads refuse Clippy's own clipboard, and a stalled owner loop

**Files:**
- Modify: `desktop_flutter/linux/runner/clipboard_channel.cc`
- Modify: `desktop_flutter/lib/capture/clipboard_channel.dart` (`readText({bool foreign = false})`, the same for `readImage` and `hasTarget`)
- Create: `desktop_flutter/tool/it/stall_owner.c` (Xlib: owns CLIPBOARD, answers TARGETS with `UTF8_STRING`, never answers the data request, as a stuck INCR owner does; exits after N s). It refuses to run unless `CLIPPY_ISOLATED=1` and `XDG_RUNTIME_DIR` is session.sh's, so it can never take the owner's real clipboard.
- Modify: `desktop_flutter/tool/it/session.sh` (builds it, as it builds `clip_offer`), `desktop_flutter/tool/it/capture.sh` (runs it)

- [x] **Loop (`capture.sh`), failing first:**
  - `stall_owner` holds the clipboard for 10 s: the app logs one `[capture] clipboard read timed out`, and nothing from it is captured;
  - a copy made after it exits is captured within 3 s (before: only after GTK gave the hung retrieval up, 30 s);
  - Clippy's own write followed at once by a read is never captured (the existing checks still pass).
- [x] **Unit:** `CodesService`'s clear-after-timeout still clears its own code (it reads without `foreign`).
- [x] **Implement** Call 2's native half: for a foreign read, `owned_by_us()` is checked in `method_call_cb`, and again in `text_received`, `targets_for_has`, `image_targets` and `contents_received`.
- [x] Commit `fix(flutter): native reads answer nothing while Clippy owns the clipboard; a stalled-owner loop`.

### Task 3: Ask before a clip starting with `-` reaches a command

**Files:**
- Create: `desktop_flutter/lib/actions/dash_guard.dart`
- Modify: `desktop_flutter/lib/actions/run_action.dart` (`ActionAsk(String message)`), `desktop_flutter/lib/main.dart`, `desktop_flutter/lib/panel/context_menu.dart`
- Test: `desktop_flutter/test/actions/dash_guard_test.dart`, `desktop_flutter/test/panel/menus_test.dart`

**Interfaces:**
- Produces: `class DashGuard { DashGuard({DateTime Function()? now, Duration window = const Duration(seconds: 10)}); bool allows(int clipId, int actionId, String content); }`; `class ActionAsk extends ActionOutcome { final String message; }`.

- [x] **Tests:**
  - `a clip not starting with - always runs`;
  - `" -rf" asks once, then runs on the second try within 10 s`;
  - `after 10 s it asks again`; `another clip or another action asks for itself`;
  - the menu shows the warn toast and doesn't hide on `ActionAsk`.
- [x] **Implement** Call 3.
- [x] **The roadmap:** plan 2b's row gets "plan 8 ✓", with the change in "Changed on purpose".
- [x] Commit `feat(flutter): ask before a clip starting with - reaches an action's command`.

### Task 4: The date token

**Files:**
- Modify: `desktop_flutter/lib/data/clippy_db.dart` (`ClipQuery.since`, `.until`), `desktop_flutter/lib/panel/panel_model.dart`, `desktop_flutter/lib/panel/type_menu.dart`, `desktop_flutter/lib/panel/header.dart`
- Test: `desktop_flutter/test/panel/panel_model_test.dart`, `desktop_flutter/test/panel/menus_test.dart`, `desktop_flutter/test/data/clippy_db_test.dart`

**Interfaces:**
- Produces: `enum DateToken { today, yesterday, week, month }` with `String label` and `(DateTime, DateTime) range(DateTime now)`; `PanelModel.dateToken`, `setDate(DateToken?)`.

- [x] **Tests:**
  - the ranges in local time, Yesterday across midnight;
  - `queryClips` with a type, a query and a date together;
  - the menu's When group: arrows cross from the types into it, Enter sets the token;
  - Backspace removes the date, then the type; Esc clears both;
  - the token survives hide and show (P03-08); the placeholder counts follow it.
- [x] **Implement** Call 4.
- [x] Commit `feat(flutter): the date token (Today, Yesterday, Last 7 days, Last 30 days)`.

### Task 5: The column's forms

**Files:**
- Modify: `desktop_flutter/lib/panel/palette.dart`, `shortcuts_sheet.dart`, `edit_view.dart`, `colour_detail.dart`, `onboarding_tip.dart`, `panel_view.dart`; `desktop_flutter/lib/codes/codes_view.dart`, `code_card.dart`, `manage_view.dart`
- Create: `desktop_flutter/test/panel/column_test.dart`; `desktop_flutter/test/shots/column_shots_test.dart` (for review)

- [x] **Tests (`column_test.dart`):** at 420 × 1000, docked left and right, in OLED and Light: the palette, sheet, editor, colour detail, tip, codes, add, import, manage, pair, transfers, multi-select, incognito and every Settings section lay out with no exception. Each surface's key text is found: the palette's groups, the sheet's six heads, the editor's Save and Paste, colour detail's HEX row and contrast, a code's digits.
- [x] **The palette's Clip group in the column:** opened the way the app opens it (show, then Ctrl K, no explicit select), it lists the Clip group. The first render showed only "Clippy"; if the column leaves nothing selected on show, that's a bug to fix here.
- [x] **The shots use fixtures only:** the import view's recent Downloads come from a fixture directory, never the real `~/Downloads`.
- [x] **Implement** Call 5.
- [x] **Shots:** `CLIPPY_SHOTS=1 flutter test test/shots` renders every column state, and the strip shots are unchanged.
- [x] **The roadmap:** plan 2b's column row gets "plan 8 ✓".
- [x] Commit `feat(flutter): the column's own forms for the palette, sheet, editor, colour detail, tip and codes`.

### Task 6: Why the decode memory varies (diagnose)

**Files:** `desktop_flutter/tool/it/clipboard.sh`, and whatever the cause points to.

- [x] **Loop:** run `clipboard.sh` 10 times on 6eed4ea's bundle, before Task 2 touches the native reads; record the decode-memory line each time.
- [x] **Time-box:** if two ranked hypotheses don't settle it, it becomes a recorded measurement rule.
- [x] **Hypotheses:** list them ranked, each with its prediction (in the ledger).
- [x] **Probe** one at a time (tagged `[DEBUG-dm]` logs, removed after).
- [x] **Fix or rule:** a fix with the check tightened, or a recorded measurement rule if the cause is outside our code.
- [x] Commit, and the roadmap's row gets its outcome.

### Task 7: Bookkeeping, verify, ship, soak

- [x] **The inventory:** the 24 rows M1 left as "hook only" or "holds by construction" get a "Later evidence" table naming the code and tests that now do them.
- [x] **Plans 1 and 2a** get an Outcome section from their commits and the inventory.
- [x] **Verify:** `flutter analyze`, `flutter test`, `make -C extension test`, every `tool/it` loop, `python3 docs/superpowers/plans/roadmap_check.py`.
- [x] **Gates, alone:** NVIDIA and Mesa, plain, legacy, paired and `--shots`. Seven of eight pass. **Mesa paired fails (192 > 190), as it did before plan 8:** see the Outcome.
- [x] **Ship:** `tool/pkg/build-deb.sh`, `tool/pkg/check-deb.sh`; record the new sha256; update plan 7's Outcome and `tool/mem/README.md`.
- [x] **Soak:** start the 24 h soak on this build.
- [x] Commit `docs: plan 8's evidence and outcome`.

## Rulings made while building (from the ledger)

- Task 1: Real-time tests with short timeouts instead of `fakeAsync`, as the existing watcher tests are. Four of the six new tests fail on the old watcher (pile-up, timeout, ownership, the paused read); the other two pin the new policy.
- Task 1: Ruling: a timeout drops a waiting read that only poll ticks asked for; a change event's read stays — cost if wrong: one extra read.
- Task 1: Ruling: a change-event read that completes resets the hung count, so polling resumes even if a hung call never answers — cost if wrong: none (GTK's 30 s ends it anyway on X11).
- Task 1: Found while writing the tests: a read queued while paused could run after Resume, before Resume's skip, and capture what was copied while paused. Resume now starts a new epoch, and that read is dropped.
- Task 2: Correction to Call 2: GTK on X11 makes a fresh widget for each clipboard request, so requests don't wait on each other. The loop's bound is 3 s, not 40 s; measured 134 ms. The old build fails both new checks (no timeout logged; the next copy waited for GTK's 30 s).
- Task 2: Ruling: the foreign flag is the call's argument (a bool, or `[target, foreign]` for hasTarget), so other readers are unchanged — `CodesService` reads its own code back to clear it (P09-08/09; codes.sh "cleared 30 s after the paste" passes on the new build) and Ente import pastes.
- Task 3: Ruling: only the last question is remembered: "Run it again" means the action just asked about — cost if wrong: one more press.
- Task 4: Ruling: When is a column beside the types: one column (types, a head, four dates) is ~350 px and runs past the 380 px strip. Arrows still run through the types and on into When. Its counts are whole-history, as the type counts are.
- Task 4: Ruling: every "no token" rule now means neither token (`PanelModel.hasToken`): Backspace, `?` for the sheet, Space for colour detail, and Sectioned's one Results column.
- Task 4: Ruling: an empty date filter says when ("Nothing from today", "No links in the last 7 days"), and its button removes the date first, as Backspace does.
- Task 5: Ruling: `column_test.dart` measures text in the system's fonts (as the shots do): the test font draws every glyph a full em wide, and with it codes, Settings and incognito showed overflows that real text doesn't have.
- Task 5: The palette, Settings, the empty states and both popovers already fit the column; the type menu is clamped inside it. The pair view and the transfers pane have their own column tests (pair_view_test, transfers_pane_test).
- Task 5: Not in Call 5's list: the multi-select footer (1009 px too wide) and the incognito banner (its message squeezed out) got column forms too.
- Task 5: The strip shots (32) are pixel-identical with and without Task 5's code.
- Task 6: Baseline on 6eed4ea: 10 runs kept 10–11 MB every time (not flaky on this build). Hypothesis 1 (the start sample is taken before start-up finishes) held: with no images the heap grows 39 → 55 MB in 10 s, and five 2560×1440 reads end at or below that control. Hypothesis 2 wasn't needed.
- Task 6: Ruling: medians of 5 settled one-second samples, limit 4 MB (8 runs: 0 ± 2), plus malloc's mmapped blocks, where the large buffers live since the 128 KB threshold. A raw PNG leaked on purpose fails the new check at +18 MB, while `[heap]` still passed.
- Task 7: Ruling: Mesa paired failing (192 > 190) doesn't block the rebuild. A same-session A/B, alternating, gives 6eed4ea 193, 179, 194 and e2c10bd 194, 200, 193, so plan 8 didn't cause it. One probe, `CLIPPY_MEM_NO_TRANSFER=1`, ties the swing to the two 10 MiB transfers (one run: `mmap=` flat at 11–16, r8 177, while `heap=` moved instead). Its holder wasn't looked for further — cost if wrong: about 13 MB held for a while after a large phone transfer, on software GL only as measured.

## Outcome

- **Built:** Tasks 1–7 (aa5df5e..e2c10bd, then this commit):
  - 5557671: one clipboard read waits at most, every read times out, and capture never reads Clippy's own clipboard;
  - 44b1550: a clip starting with `-` asks before an action's command;
  - b60b954: the date token;
  - ad388dc: the column's forms;
  - e2c10bd: the decode-memory check, measuring settled medians and malloc's mmapped blocks.
- **Bookkeeping:** the inventory's "Later evidence" table (24 rows: 21 done, 3 changed on purpose), and Outcome sections for plans 1 and 2a.
- **Tests:** 774 pass (53 skipped: the opt-in shot renders), analyze is clean, `make -C extension test` passes, the roadmap check assigns all 334 rows.
- **Loops (e2c10bd, alone):** every `tool/it` loop passes. That includes `capture.sh`'s stalled owner (the next copy lands in 134 ms; it waited out GTK's 30 s before) and `clipboard.sh`'s new decode-memory check, which no longer flakes. Shortcuts 10 of 10, `sync.sh` rc 0.
- **Gates (e2c10bd, alone):**
  - NVIDIA 251; legacy 250, and 249 over 16 rounds (r3 246 → r15 247); paired 251; `--shots` 240.
  - Mesa 169; Mesa legacy 172; `--shots` 190, at the budget (r6 194).
  - **Mesa paired 192, FAIL**, and plan 7's build fails it too. One block of about 13 MB, in malloc's mmapped blocks, comes and goes at rest after the two 10 MiB transfers; with no transfer (one run) that block didn't appear and r8 was 177. The numbers are in `tool/mem/README.md`; what holds it wasn't found. The owner accepted it on 2026-11-08 and raised every memory limit to 300 MB; by that limit every gate here passes. The 24 h soak started before that and grades against its old 260 MB.
- **The soak (`soak.sh --hours 1`):** r25 241, slope +0.014 MB a round.
- **The package:** `desktop_flutter/build/clippy_0.5.0_amd64.deb`, rebuilt from e2c10bd, sha256 `e4912758175acbe019a2adc299d7768ca0d235330483fcfe9a1660fbed2b2ad6`. `check-deb.sh` passes. Not installed; publishing it is the owner's.
- **The 24 h soak:** the first run (2026-11-07 23:09 IST) died at 2026-11-08 09:34 after 11 rounds, all at 251–253 MB with no climb, when the owner's login session ended for the 0.5 install; it gave no verdict. Restarted 2026-11-12 10:05 IST on the same bundle (e2c10bd), detached (soak PID 19520). The verdict goes to `desktop_flutter/tool/mem/last-soak-24h.log` (budget 300 MB), progress meanwhile to `last-run-shots.log`. To stop it early: `kill -TERM 19648` (the `timeout` process). It passes TERM to its group (mutter, the app, the portals), so `session.sh` unmounts and cleans up and `soak.sh` reports. Don't signal group 19520 or use SIGKILL. Logging out or restarting ends it too. Don't build the bundle or run gates while it runs.
- **Installed (2026-11-08, by the owner):** `apt` replaced 0.4.2 with 0.5.0. `/opt/Clippy` keeps only the `clippy` link, autostart runs `/opt/clippy/clippy_desktop --hidden`, the extension reads 0.5.0 and is active, and phone sync listens on 43117. PSS 96 MB hidden, 26 minutes after login.
- **Not built here:**
  - plan 6 Tasks 1 and 8, the shell screenshot route (deferred after 0.5; the owner wants to talk it through first);
  - Windows (0.6);
  - the roadmap's "Not planned for 0.5" ideas.

## After the install: the owner's reports (2026-11-12)

The owner used 0.5.0 and reported these. The 24 h soak was stopped for them (same as before: stop, build, re-soak).
- **Settings needed two clicks** (7da3472): the layout picker, density, theme, accent and the history stepper. The press that focused a control turned on its ring through `Container.foregroundDecoration`, and the new `DecoratedBox` rebuilt the control mid-click, so the tap was lost. The ring is now always a decoration. The tests click with frames between press and release; `t.tap` has none, which is why the old ones passed.
- **No wheel scrolling on the Codes tab** (5430724): Flutter doesn't turn a vertical wheel sideways. The codes strip, and the strip forms of pairing, adding a code and colour detail, now do, through `lib/ui/sideways.dart`.
- **Found while rendering Codes in the strip** (76d7349): Import's Open ran the full width (`PrimaryBtn` grew wherever it could; now as wide as its label, and every shot was compared before and after), and the Codes tab's search said "Search clips…".
- **The panel opened behind other windows** (56f6d05). After the panel had a key and the person typed in another X11 app, mutter's focus-stealing prevention mapped it behind, unfocused. The runner's `activate` now uses the X server's time. `tool/it/focus.sh` is new: rounds 2–3 against X11 failed before, all six pass now.
- **The `.deb`** was rebuilt with these, sha256 `ad530e8c…`; `check-deb.sh` passes. It's still version 0.5.0, so it installs with `apt install --reinstall`. The extension is unchanged. The owner reinstalled it.
- **Codes wouldn't stay scrolled while a code was selected** (e72669f), reported after that install. One code is always selected, and the strip scrolled it back into view on every build, so the countdown's rebuild each second undid the wheel. It now scrolls only when the selection changes, as the clips strip does. The `.deb` was rebuilt again: sha256 `8f454eb5f72eda1c4181a26c1b3bf63c9747bdf82f715c7278e289c28ccd0a1b`, `check-deb.sh` passes.
- **A click on a code pastes it** (b0f3941), asked for by the owner: selecting a code and then pressing Enter was one step too many. A click selects the code and pastes it as Enter does (onto the clipboard, then Ctrl V into the app below; the 30 s clipboard clear still applies when it's on). HOTP's Next button only advances it. The `.deb` was rebuilt: sha256 `a9405a844b1df143ba5519bc495a5e1d3c15f3a4270c752df0bd87fee16b8765`, `check-deb.sh` passes.
- **Open:** the owner's other Codes issues (not described yet); two design calls (Paste and Copy inside the selected code card; the Manage list's heavy selected row); the 24 h soak on the final build.

