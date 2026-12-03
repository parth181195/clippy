#!/usr/bin/env bash
# Run inside 0.5's session: desktop_flutter/tool/it/session.sh -- ../desktop-rs/tool/it/keys.sh
# The panel's keys while the search field has the focus, as it always has: the arrows move the
# selection with or without a query, Shift+arrow selects several, Delete deletes (and inside a query,
# its text), and a click anywhere leaves typing to the search.
set -u
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
call() { gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method "io.clippy.App.$1" "${@:2}" >/dev/null 2>&1; }
waitfor() { for _ in $(seq 1 "$2"); do eval "$1" && return 0; sleep 0.25; done; return 1; }
db() { python3 -c 'import sqlite3,sys; print(sqlite3.connect("file:"+sys.argv[1]+"?mode=ro",uri=True).execute(sys.argv[2]).fetchone()[0])' "$CLIPPY_DB" "$1"; }
key() { for k in "$@"; do xdotool key "$k"; sleep 0.35; done; }
has() { SQL=$2 WANT=$3; waitfor '[ "$(db "$SQL")" = "$WANT" ]' 12 && ok "$1" || bad "$1 (got $(db "$SQL"), want $WANT)"; }

echo "0 0 2560 1440" >"$T/answer"
gjs -m "$IT/fake-shell.js" "$T/answer" >"$T/fake.log" 2>&1 &
FAKE=$!

"$APP" --hidden >"$T/a0.log" 2>&1 &
P0=$!
waitfor 'grep -q "\[clippy\] ready" "$T/a0.log"' 60 || bad 'first start'
call Quit; wait "$P0" 2>/dev/null
python3 - "$CLIPPY_DB" <<'PY'
import hashlib, sqlite3, sys, time
db = sqlite3.connect(sys.argv[1])
now = int(time.time() * 1000)
for i, text in enumerate(['note one', 'note two', 'note three', 'note four', 'other five', 'other six']):
    db.execute('INSERT INTO clips(content_type, content, mime, content_hash, preview, created_at) VALUES (?,?,?,?,?,?)',
               ('text', text.encode(), 'text/plain', hashlib.sha256(text.encode()).hexdigest(), text, now - i * 60000))
db.execute("INSERT OR REPLACE INTO settings(key,value) VALUES('ui_tip_step','3')")
db.commit()
PY

"$APP" --hidden >"$T/app.log" 2>&1 &
APP_PID=$!
waitfor 'grep -q "\[clippy\] ready" "$T/app.log"' 60 || bad 'app ready'
call SetFocusedApp org.gnome.TextEditor
call Show
waitfor 'grep -q "\[reanchor\]" "$T/app.log"' 20 && ok 'the panel shows' || bad 'the panel shows'
sleep 1.5
gone() { echo "select count(*) from clips where preview='$1'"; }

key Right Delete
has 'Delete deletes the selected clip' "$(gone 'note two')" 0
has '... and no other' 'select count(*) from clips' 5
xdotool type --delay 60 note; sleep 1
key Right Right Left ctrl+s
has 'with a query the arrows move the selection' "select count(*) from clips where is_favorite=1 and preview='note three'" 1
key Delete; sleep 0.5
has 'Delete leaves a favourite' "$(gone 'note three')" 1
key Home Delete; sleep 0.8
has 'inside a query Delete deletes no clip' 'select count(*) from clips' 5
# The query is now "ote", which starts no word: nothing is found, so Ctrl+S has no clip.
key ctrl+s; sleep 0.5
has '... it deletes the next character' 'select count(*) from clips where is_favorite=1' 1
key Escape; sleep 0.8
key Left Left Left Left shift+Right shift+Right ctrl+m; sleep 0.5
has 'Shift+arrow selects several (Ctrl+M merges them)' "select count(*) from clips where length(preview)-length(replace(preview, char(10), ''))>=2" 1
read -r W < <(xdotool search --name '^Clippy$' | head -1)
xdotool mousemove --window "$W" 900 160; sleep 0.2; xdotool click 1; sleep 0.8
xdotool type --delay 60 'other six'; sleep 1
key ctrl+s
has 'after a click on a clip, typing searches' "select count(*) from clips where is_favorite=1 and preview='other six'" 1
key Escape; sleep 0.5
key Escape

call Quit; wait "$APP_PID" 2>/dev/null
kill "$FAKE" 2>/dev/null; wait "$FAKE" 2>/dev/null
if [ "$fail" = 0 ]; then echo "keys.sh: PASS"; else echo "keys.sh: FAIL"; tail -20 "$T/app.log" | sed 's/^/  | /'; fi
exit "$fail"
