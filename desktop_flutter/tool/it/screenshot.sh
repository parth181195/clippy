#!/usr/bin/env bash
# Run inside: tool/it/session.sh --monitors 2560x1440,1920x1080 -- tool/it/screenshot.sh
# Take a screenshot end to end (plan 6 Task 9): TakeScreenshot on D-Bus, a
# fake portal (tool/it/fake-portal.js) in GNOME's order, the editor on the
# pointer's monitor, then save, copy or Esc, through --shot-probe. One capture
# makes at most one clip (Call 2).
set -u
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
call() { gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method "io.clippy.App.$1" >/dev/null 2>&1; }
owned() { gdbus call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus \
  --method org.freedesktop.DBus.NameHasOwner "$1" 2>/dev/null | grep -q true; }
geom() {
  local id; id=$(xdotool search --name '^Clippy screenshot$' 2>/dev/null | head -1)
  [ -n "$id" ] && xwininfo -id "$id" | awk '/Absolute upper-left X/{x=$4} /Absolute upper-left Y/{y=$4}
    /^ +Width/{w=$2} /^ +Height/{h=$2} /Map State/{m=$3} END{printf "%sx%s+%s+%s %s", w, h, x, y, m}'
}
count() { grep -cF -- "$1" "$T/app.log"; }
waitlog() { # <fixed string> <count at least> [tries]
  for _ in $(seq 1 "${3:-60}"); do [ "$(count "$1")" -ge "$2" ] && return 0; sleep 0.25; done
  return 1
}
clips() { # images in history, and those from "screenshot"
  python3 -I - "$CLIPPY_DB" <<'PY'
import sqlite3, sys
d = sqlite3.connect(sys.argv[1])
n = d.execute("SELECT count(*) FROM clips WHERE content_type = 'image'").fetchone()[0]
s = d.execute("SELECT count(*) FROM clips WHERE content_type = 'image' AND source_app = 'screenshot'").fetchone()[0]
print(n, s)
PY
}
SHOTS="$HOME/Pictures/Screenshots"
D="$T/shot"
mkdir -p "$D"
python3 -c "from PIL import Image; Image.new('RGB', (2560, 1440), (40, 60, 80)).save('$D/fx.png')"

echo "2560 0 1920 1080" >"$T/answer"
gjs -m "$IT/fake-shell.js" "$T/answer" >"$T/fake.log" 2>&1 &
echo ok >"$T/mode"
gjs -m "$IT/fake-portal.js" "$T/mode" "$D/fx.png" "$IT/fixtures/portal-settings.txt" "$IT/clip_offer" >"$T/portal.log" 2>&1 &
for _ in $(seq 1 40); do owned io.clippy.Shell && owned org.freedesktop.portal.Desktop && break; sleep 0.25; done
owned org.freedesktop.portal.Desktop && ok 'the fake portal owns org.freedesktop.portal.Desktop' || bad 'the fake portal started'

# The toggle while editing happens during the wait.
echo 'strokes; wait 2500; save; copy' >"$D/steps"
"$APP" --hidden --shot-probe "$D" >"$T/app.log" 2>&1 &
APP_PID=$!
for _ in $(seq 1 60); do grep -q '\[clippy\] ready' "$T/app.log" && break; sleep 0.25; done
read -r IMG0 _ < <(clips)

# 1: portal ok; strokes, save, then Enter.
call TakeScreenshot
waitlog '[shot-probe] editor open' 1 || bad 'the editor opened'
# Plan 6 Call 8 on the 1920x1080 monitor at x=2560: scale 0.459375, a 1176x661.5
# canvas, a 1200x738 window centred at (2920, 171).
WANT='1200x738+2920+171 IsViewable'
G=$(geom); [ "$G" = "$WANT" ] && ok "the editor on the pointer's monitor: $G" || bad "the editor on the pointer's monitor (wanted $WANT, got [$G])"
call TogglePanel; sleep 1
G=$(geom); [ "$G" = "$WANT" ] && ok 'TogglePanel while editing keeps the editor' || bad "TogglePanel while editing keeps the editor (got [$G])"
read -r PW PH CW CH < <(sed -nE 's/.*\[shot\] preview ([0-9]+)x([0-9]+) for a ([0-9]+)x([0-9]+) canvas.*/\1 \2 \3 \4/p' "$T/app.log" | head -1)
[ -n "${PW:-}" ] && [ "$PW" -le "$CW" ] && [ "$PH" -le "$CH" ] && ok "the preview fits the canvas: ${PW}x${PH} in ${CW}x${CH}" \
  || bad "the preview fits the canvas (${PW:-?}x${PH:-?} in ${CW:-?}x${CH:-?})"
waitlog '[shot-probe] copy:' 1 || bad 'the copy step ran'
for _ in $(seq 1 20); do G=$(geom); [ "${G##* }" != IsViewable ] && break; sleep 0.25; done
[ "${G##* }" != IsViewable ] && ok 'Enter closes the editor' || bad "Enter closes the editor (got [$G])"
grep -q "\[capture\] dropped the screenshot's own copy (2560x1440)" "$T/app.log" && ok "the hold drops GNOME's copy" || bad "the hold drops GNOME's copy"
grep -q '\[capture\] emitted image' "$T/app.log" && bad 'no image captured from the clipboard' || ok 'no image captured from the clipboard'
ANN="$SHOTS/Screenshot From 2026-11-07 10-11-12 (annotated).png"
xclip -o -selection clipboard -t image/png >"$D/clip.png" 2>/dev/null
python3 -I - "$ANN" "$D/clip.png" <<'PY' || fail=1
import sys
from PIL import Image
bad = 0
def near(a, b, tol=2): return all(abs(x - y) <= tol for x, y in zip(a, b))
for what, path in [('the saved file', sys.argv[1]), ("the clipboard's image/png", sys.argv[2])]:
    try:
        im = Image.open(path).convert('RGB')
    except Exception as e:
        print(f'FAIL {what}: {e}'); bad = 1; continue
    want = tuple(round(b * 0.62 + y * 0.38) for b, y in zip((40, 60, 80), (0xFF, 0xD6, 0x0A)))
    checks = [im.size == (2560, 1440), near(im.getpixel((350, 100)), (0xFF, 0x45, 0x3A)),
              near(im.getpixel((1100, 700)), want), near(im.getpixel((1300, 700)), want), im.getpixel((350, 160)) == (40, 60, 80)]
    ok = all(checks)
    print(('OK   ' if ok else 'FAIL ') + f"{what}: {im.size}, pen {im.getpixel((350, 100))}, highlighter {im.getpixel((1100, 700))}, "
          f"crossing {im.getpixel((1300, 700))}, untouched {im.getpixel((350, 160))}")
    bad |= not ok
sys.exit(bad)
PY
read -r IMG SHOT < <(clips)
[ $((IMG - IMG0)) = 1 ] && [ "$SHOT" = 1 ] && ok 'one capture, one clip, from screenshot' || bad "one capture, one clip (images +$((IMG - IMG0)), from screenshot $SHOT)"
FOCUS=$(sed -nE 's/.*\[shot-probe\] editor open, focused=([a-z]+).*/\1/p' "$T/app.log" | head -1)
echo "     the editor had focus after opening: ${FOCUS:-?} (logged, not gated)"

# 2: GNOME's copy 800 ms after the Response; Enter with no marks.
echo late >"$T/mode"; echo 'wait 1500; copy' >"$D/steps"
call TakeScreenshot
waitlog '[shot-probe] copy:' 2 || bad 'the late run finished'
sleep 1
read -r IMG SHOT < <(clips)
[ $((IMG - IMG0)) = 2 ] && [ "$SHOT" = 2 ] && ok 'a copy after the Response is still one clip' || bad "a copy after the Response (images +$((IMG - IMG0)), from screenshot $SHOT)"

# 3: cancelled in the picker: no editor, no clip.
echo cancel >"$T/mode"
N=$(count '[shot-probe] editor open')
call TakeScreenshot; sleep 3
read -r IMG SHOT < <(clips)
[ "$(count '[shot-probe] editor open')" = "$N" ] && [ $((IMG - IMG0)) = 2 ] && ok 'a cancel: no editor, no clip' \
  || bad "a cancel: no editor, no clip (editors $(count '[shot-probe] editor open') vs $N, images +$((IMG - IMG0)))"

# 4: Esc keeps GNOME's raw shot, which the hold had dropped: one clip, no file.
# Another image (an identical one would only bump run 2's clip: history dedupes).
python3 -c "from PIL import Image; Image.new('RGB', (2560, 1440), (41, 60, 80)).save('$D/fx.png')"
echo ok >"$T/mode"; echo 'escape' >"$D/steps"
call TakeScreenshot
waitlog '[shot-probe] escape:' 1 || bad 'the Esc run finished'
sleep 1
read -r IMG SHOT < <(clips)
LAST=$(python3 -c "import sqlite3,sys; print(sqlite3.connect(sys.argv[1]).execute(\"SELECT preview FROM clips WHERE content_type='image' ORDER BY id DESC LIMIT 1\").fetchone()[0])" "$CLIPPY_DB")
NANN=$(ls "$SHOTS" | grep -c annotated)
[ $((IMG - IMG0)) = 3 ] && [ "$LAST" = 'Image 2560×1440' ] && [ "$NANN" = 1 ] && ok "Esc keeps GNOME's shot as one clip ($LAST), no file" \
  || bad "Esc keeps GNOME's shot (images +$((IMG - IMG0)), last '$LAST', annotated files $NANN)"

# 5: a portal that left no copy, then Esc: nothing to keep.
python3 -c "from PIL import Image; Image.new('RGB', (2560, 1440), (42, 60, 80)).save('$D/fx.png')"
echo nocopy >"$T/mode"
call TakeScreenshot
waitlog '[shot-probe] escape:' 2 || bad 'the no-copy run finished'
sleep 1
read -r IMG SHOT < <(clips)
[ $((IMG - IMG0)) = 3 ] && ok 'no copy and Esc: no clip' || bad "no copy and Esc: no clip (images +$((IMG - IMG0)))"

# 6: the window manager's close (Alt+F4) while editing never quits Clippy
# (M6 final review C1): with marks it asks again, a second close discards.
cc -o "$T/wm_close" "$IT/wm_close.c" -lX11 || bad 'wm_close builds'
python3 -c "from PIL import Image; Image.new('RGB', (2560, 1440), (43, 60, 80)).save('$D/fx.png')"
echo ok >"$T/mode"; echo 'strokes; wait 8000' >"$D/steps"
N=$(count '[shot-probe] strokes:')
call TakeScreenshot
waitlog '[shot-probe] strokes:' $((N + 1)) || bad 'the close run opened the editor'
ID=$(xdotool search --name '^Clippy screenshot$' 2>/dev/null | head -1)
"$T/wm_close" "$ID"; sleep 1.5
G=$(geom)
kill -0 "$APP_PID" 2>/dev/null && [ "${G##* }" = IsViewable ] && ok 'a close with marks keeps Clippy and the editor (asks again)' \
  || bad "a close with marks keeps Clippy and the editor (alive: $(kill -0 "$APP_PID" 2>/dev/null && echo yes || echo no), [$G])"
"$T/wm_close" "$ID"; sleep 1.5
G=$(geom)
kill -0 "$APP_PID" 2>/dev/null && [ "${G##* }" != IsViewable ] && ok 'a second close discards, and Clippy runs on' \
  || bad "a second close discards, and Clippy runs on (alive: $(kill -0 "$APP_PID" 2>/dev/null && echo yes || echo no), [$G])"

kill "$APP_PID" 2>/dev/null; wait "$APP_PID" 2>/dev/null
if [ "$fail" = 0 ]; then echo "screenshot.sh: PASS"; else
  echo "screenshot.sh: FAIL"
  grep -vE 'Gdk-|^$' "$T/app.log" | tail -40 | sed 's/^/  | /'
  sed 's/^/  portal | /' "$T/portal.log" | tail -16
fi
exit "$fail"
