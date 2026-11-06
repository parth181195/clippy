#!/usr/bin/env bash
# Run inside: tool/it/session.sh --monitors 1920x1080 -- tool/it/panel.sh
# The v2 panel end to end: a new copy is selected while the panel is open
# (P01-19), the selection survives hide and show (P03-08), phone images get
# thumbnails (P05-17), and a real-window screenshot lands in
# build/shots/panel-real.png to compare with Panel v2's B1. Keys can't be
# injected headless, so the key paths live in the widget tests.
set -u
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
call() { gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method "io.clippy.App.$1" "${@:2}" >/dev/null 2>&1; }
waitfor() { for _ in $(seq 1 "$2"); do eval "$1" && return 0; sleep 0.25; done; return 1; }
SHOTS="$IT/../../build/shots"
mkdir -p "$SHOTS"

echo "0 0 1920 1080" >"$T/answer"
gjs -m "$IT/fake-shell.js" "$T/answer" >"$T/fake.log" 2>&1 &
FAKE=$!

# A history: the app creates the database, then 30 clips go in directly.
"$APP" --hidden >"$T/a0.log" 2>&1 &
P0=$!
waitfor 'grep -q "\[clippy\] ready" "$T/a0.log"' 60 || bad 'first start'
call Quit; wait "$P0" 2>/dev/null
python3 - "$CLIPPY_DB" <<'PY'
import hashlib, io, sqlite3, sys, time
from PIL import Image
db = sqlite3.connect(sys.argv[1])
now = int(time.time() * 1000)
def add(kind, text=None, blob=None, mime='text/plain', app=None, device=None, ago=0, pin=0, fav=0):
    content = blob if blob is not None else text.encode()
    db.execute('INSERT INTO clips(content_type, content, mime, content_hash, preview, source_app, created_at, '
               'source_device_name, is_pinned, is_favorite) VALUES (?,?,?,?,?,?,?,?,?,?)',
               (kind, content, mime, hashlib.sha256(content).hexdigest(), text or 'Image', app,
                now - ago * 60000, device, pin, fav))
def png(w, h, colour):
    b = io.BytesIO(); Image.new('RGB', (w, h), colour).save(b, 'PNG'); return b.getvalue()
add('link', 'https://vercel.com/blog/building-an-interactive-3d-event-badge', app='google-chrome', pin=1, fav=1)
add('code', 'cargo build --release\n./target/release/clippy --daemon', app='com.mitchellh.ghostty', ago=26, pin=1)
add('text', 'Flutter desktop on GTK · Dart isolates for the clipboard watcher', app='com.slack.Slack', ago=13, fav=1)
add('image', 'Image 1080×2400', blob=png(1080, 2400, (60, 70, 120)), mime='image/png', device='Pixel 8', ago=7)
add('image', 'Image 1280×400', blob=png(1280, 400, (40, 110, 90)), mime='image/png', app='org.gnome.Screenshot', ago=18)
add('color', '#E95678', app='com.figma.Desktop', ago=34)
add('emoji', '🫠', app='com.slack.Slack', ago=60)
for i in range(23):
    add('text', f'Older note {i}: remember the release checklist', ago=120 + i)
db.commit()
PY

"$APP" --hidden >"$T/app.log" 2>&1 &
APP_PID=$!
waitfor 'grep -q "\[clippy\] ready" "$T/app.log"' 60 || bad 'app ready'
call SetFocusedApp org.gnome.TextEditor
call Show
waitfor 'grep -q "\[reanchor\]" "$T/app.log"' 20 && ok 'the panel shows' || bad 'the panel shows'

# P05-17: the phone image (stored without a thumbnail) gets one cut after start-up.
thumbs() { python3 -c "import sqlite3; print(sqlite3.connect('$CLIPPY_DB').execute('SELECT count(*) FROM clip_thumbnails').fetchone()[0])"; }
waitfor '[ "$(thumbs)" = 2 ]' 40 && ok 'both images got thumbnails' || bad "both images got thumbnails ($(thumbs))"

# P01-19: a copy while the panel is open is listed and selected.
GDK_BACKEND=x11 "$IT/clip_offer" 20 'a fresh copy from the loop' >/dev/null 2>&1 &
waitfor 'grep -q "\[panel\] selected" "$T/app.log"' 40 && ok 'a new copy is selected' || bad 'a new copy is selected'
SEL=$(grep -oP '\[panel\] selected \K[0-9]+' "$T/app.log" | tail -1)
PREVIEW=$(python3 -c "import sqlite3; r=sqlite3.connect('$CLIPPY_DB').execute('SELECT preview FROM clips WHERE id=?', ($SEL,)).fetchone(); print(r[0] if r else '')")
[ "$PREVIEW" = 'a fresh copy from the loop' ] && ok "the selected clip is the new copy (#$SEL)" || bad "selected #$SEL is '$PREVIEW'"

# A real-window screenshot (Task 13 Step 3).
sleep 1.5
WID=$(xdotool search --name '^Clippy$' 2>/dev/null | head -1)
if [ -n "$WID" ] && xwd -id "$WID" -silent -out "$T/panel.xwd" 2>/dev/null; then
  python3 "$IT/xwd2png.py" "$T/panel.xwd" "$SHOTS/panel-real.png" >/dev/null && ok 'screenshot saved' || bad 'screenshot converts'
else
  bad "screenshot (window '$WID')"
fi

# P03-08: hide, show, hide; the selection is the same each time.
states() { grep -c '\[panel\] state' "$T/app.log"; }
call Hide
waitfor '[ "$(states)" -ge 1 ]' 20
call Show
waitfor '[ "$(grep -c "\[reanchor\]" "$T/app.log")" -ge 2 ]' 20
call Hide
waitfor '[ "$(states)" -ge 2 ]' 20
SELS=$(grep -oP '\[panel\] state .* sel=\K[0-9]*' "$T/app.log" | sort -u | tr '\n' ' ')
[ "$SELS" = "$SEL " ] && ok "the selection survives hide and show (#$SEL)" || bad "the selection survives hide and show ($SELS)"

call Quit; wait "$APP_PID" 2>/dev/null

# Plan 2b: docked right, the panel is the 420-wide column at the right edge,
# whatever the layout setting (P03-09), placed when it shows (P03-19).
python3 -c "import sqlite3,sys; d=sqlite3.connect(sys.argv[1]); d.executemany('INSERT OR REPLACE INTO settings(key,value) VALUES(?,?)', [('panel_position','right'),('layout','mosaic')]); d.commit()" "$CLIPPY_DB"
"$APP" --hidden >"$T/right.log" 2>&1 &
APP_PID=$!
waitfor 'grep -q "\[clippy\] ready" "$T/right.log"' 60 || bad 'docked right: ready'
call Show
waitfor 'grep -q "\[reanchor\]" "$T/right.log"' 20
# The real window, not the logged request: a non-resizable GTK window once
# stayed at its 1280 default width.
geom() {
  local id; id=$(xdotool search --name '^Clippy$' 2>/dev/null | head -1)
  [ -n "$id" ] && xwininfo -id "$id" | awk '/Absolute upper-left X/{x=$4} /Absolute upper-left Y/{y=$4}
    /^ +Width/{w=$2} /^ +Height/{h=$2} END{printf "%sx%s+%s+%s", w, h, x, y}'
}
waitfor '[ "$(geom)" = "420x1080+1500+0" ]' 24 && ok 'docked right: a 420 column at the right edge' \
  || bad "docked right: window $(geom), asked $(grep -oP '\[reanchor\] bounds \K\S+' "$T/right.log" | tail -1)"
sleep 1.5
WID=$(xdotool search --name '^Clippy$' 2>/dev/null | head -1)
if [ -n "$WID" ] && xwd -id "$WID" -silent -out "$T/right.xwd" 2>/dev/null; then
  python3 "$IT/xwd2png.py" "$T/right.xwd" "$SHOTS/panel-right-real.png" >/dev/null && ok 'docked right: screenshot saved' \
    || bad 'docked right: screenshot converts'
else
  bad "docked right: screenshot (window '$WID')"
fi
call Quit; wait "$APP_PID" 2>/dev/null
kill "$FAKE" 2>/dev/null
echo "panel.sh: $([ "$fail" = 0 ] && echo PASS || echo FAIL)"
exit "$fail"
