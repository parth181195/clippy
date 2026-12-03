#!/usr/bin/env bash
# Run inside tool/it/session.sh: an upgraded Electron history, whose image
# "thumbnails" are the full images (v0.4.2 P05-17), is re-cut natively to at
# most 320 px on first start (final review, Important 4).
set -u
waitfor() { for _ in $(seq 1 "$2"); do eval "$1" && return 0; sleep 0.25; done; return 1; }
call() { gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method "io.clippy.App.$1" >/dev/null 2>&1; }
fail=0

"$APP" --hidden >"$T/a1.log" 2>&1 & P=$!
waitfor 'grep -q "\[clippy\] ready" "$T/a1.log"' 60
call Quit; wait "$P" 2>/dev/null

python3 - "$CLIPPY_DB" "$T" <<'PY'
import hashlib, sqlite3, sys, io
from PIL import Image
db, t = sys.argv[1], sys.argv[2]
buf = io.BytesIO(); Image.effect_noise((2560, 1440), 40).convert('RGB').save(buf, 'PNG'); png = buf.getvalue()
c = sqlite3.connect(db)
cur = c.execute("INSERT INTO clips(content_type, content, mime, content_hash, preview, created_at) VALUES ('image', ?, 'image/png', ?, 'Image 9 MB', 1)",
                (png, hashlib.sha256(png).hexdigest()))
c.execute("INSERT INTO clip_thumbnails(clip_id, png_bytes) VALUES (?, ?)", (cur.lastrowid, png))
c.commit()
print('planted a legacy 2560x1440 thumbnail,', len(png) // 1024, 'KB')
PY

"$APP" --hidden >"$T/a2.log" 2>&1 & P=$!
waitfor 'grep -qE "re-cut 1 legacy thumbnails|rebuilt 1 thumbnails" "$T/a2.log"' 60 && echo "OK   the app re-cut it on start" || { echo "FAIL the app re-cut it on start"; fail=1; }
python3 - "$CLIPPY_DB" <<'PY' || fail=1
import sqlite3, struct, sys
png = sqlite3.connect(sys.argv[1]).execute("SELECT png_bytes FROM clip_thumbnails").fetchone()[0]
w, h = struct.unpack('>II', png[16:24])
ok = max(w, h) <= 320
print(('OK   ' if ok else 'FAIL ') + f'the stored thumbnail is now {w}x{h}, {len(png) // 1024} KB')
sys.exit(0 if ok else 1)
PY
call Quit; wait "$P" 2>/dev/null
echo "backfill.sh: $([ "$fail" = 0 ] && echo PASS || echo FAIL)"
exit "$fail"
