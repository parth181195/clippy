#!/usr/bin/env bash
# Memory and idle CPU, inside desktop_flutter/tool/it/session.sh (run it alone):
#
#   FX=<make_fixture_db.dart's file> session.sh [--mesa] -- desktop-rs/tool/it/mem.sh
#
# ROUNDS (8) of show, scroll, search, hide, with REST (15) seconds between them; then the CPU the app
# uses in 20 s hidden and 20 s shown. The owner's limit for this app (2026-12-03):
# 400 MB at rest; and, as 0.5's gate, no round adding more than 2 MB.
set -u
call() { gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method "io.clippy.App.$1" "${@:2}" >/dev/null 2>&1; }
waitfor() { for _ in $(seq 1 "$2"); do eval "$1" && return 0; sleep 0.25; done; return 1; }
FAILS=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; FAILS=$((FAILS + 1)); }
echo "0 0 1920 1080" >"$T/answer"
gjs -m "$IT/fake-shell.js" "$T/answer" >"$T/fake.log" 2>&1 &
mkdir -p "$(dirname "$CLIPPY_DB")"
cp "$FX" "$CLIPPY_DB"
"$APP" --hidden >"$T/app.log" 2>&1 &
PID=$!
waitfor 'grep -q "\[clippy\] ready" "$T/app.log"' 80 && ok "starts on the 500-clip history" || { bad "start"; cat "$T/app.log"; exit 1; }
pss() { awk '/^Pss:/{p=$2} /^Pss_Anon:/{a=$2} /^Pss_Shmem:/{s=$2} END{printf "%d %d %d", p/1024, a/1024, s/1024}' "/proc/$PID/smaps_rollup"; }
ticks() { awk '{print $14 + $15}' "/proc/$PID/stat"; }
key() { for k in "$@"; do xdotool key "$k"; sleep 0.08; done; }
sleep 5
echo "  | hidden, never shown: $(pss) MB (total, anonymous, shared memory)"
mapped() { xwininfo -id "$1" 2>/dev/null | sed -n 's/.*Map State: //p'; }
# What the window shows, as a checksum: proof that the wheel moved the strip.
pixels() { xwd -silent -id "$1" 2>/dev/null | md5sum | cut -c1-12; }
REST_AT=(); TYPED=0; SHOWED=0; SCROLLED=0
for r in $(seq 1 "${ROUNDS:-8}"); do
  call SetFocusedApp org.gnome.TextEditor
  call Show; sleep 1.2
  id=$(xdotool search --name '^Clippy$' | head -1)
  [ "$(mapped "$id")" = IsViewable ] && SHOWED=$((SHOWED + 1))
  xdotool mousemove --window "$id" 900 200; sleep 0.3
  before=$(pixels "$id")
  for _ in $(seq 1 60); do xdotool click 5; sleep 0.02; done
  sleep 0.5; [ "$(pixels "$id")" != "$before" ] && SCROLLED=$((SCROLLED + 1))
  key Right Right Right Right Right Right Right Right Right Right
  SHOWN=$(pss)
  # Hidden with the query typed, so the panel's own state line says whether the keys arrived.
  xdotool type --delay 40 "shot$r"; sleep 0.8; call Hide; sleep 0.5
  grep -q "\[panel\] state q=shot$r " "$T/app.log" && TYPED=$((TYPED + 1))
  call Show; sleep 0.8; key Escape; sleep 0.3; call Hide
  sleep "${REST:-15}"
  echo "  | r$r shown $SHOWN, at rest $(pss)"
  REST_AT+=("$(pss | cut -d' ' -f1)")
done
[ "$SHOWED" = "$r" ] && ok "the panel was on screen in all $r rounds" || bad "the panel was on screen in $SHOWED of $r rounds"
[ "$SCROLLED" = "$r" ] && ok "the wheel moved the strip in all $r rounds" || bad "the wheel moved the strip in $SCROLLED of $r rounds"
[ "$TYPED" = "$r" ] && ok "the keys arrived in all $r rounds" || bad "the keys arrived in $TYPED of $r rounds"
N=${#REST_AT[@]}; LAST=${REST_AT[$((N - 1))]}; FROM=${REST_AT[2]}
[ "$LAST" -le 400 ] && ok "at rest $LAST MB (400)" || bad "at rest $LAST MB (400)"
[ $((LAST - FROM)) -le $((2 * (N - 3))) ] && ok "it doesn't climb: r3 $FROM MB, r$N $LAST MB" || bad "it climbs: r3 $FROM MB, r$N $LAST MB"
a=$(ticks); sleep 20; b=$(ticks)
# The rounds see only the newest clips. WALKS (3) times through the whole history (the selection wraps),
# the same rest after each: every image is decoded each time, so a kept one shows.
WALK_AT=()
for w in $(seq 1 "${WALKS:-3}"); do
  call SetFocusedApp org.gnome.TextEditor; call Show; sleep 1.2
  for _ in $(seq 1 500); do xdotool key Right; sleep 0.03; done; sleep 1
  WALKED=$(pss); call Hide; sleep "${REST:-15}"
  echo "  | walk $w: shown $WALKED, at rest $(pss)"
  WALK_AT+=("$(pss | cut -d' ' -f1)")
done
W=${#WALK_AT[@]}; END=${WALK_AT[$((W - 1))]}
[ "$END" -le 400 ] && ok "at rest after the whole history $W times: $END MB (400)" || bad "at rest after the whole history $W times: $END MB (400)"
[ $((END - WALK_AT[0])) -le $((2 * (W - 1) + 2)) ] && ok "walking it again doesn't climb: ${WALK_AT[*]} MB" || bad "walking it again climbs: ${WALK_AT[*]} MB"
# On one machine (2026-12-03): this app 17-27 ticks hidden and 38-55 shown, run to run; 0.5 once, 15 and 30.
[ $((b - a)) -le 40 ] && ok "hidden: $((b - a)) ticks of CPU in 20 s (10 ms each)" || bad "hidden: $((b - a)) ticks of CPU in 20 s"
call Show; sleep 3; a=$(ticks); sleep 20; b=$(ticks)
[ $((b - a)) -le 80 ] && ok "shown: $((b - a)) ticks of CPU in 20 s" || bad "shown: $((b - a)) ticks of CPU in 20 s"
call Quit; wait "$PID" 2>/dev/null
grep -E '\[gpu\]' "$T/app.log" | head -1 | sed 's/^/  | /'
[ "$FAILS" = 0 ] && echo "mem.sh: PASS" || { echo "mem.sh: FAIL ($FAILS)"; exit 1; }
