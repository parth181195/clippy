# Clippy desktop v0.4.2: parity inventory for the Flutter rewrite

| | |
|---|---|
| **What this is** | Every user-visible behaviour of the Electron desktop app and the GNOME extension at tag `v0.4.2`. It is the checklist that each Flutter milestone (0.5 Linux, 0.6 Windows) is verified against. |
| **Generated from** | Tag `v0.4.2` (commit `176b60e`). The working tree of `feat/flutter-desktop` is the same plus one docs commit. Read-only pass over `desktop/electron/`, `desktop/renderer/src/`, `extension/` and `desktop/package.json`. |
| **Companion** | [`2026-11-05-flutter-desktop-design.md`](2026-11-05-flutter-desktop-design.md): its §4.1 gives the 14 part names used below, and §4.2 / §6 / §10 list the deliberate changes. |
| **Date** | 2026-11-06 |

## How to use it

- **One row = one behaviour.** Tick a row when the Flutter build does the same thing on the platforms in the OS column, or when a spec change replaces it on purpose.
- **IDs are stable.** `P03-07` is part 3, item 7. `PX-` covers behaviour outside the 14 parts. `PN-` covers platform notes. Don't renumber; append new rows at the end of their section.
- **Refs are `file:line` in v0.4.2.** They use these short prefixes:

  | Prefix | Path |
  |---|---|
  | `E/` | `desktop/electron/` |
  | `lin/`, `mac/`, `win/` | `desktop/electron/platform/linux/`, `…/mac/`, `…/win/` |
  | `R/` | `desktop/renderer/src/` |
  | `C/` | `desktop/renderer/src/components/` |
  | `X/` | `extension/` |
  | `pkg` | `desktop/package.json` |

- **OS:** `L` Linux, `M` macOS, `W` Windows. These are the platforms where v0.4.2 does it.
- **Flags inside rows:**
  - **⚠ spec differs**: the spec's §4.1 wording and the code disagree. The row records what the code does.
  - **⚠ quirk**: v0.4.2 behaves like this, but it is probably a bug. Decide whether to keep or fix it; don't drop it silently.
  - **dead**: present in the code but unreachable or never used. Keep the data or contract; the UI is optional.
  - **⚠ verify**: inferred from reading the code, not observed in the running app.
  - **→ §N**: the spec changes this on purpose in that section.
- `docs/test-checklist.md` predates v0.4 and is out of date. Use this file instead.

---

## Part 1: Capture

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| P01-01 | The clipboard's text is read every `pollingMs` (300 ms). A text that differs from the last one seen is captured. | E/clipboard-poll.ts:68-88 | L M W |
| P01-02 | Image bytes are read only when one of these happens: the clipboard's format list changes, the GNOME extension reports a new owner, or the periodic re-check is due. Image reads never happen on every tick, because of the X11 read leak. | E/clipboard-poll.ts:90-117; E/main.ts:527-533 | L |
| P01-03 | Images are captured as PNG. An image whose SHA-256 matches the last one captured is not emitted again. | E/clipboard-poll.ts:106-115 | L M W |
| P01-04 | The first `ClipboardChanged` from the extension switches the poller to shell-driven mode. It forces an image re-read on the next tick and turns the 5 s periodic re-check off. | E/clipboard-poll.ts:124-127; E/main.ts:596 | L |
| P01-05 | Nothing is read while incognito is on: the poll tick returns early. | E/clipboard-poll.ts:69; E/main.ts:530 | L M W |
| P01-06 | Text that is a single URL with no whitespace (`http`, `https`, `ftp`, `ftps`) is typed **link**. | E/detect.ts:4,25 | L M W |
| P01-07 | Text that is only a colour literal is typed **color**: `#` hex of 3–8 digits, `rgb()`/`rgba()`, or `hsl()`/`hsla()`. | E/detect.ts:3,28 | L M W |
| P01-08 | Text made only of emoji and whitespace, with at least one pictographic character, is typed **emoji**. | E/detect.ts:18,31 | L M W |
| P01-09 | Text copied from an app in the code-app list is typed **code**. The list: code, code-insiders, vscode, jetbrains-idea/pycharm/webstorm/rustrover, gnome-terminal, kitty, alacritty, wezterm, neovim, nvim, vim, sublime_text, zed. It matches the exact id, lower-cased. | E/detect.ts:6-13,34 | L M W |
| P01-10 | Multi-line text containing a code hint is typed **code**. The hints: `{`, `}`, `;`, `fn `, `def `, `function `, `import `, `class `, `<?`, `</`. | E/detect.ts:15,37-39 | L M W |
| P01-11 | Everything else, including whitespace-only text, is typed **text**. | E/detect.ts:20-23,41 | L M W |
| P01-12 | Images are stored as `image` clips with mime `image/png` and the preview "Image N bytes". | E/pipeline.ts:42-52 | L M W |
| P01-13 | ⚠ spec differs: local capture never makes a `file` clip. The poller emits only text or image, and `detectText` never returns `file`. A file copied in a file manager is captured as whatever text the clipboard carries, such as its path. `file` clips arrive only by transfer from the phone (P12-04). | E/clipboard-poll.ts:4-6; E/detect.ts:20-41; E/sync/plugins/file-transfer-plugin.ts:204 | L M W |
| P01-14 | Only `text/plain` is captured. Rich formats (HTML, RTF, URI lists) are not kept. The `clip_representations` table is dead: never written. | E/clipboard-poll.ts:82-86; E/db.ts:30-35,264-278 | L M W |
| P01-15 | Each clip records its source app: the app focused at capture time, which comes from the platform focused-app lookup (P13-04, PN-02). | E/pipeline.ts:17,30,50; lin/focused-app.ts:13-27 | L M W |
| P01-16 | The stored preview is the first 280 characters of the text. Search and the card use it. | E/pipeline.ts:23 | L M W |
| P01-17 | ⚠ quirk: content already in history (same SHA-256 of the bytes) is not stored again. A re-copy does not move it to the top and fires no sound, notification or sync. The colour picker and inbound file transfers are the exceptions: they bump the existing clip (P07-10, P12-04). | E/db.ts:235-239; E/pipeline.ts:33-36 | L M W |
| P01-18 | A new capture plays the sound, shows a notification, tells the panel (`EVT_CLIP_NEW`), syncs to the phone, starts a link preview for links, then prunes history. | E/main.ts:514-525; E/pipeline.ts:33-36,53-58 | L M W |
| P01-19 | The panel, open or hidden, re-lists on `evt:clip-new` with the current filters and moves the selection to the newest clip. | R/App.tsx:117-123 | L M W |
| P01-20 | A failed database insert is logged and that copy is skipped. Capture keeps running. | E/pipeline.ts:37-39,60-62 | L M W |

## Part 2: History

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| P02-01 | The panel lists clips pinned first, then favourites, then newest. ⚠ quirk: it shows at most 500 clips (`clip:list` limit) even when history size is 10 000. | E/ipc.ts:133-150 | L M W |
| P02-02 | Search is SQLite FTS5 with a prefix match (`<query>*`) over the stored preview. ⚠ quirk: text past the first 280 characters can't be found. | E/ipc.ts:138-141; E/db.ts:62-74 | L M W |
| P02-03 | Search, the type filter and favourites-only combine, and the list re-queries on every keystroke or filter change. | E/ipc.ts:138-146; R/App.tsx:164-172 | L M W |
| P02-04 | ⚠ verify: search text with FTS syntax characters (a stray `"`, for example) may make the query throw, which leaves the old list on screen. | E/ipc.ts:138-141; R/lib/store.ts:24-37 | L M W |
| P02-05 | There are type chips for Text, Image, Link, Code, Color, Emoji and File, each showing a whole-history count (`clip:counts`). Clicking the active chip clears it. → §10 replaces the chip row with tokens in the search box. | R/App.tsx:556-564; E/ipc.ts:87-98 | L M W |
| P02-06 | The **All** chip shows the total and clears the type, favourites and Codes view. The **Favorites** chip shows its count and toggles favourites-only. | R/App.tsx:531-547 | L M W |
| P02-07 | Tab and Shift+Tab cycle the type filter: All → Text → Image → Link → Code → Color → Emoji → File. | R/App.tsx:437-439; R/lib/store.ts:130,139-146 | L M W |
| P02-08 | Backspace, when the search is empty, clears the type filter. | R/App.tsx:440-442 | L M W |
| P02-09 | ⚠ quirk: pressing Alt on its own toggles favourites-only. | R/App.tsx:459-460 | L M W |
| P02-10 | The footer count reads "N items", or "X of N" when a filter or search is active. | R/App.tsx:740-744 | L M W |
| P02-11 | After a refresh, the selection stays on the same clip if it is still listed, else it moves to the first. The selection is tracked by content hash. | R/App.tsx:110-116,164-172; R/lib/store.ts:149-157 | L M W |
| P02-12 | F, the quick bar and the context menu toggle favourite (`clip:toggle-favorite`). The star fills on the card. | E/ipc.ts:167-173; R/App.tsx:450-452; R/lib/store.ts:38-44 | L M W |
| P02-13 | Favourites are never pruned. | E/db.ts:249-262 | L M W |
| P02-14 | P, the quick bar and the context menu toggle pin (`clip:toggle-pin`). Pinned clips sort first and show a top stripe and a "Pinned" label. | E/ipc.ts:175-181; R/lib/store.ts:45-55; C/ClipCard.tsx:77,89 | L M W |
| P02-15 | ⚠ quirk: pins don't protect from pruning. Prune deletes the oldest non-favourite clips, pinned ones included. | E/db.ts:249-262 | L M W |
| P02-16 | Del, the quick bar and the context menu delete a clip (`clip:delete`). A pinned or favourite clip is refused unless forced; the refusal is silent. Shift+Del forces. | E/ipc.ts:183-194; R/App.tsx:324-327,443-445 | L M W |
| P02-17 | History size limit: after each new local capture, the oldest non-favourite clips beyond `historySize` are deleted. Choices are 50–10 000; the default is 500. A smaller limit takes effect at the next capture. | E/db.ts:249-262; E/pipeline.ts:35,58; C/settings/General.tsx:29-31 | L M W |
| P02-18 | ⚠ quirk: clips from the phone, merges, edits and colour picks don't trigger a prune. | E/sync/plugins/clipboard-plugin.ts:103-113; E/ipc.ts:109,205; E/main.ts:355 | L M W |
| P02-19 | Settings → General → **Clear history** asks for confirmation, then deletes every clip that isn't pinned or favourite (`clip:clear-history`). A toast says "Cleared N clips" and the panel re-lists. | E/settings-extras.ts:33-39; C/settings/General.tsx:37-44; C/SettingsView.tsx:60; E/main.ts:411 | L M W |
| P02-20 | Cards show relative time: "now", "Nm", "Nh", "Nd". | R/lib/clipMeta.ts:102-108 | L M W |
| P02-21 | The arrow keys move the selection and wrap at both ends. The selected card scrolls into view. | R/App.tsx:177-182,428-433; R/layouts/LayoutCards.tsx:10-12 | L M W |

## Part 3: Panel

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| P03-01 | The panel hotkey toggles the panel. Defaults: Linux Ctrl+Alt+Shift+V, macOS Cmd+Shift+V, Windows Ctrl+Shift+V. | lin/index.ts:27-31; mac/index.ts:19-24; win/index.ts:28-33; E/main.ts:564 | L M W |
| P03-02 | Toggle hides the panel only if it is visible **and** focused. Otherwise it shows and focuses it, and remembers the last app the user was in. | E/main.ts:203-210 | L M W |
| P03-03 | Every way of opening picks the monitor under the pointer, in this order: the extension's `PointerMonitor` (150 ms timeout), then the Electron cursor point (the display containing it or the nearest one), then the primary display. | E/main.ts:87-125; E/panel-geometry.ts:63-81; lin/pointer-monitor.ts:6-35 | L M W |
| P03-04 | Geometry: top or bottom docking is the monitor's full width × 380 px; left or right is 420 px × full height. The panel sits flush with the edge. Bounds are measured again at every open and never cached. | E/panel-geometry.ts:11-25; E/main.ts:77-80,160-180 | L M W |
| P03-05 | The panel re-anchors on ready-to-show and on every show. A position change in Settings re-anchors it straight away. If the chosen monitor has gone, it falls back to the primary. | E/main.ts:77-80,182-187,463 | L M W |
| P03-06 | The window is frameless, can't be resized, isn't always-on-top, and starts hidden. `skipTaskbar` is false, so ⚠ verify whether it shows in the taskbar or Alt-Tab. | E/main.ts:139-156 | L M W |
| P03-07 | Clicking outside (window blur) hides the panel, except while a native dialog it opened is up (the Ente file chooser). | E/main.ts:189-196; E/panel-dialogs.ts:5-24 | L M W |
| P03-08 | ⚠ verify: the panel keeps its view, search text, filters, multi-selection and Codes view between hide and show; nothing resets them on open. This interacts with spec §5.5 rule 7 (unmount on hide). | R/App.tsx:53-76 | L M W |
| P03-09 | **Layouts:** the user can pick Cards (the default), Spotlight, Sectioned or Mosaic, from thumbnails in Settings → Layout. L cycles them there. ⚠ spec differs: Vertical isn't selectable; it is forced for left or right docking. | C/settings/Appearance.tsx:13,18-24,31-55; R/App.tsx:681 | L M W |
| P03-10 | **Cards:** a horizontal strip of cards, 184/216/248 px wide by density. The wheel scrolls it sideways and the selection stays in view. | R/layouts/LayoutCards.tsx:5-39; C/ClipCard.tsx:15-16 | L M W |
| P03-11 | **Spotlight:** a 620 px focus pane for the selected clip, beside a strip of 176 px compact cards for the rest. The pane shows the badge, source icon and name, "copied X ago", Pinned, the star, a big preview, and buttons Paste ↵ / Send Ctrl S / Open O (links only) / Edit E. | R/layouts/LayoutSpotlight.tsx:12-63 | L M W |
| P03-12 | **Sectioned:** columns "Today" and "Earlier" with counts; while searching there is one "Results" column. Each row shows the badge, a thumb (swatch, image or link monogram), the first line, a pin icon, source icon, star and time. On hover, the right end swaps to Send / Favourite / Edit / Delete. | R/layouts/LayoutSectioned.tsx:12-37,39-88 | L M W |
| P03-13 | **Mosaic:** a 2-row grid of 118 px columns, packed densely and scrolled sideways. Spans by type: image 2×2; text, link and code 2×1; colour and emoji 1×1; file 1×2. | R/layouts/LayoutMosaic.tsx:6-54 | L M W |
| P03-14 | **Vertical:** one column of full-width compact cards, 200 px tall for images, 112 px for emoji and colour, 136 px otherwise. Header, footer and every view reflow to one column, and the footer keeps 2 hints and drops the count. | R/layouts/LayoutVertical.tsx:6-36; R/App.tsx:492-493,790-823 | L M W |
| P03-15 | Density is compact, comfortable (the default) or spacious. ⚠ quirk: only the Cards layout's card width follows it. | C/ClipCard.tsx:13-16,65; C/settings/Appearance.tsx:80 | L M W |
| P03-16 | Theme is Auto (the default), Dark, Light or OLED. ⚠ quirk: Auto reads the OS dark/light preference only when settings load or save; it doesn't follow a live change. → §6 | C/settings/Appearance.tsx:14-16,56-64; R/lib/store.ts:94-102 | L M W |
| P03-17 | Accent presets: Coral `#E95678` (the default), Indigo, Teal, Violet, Bone. A custom `#rrggbb` field saves on Enter or blur and shows an error when the hex is invalid. | C/settings/Appearance.tsx:10-12,26-29,65-79 | L M W |
| P03-18 | Accent-derived inks: when the accent is too close to the background, focus, selection and active icons fall back to the text colour. Text on an accent fill turns dark when the accent is light. | R/lib/store.ts:86-114 | L M W |
| P03-19 | Position is bottom (the default), top, left or right. The edge that touches the screen is squared. | C/settings/Appearance.tsx:81-82; R/App.tsx:784-788 | L M W |
| P03-20 | "Translucent panel" (on by default) gives a transparent window with a blurred scrim; off gives a solid `#0E0E15`. ⚠ quirk: it is applied only when the window is created, so a change needs a restart. | E/main.ts:143-144; C/settings/Appearance.tsx:83-84 | L M W |
| P03-21 | The list-mode header has the Clippy mark, the search box, the chips, and three icon buttons: incognito, pick a colour, settings. Each button has a tooltip naming its key. | R/App.tsx:521-608 | L M W |
| P03-22 | The search box has the placeholder "Search clipboard…", a `/` keycap while empty and unfocused, and a × button that clears it. | C/SearchBar.tsx:16-37 | L M W |
| P03-23 | Sub-views (settings, edit, colour, pair, import, manage, add) replace the header with Back (Esc) and a breadcrumb trail. | R/App.tsx:483-491,567-589 | L M W |
| P03-24 | The footer shows the count, the connection chip (P11-19) and key hints for the current context. | R/App.tsx:739-748 | L M W |
| P03-25 | A card shows: the type badge (the guessed language for code), source icon and friendly app name, the preview, relative time, a Pinned label and stripe, the star, and a check circle in multi-select. | C/ClipCard.tsx:63-94 | L M W |
| P03-26 | Hovering a card shows a quick bar: Send to phone (Ctrl S), Favourite (F), Pin (P), Edit (E, text-shaped clips only), Delete (Del). Each button has a tooltip with its key. | C/ClipCard.tsx:95-105,200-214 | L M W |
| P03-27 | The right-click menu, top to bottom: the type's custom actions (PX-15), then Send to phone. With more than one paired phone, Send becomes a "Send to…" submenu with an online dot and "queue" beside offline phones. Then Edit, Favourite, Pin and Delete. | C/ClipCard.tsx:110-197 | L M W |
| P03-28 | Code cards guess a language for the badge: bash, json, sql, html, rust, go, py, ts, js, css, yaml, else "code". | R/lib/clipMeta.ts:48-63 | L M W |
| P03-29 | Source names are friendly: Chrome, Firefox, Ghostty, Console, Terminal, VS Code, WebStorm, Slack, Ente Auth and others. Unknown ids show their last segment, title-cased. Window titles show as-is, cut at 28 characters. | R/lib/clipMeta.ts:4-42 | L M W |
| P03-30 | Source icons are built in for Chrome, Firefox, terminals, Figma, VS Code, Slack, notes apps, file managers, Obsidian, Spotify, Zed, Ghostty and Screenshot. Any other app gets a coloured initial. | C/SourceIcon.tsx:8-138 | L M W |
| P03-31 | A vertical wheel scrolls horizontal strips sideways, at 2× the delta. | R/layouts/types.ts:21-25 | L M W |
| P03-32 | A cold start without `--hidden` opens the panel, with a 1 s `PointerMonitor` timeout instead of 150 ms. | E/main.ts:498-501 | L M W |
| P03-33 | The panel's views (`Mode`) are `list` (with the Codes view as a sub-state), `settings`, `edit`, `pair`, `color`, `import`, `codes-manage` and `codes-add`. The shortcuts sheet is an overlay on top. | R/App.tsx:34,53,65,72,620-737 | L M W |

## Part 4: Pasting

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| P04-01 | Enter pastes the selected clip into the app that was focused before. The panel hides, then there are waits of about 80 ms (renderer), 50 ms (main) and 200 ms (platform). The clipboard is written, then Ctrl+V is sent (`clip:paste-by-id`). | R/App.tsx:236-260,434-436; E/main.ts:335-347; E/ipc.ts:219-221; lin/paste.ts:22-48 | L M W |
| P04-02 | ⚠ spec differs: a click on a clip only selects it; nothing pastes on click. Pasting with the mouse exists only on Spotlight's Paste button, the multi-select bar's Paste all, and a double-click on a 2FA code card. | R/App.tsx:184-208; C/ClipCard.tsx:75; R/layouts/LayoutSpotlight.tsx:34 | L M W |
| P04-03 | Shift+Enter pastes with Ctrl+Shift+V, for terminals. → §10 turns Shift+Enter into paste as plain text. | R/App.tsx:434-436; E/main.ts:345 | L M W |
| P04-04 | Terminal auto-detect: if the focused app is in the terminal list, or its id contains "terminal" or "console", every paste uses Ctrl+Shift+V. Codes and Paste all included. | E/main.ts:283-315,331,345,246 | L M W |
| P04-05 | On Linux the clipboard is written as text for text clips and as an image for images; any other mime is written as UTF-8 text. Then the GNOME extension's `io.clippy.Shell.PasteChord(shifted)` is called through gdbus with an 800 ms timeout. Fallbacks are in PN-01. | lin/paste.ts:32-43,56-77 | L |
| P04-06 | ⚠ quirk: `file` clips (binary from the phone) paste on Linux as their bytes decoded as UTF-8 text. macOS and Windows silently paste nothing for images and files. | lin/paste.ts:36-37; mac/paste.ts:34-38; win/paste.ts:35-39 | L M W |
| P04-07 | The paste-last hotkey pastes the newest clip by capture time, without opening the panel. Pins are ignored. Defaults: Ctrl+Alt+V on Linux and Windows, Cmd+Alt+V on macOS. | E/main.ts:554-559,565 | L M W |
| P04-08 | Paste last also runs from the GNOME top-bar menu and the D-Bus method `PasteLast`. | X/extension.js:60-62; lin/dbus-app.ts:28; E/main.ts:592 | L |
| P04-09 | Multi-select: Ctrl or Cmd+click toggles a clip in or out. Shift+click adds the range from the last anchor. A plain click clears the selection. | R/App.tsx:184-208 | L M W |
| P04-10 | While anything is multi-selected, every card shows a check circle, the footer reads "N selected", and the hints change to Ctrl Click / ⇧ Click / Esc. | C/ClipCard.tsx:84; R/App.tsx:503,743 | L M W |
| P04-11 | A floating bar shows "N selected" with Paste all ↵, Merge M, Send Ctrl S, Delete Del and Clear Esc. | C/MultiBar.tsx:5-29; R/App.tsx:749-760 | L M W |
| P04-12 | Paste all joins the selected text-shaped clips with newlines, in list order, skipping images and files, and pastes them as one (`clip:paste-many`). | E/main.ts:317-333; E/ipc.ts:216-218; R/App.tsx:236-247 | L M W |
| P04-13 | Merge (M), with at least two text clips selected, joins them with newlines into a new clip whose source is "Clippy (merged)" and whose type is detected again (`clip:merge`). The originals stay. A toast says "Merged N clips into one" and the new clip is selected. | E/ipc.ts:99-110; R/App.tsx:213-221,419-421 | L M W |
| P04-14 | Delete with a multi-selection deletes the selected clips and keeps pinned and favourite ones. The toast says "Deleted N · kept M pinned or favorite". | R/App.tsx:228-234,425-427 | L M W |
| P04-15 | Send with a multi-selection (Ctrl+S) sends the selected images and files to the phone. The toast says "Sent X of Y to <phone>", or warns if nothing selected can be sent. | R/App.tsx:222-227,422-424 | L M W |
| P04-16 | Pasting an older clip doesn't reorder history, because its content is already stored (P01-17). | E/db.ts:235-239 | L M W |

## Part 5: Preview and edit

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| P05-01 | E, the quick bar, the context menu or Spotlight's Edit opens the editor for text, link, code and emoji clips. Colour clips open Colour detail instead (P07-01). | R/App.tsx:352-363,465-467,712-718 | L M W |
| P05-02 | The editor shows the preview first, then loads the full content. Save stays disabled and the button reads "Loading…" until the content is in; then the caret goes to the end. | C/EditPane.tsx:19-50,97 | L M W |
| P05-03 | The editor shows the badge, source and "copied X ago", plus character and line counts and "Saving adds an edited copy — the original stays in history". | C/EditPane.tsx:70-94 | L M W |
| P05-04 | Ctrl+S saves the edited text as a new clip with the same type and mime and the source "Clippy (edited)" (`clip:save-edited`). The original stays. | E/ipc.ts:196-214; C/EditPane.tsx:56,62-66 | L M W |
| P05-05 | Ctrl+Enter is Save & Paste. ⚠ verify: the selection stays on the original clip and no event fires, so it may paste the original. | R/App.tsx:669-677; C/EditPane.tsx:55,97 | L M W |
| P05-06 | Esc or Cancel closes the editor without saving. | C/EditPane.tsx:54,100 | L M W |
| P05-07 | Code and links edit in a monospace font; spell-check is on only for text. Short content gets a one-line box. | C/EditPane.tsx:70-89 | L M W |
| P05-08 | ⚠ quirk: an edited copy fires no sound, notification, sync or `EVT_CLIP_NEW`. If the edited text already exists in history, no new clip is made. | E/ipc.ts:205-213; E/db.ts:235-239 | L M W |
| P05-09 | Clips that can't be edited show "Edit isn't available for X clips". | C/EditPane.tsx:68 | L M W |
| P05-10 | Image preview: the thumbnail, or the full image when there is none. A tall image is fitted over a blurred backdrop; a wide browser screenshot gets a browser-frame crop from the top; anything else covers the card. The pixel size is shown. | C/ClipPreview.tsx:31-63 | L M W |
| P05-11 | Link preview: the favicon, or a monogram of the host; the host; then the page title and URL when a title was fetched, else the URL alone. | C/ClipPreview.tsx:65-86 | L M W |
| P05-12 | Code preview is syntax-highlighted (keywords, strings, comments, flags, numbers, punctuation), with ligatures off. | C/ClipPreview.tsx:88-102,109 | L M W |
| P05-13 | Colour preview: a swatch, the HEX and `rgb()`. Emoji preview: one large glyph. | C/ClipPreview.tsx:110-121 | L M W |
| P05-14 | File preview: a glyph labelled with the extension (from the name, else PDF, ZIP or FILE from the mime), plus the name and size. | C/ClipPreview.tsx:122-131; R/lib/clipMeta.ts:66-70,93-99 | L M W |
| P05-15 | Text preview wraps and shows up to 8 lines. | C/ClipPreview.tsx:132,191-192 | L M W |
| P05-16 | An image shows a loading placeholder until its bytes arrive. | C/ClipPreview.tsx:39 | L M W |
| P05-17 | ⚠ quirk: the "thumbnail" is the full PNG, with no resize (`clip:get-thumbnail`). Images from the phone have no thumbnail row, so cards load the full bytes (`clip:get-content`). → §5.5 rule 1 | E/pipeline.ts:53-56; E/ipc.ts:152-165; C/ClipPreview.tsx:37 | L M W |

## Part 6: Privacy

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| P06-01 | Incognito toggles from: the header eye button, Ctrl+Shift+I inside the panel, the global hotkey (default Ctrl+Shift+I, Cmd+Shift+I on macOS), the top-bar menu, and D-Bus `ToggleIncognito` (`incognito:toggle`, `incognito:state`). | R/App.tsx:393,453-455,591-596; E/ipc.ts:130-131; E/main.ts:566-569,593; X/extension.js:64-66 | L M W |
| P06-02 | While incognito is on, nothing is captured, so nothing syncs. A striped banner reads "Incognito — New copies aren't saved to history or sent to your phone", with a "resumes in m:ss" countdown and a Resume capture button. The panel border turns the warning colour, and the footer chip reads "Capture paused · sync off". | R/App.tsx:507,609-618,784; C/Conn.tsx:24 | L M W |
| P06-03 | Auto-off: incognito turns itself off after `incognitoAutoDisableSecs`. Choices are 1, 5, 15, 30 or 60 min; the default is 5 min. The panel updates on `evt:incognito-changed`. ⚠ quirk: the duration is read once at startup, so a change applies after a restart. | E/incognito.ts:22-42; E/main.ts:423-425; C/settings/General.tsx:32-34; R/App.tsx:130-133 | L M W |
| P06-04 | Incognito lives in memory only: it is off at every launch. | E/incognito.ts:1-11 | L M W |
| P06-05 | ⚠ quirk: incognito doesn't block colour-picker clips, text arriving from the phone, or inbound file transfers. | E/main.ts:351-369; E/sync/plugins/clipboard-plugin.ts:87-88; E/sync/sync-service.ts:406-411 | L M W |
| P06-06 | A copy made while an excluded app is focused is dropped. The match is exact and case-insensitive on the focused-app id, and the list is re-read at every capture. | E/pipeline.ts:16-20; E/main.ts:511 | L M W |
| P06-07 | Settings → Exclusions: add an app id (trimmed and lower-cased), remove one with ×, and see "N apps excluded" (`excl:list`, `excl:add`, `excl:remove`). | C/settings/Exclusions.tsx:11-68; E/ipc.ts:276-287 | L M W |
| P06-08 | Installed password managers and authenticators that aren't excluded yet appear as one-click "Detected:" chips (`excl:detect`). They are found from `.desktop` files matching a known-name pattern. | E/settings-extras.ts:43-46; lin/password-apps.ts:10-40; C/settings/Exclusions.tsx:39-48 | L |
| P06-09 | First run excludes keepassxc, bitwarden, 1password and gnome-keyring. A one-time migration adds io.ente.auth, ente_auth and com.belmoussaoui.Authenticator, and records it in the settings row `migr_excl_authenticators`. | E/db.ts:140-141,202-208 | L M W |
| P06-10 | ⚠ quirk: a focus id pushed by the extension expires 5 s after the last focus change. After that the "app" is an xdotool window title, so an exact-id exclusion can miss (PN-02). | lin/focused-app.ts:8-27 | L |
| P06-11 | Skip sensitive (on by default): a copy carrying `x-kde-passwordManagerHint` isn't captured. It is still remembered as seen, so switching the setting off later won't capture it. | E/clipboard-poll.ts:41-42,73-79; C/settings/Exclusions.tsx:54-56 | L |
| P06-12 | Screen-share detection: the extension reports screen casts, remote-desktop sessions and recordings (`SetScreenSharing`, `evt:screen-sharing`, `screen:sharing`). 2FA codes are then always masked, with the note "Masked — screen sharing detected". ⚠ spec differs: it affects only 2FA codes. | X/extension.js:215-245; E/main.ts:597-600; E/codes.ts:287; R/App.tsx:90-92; C/codes/CodesView.tsx:159-160 | L |

## Part 7: Colour detail

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| P07-01 | Opening a colour clip (E or Edit) shows a big swatch with its HEX, "from <app> · time", and the breadcrumb "Color / #HEX". The swatch text is white or ink, whichever contrasts more. | C/ColorDetail.tsx:41-50; R/App.tsx:486 | L M W |
| P07-02 | Copy it as HEX, RGB, HSL or OKLCH by clicking or with keys 1–4 (`clip:copy-text`). A toast says "Copied <format> <value>". | C/ColorDetail.tsx:25-38,51-60; R/lib/color.ts:72-81; E/ipc.ts:308 | L M W |
| P07-03 | ⚠ verify: Copy writes the system clipboard without `ignoreText`, so the poller probably captures each copied format as a new colour clip. | E/ipc.ts:308 | L M W |
| P07-04 | Shades: nine lightness steps from 92 down to 12, keeping hue and saturation. The colour itself takes the nearest step. A click copies that shade's HEX. | R/lib/color.ts:83-90; C/ColorDetail.tsx:61-66 | L M W |
| P07-05 | Contrast: the WCAG ratio against white and against ink `#16161F`, each graded AAA, AA, AA large or Fail, with an "Aa" sample. | C/ColorDetail.tsx:68-82; R/lib/color.ts:60-70 | L M W |
| P07-06 | ⚠ quirk: only 3- or 6-digit hex clips parse. An `rgb()` or `hsl()` colour clip shows "… isn't a hex colour". | C/ColorDetail.tsx:40; R/lib/color.ts:6-12 | L M W |
| P07-07 | The detail view has a "Pick another" button; Esc goes back. | C/ColorDetail.tsx:84; R/App.tsx:405-410,659 | L M W |
| P07-08 | The screen colour picker starts from: the header pipette, an optional hotkey (unset by default), or D-Bus `PickColor` (`color:pick`). On Linux it uses the XDG portal's `Screenshot.PickColor` (GNOME's loupe) with a 60 s timeout. | lin/color-picker.ts:15-54; E/main.ts:570,595; E/ipc.ts:307 | L |
| P07-09 | A picked colour is stored as a colour clip with the source "color picker". Picking a colour that is already in history bumps it to the top. The sound plays and the panel refreshes. | E/main.ts:349-369 | L |
| P07-10 | From the panel: a toast says "Pick a color from the screen…", the panel hides, then it comes back with "Picked #HEX". Picking by hotkey doesn't open the panel. | R/App.tsx:304-309; E/main.ts:570 | L |

## Part 8: Link previews

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| P08-01 | Off by default. Settings → General: "Link previews — Fetches page titles & favicons · makes network requests". | C/settings/General.tsx:21-22; E/ipc-types.ts:77 | L M W |
| P08-02 | When on, each new link clip, local or from the phone, is fetched once. The result is cached in `link_previews` with a status (ok, timeout, error or blocked) and never retried. | E/link-preview.ts:109-153; E/main.ts:440,524 | L M W |
| P08-03 | Any settings save while previews are on backfills the 60 newest link clips that have no preview yet. | E/link-preview.ts:155-164; E/main.ts:467 | L M W |
| P08-04 | Safety rules: http and https only. Localhost, `.local` and any host that resolves to a private, loopback, link-local, CGNAT or multicast address are refused, checked again at each of up to 3 redirects. A 3 s total deadline; HTML capped at 512 KB and the icon at 100 KB. | E/link-preview.ts:10-74 | L M W |
| P08-05 | The title comes from `og:title`, else `<title>`. Entities are decoded, whitespace collapsed, and it is cut at 300 characters. | E/link-preview.ts:76-107 | L M W |
| P08-06 | The icon is the best `rel=icon` or `apple-touch-icon` (apple-touch or PNG preferred), else `/favicon.ico`. It is kept only if the response is `image/*`. | E/link-preview.ts:97-104,131-140 | L M W |
| P08-07 | ⚠ spec differs: the "image" is the favicon only. `og:image` is never fetched (the column is always NULL), and the description is stored but never shown. | E/link-preview.ts:148-151; E/db.ts:52-60 | L M W |
| P08-08 | A successful fetch sends `evt:clip-updated`; the panel re-lists in place and cards show the title and favicon (`clip:get-favicon`). | E/link-preview.ts:152; R/App.tsx:124-128; E/ipc.ts:113-118 | L M W |
| P08-09 | O on a link, or Spotlight's Open, opens it in the default browser and hides the panel (`shell:open-external`). Only http and https open; anything else shows "Not a web link". | R/App.tsx:267-274,461-464; E/ipc.ts:119-129 | L M W |

## Part 9: 2FA codes

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| P09-01 | The **Codes** chip (with a count) swaps the clip list for a horizontal row of code cards. It clears the type and favourites filters. | R/App.tsx:295-301,548-554,626-642 | L M W |
| P09-02 | The open-codes hotkey (unset by default) and D-Bus `OpenCodes` open the panel straight into the Codes view (`evt:open-codes`). | E/main.ts:127-132,571,601; R/App.tsx:93,303 | L M W |
| P09-03 | Main computes the current code, the next code and the seconds left (`codes:now`, `codes:list`). The panel refreshes them every second while the Codes view is visible. | E/codes.ts:66-89; R/App.tsx:86-101 | L M W |
| P09-04 | A code card shows: an issuer monogram in a brand colour (or a hashed one), issuer, account, a kind badge for HOTP or Steam, and the digits grouped 3+3 or 4+4. It has a countdown ring with "Ns" that turns to the warning colour in the last 5 s, up to 2 tags, and a pin stripe and icon. | C/codes/CodesView.tsx:17-99; R/lib/issuers.ts:5-27 | L M W |
| P09-05 | "Show next code" (on by default) shows the next code during the last 5 s of each period. | C/codes/CodesView.tsx:73; C/settings/CodesSettings.tsx:51-52 | L M W |
| P09-06 | Enter or a double-click pastes the code (`codes:paste`). The panel hides; Shift or a terminal means Ctrl+Shift+V. The card says "Pasted into <App> · not saved to history" for 8 s. | E/main.ts:239-248; R/App.tsx:281-287,383; C/codes/CodesView.tsx:59,75-82 | L M W |
| P09-07 | Ctrl+C copies the code (`codes:copy`); the card says "Copied · not saved to history". | E/main.ts:250-256; R/App.tsx:288-294,384 | L M W |
| P09-08 | **Never a clip:** before writing a code, Clippy tells the poller to ignore exactly that text once. The code is never captured, stored in history or synced. | E/main.ts:242-243,253; E/clipboard-poll.ts:22-27,85,128-130 | L M W |
| P09-09 | Auto-clear (on by default): 30 s after a paste or copy, the clipboard is wiped only if it still holds that code. The codes bar counts down "Clipboard clears in Ns". | E/main.ts:231-237; C/codes/CodesView.tsx:134,157 | L M W |
| P09-10 | Masking: "Mask codes" (off by default) blurs every card but the focused one, which shows "Focus to reveal". M flips masking for the session; screen sharing forces it on. | R/App.tsx:67,279,386; C/codes/CodesView.tsx:72,144-145,159-163 | L M W |
| P09-11 | P pins or unpins a code (`codes:update`). Order is pinned first, then manual position, then issuer A–Z. | R/App.tsx:385; E/codes.ts:56,157-162 | L M W |
| P09-12 | HOTP cards show "counter #N". N or the Next button advances the counter and shows the new code (`codes:hotp-next`). | E/codes.ts:99-106; C/codes/CodesView.tsx:83-88; R/App.tsx:387-391,638 | L M W |
| P09-13 | Steam Guard codes are 5 characters from Steam's alphabet on a 30 s step. Any TOTP whose issuer is "Steam" becomes a Steam code. | E/totp/otp.ts:16,87-96; E/totp/otpauth.ts:159-168 | L M W |
| P09-14 | Codes support SHA1, SHA256 and SHA512, 1–10 digits and any period. Base32 parsing is lenient about case, spaces, hyphens and padding. | E/totp/otp.ts:19-85 | L M W |
| P09-15 | The search box filters codes by issuer, account and tags. The footer reads "x of y codes". | R/App.tsx:276-278,741-742 | L M W |
| P09-16 | Codes-view keys: arrows move; Esc clears the search, then leaves Codes; `/` or typing goes to search; Ctrl+Shift+I toggles incognito. With no codes, N adds and I imports. | R/App.tsx:376-396 | L M W |
| P09-17 | With no codes, the empty state "No two-factor codes yet" offers Import from Ente Auth (I) and Add manually (N). | C/codes/CodesView.tsx:125-133 | L M W |
| P09-18 | A note bar reads "Codes are generated on this computer — never saved to clip history, never synced to your phone", with Manage and Import links. | C/codes/CodesView.tsx:154-166 | L M W |
| P09-19 | Add by `otpauth://` link with a live preview: issuer, account, kind, digits, period, algorithm, and the current code with its ring, refreshed every second. Errors show inline. Enter adds; Esc cancels (`codes:preview-uri`, `codes:add`). | C/codes/AddCode.tsx:12-62,39-40; E/codes.ts:137-155 | L M W |
| P09-20 | The link parser handles raw `#`, spaces and `%` in labels. It takes the issuer from the `issuer` parameter or the label prefix, and handles Ente's legacy `Algorithm.sha256`, the "Issuer&period=30" glitch and double-encoded `codeDisplay`. It rejects an unknown type, algorithm or digit count. | E/totp/otpauth.ts:34-178 | L M W |
| P09-21 | Manual add takes issuer, account, a base32 secret, TOTP/HOTP/Steam, 6/7/8 digits (5 for Steam), 30 or 60 s, and SHA1/256/512. Enter on the form adds. ⚠ quirk: the UI offers fewer digit and period choices than the parser accepts. | C/codes/AddCode.tsx:64-95; E/codes.ts:129-135 | L M W |
| P09-22 | A duplicate (same normalised secret, issuer and account, case-insensitive) is refused with "This code is already in Clippy." | E/codes.ts:39-40,108-112,133,153 | L M W |
| P09-23 | Secrets are stored only as Electron `safeStorage` blobs (key in the OS keyring), with a SHA-256 fingerprint. The UI only ever receives metadata and generated codes. | E/codes.ts:21-24,48-64,123; E/preload.ts:69 | L M W |
| P09-24 | Keyring state (`codes:storage`): when OK, "Secrets encrypted with your GNOME keyring / KWallet / the macOS Keychain / Windows DPAPI". The `basic_text` or unknown backend counts as no keyring: "No system keyring — codes can't be stored", Add and Import disabled, and both refused in main. | E/codes.ts:47-53,131,150,175; C/settings/CodesSettings.tsx:12-31,37-38 | L M W |
| P09-25 | ⚠ quirk: a secret that can't be decrypted shows "------". The spec wants "needs re-import" (§5.2). | E/codes.ts:80-88 | L M W |
| P09-26 | Ente import opens from Settings → Two-factor codes "Import file…", the Codes bar's Import, the empty state's I, or the Manage header. | C/settings/CodesSettings.tsx:34-46; C/codes/CodesView.tsx:165; R/App.tsx:586,639 | L M W |
| P09-27 | Import step 1, Choose: drop a file, click or press O to browse (`codes:choose-file`), or paste text with Ctrl+V. The chooser is owned by main and filtered to `.json`/`.txt`, and the panel stays up while it's open. Files over 4 MB are rejected. | C/codes/ImportFlow.tsx:63-99,109-111,154-163; E/main.ts:214-229; E/panel-dialogs.ts:26-34 | L M W |
| P09-28 | Import detects four inputs: encrypted JSON (`encryptedData` + `kdfParams`); plain JSON `{items:[{rawData}]}`; text that is mostly `otpauth://` lines or comma-separated links; and Ente share links, which are refused with an explanation. Anything else is "Unrecognised file". | E/totp/ente.ts:30-75; C/codes/ImportFlow.tsx:136-152 | L M W |
| P09-29 | Import step 2, Unlock (encrypted exports only): enter the export password. Decryption is Argon2id + XChaCha20-Poly1305 secretstream in a worker thread, with a 60 s timeout and a 1 GiB memory cap. The screen shows "Decrypting… Ns", a progress bar and Cancel (Esc); a wrong password gets a message (`codes:import-parse`). | E/totp/ente.ts:25-28,132-204; E/totp/ente-worker.ts:42-74; C/codes/ImportFlow.tsx:168-196 | L M W |
| P09-30 | Import step 3, Review: counts (codes, Ente trash skipped, already in Clippy, unreadable skipped), and a checklist with duplicates disabled. Select all or none, then "Import N codes" (Enter). | C/codes/ImportFlow.tsx:197-230 | L M W |
| P09-31 | Import keeps Ente's pinned flag, tags, note and relative order. Trashed codes and bad lines are skipped. | E/codes.ts:114-127; E/totp/ente.ts:77-119 | L M W |
| P09-32 | The decrypted secrets are held in main only until commit or cancel, or for 10 minutes. Leaving the flow cancels (`codes:import-commit`, `codes:import-cancel`). | E/codes.ts:191-225,241-244; C/codes/ImportFlow.tsx:37-39 | L M W |
| P09-33 | Import step 4, Done: "N codes imported", Open codes (Enter), and "Delete export file" (`codes:delete-import-file`). The delete removes only the exact file chosen or dropped, only `.json`/`.txt`, only a regular file. | E/codes.ts:227-239; C/codes/ImportFlow.tsx:231-250 | L M W |
| P09-34 | A stepper on the left reads Choose export → Unlock → Review → Done. Esc steps back: decrypting → password, password or review → choose, choose → leaves the flow. | C/codes/ImportFlow.tsx:19-20,101-108,253-263 | L M W |
| P09-35 | Manage list: rename the issuer (F2 or the pencil; Enter or blur saves, Esc aborts), pin (P), reorder (Alt+↑/↓ or drag), delete (Del, then Del or Enter to confirm). Each row shows account, tags and kind ("TOTP · 30s", "HOTP", "Steam") (`codes:reorder`, `codes:delete`). | C/codes/ManageCodes.tsx:7-116 | L M W |
| P09-36 | ⚠ quirk: the Manage header shows N and I keycaps on its Add and Import buttons, but those keys do nothing there; the buttons work. | R/App.tsx:368-371,583-588 | L M W |
| P09-37 | Import, Add and Manage opened from Settings go back to Settings → Two-factor codes on Esc or Back, and their breadcrumbs start with Settings. | R/App.tsx:70-71,310-314,488-490,650-652 | L M W |
| P09-38 | Settings → Two-factor codes shows the code and pinned counts, "Manage list →", Clear clipboard after paste, Mask codes, Show next code, and the open-codes hotkey (or "not set"). | C/settings/CodesSettings.tsx:16-69 | L M W |
| P09-39 | Lists reload on `evt:codes-changed` (import, add, delete, pin, reorder, rename). | E/codes.ts:262-286; R/App.tsx:91 | L M W |
| P09-40 | Using a code writes `last_used_at`; nothing reads it (dead). The Ente `note` is stored and never shown (dead). | E/codes.ts:91-96,124 | L M W |

## Part 10: Sound and notifications

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| P10-01 | Sound on copy (on by default) plays for each new local capture and each colour pick. Clips from the phone, edits and merges are silent. | E/main.ts:515,367,393,464; C/settings/General.tsx:17-18 | L M W |
| P10-02 | On Linux the sound is `canberra-gtk-play -i message`, falling back to `paplay` with the bundled `copy.ogg`, then `aplay`. | lin/sound.ts:11-39 | L |
| P10-03 | Notifications on copy (off by default) show one silent desktop notification per new local capture. The title follows the type ("Text captured", "Link captured", … "File path captured") and the body is the first 140 characters. | E/notifications.ts:4-28; E/main.ts:516-520; C/settings/General.tsx:19-20 | L M W |
| P10-04 | Both switches apply live, with no restart. | E/main.ts:464-465 | L M W |

## Part 11: Pairing and sync

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| P11-01 | The Pair view opens from Ctrl+P, the footer's "Pair phone →", the empty state's button or Settings → Devices (`pair:begin`). It shows the QR, a typed short code as fallback, three steps ("Open Clippy on your Android phone" / "Tap Pair with desktop" / "Point the camera at this code"), and "Waiting for phone · expires m:ss". | C/PairingView.tsx:10-113; R/App.tsx:375; E/ipc.ts:266 | L M W |
| P11-02 | The QR's JSON holds: `v:1`; `device_id` `clippy-desktop-<random>`; `name` (the computer's hostname); `host` (the first LAN IPv4, private ranges preferred); `port` 43117; `psk` (32 bytes, base64); `pubkey`; `ts`; `qr_id`. ⚠ quirk: each QR gets a new random device id and a new ed25519 key. | E/sync/pairing.ts:14-79; E/sync/sync-service.ts:104-132; E/main.ts:469-473 | L M W |
| P11-03 | A QR is valid for 60 s and only once. An expired or used one gets no ACK. The panel shows "Code expired" with New code (R) and a hint about same Wi-Fi and mDNS UDP 5353. Starting can fail with "Couldn't start pairing", also retried with R. | E/sync/pairing.ts:10-12; E/sync/sync-service.ts:257-269; C/PairingView.tsx:42-58,71-97 | L M W |
| P11-04 | The short code is the PSK in lower-case base32, in groups of 4 characters. | E/sync/pairing.ts:81-102 | L M W |
| P11-05 | Pairing completes on the phone's HELLO, decrypted with the pending PSK. The phone (id, name, pubkey, PSK) is saved and an ACK sent. The view shows "Paired with <phone>", Done (Enter) and Rename device (to Settings → Devices). | E/sync/sync-service.ts:257-290,370-380; C/PairingView.tsx:33-40,85-93; R/App.tsx:644 | L M W |
| P11-06 | Leaving the Pair view before a phone connects cancels pairing (`pair:cancel`). The server stops if nothing is paired. | C/PairingView.tsx:38-39; E/sync/sync-service.ts:134-143; E/ipc.ts:267 | L M W |
| P11-07 | The server is a WebSocket on `0.0.0.0:43117`, running only while a phone is paired or pairing is in progress. Each text frame is base64(nonce ‖ secretbox under the PSK). A session's PSK is found by trial-decrypting its first frame against the pending PSK and every non-revoked paired PSK. | E/sync/transport.ts:57-137; E/sync/crypto.ts:21-44; E/sync/sync-service.ts:16,80-91,171-204 | L M W |
| P11-08 | mDNS advertises `_clippy._tcp` on port 43117 with TXT `device_id` and `version`. ⚠ verify: the name and `device_id` are taken from the primary paired *phone's* row, or "clippy-desktop" when none is paired. Keep it for wire compatibility. | E/sync/discovery.ts:15-37; E/sync/sync-service.ts:87-90,224-230 | L M W |
| P11-09 | Reconnect HELLO: a revoked phone is refused. When a pubkey is stored, it checks the ed25519 signature over `device_id\|ts\|nonce` and a clock skew of at most 300 s. Legacy rows get their device id healed and a pubkey added. It records `last_seen`, plus `os` and `app_version` when sent (phone 0.4+). | E/sync/sync-service.ts:291-367; E/sync/protocol.ts:46-47 | L M W |
| P11-10 | After every HELLO: ACK, then a history backfill (the 50 newest text-shaped clips of 4096 B or less, oldest first; skipped when "Auto-sync to phone" is off), then the phone's outbox drains. | E/sync/sync-service.ts:370-387; E/sync/plugins/clipboard-plugin.ts:52-84 | L M W |
| P11-11 | A `SYNC_REQUEST` from the phone re-sends the history backfill. | E/sync/sync-service.ts:401-405 | L M W |
| P11-12 | Outgoing auto-sync ("Auto-sync to phone", on by default): every new local text, link, code, colour or emoji clip goes as `CLIP_NEW` to every connected phone. ⚠ quirk: content travels inline only up to 4096 B; larger clips go as hash and preview only. | E/sync/plugins/clipboard-plugin.ts:18-50; E/main.ts:431,523; C/settings/General.tsx:25-26 | L M W |
| P11-13 | Incoming auto-sync ("Accept clips from phone", on by default): a `CLIP_NEW` with inline content is stored in history with the source "from <phone>" and the phone's id and name. It is deduplicated, refreshes the panel and gets a link preview. It is not written to the desktop clipboard. | E/sync/plugins/clipboard-plugin.ts:86-114; E/main.ts:432,438-441; C/settings/General.tsx:27-28 | L M W |
| P11-14 | Several phones: each has its own PSK. Auto-sync goes to all of them, and the context menu shows "Send to…" when more than one is paired. | E/sync/transport.ts:139-151; E/sync/sync-service.ts:54-55,173-188; C/ClipCard.tsx:142-160 | L M W |
| P11-15 | Settings → Devices shows one card per non-revoked phone (`sync:list-devices`). Each has the name (local label), "os · Clippy version" (else "Android"), the connection chip (synced, or offline · last seen), Rename (a local label, saved on Enter or blur, Esc reverts; the phone's own name is kept, `sync:rename-device`) and Unpair with a confirm (`sync:unpair-device`). A "Pair your phone" / "Pair another device" tile shows Ctrl+P. | C/settings/Devices.tsx:10-98,28-30; E/sync/sync-service.ts:160-163,420-464; E/settings-extras.ts:48-49 | L M W |
| P11-16 | Unpairing one phone sends it `UNPAIR`, closes its sessions and deletes its row. The server stops when no phones are left. | E/sync/sync-service.ts:150-158 | L M W |
| P11-17 | An `UNPAIR` sent by the phone deletes its row. | E/sync/sync-service.ts:389-400 | L M W |
| P11-18 | The connection state is unpaired, connecting, connected or disconnected (`pair:state`, `evt:conn-state`). The footer chip reads "synced with <phone> · Ns ago", "<phone> offline · last seen …", "Connecting to <phone>…" or "No device paired · Pair phone →". The last-sync time is the last envelope in either direction; the panel re-polls every 5 s while connected. | E/sync/sync-service.ts:56-73,233-245; C/Conn.tsx:7-44; R/App.tsx:103-108,134-147,506-514 | L M W |
| P11-19 | "Send to <phone>" from the submenu: a text-shaped clip goes as a targeted `CLIP_NEW` with its full content inline, at any size; an image or file as a file transfer (P12-08). If that phone is offline it is queued in the outbox and the toast says "Queued for <phone>" (`sync:send-clip-device`). | E/sync/sync-service.ts:466-502; R/App.tsx:697-711; E/ipc.ts:271-273 | L M W |
| P11-20 | The outbox keeps a FIFO per phone and drains it on reconnect, stopping at the first error and recording attempts and `last_error`. Entries older than 24 h are purged at every launch. | E/sync/outbox.ts:17-90; E/sync/sync-service.ts:504-518; E/main.ts:390-391 | L M W |
| P11-21 | Theme push: the resolved theme and accent go to the phones as `core/THEME` every time settings load or save (`theme:sync`). | R/lib/store.ts:94-117; E/sync/sync-service.ts:520-524; E/ipc.ts:309 | L M W |
| P11-22 | Never synced: 2FA codes; images and files, unless sent on purpose; anything not captured (incognito, excluded apps, sensitive copies); the content of text clips over 4096 B by auto-sync or backfill ("Send to <phone>" sends it in full, P11-19). | E/sync/plugins/clipboard-plugin.ts:20-34,46-48; E/sync/sync-service.ts:490-498; E/codes.ts:21-24 | L M W |
| P11-23 | Envelope: `{type, id (uuid4), ts, plugin: core/clipboard/file_transfer, payload, from?}`. Types: HELLO, ACK, CLIP_NEW, SYNC_REQUEST, UNPAIR, FILE_*. `CLIP_REQUEST` and `CLIP_LIST` are defined and never handled (dead). | E/sync/protocol.ts:11-44; E/sync/plugins/clipboard-plugin.ts:91 | L M W |
| P11-24 | The desktop's own ed25519 identity and `clippy-desktop-<hex>` id are made on first launch and stored in `device_identity`. They are dead: pairing and HELLO never use them. Keep the table. | E/device-identity.ts:4-56; E/main.ts:387-389 | L M W |
| P11-25 | `pair:unpair` (unpair every phone) exists but nothing in the UI calls it (dead). | E/sync/sync-service.ts:165-169; E/ipc.ts:268 | L M W |

## Part 12: File transfer

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| P12-01 | Send an image or file to the phone with Ctrl+S (Ctrl+Shift+S too), the quick bar, the context menu or Spotlight's Send (`sync:send-clip`). It works only when connected and the clip is an image or file. Toasts: "No device connected", "Send-to-phone is for images/files (text auto-syncs already)", "Sending to <phone>…", "Sent to <phone>" or "Send failed". | R/App.tsx:328-346,446-449,693-696,728; E/sync/sync-service.ts:414-418; E/ipc.ts:270 | L M W |
| P12-02 | The protocol: FILE_OFFER (transfer id, name `clip-<id>.<ext>`, mime, kind, size, SHA-256, chunk count, chunk size) → FILE_ACCEPT (start chunk) → FILE_CHUNK (32 KB of base64 each) → FILE_DONE. FILE_CANCEL works in either direction. | E/sync/plugins/file-transfer-plugin.ts:57-177; E/sync/protocol.ts:38-52 | L M W |
| P12-03 | The size cap is 10 MB both ways. An oversize send throws; an oversize incoming offer is answered with FILE_CANCEL `too_large`. ⚠ quirk: the File empty state says "up to 100 MB". | E/sync/protocol.ts:49-52; E/sync/plugins/file-transfer-plugin.ts:74-76,123-128; C/PanelLayout.tsx:92 | L M W |
| P12-04 | Receiving: the chunks are joined and the size and SHA-256 checked. The file is stored as an image or file clip named as in the offer, with the source "from phone". Content already in history is bumped to the top, and the panel refreshes. ⚠ quirk: receiving ignores "Accept clips from phone" and incognito, and stores no thumbnail. | E/sync/plugins/file-transfer-plugin.ts:119-147,179-224; E/sync/sync-service.ts:409-411 | L M W |
| P12-05 | A progress banner in the bottom-right holds up to 4 transfers (`evt:transfer-progress`). Each shows "Sending X to <phone>" or "Receiving X from <phone>", bytes / total, speed, ETA, a bar and Cancel (Esc). When done it reads "Sent to" or "Received from" with the size, and goes after 1.5 s. | C/TransferBanner.tsx:8-47; R/App.tsx:148-159,767 | L M W |
| P12-06 | Esc (the first running transfer) or Cancel stops a transfer in either direction and sends FILE_CANCEL (`sync:cancel-transfer`). | E/sync/plugins/file-transfer-plugin.ts:101-109; E/ipc.ts:111; R/App.tsx:416-417 | L M W |
| P12-07 | The banner's failed state ("Couldn't send / receive") is dead: main never sends `failed`. | C/TransferBanner.tsx:23-25; E/ipc-types.ts:188 | L M W |
| P12-08 | ⚠ quirk: sending an image or file goes to every connected phone, even from "Send to <phone>". | E/sync/sync-service.ts:499-501; E/sync/plugins/file-transfer-plugin.ts:93 | L M W |
| P12-09 | Toasts stack above the transfer banners. | R/App.tsx:762-766 | L M W |

## Part 13: Tray and GNOME top-bar icon

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| P13-01 | The GNOME top-bar shows the Clippy icon (`clippy-symbolic.png`). A left click toggles the panel; ⚠ verify: the menu opens on the other buttons. | X/extension.js:43-53,81-88 | L |
| P13-02 | The menu has Toggle Clippy panel, Paste last clip, Toggle incognito, a status row, and Quit Clippy. The status row reads "Status: connected", "Clippy not running" or "unavailable"; it is polled every 5 s and means only that Clippy owns its bus name. Quit is greyed out while Clippy isn't running. | X/extension.js:55-79,90-92,123-145 | L |
| P13-03 | When Clippy isn't running, Toggle (`ServiceUnknown`) launches `clippy.desktop`. | X/extension.js:108-116 | L |
| P13-04 | Focus tracking: on every focus-app change (deduplicated) the extension pushes the app id, minus `.desktop`, through `SetFocusedApp`. Clippy trusts it for 5 s. It also remembers the last non-Clippy app (ids matching `/clippy/i` are ignored) for "Pasted into". | X/extension.js:156-188; lin/focused-app.ts:8-16; E/main.ts:40-43,594 | L |
| P13-05 | Every change of `CLIPBOARD` owner sends `ClipboardChanged` (drives P01-02 and P01-04). | X/extension.js:190-213 | L |
| P13-06 | `ScreenShareWatcher` follows Mutter's remote-access controller handles and sends `SetScreenSharing(bool)` (P06-12). | X/extension.js:215-245 | L |
| P13-07 | The extension exports `io.clippy.Shell` at `/io/clippy/Shell`. `PasteChord(b)` presses Ctrl(+Shift)+V on a Clutter virtual keyboard, with no portal prompt. `PointerMonitor()` returns `(x, y, w, h)` of the monitor under the pointer, or an error. | X/extension.js:22-41,247-310 | L |
| P13-08 | Clippy exports `io.clippy.App` at `/io/clippy/App` with: TogglePanel, Show, Hide, PasteLast, ToggleIncognito, SetFocusedApp(s), PickColor, ClipboardChanged, SetScreenSharing(b), OpenCodes, and Quit (replies, then quits 50 ms later). The contract must not change (spec §5.1). Show and Hide have no caller in the extension. | lin/dbus-app.ts:7-79; E/main.ts:588-603 | L |
| P13-09 | Extension metadata: uuid `clippy@io.clippy`, shell versions 47–50, version-name 0.4.2. Disabling it tears down every watcher and service. | X/metadata.json; X/extension.js:312-333 | L |
| P13-10 | Extension auto-install, on GNOME only: if any shipped file differs (by content, not version), the bundled extension is copied to `~/.local/share/gnome-shell/extensions/clippy@io.clippy`. It is then enabled live over `org.gnome.Shell.Extensions`. Notifications: "Enable the Clippy GNOME extension" if enabling fails, and "Log out and back in to finish updating Clippy" after an update. | lin/gnome-extension.ts:8-146; E/main.ts:582-603 | L |
| P13-11 | macOS and Windows have a tray icon (`tray.png`, tooltip "Clippy"). Its menu has Show panel, Hide panel and Quit Clippy; a click toggles the panel. | E/main.ts:258-281,506 | M W |
| P13-12 | Linux has no Electron tray; the extension's icon is the app's presence (PN-06). | E/main.ts:502-506 | L |

## Part 14: Housekeeping

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| P14-01 | "Launch at login" is on by default. On Linux it writes `~/.config/autostart/clippy.desktop` with Exec `<electron> <app> --no-sandbox --disable-gpu-sandbox --ozone-platform-hint=x11 --hidden`. The file is rewritten at every launch while the setting is on and removed when it is off. | lin/autostart.ts:6-45; E/main.ts:460-462,497; C/settings/General.tsx:35-36 | L |
| P14-02 | `--hidden` starts Clippy without showing the panel. A second launch with `--hidden` does nothing. | E/main.ts:377-380,501 | L M W |
| P14-03 | Update check: About → "Check now" asks GitHub's `releases/latest` (`app:check-update`), with a 5 s timeout and a semver compare that knows pre-releases. The result is cached in the settings row `update_info`. Statuses: "Not checked yet", "Checking…", "Couldn't check · <error>", "Clippy X is available →" (opens the release page), "Up to date · checked Ns ago". | E/app-info.ts:7,50-83; E/settings-extras.ts:22-31,73-74; C/settings/About.tsx:22-50 | L M W |
| P14-04 | "Check daily" (off by default) checks 30 s after launch and every 6 h, but only when the last check is more than 24 h old. | E/settings-extras.ts:76-83; E/main.ts:413-415; C/settings/About.tsx:50 | L M W |
| P14-05 | ⚠ quirk: the update check doesn't confirm that the release has a build for this OS. Spec §9 requires that. | E/app-info.ts:68-83 | L M W |
| P14-06 | Crash reports go to Sentry from main and renderer, on by default. The DSN is embedded (`SENTRY_DSN` overrides it); the release is `clippy@<version>` and the environment production or development. `beforeSend` drops every event while reporting is off, so the switch applies live. | E/sentry.ts:1-27; R/sentry.ts:1-8; E/main.ts:26-28,385,466; C/settings/General.tsx:23-24 | L M W |
| P14-07 | ⚠ quirk: `error_reporting` is saved but never read back (no case in `applySetting`). After a restart reporting is on again and the switch shows on. Spec part 14 says a choice already made must be kept, so the rewrite must read the stored row. | E/ipc.ts:246,336-365; E/main.ts:384-385 | L M W |
| P14-08 | The shortcuts sheet: `?` (in the list or settings) opens an overlay grouped Clips, Select, Codes, Panel and Global. Global chords come from settings; pick-colour and codes rows appear only when bound. Esc, `?` or a click outside closes it. | C/ShortcutsSheet.tsx:8-54; R/App.tsx:372-373,761 | L M W |
| P14-09 | Footer key hints follow the mode: list, multi-select, codes (Next code only for HOTP), edit, settings, colour, pair, import, manage, add. Vertical docking keeps 2. → §6 drops the 7-keycap footer. | R/App.tsx:494-505,797; C/Hints.tsx:1-25 | L M W |
| P14-10 | Onboarding empty state: "Your clipboard history starts here — Copy anything — text, links, images, files — and it shows up here. Summon Clippy any time with <panel hotkey>", plus "Pair your phone" while unpaired. | C/PanelLayout.tsx:65-73 | L M W |
| P14-11 | Other empty states: no matches (Clear search, and "Search codes" when codes exist), no favourites, and one per type (7). ⚠ quirk: the favourites hint says "Press Ctrl S", which is Send; F favourites. | C/PanelLayout.tsx:48-64,85-93; C/EmptyState.tsx:5-27 | L M W |
| P14-12 | About shows: the version and update status. Build: commit, runtime, shell-extension version and GNOME version (Linux), platform. Data: history count and DB size including the WAL, codes count and backend, data dir shown with `~`, and the phone app's version against the latest release. Links: source, release notes, report a bug. License GPL-3.0 (`app:info`). | C/settings/About.tsx:12-91; E/settings-extras.ts:51-71; E/app-info.ts:9-48 | L M W |
| P14-13 | The footer's "No device paired · Pair phone →" and the pairing steps (P11-01) are the other first-run hints. | C/Conn.tsx:25-30 | L M W |

---

## Not covered by the 14 parts

These behaviours fit none of the 14 parts. They are the likeliest to be dropped.

### App lifecycle

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| PX-01 | Single instance: a second launch exits and the running Clippy shows its panel (unless `--hidden`), so two pollers and servers never share the DB and port. | E/main.ts:371-380 | L M W |
| PX-02 | Closing the window doesn't quit; Clippy quits from the tray, the top-bar menu or D-Bus `Quit`. Global shortcuts are released on quit. | E/main.ts:602,607-613 | L M W |
| PX-03 | The desktop-file id `clippy.desktop` is relied on: the toggle shortcut runs `gtk-launch clippy` and the extension calls `lookup_app('clippy.desktop')`. The Flutter package must keep it. | lin/gnome-shortcut.ts:85-88; X/extension.js:114 | L |
| PX-04 | `panel:toggle` exists but the UI never calls it (dead). The UI uses `panel:hide` and `panel:show`. | E/ipc.ts:262-264; E/preload.ts:21-23 | L M W |

### Global hotkey management

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| PX-05 | Default hotkeys apply only when no settings row exists yet. Linux: Ctrl+Alt+Shift+V / Ctrl+Alt+V / Ctrl+Shift+I. macOS: Cmd+Shift+V / Cmd+Alt+V / Cmd+Shift+I. Windows: Ctrl+Shift+V / Ctrl+Alt+V / Ctrl+Shift+I. Pick colour and codes are unset everywhere. ⚠ quirk: Ctrl+Shift+I is on the spec's avoid list (§10). | E/main.ts:60-70; lin/index.ts:27-31; mac/index.ts:19-24; win/index.ts:28-33; E/ipc-types.ts:68-72 | L M W |
| PX-06 | Settings → Hotkeys has five rows: Open panel, Quick-paste last clip, Toggle incognito, Pick color from screen, Open 2FA codes. Rebind (or Set) captures the next chord; it needs a modifier unless it's an F-key, and Esc cancels. Bindings show as keycaps or "Not set". | C/settings/Hotkeys.tsx:9-47; C/settings/HotkeyField.tsx:11-63 | L M W |
| PX-07 | ⚠ quirk: an optional hotkey can't be cleared once set; there is no Unset button. | C/settings/HotkeyField.tsx:59 | L M W |
| PX-08 | Warnings: "Also bound to another Clippy action" for duplicates, and "Conflicts with <owner>" (`hotkey:conflict`). On Linux the conflict check scans the wm, shell, mutter and media-keys schemas and other custom shortcuts. | C/settings/Hotkeys.tsx:21-31,37; lin/gnome-shortcut.ts:195-242 | L |
| PX-09 | A hotkey change applies immediately: the Electron global shortcuts are re-registered and the GNOME custom keybindings rewritten. | E/main.ts:456-459,560-580 | L M W |
| PX-10 | Linux GNOME custom keybindings live at `…/custom-keybindings/clippy-<action>/` for toggle, paste-last, toggle-incognito, pick-color and codes. Each is named "Clippy: <action>" in GNOME Settings and runs `gdbus call … io.clippy.App.<Method>`. Toggle adds `\|\| gtk-launch clippy`. Chords are converted to GNOME syntax. | lin/gnome-shortcut.ts:6-98 | L |
| PX-11 | An empty optional chord removes its GNOME binding. | lin/gnome-shortcut.ts:100-125,178-184 | L |
| PX-12 | Old Clippy keybinding paths are purged. Clippy's bindings are then blanked and restored 500 ms later, so gsd-media-keys grabs them again. | lin/gnome-shortcut.ts:127-176 | L |
| PX-13 | ⚠ quirk: on Linux every chord is registered twice, through Electron `globalShortcut` and through GNOME custom keybindings. | E/main.ts:562-579 | L |

### Custom per-type actions

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| PX-14 | Settings → Actions lists actions per type (Text, Link, Code, Color, Image, File). Links have the built-in "Open in browser", seeded as row 1, which can't be removed. Add an action with a label and command; remove custom ones (`action:list`, `action:add`, `action:remove`). | C/settings/Actions.tsx:9-98; E/ipc.ts:289-305; E/db.ts:143-144 | L M W |
| PX-15 | Actions sit at the top of a clip's right-click menu (`action:run`). The clip content goes as the last argument, with no shell and a 5 s timeout. Success hides the panel; failure toasts "Action failed: …". | E/ipc.ts:311-333; R/App.tsx:722-726; C/ClipCard.tsx:112-134 | L M W |
| PX-16 | ⚠ quirk: `open_url` uses `xdg-open`, which exists only on Linux. Image and file content reaches a command as text. Emoji has no action list. The 1–9 keycaps in Settings → Actions have no handler. | E/ipc.ts:316-325; C/settings/Actions.tsx:9,52 | L M W |

### Keyboard and mouse map not listed above

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| PX-17 | Ctrl+, or the gear toggles Settings; Ctrl+P opens Pair. | R/App.tsx:374-375,602-607 | L M W |
| PX-18 | Any printable key focuses the search box and the character lands there; `/` focuses it without typing. → §10 focuses search on open. | R/App.tsx:468-474 | L M W |
| PX-19 | ⚠ quirk: while focus is in the search box, list keys (Enter, arrows, Esc, Del…) are ignored, so Enter in the search box doesn't paste. | R/App.tsx:411 | L M W |
| PX-20 | O on a non-link clip focuses the search box. | R/App.tsx:461-464 | L M W |
| PX-21 | Esc works in order: first it clears the multi-selection, then cancels a running transfer, then hides the panel. In a sub-view Esc goes back. | R/App.tsx:366-418 | L M W |
| PX-22 | In Settings, ↑/↓ change section when focus isn't in a form control. | C/SettingsView.tsx:35-47 | L M W |

### Settings view

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| PX-23 | The sections are General, Hotkeys, Exclusions, Layout, Devices, Actions, Two-factor codes, About. The open section is remembered; with vertical docking the nav wraps along the top. | C/SettingsView.tsx:13-72; R/App.tsx:69,804-806 | L M W |
| PX-24 | Saving writes every key in one transaction (`settings:save`; `settings:load` reads them). Main then applies hotkeys, autostart, re-anchor, sound, notifications, crash reporting and the link-preview backfill. | E/ipc.ts:223-260; E/main.ts:456-468 | L M W |

### Feedback and diagnostics

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| PX-25 | Toasts sit in the bottom-right for 2.4 s, toned ok or warn. Messages include: merged, sent, queued, deleted · kept, not a web link, picked, copied, cleared, action failed, paste or copy failed. | R/App.tsx:347-351,762-766; C/Toast.tsx:5-36 | L M W |
| PX-26 | Logs go to `<userData>/clippy/`. `dbus.log` holds D-Bus calls, each panel re-anchor with its geometry and reason, and GNOME shortcut edits. `hotkeys.log` holds registration and firing. `sync.log` holds transport, mDNS and service events. | lin/dbus-app.ts:11-19; E/main.ts:171-176,537-544; E/sync/transport.ts:9-17; E/sync/discovery.ts:6-13 | L M W |
| PX-27 | Dev only: in a plain browser without the preload, a mock API renders the panel (`?theme=&accent=&layout=`). It is not a user feature. | R/main.tsx:19-24; R/dev/mockClippy.ts:1-10 | dev |

### Data and storage (the rewrite must open these DBs in place)

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| PX-28 | The DB is `<userData>/clippy/clippy.db`; on Linux that is `~/.config/clippy/clippy/clippy.db` (path per spec §5.2). WAL journal, foreign keys on. The schema is `CREATE … IF NOT EXISTS`, so a 0.3.1 DB upgrades in place. | E/db.ts:8-10,160-165,211-214 | L M W |
| PX-29 | Table `clips`: id, content_type CHECK (text, image, link, code, color, emoji, file), content BLOB, mime, content_hash UNIQUE, preview, source_app, is_favorite, is_pinned, created_at. Indexes on created_at and on pin/fav/created. Migrations add source_device_id and source_device_name. | E/db.ts:12-28,196-200 | L M W |
| PX-30 | `clips_fts` is an FTS5 index over `preview`, kept in step by insert, delete and update triggers. | E/db.ts:62-74 | L M W |
| PX-31 | `clip_thumbnails` (full PNG bytes); `clip_representations` (dead, never written); `link_previews` (title, description, favicon_png, og_image, fetched_at, status). | E/db.ts:30-40,52-60 | L M W |
| PX-32 | `clip_actions` (content_type, label, kind open_url or run_command, params_json `{command, args}`, is_default, sort_order), seeded with row 1. | E/db.ts:42-50,143-144 | L M W |
| PX-33 | `settings` (key/value text): every key in PX-37 to PX-62, plus `update_info` (JSON) and `migr_excl_authenticators`. `excluded_apps` (app_id), seeded. | E/db.ts:76-83,140-141 | L M W |
| PX-34 | `paired_devices`: device_id, name, pubkey, psk, paired_at. Migrations add last_seen, auto_sync_outgoing, device_kind, primary_device, is_revoked, dnd_window, local_label, device_os, app_version. The app never writes auto_sync_outgoing, device_kind, primary_device, is_revoked or dnd_window (schema only). | E/db.ts:85-91,175-194 | L M W |
| PX-35 | `device_identity` (one row, `k='self'`: device_id, public_key, private_key, created_at) and `outbox` (target_device_id, kind, clip_id ON DELETE SET NULL, payload_blob, meta_json, created_at, attempts, last_error). | E/db.ts:93-117 | L M W |
| PX-36 | `otp_codes`: issuer, account, kind (totp, hotp, steam), algorithm, digits, period, counter, secret_enc (a `safeStorage` blob, spec §5.2), secret_fp, pinned, position, tags_json, note, created_at, last_used_at. Column migrations run at every open and are idempotent (`PRAGMA table_info`). | E/db.ts:119-138,167-209 | L M W |

### Settings keys (every key in `Settings` / `DEFAULT_SETTINGS`)

Numbers are parsed with `parseInt(v) || default`, so a stored 0 can't survive. Booleans are the text `'true'` or anything else.

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| PX-37 | `theme` (DB `theme`) defaults to `auto`; also dark, light, oled. Applies live. | E/ipc-types.ts:27,63; E/ipc.ts:228 | L M W |
| PX-38 | `layout` (`layout`) defaults to `cards`; also spotlight, sectioned, mosaic. Applies live. | E/ipc-types.ts:28,64 | L M W |
| PX-39 | `density` (`density`) defaults to `comfortable`; also compact, spacious. Applies live. | E/ipc-types.ts:29,65 | L M W |
| PX-40 | `accent` (`accent`) defaults to `#E95678`. Applies live and is pushed to the phone. | E/ipc-types.ts:30,66 | L M W |
| PX-41 | `panelPosition` (`panel_position`) defaults to `bottom`; also top, left, right. Re-anchors live. | E/ipc-types.ts:31,67; E/main.ts:463 | L M W |
| PX-42 | `hotkeyPanel` (`hotkey_panel`) defaults per OS (PX-05). Applies live. | E/ipc-types.ts:32,68 | L M W |
| PX-43 | `hotkeyPasteLast` (`hotkey_paste_last`) defaults per OS. Applies live. | E/ipc-types.ts:33,69 | L M W |
| PX-44 | `hotkeyIncognito` (`hotkey_incognito`) defaults to Ctrl+Shift+I (Cmd on macOS). Applies live. | E/ipc-types.ts:34,70 | L M W |
| PX-45 | `hotkeyPickColor` (`hotkey_pick_color`) defaults to `''` (unbound). Applies live. | E/ipc-types.ts:35-36,71 | L M W |
| PX-46 | `hotkeyCodes` (`hotkey_codes`) defaults to `''` (unbound). Applies live. | E/ipc-types.ts:37-38,72 | L M W |
| PX-47 | `historySize` (`history_size`) defaults to 500 (UI: 50–10 000). Takes effect at the next capture. | E/ipc-types.ts:39,73; E/main.ts:512 | L M W |
| PX-48 | `pollingMs` (`polling_ms`) defaults to 300. ⚠ hidden: no UI, read once at startup. | E/ipc-types.ts:40,74; E/main.ts:530 | L M W |
| PX-49 | `soundOnCopy` (`sound_on_copy`) defaults to true. Applies live. | E/ipc-types.ts:41,75 | L M W |
| PX-50 | `notificationsOnCopy` (`notifications_on_copy`) defaults to false. Applies live. | E/ipc-types.ts:42,76 | L M W |
| PX-51 | `linkPreviewsEnabled` (`link_previews_enabled`) defaults to false. Read at every fetch. | E/ipc-types.ts:43,77; E/main.ts:419 | L M W |
| PX-52 | `autoSyncOutgoing` (`auto_sync_outgoing`) defaults to true. Read for every message. | E/ipc-types.ts:44,78; E/main.ts:431 | L M W |
| PX-53 | `autoSyncIncoming` (`auto_sync_incoming`) defaults to true. Read for every message. | E/ipc-types.ts:45,79; E/main.ts:432 | L M W |
| PX-54 | `incognitoAutoDisableSecs` (`incognito_auto_disable_secs`) defaults to 300 (UI: 60–3600). ⚠ read once at startup. | E/ipc-types.ts:46,80; E/main.ts:423 | L M W |
| PX-55 | `autostart` (`autostart`) defaults to true. Installs or removes the entry live, and re-installs it at every launch while on. | E/ipc-types.ts:47,81; E/main.ts:460-462,497 | L M W |
| PX-56 | `windowTransparent` (`window_transparent`) defaults to true. ⚠ applies when the window is created (restart). | E/ipc-types.ts:48,82; E/main.ts:143 | L M W |
| PX-57 | `errorReporting` (`error_reporting`) defaults to true. ⚠ written, never read back (P14-07). | E/ipc-types.ts:49,83; E/ipc.ts:246 | L M W |
| PX-58 | `codesClearClipboard` (`codes_clear_clipboard`) defaults to true. Read at every paste or copy. | E/ipc-types.ts:50-51,84; E/main.ts:233 | L M W |
| PX-59 | `codesMask` (`codes_mask`) defaults to false. Applies live. | E/ipc-types.ts:52-53,85 | L M W |
| PX-60 | `codesShowNext` (`codes_show_next`) defaults to true. Applies live. | E/ipc-types.ts:54-55,86 | L M W |
| PX-61 | `skipSensitive` (`skip_sensitive`) defaults to true. Read at every poll tick. | E/ipc-types.ts:56-57,87; E/main.ts:532 | L M W |
| PX-62 | `autoUpdateCheck` (`auto_update_check`) defaults to false. Read at every scheduled check. | E/ipc-types.ts:58-59,88; E/settings-extras.ts:79 | L M W |
| PX-63 | Hidden row `update_info`: the last update-check result as JSON (P14-03). | E/settings-extras.ts:23-31 | L M W |
| PX-64 | Hidden row `migr_excl_authenticators`: the one-time exclusion migration has run (P06-09). | E/db.ts:204-208 | L M W |

### UI primitives

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| PX-65 | Shared UI primitives that the rows above rely on: Badge (type pill, Monogram), Btn (with keycap), FilterChip, IconBtn (tooltip, warn and active states), Kbd/Keys, Mark/Spin, Switch, Tile/SetTitle, and Select/Seg/TextInput. → §6 restyles them. | C/Badge.tsx:3-29; C/Btn.tsx:7; C/FilterChip.tsx:3-24; C/IconBtn.tsx:5; C/Kbd.tsx:3-13; C/Mark.tsx:1-20; C/Switch.tsx:3; C/settings/Tile.tsx:5-55; C/settings/controls.tsx:5-47 | L M W |

---

## Platform notes

### Linux without the GNOME extension (Ubuntu 22.04/24.04, KDE, first session after an extension update)

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| PN-01 | Pasting without the extension tries `wtype`, then `xdotool key --clearmodifiers`, then `ydotool` (each prompts for the RemoteDesktop portal on GNOME Wayland). If none works, the clipboard is still set and the user presses Ctrl+V. | lin/paste.ts:42-48,79-106 | L |
| PN-02 | The focused app without the extension comes from `xdotool getactivewindow getwindowname` (200 ms timeout). That is a window title, and only X11/XWayland windows report one. | lin/focused-app.ts:3-27 | L |
| PN-03 | Images are re-checked every 5 s until the first `ClipboardChanged` arrives. | E/main.ts:527-533; E/clipboard-poll.ts:30-35,100-102 | L |
| PN-04 | The monitor without the extension comes from Electron's cursor point (stale over Wayland windows), then the primary display. | E/main.ts:82-106; E/panel-geometry.ts:76-80 | L |
| PN-05 | Hotkeys without the extension: GNOME custom keybindings still work (gsd runs them, not the extension), plus Electron `globalShortcut`. Off GNOME, the `gsettings` writes fail silently and only `globalShortcut` is left. | E/main.ts:546-579; lin/gnome-shortcut.ts:43-45,94-97 | L |
| PN-06 | ⚠ quirk: without the extension, Linux has no top-bar icon, no tray and no way to quit from the UI. | E/main.ts:502-506 | L |
| PN-07 | Without the extension there is no screen-share detection, so 2FA codes are never auto-masked. | E/main.ts:45,597-600 | L |
| PN-08 | The extension is installed only when `XDG_CURRENT_DESKTOP` contains GNOME. After an extension update the old code runs until the user logs out and back in, and a notification says so. | lin/gnome-extension.ts:101-113 | L |
| PN-09 | The toggle shortcut starts Clippy if it isn't running (`gtk-launch clippy`). | lin/gnome-shortcut.ts:85-88 | L |
| PN-10 | The colour picker needs only an XDG desktop portal with `Screenshot.PickColor`, not the extension. | lin/color-picker.ts:4-7,20-54 | L |
| PN-11 | Password-app detection scans `/usr/share/applications`, `/usr/local/share/applications`, system and user flatpak exports, snap, and `~/.local/share/applications`. | lin/password-apps.ts:12-19 | L |
| PN-12 | Linux runs under XWayland: the autostart entry passes `--ozone-platform-hint=x11` and the dev scripts set `ELECTRON_OZONE_PLATFORM_HINT=x11`. | lin/autostart.ts:21-28; pkg:14-16 | L |
| PN-13 | Packaging: a `.deb` (electron-builder) named `clippy`, Utility category, `--no-sandbox`, with the extension bundled as `resources/gnome-extension`. | pkg:67-94 | L |
| PN-14 | Accepted keyring backends: `gnome_libsecret`, `kwallet`/`kwallet5`/`kwallet6`. `basic_text` is refused (P09-24). | E/codes.ts:47-53; C/settings/CodesSettings.tsx:12-14 | L |
| PN-15 | The D-Bus client connects through Node `net` sockets, not `usocket`. This is Electron-specific and not needed in Flutter. | lin/session-bus.ts:3-35 | L |

### macOS only (stays on Electron per spec §3)

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| PN-16 | Paste: `osascript` makes System Events press Cmd+V (Shift for terminals), which needs Accessibility / Apple Events permission. The previous clipboard (HTML or text) is restored after 300 ms. Text only. | mac/paste.ts:7-65; pkg:109-112 | M |
| PN-17 | The focused app is the frontmost process name from `osascript`, cached for 250 ms. | mac/focused-app.ts:3-30 | M |
| PN-18 | The sound is `afplay Glass.aiff`, falling back to the bundled ogg. | mac/sound.ts:5-33 | M |
| PN-19 | Autostart is a login item (LaunchAgent) with `openAsHidden` and `--hidden`. | mac/autostart.ts:3-23 | M |
| PN-20 | Menu-bar-only app (`LSUIElement`, no Dock icon), shipped as a universal DMG with hardened runtime. | pkg:95-113 | M |

### Windows only (Electron until 0.6)

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| PN-21 | Paste: PowerShell `SendKeys` `^v` or `^+v`, with the clipboard restored after 300 ms. UAC-elevated windows don't receive it. Text only. | win/paste.ts:7-67 | W |
| PN-22 | The focused app is the foreground *window title*, from PowerShell `GetForegroundWindow`, cached for 1 s. | win/focused-app.ts:3-54 | W |
| PN-23 | The sound is PowerShell `SystemSounds.Asterisk`, falling back to `SoundPlayer` with the bundled ogg. ⚠ quirk: `SoundPlayer` can't play ogg. | win/sound.ts:5-48 | W |
| PN-24 | Autostart is the HKCU Run key with `--hidden`. | win/autostart.ts:3-20 | W |
| PN-25 | Installer: NSIS, per-user, with a choice of install folder and desktop and Start-menu shortcuts. | pkg:114-137 | W |

### macOS and Windows

| ID | Behaviour | Electron ref | OS |
|---|---|---|---|
| PN-26 | The image is read on every poll tick (`imageRecheckMs` 0), with no change signal. | E/main.ts:527-533 | M W |
| PN-27 | Missing on both: the colour picker (returns null), password-app detection, the hotkey-conflict check, screen-share detection, D-Bus and the extension. Skip-sensitive in practice too, since the KDE hint target doesn't exist there. | mac/index.ts:37-63; win/index.ts:46-72 | M W |
| PN-28 | 2FA secrets use the macOS Keychain or Windows DPAPI, through `safeStorage` (spec §5.2 for the blob format). | E/codes.ts:47-53 | M W |

---

## Counts

| Section | Rows |
|---|---|
| Part 1: Capture | 20 |
| Part 2: History | 21 |
| Part 3: Panel | 33 |
| Part 4: Pasting | 16 |
| Part 5: Preview and edit | 17 |
| Part 6: Privacy | 12 |
| Part 7: Colour detail | 10 |
| Part 8: Link previews | 9 |
| Part 9: 2FA codes | 40 |
| Part 10: Sound and notifications | 4 |
| Part 11: Pairing and sync | 25 |
| Part 12: File transfer | 9 |
| Part 13: Tray and GNOME top-bar icon | 12 |
| Part 14: Housekeeping | 13 |
| Not covered by the 14 parts | 65 |
| Platform notes | 28 |
| **Total** | **334** |

## M1 evidence (plan 1, 2026-11-06)

Every row the roadmap assigns to M1, ticked with the test or loop that shows the Flutter app does it. Paths are under `desktop_flutter/`; loops run with `tool/it/session.sh`.

- **done:** the Flutter app does what the row says.
- **changed on purpose:** replaced as the spec or plan says (the evidence names the change).
- **hook only:** the setting or hook exists in M1; the behaviour lands in the milestone named.
- **holds by construction:** true now; later milestones must keep it so.

| Row | Status | Evidence |
|---|---|---|
| P01-01 | done | test/capture/watcher_test.dart::a change emits new text once; tool/it/capture.sh: xclip text stored |
| P01-02 | changed on purpose | Images are read only on a change event (native owner-change or ClipboardChanged), never on a timer (spec §5.5 rule 2): tool/it/dbus.sh: the text poll never reads the image; tool/it/clipboard.sh: GTK-owner 9 MB image |
| P01-03 | done | test/capture/watcher_test.dart::an image change emits the image once (same bytes not re-emitted); PNG from native code |
| P01-04 | changed on purpose | No poll mode to switch: ClipboardChanged always forces a read. tool/it/dbus.sh: ClipboardChanged reads the image |
| P01-05 | hook only | ClipboardWatcher(isPaused:) — test/capture/watcher_test.dart::nothing is read while paused; incognito itself → M3 |
| P01-06 | done | test/capture/detect_test.dart::the v0.4.2 detect.ts cases; ::edges that detect.ts also decides |
| P01-07 | done | test/capture/detect_test.dart::the v0.4.2 detect.ts cases |
| P01-08 | done | test/capture/detect_test.dart::the v0.4.2 detect.ts cases (and digits are not emoji) |
| P01-09 | done | test/capture/detect_test.dart::the v0.4.2 detect.ts cases (kitty), ::edges (app ids compare lower-case) |
| P01-10 | done | test/capture/detect_test.dart::the v0.4.2 detect.ts cases; ::edges (single-line hints are text) |
| P01-11 | done | test/capture/detect_test.dart::edges that detect.ts also decides (whitespace-only is text) |
| P01-12 | changed on purpose | Preview is "Image W×H" instead of "Image N bytes" (plan 1, Task 5): test/capture/pipeline_test.dart::image stores full png and the native thumbnail |
| P01-13 | done | CapturedClip has only text and image (lib/capture/watcher.dart); detectText never returns file |
| P01-14 | done | The watcher reads text/plain only and writes no clip_representations (lib/capture/watcher.dart, pipeline.dart) |
| P01-15 | done | test/capture/pipeline_test.dart::text is typed, attributed and announced (source app from FocusedApp) |
| P01-16 | done | test/capture/pipeline_test.dart::long text keeps full content, 280-char preview |
| P01-17 | done | test/capture/pipeline_test.dart::a re-copy is not new and not announced; test/data/clippy_db_test.dart::insertClip dedupes by sha256 of content |
| P01-20 | done | test/capture/pipeline_test.dart::a failed insert skips that copy and capture keeps running (P01-20) |
| P02-13 | done | test/data/clippy_db_test.dart::prune keeps favourites |
| P02-15 | done | test/data/clippy_db_test.dart::pins do not protect from pruning (v0.4.2 P02-15) |
| P02-17 | done | test/capture/pipeline_test.dart::history is pruned after each new clip |
| P02-18 | holds by construction | Only CapturePipeline prunes; phone clips, merges, edits and colour picks arrive in M2/M3/M5 and must keep not pruning |
| P03-01 | done | The existing GNOME shortcut calls io.clippy.App.TogglePanel: tool/it/placement.sh: TogglePanel hides the focused panel / shows it again; default chord in test/data/settings_test.dart; installing bindings → M2 (PX-10) |
| P03-02 | done | tool/it/placement.sh: TogglePanel hides the focused panel; TogglePanel shows it again. Remembering the last app: FocusedApp.lastExternal (test/shell/focused_app_test.dart::clippy ids are not the last external app) |
| P03-03 | done | tool/it/placement.sh: shell / old-shell / no-shell cases; test/panel/geometry_test.dart pickDisplay group |
| P03-04 | done | test/panel/geometry_test.dart panelBounds group; tool/it/placement.sh exact geometries |
| P03-05 | done | Re-measured on every show: tool/it/placement.sh: switch: one 1920 monitor. A live position change from Settings → M2 |
| P03-06 | done | Runner: undecorated, not resizable, never auto-shown; PanelWindow.init: frameless. tool/it/placement.sh: starts hidden with --hidden, and exact geometries (no frame) |
| P03-07 | done | tool/it/placement.sh: blur hides the panel. The dialog exception (PanelWindow.dialogsOpen) is used by the import chooser in M4 |
| P03-32 | done | tool/it/placement.sh: cold start without --hidden opens the panel (shell timeout 1 s in main.dart) |
| P04-01 | done | test/panel/strip_test.dart::Enter pastes the selected clip; test/paste/paste_service_test.dart::pasting hides the panel, writes the clip, then presses the chord |
| P04-04 | done | test/paste/paste_service_test.dart::terminals force the shifted chord, ::a terminal gets Ctrl+Shift+V; tool/it/paste.sh: a terminal gets Ctrl+Shift+V |
| P04-05 | done | test/paste/paste_service_test.dart::images go on the clipboard as their PNG bytes; tool/it/paste.sh: the newest clip is on the clipboard, paste last asks for Ctrl+V |
| P04-06 | done | test/paste/paste_service_test.dart::file clips paste as their bytes decoded as UTF-8 text (v0.4.2 P04-06) |
| P04-07 | done | test/paste/paste_service_test.dart::paste last pastes the newest clip by capture time; test/data/clippy_db_test.dart::newestClipId ignores pins and favourites |
| P04-08 | done | tool/it/paste.sh: paste last asks for Ctrl+V (D-Bus PasteLast; the top-bar menu calls the same method) |
| P06-06 | done | test/capture/pipeline_test.dart::excluded app copies are skipped (excludedApps re-read per capture) |
| P06-09 | done | test/data/clippy_db_test.dart::opens a 0.3.1 database and applies v0.4.2 migrations (first-run and authenticator exclusions) |
| P06-10 | changed on purpose | The shell's last report holds until the next one; xdotool decides only before the first (closes v0.4.2's 5 s privacy hole): test/shell/focused_app_test.dart::the shell's last report holds until the next one |
| P06-11 | done | test/capture/watcher_test.dart::sensitive copies are skipped, ::a sensitive copy stays skipped after the setting flips, ::a password copy racing the hint check is still skipped; tool/it/capture.sh: password-manager copy not stored |
| P13-04 | done | test/shell/app_service_test.dart::calls reach their handlers (SetFocusedApp); test/shell/focused_app_test.dart. The extension side is unchanged |
| P13-05 | done | tool/it/dbus.sh: ClipboardChanged reads the image |
| P13-07 | done | ShellClient.pasteChord → tool/it/paste.sh (fake io.clippy.Shell logs PasteChord false/true). The extension itself is unchanged |
| P13-08 | done | test/shell/app_service_test.dart::exports exactly the v0.4.2 io.clippy.App methods; tool/it/dbus.sh: exports the v0.4.2 methods |
| PX-01 | done | tool/it/dbus.sh: second instance exits 0 and says why; a hidden second launch leaves the panel alone; a plain second launch shows the panel |
| PX-02 | done | tool/it/dbus.sh: Quit exits; test/shell/app_service_test.dart::Quit replies before it quits. The frameless panel has no close button; Esc hides |
| PX-28 | done | tool/it/capture.sh reads $CLIPPY_DB = $XDG_CONFIG_HOME/clippy/clippy/clippy.db, where the app wrote; WAL and foreign keys from schemaV1 |
| PX-29 | done | lib/data/schema.dart is v0.4.2 SCHEMA_V1 verbatim; test/data/clippy_db_test.dart::opens a 0.3.1 database… |
| PX-30 | done | clips_fts and its triggers come with schemaV1 (the bundled SQLite has FTS5: every DB test opens it); search → M2 |
| PX-31 | done | test/data/clippy_db_test.dart::thumbnails and content round-trip; test/panel/strip_test.dart::strip decodes a 2560×1440 legacy thumbnail at card width |
| PX-33 | done | test/data/settings_test.dart (Electron key names); excluded_apps seeded (P06-09) |
| PX-34 | done | test/data/clippy_db_test.dart::opens a 0.3.1 database… (paired_devices migrations); sync → M5 |
| PX-35 | done | Tables come with schemaV1; identity and outbox are used in M5 |
| PX-36 | done | otp_codes is created for 0.3.1 databases (clippy_db_test); codes → M4 |
| PX-37 | hook only | settings_test round-trips the key; themes → M2 |
| PX-38 | hook only | settings_test round-trips the key; layouts → M2 |
| PX-39 | hook only | settings_test round-trips the key; density → M2 |
| PX-40 | hook only | settings_test round-trips the key; accent → M2, phone push → M5 |
| PX-41 | done | settings_test::settings round-trip (panel_position); PanelWindow reads it on every show. Live re-anchor on change → M2 |
| PX-42 | hook only | settings_test (default Ctrl+Alt+Shift+V); applying chords → M2 |
| PX-43 | hook only | settings_test round-trips the key; applying chords → M2 |
| PX-44 | hook only | settings_test round-trips the key; applying chords → M2 |
| PX-45 | hook only | settings_test round-trips the key; applying chords → M2 |
| PX-46 | hook only | settings_test round-trips the key; applying chords → M2 |
| PX-47 | done | settings_test::settings round-trip (history_size), ::bad numbers fall back; the pipeline prunes to it |
| PX-48 | done | settings_test::bad numbers fall back (polling_ms); read once at startup as the watcher text poll |
| PX-49 | hook only | settings_test round-trips the key; sound → M3 |
| PX-50 | hook only | settings_test round-trips the key; notifications → M3 |
| PX-51 | hook only | settings_test round-trips the key; link previews → M3 |
| PX-52 | hook only | settings_test round-trips the key; sync → M5 |
| PX-53 | hook only | settings_test round-trips the key; sync → M5 |
| PX-54 | hook only | settings_test round-trips the key; incognito → M3 |
| PX-55 | hook only | settings_test round-trips the key; autostart → M7 |
| PX-56 | hook only | settings_test round-trips the key; translucency → M2 |
| PX-57 | changed on purpose | test/data/settings_test.dart::the crash-report choice is read back (P14-07): read back now, unlike v0.4.2; crash reports → M7 |
| PX-58 | hook only | settings_test round-trips the key; codes → M4 |
| PX-59 | hook only | settings_test round-trips the key; codes → M4 |
| PX-60 | hook only | settings_test round-trips the key; codes → M4 |
| PX-61 | done | test/capture/watcher_test.dart::a sensitive copy stays skipped after the setting flips (read on every read) |
| PX-62 | hook only | settings_test round-trips the key; update check → M7 |
| PX-63 | holds by construction | update_info rows are left untouched; the update check → M7 |
| PX-64 | done | test/data/clippy_db_test.dart::opens a 0.3.1 database… (the migration sets the marker); ::opening twice is idempotent |
| PN-01 | done | test/paste/paste_service_test.dart::paste falls back to wtype, then xdotool, then ydotool |
| PN-02 | done | test/shell/focused_app_test.dart::xdotool decides only until the shell has reported once (200 ms timeout) |
| PN-03 | changed on purpose | No timed re-check: images come from native owner-change events (spec §5.5 rule 2). tool/it/clipboard.sh: GTK-owner 9 MB image; tool/it/dbus.sh: the text poll never reads the image |
| PN-04 | done | tool/it/placement.sh: old-shell and no-shell: the cursor decides; test/panel/geometry_test.dart::falls back to the primary with no hints |
| PN-12 | done | linux/runner/main.cc gdk_set_allowed_backends("x11"); every loop finds the panel with X11 tools (tool/it/placement.sh) |

Counts: 58 done, 5 changed on purpose, 22 hook only, 2 holds by construction (87 rows).

## M2a evidence (plan 2a, 2026-11-06)

Every row the roadmap assigns to M2a, ticked with the tests or loops that show the Flutter app does it, or does what Panel v2 changed it to (roadmap "Changed on purpose"). Paths are under `desktop_flutter/`. Visual checks: `CLIPPY_SHOTS=1 flutter test test/shots` renders the panel with the system fonts to `build/shots/`, compared by eye with Panel v2's frames; `tool/it/panel.sh` saves a real-window screenshot (`panel-real.png`).

| Row | Status | Evidence |
|---|---|---|
| P01-19 | done | test/panel/panel_model_test.dart::a new clip re-lists and selects the newest, even while hidden; tool/it/panel.sh: a new copy is selected |
| P02-01 | done | test/data/clippy_db_queries_test.dart::queryClips orders pinned, then favourites, then newest; ::queryClips caps at 500 |
| P02-02 | done | test/data/clippy_db_queries_test.dart::search is a prefix match over the preview (the 280-character preview kept) |
| P02-03 | done | test/data/clippy_db_queries_test.dart::search, type and favourites combine; test/panel/panel_model_test.dart::the list re-queries on every query, token and tab change |
| P02-04 | done (⚠ fixed) | test/data/fts_test.dart (5 tests: every word a quoted prefix term); test/data/clippy_db_queries_test.dart::FTS syntax never throws |
| P02-05 | changed on purpose | test/panel/panel_view_test.dart::the token shows "type Link" with an x that removes it; test/panel/keymap_test.dart::the type menu takes arrows and Enter while it is open |
| P02-06 | changed on purpose | test/panel/panel_view_test.dart::tabs All and Favourites switch the list; the selected tab is underlined (Codes in M4) |
| P02-07 | changed on purpose | Tab no longer cycles types; Ctrl+P opens the type menu (test/panel/keymap_test.dart::Ctrl+Shift+P pins; … Ctrl+P the type menu) |
| P02-08 | done | test/panel/keymap_test.dart::Backspace deletes query text; on an empty query it removes the token; test/panel/panel_model_test.dart::removeLastToken … |
| P02-09 | done | test/panel/keymap_test.dart::Alt alone toggles Favourites; Alt with another key does not |
| P02-10 | changed on purpose | test/panel/panel_view_test.dart::the placeholder carries the count |
| P02-11 | done | test/panel/panel_model_test.dart::refresh keeps the selected clip when it's still listed, else selects the first |
| P02-12 | changed on purpose | test/panel/keymap_test.dart::typing searches; Ctrl+S favourites without typing "s"; test/panel/cards_test.dart::the star shows only on favourites |
| P02-14 | changed on purpose | test/panel/panel_view_test.dart::pinned clips lead, followed by the hairline; test/panel/panel_model_test.dart::favourite and pin toggle and re-list |
| P02-16 | changed on purpose | test/data/clippy_db_queries_test.dart::delete refuses pinned and favourite clips unless forced; test/panel/keymap_test.dart::Delete on a pinned clip toasts the warning; Shift+Delete deletes it |
| P02-20 | changed on purpose | test/panel/clip_meta_test.dart::relativeTime reads like the designs |
| P02-21 | done | test/panel/panel_model_test.dart::move wraps at both ends; test/panel/panel_view_test.dart::selecting past the right edge scrolls the minimum distance |
| P03-08 | done | test/panel/panel_model_test.dart::onHidden closes overlays and keeps the query, token, tab, selection, multi-selection and edit draft; test/panel/edit_view_test.dart::the draft survives hide and show; tool/it/panel.sh: the selection survives hide and show |
| P03-10 | changed on purpose | test/panel/strip_layout_test.dart::card widths per type; ::image widths follow the aspect; test/panel/panel_view_test.dart::selecting past the right edge … |
| P03-21 | changed on purpose | test/panel/panel_view_test.dart::no incognito or settings button while their callbacks are null (M3, M2b) |
| P03-22 | changed on purpose | test/panel/panel_view_test.dart::typing in the search field searches; build/shots/panel-b1.png (no box, no ×) |
| P03-23 | changed on purpose | test/panel/edit_view_test.dart::while editing, typing goes to the editor and the search field doesn't take it |
| P03-24 | changed on purpose | test/panel/panel_view_test.dart::the footer shows "Actions Ctrl K · Shortcuts ?" while the stage shows; ::footer actions per type |
| P03-25 | changed on purpose | test/panel/cards_test.dart::the band shows the app name and "time · language"; ::a phone clip …; ::a clip with no app … |
| P03-26 | changed on purpose | test/panel/cards_test.dart::the hover bar has send, favourite, pin, edit and delete …; test/ui/primitives_test.dart::IconBtn shows its tooltip with the key |
| P03-27 | done | test/panel/menus_test.dart::the menu lists the type's actions first, then Favourite, Pin to front, Edit, and Delete …; ::the menu takes arrows, Enter and Esc (Send in M5) |
| P03-28 | done | test/panel/clip_meta_test.dart::codeLanguage guesses as v0.4.2 did |
| P03-29 | done | test/panel/clip_meta_test.dart::friendlyApp names apps the way v0.4.2 did |
| P03-30 | changed on purpose | test/panel/clip_meta_test.dart::appMark gives the known colour and initial; ::an unknown app gets a stable hashed colour; test/ui/oklch_test.dart (Chromium fixtures) |
| P03-31 | done | test/panel/panel_view_test.dart::the vertical wheel scrolls the strip sideways at 2× the delta |
| P03-33 | changed on purpose | lib/panel/panel_model.dart PanelScreen { list, edit }; settings (M2b), colour (M3), codes views (M4), pair (M5) arrive with their milestones |
| P04-02 | done | test/panel/panel_view_test.dart::a click selects and doesn't paste; the stage's Paste button pastes |
| P04-03 | changed on purpose | test/panel/keymap_test.dart::Shift+Enter pastes as plain text; …; test/paste/paste_service_test.dart::plainText pastes text only, never an image; ::shiftedChord forces Ctrl+Shift+V |
| P04-09 | done | test/panel/multi_test.dart::Ctrl+click toggles a clip; Shift+click adds the range from the anchor; a plain click clears |
| P04-10 | changed on purpose | test/panel/multi_test.dart::chosen cards number the order they were chosen in; the stage gives way |
| P04-11 | changed on purpose | test/panel/multi_test.dart::the footer becomes the multi-select bar |
| P04-12 | changed on purpose | test/panel/multi_test.dart::Enter pastes the chosen text-shaped clips joined by newlines in the order chosen …; test/paste/paste_service_test.dart::pasteText hides, writes the text and presses the chord |
| P04-13 | changed on purpose | test/panel/multi_test.dart::Ctrl+M merges, toasts, and selects the new clip …; test/data/clippy_db_queries_test.dart::merge joins text clips … |
| P04-14 | done | test/panel/multi_test.dart::Delete deletes the chosen clips and keeps pinned and favourites; test/data/clippy_db_queries_test.dart::deleteMany … |
| P04-16 | done | test/data/clippy_db_queries_test.dart::pasting an older clip doesn't reorder history |
| P05-01 | done | test/panel/edit_view_test.dart::Ctrl+E opens the editor for text, link, code and emoji |
| P05-02 | done | test/panel/edit_view_test.dart::the editor shows the preview, then the full content; Save waits on "Loading…" … |
| P05-03 | changed on purpose | test/panel/edit_view_test.dart::the meta line and counts read as in X§3.9 |
| P05-04 | done | test/data/clippy_db_queries_test.dart::saveEdited makes a new clip with the same type and mime …; test/panel/edit_view_test.dart::Ctrl+S saves an edited copy … |
| P05-05 | done (⚠ fixed) | test/panel/edit_view_test.dart::Ctrl+Enter saves and pastes the new copy |
| P05-06 | done | test/panel/edit_view_test.dart::Esc and Cancel leave without saving |
| P05-07 | changed on purpose | test/panel/edit_view_test.dart::code and links edit in Ubuntu Sans Mono; short content gets a one-line box (no spell-check on Flutter Linux) |
| P05-08 | done | test/data/clippy_db_queries_test.dart::saveEdited … dedupes (no new-clip callback, so no sound or sync) |
| P05-09 | done | test/panel/edit_view_test.dart::image, file and colour say edit isn't available |
| P05-10 | changed on purpose | test/panel/cards_test.dart::an image card decodes its thumbnail at the card's size …; ::the stage image box is min(aspect × 272, 340) wide |
| P05-11 | changed on purpose | test/panel/cards_test.dart::the link stage shows the domain as its title …; ::text clamps … the link path to 8 (previews in M3) |
| P05-12 | changed on purpose | test/panel/cards_test.dart::text clamps to 9 lines, code to 9 lines with no wrap (monochrome, head word 500) |
| P05-13 | changed on purpose | test/panel/cards_test.dart::a colour card fills with the colour and inks the hex by luminance; ::file and emoji stages draw content |
| P05-14 | done | test/panel/cards_test.dart::a file card shows the glyph, the name and "3.4 MB · JPEG" |
| P05-15 | changed on purpose | test/panel/cards_test.dart::text clamps to 9 lines … |
| P05-16 | done | test/panel/cards_test.dart::an image card … shows a placeholder until then |
| P05-17 | done | test/capture/thumbnail_backfill_test.dart::an image clip with no thumbnail gets one cut from its content; tool/it/panel.sh: both images got thumbnails |
| P14-08 | changed on purpose | test/panel/surfaces_test.dart::? shows the sheet …; ::"Everything else" lists Open Clippy and Paste last …; ::Esc, ? or a click closes the sheet |
| P14-09 | changed on purpose | test/panel/panel_view_test.dart::the footer shows …; test/panel/multi_test.dart::the footer becomes the multi-select bar |
| P14-10 | changed on purpose | test/panel/surfaces_test.dart::an empty history shows "Nothing copied yet" with the user's panel chord (Pair in M5) |
| P14-11 | changed on purpose | test/panel/surfaces_test.dart::no matches …; ::an empty Favourites tab …; ::an empty type token … |
| PX-15 | done | test/panel/menus_test.dart::choosing an action runs it; success hides the panel; failure toasts "Action failed: …"; test/actions/run_action_test.dart (no shell, 5 s) |
| PX-16 | done | test/actions/run_action_test.dart::open_url calls xdg-open with the URL; test/panel/menus_test.dart::an emoji clip has no type group |
| PX-18 | changed on purpose | test/panel/keymap_test.dart::typing searches; …; test/panel/panel_view_test.dart::typing in the search field searches |
| PX-19 | changed on purpose | test/panel/keymap_test.dart::arrows move the selection while the caret stays in the search field |
| PX-20 | changed on purpose | test/panel/keymap_test.dart::Ctrl+O on a link opens it; on text it does nothing; test/actions/open_clip_test.dart |
| PX-21 | changed on purpose | test/panel/keymap_test.dart::Esc clears the query, then hides; test/panel/multi_test.dart::Esc clears the multi-selection first |
| PX-25 | done | test/panel/surfaces_test.dart::a toast shows bottom-right in its tone until its time is up; test/panel/panel_model_test.dart::a toast clears itself after its time … |
| PX-32 | done | test/data/clippy_db_queries_test.dart::actionsFor(link) returns the seeded "Open in browser" |
| PX-65 | changed on purpose | test/ui/primitives_test.dart (IconBtn tooltip, FocusRing, KeyHint); test/ui/glyphs_test.dart |

Counts: 32 done, 38 changed on purpose (70 rows). P04-15 moved to M5 and PX-17 to M2b (roadmap).

## M2b evidence (plan 2b, 2026-11-06)

Every row the roadmap assigns to M2b, ticked with the tests or loops that show the Flutter app does it, or does what Panel v2 and plan 2b changed it to (roadmap "Changed on purpose"). Paths are under `desktop_flutter/`. Shots: `CLIPPY_SHOTS=1 flutter test test/shots` renders `panel-mosaic`, `panel-sectioned`, `panel-spotlight` and `panel-vertical` against Panel v2's B2, B3, B4 and V1, and `settings-*` for review (Settings has no design frame). Loops run in `tool/it/session.sh`; memory gates in `tool/mem/README.md`.

| Row | Status | Evidence |
|---|---|---|
| P02-19 | done | test/settings/general_test.dart::Clear history asks first, keeps pinned and favourites, then toasts and re-lists (P02-19); test/data/clippy_db_queries_test.dart::clearHistory deletes all but pinned and favourites, and says how many (P02-19) |
| P03-09 | changed on purpose | test/panel/layout_choice_test.dart::layoutFor: the chosen layout, or the column when docked left or right (Call 9, P03-09); test/settings/layout_section_test.dart::the thumbnails pick a layout, and L cycles them; ::docked left or right, the picker is off with its note, and L does nothing; tool/it/panel.sh: docked right: a 420 column at the right edge |
| P03-11 | changed on purpose | test/panel/spotlight_test.dart::a 520 list, an inverted detail, and the info block without stored-only rows (Call 7, X§3.3); ::Paste and the secondary act on the selected clip; ::clicking a row shows it in the detail; the selected row stays in view; shot panel-spotlight vs B4 |
| P03-12 | changed on purpose | test/panel/sectioned_test.dart::Pinned, Today, Earlier and From phone with counts (Call 6, X§3.3); ::a search shows one Results column (P03-12); ::rows build lazily, and the selected row is scrolled into its column; shot panel-sectioned vs B3 |
| P03-13 | changed on purpose | test/panel/mosaic_test.dart::packs X's sample: pinned apart, tall and long span both rows, singles pair up densely (Call 8); ::selecting past the right edge scrolls its column into view; ::every type fits a small Mosaic card; shot panel-mosaic vs B2; gates with `--layout=mosaic`: NVIDIA 257, Mesa 184 |
| P03-14 | changed on purpose | test/panel/vertical_test.dart::the header's two 44 h rows and the 64 h two-line footer (X§3.12); ::labels middle-truncate to 40 characters, text too, without a source column; ::the selected row inverts and opens its capsule: source, type and size; ::a hairline after the pinned rows; ::500 rows build lazily, and the selected one is scrolled into view; shot panel-vertical vs V1; tool/it/panel.sh `panel-right-real.png` |
| P03-15 | changed on purpose | test/panel/layout_choice_test.dart::density scales card widths and list rows (Call 5, P03-15); test/panel/mosaic_test.dart::density narrows and widens the columns; test/settings/layout_section_test.dart::density, theme and accent apply at once |
| P03-16 | changed on purpose | test/ui/theme_choice_test.dart::Auto follows the OS: OLED when dark, Light when light (Call 4); ::Dark, Light and OLED are fixed; test/panel/layout_choice_test.dart::the theme applies at once: Light paints the Light background |
| P03-17 | changed on purpose | test/ui/theme_choice_test.dart::without a 0.5 choice, Electron's default Coral and Bone mean no accent; Electron's other picks tint (Call 3); ::a 0.5 choice (ui_accent) wins, Coral included; test/settings/layout_section_test.dart::a custom accent saves a hex, and says "Not a colour" otherwise |
| P03-18 | done | test/ui/tokens_test.dart::an accent too close to the background falls back to the ink (P03-18); test/settings/layout_section_test.dart::density, theme and accent apply at once (Teal on Light keeps the ink ring) |
| P03-19 | done | test/settings/layout_section_test.dart::position saves, and the panel keeps its shape until it next opens (P03-19); lib/panel/panel_window.dart `show()` reads the position each time; tool/it/panel.sh: docked right: a 420 column at the right edge (the real window, by xwininfo) |
| P03-20 | changed on purpose | test/settings/layout_section_test.dart::translucent: its next-start note, off for OLED, and 92% when the window has an RGBA visual (P03-20); test/shell/window_visual_test.dart; the isolated session grants the RGBA visual ("[clippy] window: RGBA visual"); gates with `--translucent`: NVIDIA 254, Mesa 179 |
| PX-05 | done | test/data/settings_test.dart::settings round-trip with Electron key names; test/settings/shortcuts_test.dart::the five chords, with Clear only on the optional ones (PX-05, PX-07); tool/it/shortcuts.sh: first start: three bindings, in order |
| PX-06 | changed on purpose | test/settings/controls_test.dart::shortcut field: keycaps, Change captures a chord, Esc cancels, Clear unsets; ::chords keep the order Ctrl, Alt, Shift, Super; test/settings/shortcuts_test.dart::a captured chord saves; Esc cancels the capture without leaving Settings |
| PX-07 | changed on purpose | test/settings/shortcuts_test.dart::Clear unsets an optional chord (PX-07); test/settings/controls_test.dart::shortcut field: a required chord has no Clear; an empty one says Not set |
| PX-08 | done | test/shell/gnome_shortcuts_test.dart::findConflict names the GNOME binding, order- and alias-blind; ours are ignored (PX-08); test/settings/shortcuts_test.dart::a chord another Clippy shortcut has is flagged; ::a chord GNOME already has is flagged with its owner (PX-08) |
| PX-09 | done | lib/main.dart installs at start and in `onApplied` when a chord changes; test/data/settings_store_test.dart::listeners and onApplied hear the old and new values; test/shell/gnome_shortcuts_test.dart::installs run one at a time, the last one winning; tool/it/shortcuts.sh: a changed chord is rewritten and re-armed |
| PX-10 | done | test/shell/gnome_shortcuts_test.dart::installAll writes v0.4.2's paths, names, commands and list order; empty chords are removed (PX-09–11); ::toGnomeBinding matches v0.4.2; tool/it/shortcuts.sh: toggle binding, name, command, paste-last command |
| PX-11 | done | test/shell/gnome_shortcuts_test.dart::installAll writes v0.4.2's paths, names, commands and list order; empty chords are removed (PX-09–11); tool/it/shortcuts.sh: a cleared chord is removed |
| PX-12 | done | test/shell/gnome_shortcuts_test.dart::legacy entries are purged, then the bindings blanked and restored after 500 ms (PX-12); ::no purge, no re-arm; tool/it/shortcuts.sh: legacy purged, the other kept, codes added; re-armed after the purge |
| PX-14 | done | test/settings/actions_test.dart::each type's actions; the built-in one says so and has no Remove; ::Add: a name and a command, Enter saves, and the menu has it at once; ::Remove takes a custom action out (PX-14); test/data/clippy_db_queries_test.dart::deleteAction removes a custom action and refuses the type's built-in one (PX-14) |
| PX-22 | done | test/settings/settings_view_test.dart::↑/↓ change the section, wrapping, but not from a text field (PX-22) |
| PX-23 | changed on purpose | test/settings/settings_view_test.dart::only the sections built so far: General, Shortcuts, Exclusions, Layout, Actions (PX-23) (Exclusions joined in M3); ::the section is remembered across hide and show, and across restarts (PX-23); the nav wraps along the top when docked (lib/settings/settings_view.dart) |
| PX-24 | done | test/data/settings_store_test.dart::changing the theme writes the theme only (PX-24); ::rows it doesn't change stay, Electron's own keys included (Review Focus 3) |
| PN-05 | done | test/shell/gnome_shortcuts_test.dart::gsettings failing (no GNOME) is no error; tool/it/shortcuts.sh (gsd runs the bindings; the extension isn't involved) |
| PX-17 | changed on purpose | test/settings/settings_view_test.dart::Ctrl+, opens Settings; Esc goes back to the clips as they were (PX-17); ::the gear opens it, Ctrl+, toggles it shut, Back closes it; Pair arrives with M5 |

Counts: 13 done, 13 changed on purpose (26 rows).

## M3 evidence (plan 3, 2026-11-07)

Every row the roadmap assigns to M3, ticked with the tests or loops that show it, or what Panel v2 and plan 3 changed it to (roadmap "Changed on purpose"). Paths are under `desktop_flutter/`. Loops run in `tool/it/session.sh`; memory gates in `tool/mem/README.md`. M3 also adds masked secrets (no v0.4.2 row): test/capture/secret_test.dart and test/panel/secret_view_test.dart.

| Row | Status | Evidence |
|---|---|---|
| P01-18 | changed on purpose | lib/main.dart onNewClip: the sound and notification (test/shell/copy_feedback_test.dart), the panel, a link's preview (test/links/previews_test.dart), then the prune; sync arrives with M5 |
| P06-01 | changed on purpose | test/panel/incognito_view_test.dart::Resume capture, the pill, and Ctrl+Shift+I turn it off and on; ::turned on while hidden (D-Bus), the banner is there at the next show; tool/it/capture.sh (D-Bus ToggleIncognito); the extension's menu item calls the same method; Panel v2 has no header eye, the pill replaces it |
| P06-02 | changed on purpose | test/panel/incognito_view_test.dart::on: the pill, the banner with its countdown, 232 cards, the paused caption (X§3.6, P06-02); test/capture/watcher_test.dart::what was copied while paused isn't captured after resume; tool/it/capture.sh: nothing kept while incognito, nor after Resume |
| P06-03 | changed on purpose | test/app/incognito_test.dart::off at start; on, then off by itself after the duration (P06-03, P06-04); ::the duration is read each time it turns on (live, plan 3 Call 1); Settings → General "Resumes after" |
| P06-04 | done | test/app/incognito_test.dart::off at start; on, then off by itself after the duration (P06-03, P06-04) |
| P06-05 | done | lib/shell/colour_picker.dart PickFlow stores picks whatever incognito says (test/panel/pick_flow_test.dart); phone clips and transfers arrive with M5 |
| P06-07 | done | test/settings/exclusions_test.dart::addExcludedApp trims and lower-cases, and refuses empties and repeats (P06-07); ::the count, ×, Add on Enter, and a detected chip excludes in one click |
| P06-08 | done | test/shell/password_apps_test.dart::finds known password managers by their .desktop names, with Name= (P06-08, PN-11); test/settings/exclusions_test.dart::the count, ×, Add on Enter, and a detected chip excludes in one click |
| P06-12 | changed on purpose | lib/app/state.dart screenSharing (SetScreenSharing, logged "[screen] sharing"); test/panel/secret_view_test.dart::while the screen is shared Ctrl U refuses and says why; 2FA masking arrives with M4 |
| P07-01 | changed on purpose | test/panel/colour_detail_test.dart::Space with an empty query opens a colour; keys 1–4 copy, with the toast (S4, P07-02); ::Ctrl E on a colour opens it, rgb() clips too (P07-06 ~); junk says so; the swatch carries the HEX and source |
| P07-02 | changed on purpose | test/panel/colour_detail_test.dart::Space with an empty query opens a colour; keys 1–4 copy, with the toast (S4, P07-02); test/ui/colour_math_test.dart::formats in Panel v2's style (S4), computed |
| P07-03 | changed on purpose | PasteService.copyText writes as Clippy's own (ownership checked by the watcher, tool/it/paste.sh); test/panel/colour_detail_test.dart copies go through PanelCallbacks.copyText |
| P07-04 | changed on purpose | test/ui/colour_math_test.dart::shades: v0.4.2's nine lightness steps, dark to light, the colour in its nearest step (P07-04); test/panel/colour_detail_test.dart::a shade and a Copy as line copy on click; Enter pastes; Esc goes back, selection kept |
| P07-05 | changed on purpose | test/ui/colour_math_test.dart::contrast on black and on white, graded (S4, P07-05); test/panel/colour_detail_test.dart::contrast tiles and shades read as S4 |
| P07-06 | changed on purpose | test/panel/colour_detail_test.dart::Ctrl E on a colour opens it, rgb() clips too (P07-06 ~); junk says so |
| P07-07 | done | test/panel/colour_detail_test.dart::a shade and a Copy as line copy on click; Enter pastes; Esc goes back, selection kept; test/panel/pick_flow_test.dart::"Pick another" in colour detail comes back on the new colour (P07-07) |
| P07-08 | changed on purpose | test/shell/colour_picker_test.dart::a pick returns the portal's colour (P07-08, PN-10); ::a cancel (1) or an ended request (2) is null; ::no answer by the timeout is null; from Ctrl+K (Panel v2 drops the header pipette), the chord or D-Bus PickColor |
| P07-09 | done | test/panel/pick_flow_test.dart::from the panel: toast, hide, pick, store, show, "Picked #e95678", selected (P07-09, P07-10); ::a colour already in history is bumped to the top, not duplicated |
| P07-10 | done | test/panel/pick_flow_test.dart::from the panel: toast, hide, pick, store, show, "Picked #e95678", selected (P07-09, P07-10); ::by shortcut or D-Bus the panel isn't opened (P07-10); ::a cancel shows the panel again, silently, and stores nothing |
| P08-01 | done | test/links/previews_test.dart::off means no fetch (P08-01); non-links are skipped; Settings → General "Link previews" with its note |
| P08-02 | done | test/links/previews_test.dart::a link is fetched once and never retried, whatever came back (P08-02) |
| P08-03 | done | test/links/previews_test.dart::the backfill takes the 60 newest links without a preview (P08-03); lib/main.dart onApplied backfills on any save while on |
| P08-04 | done | test/links/link_preview_test.dart::isPrivateAddress (P08-04); ::blocked: other schemes, localhost, .local, private hosts, and a redirect to one (P08-04); ::three redirects are followed; a fourth is an error; ::a slow server times out; a huge page is cut at 512 KB; non-HTML is ok without a title |
| P08-05 | done | test/links/link_preview_test.dart::og:title beats <title>; entities, whitespace and 300 characters (P08-05) |
| P08-06 | done | test/links/link_preview_test.dart::the icon: apple-touch or png preferred, image/* only, else /favicon.ico (P08-06); ::an icon over 100 KB is dropped, not kept truncated |
| P08-07 | done | lib/data/clippy_db.dart savePreview writes og_image NULL; the description is stored, never shown |
| P08-08 | changed on purpose | test/panel/link_preview_view_test.dart::a fetched title shows on the card and the panel re-lists when it lands (P08-08); ::Spotlight's list and detail use the title (B4); test/links/previews_test.dart::with previews on, the summary carries the title; off, it does not (P08-08) |
| P08-09 | done | test/panel/link_preview_view_test.dart::only http and https open (P08-09); lib/main.dart toasts "Not a web link" |
| P10-01 | done | test/shell/copy_feedback_test.dart::the sound is the theme "message" event, by default (P10-01, P10-02); ::a pick plays the sound and never notifies; phone clips, edits and merges don't pass through onNewClip |
| P10-02 | done | test/shell/copy_feedback_test.dart::then paplay, then aplay, on the bundled sound; the bundle carries data/flutter_assets/assets/sounds/copy.ogg |
| P10-03 | done | test/shell/copy_feedback_test.dart::notifications: a title per type, the first 140 characters, applied live (P10-03, P10-04); ::every type has its title ("Colour captured") |
| P10-04 | done | test/shell/copy_feedback_test.dart::notifications: a title per type, the first 140 characters, applied live (P10-03, P10-04); test/settings/general_test.dart::sound and notifications on copy save (P10-04) |
| PN-07 | done | lib/app/state.dart: screenSharing stays false without the extension's SetScreenSharing |
| PN-10 | done | test/shell/colour_picker_test.dart::a pick returns the portal's colour (P07-08, PN-10): only the portal, no extension |
| PN-11 | done | test/shell/password_apps_test.dart::v0.4.2's six directories |

Counts: 22 done, 13 changed on purpose (35 rows).

## M4 evidence (plan 4, 2026-11-07)

Every row the roadmap assigns to M4, ticked with the tests or loops that show it, or what plan 4 changed it to (roadmap "Changed on purpose"). Paths are under `desktop_flutter/`. tool/it/codes.sh runs the release build's import, decrypt and paste against a gnome-keyring started inside the isolated session. 29 done, 12 changed on purpose.

| Row | Status | Evidence |
|---|---|---|
| P09-01 | changed on purpose | test/codes/codes_view_test.dart::the Codes tab, and Alt cycles All → Favourites → Codes (P09-01); the header's third tab replaces the chip (plan 4 Call 3), and the count moves to the footer's "x of y codes" |
| P09-02 | done | test/shell/app_service_test.dart (OpenCodes on the bus); test/shell/gnome_shortcuts_test.dart (the codes chord runs io.clippy.App.OpenCodes); tool/it/codes.sh: D-Bus OpenCodes shows the panel on Codes |
| P09-03 | done | test/codes/codes_service_test.dart::now: the code, the next one in the last 5 s, and seconds left (P09-03, P09-05); lib/codes/codes_view.dart ticks every second while Codes shows |
| P09-04 | changed on purpose | test/codes/codes_view_test.dart::grouping; ::seconds left turn warn in the last 5 s, with the next code (P09-03–P09-05); v2's 248 × 232 card with a 2 px countdown bar, not a ring (plan 4 Call 3) |
| P09-05 | done | test/codes/codes_view_test.dart::seconds left turn warn in the last 5 s, with the next code (P09-03–P09-05); Settings → Two-factor codes "Show the next code" (test/settings/codes_section_test.dart) |
| P09-06 | done | test/codes/codes_view_test.dart::Enter pastes and says where; Ctrl C copies; neither is a clip (P09-06–P09-08); tool/it/codes.sh: Enter on a code asks the shell for the paste chord |
| P09-07 | done | test/codes/codes_view_test.dart::Enter pastes and says where; Ctrl C copies; neither is a clip (P09-06–P09-08) |
| P09-08 | done | test/codes/codes_view_test.dart::Enter pastes and says where; Ctrl C copies; neither is a clip; tool/it/codes.sh: the code never became a clip, and neither the code nor the clear was captured |
| P09-09 | done | test/codes/codes_service_test.dart::paste and copy clear the clipboard after 30 s, only if it still holds the code (P09-06–P09-09); tool/it/codes.sh: the clipboard is cleared 30 s after the paste; the footer's "Clipboard clears in Ns" |
| P09-10 | changed on purpose | test/codes/codes_view_test.dart::masking: the setting, Ctrl M, and screen sharing; the selected card shows (P09-10); ••• ••• and "Select to reveal" instead of a blur, Ctrl M instead of M (plan 4 Calls 2, 4) |
| P09-11 | changed on purpose | test/codes/codes_view_test.dart::Ctrl Shift P pins; Ctrl N advances an HOTP (P09-11, P09-12); test/codes/codes_service_test.dart::pinned first, then position, then issuer A–Z; Ctrl Shift P instead of P (plan 4 Call 2) |
| P09-12 | changed on purpose | test/codes/codes_view_test.dart::Ctrl Shift P pins; Ctrl N advances an HOTP (P09-11, P09-12); test/codes/codes_service_test.dart::HOTP: Next advances the counter; Ctrl N instead of N (plan 4 Call 2) |
| P09-13 | done | test/codes/otp_test.dart::steam: 5 characters of Steam's alphabet; test/codes/otpauth_test.dart::a TOTP issued by Steam is a Steam code |
| P09-14 | done | test/codes/otp_test.dart::hotp: RFC 4226 Appendix D; ::totp: RFC 6238 Appendix B, 8 digits, 30 s; ::base32: lenient about case, spaces, hyphens and padding; strict otherwise |
| P09-15 | done | test/codes/codes_view_test.dart::the search filters issuer, account and tags: "x of y codes"; Esc clears, then leaves (P09-15, P09-16) |
| P09-16 | changed on purpose | test/codes/codes_view_test.dart::the search filters issuer, account and tags…; Esc clears, then leaves; typing always searches, and N / I become Ctrl Shift A / Ctrl Shift O (plan 4 Call 2) |
| P09-17 | done | test/codes/codes_view_test.dart::no codes: the empty state and the note bar (P09-17, P09-18): Import from Ente Auth and Add manually |
| P09-18 | done | test/codes/codes_view_test.dart::no codes: the empty state and the note bar (P09-17, P09-18); the note bar's Import (Ctrl Shift O) |
| P09-19 | done | test/codes/add_code_test.dart::a pasted otpauth link previews, live, and Enter adds it (P09-19); ::an error shows inline, without the secret |
| P09-20 | done | test/codes/otpauth_test.dart (14 tests): raw spaces, # and a stray % in the label; Ente's legacy Algorithm.sha256; the legacy period suffix; the issuer parameter beats the label prefix |
| P09-21 | changed on purpose | test/codes/add_code_test.dart::by hand: issuer, account, secret and the choices; a duplicate is refused (P09-21, P09-22); every digit count the parser takes is offered (the quirk fixed) |
| P09-22 | done | test/codes/codes_service_test.dart::duplicates are refused; no keyring refuses too (P09-22, P09-24); test/codes/add_code_test.dart |
| P09-23 | done | test/codes/safe_storage_test.dart::v0.4.2's key item (v2 schema, application clippy) decrypts Electron's v11 blobs; ::AES-128-CBC matches openssl enc; tool/it/codes.sh: the item's schema and label, v11 blobs, decrypted by the keyring's password as os_crypt would; no secret in the log |
| P09-24 | done | test/codes/safe_storage_test.dart::no Secret Service: no keyring, and nothing to encrypt with (P09-24); test/codes/add_code_test.dart::with no keyring the form says so and is off; Settings → Two-factor codes disables Import and Add |
| P09-25 | changed on purpose | test/codes/codes_service_test.dart::an undecryptable secret says "Needs re-import" (P09-25 ~) (roadmap) |
| P09-26 | done | Settings "Import file…" (test/settings/codes_section_test.dart), the note bar's and empty state's Import (test/codes/codes_view_test.dart), the Manage header (test/codes/manage_test.dart::Add and Import from Manage: buttons and keys) |
| P09-27 | changed on purpose | test/codes/import_view_test.dart::a plain export… (recent Downloads); ::a share link is explained; other files are refused (P09-27, P09-28): a path field, recent ~/Downloads exports and pasted text in the flow; no drop (plan 4 Call 5; ruling) |
| P09-28 | done | test/codes/ente_test.dart::the four inputs are told apart; a share link is named (P09-28); test/codes/import_view_test.dart::a share link is explained; other files are refused |
| P09-29 | done | test/codes/ente_test.dart::libsodium's encrypted export decrypts…; ::a wrong password or tampered data says so; ::cancel and the timeout give up on the isolate; ::malformed or hostile files are refused before any work; test/codes/import_view_test.dart::an encrypted export: unlock…; tool/it/codes.sh: decrypted in the release build |
| P09-30 | done | test/codes/import_view_test.dart::a plain export: review with counts, import, done, delete the file (P09-30, P09-31, P09-33) |
| P09-31 | done | test/codes/ente_test.dart::libsodium's encrypted export decrypts, keeping pins and tags; trash and junk are counted (P09-29–P09-31); tool/it/codes.sh: the trashed one skipped |
| P09-32 | done | lib/codes/import_view.dart: decrypted items live in the flow's state only, dropped on Import, Esc back to Choose, leaving, or after 10 minutes; test/codes/import_view_test.dart::Esc steps back: review → choose → out |
| P09-33 | done | test/codes/import_view_test.dart::a plain export: …delete the file (only the file chosen; its neighbour stays) |
| P09-34 | done | test/codes/import_view_test.dart::Esc steps back: review → choose → out (P09-34); the stepper Choose export → Unlock → Review → Done |
| P09-35 | changed on purpose | test/codes/manage_test.dart::rows show the kind; F2 renames (Enter saves, Esc aborts); ::Alt+↓ and Alt+↑ reorder; Ctrl Shift P pins; ::Del asks; Del or Enter confirms; Esc keeps it; chords instead of P, no drag, no pencil (plan 4 Call 2) |
| P09-36 | changed on purpose | test/codes/manage_test.dart::Add and Import from Manage: buttons and keys (P09-26, P09-36): the quirk fixed, Ctrl Shift A and Ctrl Shift O work there |
| P09-37 | done | test/codes/manage_test.dart::opened from Settings, Esc goes back to Settings (P09-37); Add and Import close through the same PanelModel.closeCodesScreen |
| P09-38 | done | test/settings/codes_section_test.dart::the counts, Manage, Import and Add, and the three switches (P09-38), and the open-codes chord or "not set" (set in Shortcuts) |
| P09-39 | done | test/settings/codes_section_test.dart (a delete re-reads the counts); test/codes/manage_test.dart (a rename re-reads the list); both listen to CodesService |
| P09-40 | done | test/codes/codes_service_test.dart::HOTP: Next advances the counter (P09-12); using a code stamps last_used_at (P09-40); Ente's note is stored (lib/codes/codes_service.dart importAll) |
| PN-14 | changed on purpose | test/codes/safe_storage_test.dart: the Secret Service is the only backend (KWallet's own API isn't read; KWallet 6 can serve the Secret Service); no Secret Service, or one that stays locked, is no keyring (plan 4 Call 1) |

## M5 evidence (plan 5, 2026-11-07)

Every row the roadmap assigns to M5, ticked with the tests or loops that show it, or what plan 5 changed it to (roadmap "Changed on purpose"). Paths are under `desktop_flutter/`. The wire was first replayed against v0.4.2's own sync code, then against the 0.5 release build: `tool/it/fixtures/sync-electron-v0.4.2.txt`, `sync-flutter.txt`, and `sync-diff.md`, where every difference names a Call. 5 done, 31 changed on purpose. Still the owner's: the real-phone run (0.3.1 and 0.4.0) on a test profile.

| Row | Status | Evidence |
|---|---|---|
| P11-01 | changed on purpose | test/panel/pair_view_test.dart::opening: Ctrl K and the empty state; ::waiting: the QR, three steps, the ticking countdown, the host line, no typed code; ::paired: …F2 to Devices; Devices' Pair button (test/settings/devices_section_test.dart); Ctrl R for a new code (plan 5 Call 11) |
| P11-02 | changed on purpose | test/sync/pairing_payload_test.dart::the QR's JSON and the short code equal Electron's; ::the LAN address skips Docker, libvirt and VPNs; test/sync/pairing_test.dart::the QR: this desktop's identity, a new key and qr_id each time; tool/it/sync.sh (the release build against the fake phone, in a private network; diff in tool/it/fixtures/sync-diff.md) step 1 (plan 5 Call 4) |
| P11-03 | changed on purpose | test/sync/pairing_test.dart::a code at 60 001 ms gets no ACK…; ::start failures say why; test/panel/pair_view_test.dart::expired: "That code timed out", the TCP hint; Ctrl R; tool/it/sync.sh (the release build against the fake phone, in a private network; diff in tool/it/fixtures/sync-diff.md) step 8 (the code at 61 s) |
| P11-04 | changed on purpose | test/sync/pairing_payload_test.dart (the short code equals Electron's); not shown: no phone can enter it (plan 5, drafting question 1) |
| P11-05 | changed on purpose | test/sync/pairing_test.dart::pairing: the code-keyed HELLO saves the phone and is ACKed; the code works once; ::a paired phone reconnecting while a code waits is itself (Review Focus 1); tool/it/sync.sh (the release build against the fake phone, in a private network; diff in tool/it/fixtures/sync-diff.md) steps 1 and 8 |
| P11-06 | done | test/panel/pair_view_test.dart::Esc while waiting cancels the code…; test/sync/pairing_test.dart::lifecycle: nothing binds with no phone; cancel with none paired stops it |
| P11-07 | changed on purpose | test/sync/server_test.dart (6 tests): keying; strangers cut at 64 KiB, after 10 s, as the 9th; no permessage-deflate; pings; backpressure; routing (plan 5 Call 2) |
| P11-08 | changed on purpose | test/sync/advertiser_test.dart (4 tests): v0.4.2's service through Avahi, collisions, no Avahi, restarts; tool/it/sync.sh (the release build against the fake phone, in a private network; diff in tool/it/fixtures/sync-diff.md) step 10 (plan 5 Call 1) |
| P11-09 | changed on purpose | test/sync/hello_test.dart::refusals close the socket and say why (Review Focus 4); ::a HELLO naming another paired phone's id is refused; tool/it/sync.sh (the release build against the fake phone, in a private network; diff in tool/it/fixtures/sync-diff.md) step 6 (plan 5 Call 5) |
| P11-10 | changed on purpose | test/sync/clipboard_sync_test.dart::after a HELLO: ACK, THEME, the backfill to that phone only, then its outbox; test/sync/syncable_test.dart::the backfill…; tool/it/sync.sh (the release build against the fake phone, in a private network; diff in tool/it/fixtures/sync-diff.md) steps 1 and 7 |
| P11-11 | changed on purpose | test/sync/clipboard_sync_test.dart::after a HELLO… SYNC_REQUEST answers the asker |
| P11-12 | changed on purpose | test/sync/clipboard_sync_test.dart::auto-sync: a capture to every phone, inlined up to 4 KB; never a secret…; tool/it/sync.sh (the release build against the fake phone, in a private network; diff in tool/it/fixtures/sync-diff.md) step 3 |
| P11-13 | done | test/sync/clipboard_sync_test.dart::incoming: stored from the phone once; duplicates, junk and "Accept" off are dropped; tool/it/sync.sh (the release build against the fake phone, in a private network; diff in tool/it/fixtures/sync-diff.md) step 2 (not put on the clipboard) |
| P11-14 | done | test/panel/send_test.dart::the menu: one phone, one row; two, a row each, and choosing sends to it (P11-14); test/sync/clipboard_sync_test.dart (two phones) |
| P11-15 | changed on purpose | test/settings/devices_section_test.dart::each phone: order, details, key, and its state, a refusal's too; ::F2 renames…; ::Del asks…; ::Pair: the button and the notes (plan 5 Call 11) |
| P11-16 | done | test/sync/pairing_test.dart::unpair() tells the phone first, then closes and forgets it; the server stops; test/settings/devices_section_test.dart::Del asks; Esc keeps; Del again unpairs and tells the phone |
| P11-17 | changed on purpose | test/sync/pairing_test.dart::UNPAIR from a phone forgets the session's phone, whatever from says; none left stops the server; tool/it/sync.sh (the release build against the fake phone, in a private network; diff in tool/it/fixtures/sync-diff.md) step 11 |
| P11-18 | changed on purpose | test/panel/sync_caption_test.dart::every state's dot, copy and link (X§3.4); ::"synced …" re-ticks every 5 s; ::captionFor: none, pairing, connected, offline, paused, refused |
| P11-19 | changed on purpose | test/sync/clipboard_sync_test.dart::Send: in full to one phone; queued once while away; never a hidden clip; test/sync/delivery_test.dart (4 tests); tool/it/sync.sh (the release build against the fake phone, in a private network; diff in tool/it/fixtures/sync-diff.md) steps 4 and 7 |
| P11-20 | changed on purpose | test/sync/delivery_test.dart::a phone that drops off mid-send: back in the outbox… then sent once (Review Focus 2); ::the drain drops rows whose clip is gone or hidden; test/data/sync_tables_test.dart::the outbox: FIFO, one row per phone and clip, 24 h purge; tool/it/sync.sh (the release build against the fake phone, in a private network; diff in tool/it/fixtures/sync-diff.md) step 7 |
| P11-21 | changed on purpose | test/sync/clipboard_sync_test.dart::THEME: the resolved mode, and the accent or null for Bone; pushTheme sends it again; lib/main.dart sends it on a theme or OS change; tool/it/sync.sh (the release build against the fake phone, in a private network; diff in tool/it/fixtures/sync-diff.md) step 9 (plan 5 Call 9) |
| P11-22 | changed on purpose | test/sync/syncable_test.dart (syncable and the backfill); ::no file under lib/sync/ imports lib/codes/; test/sync/clipboard_sync_test.dart (auto-sync and Send refuse hidden clips) (plan 5 Call 6) |
| P11-23 | done | test/sync/envelope_test.dart (3 tests): v0.4.2's key order, phone 0.4.0's and 0.3.1's HELLO, any JSON number for ts; test/sync/frame_test.dart (Electron's frames byte for byte) |
| P11-24 | changed on purpose | test/data/sync_tables_test.dart::the desktop's identity: v0.4.2's row unchanged, or one made in its format, once; the QR now carries it (test/sync/pairing_test.dart::the QR…) |
| P11-25 | changed on purpose | not carried (dead in v0.4.2); unpairing one phone is P11-16 |
| P12-01 | changed on purpose | test/panel/send_test.dart::Ctrl Shift S sends the selected clip and says what happened; ::the hover bar and the stage name the phone; images say up to 10 MB; test/sync/transfers_test.dart::out: … |
| P12-02 | changed on purpose | test/sync/transfers_test.dart::out: the offer as v0.4.2 makes it, chunks after ACCEPT, DONE; only the chosen phone (a file keeps its name); tool/it/sync.sh (the release build against the fake phone, in a private network; diff in tool/it/fixtures/sync-diff.md) step 4 |
| P12-03 | changed on purpose | test/sync/transfers_test.dart::size: one byte over 10 MB fails before any offer; exactly 10 MB is offered; ::hostile offers… (an 11 MiB offer gets too_large); the labels say "up to 10 MB" |
| P12-04 | changed on purpose | test/sync/transfers_test.dart::in: chunks in any order become an image clip from that phone, with a thumbnail; stored with Accept off; ::hostile offers are refused with a reason (Review Focus 5); tool/it/sync.sh (the release build against the fake phone, in a private network; diff in tool/it/fixtures/sync-diff.md) step 5 |
| P12-05 | changed on purpose | test/panel/transfers_pane_test.dart::the header, a running row, a failed row with Retry, a done row; ::docked: the rows stack above the footer |
| P12-06 | changed on purpose | test/sync/transfers_test.dart::cancel tells the phone and the row goes…; test/panel/transfers_pane_test.dart::Ctrl K "Cancel sending X" cancels it; ::it shows beside the list only… (Esc hides, never cancels) |
| P12-07 | changed on purpose | test/sync/transfers_test.dart::failures say why; Retry offers again, or queues while the phone is away (the failed state now exists) |
| P12-08 | changed on purpose | test/sync/transfers_test.dart::out: … only the chosen phone (fixed) |
| P12-09 | changed on purpose | test/panel/transfers_pane_test.dart::it shows beside the list only: not empty, not in Settings; the strip gets the rest (the toast doesn't overlap the pane) |
| P14-13 | changed on purpose | test/panel/sync_caption_test.dart (CaptionNone: "No phone paired · Pair"); test/panel/pair_view_test.dart::opening: … the empty state |
| P04-15 | changed on purpose | test/panel/send_test.dart::multi-select: the chosen clips that may sync, then "Sent 3 of 4" (P04-15) |

**Earlier rows whose "→ M5" part M5 finished:**

| Row | Evidence |
|---|---|
| P01-18 | lib/main.dart onNewClip: sound, notification, panel, sync.onLocalClip, then the preview (v0.4.2's order); test/sync/clipboard_sync_test.dart::auto-sync… |
| P02-18 | lib/main.dart onRemoteClip re-lists and never prunes |
| P03-26, P03-27 | test/panel/send_test.dart (the hover bar, the stage, the menu) |
| P03-33 | test/panel/pair_view_test.dart |
| P06-02 | test/panel/sync_caption_test.dart ("Capture paused · Pixel 8 connected") |
| P06-05 | test/sync/clipboard_sync_test.dart (no incognito check on phone clips) and test/sync/transfers_test.dart (files stored whatever Accept says) |
| P14-08 | test/panel/surfaces_test.dart (the sheet lists Send to phone and Pair a phone) |
| P14-10 | test/panel/pair_view_test.dart::opening: … the empty state |
| PX-21 | test/panel/transfers_pane_test.dart (Esc hides and never cancels a transfer) |
| PX-23 | test/settings/devices_section_test.dart (Settings → Devices) |
| PX-40 | test/sync/clipboard_sync_test.dart::THEME… (the accent goes to the phone) |
| PX-52, PX-53 | test/settings/devices_section_test.dart::General's phone switches save, and the next message reads them |

## M7 evidence (plan 7, 2026-11-07)

Every row the roadmap assigns to M7, ticked with the tests or loops that show it, or what plan 7 changed it to. Paths are under `desktop_flutter/` (the extension under `extension/`). 13 done, 8 changed on purpose. Still the owner's: an apt upgrade over a real 0.4.x install, and the 24 h soak on their PC.

| Row | Status | Evidence |
|---|---|---|
| P13-01 | done | extension unchanged in this behaviour (`extension/extension.js`: the indicator, a left click toggles); tool/it/dbus.sh (the methods it calls) |
| P13-02 | changed on purpose | the menu gains "Take screenshot…" after Toggle incognito, shown only when the app lists `TakeScreenshot` (plan 6 Task 7; `make -C extension test`); the status row and Quit unchanged |
| P13-03 | done | `extension/extension.js` unchanged (ServiceUnknown → `clippy.desktop`); the package keeps that desktop id (tool/pkg/check-deb.sh) |
| P13-06 | done | the extension's ScreenShareWatcher unchanged; test/shell/app_service_test.dart (`SetScreenSharing(b)` reaches its handler) |
| P13-09 | changed on purpose | version-name 0.5.0 (the extension changed: introspect.js, the menu item); tool/it/extension.sh (the installed copy's version-name) |
| P13-10 | done | test/shell/extension_upkeep_test.dart (installed / current / updated by content, never the dev files; enable; the two notices; nothing off GNOME); tool/it/extension.sh against a fake gnome-shell |
| P13-12 | done | no tray on Linux; the extension's icon is the presence (unchanged) |
| P14-01 | changed on purpose | test/app/autostart_test.dart (XDG_CONFIG_HOME, `Exec=<binary> --hidden`, `Icon=clippy`, mode 0644, removal); test/settings/general_test.dart::launch at login and crash reports… — Exec is the Flutter binary, no Electron flags (plan 7 Call 3) |
| P14-02 | done | plan 1 (`--hidden`, the second instance: tool/it/dbus.sh) |
| P14-03 | changed on purpose | test/app/update_check_test.dart (v0.4.2's compare; failures; the `update_info` JSON v0.4.2 reads); test/settings/about_section_test.dart (every status line) — newer needs a Linux build (P14-05) |
| P14-04 | done | test/app/update_check_test.dart::daily: 30 s after start when the last check is a day old, then every 6 h; off asks nothing |
| P14-05 | changed on purpose | test/app/update_check_test.dart::newer only with a Linux build among the assets (§9) |
| P14-06 | changed on purpose | test/app/crash_reports_test.dart (v0.4.2's DSN and envelope; redaction: no second line, token or code; off is live; limits; nothing from isolated runs) — Dart errors only, no native crashes (plan 7 Call 1) |
| P14-07 | done | plan 2b read the stored choice back; test/settings/general_test.dart (the switch saves `error_reporting`) |
| P14-12 | changed on purpose | test/settings/about_section_test.dart (v0.4.2's rows; Runtime is Flutter and Dart; the status line; Check now and Check daily; no overflow in the strip or the column) |
| PX-03 | done | tool/pkg/check-deb.sh (`/usr/share/applications/clippy.desktop`, valid; `/usr/bin/clippy`; StartupWMClass matches the window's class) |
| PX-26 | done | test/app/log_files_test.dart (dbus.log, hotkeys.log, sync.log by tag; ISO times; over 1 MiB keeps the last 256 KiB) |
| PN-06 | done | unchanged: without the extension, Linux has no top-bar icon (Quit stays on D-Bus) |
| PN-08 | done | test/shell/extension_upkeep_test.dart::not GNOME: nothing at all; tool/it/extension.sh (off GNOME, and the re-login notice after an update) |
| PN-09 | done | plan 2b's binding (`gtk-launch clippy` in the toggle command); the package keeps the id (tool/pkg/check-deb.sh) |
| PN-13 | changed on purpose | tool/pkg/build-deb.sh and check-deb.sh: `clippy` 0.5.0 amd64, Utility, the extension in the bundle's `data/gnome-extension`, no `--no-sandbox` (no Chromium), 53 MB installed (plan 7 Call 7) |

## Later evidence (plan 8 audit, 2026-11-07)

M1 ticked these rows as "hook only" or "holds by construction": the setting or rule existed, and the behaviour came in a later milestone. The audit of plans 1–7 found each one built. Paths are under `desktop_flutter/`. 24 rows: 21 done, 3 changed on purpose.

| Row | Status | Evidence |
|---|---|---|
| P01-05 | done | test/capture/watcher_test.dart::nothing is read while paused; tool/it/capture.sh (nothing kept while incognito, nor after Resume); plan 8 Task 1: a read queued while paused never runs after Resume |
| P02-18 | done (quirk kept) | only `CapturePipeline` prunes (lib/capture/pipeline.dart); phone clips (lib/main.dart `onRemoteClip`), merges, edits and colour picks insert without pruning |
| PX-37 | done | lib/ui/theme_choice.dart; test/ui/theme_choice_test.dart; test/settings/layout_section_test.dart (applies live) |
| PX-38 | done | lib/panel/layouts/layout.dart; test/panel/layout_choice_test.dart; test/settings/settings_view_test.dart |
| PX-39 | done | test/panel/layout_choice_test.dart; test/settings/layout_section_test.dart (every layout scales) |
| PX-40 | changed on purpose | Bone is the default (roadmap P03-17); test/ui/theme_choice_test.dart; test/sync/clipboard_sync_test.dart (pushed to the phone) |
| PX-42, PX-43, PX-44, PX-45, PX-46 | done | lib/shell/gnome_shortcuts.dart (each chord's GNOME binding, applied live); test/settings/shortcuts_test.dart; test/shell/gnome_shortcuts_test.dart; tool/it/shortcuts.sh (10 checks) |
| PX-49, PX-50 | done | lib/shell/copy_feedback.dart reads both on every copy; test/shell/copy_feedback_test.dart; test/settings/general_test.dart |
| PX-51 | done | lib/main.dart reads it at each fetch; test/panel/link_preview_view_test.dart |
| PX-52, PX-53 | done | test/sync/clipboard_sync_test.dart; test/settings/devices_section_test.dart (M5 evidence) |
| PX-54 | changed on purpose | read each time incognito turns on (roadmap P06-03); test/app/incognito_test.dart |
| PX-55 | changed on purpose | written at every launch while on, removed when off (M7 P14-01); test/app/autostart_test.dart; test/settings/general_test.dart |
| PX-56 | done | applies at the next start, as in v0.4.2 (plan 2b Call 10); test/shell/window_visual_test.dart; test/settings/layout_section_test.dart |
| PX-58 | done | test/codes/codes_service_test.dart (cleared only if the clipboard still holds the code); tool/it/codes.sh (cleared 30 s after the paste) |
| PX-59 | done | test/settings/codes_section_test.dart; test/codes/codes_view_test.dart (masked codes: "Select to reveal") |
| PX-60 | done | test/codes/codes_service_test.dart; test/settings/codes_section_test.dart |
| PX-62 | done | lib/main.dart; test/app/update_check_test.dart::daily (off asks nothing) |
| PX-63 | done | test/app/update_check_test.dart (the `update_info` JSON v0.4.2 reads) |
