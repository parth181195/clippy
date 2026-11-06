#!/usr/bin/env bash
# Run inside tool/it/session.sh: io.clippy.App keeps v0.4.2's contract, a
# second instance hands off (Review Focus 3), an image is read only on a
# change signal (spec §5.5 rule 2) and the extension's ClipboardChanged is
# one, and Quit quits.
set -u
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
waitfor() { for _ in $(seq 1 "$2"); do eval "$1" && return 0; sleep 0.25; done; return 1; }
call() { gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method "io.clippy.App.$1" "${@:2}" >/dev/null 2>&1; }

# An image already on the clipboard before Clippy starts: no owner-change will
# come for it, so only ClipboardChanged may read it. (A Wayland owner would be
# the real case, but a headless Wayland client can't take the clipboard: it
# has no input serial.)
python3 -c "from PIL import Image; Image.effect_noise((640, 400), 60).convert('RGB').save('$T/w.png')"
GDK_BACKEND=x11 "$IT/clip_offer" 20 --file image/png "$T/w.png" >/dev/null 2>&1 &
sleep 1.5
"$APP" --hidden >"$T/a1.log" 2>&1 &
P1=$!
waitfor 'grep -q "\[clippy\] ready" "$T/a1.log"' 60 || bad 'first instance ready'

METHODS=$(gdbus introspect --session --dest io.clippy.App --object-path /io/clippy/App \
  | sed -n '/interface io.clippy.App {/,/^    };/p' | grep -oE '^\s+[A-Za-z]+\(' | tr -d ' (' | sort | tr '\n' ' ')
[ "$METHODS" = "ClipboardChanged Hide OpenCodes PasteLast PickColor Quit SetFocusedApp SetScreenSharing Show ToggleIncognito TogglePanel " ] \
  && ok 'exports the v0.4.2 methods' || bad "exports the v0.4.2 methods (got: $METHODS)"

timeout 10 "$APP" --hidden >"$T/a2.log" 2>&1
RC=$?
[ "$RC" = 0 ] && ok 'second instance exits 0' || bad "second instance exits 0 (rc=$RC)"
waitfor 'grep -q "dbus Show called" "$T/a1.log"' 12 && ok 'second instance asked the first to show' || bad 'second instance asked the first to show'
grep -q 'another Clippy owns' "$T/a2.log" && ok 'second instance says why it left' || bad 'second instance says why it left'

IMAGES="python3 -c \"import sqlite3; print(sqlite3.connect('$CLIPPY_DB').execute(\\\"SELECT count(*) FROM clips WHERE preview = 'Image 640×400'\\\").fetchone()[0])\""
sleep 2
[ "$(eval "$IMAGES")" = 0 ] && ok 'the text poll never reads the image' || bad 'the text poll never reads the image'
call ClipboardChanged
waitfor '[ "$(eval "$IMAGES")" = 1 ]' 20 && ok 'ClipboardChanged reads the image' || bad 'ClipboardChanged reads the image'

call Quit
waitfor '! kill -0 "$P1" 2>/dev/null' 12 && ok 'Quit exits' || { bad 'Quit exits'; kill "$P1" 2>/dev/null; }
echo "dbus.sh: $([ "$fail" = 0 ] && echo PASS || echo FAIL)"
exit "$fail"
