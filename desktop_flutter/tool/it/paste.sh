#!/usr/bin/env bash
# Run inside tool/it/session.sh: paste last writes the newest clip and asks
# the extension for one chord, Ctrl+Shift+V for terminals (P04-04, P04-07),
# and Clippy's own write never becomes a clip (Review Focus 1). Keys can't be
# injected headless, so the fake io.clippy.Shell logs the chord instead.
set -u
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
call() { gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method "io.clippy.App.$1" "${@:2}" >/dev/null 2>&1; }
waitfor() { for _ in $(seq 1 "$2"); do eval "$1" && return 0; sleep 0.25; done; return 1; }
rows() { python3 -c "import sqlite3; print(sqlite3.connect('$CLIPPY_DB').execute('SELECT count(*) FROM clips').fetchone()[0])"; }

echo "0 0 2560 1440" >"$T/answer"
gjs -m "$IT/fake-shell.js" "$T/answer" >"$T/fake.log" 2>&1 &
FAKE=$!
"$APP" --hidden >"$T/app.log" 2>&1 &
APP_PID=$!
waitfor 'grep -q "\[clippy\] ready" "$T/app.log"' 60 || bad 'app ready'

printf 'paste-me' | xclip -selection clipboard >/dev/null 2>&1
waitfor '[ "$(rows)" = 1 ]' 20 && ok 'copy captured' || bad 'copy captured'
# A password-manager copy now holds the clipboard and isn't stored, so
# 'paste-me' is still the newest clip, and seeing it on the clipboard below
# proves Clippy wrote it.
GDK_BACKEND=x11 "$IT/clip_offer" 30 secret-pw x-kde-passwordManagerHint >/dev/null 2>&1 &
sleep 1.5

# The extension reports focus on every change; without a report FocusedApp
# asks xdotool, a blocking ~110 ms that only a session without it pays.
call SetFocusedApp org.gnome.TextEditor
emitted=$(grep -c '\[capture\] emitted' "$T/app.log")
t0=$(( $(date +%s%N) / 1000000 ))
call PasteLast
waitfor 'grep -q "PasteChord false" "$T/fake.log"' 16 && ok 'paste last asks for Ctrl+V' || bad 'paste last asks for Ctrl+V'
t1=$(grep -m1 'PasteChord false' "$T/fake.log" | sed 's/.*t=//')
# Electron v0.4.2 takes ~320 ms; the fixed waits are 310 (plan 1 minor).
[ -n "$t1" ] && [ $((t1 - t0)) -le 400 ] && ok "PasteLast → chord in $((t1 - t0)) ms (≤ 400)" \
  || bad "PasteLast → chord in $(( ${t1:-0} - t0 )) ms (≤ 400)"
[ "$(timeout 2 xclip -selection clipboard -o 2>/dev/null)" = paste-me ] && ok 'the newest clip is on the clipboard' \
  || bad "the newest clip is on the clipboard (got: $(timeout 2 xclip -selection clipboard -o 2>&1))"
sleep 1
# Dedupe would keep the row count at 1 even if it were read, so count reads.
[ "$(grep -c '\[capture\] emitted' "$T/app.log")" = "$emitted" ] && ok "Clippy's own write is not captured" \
  || bad "Clippy's own write is not captured ($(grep -c '\[capture\] emitted' "$T/app.log") emits, was $emitted)"

# The same with the panel open: it unmaps first and frees its memory after.
call Show
waitfor 'grep -q "\[reanchor\]" "$T/app.log"' 20
sleep 1.5
n=$(grep -c PasteChord "$T/fake.log")
t0=$(( $(date +%s%N) / 1000000 ))
call PasteLast
waitfor "[ \$(grep -c PasteChord '$T/fake.log') -gt $n ]" 16
t1=$(grep PasteChord "$T/fake.log" | tail -1 | sed 's/.*t=//')
[ -n "$t1" ] && [ $((t1 - t0)) -le 400 ] && ok "from an open panel, PasteLast → chord in $((t1 - t0)) ms (≤ 400)" \
  || bad "from an open panel, PasteLast → chord in $(( ${t1:-0} - t0 )) ms (≤ 400)"

call SetFocusedApp kitty
call PasteLast
waitfor 'grep -q "PasteChord true" "$T/fake.log"' 16 && ok 'a terminal gets Ctrl+Shift+V' || bad 'a terminal gets Ctrl+Shift+V'

call Quit; wait "$APP_PID" 2>/dev/null
kill "$FAKE" 2>/dev/null
echo "paste.sh: $([ "$fail" = 0 ] && echo PASS || echo FAIL)"
exit "$fail"
