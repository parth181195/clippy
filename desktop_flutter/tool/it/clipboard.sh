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
sleep 3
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
GDK_BACKEND=x11 "$IT/clip_offer" 10 --file image/png "$T/big2.png" >/dev/null 2>&1 &
expect '^\[probe\] heap after image=' 'heap measured after the images'
sleep 4
START=$(sed -nE 's/^\[probe\] heap at start=([0-9]+) MB/\1/p' "$OUT" | head -1)
AFTER=$(sed -nE 's/^\[probe\] heap after image=([0-9]+) MB/\1/p' "$OUT" | tail -1)
echo "     heap: start ${START} MB, after two 2560x1440 images ${AFTER} MB"
[ -n "$AFTER" ] && [ $((AFTER - START)) -le 8 ] && echo "OK   decode memory handed back (<= 8 MB kept)" || { echo "FAIL decode memory handed back (kept $((AFTER - START)) MB)"; fail=1; }
if timeout 3 wl-copy wl-hello >/dev/null 2>&1; then
  expect '^\[probe\] text=wl-hello$' 'wl-copy text (a Wayland client)'
else
  echo "SKIP wl-copy"
fi
kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null
if [ "$fail" = 0 ]; then echo "clipboard.sh: PASS"; else echo "clipboard.sh: FAIL"; tail -20 "$OUT" | sed 's/^/  | /'; fi
exit "$fail"
