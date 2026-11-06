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
| PSS at rest after the last round (60 s rest) | ≤ 260 MB | ≤ 190 MB (180 until plan 2a; the owner raised it for Panel v2) |
| Slope, round 3 → the round before last (equal 30 s rests) | ≤ 2 MB a round | ≤ 2 MB a round |

8 rounds by default (`CLIPPY_MEM_ROUNDS`, `CLIPPY_MEM_REST`). `--legacy`
measures an upgraded Electron history (full-size "thumbnails"). A deliberate
leak (`CLIPPY_MEM_LEAK_MB=6`) fails the gate.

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
