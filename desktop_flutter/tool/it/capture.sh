#!/usr/bin/env bash
# Run inside tool/it/session.sh: copies reach the database (P01), and
# password-manager copies never do (P06-11).
set -u
"$APP" --hidden >"$T/app.log" 2>&1 &
PID=$!
sleep 3
printf 'loop-text' | xclip -selection clipboard >/dev/null 2>&1
sleep 1.5
python3 -c "from PIL import Image; Image.effect_noise((1600, 900), 60).convert('RGB').save('$T/c.png')"
GDK_BACKEND=x11 "$IT/clip_offer" 4 --file image/png "$T/c.png" >/dev/null 2>&1 &
sleep 2.5
GDK_BACKEND=x11 "$IT/clip_offer" 4 secret-pw x-kde-passwordManagerHint >/dev/null 2>&1 &
sleep 2.5
kill "$PID"; wait "$PID" 2>/dev/null
python3 - "$CLIPPY_DB" <<'PY'
import sqlite3, struct, sys
db = sqlite3.connect(sys.argv[1])
rows = db.execute("SELECT id, content_type, preview FROM clips").fetchall()
fail = 0
def check(ok, what):
    global fail
    print(("OK   " if ok else "FAIL ") + what)
    fail |= not ok
check(any(t == 'text' and p == 'loop-text' for _, t, p in rows), 'xclip text stored as a text clip')
images = [i for i, t, p in rows if t == 'image' and p == 'Image 1600×900']
check(len(images) == 1, 'image stored once, preview "Image 1600×900"')
if images:
    thumb = db.execute("SELECT png_bytes FROM clip_thumbnails WHERE clip_id = ?", images).fetchone()[0]
    w, h = struct.unpack('>II', thumb[16:24])
    check(max(w, h) <= 320, f'native thumbnail {w}x{h} (longest side <= 320)')
check(not any('secret-pw' in (p or '') for _, _, p in rows), 'password-manager copy not stored')
print('capture.sh: ' + ('FAIL' if fail else 'PASS'))
sys.exit(fail)
PY
