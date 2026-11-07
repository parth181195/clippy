#!/usr/bin/env bash
# Run inside: tool/it/session.sh -- tool/it/a11y.sh
# The accessibility tree follows AT-SPI's switch (A11yStatus): while
# org.a11y.Status says off, a screen reader's walk of the panel finds none of
# its text (the Linux embedder never frees a semantics node, so none are
# sent); switched on, the open panel's search box and cards are there; off
# again, the app says so. The session's settings are in memory, so setting
# IsEnabled here never reaches the owner's desktop.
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
for i, text in enumerate(['Accessible clip alpha', 'Accessible clip bravo', 'Accessible clip charlie']):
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
waitfor 'grep -q "\[a11y\] accessibility tree on" "$T/app.log"' 20 && ok 'IsEnabled on: the app turns its tree on' \
  || bad 'IsEnabled on: the app turns its tree on'
sleep 1
gjs "$IT/a11y-tree.js" "$APP_PID" >"$T/tree-on.txt" 2>&1
grep -q 'Accessible clip alpha' "$T/tree-on.txt" && ok "on: the cards are there ($(tail -1 "$T/tree-on.txt" | tr -d '#'))" \
  || bad 'on: the cards are there'
grep -qE 'Search [0-9]+ clips' "$T/tree-on.txt" && ok 'on: the search box is there' || bad 'on: the search box is there'

a11y false
waitfor 'grep -q "\[a11y\] accessibility tree off" "$T/app.log"' 20 && ok 'IsEnabled off: the app turns its tree off' \
  || bad 'IsEnabled off: the app turns its tree off'

call Quit; wait "$APP_PID" 2>/dev/null
kill "$FAKE" 2>/dev/null; wait "$FAKE" 2>/dev/null
if [ "$fail" = 0 ]; then echo "a11y.sh: PASS"; else
  echo "a11y.sh: FAIL"
  for f in tree-off tree-on; do echo "  -- $f"; head -40 "$T/$f.txt" | sed 's/^/  | /'; done
  tail -20 "$T/app.log" | sed 's/^/  | /'
fi
exit "$fail"
