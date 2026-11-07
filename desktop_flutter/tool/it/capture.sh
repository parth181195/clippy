#!/usr/bin/env bash
# Run inside tool/it/session.sh: copies reach the database (P01), and
# password-manager copies never do (P06-11); nothing is kept while incognito,
# nor after Resume what was copied during it (P06-02, plan 3); and a copy made
# while an excluded app is focused is dropped (P06-06). A stuck owner (TARGETS
# answered, the text never) costs one timed-out read, and the next copy is
# captured at once rather than after GTK gives up (plan 8, Task 2).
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
call() { gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method "io.clippy.App.$1" "${@:2}" >/dev/null 2>&1; }
call ToggleIncognito; sleep 0.5
printf 'during-incognito' | xclip -selection clipboard >/dev/null 2>&1
sleep 1.5
call ToggleIncognito; sleep 1.5
printf 'after-incognito' | xclip -selection clipboard >/dev/null 2>&1
sleep 1.5
call SetFocusedApp io.ente.auth; sleep 0.3 # excluded by default (v0.4.2's migration)
printf 'from-ente-auth' | xclip -selection clipboard >/dev/null 2>&1
sleep 1.5
call SetFocusedApp org.gnome.TextEditor
sleep 1
"$IT/stall_owner" 8 >"$T/stall.log" 2>&1 &
STALL=$!
wait "$STALL" # the app's text read hangs from ~0 s and times out at 5 s; the owner lets go at 8 s
STALL_END=$(date +%s%N)
printf 'after-stall' | xclip -selection clipboard >/dev/null 2>&1
AFTER_MS=""
for _ in $(seq 1 30); do
  if python3 -c "import sqlite3,sys; sys.exit(0 if sqlite3.connect('$CLIPPY_DB').execute(\"SELECT 1 FROM clips WHERE preview='after-stall'\").fetchone() else 1)" 2>/dev/null; then
    AFTER_MS=$(( ($(date +%s%N) - STALL_END) / 1000000 )); break
  fi
  sleep 0.1
done
kill "$PID"; wait "$PID" 2>/dev/null
TIMEOUTS=$(grep -c 'clipboard read timed out' "$T/app.log")
python3 - "$CLIPPY_DB" "$TIMEOUTS" "${AFTER_MS:-none}" "$T/stall.log" <<'PY'
import sqlite3, struct, sys
db = sqlite3.connect(sys.argv[1])
rows = db.execute("SELECT id, content_type, preview FROM clips").fetchall()
fail = 0
def check(ok, what):
    global fail
    print(("OK   " if ok else "FAIL ") + what)
    fail |= not ok
check(any(t == 'text' and p == 'loop-text' for _, t, p in rows), 'xclip text stored as a text clip')
previews = [p for _, _, p in rows]
check('during-incognito' not in previews, 'nothing kept while incognito, nor after Resume (P06-02)')
check('after-incognito' in previews, 'capture resumes after incognito')
check('from-ente-auth' not in previews, 'a copy from an excluded app is dropped (P06-06)')
images = [i for i, t, p in rows if t == 'image' and p == 'Image 1600×900']
check(len(images) == 1, 'image stored once, preview "Image 1600×900"')
if images:
    thumb = db.execute("SELECT png_bytes FROM clip_thumbnails WHERE clip_id = ?", images).fetchone()[0]
    w, h = struct.unpack('>II', thumb[16:24])
    check(max(w, h) <= 320, f'native thumbnail {w}x{h} (longest side <= 320)')
check(not any('secret-pw' in (p or '') for _, _, p in rows), 'password-manager copy not stored')
timeouts, after_ms, stall_log = int(sys.argv[2]), sys.argv[3], open(sys.argv[4]).read()
check('never answering UTF8_STRING' in stall_log, 'the stuck owner was asked for its text and never answered')
check(timeouts == 1, f'one timed-out read for the stuck owner (logged {timeouts})')
check(after_ms != 'none' and int(after_ms) < 3000, f'the next copy is captured at once ({after_ms} ms after the owner let go, < 3000)')
print('capture.sh: ' + ('FAIL' if fail else 'PASS'))
sys.exit(fail)
PY
