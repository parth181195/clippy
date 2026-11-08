#!/usr/bin/env bash
# The official memory measure (spec §2, §8): builds the 500-clip fixture,
# runs the release app with --mem-selftest inside tool/it/session.sh, and
# prints its `mem …` lines.
#
#   tool/mem/run.sh [--mesa] [--legacy] [--layout=<cards|mosaic|sectioned|spotlight>] [--translucent] [--paired] [--shots] [--gate]
#
# 8 rounds of show/scroll/hide (CLIPPY_MEM_ROUNDS), 30 s rests between them
# (CLIPPY_MEM_REST), 60 s after the last. --legacy uses Electron-style
# full-size thumbnails (the upgrade path). --gate exits 1 if the last round
# at rest is over budget (260 MB NVIDIA, 190 MB Mesa, 300 MB Mesa paired), or if PSS still climbs
# more than 2 MB a round between round 3 and the round before last (equal
# rests): a plateau passes, a leak doesn't. --shots adds two screenshot
# editor sessions a round (Enter with a mark, then Esc) on a UI-like 2560x1440
# shot, and a 5120x1440 one in round 1 (plan 6 Task 9).
set -u
MEM=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$MEM/../.." && pwd)
MESA=; GATE=; LEGACY=; LAYOUT=; TRANSLUCENT=; PAIRED=; SHOTS=
for a in "$@"; do
  case "$a" in
    --mesa) MESA=--mesa ;;
    --gate) GATE=1 ;;
    --legacy) LEGACY=--legacy ;;
    --layout=*) LAYOUT=${a#--layout=} ;;
    --translucent) TRANSLUCENT=1 ;; # the runner's marker: an RGBA visual (plan 2b Call 10)
    --paired) PAIRED=1 ;; # a phone paired and connected throughout, in tool/it/netns.sh (plan 5 Call 14)
    --shots) SHOTS=1 ;;
    *) echo "usage: tool/mem/run.sh [--mesa] [--legacy] [--layout=<name>] [--translucent] [--paired] [--shots] [--gate]" >&2; exit 2 ;;
  esac
done
FX=$(mktemp -d -t clippy-fx.XXXXXX)
trap 'rm -rf "$FX"' EXIT
(cd "$ROOT" && dart run tool/mem/make_fixture_db.dart $LEGACY "$FX/clippy.db") >/dev/null || exit 2
# The panel's layout for this run (plan 2b): stored like the app stores it.
[ -z "$LAYOUT" ] || python3 -c "import sqlite3,sys; d=sqlite3.connect(sys.argv[1]); d.execute(\"INSERT OR REPLACE INTO settings(key,value) VALUES('layout',?)\", (sys.argv[2],)); d.commit()" "$FX/clippy.db" "$LAYOUT" || exit 2
LOG="$MEM/last-run${MESA:+-mesa}${LEGACY:+-legacy}${LAYOUT:+-$LAYOUT}${TRANSLUCENT:+-translucent}${PAIRED:+-paired}${SHOTS:+-shots}.log"
if [ -n "$SHOTS" ]; then
  mkdir -p "$FX/shots" && python3 -I "$MEM/make_shot_fixtures.py" "$FX/shots" || exit 2
  export CLIPPY_MEM_SHOTS="$FX/shots"
fi
if [ -n "$PAIRED" ]; then
  # A keyless paired row (the phone's first HELLO stores its key) and a
  # 10 MiB file to send; the fake phone sends 10 MiB back, then stays.
  FILEID=$(python3 -I - "$FX" <<'PY'
import base64, hashlib, json, os, sqlite3, sys
fx = sys.argv[1]
psk = bytes([7] * 32)
d = sqlite3.connect(os.path.join(fx, 'clippy.db'))
d.execute("INSERT INTO paired_devices(device_id, name, pubkey, psk, paired_at) VALUES ('phone-1', 'Pixel 8', ?, ?, 1)", (b'', psk))
big = os.urandom(10 * 1024 * 1024)
cur = d.execute('INSERT INTO clips(content_type, content, mime, content_hash, preview, created_at) VALUES (?,?,?,?,?,?)',
                ('file', big, 'application/octet-stream', hashlib.sha256(big).hexdigest(), 'big.bin', 1))
d.commit()
os.makedirs(os.path.join(fx, 'phone'))
os.makedirs(os.path.join(fx, 'probe'))
json.dump({'host': '127.0.0.1', 'port': 43117, 'psk': base64.b64encode(psk).decode(), 'id': 'phone-1', 'name': 'Pixel 8'},
          open(os.path.join(fx, 'phone', 'state.json'), 'w'))
open(os.path.join(fx, 'phone.bin'), 'wb').write(os.urandom(10 * 1024 * 1024))
print(cur.lastrowid)
PY
) || exit 2
  (cd "$ROOT" && dart compile exe tool/it/fake_phone.dart -o "$FX/fake_phone") >/dev/null || exit 2
  "$ROOT/tool/it/session.sh" $MESA --net -- bash -c '
    FX=$0; FILEID=$1
    "$APP" --hidden --mem-selftest "$FX" --sync-probe "$FX/probe" --sync-host 127.0.0.1 &
    APPPID=$!
    for _ in $(seq 1 120); do [ -f "$FX/probe/cmd" ] && break; sleep 0.25; done
    sleep 2
    # CLIPPY_MEM_NO_TRANSFER=1: connected, but no file either way (to tell the two apart).
    if [ -n "${CLIPPY_MEM_NO_TRANSFER:-}" ]; then FILE=(); else FILE=(--file "$FX/phone.bin" --kind file --mime application/octet-stream); fi
    "$FX/fake_phone" --state "$FX/phone" "${FILE[@]}" --listen 100000 >"$FX/phone.log" 2>&1 &
    PHONE=$!
    sleep 3
    [ -n "${CLIPPY_MEM_NO_TRANSFER:-}" ] || echo "send $FILEID phone-1" >>"$FX/probe/cmd"
    wait "$APPPID"; rc=$?
    kill "$PHONE" 2>/dev/null; wait "$PHONE" 2>/dev/null
    echo "[clippy] phone: $(grep -c "\"type\":\"FILE_CHUNK\"" "$FX/phone.log") chunks in, $(grep -o "\"event\":\"file\"[^}]*" "$FX/phone.log" | head -1)"
    exit $rc' "$FX" "$FILEID" >"$LOG" 2>&1
else
  "$ROOT/tool/it/session.sh" $MESA -- bash -c '[ -z "$1" ] || { mkdir -p "$XDG_CONFIG_HOME/clippy/clippy" && touch "$XDG_CONFIG_HOME/clippy/clippy/translucent"; }; "$APP" --hidden --mem-selftest "$0"' "$FX" "$TRANSLUCENT" >"$LOG" 2>&1
fi
grep -E '^\[clippy\] (phone|\[sync\] (listening|paired|HELLO))' "$LOG" | head -4
grep -E '^\[clippy\] mem ' "$LOG" | sed 's/^\[clippy\] //'
[ -n "$GATE" ] || exit 0

mapfile -t REST < <(grep -E '^\[clippy\] mem r[0-9]+ rest' "$LOG" | sed -E 's/.* pss=([0-9]+).*/\1/')
N=${#REST[@]}
BUDGET=$([ -n "$MESA" ] && echo 190 || echo 260) # Mesa raised from 180 by the owner, 2026-11-06 (Panel v2)
# Mesa with a phone paired: 300, the owner, 2026-11-08. A ~13 MB block follows large transfers
# there (179–200 MB since plan 6's arena fix); the slope rule below still catches a leak.
[ -n "$MESA" ] && [ -n "$PAIRED" ] && BUDGET=300
if [ "$N" -lt 5 ]; then echo "gate: FAIL (only $N rounds; see $LOG)"; exit 1; fi
LAST=${REST[$((N - 1))]}; FROM=${REST[2]}; TO=${REST[$((N - 2))]}; SPAN=$((N - 4))
if [ "$LAST" -gt "$BUDGET" ]; then echo "gate: FAIL r$N=$LAST MB > $BUDGET MB"; exit 1; fi
if [ $((TO - FROM)) -gt $((2 * SPAN)) ]; then echo "gate: FAIL still climbing: r3 $FROM → r$((N - 1)) $TO MB (> 2 MB a round)"; exit 1; fi
echo "gate: OK r$N=$LAST MB (budget $BUDGET); r3 $FROM → r$((N - 1)) $TO MB over $SPAN rounds"
