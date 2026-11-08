# Memory harness

The official measure for spec §2's budgets: PSS of the app process in an
isolated headless session (`tool/it/session.sh`), after real use.

```bash
flutter build linux --release
tool/mem/run.sh            # NVIDIA (the owner's reference PC)
tool/mem/run.sh --mesa     # Mesa software GL
tool/mem/run.sh --gate     # exit 1 if over budget or still growing
```

| Gate | NVIDIA | Mesa |
|---|---|---|
| PSS at rest after the last round (60 s rest) | ≤ 260 MB | ≤ 190 MB (180 until plan 2a; the owner raised it for Panel v2); `--paired` ≤ 300 MB (the owner, 2026-11-08) |
| Slope, round 3 → the round before last (equal 30 s rests) | ≤ 2 MB a round | ≤ 2 MB a round |

8 rounds by default (`CLIPPY_MEM_ROUNDS`, `CLIPPY_MEM_REST`). `--legacy`
measures an upgraded Electron history (full-size "thumbnails"). A deliberate
leak (`CLIPPY_MEM_LEAK_MB=6`) fails the gate.

- **`--paired`** (plan 5): a phone connected throughout, in `tool/it/netns.sh`, with 10 MiB each way first.
- **`--shots`** (plan 6): two screenshot editor sessions each round after the hide, Enter with a mark and then Esc, on
  a UI-like 2560×1440 shot (`make_shot_fixtures.py`, ~0.35 MB); round 1 adds a 5120×1440 one.
- **Diagnosis:**
  - `CLIPPY_MEM_SHOTS_MODE` (`enter`, `esc`, `window` for the editor's window alone, `image` for the preview alone);
  - every rest line (and with `--shots` the shots line) adds PSS by mapping: `heap` (main arena), `dart` (Dart's
    named spaces), `anon` (other arenas and large mallocs), `gpu`, `libs`; then glibc's own count over all arenas,
    `malloc=<in use>/free=<held free>/mmap=<mmapped>` MB: in use climbing is a leak, free climbing is fragmentation
    (plan 7: in use climbed 0.5 MB a round with the Linux embedder's leaked semantics nodes, then stayed at 82);
  - `GLIBC_TUNABLES` reaches the app (e.g. `glibc.malloc.arena_max=2`).
- **`tool/mem/soak.sh [--hours N]`** (plan 7): §8's 24 h soak, 25 rounds with `--shots` (50 screenshots); the
  least-squares slope over rounds 3–25 must stay at or under 0.1 MB a round.

On Intel/AMD integrated GPUs PSS misses GPU buffers (GEM/GTT); measuring
there must add `drm-total-*` from `/proc/<pid>/fdinfo` (spec §2).

## Results

| Date | Build | NVIDIA | Mesa | Notes |
|---|---|---|---|---|
| 2026-11-06 | plan 1, Task 3 | fresh hidden 194 (uss 181) | fresh hidden 133 (uss 126) | Idle baseline: an empty window. Spike: 195 / 134 |
| 2026-11-06 | plan 1, Task 8 (bare strip, 500 clips) | fresh hidden 125; at rest r1 241, r2 242, **r3 246** (r3−r2 4) — gate OK | fresh hidden 115; at rest r1 157, r2 162, **r3 169** (r3−r2 7) — gate OK | The window is never shown before first use, so a hidden start has no GPU surface yet (125 vs 194 MB). Peak while scrolled: 251 / 271 |
| 2026-11-06 | plan 1 after the final review (8 rounds) | r8 **248** (r3 247 → r7 244); legacy r8 **250** (249 → 248) — gate OK | r8 **169** (156 → 158); legacy r8 **169** (167 → 171) — gate OK | A plateau on all four: Mesa swings 156–176 round to round with no trend |
| 2026-11-06 | plan 2a Task 7: the v2 panel (header, cards with the stage, footer) | r8 **254** (r3 245 → r7 247) — gate OK | r8 **172** (162 → 167) — gate OK | The v2 cards alone (Task 6, in plan 1's strip): NVIDIA 257, Mesa 156. NVIDIA headroom is ~6 MB |
| 2026-11-06 | plan 2a end (940d6c3): the whole v2 panel | r8 258 (r3 257 → r7 265) OK; legacy **FAIL** slope (246 → 259) | r8 178 OK; legacy **FAIL** r8 210 | Diagnosed: the list query and the stage read whole image blobs (`substr()` on a BLOB) |
| 2026-11-06 | plan 2a final-review fix pass (9a6d101): no blob reads | r8 **254** (258 → 260) OK; legacy r8 **252** (247 → 253) OK | r8 **180** (179 → 184) OK; legacy r8 **183** — over 180 by 3 | Mesa rounds swing ±7 MB; the v2 panel sits ~10 MB above plan 1's strip on Mesa. The weight axis on the variable fonts isn't the cause (short runs: 182 vs 181) |
| 2026-11-06 | the owner raised the Mesa budget to 190 MB | — | the fix pass (180, legacy 183) passes: r8 ≤ 190, slopes 179 → 184 and 179 → 181 within 2 MB a round | Design doc §2 updated |
| 2026-11-06 | plan 2b Task 6 (94964c8): Mosaic; `--layout=<name>` | Cards r8 254 (258 → 260); Mosaic r8 257 (252 → 246) — OK | Cards r8 183 (185 → 188); Mosaic r8 184 (180 → 177) — OK | |
| 2026-11-06 | plan 2b Task 11 (0f178e7): translucent; `--translucent` plants the runner's marker | r8 254 (253 → 258) — OK | r8 179 (170 → 171) — OK | The isolated session grants the RGBA visual |
| 2026-11-06 | plan 2b end (d5174c7), run alone | r8 251 (255 → 249); legacy r8 251 (259 → 253) — OK | r8 187 (169 → 173) OK; legacy **FAIL** slope (173 → 184), r8 177 | Rounds swing ±8 MB on Mesa. An earlier run of this build while test suites loaded the CPU failed both Mesa gates (r7 190; legacy r8 192) |
| 2026-11-07 | plan 2b, the GTK default size 1 × 1 (2d47fa6) | r8 **251** (243 → 243); legacy r8 **252** (253 → 254) — OK | r8 **162** (157 → 164) OK; legacy **FAIL** slope (165 → 178), r8 175 | The hidden window is now 200 × 200, not 1280 × 380 (a non-resizable GTK window kept its 1280 default as a minimum): Mesa −25 MB. Legacy over 16 rounds: 165 170 167 167 166 174 170 171 169 171 168 164 183 174 169 180 — a plateau with single-round spikes, and the gate's rule passes at 16 (r3 167 → r15 169, r16 180). The 8-round slope check compares two single rounds, so one spike on r7 fails it; comparing medians would not. Left for the owner |
| 2026-11-07 | plan 3 end (df1c8ed), run alone | r8 **253** (247 → 245) OK; legacy **FAIL** r8 261 (rounds 246–261) | r8 **176** (161 → 165) OK; legacy **FAIL** slope (165 → 175), r8 172 | An earlier run under the loops failed all four. A/B on NVIDIA legacy: M2b 250–253 flat (pass, twice); M3 256–259; M3 with the secret check cached per clip (the next commit) 255–257 with dips to 244–246 every third round — Dart garbage a major GC clears, about 4 MB on most rounds. **At the 260 edge: for the owner** |
| 2026-11-07 | plan 4 end (two-factor codes), run alone | r8 **247** (248 → 247) OK; legacy r8 **259** (261 → 260) OK, rounds 3 and 6 at 261–262 | r8 **170** (164 → 171) OK; legacy r8 **177** (171 → 177) OK | Codes add a service and controller at rest; the self-test skips the keyring. NVIDIA legacy still at the 260 edge (as plan 3) |
| 2026-11-07 | plan 5 (M5) wired, run alone | r8 261 FAIL, legacy 266 FAIL; a same-session A/B against the M4 bundle: M4 243–252, M5 246–260 at rest: M5 costs about 7 MB once the panel is used | r8 **172** OK; legacy r8 **180** OK | `--paired` (new: a phone connected throughout in tool/it/netns.sh, 10 MiB each way first): NVIDIA r8 **254** OK; Mesa r8 197 FAIL |
| 2026-11-07 | plan 5 end: `phones()` cached per change (every card asked by SQL on each build); the native heap trimmed after each transfer | r8 **254** OK (245 → 254); legacy r8 **261** FAIL (251–261) | `--paired`: r8 184 OK, 201, 203 FAIL over three runs (rounds 173–203; fresh-hidden 138 → 126 with the trim) | Mesa paired swings about 15 MB a run; NVIDIA legacy is plan 3's 260 edge. **Both for the owner** |
| 2026-11-07 | plan 5 final-review fixes and plan 6 (M6) wired (a261cb7 + Task 9), run alone | r8 **253** OK; legacy 266 FAIL; paired r8 255, slope FAIL (one round at 262) | r8 **180** OK; legacy r8 **178** OK; paired 222 FAIL | `--shots` (new): NVIDIA 307 FAIL (269 → 305, then flat), Mesa 328 FAIL (205 → 328, ~15 MB a round). Diagnosed (plan 6 ledger): not the window, not the image, not Dart's heap (12–21 MB, flat) but glibc's per-thread arenas (~90 MB of unnamed anon), then main-heap fragmentation once the dynamic mmap threshold rose |
| 2026-11-07 | the runner sets `M_ARENA_MAX` 2 and a fixed 128 KB `M_MMAP_THRESHOLD` (plan 6 Task 9) | r8 **244** OK (241 → 243); legacy r8 257, slope FAIL (243 → 255); paired r8 **254** OK; `--shots` r8 **247** OK (248 → 240) | r8 **156** OK; legacy r8 **163** OK; paired r8 **183** OK; `--shots` r8 **189** OK (181 → 182) | Every gate drops: NVIDIA −9, Mesa −24, Mesa paired −39, `--shots` −60 / −139. NVIDIA legacy is under budget at r8 for the first time since M3, but its slope fails |
| 2026-11-07 | plan 7 (M7) wired, with its final-review fixes (22f8c55), run alone | r8 **245** OK; legacy r8 **249** OK, but 16 rounds 243 → 260 (r16 at the budget); paired r8 **254** OK; `--shots` r8 **246** OK | r8 **159** OK; legacy r8 **163** OK; paired r8 **181** OK; `--shots` r8 **178** OK | `soak.sh --hours 1` (new; 25 rounds of the panel and two editor sessions, 84 s rests) FAIL: r25 259, slope +0.61 MB a round (≤ 0.1). glibc's in use (the new `malloc=` column) climbed 0.5 MB a round with free flat: a leak. Heap dumps: one `FlAccessibleNode` per semantics node ever sent, never freed by Flutter's Linux embedder (plan 7 ledger) |
| 2026-11-07 | the app's semantics sent only while AT-SPI asks (1026f6a), run alone | r8 **251** OK; legacy r8 **241** OK, 16 rounds **238 → 241** (r3 239 → r15 240); paired r8 250, slope FAIL (r3 237 → r7 246), then 16 rounds r16 **252** OK (r3–r15 249–250); `--shots` r8 **243** OK | r8 **161** OK; legacy r8 **156** OK; paired r8 **187** OK; `--shots` r8 **179** OK | Soak `--hours 1`: r25 **251** OK, slope **+0.041**; malloc in use flat at 82 MB. NVIDIA legacy is flat for the first time since M3 (observed after 1026f6a). Paired's 8-round fail: `dart=` 11 at r3 (just after a collection) refilling to 20; over 16 rounds `dart=` stays at 20 and malloc at 82, so the 8-round window caught the refill. Mesa paired is 3 MB under budget (it swings, as since M5) |
| 2026-11-07 | plan 8 (e2c10bd: bounded clipboard reads, the dash question, the date token, the column's forms), run alone | r8 **251** OK; legacy r8 **250** OK, 16 rounds r16 **249** (r3 246 → r15 247); paired r8 **251** OK; `--shots` r8 **240** OK | r8 **169** OK; legacy r8 **172** OK; paired r8 192 **FAIL**; `--shots` r8 **190**, at the budget (r6 194) | Soak `--hours 1`: r25 **241** OK, slope **+0.014**. Mesa paired, same-session A/B, alternating: 6eed4ea 193, 179, 194; e2c10bd 194, 200, 193 — the failure was there before plan 8 (plan 7's 187 was a good draw). It's one block of about 13 MB in malloc's mmapped blocks (`mmap=` 19–20 ↔ 29–33, 41 once), which comes and goes at rest and is usually there at r8. It comes with the two 10 MiB transfers: with `CLIPPY_MEM_NO_TRANSFER=1` (one run), `mmap=` stays at 11–16 and r8 is **177** OK, though PSS still moved 171–187, in `heap=`. Plain Mesa moves only 13 ↔ 17; NVIDIA reads 56 with or without a phone. What holds it wasn't found in the time-box. **Accepted by the owner (2026-11-08):** Mesa paired has its own limit now, 300 MB (the owner said 300–400 would work); its slope rule is unchanged |
