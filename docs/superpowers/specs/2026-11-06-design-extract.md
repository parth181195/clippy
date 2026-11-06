# Design extract: Claude Design project "Clippy" (v0.5 panel)

This is an exact, implementable read of the Claude Design project `d422dbef-e6d0-468d-a21f-6b0cb2d3bccc`, written so the Flutter panel can be built without opening the designs. It was read on 2026-11-06. Nothing in the project was changed.

**Conventions.**
- Values are quoted exactly as they appear in the files, and copy is verbatim (curly quotes and `·` included).
- Anything marked "(inferred)" is my reading, not something a file states.
- `fg` means the theme's `--fg` RGB triple, and `rgba(fg,x)` means that colour at alpha x.
- Token names (`--t2`, `--hl`, `--ring`…) are the CSS custom properties the designs define (§2.1).
- The `.dc.html` markup is mostly `{{ c.style }}` bindings. The numbers below are computed from each file's `build()` function, not read off the markup.

---

## 1. Inventory of the files

### 1.1 Project contents (`list_files`, full tree)

| Path | Size | etag | What it is |
|---|---|---|---|
| `Clippy Panel.dc.html` | 82 715 | 1793967790628593 | The panel, first ("quiet") version, 714 lines |
| `Clippy Settings.dc.html` | 2 454 | 1793967837257213 | Settings, a **truncated stub** |
| `Clippy Bolder Directions.dc.html` | 22 565 | 1793968012382965 | Three alternative directions, 242 lines |
| `Clippy Panel v2.dc.html` | 90 635 | 1793968712275898 | The panel, v2 (direction 2a+2c), 768 lines |
| `support.js` | 69 150 | 1793967466516715 | The Design Components runtime (generated), 1911 lines |
| `assets/clip-wide.png`, `assets/shot.png` | 93 370, 61 044 | — | Sample images. `clip-wide.png` is the same size as `uploads/v04-cards.png` and `shot.png` the same as `uploads/v04-sectioned.png` (inferred: copies of the v0.4 screenshots used as sample clip content) |
| `.thumbnail` | 19 188 | 1793968724528335 | Project thumbnail, regenerated just after v2 |
| `uploads/clippy-design-brief-v05.md` | 18 652 | — | The brief. It is byte-for-byte the same size as the repo's `docs/superpowers/specs/2026-11-06-claude-design-brief.md` (18 652), so the designer worked from that brief (inferred: same content) |
| `uploads/*.png` (12 files) | — | — | The v0.4 "before" screenshots listed in brief §8 |

**Files the designs link to but which don't exist.**
- `Clippy Panel.dc.html` says: "Other files cover `Clippy Settings.dc.html`, `Clippy Codes and Pairing.dc.html`, `Clippy Screenshot and Indicator.dc.html`, and the `Clippy Design System.dc.html`."
- Of those, only Settings exists, and it is a stub.
- **Codes and Pairing**, **Screenshot and Indicator** and **Design System** are not in the project.
- Both panel files also say: "The screen-share state for 2FA codes is in Codes and pairing." That file doesn't exist either.

### 1.2 `support.js`

It is **the Design Components runtime, not app logic.**
- Line 1 reads: `// GENERATED from dc-runtime/src/*.ts — do not edit.`
- It provides:
  - a React UMD loader (`loadReactUmd`);
  - the `<x-dc>` template parser (`parseDcDocument`, `parseDcText`);
  - `sc-for` / `sc-if` / `{{ }}` interpolation;
  - streaming-placeholder CSS;
  - an editor bridge (`__dcAnnotatedTemplate`, `__dcTemplateSource`);
  - the `DCLogic` base class (`DCLogic: runtime.StreamableLogic`).
- No design relies on it for behaviour. Each page's `<script type="text/x-dc">` defines `class Component extends DCLogic`, with only `renderVals()` (memoised) and `build()`.
- `build()` returns **static data** (icons, themes, sample clips, frames). There is **no state, no event handler and no interaction** in any file.
- Every interaction in this document comes from frame notes, keymap copy and labels, not from code.

### 1.3 `Clippy Panel.dc.html` ("The panel", v1, the quiet version)

- **Canvas page.** The page background is `#E4E3DE`. It opens with the kicker "Clippy 0.5 · Flutter · Linux first" and the title "The panel".
- **Intro (verbatim):** "Colour comes from clips only. The interface uses two state hues: green for synced and muted red for anything that needs attention. Cards have no fill and no border, so spacing is what separates them. A selected card gets a Bone 8% surface and a 1 px outline. Other files cover Settings, Codes and pairing, Screenshot and indicator, and the Design system."
- **Frames.** There are 28 artboards in 5 groups, with the same IDs and the same group structure as v2 (§1.5):
  - A1–A4 at 2560×380;
  - B1–B4 at 1920×380, plus B5 Cards at 1440×380;
  - V1, vertical, at 420×1440;
  - T1–T3, themes, at 1920×380;
  - S1–S15, panel states, at 1920×380.
- **How it differs from v2.**
  - Cards have no fill and no border, a 4 px radius, and one 16 px meta line under the content.
  - Selection is a Bone 8% surface with a 1 px outline at 45%, which follows brief §3 to the letter.
  - The search field is a 32 px box and the segmented control is a boxed pill group.
  - Spotlight's detail pane isn't inverted.
  - The full delta is in §3.12.

### 1.4 `Clippy Bolder Directions.dc.html` ("Three bolder directions")

- **Kicker:** "Turn 2 · bolder, informed by Paste · Cards, 1920 × 380, OLED and Bone".
- **Intro (verbatim):** "From Paste I took the principles, not the look: the content is the interface, cards are big and uniform, images run full-bleed, and colour comes from the app the clip came from. That last one still follows the brief, since only clips bring colour and an app tint is clip-derived. All three keep the OLED canvas, Bone ink, the two state hues and the keyboard model. The note under each direction says which brief rules it bends."
- It has three 1920×380 frames, all in the Cards layout with the first clip selected. Each has a "From Paste ·" note and a "Bends the brief ·" note.

| ID | Name | Description (verbatim) | Bends the brief (verbatim) |
|---|---|---|---|
| 2a | App-tinted cards | "Uniform 248 px cards, each topped by a band in a deep tint of the source app’s icon colour. Content fills the rest: full-bleed images and swatches, 15–16 px text. Selection is a solid Bone ring with a 2 px lift." | "Cards get a faint fill (#0D0D10) and a radius of 8. Selection is a 2 px solid ring instead of a 1 px outline at 40%. Colour still never encodes type." |
| 2b | Full-bleed tiles | "No chrome at all. Each tile takes its clip’s shape: images at their true aspect ratio, colours as the whole tile, links on their app’s tint with a 20 px title. Meta sits quietly at the bottom of each tile." | "Text tiles use a #111114 fill, and a scrim sits under the meta on images. Swatch tiles use black meta text for contrast." |
| 2c | Stage | "The selected clip goes on stage: a 620 px inverted Bone card with a 28 px title and its actions inline. The rest of the strip becomes compact app-tinted tiles. Arrowing moves the stage." | "The footer actions repeat on the stage (I’d drop them from the footer in this direction). Inverted Bone is a large bright surface on OLED, so it should be the only one on screen." |

"From Paste ·" notes:
- **2a:** "Big uniform cards, a header band coloured by the source app, and content set at reading size rather than caption size."
- **2b:** "The visual-first strip: you recognise a clip by its shape and colour before you read anything."
- **2c:** "Paste’s confidence in a single big preview, merged into the strip so there’s no separate preview mode."

The direction values are in §3.13.

### 1.5 `Clippy Panel v2.dc.html` ("The panel · v2"): the latest direction

- **Kicker:** "Clippy 0.5 · Flutter · Linux first". **Title:** "The panel · v2".
- **Intro (verbatim):** "This is direction 2a+2c. Cards are uniform and carry a band in a deep tint of the source app’s icon colour, so the colour comes from the clip and never from its type. The selected clip expands in place into the stage, an inverted Bone card with a 28 px title and its actions inline. Search is the headline at 20 px. Selected rows in lists invert the same way. The earlier quiet version is in Clippy Panel, and the comparison is in Bolder directions."
- It uses the same 28 frames as v1. The group titles and group notes are verbatim:

| Group | Note (verbatim) | Frames |
|---|---|---|
| Layouts · 2560 × 380 | "Shown in OLED and Bone. The header is the same in every layout: search with tokens inside it, then All / Favourites / Codes, then only incognito and settings on the right. The footer holds the sync caption on the left and the selected clip’s actions on the right." | A1 Cards (default), A2 Mosaic, A3 Sectioned, A4 Spotlight |
| Layouts · 1920 × 380, and Cards at 1440 | "The same anatomy at narrower widths. In the strip, more clips go off the right edge and scroll sideways with the vertical wheel. Sectioned columns narrow, and middle truncation keeps URLs readable." | B1–B4 (as A), B5 Cards at 1440 (1440 × 380) |
| Vertical · docked left or right | "Docking left or right turns the panel into the column. It shows the same clips as single-line rows." | V1 Vertical, docked left, 420 × 1440 |
| Themes and accent · Cards, 1920 × 380 | "The themes use the same language. An accent may tint only the selection outline, the focus ring and the one filled primary button; content types never get a colour." | T1 Dark, T2 Light, T3 OLED with a blue accent |
| Panel states · 1920 × 380 | "Each state from §4A of the brief, in OLED. The screen-share state for 2FA codes is in Codes and pairing." | S1–S15 (§3.5–§3.11) |

The frame notes are verbatim, and v2's wording is shown where it differs from v1:

| ID | Label | Note |
|---|---|---|
| A1/B1 | Cards (default) | v2: "The selected clip expands in place into the stage, and the Slack card is hovered. The pinned group comes first, then a hairline. Ctrl 1–9 hints sit in each band." (v1: "The first card is selected and the Slack card is hovered. … Ctrl 1–9 hints sit in the meta line.") The hover appears only at 2560 (`hover: w === 2560 ? 4 : null`). |
| A2/B2 | Mosaic | "Masonry by aspect ratio: tall shots and long text span both rows. Image dimensions appear only on selection." |
| A3/B3 | Sectioned | "Sections mean something (Pinned, Today, Earlier, From phone) and sit side by side to fill the wide canvas." |
| A4/B4 | Spotlight | "Link previews are on here, so the page title and favicon come from the fetched page. A list, a preview and an information block, with one filled button." |
| B5 | Cards at 1440 | (no note) |
| T1 | Dark | (no note) |
| T2 | Light | v2: "In Light, the cards are white and the bands are pale tints. The stage inverts to near-black. Meta text alpha rises to 64% so it still clears 4.5:1." (v1: "Light raises the content and meta alphas to 80% and 64%, so meta text still clears 4.5:1.") |
| T3 | OLED with a blue accent | v2: "The accent tints the caret, the tab underline, the stage ring and the stage’s Paste button." (v1: "The accent appears in the search focus ring and the selection outline.") |
| S1 | Search with two tokens | "Ctrl P inserts a type token. Backspace on an empty query removes the last token. Matches are highlighted in place." |
| S2 | Hover and right-click menu | "The type’s custom actions come first. "Send to" opens a submenu because two phones are paired." |
| S3 | Ctrl K action palette | — |
| S4 | Preview: colour detail | "Opened with Space. Keys 1–4 copy a format." |
| S5 | Edit before paste | "The editor is sized to the content. Save & paste is the one filled button." |
| S6 | Multi-select | "Ctrl click or Shift ↑↓. The numbers are the paste order." |
| S7 | Incognito | "Calm but obvious: the warning hue with the word "Incognito", the auto-off countdown and a way out." |
| S8 | Empty: first run | — |
| S9 | Empty: no results | — |
| S10 | Empty: nothing for this filter | — |
| S11 | File transfers | "Up to four transfers at once, plus a failed one. A received file becomes a normal clip tagged with its phone. The Send action shows the 10 MB limit." |
| S12 | Delivery failed | "The failure shows in the footer caption and in the detail pane, with a retry in both places." |
| S13 | Onboarding tip | — |
| S14 | Shortcuts sheet (?) | — |
| S15 | Toasts | "Shown for 2.4 s at the bottom right, in either the ok or the warning tone." |

Side note beside V1, verbatim, the same in both files. The title is "How the column reads":
- "Every row is a single line. Middle truncation keeps both ends of a URL or path: the domain and the last segment."
- "Only the selected row opens a one-line capsule with the source, the type, the size and how often it was copied."
- "The pinned rows sit above the hairline. There is no "Pinned" label."
- "The footer stacks onto two lines because 420 px can't hold the sync caption and the actions side by side."

### 1.6 `Clippy Settings.dc.html` (a stub)

- **Kicker:** "Clippy 0.5 · Panel · Settings". It links to `Clippy Panel.dc.html` (v1), not v2.
- **Title:** "Settings, inside the panel".
- **Intro (verbatim):** "Settings live in the 380 px strip, so each section uses two or three columns of grouped label–control pairs. The old version stretched one column across 2560 px. The copy is written for people. ↑ and ↓ change the section and Esc goes back to clips."
- The frame template has the label "2560 × 380". The file then **stops mid-header**, after the settings header's spacer `<div style="flex:1">`, with unclosed tags.
- There is **no `<script>` block**, so `frames`, `f.style` and `ic.back` are undefined. The page renders nothing past the intro.
- Section 6 has what little there is.

### 1.7 Which file is the chosen direction

**`Clippy Panel v2.dc.html` is the latest direction and the one to build.** The evidence:
1. Its title is "The panel · v2".
2. Its intro calls itself "direction 2a+2c" and calls `Clippy Panel` "the earlier quiet version".
3. Bolder Directions is labelled "Turn 2", and its three options are 2a, 2b and 2c. v2 merges 2a (the app-tinted band cards) with 2c (the stage) and drops 2b (full-bleed tiles).
4. v2 applies the change 2c's own "bends" note proposes: "I’d drop them from the footer in this direction". In v2's stage frames the footer action list becomes "Actions Ctrl K · Shortcuts ?" (§3.4).
5. By etag, the order is Panel < Settings < Bolder < v2, with `.thumbnail` regenerated right after v2 (inferred: etags rise with write time).

**Caveat.** No file records the owner's approval of 2a+2c. "Chosen" means it is the designer's latest synthesis, which follows the turn-2 exploration. v1 remains the only file that follows brief §3's selection and card tokens literally (§2.6), so the token deviations in v2 are a decision the owner should confirm.

---

## 2. Tokens, exact values

### 2.1 Theme tokens (v2 `TH`)

Every token is a CSS custom property set on the panel frame. `--fg` is an RGB triple used as `rgba(var(--fg), alpha)`.

**Base (all themes unless overridden):**

| Token | Value | Used for |
|---|---|---|
| `--fg` | `236,236,241` (Bone `#ECECF1`) | All text and ink |
| `--t2` | `.72` | Secondary text: unselected labels, segment labels, icon buttons, code tails, secondary actions |
| `--t3` | `.55` | Meta: times, keys, placeholders, captions, section counts |
| `--hl` | `.13` | Hairlines: footer and header borders, pinned divider, menu separators, transfer-pane border |
| `--hv` | `.045` | Hover surface. **Defined but unused in v2**; v1 uses it |
| `--sf` | `.08` | Selected surface (palette, menu and colour-format rows) |
| `--ok` | `#4CB782` | Green state dot (synced, connected, ok toast) |
| `--warn` | `#A55C5C` | Warning dot (incognito, failed, paused) |

**Stage and card set (v2 only, all themes):**

| Token | Value | Used for |
|---|---|---|
| `--card` | `#0D0D10` | Card fill |
| `--bm` | `36%` | How much of the app colour is mixed into the band |
| `--ring` | `#ECECF1` | Search caret, tab underline, selection or multi ring, multi order badge, vertical caret |
| `--stage` | `#ECECF1` | Stage surface, selected-row surface, Spotlight detail surface (inverted) |
| `--stagefg` | `#000` | Text on the stage |
| `--stagebtn` | `#000` | The stage's Paste button fill |
| `--stagebtnfg` | `#ECECF1` | The stage's Paste button text |
| `--stagering` | `transparent` | The 2 px outline around the stage |

**Per theme:**

| Token | `oled` | `dark` | `light` | `accent` (OLED + blue) |
|---|---|---|---|---|
| `--bg` | `#000` | `#161618` | `#EFEFEB` | `#000` |
| `--card` | `#0D0D10` | `#222226` | `#FFFFFF` | `#0D0D10` |
| `--pop` (popovers, toasts, sheet) | `#111114` | `#2A2A2E` | `#FFFFFF` | `#111114` |
| `--fg` | 236,236,241 | 236,236,241 | `28,28,32` | 236,236,241 |
| `--t2` | .72 | .72 | `.8` | .72 |
| `--t3` | .55 | `.6` | `.64` | .55 |
| `--hl` | .13 | .13 | `.14` | .13 |
| `--hv` | .045 | .045 | `.04` | .045 |
| `--sf` | .08 | .08 | `.06` | .08 |
| `--sel` (1 px outlines) | `rgba(236,236,241,.45)` | `rgba(236,236,241,.45)` | `rgba(28,28,32,.5)` | `oklch(0.76 0.11 230)` |
| `--pri` (filled primary) | `#ECECF1` | `#ECECF1` | `#1C1C20` | `oklch(0.76 0.11 230)` |
| `--prifg` | `#000` | `#000` | `#F6F6F3` | `#000` |
| `--ring` | `#ECECF1` | `#ECECF1` | `#1C1C20` | `oklch(0.76 0.11 230)` |
| `--stage` / `--stagefg` | `#ECECF1` / `#000` | same | `#1C1C20` / `#F6F6F3` | same as OLED |
| `--stagebtn` / `--stagebtnfg` | `#000` / `#ECECF1` | same | `#F6F6F3` / `#1C1C20` | `oklch(0.42 0.12 235)` / `#fff` |
| `--stagering` | transparent | transparent | transparent | `oklch(0.76 0.11 230)` |
| `--bm` | 36% | 36% | `18%` | 36% |
| `--ok` | `#4CB782` | `#4CB782` | `#2E8A5A` | `#4CB782` |
| `--warn` | `#A55C5C` | `#A55C5C` | `#A55C5C` | `#A55C5C` |
| `--warnt` (warning text) | `#D99191` | `#E09C9C` | `#8E3B3B` | `#D99191` |

**v1 theme values that differ.** v1 has no `--card`, `--bm`, `--ring` or `--stage*` tokens.
- Dark `--pop` is `#232327` and dark `--t3` is `.58`.
- Light `--bg` is `#F6F6F3`.
- Accent sets only `--sel` and `--pri` to `oklch(0.76 0.11 230)`.

**Colours hard-coded outside the theme tables (v2):**

| Value | Where |
|---|---|
| `rgba(165,92,92,.16)` | Incognito pill background in the header (the `--warn` hue at 16%) |
| `rgba(0,0,0,.55)` | Scrim behind the Ctrl K palette |
| `rgba(0,0,0,.1)` | Image box behind an image on the stage |
| `rgba(255,255,255,.18)` | 1 px inset ring on the 24 px app tile in a band |
| `#fff` | Letter on app tiles and on favicon tiles (previews on) |
| `#000` / `#fff` | Hex text on colour cards: `#000` when relative luminance > 0.18, else `#fff` |
| `#5B2A5E` | Slack tile in the edit view's meta line (hard-coded sample) |
| `#000`, `#fff`, `#ECECF1`, `#222` | Colour-detail contrast tiles (§3.8) |
| `#E95678` and its shades | Sample clip content (colour detail) |

**Sample app colours (`A` table, v2).** These stand in for "the source app's icon colour". The design doesn't say how the real app derives them (§7):

| App | Letter | Colour |
|---|---|---|
| Chrome | C | `#3B6FD8` |
| Slack | S | `#5B2A5E` |
| Ghostty | G | `#3A3A55` |
| Figma | F | `#8A4FD8` |
| Files | F | `#4F6E96` |
| Screenshot | S | `#2E7D6B` |
| VS Code | C | `#2C6FAE` |

**Sample favicon colours (`fc`).** These are used on the link tile only when previews are on:

| Site | Colour |
|---|---|
| vercel.com | `#232323` |
| github.com | `#24292F` |
| react.dev | `#149ECA` |
| docs.flutter.dev | `#0468D7` |
| maps.app.goo.gl | `#34A853` |

**Presentation-only colours.** These belong to the design canvas, not the app: page `#E4E3DE`, page text `#1B1B1F`, captions `#6B6A66`, `#4A4946` and `#5A5955`, and the frame drop shadow `0 12px 40px rgba(0,0,0,.18)`.

### 2.2 Type

- **Families:** `'Ubuntu Sans','Adwaita Sans',Inter,system-ui,sans-serif`. Mono is `'Ubuntu Sans Mono', ui-monospace, monospace`. Both load from Google Fonts: Ubuntu Sans 400/500/600 and Ubuntu Sans Mono 400/500.
- **Weights:** 400, 500 and 600 only. There is no bold.
- **Numerals:** `font-variant-numeric: tabular-nums` on times, sizes, counts, hints, the "Resumes in" countdown, the order badge and the info block.
- **Letter spacing:** `-0.01em` on 28 px titles only (stage, Spotlight title). Secret dots use `letter-spacing: 2px`.
- **Smoothing:** `-webkit-font-smoothing: antialiased`.

Size ramp actually used in v2 (size / line-height / weight → use):

| Size | LH | Wt | Use |
|---|---|---|---|
| 28 | 33 (stage) / 34 (Spotlight) | 600 | Stage title (link), Spotlight link title; mono 28/33/600 for a colour's hex on the stage |
| 20 | — | 400 | Search placeholder, query text |
| 20 | 28 (stage) / 30 (Spotlight) | 400 | Stage text clip (6-line clamp), Spotlight text detail |
| 20 | — | 600 | "Aa" sample in colour contrast |
| 18 | 24 | 600 | Stage image file name (3-line clamp) |
| 18 | — | 600 | Empty-state title; shortcuts sheet title |
| 18 | — | 400 mono | Secret dots on a card |
| 16 | 22 | 500 | Link title on a card (previews on) |
| 15 | 22 | 400 | Card text |
| 15 | 21 | 500 | Card file name |
| 15 | — | 500 mono | Hex on a colour card; domain on a link card (previews off: 15/500, sans) |
| 15 | 24 | 500/400 mono | Code on the stage |
| 14 | — | 600 | Band app name; onboarding tip title |
| 14 | — | 500/400 | Search tokens; tabs (500 selected); list row labels |
| 14 | 21 | 400 | Empty-state body |
| 14 | 22 | 400 | Editor text |
| 13 | 21 | 500/400 mono | Card code (head word 500) |
| 13 | 20 | 400 mono | Card link path (previews off); Spotlight URL |
| 13 | — | 400/500 | Buttons, menu and palette rows, banner, toasts, transfer names; stage meta and buttons |
| 13 | 20 | 400 | Spotlight info rows; onboarding tip body |
| 13 | — | 400 mono | Code and hex labels in rows |
| 12 | — | 400 | Captions: band sub, footer, keys, section headers, times, sizes, Ctrl 1–9 hints |
| 12 | 18 | 400 | Secret caption on a card; stage path (mono, 12/18) |
| 11 | — | 400 mono | Row leading glyphs `Aa`, `>_`, `{}`, `••` |
| 10 | — | 400 mono | Image placeholder label (mock only) |
| 9 | — | 600 | Letter in the 14 px tile in the edit view |
| App tile letter | = round(tile × 0.6) | 600 | 24→14, 20→12, 18→11, 14→8 |

**Deviations from brief §3** ("Caption 12, Body 14, Title 18–20 Semibold"):
- 28 px titles.
- 20 px search and stage text.
- 15 and 16 px card content.
- 9, 10, 11 and 13 px sizes.

The 28 and 15–16 px sizes are deliberate, per 2a and 2c.

### 2.3 Spacing and sizes

| Element | Value |
|---|---|
| Panel frame | width × 380 (strip); 420 × 1440 (column) |
| Header (strip) | 56 h, `box-sizing:border-box`, padding `0 12px 0 20px`, gap 12, **no border** |
| Footer | 36 h, padding `0 16px`, gap 20, border-top `1px rgba(fg,--hl)` |
| Panel body | 380 − 56 − 36 = **288** (248 with the Incognito banner) |
| Strip padding | `4px 16px 12px`; gap 12 (Cards), 10 (Mosaic) |
| Card height (Cards) | **272** (232 with the banner) |
| Band height | 48 (Cards), 40 (Mosaic) |
| Card body | 272 − 48 = **224** (Cards) |
| Mosaic single-row card | (272 − 10) / 2 = **131** high |
| Card body padding | `12px 14px` (images 0) |
| Band padding | `0 10px 0 12px`, gap 8 |
| Popover menu padding | 4; rows 28 h, padding `0 10px`, gap 10 |
| Icon button | 32 × 32 |
| Vertical header | padding `10px 12px 0 16px`; two 44 px rows |
| Vertical footer | 64 h, padding `0 16px`, two lines with gap 8 |
| Row (list) | min-height 32 (Sectioned, Spotlight); 36 inner (vertical), gap 10, padding `0 8px` |

### 2.4 Radii

| Value | Where (v2) |
|---|---|
| 0 | The panel frame itself (flush with the screen) |
| 8 | Cards, the stage, the Spotlight detail surface, popovers (menu, palette, onboarding tip) |
| 6 | List rows; the 24 px app tile in a band |
| 5 | The 24 px link monogram tile |
| 4 | Buttons, search tokens, icon buttons, incognito pill, toasts, order badge, swatches, colour-detail boxes, editor box, tile ≥ 21 px |
| 3 | Small tiles (≤ 20 px), action-bar buttons |
| 2 | Row thumbnails, scroll thumbs, text match highlight |
| 1 | Progress bar |
| 50% | State dots, colour dots in rows |

**Deviation from brief §3** ("items and controls 4"): cards are 8 and rows are 6. The brief allows 8 only for the panel. v1 used 4 for cards and rows.

### 2.5 Borders, outlines and shadows

| Value | Where |
|---|---|
| `inset 0 0 0 1px rgba(fg,.06)` | Every card at rest (v2) |
| `inset 0 0 0 1px rgba(fg,.32)` | Hovered card (v2) |
| `outline: 2px solid var(--ring); outline-offset: 2px` | Selected card when it isn't on the stage (Mosaic, multi), and every multi-chosen card |
| `outline: 2px solid var(--stagering); outline-offset: 2px` | The stage (transparent except with the accent) |
| `outline: 1px solid var(--sel); outline-offset: -1px` | Selected palette row, selected colour format, editor box |
| `outline: 1px solid var(--sel); outline-offset: 2px` | Current shade in colour detail |
| `box-shadow: inset 0 -2px 0 var(--ring)` | Selected tab underline |
| `box-shadow: 0 0 0 1px rgba(fg,--hl)` | Hover action bar |
| `0 0 0 1px rgba(fg,.14), 0 16px 48px rgba(0,0,0,.5)` | Ctrl K palette |
| `0 0 0 1px rgba(fg,.14), 0 12px 32px rgba(0,0,0,.5)` | Context menu, submenu, onboarding tip |
| `0 0 0 1px rgba(fg,.14), 0 8px 24px rgba(0,0,0,.4)` | Toasts, the Send tooltip |
| `inset 0 0 0 1px rgba(fg,--t3)` | Hollow "offline" or "no phone" dot |
| Match highlight | `background rgba(fg,.22); color rgba(fg,1); border-radius 2px; box-shadow 0 0 0 1px rgba(fg,.22)` |
| Scroll thumb (horizontal) | absolute, left 12 (472 when the transfers pane shows), bottom 3; 3 h; width = round(panelWidth × 0.24); radius 2; `rgba(fg,.28)` |
| Scroll thumb (vertical lists) | right 3, top 12, 3 × 180 (column); palette right 3, top 8, 3 × 120 |

### 2.6 Brief §3 conformance

| Brief §3 token | v2 | v1 |
|---|---|---|
| Canvas `#000`, opaque | ✓ | ✓ |
| Primary text Bone 100% | ✓ | ✓ |
| Content text 70–75% for unselected previews | ✗ **Card content is 100%** (`rgba(fg,1)`) whether or not it's selected. Only code tails and link paths use `--t2` | ✓ `--t2` .72, and 1 when selected |
| Meta 55%, never below 50% | ✓ .55 (dark .6, light .64) | ✓ |
| Hairlines 12–16%, never card borders | ✗ cards carry a 1 px inset ring at 6% | ✓ |
| Hover Bone 4–5% surface | ✗ a 32% inset ring instead; `--hv` is unused | ✓ `--hv` .045 |
| Selected: 8% surface plus a 1 px outline ≥ 40% | ✗ Cards: the stage is a 100% Bone inverted surface. Off-stage: a 2 px ring at offset 2. Rows: inverted. The brief removes "the thick ring on the selected card" | ✓ |
| Cards on OLED have no fill and no border | ✗ `--card #0D0D10` plus the inset ring (2a's acknowledged bend) | ✓ |
| Two state hues only | ✓ for state. ⚠ The band tints the chrome surface with each source app's colour (§7) | ✓ |
| Accent only on selection outline, focus ring and the one primary | ⚠ v2's T3 also tints the **tab underline** and adds a second, darker accent `oklch(0.42 0.12 235)` for the stage button | ✓ |
| Radii 8 / 4 / 0 | ✗ cards 8, rows 6 | ✓ |
| Title 18–20 Semibold | ✗ 28 px stage titles | ✓ 20 px Spotlight title |
| Mono for clip content only | ⚠ row glyphs `Aa`, `>_`, `{}`, `••` are mono decoration, in both files | ⚠ same |
| Motion 150 ms `cubic-bezier(.2,.9,.3,1)` | **Not specified anywhere**; the designs are static | same |
| Per-type colour | **None found in either panel file.** Code, link and text glyphs are monochrome; link tiles are neutral `rgba(fg,.12)` unless previews are on (favicon colour) | ✓ |

### 2.7 Icons

There are 13 bespoke glyphs on a 16×16 viewBox:
- stroke `currentColor`, `strokeWidth 1.4`, round caps and joins;
- unfilled, except the filled star.

They are rendered at 16, 14 (`S`), 12 (`XS`), 20 (`search20`) and 28 (`file28`).

| Name | SVG body |
|---|---|
| search | `<circle cx="7" cy="7" r="4.5"/><path d="M10.5 10.5L14 14"/>` |
| incog | `<circle cx="4.8" cy="10.8" r="2.2"/><circle cx="11.2" cy="10.8" r="2.2"/><path d="M7 10.8h2M1.5 7.2h13M4 7.2l1.3-4h5.4l1.3 4"/>` |
| settings | `<path d="M2 4h12M2 8h12M2 12h12"/>` + circles (5,4), (10.5,8), (6.5,12) r 1.7 filled `var(--bg)` |
| star | `<path d="M8 2.2l1.75 3.7 4 .45-3 2.75.85 3.95L8 11.05 4.4 13.05l.85-3.95-3-2.75 4-.45z"/>` (filled where used as an indicator: 12 or 14) |
| pin | `<path d="M5.5 2h5M6.6 2v3.8L4.5 9h7L9.4 5.8V2M8 9v5"/>` |
| phone | `<rect x="4.5" y="1.5" width="7" height="13" rx="1.5"/><path d="M7 12h2"/>` |
| edit | `<path d="M3 13l.8-3L10.5 3.3l2.2 2.2L6 12.2z"/>` |
| trash | `<path d="M2.5 4.5h11M6.2 4.5V2.8h3.6v1.7M4 4.5l.7 9h6.6l.7-9"/>` |
| x | `<path d="M4 4l8 8M12 4l-8 8"/>` |
| up | `<path d="M8 13V3M4 7l4-4 4 4"/>` |
| down | `<path d="M8 3v10M4 9l4 4 4-4"/>` |
| file | `<path d="M4 1.5h5l3 3v10H4z"/><path d="M9 1.5v3h3"/>` |
| warn | `<circle cx="8" cy="8" r="6"/><path d="M8 4.8v3.6M8 10.8v.2"/>` |

In Bolder Directions, glyphs larger than 20 px use stroke 1.1. The Settings stub references an `ic.back` that is never defined.

### 2.8 Motion

There is none in any file. The only timing given is "Shown for 2.4 s" for toasts (S15 note). Bolder 2a's selection has `transform: translateY(-2px)` (a "2 px lift"), which v2 doesn't carry. The brief's 150 ms `cubic-bezier(.2,.9,.3,1)` is the only motion spec available.

---

## 3. Layout of each screen and state (v2 unless marked)

### 3.1 Strip header (every horizontal frame)

The header is 56 h with padding `0 12px 0 20px` and gap 12. Left to right:
1. **Search glyph:** 20 px, `rgba(fg,--t3)`, margin-right 2.
2. **Tokens (0…n):**
   - each 28 h, padding `0 6px 0 9px`, radius 4, background `rgba(fg,.12)`, 14 px, gap 6;
   - inside: the key in `--t3` (e.g. `type`), the value at weight 500 (e.g. `Link`), then a 12 px `x` in `--t3`.
3. **Query:** 20 px, margin-left 4, only when there is a query.
4. **Caret:** 2 × 24, `var(--ring)`.
5. **Placeholder:** 20 px, `--t3`, margin-left −10, so it sits under the caret's position (inferred: the caret sits at the start of the placeholder). Shown only when the query is empty.
   - The default copy is "Search 214 clips…". S8 uses "Search clips…" and S10 "Search favourites…".
6. **Spacer.**
7. **Tabs:**
   - All, Favourites and Codes in a 56 h row, gap 22, 14 px;
   - the selected tab is weight 500, `rgba(fg,1)`, with `box-shadow: inset 0 -2px 0 var(--ring)` (a 2 px underline at the header's bottom edge);
   - the others are 400, `--t2`.
8. **Divider:** 1 × 20, `rgba(fg,--hl)`, margin `0 6px`.
9. **Incognito:**
   - Off: a 32 × 32 icon button, `--t2`, radius 4.
   - On: a pill 32 h, padding `0 10px`, radius 4, gap 6, colour `var(--warnt)`, background `rgba(165,92,92,.16)`, 13 px, holding the incognito icon and "Incognito".
10. **Settings:** a 32 × 32 icon button, `--t2`.

There is **no search-field box or border** and no × clear button. The only focus cue is the caret.

v1 differs:
- The header is 52 h with a bottom hairline.
- Search is a field `flex:0 1 560px`, `min-width:240px`, 32 h, padding `0 10px`, radius 4, background `rgba(fg,.06)`, `outline:1px solid var(--sel)`. It holds a 16 px search glyph, 14 px text and a 1 × 16 caret in `rgba(fg,1)`.
- Tokens are 22 h, radius 3, 12 px, padding `0 5px 0 7px`.
- The segmented control is a box with padding 2, gap 2, radius 4 and background `.06`. Each segment is 26 h, padding `0 10px`, radius 3, 13 px. The selected segment has background `.12` and text 1.
- There is no divider before the icons.

### 3.2 The card strip (Cards layout)

- **Container:**
  - `display:flex; gap:12px; padding:4px 16px 12px; align-items:flex-start; overflow:hidden`;
  - clips past the right edge are cut off, and a horizontal thumb shows at the bottom (§2.5).
  - Group note: "more clips go off the right edge and scroll sideways with the vertical wheel".
- **Default order** (the first 14 sample clips):
  - pinned link (favourite);
  - pinned bash code;
  - **hairline** (1 px wide, full height, `rgba(fg,--hl)`, margin `28px 4px`);
  - Slack text (favourite);
  - phone screenshot;
  - wide screenshot;
  - colour;
  - GitHub link;
  - secret;
  - emoji;
  - phone file;
  - JSON code;
  - text with no app;
  - `.deb` file;
  - colour.
- **Selected clip:** when a clip is selected and the layout is Cards and not multi-select, the selected clip renders as the **stage** in its own position, in place of its card (§3.2.2).

#### 3.2.1 Card shell (unselected, and selected in Mosaic)

- `box-sizing:border-box; border-radius:8px; overflow:hidden; flex-direction:column; position:relative; background:var(--card)`.
- **Rest:** `box-shadow: inset 0 0 0 1px rgba(fg,.06)`.
- **Hover:** `inset 0 0 0 1px rgba(fg,.32)`, plus the hover action bar.
- **Selected or multi-chosen:** `outline:2px solid var(--ring); outline-offset:2px`.
- **Cards size:** width by type (table below) × 272 h.
- **Mosaic size:** `min-width` by type, and the grid sets the height.

**Width by type (px):**

| Type | Cards | Mosaic (min-width) |
|---|---|---|
| text | 248 | 300 (280 when it spans 2 rows) |
| code | 280 | 300 |
| link | 248 | 280 |
| colour | 180 | 160 |
| emoji | 180 | 160 |
| file | 220 | 280 |
| secret | 220 | 280 |
| image | `round(clamp(150, iw/ih × bodyH, 460))`, with bodyH 224 | `clamp(130, …, 460)`, with bodyH = card height − 40 |

For example, the phone screenshot (1080×2400) comes out at 150, and the wide screenshot (1280×400) at 460. In Mosaic the tall shot spans 2 rows and is 130; the wide one is 291.

**Band (top of every card):**
- 48 h (40 in Mosaic), padding `0 10px 0 12px`, gap 8, text `rgba(fg,1)`.
- Background:
  - known app: `color-mix(in oklch, <app colour> var(--bm), var(--card))` (36%, or 18% in Light);
  - no app (including phone clips): `rgba(fg,.07)`.
- Left to right:
  1. **A column (flex 1, gap 1):**
     - **name:** 14/600, ellipsis. It is the app name ("Chrome"), or "Pixel 8" for a phone clip, or **the time** when there is neither.
     - **sub:** 12 px, opacity .8, tabular, ellipsis. It is `[time if an app name was shown] · [code language] · [W × H only when this image card is selected]`, e.g. "26 min ago · bash".
  2. **Favourite:** a filled 12 px star, only when favourited.
  3. **Ctrl 1–9 hint:**
     - a bare digit, 12 px, opacity .7, tabular;
     - shown only on frames with `hints:true` (A1, B1, B5), on the first nine positions (`i < 9`), and **not** on the selected or hovered card;
     - the stage takes index 0, so the first visible hint is "2" (inferred: Ctrl+1 is the stage clip).
  4. **App tile:** 24 × 24 (20 in Mosaic), radius 6, the app colour, `inset 0 0 0 1px rgba(255,255,255,.18)`, the white initial at 14/600. Shown only when the app is known.
  5. **Phone glyph:** 14 px, opacity .8, on phone clips.

**Body:**
- `flex:1`, padding `12px 14px` (0 for images), gap 8, overflow hidden.
- Background: the hex for colour cards, `rgba(fg,.04)` for images, else none.
- Per-type content is in §4.

**Hover action bar (on the selected or hovered card, not in multi-select):**
- absolute, right 8, bottom 8 (v1: top 8, right 8);
- gap 2, padding 2, radius 4, background `var(--pop)`, ring `0 0 0 1px rgba(fg,--hl)`.
- **Buttons:** each 24 × 22, radius 3, a 12 px glyph in `--t2`. In order:
  1. phone (send), except on secrets;
  2. star (filled and `rgba(fg,1)` when favourited);
  3. pin (`rgba(fg,1)` when pinned);
  4. edit (text, code and link only);
  5. trash.
- No labels or tooltips are drawn.

**Multi-select order badge (S6):**
- absolute, right 10, bottom 10;
- 24 × 24, radius 4, background `var(--ring)`, colour `var(--bg)`, 13/600 tabular;
- holds the digit of the paste order.
- The action bar is hidden while multi-selecting. v1: top 10, right 10, 20 × 20, background `--pri`, 12/600.

#### 3.2.2 The stage (the selected clip in Cards)

- **Size:** width **620** when the panel is ≥ 1920 wide, else **520** (B5 at 1440). Height = card height (272).
- **Box:** radius 8, `overflow:hidden; display:flex` (a row); background `var(--stage)`, colour `var(--stagefg)`; `outline:2px solid var(--stagering); outline-offset:2px`.
- **Left media (optional):**
  - **Image:** a box of width `round(min(iw/ih × 272, 340))`, full height, background `rgba(0,0,0,.1)`, holding the image fitted with `object-fit:contain`. A placeholder keeps the aspect ratio.
  - **Colour:** a 200 px wide swatch at full height.
- **Content column:** flex 1, padding `16px 20px 14px`, gap 10.
  1. **Meta row:**
     - 13 px, gap 8;
     - a 20 px app tile (radius 3, white initial 12/600), a 14 px phone glyph on phone clips, then the meta text at opacity .72: `[app or "Pixel 8"] · [time] · [domain]`, e.g. "Chrome · Just now · vercel.com";
     - a spacer, then a 14 px filled star if favourited.
  2. **Title or content, by type:**
     - **Link:** the title 28/33/600, `-0.01em`, 3-line clamp; then `domain+path` in mono 12/18, opacity .68, `overflow-wrap:anywhere`. Search matches are highlighted in both.
     - **Text:** 20/28/400, 6-line clamp.
     - **Code:** mono 15/24, one line per row; the head word is 500, the rest opacity .68, nowrap with ellipsis.
     - **Image:** the file name 18/24/600, 3-line clamp; then `W × H` at 12 px, opacity .68, tabular.
     - **Colour:** the hex in mono 28/33/600, 1-line clamp.
     - **File, emoji, secret: no branch, so no content is drawn** (§7).
  3. **Spacer.**
  4. **Action row:** gap 4.
     - **Primary:** "Paste ↵" — 30 h, padding `0 14px`, radius 4, background `var(--stagebtn)`, colour `var(--stagebtnfg)`, 13/500; the "↵" at opacity .6 and weight 400.
     - **Secondary:** 30 h, padding `0 10px`, 13 px, label then key (12 px, opacity .6):

| Type | Secondary | Key |
|---|---|---|
| link | Open link | Ctrl O |
| text | Edit | Ctrl E |
| code | Edit | Ctrl E |
| image | Open | Ctrl O |
| colour | Copy HEX | 1 |
| file | Open | Ctrl O |
| emoji | Copy only | Ctrl ↵ |
| secret | Reveal | Ctrl U |

     - **Send (all but secrets):** "Send to Pixel 8", or "Send to Pixel 8 · up to 10 MB" for images and files, then the key "Ctrl Shift S".

The stage has **no** favourite, pin or delete buttons and no hover bar.

### 3.3 Other layouts

#### Mosaic (A2, B2)

- **Grid:** `display:grid; grid-template-rows:repeat(2,minmax(0,1fr)); grid-auto-flow:column dense; grid-auto-columns:min-content; gap:10px; padding:4px 16px 12px`.
- **Span 2 rows:** images taller than wide, and text longer than 120 characters.
- **Pinned divider:** `grid-row:1 / span 2`, 1 px, margin `24px 6px`.
- **No stage:** the selected card (here the phone screenshot, id 3) gets the 2 px ring, and its band sub shows "7 min ago · 1080 × 2400".
- The band is 40 h with a 20 px tile, and emoji are 44 px.
- **Footer actions:** "Paste ↵ · Send to phone · up to 10 MB Ctrl Shift S · Actions Ctrl K".

#### Sectioned (A3, B3)

- **Grid:** `grid-template-columns:repeat(4,minmax(0,1fr)); gap:24px; padding:10px 16px`.
- **Column header:** 24 h, padding `0 8px`, 12 px; the name at 500 in `--t2`, then the count in `--t3`, tabular.
- **Sections and counts:**

| Section | Count | Sample rows |
|---|---|---|
| Pinned | 2 | link, bash |
| Today | 61 | Slack text, wide shot, colour, GitHub link, secret, emoji, JSON |
| Earlier | 146 | text, "Standup moved to 10:30, same room", `.deb`, colour, docs.flutter.dev link |
| From phone | 14 | phone screenshot, phone file, "Meet at the north entrance, 7:15", maps link, `adb install -r app-release.apk` |

- Each section shows at most 7 rows.
- **Row:** min-height 32, padding `0 8px`, gap 10, radius 6. Left to right: the 20 px leading slot (§3.3 rows), the label, a filled 12 px star if favourited, a **16 px source column** (14 px app tile, or a 12 px phone glyph at opacity .62), then the time.
- **Selected row:** the Slack text, inverted: background `var(--stage)`, colour `var(--stagefg)`, time at opacity .7.
- **Truncation:** the middle-truncation budget is `floor((colW − 150) / 7.4)` characters, with `colW = (w − 32 − 72) / 4`. Text rows are end-truncated, not middle-truncated.
- **Footer:** "Paste ↵ · Send to phone Ctrl Shift S · Actions Ctrl K".

#### Spotlight (A4, B4; S12)

- **List:**
  - 520 wide, padding 8, right hairline;
  - eight rows (link, bash, Slack text, phone shot, wide shot, colour, GitHub link, secret);
  - **link previews on**: favicon-coloured tiles, and labels are page titles.
- **Detail:**
  - flex 1, margin `10px 12px`, radius 8, padding `20px 24px`, gap 12;
  - **inverted** (`--stage` / `--stagefg`).
  - **Link:** a 24 px favicon tile (`#232323`, "V", radius 4) and the domain at 14 px, opacity .72; the title at 28/34/600, `-0.01em`, max 880; the URL in mono 13/20, opacity .68, max 880.
  - **Text** (S12): 20/30, max 880.
- **Info block:**
  - 380 wide, padding `20px 20px 16px`, left hairline, gap 6;
  - rows are 13/20 tabular, with the key 96 wide at 12 px in `--t3` and the value in `--t2` (the warning row in `--warnt`);
  - then a spacer and the buttons:
    - **Primary:** 28 h, padding `0 14px`, radius 4, `--pri` / `--prifg`, 13/500, "Paste ↵".
    - **Secondary:** 28 h, padding `0 10px`, label plus key.

| A4/B4 (link) | S12 (text, failed) |
|---|---|
| Source — Chrome | Source — Slack |
| Type — Link · 87 characters | Type — Text · 168 characters |
| Copied — 3 times | Copied — Once |
| First copied — Yesterday, 18:02 | First copied — Today, 17:49 |
| Last copied — Just now | Last copied — 13 min ago |
| Phone — Delivered to Pixel 8 · 2 s ago | Phone — Not delivered · phone offline · will retry *(warning text)* |
| Paste ↵ · Open link Ctrl O | Paste ↵ · Retry sending Ctrl Shift S |

- **Footer:**
  - A4/B4: "Paste ↵ · Open link Ctrl O · Actions Ctrl K".
  - S12: the sync caption in the warning state, then "Paste ↵ · Send to phone Ctrl Shift S · Actions Ctrl K".

v1's Spotlight detail isn't inverted: the title is 20/28/600, the URL is in `--t3`, and text is 16/26.

#### List rows (Sectioned, Spotlight, Vertical)

- **Shared `rowOf`:** label 14 px, `--t2` (code and colour labels mono 13; secret label `--t3`), nowrap with ellipsis.
- **Leading 20 × 20 slot:**

| Clip | Leading slot |
|---|---|
| Link | An 18 px tile with the monogram letter. Previews on: the favicon colour with a white letter. Off: `rgba(fg,.12)` with the letter at `.85`. When the row is selected and previews are off, the tile becomes `color-mix(in srgb, var(--stagefg) 14%, transparent)` |
| Image | A 20 × 20 thumbnail, `contain`, radius 2, on `rgba(fg,.06)`. A placeholder is 10 × 20, striped |
| Colour | A 12 px round dot in the hex |
| Text, code, secret | A mono 11 glyph at opacity .62: `Aa` (text), `>_` (code), `{}` (JSON), `••` (secret) |
| Emoji | The emoji at 15 px |
| File | The 14 px file glyph at opacity .62 |

- **Label by type:**

| Type | Label |
|---|---|
| Text | The text (middle-truncated only in Vertical) |
| Code | The first line, middle-truncated |
| Link | The title with previews on, else `domain+path`, middle-truncated |
| Image or file | The name, middle-truncated |
| Colour | The hex |
| Emoji | Its name ("Melting face", "Thumbs up") |
| Secret | "Hidden · Ctrl U to reveal" |

- **Time column:** 72 wide (v1: 68 in Vertical, 76 in Sectioned and Spotlight), right-aligned, 12 px tabular, `--t3`.
- **Middle truncation:** `mid(s, n)` keeps `ceil((n−1)/2)` leading characters, then "…", then the trailing ones.

### 3.4 Footer (every horizontal frame)

- **Normal footer:** 36 h, padding `0 16px`, gap 20, 12 px tabular, nowrap, top hairline.
  - **Left:** a 6 px dot, then the caption, then an optional link (`rgba(fg,1)`, underlined, `text-underline-offset:3px`, decoration `rgba(fg,.4)`).
  - **Right:** a list of `label key` pairs (gap 6, baseline). The first label (Paste) is `rgba(fg,1)`, the other labels `--t2`, and every key `--t3`.

**Sync caption states:**

| State | Dot | Text | Link |
|---|---|---|---|
| ok | `--ok` | "Pixel 8 · synced 2 s ago" (`--t3`) | — |
| warn | `--warn` | "Pixel 8 isn’t responding · 2 clips waiting" (`--warnt`) | "Retry" |
| none | hollow (transparent with an inset 1 px `--t3` ring) | "No phone paired ·" (`--t3`) | "Pair" |
| paused (incognito) | `--warn` | "Capture paused · Pixel 8 connected" (`--warnt`) | — |

**Action sets:**

| Context | Actions |
|---|---|
| link | Paste ↵ · Open link Ctrl O · Actions Ctrl K |
| text | Paste ↵ · Send to phone Ctrl Shift S · Actions Ctrl K |
| colour | Paste ↵ · Copy HEX 1 · Actions Ctrl K |
| image | Paste ↵ · Send to phone · up to 10 MB Ctrl Shift S · Actions Ctrl K |
| none | (empty) |

**When the stage is showing** (every Cards frame with a selection and no multi-select: A1, B1, B5, T1–T3, S1–S3, S7, S11, S13–S15), the footer actions are **replaced** by "Actions Ctrl K · Shortcuts ?". Both labels are `--t2`.

**Multi-select footer (S6):**
- 36 h, padding `0 6px 0 16px`, gap 16, background `rgba(fg,.04)`, top hairline. Contents, left to right:
  1. "3 selected" (13/500);
  2. "Pasted in the order shown" (`--t3`);
  3. a spacer;
  4. "Merge into a new clip Ctrl M";
  5. "Send to phone Ctrl Shift S";
  6. "Delete Del · keeps pinned and favourites";
  7. "Clear Esc".
- In those, labels are `--t2` and keys `--t3`.
- Last comes the primary: 26 h, padding `0 12px`, radius 4, `--pri`, 13/500, "Paste all in order ↵".

### 3.5 Header and search states

**S1, search with two tokens:**
- Tokens `type Link` and `date Today`, query "react", ids: the vercel link, react.dev and react-three-fiber.
- The selected link is on the stage, with "React" highlighted in the title and path (highlight token, §2.5).

**S2, hover and right-click menu:**
- The colour card is hovered: ring plus action bar.
- **Menu:**
  - absolute, left 196, top 96, width 240, padding 4, `--pop`, radius 8, shadow (§2.5);
  - rows are 28 h, 13 px, `--t2`.
  - Items:
    1. Open in browser — Ctrl O;
    2. Search the web;
    3. Open in Firefox;
    4. *separator* (1 px `--hl`, margin `4px 6px`);
    5. Send to — › (highlighted with the `--sf` surface);
    6. Favourite — Ctrl S;
    7. Pin to front — Ctrl Shift P;
    8. Edit — Ctrl E;
    9. *separator*;
    10. Delete — Del.
- **Submenu:** left 440, top 196, width 220.
  - "Pixel 8": a green dot, "connected" (12 px `--t3`), on the `--sf` surface.
  - "Galaxy Tab S9": a hollow dot, "offline", text `--t2`.

**S3, Ctrl K palette:**
- **Scrim:** `rgba(0,0,0,.55)` over the whole panel.
- **Box:** top 14, bottom 14, centred, width 600, `--pop`, radius 8.
- **Input row:**
  - 44 h, padding `0 14px`, gap 10, bottom hairline;
  - holds a 1 × 16 caret in `rgba(fg,1)`, then "Search actions…" (14, `--t3`), then a spacer;
  - on the right, the context "for “Building an interactive 3D event badge…”" (12, `--t3`, max 260, ellipsis).
- **List:** padding `4px 6px`.
  - Group heads are 26 h, bottom-aligned, padding `0 10px 4px`, 12 px `--t3`.
  - Rows are 28 h, padding `0 10px`, radius 4, 13 px, gap 10. The label is flex 1, then a note (12 `--t3`), then the key (12 `--t3`, min-width 72, right-aligned).
  - The selected row has the `--sf` surface, `outline:1px solid var(--sel)`, and text 1.
  - Items:
    - **Clip:** Paste ↵ *(selected)* · Paste as plain text Shift ↵ · Copy only Ctrl ↵ · Send to Pixel 8 Ctrl Shift S · Favourite Ctrl S · Pin to front Ctrl Shift P · Edit before pasting Ctrl E · Delete Del
    - **This link:** Open in browser Ctrl O · Search the web for the title · Open in Firefox *(note "your action")*
    - **Clippy:** Pick colour from screen · Take screenshot… · Pair a phone… · Keyboard shortcuts ?
- A scroll thumb sits at right 3, top 8, 3 × 120.

### 3.6 Incognito (S7)

- **Header:** the incognito pill (§3.1).
- **Banner:** under the header, inside the body. 40 h, padding `0 16px`, gap 10, bottom hairline, 13 px. Contents, left to right:
  1. the warning dot;
  2. "Incognito" (`--warnt`, 500);
  3. "Clippy isn’t saving or syncing new copies." (`--t2`);
  4. "Resumes in 4:12" (`--t3`, tabular);
  5. a spacer;
  6. a button: 28 h, padding `0 10px`, radius 4, background `rgba(fg,.08)`, "Resume capture" plus "Ctrl Shift I" (12 `--t3`).
- **Cards:** shorter (232).
- **Footer:** the caption is in the paused state.

### 3.7 Empty states (S8–S10)

- **Layout:** centred column, gap 8, padding `0 24px`.
  - The title is 18/600.
  - The body is 14/21 in `--t2`, max 520.
  - The button: margin-top 8, 28 h, padding `0 12px`, radius 4, background `rgba(fg,.08)`, 13 px, label then key (12 `--t3`).
- **Footer:** no actions.

| Frame | Header | Title | Body | Button · key |
|---|---|---|---|---|
| S8 first run | placeholder "Search clips…"; sync "No phone paired · Pair" | Nothing copied yet | Copy anything, whether text, a link or a screenshot, and it appears here. Open Clippy any time with Ctrl Alt Shift V. | Pair a phone · to sync clips both ways |
| S9 no results | token `type Link`, query "zzqxjv" | No matches for “zzqxjv” | Try a shorter word, or remove the Link filter. | Clear search · Esc |
| S10 nothing for filter | Favourites tab; placeholder "Search favourites…" | No favourites yet | Select a clip and press Ctrl S to keep it here. | Show all clips · Alt |

### 3.8 Colour detail (S4, "Preview: colour detail")

- **Chrome:** the header stays the normal search header, with no Back or breadcrumb.
- **Body:** flex row, gap 32, padding `16px 20px`.
  1. **Swatch:** 220 wide, full height, radius 4, `#E95678`.
  2. **Formats:** 320 wide.
     - The label "Formats · press 1–4 to copy" (12 `--t3`, 24 h).
     - Four rows, each 40 h, padding `0 10px`, gap 12: the digit (12 wide, 12 px `--t3`), the name (56 wide, 12 px `--t3`), then the value in mono 14.
     - Row 1 is selected (`--sf` surface, 1 px `--sel` outline, value in `rgba(fg,1)`). The other values are `--t2`.
     - The rows:
       1. HEX `#E95678`
       2. RGB `rgb(233 86 120)`
       3. HSL `hsl(346 77% 63%)`
       4. OKLCH `oklch(66% 0.17 5)`
  3. **Shades and contrast column:**
     - "Shades" (12 `--t3`).
     - Nine 32 × 32 swatches, radius 4, gap 4: `#3B0F1B #5C1A2C #801F3B #A9284B #D23F63 #E95678 #EF7C95 #F5A5B6 #FACFD8`. The 6th (the colour itself) has `outline:1px solid var(--sel); outline-offset:2px`.
     - "Contrast" (margin-top 12), then two 168 × 72 tiles, radius 4, padding `0 12px`:
       - **On black:** background `#000` with a hairline ring; "Aa" in `#E95678` at 20/600; "On black · 6.1:1 · AA" in `#ECECF1` at 12 px.
       - **On white:** background `#fff`; "Aa"; "On white · 3.5:1 · large only" in `#222`.
  4. **Copy as:** 360 wide.
     - "Copy as" (12 `--t3`), then rows 34 h with a 64 px name (12 `--t3`) and a value in mono 13 `--t2`:
       - CSS `--rose: #E95678;`
       - Flutter `Color(0xFFE95678)`
       - Tailwind `bg-[#E95678]`
       - GTK CSS `@define-color rose #E95678;`
- **Footer:** "Paste ↵ · Copy HEX 1 · Actions Ctrl K".

### 3.9 Edit before paste (S5)

- **Body:** column, gap 12, padding `16px 20px`. The header stays the search header.
  1. **Meta:** a 14 px tile (radius 3, `#5B2A5E`, "S" at 9/600 white), then "13 min ago · you’re editing a copy, and the original stays in history" (12 `--t3`).
  2. **Editor:** max 960, padding `12px 14px`, radius 4, background `rgba(fg,.04)`, `outline:1px solid var(--sel); outline-offset:-1px`, 14/22.
     - Content: "Flutter desktop on GTK · Dart isolates for the clipboard watcher · GJS GNOME Shell extension over D-Bus" ⏎ "WebSocket + mDNS on the LAN · libsodium sealed boxes for every clip, and nothing else", then a 1 × 16 caret.
  3. **Bar:** max 960, gap 4.
     - "2 lines · 184 characters" (12 `--t3`, tabular), then a spacer.
     - "Cancel Esc" and "Save Ctrl S": text buttons, 28 h, padding `0 10px`.
     - **Primary:** "Save & paste Ctrl ↵" (28 h, padding `0 14px`, `--pri`, 13/500, margin-left 4).
- **Footer:** sync caption only.

### 3.10 File transfers (S11), toasts (S15) and the tooltip

**Transfers pane:** S11 shows it on the left of the body, beside the strip.
- 460 wide, padding `12px 16px`, right hairline, gap 4.
- **Header:** 20 h. "Transfers" (13/500, `rgba(fg,1)`), then "4 of 4 slots in use" (12 `--t3`).
- **Rows:** padding `7px 0`, gap 6.
  - **Line 1:** a 14 px glyph (`up` for sending, `down` for receiving, `warn` for failed; `--t3`, or `--warnt` when failed), the name (13 px, ellipsis), the size (12 `--t3` tabular), then a 14 px `x` in `--t3`.
  - **Line 2 (ok):** indented 22. A 2 px track `rgba(fg,.12)` with a fill `rgba(fg,.8)` at the percentage, then the peer (12 `--t3`, 72 wide).
  - **Line 2 (failed):** the note in `--warnt`, then "· to Pixel 8" in `--t3`.

| Glyph | Name | Size | Progress | Peer |
|---|---|---|---|---|
| up | clippy-demo-take-3.webm | 6.1 of 9.4 MB | 65% | to Pixel 8 |
| up | Screenshot from 2026-11-06 18-21-07.png | 0.9 of 1.7 MB | 52% | to Pixel 8 |
| down | IMG_20261106_183616.jpg | 3.1 of 3.4 MB | 91% | from Pixel 8 |
| down | boarding-pass.pdf | 0.2 of 0.8 MB | 24% | from Pixel 8 |
| warn | site-walkthrough.mov | 23.4 MB | "Too large to send. Files can be up to 10 MB." | · to Pixel 8 |

**S11 strip:**
- The order is the phone file, wide shot (selected, on the stage with a 340 px image box), phone shot, Slack text, colour, GitHub link, emoji, JSON and text. The scroll thumb starts at left 472.
- **Tooltip:** absolute, left 1250, top 250 (v1: 1000, 70). 28 h, padding `0 10px`, radius 4, `--pop`, shadow (§2.5), 12 px: "Send to Pixel 8" then "Files up to 10 MB · Ctrl Shift S" (`--t3`).

**Toasts (S15):**
- A column at absolute right 16, bottom 48, gap 8, aligned to the end.
- **Toast:** 36 h, padding `0 6px 0 12px`, radius 4, `--pop`, shadow, 13 px, gap 10. It holds a 6 px dot, the text, then an action (26 h, padding `0 8px`, `--t2`).
  - ok: "Merged 3 clips into one" — "Undo"
  - warn: "Couldn’t send. Pixel 8 isn’t responding." (`--warnt`) — "Retry"

### 3.11 Onboarding tip (S13) and shortcuts sheet (S14)

**Tip:**
- absolute, left 12, top 58 (just under the header); 380 wide, padding `14px 16px 12px`, `--pop`, radius 8, shadow, gap 6.
- Contents:
  - "Just start typing" (14/600);
  - "The search box already has focus. Use the arrow keys to move, Enter to paste and Esc to close." (13/20 `--t2`);
  - a row: "Tip 1 of 3" (12 `--t3`, tabular), a spacer, "Skip tips" (26 h, `--t2`), then "Next" (26 h, padding `0 12px`, `--pri`, 13/500).
- Only tip 1 of 3 is shown.

**Sheet:**
- absolute, inset 0 over the whole panel, background `--pop`, padding `16px 24px`, gap 14.
- **Head row:** "Keyboard shortcuts" (18/600), then "Typing always searches. Every other action uses a chord." (12 `--t3`), a spacer, then "Esc to close" (12 `--t3`).
- **Grid:** 6 columns, gap 32.
  - The column head is 12 `--t3`, 24 h.
  - Rows are 26 h, 13 px, gap 12, with a bottom border `1px rgba(fg,.08)`. The label is `--t2` and flex 1; the key is `rgba(fg,1)`.

| Find | Move and pick | Paste | Clip | Phone and codes | Everything else |
|---|---|---|---|---|---|
| Search — Just type | Move — ← → ↑ ↓ | Paste — ↵ | Favourite — Ctrl S | Send to phone — Ctrl Shift S | All actions — Ctrl K |
| Filter by type — Ctrl P | Pick 1–9 — Ctrl 1–9 | Paste as plain text — Shift ↵ | Pin to front — Ctrl Shift P | Open link — Ctrl O | Incognito — Ctrl Shift I |
| Remove last filter — Backspace | Preview — Space | Copy only — Ctrl ↵ | Edit — Ctrl E | Next code — Ctrl N | Settings — Ctrl , |
| All / Favourites — Alt | Select several — Ctrl click | Merge selected — Ctrl M | Delete — Del | Import codes — Ctrl I | This sheet — ? |
| Clear, then close — Esc | Extend selection — Shift ↑ ↓ | | Reveal hidden — Ctrl U | | |

### 3.12 Vertical column (V1, 420 × 1440, OLED, docked left)

- **Header:** padding `10px 12px 0 16px`, no border.
  - **Row 1 (44 h, gap 12):** the 20 px search glyph, a 2 × 24 caret, then "Search 214 clips…" (20 px `--t3`, margin-left −10).
  - **Row 2 (44 h, gap 22):** the tabs All (500, underline) / Favourites / Codes at 14 px, a spacer, then the incognito and settings icon buttons (32 × 32, `--t2`).
- **List:**
  - padding `6px 8px`; 34 rows (the 14 base clips plus 20 extras);
  - the pinned link and bash rows, then a hairline (1 px `--hl`, margin `6px 8px`), then the rest.
  - Each row: radius 6, padding `0 8px`, inner 36 h, gap 10. Contents: the leading slot, the label (middle-truncated to 40 characters), a star if favourited, then the time (72 wide).
  - **Selected row** (the GitHub link `github.com/parth181195/clippy`): inverted (`--stage`), plus a **capsule** line: padding `0 0 10px 30px`, 12 px, opacity .7, tabular. It holds a 14 px Ghostty tile, then "Ghostty · Link · 37 characters · copied twice".
  - Thumb: right 3, top 12, 3 × 180.
- **Footer:** 64 h, padding `0 16px`, top hairline, 12 px, two lines with gap 8.
  1. The green dot and "Pixel 8 · synced 2 s ago" (`--t3`).
  2. Gap 18: "Paste ↵" (Paste in `rgba(fg,1)`, the key `--t3`), then "Open link Ctrl O" and "Actions Ctrl K" (labels `--t2`).
- v1 differs:
  - The header has a field box (32 h, background `.06`, `--sel` outline, 14 px) and a boxed segmented control, with a bottom hairline.
  - Rows are radius 4, with the 8% surface and a 1 px outline when selected.
  - The capsule text is `--t3`.

### 3.13 Bolder Directions values (for reference; not to build)

**Shared frame:**
- 1920 × 380, `#000` / `#ECECF1`.
- **Header:** 56 h, padding `0 12px 0 20px`, gap 14. It holds a search glyph (.55), a 2 × 24 caret (`#ECECF1`), then "Search 214 clips" (20 px, .55, **no ellipsis**). Tabs are 14 px with a 2 px underline; inactive tabs .62. Then a divider (.14) and the incognito and settings icons (.72).
- **Body:** gap 12, padding `4px 20px 12px`; card height 268.
- **Footer:** 40 h (not 36), padding `0 20px`, 13 px, gap 24, top border `rgba(236,236,241,.1)`.
  - A `#4CB782` dot and "Pixel 8 · synced 2 s ago" (.6).
  - "Paste ↵ · Open link Ctrl O · Actions Ctrl K": labels .75, keys .55.

**App band colours** (icon colour → band colour):

| App | Icon | Band |
|---|---|---|
| Chrome | `#3B6FD8` | `#16305E` |
| Slack | `#7A3B7E` | `#3A1A3D` |
| Ghostty | `#55557A` | `#25253A` |
| Figma | `#8A4FD8` | `#3A2268` |
| Screenshot | `#2E9C82` | `#123F36` |
| Files | `#4F7EB0` | `#1E3550` |
| Phone (no icon) | — | `#1F3A2A` |

These are hand-picked. v2 replaces them with a `color-mix` (§3.2.1).

**2a, App-tinted cards:**
- Every card is 248 × 268, images included; radius 8, `#0D0D10`.
- The band is 52 h, padding `0 12px`, with a 24 px tile (radius 6).
- Selected: `0 0 0 2px #ECECF1` and `translateY(-2px)`. Rest: inset 1 px at .06.
- Text is 15/22 with an 8-line clamp. The link has a 28 px monogram tile (radius 6), its title at 16/22/500 (3 lines), and the domain at 12 px .62.
- Colour cards carry the hex in mono 15/500 `#000`, plus `rgb()` at 12 px .66. Emoji are 84 px. The file glyph is 28 px.

**2b, Full-bleed tiles:**
- **Widths:** text 300, code 320, link 260, colour 200, emoji 200, file 220; images `clamp(150, ar × 268, 560)`.
- **Tile:** radius 6. The fill is the hex for colours, `#111` for images, the app band for links, else `#111114`.
- **Selected:** `0 0 0 2px #000, 0 0 0 3px #ECECF1`.
- **Body:** padding `16px 16px 40px`. Text is 18/25 (8 lines); link titles are 20/25/600 (4 lines) with a 32 px tile.
- **Meta:** overlaid at the bottom, 36 h, 12 px, .78 (`rgba(0,0,0,.72)` on colours), on a scrim `linear-gradient(to top, rgba(0,0,0,.78), rgba(0,0,0,0))` over images.

**2c, Stage:**
- **Stage:** 620 wide, radius 8, `#ECECF1` / `#000`, padding `18px 20px 14px`, gap 10.
  - Meta: a 20 px black tile with a `#ECECF1` "V", then "vercel.com · Chrome · just now" (13 px, .66).
  - The title is 28/33/600; the URL is mono 12/18 at .62.
  - Buttons: "Paste ↵" (30 h, `#000` on `#ECECF1` text), "Open link Ctrl O", "Send to Pixel 8 Ctrl Shift S", a spacer, then a filled star (14 px, `#000`).
- **Other tiles:** 210 wide (images `clamp(130, ar × 224, 420)`), radius 8, `#0D0D10`.
  - The band is 44 h with a 20 px tile (radius 5).
  - Text is 14/21; link titles are 15/21/500; the monogram tile is 24 px.

---

## 4. Card anatomy per clip type (v2)

Every card has the same shell and band (§3.2.1). Card body height is 224 in Cards. The line clamps below come from `build()`.

| Type | Band | Body (card) | Stage (when selected in Cards) | Row (lists) |
|---|---|---|---|---|
| **Text** | App name / time (e.g. "Slack" / "13 min ago") | 15/22, weight 400, `rgba(fg,1)`, clamp `floor((bodyH−24)/22)` = 9 lines, word wrap (`overflow-wrap:anywhere`), search matches highlighted | Text 20/28, 6-line clamp; secondary "Edit Ctrl E"; Send | `Aa` glyph; text, end-ellipsis (middle in Vertical) |
| **Code** | sub adds the language as one lowercase word: "26 min ago · bash", "3 h ago · json", "Sun · sh" | Mono 13/21, one source line per row, nowrap + ellipsis; first token 500 at `rgba(fg,1)`, rest `--t2`; up to `floor((bodyH−24)/21)` lines | Mono 15/24, head 500, rest .68; "Edit Ctrl E"; Send | `>_` (or `{}` for json); first line, mono 13, middle-truncated |
| **Link, previews off** (every card frame) | App name / time | Row: 24 px monogram tile (radius 5, `rgba(fg,.12)` bg, letter `rgba(fg,.9)`) + **domain 15/500** (ellipsis); then **path** mono 13/20 `--t2`, clamp `floor((bodyH−56)/20)` = 8 | **Page title 28/33/600** (3 lines) + `domain+path` mono 12/18 .68; "Open link Ctrl O"; Send. (The stage shows the title even with previews off; see §7.) | Neutral 18 px tile; `domain+path` middle-truncated |
| **Link, previews on** (code path only; no card frame renders it) | same | Tile in the favicon colour, white letter; **domain 12 px `--t3`**; then **title 16/22/500**, clamp `floor((bodyH−56)/22)` = 7 | same as off | Favicon-colour tile; **title** as label (Spotlight list) |
| **Image** | App or "Pixel 8" / time; adds `W × H` only when selected (Mosaic) | Padding 0, bg `rgba(fg,.04)`, centred, `object-fit:contain` at 100%×100% (fitted, never cropped). Width from aspect, clamped 150–460 (Mosaic 130–460). Tall images in Mosaic span 2 rows | Left image box `min(ar×H, 340)` on `rgba(0,0,0,.1)`; title = file name 18/24/600; `W × H` 12 px; "Open Ctrl O"; "Send to Pixel 8 · up to 10 MB" | 20 × 20 contained thumbnail; name middle-truncated |
| **Colour** | App / time | Whole body is the colour; content bottom-aligned; hex mono 15/500, `#000` if luminance > 0.18 else `#fff`. Width 180 (Mosaic 160) | 200 px swatch on the left; hex mono 28/33/600; "Copy HEX 1"; Send | 12 px colour dot; hex mono 13 |
| **Emoji** | App / time | Centred glyph 72 px (Mosaic 44); no name | **No content drawn** (no branch); secondary "Copy only Ctrl ↵"; Send | Glyph 15 px; label = emoji name ("Melting face") |
| **File** | App or "Pixel 8" / time | 28 px file glyph `--t2`; name 15/21/500, clamped to 1–3 lines; size 12 px `--t3` as "3.4 MB · JPEG", "14.2 MB · Debian package" | **No content drawn**; "Open Ctrl O"; "Send to Pixel 8 · up to 10 MB" | 14 px file glyph; name middle-truncated |
| **Masked secret** | App / time | "••••••••••" mono 18, letter-spacing 2 px, `--t2`; caption 12/18 `--t3`: "Hidden · Ctrl U to reveal" ⏎ "Never syncs to your phone". Hover bar has **no send** button | **No content drawn**; secondary "Reveal Ctrl U"; **no Send** | `••` glyph; "Hidden · Ctrl U to reveal" in `--t3` |
| **From phone** (any type) | No app, so: name "**Pixel 8**", sub = time, **neutral band** `rgba(fg,.07)`, 14 px phone glyph at .8 at the right end | as its type | Meta row: phone glyph + "Pixel 8 · 7 min ago" | Sectioned: 12 px phone glyph in the source column; Vertical: none |
| **No source app** | Name = **the time** ("Yesterday"), no sub, neutral band, no tile ("show no icon") | as its type | Meta = time only | No source tile |

**States on a card:**
- **default:** card fill plus a 6% inset ring.
- **hover:** a 32% inset ring plus the action bar.
- **selected:** in Cards, the stage replaces the card. In Mosaic, a 2 px `--ring` outline at offset 2.
- **favourite:** a filled 12 px star in the band, shown only when favourited. The toggle lives in the hover bar, where the star is filled and `rgba(fg,1)` when on.
- **pinned:**
  - a leading group, followed by a full-height hairline;
  - there is no badge;
  - the hover bar's pin glyph turns `rgba(fg,1)` when the clip is pinned.
- **multi-select:**
  - a 2 px `--ring` outline on each chosen card;
  - a 24 px order badge at the bottom right;
  - no hover bar.
- **Ctrl 1–9:** a digit in the band (§3.2.1).

v1 card anatomy, for comparison:
- Content comes first, then one 16 px meta line. Its contents, left to right:
  1. a 14 px app tile, or a phone glyph plus "Pixel 8 ·";
  2. the time;
  3. "· lang";
  4. "· W × H" when selected;
  5. a filled star (`rgba(fg,1)`);
  6. a spacer;
  7. the Ctrl hint digit.
- The card has padding 12, gap 10 and radius 4.
- Text is 14/20, in `--t2` (1 when selected).
- **Colour:** a swatch block (flex 1, radius 4) above the hex in mono 13.
- **Emoji:** 64 px.
- **Secret:** 12 dots in mono 16, with "Hidden · Ctrl U to reveal · never syncs".
- **Card widths:**
  - Cards: text 248, code 300, link 248, colour 128, emoji 128, file 200, secret 220.
  - Mosaic: 300 for text, code, link, file and secret; 150 for colour and emoji.
  - Images: `clamp(140, ar × (cardH−50), 460) + 24` (Mosaic 120).

---

## 5. Interactions and keys

**There is no executable interaction in any file** (§1.2). The DC logic class only renders static frames. Everything below comes from copy, notes and labels.

**Keymap** (the shortcuts sheet, palette, menu, footers, stage and notes, combined):

| Key | Action (and where it's stated) |
|---|---|
| Typing | Searches: "Search — Just type"; "Typing always searches. Every other action uses a chord." |
| Backspace | "Remove last filter" (on an empty query, per the S1 note) |
| Ctrl P | "Filter by type"; "Ctrl P inserts a type token" |
| Alt | "All / Favourites" toggle; the S10 button "Show all clips · Alt" |
| Esc | "Clear, then close"; "Clear search Esc"; "Cancel Esc" in edit; "Clear Esc" in multi-select; "Esc to close" on the sheet; Settings: "Esc goes back to clips" |
| ← → ↑ ↓ | Move. 2c: "Arrowing moves the stage" |
| Ctrl 1–9 | "Pick 1–9". Hints sit in the band on the first nine |
| Space | "Preview"; S4 "Opened with Space" (colour detail) |
| Ctrl click | "Select several" |
| Shift ↑ ↓ | "Extend selection" |
| ↵ | Paste; "Paste all in order ↵" in multi-select; "Enter to paste" (tip) |
| Shift ↵ | Paste as plain text |
| Ctrl ↵ | Copy only (the emoji stage's secondary); "Save & paste" in edit |
| Ctrl M | Merge selected / "Merge into a new clip" |
| Ctrl S | Favourite (sheet, palette, menu); **Save** inside edit; S10 copy "press Ctrl S to keep it here" |
| Ctrl Shift P | Pin to front |
| Ctrl E | Edit / "Edit before pasting" |
| Del | Delete ("Del · keeps pinned and favourites" with multi-select) |
| Ctrl U | Reveal hidden |
| Ctrl Shift S | Send to phone / "Send to Pixel 8" / "Retry sending" (S12) |
| Ctrl O | Open link / Open in browser; "Open" (image, file) |
| Ctrl N | Next code |
| Ctrl I | Import codes |
| Ctrl K | All actions (palette) |
| Ctrl Shift I | Incognito; "Resume capture Ctrl Shift I" |
| Ctrl , | Settings |
| ? | "This sheet" / "Shortcuts ?" in the stage footer |
| 1–4 | Copy HEX / RGB / HSL / OKLCH in colour detail ("press 1–4 to copy"). **"Copy HEX 1" also appears in the list footer and on the stage for a selected colour clip** |
| ↑ / ↓ (Settings) | "↑ and ↓ change the section" (stub intro) |
| Ctrl Alt Shift V | Open Clippy (the S8 copy; the global chord) |

**Hover and selection behaviour:**
- Hovering a card shows the 32% ring and the action bar: send, favourite, pin, edit (text-like clips) and delete.
- Selecting in Cards turns that card into the stage in place.
- Selecting in lists inverts the row; in Vertical it also opens the capsule.
- Right-click opens the context menu (S2) with a "Send to ›" submenu when two phones are paired.
- The note "In the strip, more clips go off the right edge and scroll sideways with the vertical wheel" makes the wheel scroll the strip sideways.
- The designs don't say whether a click pastes or only selects (inferred: it selects, since the stage carries an explicit Paste button).

**Timing:** toasts last 2.4 s. The incognito countdown runs as "Resumes in 4:12", m:ss, tabular. Nothing else has timing.

---

## 6. Settings

The only Settings file is a stub, and it was cut off while being written. It defines just this:
- **Location:** inside the panel, in the 380 px strip; the frame label is "2560 × 380".
- **Layout rule:** "each section uses two or three columns of grouped label–control pairs". "The copy is written for people."
- **Keys:** "↑ and ↓ change the section and Esc goes back to clips."
- **Settings header** (replaces the search header):
  - 52 h, `box-sizing:border-box`, padding `0 10px 0 8px`, gap 10, bottom hairline `rgba(fg,--hl)`;
  - a 32 × 32 back icon button (`ic.back`, never defined; `--t2`, radius 4);
  - "Settings" (14/600);
  - "Esc to go back to clips" (12 `--t3`);
  - a spacer;
  - the file ends here.

It has **no sections, no controls, no section navigation and no copy.** The control vocabulary that does exist elsewhere (toggles, selects, inputs, the hotkey field) **isn't drawn in any file.** The panel files' "Settings — Ctrl ," and the header settings icon are the only other references.

Every item in brief §4B needs design or a decision. Brief §4B lists:
- **General:** sound, notifications, link previews with their note, auto-sync both ways, history size 50–10 000, Clear history, launch at login, crash reports, skip sensitive, incognito auto-off.
- **Shortcuts:** with duplicate and GNOME-conflict warnings, and clearable optional chords.
- **Exclusions:** with detected apps.
- **Layout:** layout, density, theme, accent, position, translucent.
- **Devices.**
- **Actions.**
- **Two-factor codes.**
- **About.**

The parity inventory (PX-23, PX-24, P03-15 to P03-20, PX-06 to PX-08, P06-07, P06-08, P11-15, PX-14, P09-38, P14-03, P14-04 and P14-12) lists what each control must do.

---

## 7. Gaps, ambiguities and contradictions

### 7.1 Brief surfaces no file covers

1. **§4B Settings:** a stub with no content (§6).
2. **§4C Pairing:** QR, the grouped text code, the waiting, connected, failed and expired states (QR timer), and pairing a second phone. Only the entry points exist: the footer's "Pair", the S8 button "Pair a phone", and the palette item "Pair a phone…". The linked file `Clippy Codes and Pairing.dc.html` doesn't exist.
3. **§4D Two-factor codes (the Codes tab), all of it:**
   - the code card (issuer, account, grouped digits, 30 s countdown and warning under 5 s, next code, tags);
   - the "Pasted · not saved to history" state;
   - masked codes;
   - the empty state;
   - HOTP and Steam;
   - the Ente import (choose, password, "Decrypting…", the error states, review, done with "delete export file");
   - the share-link explanation;
   - adding by hand with a live preview;
   - the manage list (rename, delete, pin, reorder);
   - the reassurance copy.
   Only the tab label "Codes" and the keys "Next code Ctrl N" and "Import codes Ctrl I" exist.
4. **§4A state 10, screen-share active (codes masked, with a reason).** Both panel files defer it to the missing Codes and pairing file.
5. **§4E Screenshot editor:** the window, the 52 px toolbar, pen and highlighter, swatches, undo, Save, Copy, and the fresh, drawing, "Copied" and "Saved to …" states. Only "Take screenshot…" in the palette exists. The linked `Clippy Screenshot and Indicator.dc.html` doesn't exist.
6. **§4F GNOME top-bar indicator:** the icon states (normal, incognito, not running) and the menu. Not designed, and its linked file doesn't exist.
7. **§6.1 Design-system page:** the components sheet and the type ramp. The linked `Clippy Design System.dc.html` doesn't exist. These components are never drawn: toggle row, input, select, the hotkey-capture field, the progress row outside S11, and the banner variants.

### 7.2 Holes in the surfaces that are covered

8. **The stage has no content for file, emoji and secret clips.** `SEC` gives them buttons, but no `st*` branch draws the name and size, the glyph, or the dots and "Never syncs" caption. Selecting one in Cards would show only the meta row and the buttons.
9. **The stage drops favourite, pin and delete from the mouse path.** The hover bar is suppressed on the selected clip, and the stage shows only Paste, the secondary action and Send. Those actions are reachable only by keys, Ctrl K or right-click (inferred).
10. **The footer under the stage loses its primary and secondary actions.** It shows "Actions Ctrl K · Shortcuts ?" in every Cards-with-selection frame. Brief §4A says the footer's right side holds "Paste ↵, one type-specific secondary, Actions Ctrl K". v2 moves those onto the stage (2c's suggestion) but never says so in a note.
11. **Link previews: the stage shows the page title though previews are off.** Card frames render previews off (domain plus path), yet the stage for the same link shows "Building an interactive 3D event badge…" at 28 px. Brief §4A says that with previews off the title isn't fetched: "the off state must look finished (domain, path, monogram tile)". The stage's previews-off look is undefined (inferred: the URL path or the domain as title). The previews-on card is never rendered in any card frame.
12. **How the app colour is derived is unspecified.** The band needs an icon colour per source app. The sample `A` table is invented, and v0.4.2 icons are built in for a fixed set of apps, with "a coloured initial" for any other (P03-30). Questions with no answer: how to pick the colour from a real icon; what to do for apps without an icon; and whether the hand-picked deep bands of 2a or v2's `color-mix(… 36% …)` are canonical.
13. **The app band versus the brief.** The band fills a large area of chrome with source-app colour on every card. The designer argues it is "clip-derived" ("Only clips bring colour… app icons"), but the brief's "The chrome has two state hues and nothing else" and "Cards on OLED have no fill and no border" are both bent. That needs the owner's sign-off. No per-type colour was found.
14. **Brief §3 tokens v2 changes** (§2.6):
    - the card fill and inset border;
    - 8 px card radius and 6 px row radius;
    - the 2 px selection ring (the brief removes "the thick ring on the selected card");
    - a 32% hover ring instead of the 4–5% surface;
    - unselected card text at 100%, not 70–75%;
    - 28 px titles;
    - the accent tinting the tab underline, plus a second accent shade on the stage button.
    v1 conforms to every one of these.
15. **Space preview covers colour only.** There is no generic preview for text, link or image (brief §4A state 3). The sheet's "Preview — Space" has no "with an empty query" condition and no Ctrl+Space alternative, which conflicts with typing a space in a search (inferred: the stage is meant to replace a separate preview, per 2c's "so there’s no separate preview mode").
16. **Keys that collide with "typing always searches":**
    - "Copy HEX `1`" is shown in the list footer and on the stage, not only inside colour detail;
    - `?` opens the sheet;
    - Space previews.
    How bare keys coexist with type-to-search isn't stated.
17. **Sub-view chrome:**
    - Edit and colour detail keep the full search header, with no Back or breadcrumb.
    - v0.4.2 replaces the header in sub-views (P03-23).
    - The Settings stub uses a back button.
    - The rule for when the search header gives way is undefined.
18. **Unknowns in onboarding and the sheet:**
    - Only "Tip 1 of 3" is shown; the copy for tips 2 and 3 is missing.
    - The sheet has no Global section (open panel, paste last, pick colour, take screenshot), no Codes keys beyond Next and Import, and no Pair key.
19. **Tokens:** only type and date tokens are shown. The app and device ("From phone") tokens, the Ctrl+P type menu itself, and the token's focused or removing states aren't drawn.
20. **Transfers:**
    - The rows show no speed or ETA, and no "Sent to / Received from" done state (v0.4.2 P12-05 has all three).
    - The header says "4 of 4 slots in use" while listing 5 rows; the failed row is the 5th (inferred: a failed row holds no slot).
    - There is no disabled "too large" state on Send for a clip over 10 MB, though the sample `.deb` is 14.2 MB and the brief says "A disabled action says why".
    - The tooltip has fixed coordinates.
21. **Sync caption states that are missing:** "Connecting to <phone>…" and "<phone> offline · last seen …" (P11-18). The designs add "isn’t responding · 2 clips waiting" and "Capture paused · Pixel 8 connected" (v0.4.2 said "Capture paused · sync off").
22. **New data the designs assume and v0.4.2 doesn't store:**
    - "Copied 3 times" / "copied twice";
    - "First copied" and "Last copied" (v0.4.2 keeps one `created_at` and dedupes on hash; P04-16);
    - per-clip "Delivered to Pixel 8 · 2 s ago" and "Not delivered · phone offline · will retry";
    - "2 clips waiting";
    - the named colour in "--rose" / "@define-color rose";
    - a file kind like "Debian package";
    - the "Undo" on the merge toast.
23. **S2 ambiguity:** the hovered card is the colour clip (id 6), but the menu lists link actions ("Open in browser", "Search the web", "Open in Firefox"). Its position (left 196, top 96) lies over the stage, so it is the selected link's menu (inferred). Which card was right-clicked is never stated.
24. **Themes:**
    - The accent is shown only on OLED, and only one accent (blue `oklch(0.76 0.11 230)`).
    - v0.4.2's presets are Coral `#E95678` (the default), Indigo, Teal, Violet, Bone and custom hex, with fallback inks when an accent is too close to the background (P03-17, P03-18).
    - Accent with Dark or Light isn't defined.
    - "Shown in OLED and Bone" in the Layouts note: every frame is OLED, and "Bone" means the ink and stage (inferred).
    - Density (compact, comfortable, spacious) and the translucent panel aren't shown at all.

### 7.3 Contradictions with v0.4.2 behaviour (parity inventory)

25. **Ctrl+S changes meaning.** It was Send to phone (P12-01, P04-15) and is now Favourite. It also means Save inside Edit (S5), so the same chord does two things depending on the view.
26. **Ctrl+P changes meaning.** It was Pair (PX-17) and is now Filter by type. Pair has no chord left, only Ctrl K, the footer and the empty state.
27. **Single-letter keys moved** (allowed by brief §5):
    - F to Ctrl S;
    - P to Ctrl Shift P;
    - E to Ctrl E;
    - O to Ctrl O;
    - M to Ctrl M;
    - N to Ctrl N;
    - I to Ctrl I.
    Not mapped: the Codes view's **M (mask toggle)** and **P (pin code)** (P09-10, P09-11), **Ctrl+C copy code** (P09-07), **`/` focus search** (PX-18), **Esc cancel transfer** (PX-21), **L cycle layouts** in Settings (P03-09), and the Manage list's F2 and Alt+↑/↓ (P09-35).
28. **The header colour-picker button is removed** (P03-21). It is now only "Pick colour from screen" in Ctrl K, per brief §4A ("only incognito and settings"). The search × button (P03-22) is also gone.
29. **The multi-select check circles on every card** (P04-10) are gone, replaced by order numbers on the chosen cards only. **Shift+click range selection** (P04-09) isn't mentioned; only Shift ↑↓ is.
30. **Changes in colour detail:**
    - It opens with Space, where v0.4.2 used E or Edit (P07-01).
    - Contrast is checked against `#000` and `#fff`, not ink `#16161F`, and the grading scale (AAA, AA, AA large, Fail) is shown only as "AA" and "large only" (P07-05).
    - There is no "Pick another" (P07-07).
    - Click-to-copy shades (P07-04) isn't stated.
    - The "Copy as" rows have no keys.
31. **Edit:**
    - The editor appears only for text, code and links in the hover bar. v0.4.2 also edits emoji (P05-01); the emoji stage offers "Copy only".
    - These aren't shown: the "Loading…" state (P05-02), the mono editor font for code and links (P05-07), and "Edit isn't available for X clips" (P05-09).
32. **Incognito:**
    - The banner copy changed from "New copies aren't saved to history or sent to your phone" to "Clippy isn’t saving or syncing new copies.".
    - v0.4.2's warning-coloured panel border (P06-02) is gone.
33. **Layouts changed from v0.4.2, as the brief asks:**
    - Spotlight is now list plus detail plus info, not "620 px focus pane + 176 px compact cards" (P03-11).
    - Sectioned is now 4 meaningful columns. Its hover action swap and the "Results" column while searching (P03-12) aren't shown.
    - Mosaic spans are now tall images and long text only, not per-type spans (P03-13).
    - Vertical is now single-line rows, not compact cards (P03-14).
    - Cards' density widths of 184, 216 and 248 (P03-10) are replaced by fixed per-type widths.
34. **Empty states:**
    - The onboarding copy changed from "Your clipboard history starts here — …" (P14-10) to "Nothing copied yet …". It hard-codes "Ctrl Alt Shift V", where it should be the user's bound chord (inferred).
    - The seven per-type empty states (P14-11) aren't shown. Type tokens may make them obsolete, which is inferred.
35. **The shortcuts sheet's groups changed.** v0.4.2 had Clips, Select, Codes, Panel and Global, with the global chords read from settings (P14-08). The designs use Find, Move and pick, Paste, Clip, Phone and codes, and Everything else, with no global section.
36. **Transfers moved from a bottom-right banner (P12-05) to a 460 px pane inside the panel.** Toasts no longer stack above transfer banners (P12-09).
37. **The panel's persistence between hide and show** (P03-08) and the deferred **unmount-on-hide** rule aren't addressed. The designs are static.

### 7.4 Ambiguities a builder will hit

38. **Motion:** none specified. Use the brief's 150 ms `cubic-bezier(.2,.9,.3,1)` and instant hover. Also unspecified: how the stage animates when the selection moves, and whether v2 keeps 2a's 2 px selection lift (it doesn't).
39. **The stage at the strip's edges:** the stage is 620 wide in place. Scrolling or keeping it in view (P03-10's "selection stays in view") isn't shown.
40. **Focus states:** brief §5 says "everything shows a focus state". Only the search caret, the selected palette or format row, and the editor outline are drawn. The focus look for buttons, tabs, icon buttons and menu items is undefined.
41. **The Codes tab** has no drawn view, and so no footer copy (v0.4.2: "x of y codes").
42. **Light theme:** only Cards is shown. The light versions of popovers, the sheet, the banner, colour detail and the edit view are inferred from the tokens.
43. **Vertical:** only the list state is shown. These are undefined: palette width, the sheet's six columns in 420 px, colour detail, edit, transfers, empty states, Spotlight, and the Settings layout with vertical docking (PX-23: "the nav wraps along the top").
