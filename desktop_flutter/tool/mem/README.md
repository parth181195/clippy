# Memory harness

The official measure for spec §2's budgets: PSS of the app process in an
isolated headless session (`tool/it/session.sh`), after real use.

```bash
flutter build linux --release
tool/mem/run.sh            # NVIDIA (the owner's reference PC)
tool/mem/run.sh --mesa     # Mesa software GL
tool/mem/run.sh --gate     # exit 1 if over budget or still growing
```

| Budget at rest (after round 3) | NVIDIA | Mesa |
|---|---|---|
| PSS | ≤ 260 MB | ≤ 180 MB |
| Growth r2 → r3 | ≤ 8 MB | ≤ 8 MB |

On Intel/AMD integrated GPUs PSS misses GPU buffers (GEM/GTT); measuring
there must add `drm-total-*` from `/proc/<pid>/fdinfo` (spec §2).

## Results

| Date | Build | NVIDIA | Mesa | Notes |
|---|---|---|---|---|
| 2026-11-06 | plan 1, Task 3 | fresh hidden 194 (uss 181) | fresh hidden 133 (uss 126) | Idle baseline: an empty window. Spike: 195 / 134 |
| 2026-11-06 | plan 1, Task 8 (bare strip, 500 clips) | fresh hidden 125; at rest r1 241, r2 242, **r3 246** (r3−r2 4) — gate OK | fresh hidden 115; at rest r1 157, r2 162, **r3 169** (r3−r2 7) — gate OK | The window is never shown before first use, so a hidden start has no GPU surface yet (125 vs 194 MB). Peak while scrolled: 251 / 271 |
