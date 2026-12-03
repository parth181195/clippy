#!/usr/bin/env bash
# Run inside desktop_flutter/tool/it/session.sh: the colour picker through the portal, and the
# window manager's close (Alt+F4) on the panel, which hides it and never quits Clippy.
set -u
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
call() { gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method "io.clippy.App.$1" >/dev/null 2>&1; }
waitfor() { for _ in $(seq 1 "$2"); do eval "$1" && return 0; sleep 0.25; done; return 1; }
colours() { python3 -c "import sqlite3; print(*[r[0] for r in sqlite3.connect('$CLIPPY_DB').execute(\"SELECT preview || ' ' || source_app FROM clips WHERE content_type='color'\")], sep=',')"; }
panel() { xdotool search --name '^Clippy$' 2>/dev/null | head -1; }
shown() { xwininfo -id "$(panel)" 2>/dev/null | grep -q 'Map State: IsViewable'; }
HERE=$(cd "$(dirname "$0")" && pwd)

echo cancel >"$T/mode"
gjs -m "$HERE/fake-picker.js" "$T/mode" >/dev/null 2>&1 &
sleep 1
"$APP" --hidden >"$T/app.log" 2>&1 &
P=$!
waitfor 'grep -q "\[clippy\] ready" "$T/app.log"' 60 || bad 'app ready'
call PickColor; sleep 1
[ -z "$(colours)" ] && ok 'a cancelled pick keeps nothing' || bad "a cancelled pick ($(colours))"
echo ok >"$T/mode"
call PickColor
waitfor '[ "$(colours)" = "#e95678 color picker" ]' 20 && ok 'a picked colour is a clip' || bad "a picked colour ($(colours))"
call PickColor; sleep 1
[ "$(colours)" = '#e95678 color picker' ] && ok 'picked again, still one clip' || bad "picked again ($(colours))"
shown && bad 'the chord opened the panel' || ok "the chord doesn't open the panel"

cc -o "$T/wm_close" "$IT/wm_close.c" -lX11 || bad 'wm_close builds'
call Show
waitfor shown 20 && ok 'the panel opens' || bad 'the panel opens'
"$T/wm_close" "$(panel)"
waitfor '! shown' 12 && kill -0 "$P" 2>/dev/null && ok 'a close hides it, and Clippy runs on' || bad 'a close hides it'
call Show
waitfor shown 20 && ok 'and it opens again' || bad 'it opens again'

call Quit; wait "$P" 2>/dev/null
[ "$fail" = 0 ] && echo 'window.sh: PASS' || { echo 'window.sh: FAIL'; tail -20 "$T/app.log" | sed 's/^/  | /'; }
exit "$fail"
