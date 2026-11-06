# Design brief: Clippy desktop, the quiet redesign (v0.5, Flutter)

## 1. What Clippy is

Clippy is an open-source, **LAN-only clipboard manager**:
- It remembers everything you copy (text, links, code, images, colours, emoji, files) and finds it from a hotkey.
- It syncs text clips to your **Android phone over the local network**: no cloud, no account, end-to-end encrypted.
- It sends files and images between laptop and phone, and keeps **2FA codes** you can paste without picking up the phone.

The desktop app is being rebuilt in **Flutter**, Linux first: Ubuntu/GNOME, Wayland. Windows comes after. The rebuild changes the look and a few interactions; **every existing feature stays**. The Android app is unchanged.

**Audience:** developers and power users who copy a lot and care about privacy.

**Product principles:**
1. **Keyboard-first.** Summon, type, arrow, Enter; the mouse is optional.
2. **Quiet.** No per-copy toasts. It should feel like part of the OS.
3. **Private by default, and visibly so,** with calm trust cues.
4. **Clips lead, chrome recedes.** This replaces v0.4's "content-type colour as the main signal".

## 2. The ask, and what changed since v0.4

The v0.4 design (attached screenshots) was approved, then judged to look "made by AI". A survey of well-regarded clipboard managers traced that to a stack of toolchain defaults repeated on every card. **This pass replaces v0.4's visual language; it does not refine it.**

**Remove:**
- Geist and Geist Mono;
- all-caps tinted type pills (LINK, TEXT, IMAGE…) and every per-type colour;
- the outline star on every card;
- identical bordered cards with a 14 px radius, and the thick ring on the selected card;
- the Shield icon for codes, and stock icons used as decoration;
- the nine-chip filter row with counts;
- the seven-keycap footer legend;
- the wordmark in the panel;
- caps "kicker" labels such as TODAY 14 and PINNED;
- mono used as decoration.

**Keep:**
- OLED black with Bone, which becomes *the* system;
- the 150 ms `cubic-bezier(.2,.9,.3,1)` motion, with no bounce and no ripples;
- the green "connected" dot, without the pill around it.

**The one decision that drives everything:** colour moves from content *type*, which the content already shows, to *state*. Only clips bring colour: thumbnails, swatches, favicons, app icons, emoji. The chrome has two state hues and nothing else.

## 3. Design language (lock these)

| Token | Value |
|---|---|
| Canvas | `#000`, opaque, no blur or translucency |
| Primary text | Bone `#ECECF1` at 100% (17.8:1): selected item, titles, primary action |
| Content text | Bone 70–75% (8.6–9.8:1): unselected clip previews |
| Meta text | Bone 55% (5.5:1): times, sources, counts. **Never below 50%** (4.6:1, WCAG AA) |
| Hairlines | Bone 12–16%, dividers only. Never text, never card borders |
| Hover | Bone 4–5% surface, instant |
| Selected | Bone 8% surface, text to 100%, plus a **1 px outline at ≥ 40% Bone** (the surface alone is only 1.1:1) |
| State hues | Green dot = connected/synced. **One** warning hue = incognito, delivery failed, code expiring, error. Brighten `#A55C5C` for any warning *text* (it's 4.3:1). A state dot always carries a word too |
| Radii | Panel 8; items and controls 4; **0** where an edge is flush with the screen. No pills, except optionally the search field |
| Type | The **system UI font**: on Ubuntu, the GTK interface font (Ubuntu Sans); fall back to Adwaita Sans or Inter. Caption 12, Body 14, Title 18–20 Semibold. No Bold, sentence case, tabular numerals in meta |
| Monospace | Clip content only: code, hex, paths, 2FA digits |
| Syntax colour | Monochrome (weight/opacity) or one muted tone |
| Icons | Adwaita-style symbolic, or about 12 bespoke glyphs at one stroke weight. The header carries **only** incognito and settings |
| Scrollbar | Thin overlay thumb, no track or arrows; the vertical wheel scrolls horizontal strips |
| Motion | 150 ms `cubic-bezier(.2,.9,.3,1)`; instant hover and pressed changes |

**Cards on OLED have no fill and no border; spacing separates them.** Selection uses the token above:
- image cards take their width from the image's aspect ratio, and the image fits inside the frame, never cropped;
- text cards size to their content;
- colours are compact swatch tiles.

**Themes and accents stay as settings, applied *within* this language:**
- Design OLED + Bone first; it's the signature.
- Then show the same key frame in **Dark** (near-black canvas) and **Light**.
- Then show the frame with a **non-Bone accent**. An accent may tint only the selection outline, the focus ring and the one filled primary button; never content types.

**Copy and craft rules (each fixes a real v0.4 bug):**
- **Times:** humanise them ("27 min ago", never "1613s ago").
- **Empty slots:** hide any slot that has no data. Never show placeholder text like "preview · open-graph thumbnail", a blank favicon square, or raw IDs like `com.mitchellh.ghostty` or `window:30`. If the source app is unknown, show no icon.
- **Text:** never clip it vertically. Truncate whole lines with "…". Vertical rows use *middle* truncation, which keeps both ends of URLs and paths.
- **Buttons:** a button row has one filled primary plus text secondaries. A disabled action says why ("Phone not connected") or disappears.
- **Key hints:** plain caption text, not boxed keycaps.

## 4. Surfaces to design (all of them; nothing is being dropped)

### A. The panel: a summoned strip or column on the monitor under the mouse

**Format:**
- **Strip:** the monitor's full width × **380 px**, docked bottom or top. Design at 2560×380 and 1920×380; it must also work at 1440.
- **Column:** **420 px** × the monitor's full height, docked left or right. Design at 420×1440.
- Opaque. Esc clears the search, then dismisses. Clicking away dismisses.

**Header, the same in every layout:**
- **Search**, focused on open; typing filters straight away. The count lives in the placeholder: "Search 214 clips…".
- **Filter tokens** sit inside the search field: type, app, device ("From phone"), date. Ctrl+P opens a type menu that inserts a token, and Backspace on an empty query removes the last token.
- A quiet **All / Favourites / Codes** segmented control.
- On the right, only **incognito** and **settings**.

**One card anatomy, every layout.** Content first, then **one** caption meta line: `[app icon] 13 min ago`, plus a phone glyph and device name on clips that came from the phone. Per type:

| Type | What the card shows |
|---|---|
| Text | Text only |
| Code | Monospace, monochrome syntax. The guessed language (bash, json, sql, py…) as one dim lowercase word in the meta line |
| Link | Page title, else URL, plus favicon and domain. Link previews are **off by default**; the off state must look finished (domain, path, monogram tile). The on state shows the fetched page title and favicon; no page image is fetched |
| Image | Thumbnail fitted. A tall phone screenshot must not become a sliver, and a wide web page must not read as broken. Dimensions appear only on selection |
| Colour | Swatch tile plus hex |
| Emoji | The emoji, large |
| File | Icon, name, size |
| Masked secret | Dots plus "Hidden · Ctrl+U to reveal". Secret-looking clips are masked and **never sync** |

**Per-card actions,** the same set as v0.4.2:
- **On hover or selection:** send to phone, favourite, pin, edit (text-like clips), delete.
- **Right-click menu:** the type's custom actions first (Settings → Actions), then "Send to <phone>" (a submenu when several phones are paired), favourite, pin, edit, delete.

**Card states:**
- default, hover, selected (token above);
- **favourite:** a filled Bone star in the meta line, *only* when favourited; the toggle shows on hover or selection;
- **pinned:** a *position* (a leading group), not a label;
- **multi-select:** shows paste-order numbers on the chosen clips;
- Ctrl+1–9 hint glyphs on the first nine.

**Footer:**
- **Left:** the sync caption with a 6 px dot, e.g. "Pixel 8 · synced 2 s ago". It switches to the warning hue and words when the phone stops acknowledging; with no phone it reads "No phone paired · Pair".
- **Right:** the selected clip's **primary action** (Paste ↵), **one type-specific secondary** (for example Open link, Copy hex, Send to phone), and "Actions Ctrl K".

**The layouts, each a view of that one anatomy.** Four are selectable (Cards, Mosaic, Sectioned, Spotlight). Vertical is what the panel becomes when docked left or right:
- **Cards** (default): a horizontal strip. Model it on Paste's strip and Copyous.
- **Mosaic:** masonry by aspect ratio. Model it on PastePal's grid.
- **Sectioned:** sections that *mean* something (Pinned, Today, Earlier, From phone; never type buckets). One leading slot (favicon, thumbnail, swatch dot or glyph), and at most two right columns (source, time). Model it on Raycast's Pinned / Most recent.
- **Spotlight:** a list plus a detail pane. The pane holds a large preview and an information block: source app, type, size, times copied, first and last copied, **sync state** ("Not delivered · phone offline · will retry"). One filled primary button. No empty two-thirds. Model it on Raycast and Alfred.
- **Vertical** (the column): single-line rows with middle truncation, plus a one-line metadata capsule for the selected row. Model it on Maccy and Pastebot.

**Panel states to show:**
1. Typing with two tokens applied, and match highlights.
2. **Ctrl+K action palette** over the panel, listing each action with its shortcut. It includes paste, paste as plain text (Shift+Enter), copy only (Ctrl+Enter), favourite, edit, delete, send to phone, pick colour from screen, take screenshot, and the per-type custom actions.
3. **Preview** (Space with an empty query, or Ctrl+Space), including **colour detail**: HEX, RGB, HSL, OKLCH, shades, a contrast check, and copy-as.
4. **Edit before paste:** an editor sized to the content, with Cancel / Save, and **Save & paste** as the one filled button.
5. **Multi-select bar:** n selected, Paste all (in order), Merge (into a new clip), Send to phone, Delete (keeps pinned and favourites), Clear.
6. **Incognito** as an obvious but calm panel state, with its **auto-off countdown** ("Resumes in 4:12") and "Resume capture".
7. **Empty states:** first run (no history, with a one-line hint of what to do), no results, and nothing for this filter.
8. **File transfer:** in-flight transfers as compact progress rows, up to 4 at once (name, direction, size, progress, cancel), plus a failed state. A received file becomes a normal clip tagged with its phone. Show the 10 MB limit at the Send action.
9. **Delivery failed** (sync), both in the footer caption and in the detail pane, with retry.
10. **Screen-share active:** 2FA codes masked, with a short reason. Masked secrets stay masked regardless.
11. **Onboarding hints** (first-run tips) and the **shortcuts sheet** (an overlay listing every key, opened with `?`).
12. **Toasts:** short confirmations (merged, sent, copied as HEX, picked a colour…), 2.4 s, bottom-right, ok or warning tone.

### B. Settings, inside the panel and laid out for a wide, short canvas
Use two or three columns of grouped label–control pairs, not one stretched column. Write the copy for people ("Shortcuts", not "Hotkeys (rebindable)").

The sections, the same set as v0.4.2:
- **General:**
  - sound on copy, notifications on copy;
  - link previews (with a note that turning them on contacts sites);
  - auto-sync to phone, accept clips from phone;
  - history size (50–10 000), and **Clear history** (asks first, keeps favourites);
  - launch at login;
  - crash reports;
  - skip copies password managers flag as sensitive;
  - incognito auto-off (1, 5, 15, 30 or 60 min).
- **Shortcuts:** every rebindable chord (open panel, paste last, incognito, pick colour, open codes, and the new take screenshot), each with a warning when it duplicates another Clippy chord or conflicts with a GNOME binding. Optional chords can be cleared.
- **Exclusions:** excluded apps (add/remove, count), plus detected password managers and authenticators offered as one-click "Exclude".
- **Layout:**
  - layout (4, plus Vertical when docked left or right);
  - density (compact / comfortable / spacious);
  - theme (auto / dark / light / OLED);
  - accent;
  - panel position (bottom / top / left / right);
  - translucent panel (dark and light only).
- **Devices:** paired phones (several), rename, unpair, details (paired date, last seen, key fingerprint), and **Pair a phone**.
- **Actions:** custom per-type actions (open URL, web search, shell command, save to file).
- **Two-factor codes:**
  - import, add, manage;
  - "Clear clipboard 30 s after pasting a code";
  - masking;
  - keyring status.
- **About:**
  - version and update status, with Check now and Check daily;
  - build details (commit, runtime, GNOME extension version).

### C. Pairing (desktop side)
- **Opens from:** the footer's "Pair", the first-run empty state, Settings → Devices, and Ctrl+K.
- QR plus a fallback text code (groups of 4).
- States: waiting, connected, failed, expired (with a QR timer).
- Pairing a second phone while one is already paired.

### D. Two-factor codes (the Codes segment)
- **Code card:**
  - issuer icon or monogram, issuer, account;
  - the code in large mono, grouped `123 456`;
  - a 30 s countdown that turns the warning hue under 5 s, showing the next code;
  - pinned codes first, Ente tags as quiet text.
- **States:**
  - normal and under 5 s;
  - "Pasted · not saved to history";
  - masked (screen share);
  - empty, with "Import from Ente Auth" and "Add manually".
- **Variants:** **HOTP** (no timer, "Next code", counter) and **Steam** (5-character).
- **Import from Ente Auth:**
  1. Choose a file (drop, browse, or paste). Helper text: "In Ente Auth: Settings → Data → Export codes".
  2. Password, for encrypted exports, then a deliberate ~3–5 s "Decrypting…". Errors: wrong password, unrecognised file, file too large, no system keyring.
  3. Review with checkboxes, e.g. "42 codes · 3 in Ente's trash skipped · 2 already in Clippy".
  4. Done, with an offer to delete the plain export file.
- **Share link:** if someone pastes an Ente share link, explain inline that it can't be imported (it only carries temporary codes).
- **Add manually:** an `otpauth://` URI or a typed secret, with a live preview.
- **Manage list:** rename, delete, pin, reorder.
- **Reassurance:** codes never enter clip history and never sync to the phone. Say this somewhere tasteful.
- **No Shield icon and no tinted "2FA" badge.** Use a digits or clock glyph, or none.

### E. Screenshot tool (new)
A separate **editor window**, the one exception to "everything in the panel". It's sized to the shot, at most about 1200×800, with a 52 px toolbar:
- Pen and Highlighter, as a segmented control with P and H hints;
- 4 colour swatches;
- Undo (Ctrl+Z);
- Save (Ctrl+S, saved next to the original);
- **Copy**, the one filled button (Enter copies and closes).

Esc closes. The canvas shows the shot fitted, with a precise cursor.

**States:** fresh, drawing, a highlighter stroke over text, "Copied", "Saved to …".

**Ways in:** "Take screenshot…" in the top-bar menu, the Ctrl+K palette, and an optional hotkey.

### F. GNOME top-bar indicator
- **Icon states:** normal, incognito, not running.
- **Menu:**
  - Toggle Clippy panel;
  - Paste last clip;
  - Toggle incognito;
  - Take screenshot…;
  - a status line (connected / Clippy not running);
  - a separator, then **Quit Clippy**, greyed out when Clippy isn't running.

## 5. Constraints
- **Keyboard:** every action needs a keyboard path, and everything shows a focus state.
- **Proposed keymap:**
  - typing filters;
  - Enter pastes, Shift+Enter pastes plain, Ctrl+Enter copies only;
  - Ctrl+1–9 picks;
  - Space or Ctrl+Space previews;
  - Ctrl+K opens actions, Ctrl+P the type menu;
  - Alt toggles All / Favourites;
  - Ctrl+S favourite, Ctrl+E edit, Del delete, Ctrl+Shift+S send to phone, Ctrl+U reveal;
  - Ctrl+click or Shift+↑/↓ multi-selects;
  - Esc clears, then dismisses.
- **Letter keys:** v0.4.2's single-letter actions (F favourite, P pin, E edit, O open link, M merge, N next code, I import) and Ctrl+P (pair) must move to chords or Ctrl+K, so typing can always search. None of them is removed.
- **Sub-views keep their keys:** in colour detail, 1–4 copy HEX/RGB/HSL/OKLCH; in Settings, ↑/↓ change section.
- **Size:** everything except the screenshot editor lives inside the 380 px strip or the 420 px column. It must work from 1440 to 2560 wide.
- **Built in Flutter:** design for a small custom widget set.
  - No Material look: no ink ripples, no tonal surfaces, no default chips or FilledButtons, no purple seed colour.
  - Large previews are decoded only at the size shown, so don't design anything that depends on full-resolution images in the panel.
- **No illustrations** and no marketing hero inside the panel.

## 6. Deliverables
1. **A design-system page:**
   - tokens for OLED + Bone, then the Dark, Light and non-Bone-accent variants;
   - the type ramp in the system font, spacing, and radii;
   - **components:** search field with tokens, segmented control, card or row per content type × each state, meta line, action bar, Ctrl+K palette, right-click menu, key-hint caption, toggle row, input, select, buttons (one filled primary, text secondaries), progress row, banner, toast, empty state, sync caption with dot, overlay scrollbar.
2. **Panel frames** at 2560×380 and 1920×380 (OLED): all five layouts (Vertical at 420×1440) and every panel state in §4A, plus Cards in Dark, in Light, and with one non-Bone accent.
3. **Settings:** every section in §4B, at 2560×380.
4. **Pairing,** in §4C.
5. **Two-factor codes:** every state and flow in §4D.
6. **Screenshot editor:** the states in §4E.
7. **The GNOME indicator:** icon states and the menu.

## 7. Out of scope
- the Android app (unchanged);
- the landing site;
- the app icon and brand;
- Windows- and macOS-specific frames (Windows comes later; keep the tokens portable);
- cloud sync and accounts.

## 8. Attached screenshots (the v0.4 "before", OLED)
- `v04-cards.png`, `v04-mosaic.png`, `v04-sectioned.png`, `v04-spotlight.png`: the v0.4 layouts this pass replaces.
- `panel-edit-pane.png`, `panel-empty-no-results.png`: the edit pane and the empty state.
- `settings-*.png`, `02-settings.png`: Settings today. Its sparse single column is the problem to fix.
- `panel-layout-spotlight.png`: 0.3's Spotlight, with placeholder text and raw IDs (the "unfinished" tells).
