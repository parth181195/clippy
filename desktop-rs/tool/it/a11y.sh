#!/usr/bin/env bash
# Run inside 0.5's session: desktop_flutter/tool/it/session.sh -- ../desktop-rs/tool/it/a11y.sh
# 0.5's a11y.sh for the Rust build: the same walk of the panel with AT-SPI off and on, without 0.5's
# log lines (GPUI makes its tree only while something asks for it). A masked clip's text is never in it.
set -u
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
call() { gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method "io.clippy.App.$1" "${@:2}" >/dev/null 2>&1; }
waitfor() { for _ in $(seq 1 "$2"); do eval "$1" && return 0; sleep 0.25; done; return 1; }
a11y() { gdbus call --session --dest org.a11y.Bus --object-path /org/a11y/bus \
  --method org.freedesktop.DBus.Properties.Set org.a11y.Status IsEnabled "<$1>" >/dev/null; }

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
for i, text in enumerate(['Accessible clip alpha', 'Accessible clip bravo', 'ghp_aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xY2zA4']):
    db.execute('INSERT INTO clips(content_type, content, mime, content_hash, preview, created_at) VALUES (?,?,?,?,?,?)',
               ('text', text.encode(), 'text/plain', hashlib.sha256(text.encode()).hexdigest(), text, now - i * 60000))
db.commit()
PY

"$APP" --hidden >"$T/app.log" 2>&1 &
APP_PID=$!
waitfor 'grep -q "\[clippy\] ready" "$T/app.log"' 60 || bad 'app ready'
call SetFocusedApp org.gnome.TextEditor
call Show
waitfor 'grep -q "\[reanchor\]" "$T/app.log"' 20 && ok 'the panel shows' || bad 'the panel shows'
sleep 1

gjs "$IT/a11y-tree.js" "$APP_PID" >"$T/tree-off.txt" 2>&1
grep -q 'Accessible clip' "$T/tree-off.txt" && bad "off: a screen reader's walk finds clip text" \
  || ok "off: no clip text in the tree ($(tail -1 "$T/tree-off.txt" | tr -d '#'))"

a11y true
waitfor 'gjs "$IT/a11y-tree.js" "$APP_PID" >"$T/tree-on.txt" 2>&1; grep -q "Accessible clip alpha" "$T/tree-on.txt"' 20 \
  && ok "on: the cards are there ($(tail -1 "$T/tree-on.txt" | tr -d '#'))" || bad 'on: the cards are there'
grep -qE 'Search [0-9]+ clips' "$T/tree-on.txt" && ok 'on: the search box is there' || bad 'on: the search box is there'
grep -q 'Favourites' "$T/tree-on.txt" && ok 'on: the tabs are there' || bad 'on: the tabs are there'
grep -q 'ghp_' "$T/tree-on.txt" && bad 'on: a masked clip is read out' || ok "on: a masked clip isn't read out"
grep -q 'Hidden clip' "$T/tree-on.txt" && ok 'on: it is there as Hidden clip' || bad 'on: it is there as Hidden clip'

a11y false
call Quit; wait "$APP_PID" 2>/dev/null
kill "$FAKE" 2>/dev/null; wait "$FAKE" 2>/dev/null
if [ "$fail" = 0 ]; then echo "a11y.sh: PASS"; else
  echo "a11y.sh: FAIL"
  for f in tree-off tree-on; do echo "  -- $f"; head -40 "$T/$f.txt" | sed 's/^/  | /'; done
  tail -20 "$T/app.log" | sed 's/^/  | /'
fi
exit "$fail"
