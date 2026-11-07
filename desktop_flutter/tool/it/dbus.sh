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

# An image already on the clipboard before Clippy starts is captured at
# launch (v0.4.2's first poll). The owner re-reads its file on every request,
# so replacing the file later changes the image with no owner change: only
# ClipboardChanged may read that one. (A Wayland owner would be the real case,
# but a headless Wayland client can't take the clipboard: no input serial.)
python3 -c "from PIL import Image; Image.effect_noise((640, 400), 60).convert('RGB').save('$T/w.png')"
GDK_BACKEND=x11 "$IT/clip_offer" 40 --file-live image/png "$T/w.png" >/dev/null 2>&1 &
sleep 1.5
"$APP" --hidden >"$T/a1.log" 2>&1 &
P1=$!
waitfor 'grep -q "\[clippy\] ready" "$T/a1.log"' 60 || bad 'first instance ready'

METHODS=$(gdbus introspect --session --dest io.clippy.App --object-path /io/clippy/App \
  | sed -n '/interface io.clippy.App {/,/^    };/p' | grep -oE '^\s+[A-Za-z]+\(' | tr -d ' (' | sort | tr '\n' ' ')
[ "$METHODS" = "ClipboardChanged Hide OpenCodes PasteLast PickColor Quit SetFocusedApp SetScreenSharing Show TakeScreenshot ToggleIncognito TogglePanel " ] \
  && ok 'exports the v0.4.2 methods plus TakeScreenshot' || bad "exports the v0.4.2 methods plus TakeScreenshot (got: $METHODS)"

# A second launch with --hidden (autostart) leaves the running panel alone;
# a plain second launch asks it to show (v0.4.2 main.ts second-instance, PX-01).
timeout 10 "$APP" --hidden >"$T/a2.log" 2>&1
RC=$?
[ "$RC" = 0 ] && ok 'second instance exits 0' || bad "second instance exits 0 (rc=$RC)"
grep -q 'another Clippy owns' "$T/a2.log" && ok 'second instance says why it left' || bad 'second instance says why it left'
sleep 2
grep -q "dbus Show called" "$T/a1.log" && bad 'a hidden second launch leaves the panel alone' || ok 'a hidden second launch leaves the panel alone'
timeout 10 "$APP" >"$T/a3.log" 2>&1
waitfor 'grep -q "dbus Show called" "$T/a1.log"' 12 && ok 'a plain second launch shows the panel' || bad 'a plain second launch shows the panel'

IMAGES="python3 -c \"import sqlite3; print(sqlite3.connect('$CLIPPY_DB').execute(\\\"SELECT count(*) FROM clips WHERE preview = 'Image 640×400'\\\").fetchone()[0])\""
waitfor '[ "$(eval "$IMAGES")" = 1 ]' 20 && ok 'an image on the clipboard at launch is captured' \
  || bad "an image on the clipboard at launch is captured ($(eval "$IMAGES"))"
python3 -c "from PIL import Image; Image.effect_noise((640, 400), 90).convert('RGB').save('$T/w2.png')"
mv "$T/w2.png" "$T/w.png"
sleep 2
[ "$(eval "$IMAGES")" = 1 ] && ok 'the text poll never reads the image' || bad "the text poll never reads the image ($(eval "$IMAGES"))"
call ClipboardChanged
waitfor '[ "$(eval "$IMAGES")" = 2 ]' 20 && ok 'ClipboardChanged reads the image' || bad "ClipboardChanged reads the image ($(eval "$IMAGES"))"

call Quit
waitfor '! kill -0 "$P1" 2>/dev/null' 12 && ok 'Quit exits' || { bad 'Quit exits'; kill "$P1" 2>/dev/null; }
echo "dbus.sh: $([ "$fail" = 0 ] && echo PASS || echo FAIL)"
exit "$fail"
