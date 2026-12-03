#!/usr/bin/env bash
# Run inside desktop_flutter/tool/it/session.sh: what 0.5's clipboard.sh checks through its probe,
# on the app itself: big transfers both ways (INCR), Wayland copies, secrets, incognito, and an
# owner that never answers.
set -u
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
call() { gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method "io.clippy.App.$1" "${@:2}" >/dev/null 2>&1; }
waitfor() { for _ in $(seq 1 "$2"); do eval "$1" && return 0; sleep 0.25; done; return 1; }
has() { python3 -c "import sqlite3,sys; sys.exit(0 if sqlite3.connect('$CLIPPY_DB').execute('SELECT 1 FROM clips WHERE preview=?', (sys.argv[1],)).fetchone() else 1)" "$1" 2>/dev/null; }
expect() { waitfor "has '$1'" "${3:-24}" && ok "$2" || bad "$2"; }
offer() { GDK_BACKEND=x11 "$IT/clip_offer" "$@" >/dev/null 2>&1 & }

gjs -m "$IT/fake-shell.js" "$T/answer" >"$T/fake.log" 2>&1 &
FAKE=$!
"$APP" --hidden >"$T/app.log" 2>&1 &
P=$!
waitfor 'grep -q "\[clippy\] ready" "$T/app.log"' 60 || bad 'app ready'
call SetFocusedApp org.gnome.TextEditor

printf 'hé wörld 😀' | xclip -selection clipboard >/dev/null 2>&1
expect 'hé wörld 😀' 'text, with accents and emoji'
# Wayland clients can't take or read the clipboard headless (no keyboard focus: wl-copy and wl-paste
# fail without Clippy too). GNOME's own read of Clippy's clipboard, below, goes the same way.

# 9 MB from a GTK app: an INCR read. The stored bytes are the same.
python3 -c "from PIL import Image; Image.effect_noise((2560, 1440), 60).convert('RGB').save('$T/big.png')"
offer 12 --file image/png "$T/big.png"
expect 'Image 2560×1440' 'a 2560×1440 PNG' 40
python3 - "$CLIPPY_DB" "$T/big.png" <<'PY' && ok 'its bytes are kept as they came' || bad 'its bytes are kept as they came'
import sqlite3, sys
row = sqlite3.connect(sys.argv[1]).execute("SELECT content FROM clips WHERE preview='Image 2560×1440'").fetchone()
sys.exit(0 if row and bytes(row[0]) == open(sys.argv[2], 'rb').read() else 1)
PY
# A JPEG only: stored as PNG.
python3 -c "from PIL import Image; Image.new('RGB', (321, 123), (200, 30, 30)).save('$T/a.jpg')"
offer 6 --file image/jpeg "$T/a.jpg"
expect 'Image 321×123' 'a JPEG'

# Clippy's own write of the 9 MB image, read back by an X11 and a Wayland app: INCR out.
python3 -c "import sqlite3,time; c=sqlite3.connect('$CLIPPY_DB'); c.execute(\"UPDATE clips SET created_at=? WHERE preview='Image 2560×1440'\", (int(time.time()*1000)+60000,)); c.commit()"
N=$(grep -c '\[capture\] emitted' "$T/app.log")
call PasteLast
waitfor 'grep -q PasteChord "$T/fake.log"' 16 || bad 'the chord'
timeout 10 xclip -selection clipboard -t image/png -o >"$T/out.png" 2>/dev/null
cmp -s "$T/big.png" "$T/out.png" && ok 'xclip reads the pasted 9 MB image' || bad "xclip reads the pasted 9 MB image ($(stat -c %s "$T/out.png") bytes)"
timeout 10 xclip -selection clipboard -t TARGETS -o 2>/dev/null | grep -qx image/png && ok 'TARGETS offers image/png' || bad 'TARGETS offers image/png'
sleep 1.5
[ "$(grep -c '\[capture\] emitted' "$T/app.log")" = "$N" ] && ok 'and none of it is captured' || bad 'and none of it is captured'

offer 4 secret-pw x-kde-passwordManagerHint
sleep 3; has secret-pw && bad 'a password manager'"'"'s copy is skipped' || ok 'a password manager'"'"'s copy is skipped'
sleep 1.5

# Incognito: not kept, and not picked up on resuming either; the next copy is.
call ToggleIncognito; sleep 0.5
offer 8 while-paused; sleep 1.5
call ToggleIncognito; sleep 2
has while-paused && bad 'a copy while incognito is never kept' || ok 'a copy while incognito is never kept'
printf 'resumed' | xclip -selection clipboard >/dev/null 2>&1
expect resumed 'the next copy after resuming is'

# An owner that never hands its data over doesn't stop the next copy.
"$IT/stall_owner" 30 >/dev/null 2>&1 &
S=$!
sleep 2
printf 'after-stall' | xclip -selection clipboard >/dev/null 2>&1
expect after-stall 'a copy over a stalled owner is captured at once' 8
kill "$S" 2>/dev/null; wait "$S" 2>/dev/null

grep -E '^(Pss|Pss_Anon):' "/proc/$P/smaps_rollup" | tr '\n' ' '; echo
# GNOME reads what Clippy offers as it's written, and hands it on once Clippy has gone.
call PasteLast; sleep 2
call Quit; wait "$P" 2>/dev/null; sleep 1
timeout 10 xclip -selection clipboard -t image/png -o >"$T/kept.png" 2>/dev/null
cmp -s "$T/big.png" "$T/kept.png" && ok 'GNOME has read it, and keeps it after Quit' || bad "GNOME has read it, and keeps it after Quit ($(stat -c %s "$T/kept.png") bytes)"
kill "$FAKE" 2>/dev/null
[ "$fail" = 0 ] || { echo '--- log'; tail -20 "$T/app.log"; }
echo "clipboard.sh: $([ "$fail" = 0 ] && echo PASS || echo FAIL)"
exit "$fail"
