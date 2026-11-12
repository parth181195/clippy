# Flutter desktop roadmap: Linux 0.5, then Windows 0.6

| | |
|---|---|
| **Spec** | [`../specs/2026-11-05-flutter-desktop-design.md`](../specs/2026-11-05-flutter-desktop-design.md) |
| **Feature checklist** | [`../specs/2026-11-06-flutter-parity-inventory.md`](../specs/2026-11-06-flutter-parity-inventory.md): 334 rows from v0.4.2 |
| **Look** | [`../specs/2026-11-06-claude-design-brief.md`](../specs/2026-11-06-claude-design-brief.md): mockups made in Claude Design (M0) |
| **Rule** | Every inventory row is assigned below to exactly one place. A milestone is done only when every row assigned to it is ticked in the inventory: done, or replaced on purpose as listed under "Changed on purpose". `python3 docs/superpowers/plans/roadmap_check.py` fails if any row is missing or appears twice. |

## Milestones

Each milestone gets its own plan, written when the one before it lands, so it can use what was learned.

| # | Milestone | Ships | Needs |
|---|---|---|---|
| M0 | **Mockups** in Claude Design, from the brief | Approved frames for every surface | Owner review |
| M1 | **Foundation**: [plan 1](2026-11-06-flutter-desktop-01-foundation.md) ✓ | Capture into the existing DB, the D-Bus contract, the panel on the pointer's monitor, a bare strip, paste, and the memory gate | — |
| M2a | **The panel, v2**: [plan](2026-11-06-flutter-desktop-02a-panel.md) ✓ | Cards with the stage, search with type tokens, favourites/pins/delete, paste modes, edit before paste, multi-select, the Ctrl+K palette and right-click menu (running custom actions), footer, toasts, empty states, onboarding tips, shortcuts sheet. Colour detail is M3 | M0 (Panel v2), M1 |
| M2b | **Layouts, themes and Settings**: [plan](2026-11-06-flutter-desktop-02b-layouts-settings.md) ✓ | Mosaic, Sectioned, Spotlight and Vertical; themes, accent, density, position, translucency; Settings (designed by Claude in v2's style), Shortcuts with GNOME binding upkeep, editing custom actions | M2a |
| M3 | **Privacy, colour, links, sound**: [plan](2026-11-07-flutter-desktop-03-privacy-colour-links.md) ✓ | Incognito, exclusions UI, masked secrets, screen-share, colour detail and picker, link previews, sound and notifications | M2 |
| M4 | **Two-factor codes**: [plan](2026-11-07-flutter-desktop-04-two-factor-codes.md) ✓ | Every 2FA capability, safeStorage-compatible secrets, Ente import | M2 |
| M5 | **Pairing, sync, file transfer**: [plan](2026-11-07-flutter-desktop-05-pairing-sync.md) ✓ | Wire-compatible sync with phone 0.3.1 and `mobile/` 0.4.0, visible delivery failure, secrets never sync | M2 |
| M6 | **Screenshot tool**: [plan](2026-11-07-flutter-desktop-06-screenshot.md) ✓ | Capture → pen/highlighter → copy or save (spec §7) | M2 |
| M7 | **Housekeeping and ship 0.5**: [plan](2026-11-07-flutter-desktop-07-housekeeping-ship.md) ✓ | Extension upkeep, autostart, update check, crash reports, About, packaging as `clippy` 0.5.0, the upgrade test, the 24 h soak | M1–M6 |
| 0.6 | **Windows** | The `W` rows, with a real PC or VM | 0.5 |

M3, M4, M5 and M6 are independent once M2 lands; they can run in any order or in parallel.

## Where every inventory row goes

- **M1:** P01-01, P01-02, P01-03, P01-04, P01-05, P01-06, P01-07, P01-08, P01-09, P01-10, P01-11, P01-12, P01-13, P01-14, P01-15, P01-16, P01-17, P01-20, P02-13, P02-15, P02-17, P02-18, P03-01, P03-02, P03-03, P03-04, P03-05, P03-06, P03-07, P03-32, P04-01, P04-04, P04-05, P04-06, P04-07, P04-08, P06-06, P06-09, P06-10, P06-11, P13-04, P13-05, P13-07, P13-08, PX-01, PX-02, PX-28, PX-29, PX-30, PX-31, PX-33, PX-34, PX-35, PX-36, PX-37, PX-38, PX-39, PX-40, PX-41, PX-42, PX-43, PX-44, PX-45, PX-46, PX-47, PX-48, PX-49, PX-50, PX-51, PX-52, PX-53, PX-54, PX-55, PX-56, PX-57, PX-58, PX-59, PX-60, PX-61, PX-62, PX-63, PX-64, PN-01, PN-02, PN-03, PN-04, PN-12
- **M2a:** P01-19, P02-01, P02-02, P02-03, P02-04, P02-05, P02-06, P02-07, P02-08, P02-09, P02-10, P02-11, P02-12, P02-14, P02-16, P02-20, P02-21, P03-08, P03-10, P03-21, P03-22, P03-23, P03-24, P03-25, P03-26, P03-27, P03-28, P03-29, P03-30, P03-31, P03-33, P04-02, P04-03, P04-09, P04-10, P04-11, P04-12, P04-13, P04-14, P04-16, P05-01, P05-02, P05-03, P05-04, P05-05, P05-06, P05-07, P05-08, P05-09, P05-10, P05-11, P05-12, P05-13, P05-14, P05-15, P05-16, P05-17, P14-08, P14-09, P14-10, P14-11, PX-15, PX-16, PX-18, PX-19, PX-20, PX-21, PX-25, PX-32, PX-65
- **M2b:** P02-19, P03-09, P03-11, P03-12, P03-13, P03-14, P03-15, P03-16, P03-17, P03-18, P03-19, P03-20, PX-05, PX-06, PX-07, PX-08, PX-09, PX-10, PX-11, PX-12, PX-14, PX-22, PX-23, PX-24, PN-05, PX-17
- **M3:** P01-18, P06-01, P06-02, P06-03, P06-04, P06-05, P06-07, P06-08, P06-12, P07-01, P07-02, P07-03, P07-04, P07-05, P07-06, P07-07, P07-08, P07-09, P07-10, P08-01, P08-02, P08-03, P08-04, P08-05, P08-06, P08-07, P08-08, P08-09, P10-01, P10-02, P10-03, P10-04, PN-07, PN-10, PN-11
- **M4:** P09-01, P09-02, P09-03, P09-04, P09-05, P09-06, P09-07, P09-08, P09-09, P09-10, P09-11, P09-12, P09-13, P09-14, P09-15, P09-16, P09-17, P09-18, P09-19, P09-20, P09-21, P09-22, P09-23, P09-24, P09-25, P09-26, P09-27, P09-28, P09-29, P09-30, P09-31, P09-32, P09-33, P09-34, P09-35, P09-36, P09-37, P09-38, P09-39, P09-40, PN-14
- **M5:** P11-01, P11-02, P11-03, P11-04, P11-05, P11-06, P11-07, P11-08, P11-09, P11-10, P11-11, P11-12, P11-13, P11-14, P11-15, P11-16, P11-17, P11-18, P11-19, P11-20, P11-21, P11-22, P11-23, P11-24, P11-25, P12-01, P12-02, P12-03, P12-04, P12-05, P12-06, P12-07, P12-08, P12-09, P14-13, P04-15
- **M6:** none (a new feature with no v0.4.2 rows; spec §7 is its checklist)
- **M7:** P13-01, P13-02, P13-03, P13-06, P13-09, P13-10, P13-12, P14-01, P14-02, P14-03, P14-04, P14-05, P14-06, P14-07, P14-12, PX-03, PX-26, PN-06, PN-08, PN-09, PN-13
- **0.6 (Windows):** P13-11, PN-21, PN-22, PN-23, PN-24, PN-25, PN-26, PN-27, PN-28
- **Stays on Electron (macOS):** PN-16, PN-17, PN-18, PN-19, PN-20
- **Not carried (dev-only, dead, or Electron-internal):** PX-04, PX-13, PX-27, PN-15

Some rows carry a macOS or Windows part as well as Linux, e.g. P03-01's default hotkeys, P13-11's tray, PN-28's keyring. Their Linux part lands in the milestone above; the Windows part is rechecked in 0.6.

## Changed on purpose (each row is ticked as "replaced" when the change lands)

| Rows | v0.4.2 | 0.5 | Basis |
|---|---|---|---|
| P02-05, P02-06, P02-07, P02-08 | A chip row with whole-history counts; Tab cycles types | Filter tokens in the search box, Ctrl+P type menu, Backspace removes the last token, All / Favourites / Codes segmented control. The count shows only on the active filter and in the placeholder | Spec §10 (owner) |
| P03-21, P03-22, P03-25 | Wordmark, chips and three icons in the header; caps type badge on cards | No wordmark. Header carries search, segments, incognito and settings. The colour picker moves to Ctrl+K. Code shows its guessed language as one dim lowercase word | Spec §6 (owner) |
| P03-24, P14-09 | Footer key-hint legend | The action bar (primary, one type-specific secondary, "Actions Ctrl K"). The shortcuts sheet (P14-08) stays | Spec §10 (owner) |
| P04-03 | Shift+Enter = Ctrl+Shift+V for terminals | Shift+Enter = paste as plain text. Terminals still get Ctrl+Shift+V automatically (P04-04). "Paste with Ctrl+Shift+V" stays reachable in Ctrl+K **[my call]** | Spec §10 (owner) |
| PX-17, PX-18, PX-20, single-letter keys in P02/P04/P05 | Ctrl+P opens Pair. Letters F, P, E, O, M, N, I act when search isn't focused | Typing always searches. Every letter action moves to a chord or Ctrl+K, and none is removed. Pair is in Ctrl+K and the footer. Keymap per the brief §5 **[my call]** | Spec §10 (owner) |
| P03-26 | Hover quick bar with five buttons | Actions show on hover or selection in the action bar, per the M0 mockups; same five actions | Spec §6 (owner) |
| P14-07, PX-57 | The crash-report choice is saved but never read back, so it resets to on | Read it back and keep the user's choice | Spec §4.1 part 14 (owner) |
| P12-07 | The transfer "failed" state is never sent | Send it, alongside sync's visible delivery failure | Spec §10 (owner) |
| P09-25 | An undecryptable secret shows "------" | "Needs re-import" | Spec §5.2 |
| Empty-state text in P12 | Says 100 MB | Says 10 MB, the real cap | Bug |
| P02-10 | Footer count "N items" / "X of N" | The count is in the search placeholder ("Search 214 clips…") | Panel v2 (owner) |
| P02-14 | Pinned label and top stripe | Pins are a leading group closed by a hairline; the hover bar's pin glyph shows the state | Panel v2 (owner) |
| P02-16 | Deleting a pinned or favourite clip is refused silently | Refused with a toast that names Shift+Del **[my call]** | Brief §5 "a disabled action says why" |
| P02-20 | "now", "Nm", "Nh", "Nd" | "Just now", "13 min ago", "3 h ago", "Yesterday", a weekday, then a date | Panel v2 (owner) |
| P03-10 | Card widths 184/216/248 by density | A width per type, images by aspect (extract §3.2.1); density arrives with M2b | Panel v2 (owner) |
| P03-23 | Sub-views swap the header for Back and a breadcrumb | Edit keeps the search header (S5) | Panel v2 (owner) |
| P03-30 | Built-in icons for known apps | A letter tile in the app's colour, which also tints the card's band | Panel v2 (owner) |
| P03-33 | Eight views | M2a has list and edit; settings (M2b), colour (M3), pair (M5) and the codes views (M4) arrive with their milestones | Roadmap order |
| P04-12, P04-13 | Paste all and merge join the chosen clips in list order | In the order they were chosen: the numbers on the cards are the paste order (S6). A Shift range joins in list order | Panel v2 (owner) |
| P04-10, P04-11 | Check circles on every card; a floating "N selected" bar | Order badges on the chosen cards; the footer becomes the multi-select bar | Panel v2 (owner) |
| P05-03 | Badge, source, "copied X ago", counts, "Saving adds an edited copy…" | "13 min ago · you're editing a copy, and the original stays in history"; "2 lines · 184 characters" | Panel v2 (owner) |
| P05-07 | Spell-check on for text | No spell-check: Flutter on Linux has no spell-check service **[my call]** | Platform |
| P05-10 to P05-13, P05-15 | Image backdrop and browser crop; syntax colours; colour swatch + `rgb()`; 8 text lines | Images always contained; monochrome code with a 500-weight head word; the colour fills the card with its hex; 9 lines at 15/22 | Panel v2 (owner) |
| P05-11 | Favicon and title when fetched | M2a draws the previews-off look (monogram, domain, path); M3 adds previews | Roadmap order |
| P14-08 | Groups Clips, Select, Codes, Panel, Global | Find, Move and pick, Paste, Clip, Phone and codes, Everything else; the global chords join "Everything else" **[my call]** | Panel v2 (owner) |
| P14-10, P14-11 | "Your clipboard history starts here…"; seven per-type empty states | First run, no results, nothing for this filter (S8–S10); the chord comes from settings | Panel v2 (owner) |
| PX-19, PX-21 | List keys ignored while the search box has focus; Esc hides at once | Search always has focus and list keys always work; Esc clears the multi-selection, then the search and token, then hides | Panel v2 (owner) |
| PX-65 | Badge, Btn, FilterChip, IconBtn, Kbd, Switch, Select… | v2's primitives: key hints, text and primary buttons, icon buttons with tooltips, popovers, dots; Switch and Select arrive with Settings (M2b) | Panel v2 (owner) |
| P03-09, P03-14 | Vertical is a fifth layout with its own compact cards | Docked left or right the panel is always the column, whatever the layout setting, with v2's one-line rows, the capsule under the selected row and the two-row header and footer (X§3.12); the picker shows why it's off | Panel v2 (owner); plan 2b Call 9 |
| P03-11 | A 620 px focus pane beside compact cards | A 520 list, the selected clip large on the inverted surface, and an information block with Paste and the type's secondary. Copy counts, first and last copied and delivery aren't stored, so those rows aren't shown | Panel v2 (owner); plan 2b Call 7 |
| P03-12 | Today and Earlier columns | Pinned, Today, Earlier and From phone, empty ones left out; one Results column while searching | Panel v2 (owner); plan 2b Call 6 |
| P03-13 | A 2-row grid of 118 px columns with spans by type | Cards of v2 at 131 px, packed densely in list order with pinned clips apart; tall images and long text span both rows | Panel v2 (owner); plan 2b Call 8 |
| P03-15 | Density changes only the Cards layout's card width | It scales every layout: card widths ×0.88 / ×1.12, list rows 28 / 32 / 40 | Plan 2b Call 5 **[my call]** |
| P03-16 | Auto reads the OS scheme only when settings load or save | Auto follows the OS live: OLED when dark, Light when light | Plan 2b Call 4 **[my call]** |
| P03-17 | Coral is the default accent | Bone (no accent) is the default; v0.4.2's presets keep their values, and a 0.5 choice is stored in `ui_accent` | Panel v2 (owner); plan 2b Call 3 |
| P03-20 | A transparent window with a blurred scrim | An RGBA visual and the panel drawn at 92%, no blur (GTK can't blur behind a window); not for OLED; still applies at the next start | Plan 2b Call 10 |
| PX-06, PX-07 | "Hotkeys", Rebind, and optional chords that can't be cleared | "Shortcuts" with people's names for each chord, Change, and Clear on the optional ones | Brief §4B; plan 2b Call 11 |
| PX-14 (Add) | A command line is kept whole as the program's name, so `tr a-z A-Z` can't run | It splits on spaces into the program and its arguments, still without a shell, the clip last | Bug **[my call]** |
| PX-15 | A clip starting with `-` reaches the command as an option | The first run asks ("“<label>” would take this clip as an option. Run it again to go ahead."); the same action on the same clip within 10 s runs. `--` isn't added: xdg-open doesn't take it | The owner, 2026-11-07; plan 8 Call 3 |
| PX-23 | Eight sections | M2b's four (General, Shortcuts, Layout, Actions); Exclusions (M3), Two-factor codes (M4), Devices (M5) and About (M7) arrive with their milestones | Roadmap order |
| P06-01, P06-02 | A header eye button; a striped banner with "Capture paused · sync off" | The header's incognito pill; S7's banner with "Resumes in m:ss" and Resume capture; 232 px cards; the footer reads Capture paused | Panel v2 (owner); plan 3 Call 2 |
| P06-02 (Resume) | A copy made during incognito is captured on the first poll after resuming | Resume marks what's on the clipboard as seen; nothing is read while paused | Bug **[my call]** |
| P06-03 | The auto-off duration is read once at start | Read each time incognito turns on | Plan 3 Call 1 **[my call]** |
| P06-12 | Screen sharing masks 2FA codes | M3 keeps the state and refuses Ctrl U reveals while sharing; M4 masks codes while sharing | Roadmap order |
| P07-01–P07-06 | Opened with E or Edit; a breadcrumb; `rgb(r, g, b)`; shades light to dark; contrast on white and ink; hex clips only; copies probably captured again | S4's colour detail: Space or Ctrl+Space (and Ctrl E); formats in v2's style; shades dark to light; contrast on black and white; Copy as; `rgb()`/`hsl()` clips open; copies are Clippy's own and never captured | Panel v2 (owner); plan 3 Call 6 |
| P07-08 | The header pipette | Ctrl+K "Pick colour from screen" and colour detail's Pick another (Panel v2 drops the pipette) | Panel v2 (owner) |
| P08-08 | The card shows the favicon and title | A tile in the favicon's colour with a white letter, the domain at 12, the title at 16/22/500 (X§3.2.1); titles hide at once when previews are turned off | Panel v2 (owner); plan 3 Call 8 |
| (new) Masked secrets | — | Secret-looking text or code is masked behind Ctrl U and never syncs (M5 reads the same predicate) | Survey quick win; brief §4A |
| P09-01, P09-04 | A Codes chip with a count; cards with a countdown ring and brand colours | The header's third tab (All / Favourites / Codes; Alt cycles), the count in the footer's "x of y codes"; v2's 248 × 232 card: a 2 px countdown bar, mono 34/600, a monogram in a hashed colour from v0.4.2's palette | Panel v2 (owner); plan 4 Call 3 |
| P09-10, P09-11, P09-12, P09-16, P09-35, P09-36 | Single letters in Codes and Manage (P, N, M, I), a pencil and drag in Manage, N and I keycaps that do nothing there | Chords, with typing always searching: Ctrl Shift P pin, Ctrl N next, Ctrl M mask, Ctrl Shift A add, Ctrl Shift O import, Ctrl Shift E manage; F2 renames, Alt ↑/↓ moves (within pinned or unpinned); Add and Import work from Manage | PX-18/PX-20; plan 4 Call 2 |
| P09-10 | Every card but the focused one blurred, "Focus to reveal" | `••• •••` and "Select to reveal"; screen sharing forces it with "Masked: screen sharing" in the note bar | Plan 4 Call 4 |
| P09-21 | The form offers fewer digits and periods than the parser takes | Every digit count the parser takes is offered | Quirk fixed **[my call]** |
| P09-27 | Drop, click or O to browse (main's GTK chooser), or paste | A chooser inside the flow (a path field and the five newest ~/Downloads `.json`/`.txt`), or pasted text; no drop (Flutter needs a plugin for file drops) | Plan 4 Call 5; Task 6 ruling |
| PN-14 | `gnome_libsecret` and `kwallet`/`kwallet5`/`kwallet6` accepted | The Secret Service only (KWallet 6 can serve it; KWallet's own API isn't read); none, or a locked v0.4.2 item, is no keyring | Plan 4 Call 1 |
| P11-08 | bonjour-service answers on 5353 with every address (docker0's too) | `_clippy._tcp` through Avahi on the system bus, same name, port and TXT; without Avahi, sync still works by the QR's address | Plan 5 Call 1 |
| P11-07 | `ws` on 43117; a first frame no key opens is left open; a keyed session re-keys | A guarded dart:io server: strangers cut at 64 KiB, 10 s or as the 9th; closed with 1008; no re-keying; pings notice a dead phone in 20 s; writes at the socket's pace | Plan 5 Call 2 |
| P11-02, P11-24 | A fresh random id and key in every QR; the first private address (docker0's possible) | The desktop's own `device_identity` in the QR (re-pairing replaces, no duplicate); the default route's interface, never Docker, libvirt or a VPN; no address or a taken port says why | Plan 5 Call 4 |
| P11-05, P11-09, P11-17 | Any HELLO while a code waits pairs (a paired phone lost its key); no signature accepted; refusals silent; UNPAIR trusts `from` | Only the code's key pairs; a signature within 300 s is required once a key is stored; refusals close and say why; only keyless legacy rows heal; UNPAIR forgets the session's phone | Plan 5 Call 5 |
| P11-22 | 2FA codes and uncaptured clips never sync | Plus secret-looking clips, by the panel's own mask rule, everywhere a clip leaves | Plan 5 Call 6; spec §10 |
| P12-07, P11-19, P11-20 | The failed state is never sent; a send to a dead socket is lost | In-flight for two pings; no close from the phone → back to the outbox, "not responding", Retry; "Sent", never "Delivered" | Plan 5 Call 7; spec §10 |
| P12-02, P12-04, P12-08 | Images go to every phone; offers aren't checked; files stored as "from phone" | To the chosen phone only; a file keeps its name; offers checked; stored from that phone with a native thumbnail; every failure has words and Retry | Plan 5 Call 8 |
| P11-21 | THEME on settings load and save | Also after each HELLO and on an OS theme change; Bone sends no accent; Auto resolves to oled | Plan 5 Call 9 |
| P11-01, P11-04, P11-15, P11-18, P12-05, P12-09 | v0.4.2's Pair view (QR + typed code), Devices cards, footer chip, transfer banner | v2's Pair view (no typed code: no phone can enter one), Devices rows, the sync caption and the transfers pane | Plan 5 Call 11 |
| P12-01, P12-06, P04-15 | Ctrl+S sends; Esc cancels a transfer | Ctrl Shift S (Ctrl S is Favourite); × or Ctrl K cancels; Esc hides | Plan 5 Call 12; PX-21 |

## Spec wording corrected to match v0.4.2 (parity wins) **[my call]**

The inventory found four places where spec §4.1 describes more than v0.4.2 does. Parity means matching the code, so 0.5 matches v0.4.2 and the spec text is corrected:
- **P01-13:** local copies never become `file` clips; files arrive only from the phone.
- **P04-02:** a click selects; Enter (or a double-click on codes) pastes.
- **P08-07:** link previews fetch the title and favicon, never `og:image`.
- **P03-09:** four layouts are selectable; Vertical is what the panel becomes when docked left or right.

## Rows to watch (the inventory's "most at risk")

- **P03-08:** the panel keeps its view, search, filters and selection between opens. M1's memory release unmounts the panel, so M2 must hold that state outside the widget tree.
- **P09-08 and P09-09:** a code written to the clipboard is never captured, and the clipboard is cleared only if it still holds that code. M4 uses `ClipboardWatcher.ignoreText` (plan 1, Task 5).
- **P01-17, P02-01, P02-15:**
  - re-copying doesn't reorder history;
  - the panel lists at most 500;
  - pins don't protect from pruning.
- **P11-02, P11-08 to P11-10, P11-12, P11-19, P11-21:** sync wire details. M5 replays the same scripts against Electron v0.4.2 first.
- **PX-03, PX-10 to PX-12, PN-09:**
  - the `clippy.desktop` id;
  - `gtk-launch clippy`;
  - the legacy-binding purge with its 500 ms re-arm.

  The Flutter package must install the same desktop-file id.

## Packaging notes for M7

All landed in the 0.5.0 package (plan 7 Task 8; `check-deb.sh`).

- **Screenshots (M6):** Recommends `xdg-desktop-portal-gnome` (GNOME's picker; without a portal, Take screenshot says "Screenshots need the desktop portal"). The extension is 0.5.0 (Introspect for the menu item); M7's extension upkeep installs it. The 24 h soak's 50 screenshots run as `CLIPPY_MEM_SHOTS` (tool/mem/run.sh `--shots`) with longer rests.
- **Sync (M5):** `libsodium23` serves sync too (secretbox, ed25519); `avahi-daemon` is a Recommends: without it phones still connect by the QR's address.
- **Native libraries loaded at run time (M4):** `libsodium23` (Ente import's Argon2id and XChaCha20-Poly1305 secretstream) and `libssl3` (`libcrypto.so.3`, safeStorage's AES-128-CBC) go in the package's Depends. Codes also need a Secret Service (gnome-keyring, or KWallet 6 serving it): a Recommends. Without one, codes say "No system keyring".

## D-Bus contract additions (additive only)

Spec §5.1 promises the same extension and contract for 0.4.x and 0.5. Each addition below has to keep that true.

- **M6 adds `io.clippy.App.TakeScreenshot()`** for the top-bar menu's "Take screenshot…". ✓ Landed (plan 6 Task 7); no `CaptureArea` (Task 8 not built).
  - **Effect on old apps:** Electron 0.4.x answers UnknownMethod, so the extension shows the item only when the app's introspection lists the method (Introspect on each menu open and with the status check; `make -C extension test`).
  - **Effect on tests:** plan 1's "exactly the v0.4.2 methods" test, and `tool/it/dbus.sh`'s method list, gained this name in M6.

## Carried from plan 1's final review (deferred minors)

Each lands in the milestone named; its plan must include it.

| Finding | Milestone |
|---|---|
| Holding Enter pastes more than once (key-repeat reaches the paste) | M2a ✓ (plan 2a Task 8: no repeats on action keys) |
| Paste takes ~620 ms Enter → chord vs ~320 ms in Electron: overlap the clipboard write with the memory release | M2a ✓ (plan 2a Task 1: 325 ms) |
| Calls between claiming `io.clippy.App` and exporting the object fail; export first or queue (main.dart) | M2a ✓ (plan 2a Task 1: exported at once, calls wait) |
| An image already on the clipboard at launch is never captured (v0.4.2's first poll did) | M2a ✓ (plan 2a Task 1) |
| Reads queue without limit and have no timeout; an xclip-style INCR owner stalls the queue up to GTK's 30 s | Plan 8 ✓ (Task 1: one read waits at most, every call times out; capture.sh's stuck owner: the next copy lands in 134 ms, where it waited for GTK's 30 s) |
| Ownership is checked once per read, not again before the image read; native readText/readImage should return null while owned | Plan 8 ✓ (Tasks 1–2: checked again before the image read; capture's reads ask for foreign data, refused when asked and when it arrives; 2FA's clear and Ente import still read Clippy's own) |
| Screenshots are re-encoded on the GTK main thread and hashed twice in Dart | M6 ✓ (plan 6 Task 2: a GTask decodes and hashes once; a text read during a 2560×1440 image read answers in 9 ms) |
| clipboard.sh's native-heap check flakes: after two 2560×1440 reads the `[heap]` keeps 8–9 MB usually and ~20–24 MB sometimes, on plan 1's build too (found in plan 2a, Task 13). Find why `malloc_trim` sometimes keeps it, then tighten the check | Plan 8 ✓ (Task 6: nothing was kept. The "start" sample came before start-up's own ~15 MB of growth, and single samples swing ~5 MB. Medians of settled samples show 0 ± 2 MB; the check is now ≤ 4 MB, plus malloc's mmapped blocks, where the large buffers have lived since the 128 KB threshold. A leaked raw buffer fails it at +18 MB) |
| paste.sh's "own write not captured" check can't fail (dedupe keeps the count at 1): paste an image with a different encoder | M2a ✓ (plan 2a Task 1: counts reads instead) |
| Three wrong comments: clipboard_channel.cc (same-owner re-own), session.sh and the Task 4 note (mutter bridging, unverified) | M2a ✓ (plan 2a Task 1; the ledger note went with plan 1's workspace) |

## Carried from plan 2a's final review (deferred minors)

| Finding | Milestone |
|---|---|
| `open_clip` falls back to a shared `/tmp` when `XDG_RUNTIME_DIR` is unset (symlink risk), ignores `chmod`'s result, writes synchronously, and main doesn't catch its `FileSystemException` | M2b ✓ (plan 2b Task 1) |
| `run_action`'s stderr decoder throws on non-UTF-8 output, so that failure shows no "Action failed" toast | M2b ✓ (plan 2b Task 1) |
| Keys stay live behind the shortcuts sheet and the type menu (Enter pastes, Del deletes); the type menu has no click-outside dismiss | M2b ✓ (plan 2b Task 1) |
| Del deletes the selected clip even when Home or a click moved the caret inside a query | M2b ✓ (plan 2b Task 1) |
| The context menu's `choose()` indexes an empty list if its clip is pruned while it's open | M2b ✓ (plan 2b Task 1) |
| A long toast ("Action failed: …") has no width bound and overflows | M2b ✓ (plan 2b Task 1) |
| The merge toast counts images too; paste all with only images clears the selection silently | M2b ✓ (plan 2b Task 1) |
| Two stale comments (`chosenText`, the keymap's paste all) still say list order | M2b ✓ (plan 2b Task 1) |
| `saveEdited` throws when the original was pruned while editing | M2b ✓ (plan 2b Task 1) |
| `Settings.toRows` writes `ui_tip_step` from the start-up snapshot: saving Settings would reset the tip step | M2b ✓ (plan 2b Task 3: the store writes only changed keys, never ui_tip_step) |
| Enter on a Tab-focused button pastes the selected clip instead of pressing the button | M2b ✓ (plan 2b Task 1) |

## Carried from plan 2b's final review (deferred minors)

| Finding | Milestone |
|---|---|
| The Mesa legacy gate's slope check compares two single rounds, so one spike on r7 fails it (twice on 2d47fa6; 16 rounds plateau, r16 180). Comparing medians of three rounds would not | Owner's call (measurement rule) |
| Shortcut capture accepts Shift-only chords (Shift+A), as v0.4.2 does; GNOME would then take every capital A | M7 ✓ (plan 7 Task 7: refused, "Add Ctrl, Alt or Super"; changed on purpose) |
| A clip starting with `-` reaches a custom action's command as an option, as in v0.4.2 | Plan 8 ✓ (Task 3: asks first; changed on purpose) |
| Auto with a dark OS still asks for the RGBA visual: its memory without translucency (measured within budget) | M7 ✓ (accepted: measured within budget, plan 7 Call 10) |
| Settings, the sheet, the palette, the editor and empty states have no column (Vertical) design; they keep their strip forms | Plan 8 ✓ (Task 5: the sheet, editor, colour detail, tip, multi-select, incognito banner, codes and Manage codes have column forms; Settings, the palette and empty states already fit; `test/panel/column_test.dart` checks every surface at 420 px) |

## Carried from plan 3's final review

| Finding | Milestone |
|---|---|
| NVIDIA legacy memory sits at the 260 edge after M3 (about 4 MB of Dart garbage a major GC clears; see tool/mem/README.md) | M7 ✓ (plan 7 Task 11: the Linux embedder keeps a node for every semantics node it is sent; after 1026f6a sends the tree only to assistive tech, legacy r8 241, flat over 16 rounds, where it was 243 → 260 before) |
| Drop isn't supported in the Ente import (needs a plugin); a path, recent Downloads and paste cover it | Not planned for 0.5 (plan 7 Call 10) |

## Carried from plan 4's final review

| Finding | Milestone |
|---|---|
| The duplicate check misses a code added with no issuer (stored as its account or "Unnamed"); v0.4.2 has the same bug | M7 ✓ (plan 7 Task 7: compared as stored) |
| KeePassXC and a locked-at-login GNOME keyring were proven only against a fake Secret Service | The owner (plan 7: `upgrade.sh` proves a real gnome-keyring both ways; KeePassXC and a keyring locked at login need a real desktop) |

## Carried from plan 5's final review

Every critical, important and minor finding was fixed (6055db3, e0d308a). What's left:

| Finding | Milestone |
|---|---|
| A replayed HELLO for a keyless legacy row (v0.1's) can't be told apart: it sends no nonce. The phone's first HELLO stores its key, and nonces are checked from then on | Accepted (a window until that phone's first connect after upgrading) |
| The real-phone run: phone 0.3.1 and `mobile/` 0.4.0 against 0.5 on a LAN (the fake phone proves the wire only) | The owner (plan 7: `sync.sh` still matches its fixture) |
| Mesa with a phone paired sits near its 190 MB budget and swings about 15 MB a run. Plan 8 found the swing is one block of about 13 MB in malloc's mmapped blocks that follows the two 10 MiB transfers (one run with no transfer: no such block, r8 177). Plans 7 and 8 both fail the gate in 2 runs of 3 or more (193–200), so it's over budget, not near it | Accepted: the owner (2026-11-08) raised every memory limit to 300 MB (`run.sh`, `soak.sh`, spec §2); the slope rules still catch a leak |

## Carried from plan 6's final review

Every critical and important finding was fixed (f9c247b). What's left:

| Finding | Milestone |
|---|---|
| The fixed 128 KB mmap threshold costs an mmap per larger allocation; a 512 KB–1 MB threshold may do as well. Frame times on Mesa weren't measured | Owner's call |
| NVIDIA legacy's slope (243 → 255 over rounds 3–7; r8 257, under budget) | M7 ✓ (with plan 3's edge: 239 → 240 over rounds 3–15, observed after 1026f6a) |
| The editor's focus right after GNOME's picker, on a real session | The owner |

## Carried from plan 7's final review

Every critical, important and minor finding was fixed (22f8c55), and the leak the 1-hour soak found (1026f6a). What's left:

| Finding | Milestone |
|---|---|
| With a screen reader on (AT-SPI's IsEnabled or ScreenReaderEnabled), Flutter's Linux embedder still keeps a node for every semantics node it's sent (`fl_view_accessible.cc`, 3.41.2 and master): up to ~57 MB over a very long session | The owner (an upstream issue; drop the gate's cost when Flutter fixes it) |
| The real apt upgrade over an installed 0.4.x (`check-deb.sh` simulates dpkg's order in a scratch root) | Done by the owner, 2026-11-08: 0.4.2 → 0.5.0; the app, autostart, extension 0.5.0 and sync checked after (plan 8's Outcome) |
| The 24 h soak on the owner's PC (`tool/mem/soak.sh`; `--hours 1` passes here) | The owner |
| `--paired` NVIDIA's 8-round slope rule failed once on a Dart refill after a collection (r3 237 → r7 246, malloc flat); 16 rounds are flat (r16 252). It's the same single-round sensitivity as plan 2b's Mesa legacy row | Owner's call (measurement rule) |
| `clipboard.sh`'s decode-memory line still varies by run (kept 10–11 MB against 8), as since M3 | Plan 8 ✓ (Task 6: a measurement fault, not a leak; see plan 1's row) |
| The crash reporter and the update check were proven against fakes on loopback only (no network from tests); the first real Sentry report and GitHub check happen on an installed 0.5 | The owner (after publishing) |

## Not planned for 0.5 (ideas)

- **Screenshots captured inside the shell** (plan 6 Tasks 1 and 8): `SelectArea` and `Shell.Screenshot.screenshot_area` in the extension, avoiding the portal's saved file and clipboard copy. It gives up GNOME's window and screen modes, so 0.5 ships the portal route (plan 6, settled question 1).

- **Drag and drop into the Ente import** (needs a plugin): a path, recent Downloads and paste cover it (plan 7 Call 10).

- **From the survey's "later" list:** OCR, paste-next stack, time-based retention, encryption at rest, sound off by default, the Flathub name clash.
