# Flutter desktop M2b: layouts, themes and Settings — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add Panel v2's other layouts (Mosaic, Sectioned, Spotlight, and Vertical when docked left or right), its themes and accent, density, position and translucency, and a Settings view inside the panel. Settings covers General, Shortcuts with GNOME keybinding upkeep, Layout and Actions. It also clears plan 2a's eleven deferred minors.

**Architecture:**
- **Settings:** a `SettingsStore` (a `ChangeNotifier` over the immutable `Settings`) replaces main's start-up snapshot. Saving writes every key in one transaction and re-applies them (PX-24).
- **Theme and layout:** `PanelView` reads both from the store. The layouts share `PanelModel`, the cards, the stage and the keymap.
- **Lists:** Sectioned, Spotlight and Vertical share one row widget.
- **Settings view:** a second screen of the panel (`PanelScreen.settings`), built from a small set of v2-style controls.
- **Shortcuts:** GNOME keybindings are a port of v0.4.2's `gnome-shortcut.ts`, writing the same paths and commands, so Electron 0.4.x and Flutter 0.5 can't fight over them.

**Tech Stack:** as plan 2a: Flutter 3.41 on Linux (X11 backend), `sqlite3`, `dbus`, `window_manager`. `gsettings` is run through `Process`, as Electron does.

**Spec:**
- [`../specs/2026-11-06-design-extract.md`](../specs/2026-11-06-design-extract.md), cited as X§n: §2.1 themes, §3.3 layouts, §3.12 Vertical, §6 the Settings stub.
- [`../specs/2026-11-06-claude-design-brief.md`](../specs/2026-11-06-claude-design-brief.md) §4B (Settings) and §3 (themes, accent).
- Design doc §6.1: Claude designs the screens Panel v2 lacks, in v2's style.
- The inventory's M2b rows, and the [roadmap](2026-11-06-flutter-desktop-roadmap.md)'s plan 2a deferred minors.

## Global Constraints

- Everything plan 2a's Global Constraints say still holds: v2 values from X, a hidden slot when data isn't stored, later milestones' controls hidden (null callbacks), memory, keys, copy, never running a dev build in the owner's session, and the commit trailers.
- **Memory:** NVIDIA ≤ 260 MB and Mesa ≤ 190 MB (design doc §2, owner). Run the four gates after Task 6 and at the end. List queries never read a BLOB (plan 2a's lesson).
- **Tests:**
  - Every widget test that clicks uses `kind: PointerDeviceKind.mouse`.
  - Key-path tests run under `TargetPlatformVariant.only(TargetPlatform.linux)` (plan 2a C1).
  - Every text field keeps `onTapOutside: (_) {}` and a no-op `onEditingComplete`.
- **Copy for people:** "Shortcuts", not "Hotkeys". Settings sections for later milestones (Exclusions M3, Two-factor codes M4, Devices M5, About M7) and their General controls stay hidden until those milestones land.
- **GNOME bindings:** written only by the real app, or under `tool/it/session.sh`, which uses a memory GSettings backend. Tests inject a fake `gsettings`.

## Calls made for this plan **[my call]**

1. **Settings layout (Panel v2 has none).**
   - **Header:** 52 h, X§6: Back (←), "Settings" 14/600, "Esc to go back to clips" 12 t3. It replaces the search header and the footer is hidden.
   - **Body (328 h):** a 200-wide section list, a hairline, then the section.
   - **Section:** a 14/600 title with a one-line 12 t3 description, then up to three 300–360 px groups side by side. Each group is a 12 t3 title over 32 h label–control rows.
   - **Selection:** the list's selected row uses the stage inversion, like v2's list rows.
2. **Controls (none are drawn in the designs).** All are v2 primitives, 28 h, radius 4:
   - **Toggle:** 28 × 16, track `ink(.16)` off and `pri` on, a 12 px knob.
   - **Segmented control:** X§3.1's tabs at 13 px with a 2 px `ring` underline.
   - **Stepper:** for history size, − and + buttons around a tabular number, with steps 50, 100, 200, 500, 1000, 2000, 5000 and 10 000.
   - **Text input:** `ink(.06)` fill, `sel` outline when focused.
   - **Shortcut field:** keycaps (`ink(.08)` boxes, 12 px) with Change and Clear.
   - **Layout picker:** four 96 × 36 schematic thumbnails.
   - **Accent picker:** five 20 px swatches and a hex input.
3. **Accent default.** The default look is Bone, with no accent. Electron's default `#E95678` (written into every saved settings row) maps to Bone. The presets are Bone, Coral `#E95678`, Indigo `#6E77F2`, Teal `#2BB3A3` and Violet `#9B6AF2`, plus a custom hex. An accent tints only the caret, focus ring, tab underline, selection ring, stage ring and the one filled button (X T3). If it's too close to the background (contrast < 3:1), the ring and button fall back to the ink (P03-18).
4. **Auto theme.** Auto follows the OS colour scheme live (MediaQuery platform brightness): OLED when dark, Light when light. Dark, Light and OLED are fixed choices.
5. **Density** scales Cards and Mosaic card widths (×0.88 compact, ×1.12 spacious) and list row heights (28 / 32 / 40). Comfortable is today's sizes.
6. **Sectioned columns:** Pinned, Today, Earlier and From phone. A section with no clips is left out, and while searching there is a single "Results" column (P03-12). Each column scrolls vertically on its own wheel. All arrows move through the list order, as in Cards.
7. **Spotlight info block:** Source, Type with size or characters, and Copied (relative time). Copy counts, first/last copied and delivery aren't stored, so those rows are hidden (spec §6.1). The buttons are Paste and the type's secondary.
8. **Mosaic packing:** two rows, columns packed densely in list order. Pinned and unpinned clips are packed separately, with the divider column between them, so no unpinned clip fills a pinned column's gap. Images taller than wide and text over 120 characters span both rows.
9. **Vertical** is used whenever the position is left or right, whatever the layout setting (P03-09). Settings → Layout then shows the layout picker disabled, with "Docked left or right, the panel is a column".
10. **Translucency** (dark and light only, per the brief): the window gets an RGBA visual and the background is drawn at 92% opacity. There is no blur, because GTK can't blur what's behind a window. As in v0.4.2, a change applies at the next start, and the row says "Applies when Clippy next starts". If the isolated session shows the RGBA visual can't be had, the option is hidden and the ledger says so.
11. **Shortcuts:**
    - The five v0.4.2 chords: open panel, paste last, incognito, pick colour, open codes. Take screenshot joins in M6.
    - Optional chords (pick colour, open codes) get **Clear**, fixing PX-07.
    - A chord needs a modifier unless it's an F-key; Esc cancels capture.
    - **Warnings:** "Also used by another Clippy shortcut", and "Already used by <owner> in GNOME" (PX-08).
12. **Clear history** asks first, inline: "Clear N clips? Pinned and favourites stay." with Cancel and Clear. A toast then says "Cleared N clips" (P02-19).
13. **Actions section:** a type picker (Text, Link, Code, Colour, Image, File) and that type's actions. The built-in "Open in browser" shows "Built in" and can't be removed. **Add** opens two inputs, Name and Command (`run_command`, the clip content as the last argument), and saves on Enter.
14. **`L` cycles the layout** while Settings is open and no field has focus (P03-09). ↑/↓ change the section (PX-22). The open section is remembered in the `ui_settings_section` key.

## Review Focus

1. **Docking changes mid-session.** Switching between top/bottom and left/right re-lays the panel as the strip or the column on the next show, and the selection, query and multi-selection survive (P03-08). Owned by Task 4.
2. **Light theme contrast.** Every text token on the Light background clears 4.5:1 (meta 3:1 for large). The stage inverts to near-black. An accent too close to the background falls back. Owned by Task 2.
3. **Saving Settings leaves other keys alone.** This includes `ui_tip_step`, which the model advances after start-up (plan 2a deferred minor), and the Electron keys Flutter doesn't use. Owned by Task 3.
4. **Shortcut capture.** Esc cancels without writing anything. A bare letter is refused. The same chord on two Clippy actions warns but still saves, as v0.4.2 does. GNOME paths and commands match Electron's byte for byte. Owned by Task 12.
5. **Big lists in the column layouts.** 500 rows in Vertical and Sectioned build lazily. Middle truncation never splits a grapheme, and RTL labels truncate safely. Owned by Tasks 5 and 9.

---

## Row dispositions (26 rows)

| Task | Rows |
|---|---|
| 1 | (plan 2a's 11 deferred minors) |
| 2 | P03-16 ~ (Auto follows live), P03-17 ~ (presets, Bone default), P03-18 = |
| 3 | PX-24 = |
| 4 | P03-09 ~ (Vertical when docked), P03-15 ~ (density scales lists too) |
| 6 | P03-13 ~ (v2 Mosaic) |
| 7 | P03-12 ~ (v2 Sectioned) |
| 8 | P03-11 ~ (v2 Spotlight) |
| 9 | P03-14 ~ (v2 Vertical rows) |
| 10 | PX-17 ~ (Ctrl+, and the gear; Pair is M5), PX-22 =, PX-23 ~ (M2b's sections; the rest with their milestones) |
| 11 | P02-19 =, P03-19 =, P03-20 ~ (no blur) |
| 12 | PX-05 =, PX-06 ~ (copy, Clear), PX-07 ~ (fixed), PX-08 =, PX-09 =, PX-10 =, PX-11 =, PX-12 =, PN-05 = |
| 13 | PX-14 = |

Task 14 records the evidence.

---

### Task 1: Plan 2a's deferred minors

**Files:**
- Modify:
  - `lib/actions/open_clip.dart`
  - `lib/actions/run_action.dart`
  - `lib/main.dart`
  - `lib/panel/keymap.dart`
  - `lib/panel/context_menu.dart`
  - `lib/panel/toast_view.dart`
  - `lib/panel/panel_model.dart`
  - `lib/panel/edit_view.dart`
  - `lib/ui/primitives.dart`
- Test:
  - `test/actions/*`
  - `test/panel/keymap_test.dart`
  - `test/panel/menus_test.dart`
  - `test/panel/surfaces_test.dart`
  - `test/panel/multi_test.dart`
  - `test/panel/edit_view_test.dart`

Each minor gets a test that fails first:
- [ ] `open_clip` refuses to run without `XDG_RUNTIME_DIR` (no `/tmp` fallback), writes with `O_EXCL` semantics (delete, then create a new file; never follow a symlink), and returns false on a `FileSystemException`. main catches it and toasts "Couldn't open it".
- [ ] `runCommand` decodes stderr leniently (`utf8.decoder` with `allowMalformed`), so non-UTF-8 output still yields "Action failed: …".
- [ ] While the sheet or the type menu is open, only Esc, `?` (sheet) and the type menu's arrows and Enter act. A click outside the type menu closes it.
- [ ] Del deletes a clip only when the caret is at the end of the query; otherwise it deletes the next character (fall through).
- [ ] `ContextMenuState.choose()` with no items closes the menu.
- [ ] A toast is at most 640 px wide and ellipsises.
- [ ] The merge toast counts text clips only. Paste all with only images toasts "Nothing to paste: images and files can't be joined" and keeps the selection.
- [ ] Two stale comments are fixed.
- [ ] `EditView` saves with the type and mime it opened with when the original was pruned (`ClippyDb.insertClip` directly).
- [ ] Enter on a Tab-focused button presses it: `PanelKeys` lets Enter through when focus isn't the search field.
- [ ] (`Settings.toRows` and `ui_tip_step` are Task 3.)
- [ ] Commit `fix(flutter): plan 2a's deferred minors`.

### Task 2: Themes and accent

**Files:**
- Modify: `lib/ui/tokens.dart`
- Create: `lib/ui/theme_choice.dart`
- Test:
  - `test/ui/tokens_test.dart`
  - `test/ui/theme_choice_test.dart`
  - shots for T1–T3

**Interfaces:**
- Produces:
  - `ClippyColors.dark()`, `ClippyColors.light()` and `ClippyColors withAccent(Color accent)`, with X§2.1's values. The accent sets `ring`, `sel`, `pri` and `stagering`, `stagebtn` to the accent's darker shade (OKLCH L 0.42) with `stagebtnfg` white.
  - `ClippyColors themeFor(Settings s, Brightness platform)`: Auto → OLED or Light (Call 4). The accent applies unless it's Bone or `#E95678` (Call 3).
  - `bool accentReadable(Color accent, Color bg)`: contrast ≥ 3:1.
- [ ] **Tests:**
  - every Light text token clears 4.5:1 on `#EFEFEB`, and meta 3:1 (Review Focus 2);
  - Dark's tokens equal X§2.1;
  - `withAccent(blue)` sets ring/sel/pri;
  - a near-black accent on OLED falls back to Bone (P03-18);
  - `themeFor` maps every setting.
- [ ] **Implement.** Then shots of B1 in Dark, Light and OLED + blue, compared with T1–T3.
- [ ] Commit `feat(flutter): Dark, Light and accent themes`.

### Task 3: SettingsStore

**Files:**
- Create: `lib/data/settings_store.dart`
- Modify:
  - `lib/data/settings.dart`: `copyWith`, plus `ui_settings_section`
  - `lib/data/clippy_db.dart`: `setSettings(Map)` in one transaction
  - `lib/main.dart`
- Test: `test/data/settings_store_test.dart`

**Interfaces:**
- Produces:
  ```dart
  class SettingsStore extends ChangeNotifier {
    SettingsStore(ClippyDb db);
    Settings get value;
    Future<void> update(Settings Function(Settings) change);
    void Function(Settings old, Settings now)? onApplied;
  }
  ```
  - `update` writes only the keys whose values changed, in one transaction, then calls `onApplied`. It reloads `ui_tip_step` from the DB rather than writing its snapshot (Review Focus 3).
- [ ] **Tests:**
  - changing the theme writes `theme` only;
  - other rows, an unknown Electron key, and `ui_tip_step` advanced by the model meanwhile, are untouched;
  - `onApplied` gets the old and new values.
- [ ] **Implement.** main reads `store.value` wherever it read `settings`.
- [ ] Commit `feat(flutter): a settings store that saves only what changed`.

### Task 4: Layouts in the panel, and density

**Files:**
- Create: `lib/panel/layouts/layout.dart`
- Modify:
  - `lib/panel/panel_view.dart`
  - `lib/panel/strip_layout.dart`
  - `lib/panel/strip.dart`
- Test: `test/panel/layout_choice_test.dart`

**Interfaces:**
- Produces:
  - `enum PanelLayout { cards, mosaic, sectioned, spotlight, vertical }`
  - `PanelLayout layoutFor(Settings s)`: left or right gives vertical (Call 9).
  - `PanelView` gains `settings: SettingsStore` and builds the body for the layout.
  - `cardWidth(c, {Density d})` and `listRowHeight(Density)`.
- [ ] **Tests:**
  - `layoutFor` covers all settings;
  - docking right gives the Vertical body and docking bottom gives Cards back, and selection, query and multi-selection survive the switch (Review Focus 1);
  - card widths scale with density.
- [ ] **Implement.** Until Tasks 6–9 land, an unbuilt layout shows Cards.
- [ ] Commit `feat(flutter): layout choice, density, and the column when docked`.

### Task 5: List rows

**Files:**
- Create: `lib/panel/layouts/list_row.dart`
- Test: `test/panel/list_row_test.dart`

**Interfaces:**
- Produces:
  - `String middleTruncate(String s, int n)`: on graphemes; keeps `ceil((n−1)/2)` leading characters, "…", then the trailing ones (X§3.3).
  - `ListRow({db, clip, query, selected, chosen, order, density, capsule, now, onTap…})` with X§3.3's leading slot by type, label rules, star, source column and time (72 wide).
- [ ] **Tests:**
  - `middleTruncate` on ASCII, emoji ZWJ and RTL text (Review Focus 5);
  - each type's leading slot and label;
  - the selected row inverts;
  - a chosen row shows its order.
- [ ] **Implement.**
- [ ] Commit `feat(flutter): v2 list rows`.

### Task 6: Mosaic

**Files:**
- Create:
  - `lib/panel/layouts/mosaic.dart`
  - `lib/panel/layouts/mosaic_layout.dart`
- Test:
  - `test/panel/mosaic_test.dart`
  - shot vs A2/B2

**Interfaces:**
- Produces:
  - `MosaicLayout.compute(List<ClipSummary> clips, {Density d})`, giving columns of one or two cards plus the divider column (Call 8).
  - `Mosaic` widget: a lazy horizontal list of columns.
  - The selected card gets the 2 px ring, and its band adds `W × H` for images (X§3.3).
- [ ] **Tests:**
  - packing for X's sample order (a tall image spans 2; singles pair up; no unpinned clip goes in a pinned column);
  - widths are the column maxima;
  - selection scrolls into view;
  - a click selects and Enter pastes (mouse, Linux).
- [ ] **Implement.** Then run the four memory gates (layouts land).
- [ ] Commit `feat(flutter): the Mosaic layout`.

### Task 7: Sectioned

**Files:**
- Create: `lib/panel/layouts/sectioned.dart`
- Test:
  - `test/panel/sectioned_test.dart`
  - shot vs A3/B3

- [ ] **Tests:**
  - sections Pinned, Today, Earlier and From phone with counts, empty ones left out;
  - search shows one "Results" column;
  - rows are lazy;
  - the selected row is scrolled into its column's view;
  - footer actions per X§3.3.
- [ ] **Implement.**
- [ ] Commit `feat(flutter): the Sectioned layout`.

### Task 8: Spotlight

**Files:**
- Create: `lib/panel/layouts/spotlight.dart`
- Test:
  - `test/panel/spotlight_test.dart`
  - shot vs A4/B4

- [ ] **Tests:**
  - a 520 list, the inverted detail, and the info block (Call 7: Source, Type with size, Copied; no stored-only rows);
  - Paste and the secondary;
  - the selected row stays in view.
- [ ] **Implement.**
- [ ] Commit `feat(flutter): the Spotlight layout`.

### Task 9: Vertical

**Files:**
- Create: `lib/panel/layouts/vertical.dart`
- Modify: `lib/panel/header.dart` and `lib/panel/footer.dart`, for the two-row forms
- Test:
  - `test/panel/vertical_test.dart`
  - shot vs V1

- [ ] **Tests:**
  - the header's two 44 h rows;
  - single-line rows middle-truncated to 40;
  - the selected row inverts and opens the capsule (source, type, size; X§3.12, minus copy counts);
  - the pinned hairline;
  - the 64 h two-line footer;
  - 500 rows build lazily (Review Focus 5).
- [ ] **Implement.**
- [ ] Commit `feat(flutter): the Vertical column`.

### Task 10: The Settings view and its controls

**Files:**
- Create:
  - `lib/settings/settings_view.dart`
  - `lib/settings/controls.dart`
- Modify:
  - `lib/panel/panel_model.dart`: `PanelScreen.settings`, `openSettings()`, `closeSettings()`
  - `lib/panel/keymap.dart`: Ctrl+,
  - `lib/panel/panel_view.dart`
- Test:
  - `test/settings/settings_view_test.dart`
  - `test/settings/controls_test.dart`

- [ ] **Tests:**
  - Ctrl+, and the gear open Settings, and Esc or Back returns to the clips with their state (PX-17);
  - ↑/↓ change the section when no field has focus (PX-22);
  - the section is remembered across hide/show and restarts (PX-23);
  - later milestones' sections are absent;
  - each control (toggle, segmented control, stepper, text input, shortcut field) works by mouse and keyboard.
- [ ] **Implement** to Calls 1–2.
- [ ] Commit `feat(flutter): Settings inside the panel`.

### Task 11: Settings → General and Layout

**Files:**
- Create:
  - `lib/settings/general_section.dart`
  - `lib/settings/layout_section.dart`
- Modify:
  - `lib/data/clippy_db.dart`: `clearHistory()`
  - `linux/runner/my_application.cc`: the RGBA visual (Call 10)
- Test:
  - `test/settings/general_test.dart`
  - `test/settings/layout_section_test.dart`
  - `test/data/clippy_db_queries_test.dart`

- [ ] **Tests:**
  - **General:**
    - history size steps through the allowed values and saves;
    - Clear history asks first, keeps pinned and favourites, toasts "Cleared N clips", and re-lists (P02-19).
  - **Layout:**
    - the four thumbnails pick a layout;
    - `L` cycles them;
    - docking left or right disables the picker with its note;
    - density, theme and accent apply at once;
    - an invalid custom hex shows "Not a colour" and isn't saved;
    - position re-anchors on the next show (P03-19);
    - translucent shows its "next start" note and is off for OLED (P03-20).
- [ ] **Implement.** Check the RGBA visual in the isolated session.
- [ ] Commit `feat(flutter): Settings → General and Layout`.

### Task 12: Shortcuts and GNOME keybindings

**Files:**
- Create:
  - `lib/shell/gnome_shortcuts.dart`, a port of `desktop/electron/platform/linux/gnome-shortcut.ts`
  - `lib/settings/shortcuts_section.dart`
- Modify: `lib/main.dart`, which installs at start and on change (PX-09)
- Test:
  - `test/shell/gnome_shortcuts_test.dart`
  - `test/settings/shortcuts_test.dart`
  - `tool/it/shortcuts.sh`

**Interfaces:**
- Produces:
  ```dart
  class GnomeShortcuts {
    GnomeShortcuts({GsettingsRunner? run, Duration rearm});
    Future<void> installAll(Map<String, String> chords);
    Future<String?> findConflict(String chord);
  }
  ```
  - `String toGnomeBinding(String chord)`
- [ ] **Tests**, against a fake gsettings, matching Electron's exact paths, names, commands, list order, the `|| gtk-launch clippy` on toggle, empty-chord removal (PX-11), the legacy purge and the 500 ms re-arm (PX-12):
  - **The section:**
    - capture needs a modifier unless it's an F-key;
    - Esc cancels;
    - Clear unsets optional chords (PX-07);
    - the duplicate warning;
    - the conflict warning (PX-08).
  - **`tool/it/shortcuts.sh`:** under `session.sh` (memory backend), a change rewrites the bindings, and `gsettings get` shows them.
- [ ] **Implement.**
- [ ] Commit `feat(flutter): Settings → Shortcuts, with GNOME keybinding upkeep`.

### Task 13: Settings → Actions

**Files:**
- Create: `lib/settings/actions_section.dart`
- Modify: `lib/data/clippy_db.dart`: `deleteAction(id)`, which refuses the default
- Test: `test/settings/actions_test.dart`

- [ ] **Tests:**
  - the per-type list;
  - the built-in action can't be removed;
  - Add (name and command, Enter saves) appears in the right-click menu at once;
  - Remove (PX-14).
- [ ] **Implement.**
- [ ] Commit `feat(flutter): Settings → Actions`.

### Task 14: Wire, verify, evidence

- [ ] **Wire:** main passes the store; position and theme apply live; translucency at start.
- [ ] **Run everything:**
  - `flutter test` and `flutter analyze`;
  - every `tool/it` loop, plus `shortcuts.sh`, plus `panel.sh` docked right;
  - the four memory gates. Record them in `tool/mem/README.md`.
- [ ] **Evidence:**
  - add an "M2b evidence (plan 2b)" table to the inventory for all 26 rows;
  - add the roadmap's "Changed on purpose" rows (the dispositions marked ~);
  - run `roadmap_check.py`.
- [ ] Commit `feat(flutter): M2b wired in; evidence and memory gates`.

## Rulings made while building (from the ledger)

Decisions the plan didn't settle, each with what it costs if it's wrong.

- Task 1: Ruling: Settings.toRows/ui_tip_step is left to Task 3 (the store saves only changed keys) — cost if wrong: none.
- Task 2: Ruling: accent presets use v0.4.2's values (Indigo #7C7CFF, Teal #5BC0BE, Violet #C792EA, Bone #ECECF1), not the plan's — a value saved by either app means the same colour — cost if wrong: none.
- Task 2: Ruling: a 0.5 accent choice is stored in a new key ui_accent that wins over Electron's accent; without it, Electron's default #E95678 means Bone — otherwise picking Coral in 0.5 could never stick — cost if wrong: one extra settings key.
- Task 4: Ruling: without a store (tests), PanelView uses OLED, not Auto — flutter_test reports a light OS, which would flip every old test to Light — cost if wrong: none; main always passes the store.
- Task 5: Ruling: emoji rows show the emoji as their label (the design shows its name, e.g. 'Melting face', which isn't stored) — cost if wrong: one label.
- Task 7: Ruling: arrows in Sectioned move through the list order (pinned, favourites, newest), not column by column — the plan's Call 6; favourites can make ↓ jump between columns — cost if wrong: layout-aware arrow moves later.
- Task 8: Ruling: without link previews (no stored page titles) Spotlight's link detail puts the tile beside the domain as its 28 px title, then the URL in mono — the stage's choice; B4's separate domain line and page title return with previews — cost if wrong: one widget.
- Task 9: Ruling: the design leaves the sheet, palette, editor and empty states undefined in the column (X caveat 43); they keep their strip forms, toasts centre in the column above its 64 px footer — cost if wrong: per-overlay column forms later.
- Task 10: Ruling: Settings stays open across hide and show, like the editor (Call 17: only overlays close on hide) — cost if wrong: one line in onHidden.
- Task 11: Ruling: history steps are v0.4.2's (50, 100, 250, 500, 1000, 2500, 5000, 10 000), not the plan's 200/2000 — a size saved by v0.4.2 stays a step — cost if wrong: none.
- Task 11: Ruling: General holds only history size and Clear history; skip-sensitive belongs to Exclusions (v0.4.2 puts it there; M3) — cost if wrong: one row.
- Task 11: Ruling: the panel lays out by where it was last shown (PanelWindow.shownAt), so choosing Left in Settings doesn't turn the strip into a column until the next show (P03-19) — cost if wrong: none.
- Task 13: Ruling: an action's command line splits on spaces into the program and its arguments (no shell); v0.4.2 kept the whole line as the program, so "tr a-z A-Z" could never run — cost if wrong: quoting isn't supported.
- Final review: Ruling: Shift-only chords stay accepted (v0.4.2 accepts them) — cost if wrong: a chord like Shift+A could swallow capitals; easy to tighten.
- Final review: Ruling: a clip starting with '-' reaches an action's command as an option, as in v0.4.2 — cost if wrong: a crafted clip could pass a flag to the owner's own command.
- Final review: Ruling: Auto still asks for the RGBA visual (it may resolve to Light later in the session); with a dark OS it costs the visual's memory without translucency — measured: translucent gates pass (254 / 179).

## Outcome

- Tasks 1–14 landed on `feat/flutter-desktop`, plus the final-review fix pass (d5174c7) and the docked-width fix (2d47fa6). 360 tests pass and `flutter analyze` is clean.
- Every `tool/it` loop passes, except clipboard.sh's known heap flake (roadmap: M3).
- **Memory gates:** NVIDIA 251 / legacy 252; Mesa 162 / legacy r8 175. The Mesa legacy slope check fails on single-round spikes; it plateaus over 16 rounds (`tool/mem/README.md`).
- **Evidence:** the inventory's "M2b evidence" table and the roadmap's changed-on-purpose rows.
