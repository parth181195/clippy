#!/usr/bin/env bash
# The spec §8 soak (plan 7 Call 9): 24 h of real use at rest — 25 rounds of
# the panel's show/scroll/hide plus two screenshot editor sessions each (50
# screenshots, half copied with a mark, half closed with Esc), spread evenly.
# Passes when the last round at rest is within budget (260 / 190 MB) and PSS
# shows no upward trend: the least-squares slope over rounds 3–25 is at most
# 0.1 MB a round.
#
#   tool/mem/soak.sh [--hours N] [--mesa]      (default 24 h; --hours 1 proves the harness)
#
# Runs in tool/it/session.sh like every gate; run it alone.
set -u
MEM=$(cd "$(dirname "$0")" && pwd)
HOURS=24; MESA=
while [ $# -gt 0 ]; do
  case "$1" in
    --hours) HOURS=$2; shift 2 ;;
    --mesa) MESA=--mesa; shift ;;
    *) echo "usage: tool/mem/soak.sh [--hours N] [--mesa]" >&2; exit 2 ;;
  esac
done
ROUNDS=25
# Each round's work (scroll, two editors) takes about a minute.
REST=$(( HOURS * 3600 / ROUNDS - 60 )); [ "$REST" -ge 10 ] || REST=10
LOG="$MEM/last-soak${MESA:+-mesa}.log"
echo "soak: $ROUNDS rounds, ${REST} s rests (~${HOURS} h) → $LOG"
RUNLOG="$MEM/last-run${MESA:+-mesa}-shots.log"
# Never grade an older run's log (plan 7 final review).
rm -f "$RUNLOG" "$LOG"
if ! CLIPPY_MEM_ROUNDS=$ROUNDS CLIPPY_MEM_REST=$REST CLIPPY_IT_TIMEOUT=$(( HOURS * 3600 + 3600 )) \
  "$MEM/run.sh" $MESA --shots >"$MEM/last-soak-run.txt" 2>&1; then
  echo "soak: FAIL (run.sh failed; see $MEM/last-soak-run.txt)"; exit 1
fi
cp "$RUNLOG" "$LOG"
python3 -I - "$LOG" "$([ -n "$MESA" ] && echo 190 || echo 260)" <<'PY'
import re, sys
log, budget = sys.argv[1], int(sys.argv[2])
rest = [int(m[1]) for m in re.finditer(r'mem r\d+ rest\+\d+s pss=(\d+)', open(log).read())]
shots = len(re.findall(r'\[shot\] editor closed', open(log).read()))
print(f"rounds at rest: {' '.join(map(str, rest))}  ({shots} editor sessions)")
if len(rest) < 25:
    print(f'soak: FAIL (only {len(rest)} rounds; see {log})'); sys.exit(1)
ys = rest[2:]
xs = list(range(3, 3 + len(ys)))
mx, my = sum(xs) / len(xs), sum(ys) / len(ys)
slope = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / sum((x - mx) ** 2 for x in xs)
ok = rest[-1] <= budget and slope <= 0.1
print(f"soak: {'OK' if ok else 'FAIL'} r25={rest[-1]} MB (budget {budget}); slope r3–r25 {slope:+.3f} MB a round (≤ 0.1)")
sys.exit(0 if ok else 1)
PY
