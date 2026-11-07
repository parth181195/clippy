#!/usr/bin/env bash
# Run inside tool/it/session.sh: the native clipboard channel, through the
# app's --clipboard-probe mode (spec §5.5: images decoded and thumbnailed in
# native code; Review Focus 1: our own writes are flagged).
set -u
OUT="$T/probe.log"
"$APP" --clipboard-probe >"$OUT" 2>&1 &
PID=$!
fail=0
expect() { # <regex> <what>
  for _ in $(seq 1 40); do
    if grep -qE "$1" "$OUT"; then echo "OK   $2"; return 0; fi
    sleep 0.25
  done
  echo "FAIL $2 (wanted /$1/)"; fail=1
}
# The native heap, settled: the median of 5 one-second samples after start-up
# (plan 8 Task 6: start-up alone grows it by ~15 MB in the first 10 s).
median_of() { # <heap|mmap> <first sample line>: the median of the 5 samples from there
  local field=1; [ "$1" = mmap ] && field=2
  sed -nE "s/^\[probe\] heap=([0-9]+) MB mmap=([0-9]+) MB$/\\$field/p" "$OUT" | tail -n +"$2" | head -5 | sort -n | sed -n 3p
}
samples() { grep -cE '^\[probe\] heap=' "$OUT"; }
sleep 10
FROM=$(( $(samples) + 1 )); sleep 5.5
SETTLED=$(median_of heap "$FROM"); SETTLED_MMAP=$(median_of mmap "$FROM")
expect '^\[probe\] change .*owned=true' 'own write reports ownedByUs'
printf hello | xclip -selection clipboard >/dev/null 2>&1
expect '^\[probe\] text=hello$' 'xclip text'
python3 -c "from PIL import Image; Image.effect_noise((2560, 1440), 60).convert('RGB').save('$T/big.png')"
# A GTK owner, as real apps are (xclip's large transfers fail when read at once).
GDK_BACKEND=x11 "$IT/clip_offer" 10 --file image/png "$T/big.png" >/dev/null 2>&1 &
expect '^\[probe\] image 2560x1440 thumb=320x180$' 'GTK-owner 9 MB image, native thumbnail'
# The decode runs on a worker: a text read during the image read answers at once (plan 6 Call 9).
MS=$(sed -nE 's/^\[probe\] text during image: ([0-9]+) ms/\1/p' "$OUT" | head -1)
[ -n "$MS" ] && [ "$MS" -lt 100 ] && echo "OK   a text read during a 2560x1440 image read: $MS ms (< 100)" \
  || { echo "FAIL a text read during a 2560x1440 image read: ${MS:-none} ms (< 100)"; fail=1; }
# A second big image, then the native heap must come back down (free, then trim).
python3 -c "from PIL import Image; Image.effect_noise((2560, 1440), 70).convert('RGB').save('$T/big2.png')"
N=$(grep -c '^\[probe\] image 2560x1440' "$OUT")
GDK_BACKEND=x11 "$IT/clip_offer" 10 --file image/png "$T/big2.png" >/dev/null 2>&1 &
for _ in $(seq 1 40); do [ "$(grep -c '^\[probe\] image 2560x1440' "$OUT")" -gt "$N" ] && break; sleep 0.25; done
sleep 3
FROM=$(( $(samples) + 1 )); sleep 5.5
AFTER=$(median_of heap "$FROM"); AFTER_MMAP=$(median_of mmap "$FROM")
echo "     heap (median of 5 s): settled ${SETTLED} MB, after two 2560x1440 images ${AFTER} MB"
echo "     malloc's mmapped blocks (median of 5 s): settled ${SETTLED_MMAP} MB, after ${AFTER_MMAP} MB"
[ -n "$SETTLED" ] && [ -n "$AFTER" ] && [ $((AFTER - SETTLED)) -le 4 ] && echo "OK   decode memory handed back (<= 4 MB kept; a decoded image is ~15 MB)" \
  || { echo "FAIL decode memory handed back (kept $((${AFTER:-0} - ${SETTLED:-0})) MB)"; fail=1; }
[ -n "$SETTLED_MMAP" ] && [ -n "$AFTER_MMAP" ] && [ $((AFTER_MMAP - SETTLED_MMAP)) -le 4 ] \
  && echo "OK   the decode's large buffers are freed (mmapped blocks <= 4 MB above settled)" \
  || { echo "FAIL the decode's large buffers are freed (mmapped blocks $((${AFTER_MMAP:-0} - ${SETTLED_MMAP:-0})) MB above settled)"; fail=1; }
if timeout 3 wl-copy wl-hello >/dev/null 2>&1; then
  expect '^\[probe\] text=wl-hello$' 'wl-copy text (a Wayland client)'
else
  echo "SKIP wl-copy"
fi
kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null
if [ "$fail" = 0 ]; then echo "clipboard.sh: PASS"; else echo "clipboard.sh: FAIL"; tail -20 "$OUT" | sed 's/^/  | /'; fi
exit "$fail"
