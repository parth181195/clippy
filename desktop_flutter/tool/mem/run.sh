#!/usr/bin/env bash
# The official memory measure (spec §2, §8): builds the 500-clip fixture,
# runs the release app with --mem-selftest inside tool/it/session.sh, and
# prints its `mem …` lines.
#
#   tool/mem/run.sh [--mesa] [--legacy] [--layout=<cards|mosaic|sectioned|spotlight>] [--translucent] [--gate]
#
# 8 rounds of show/scroll/hide (CLIPPY_MEM_ROUNDS), 30 s rests between them
# (CLIPPY_MEM_REST), 60 s after the last. --legacy uses Electron-style
# full-size thumbnails (the upgrade path). --gate exits 1 if the last round
# at rest is over budget (260 MB NVIDIA, 190 MB Mesa), or if PSS still climbs
# more than 2 MB a round between round 3 and the round before last (equal
# rests): a plateau passes, a leak doesn't.
set -u
MEM=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$MEM/../.." && pwd)
MESA=; GATE=; LEGACY=; LAYOUT=; TRANSLUCENT=
for a in "$@"; do
  case "$a" in
    --mesa) MESA=--mesa ;;
    --gate) GATE=1 ;;
    --legacy) LEGACY=--legacy ;;
    --layout=*) LAYOUT=${a#--layout=} ;;
    --translucent) TRANSLUCENT=1 ;; # the runner's marker: an RGBA visual (plan 2b Call 10)
    *) echo "usage: tool/mem/run.sh [--mesa] [--legacy] [--layout=<name>] [--translucent] [--gate]" >&2; exit 2 ;;
  esac
done
FX=$(mktemp -d -t clippy-fx.XXXXXX)
trap 'rm -rf "$FX"' EXIT
(cd "$ROOT" && dart run tool/mem/make_fixture_db.dart $LEGACY "$FX/clippy.db") >/dev/null || exit 2
# The panel's layout for this run (plan 2b): stored like the app stores it.
[ -z "$LAYOUT" ] || python3 -c "import sqlite3,sys; d=sqlite3.connect(sys.argv[1]); d.execute(\"INSERT OR REPLACE INTO settings(key,value) VALUES('layout',?)\", (sys.argv[2],)); d.commit()" "$FX/clippy.db" "$LAYOUT" || exit 2
LOG="$MEM/last-run${MESA:+-mesa}${LEGACY:+-legacy}${LAYOUT:+-$LAYOUT}${TRANSLUCENT:+-translucent}.log"
"$ROOT/tool/it/session.sh" $MESA -- bash -c '[ -z "$1" ] || { mkdir -p "$XDG_CONFIG_HOME/clippy/clippy" && touch "$XDG_CONFIG_HOME/clippy/clippy/translucent"; }; "$APP" --hidden --mem-selftest "$0"' "$FX" "$TRANSLUCENT" >"$LOG" 2>&1
grep -E '^\[clippy\] mem ' "$LOG" | sed 's/^\[clippy\] //'
[ -n "$GATE" ] || exit 0

mapfile -t REST < <(grep -E '^\[clippy\] mem r[0-9]+ rest' "$LOG" | sed -E 's/.* pss=([0-9]+).*/\1/')
N=${#REST[@]}
BUDGET=$([ -n "$MESA" ] && echo 190 || echo 260) # Mesa raised from 180 by the owner, 2026-11-06 (Panel v2)
if [ "$N" -lt 5 ]; then echo "gate: FAIL (only $N rounds; see $LOG)"; exit 1; fi
LAST=${REST[$((N - 1))]}; FROM=${REST[2]}; TO=${REST[$((N - 2))]}; SPAN=$((N - 4))
if [ "$LAST" -gt "$BUDGET" ]; then echo "gate: FAIL r$N=$LAST MB > $BUDGET MB"; exit 1; fi
if [ $((TO - FROM)) -gt $((2 * SPAN)) ]; then echo "gate: FAIL still climbing: r3 $FROM → r$((N - 1)) $TO MB (> 2 MB a round)"; exit 1; fi
echo "gate: OK r$N=$LAST MB (budget $BUDGET); r3 $FROM → r$((N - 1)) $TO MB over $SPAN rounds"
