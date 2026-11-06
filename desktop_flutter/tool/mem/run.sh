#!/usr/bin/env bash
# The official memory measure (spec §2, §8): builds the 500-clip fixture,
# runs the release app with --mem-selftest inside tool/it/session.sh, and
# prints its `mem …` lines.
#
#   tool/mem/run.sh [--mesa] [--gate]
#
# --gate exits 1 if, after round 3, PSS at rest is over budget (260 MB NVIDIA,
# 180 MB Mesa) or grew more than 8 MB since round 2.
set -u
MEM=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$MEM/../.." && pwd)
MESA=; GATE=
for a in "$@"; do
  case "$a" in
    --mesa) MESA=--mesa ;;
    --gate) GATE=1 ;;
    *) echo "usage: tool/mem/run.sh [--mesa] [--gate]" >&2; exit 2 ;;
  esac
done
FX=$(mktemp -d -t clippy-fx.XXXXXX)
trap 'rm -rf "$FX"' EXIT
(cd "$ROOT" && dart run tool/mem/make_fixture_db.dart "$FX/clippy.db") >/dev/null || exit 2
LOG="$MEM/last-run${MESA:+-mesa}.log"
"$ROOT/tool/it/session.sh" $MESA -- bash -c '"$APP" --hidden --mem-selftest "$0"' "$FX" >"$LOG" 2>&1
grep -E '^\[clippy\] mem ' "$LOG" | sed 's/^\[clippy\] //'
[ -n "$GATE" ] || exit 0

pss() { grep -E "^\[clippy\] mem $1 " "$LOG" | sed -E 's/.* pss=([0-9]+).*/\1/'; }
R2=$(pss 'r2 rest\+60s'); R3=$(pss 'r3 rest\+60s')
BUDGET=$([ -n "$MESA" ] && echo 180 || echo 260)
if [ -z "$R3" ] || [ -z "$R2" ]; then echo "gate: FAIL (no round-3 figures; see $LOG)"; exit 1; fi
if [ "$R3" -gt "$BUDGET" ]; then echo "gate: FAIL r3=$R3 MB > $BUDGET MB"; exit 1; fi
if [ $((R3 - R2)) -gt 8 ]; then echo "gate: FAIL grew $((R3 - R2)) MB from r2 to r3"; exit 1; fi
echo "gate: OK r3=$R3 MB (budget $BUDGET), r3-r2=$((R3 - R2)) MB"
