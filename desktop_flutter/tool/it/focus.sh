#!/usr/bin/env bash
# Run inside tool/it/session.sh: the panel opens in front, with focus, every
# time (the owner, 2026-11-12: "clippy is not always on top"). GTK stamps the
# window with the time of the last key it got; once you've typed in the panel
# and then in another X11 app (WebStorm, an Electron app), that stamp is older
# than the other app's, and mutter's focus-stealing prevention maps the panel
# behind it, unfocused, so blur never hides it either.
set -u
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
call() { gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method "io.clippy.App.$1" >/dev/null 2>&1; }
active() { xprop -root _NET_ACTIVE_WINDOW | sed -nE 's/.*# (0x[0-9a-f]+).*/\1/p'; }
top() { xprop -root _NET_CLIENT_LIST_STACKING | tr ',' '\n' | tail -1 | grep -oE '0x[0-9a-f]+'; }
mapped() { xwininfo -id "$1" | awk '/Map State/{print $3}'; }

"$APP" --hidden >"$T/app.log" 2>&1 &
APP_PID=$!
for _ in $(seq 1 60); do grep -q '\[clippy\] ready' "$T/app.log" && break; sleep 0.25; done
call Show; sleep 1.5; call Hide; sleep 1 # mapped once, so the window exists
C=$(printf '0x%x' "$(xdotool search --name '^Clippy$' | head -1)")

for backend in x11 wayland; do
  GDK_BACKEND=$backend zenity --entry --title "away-$backend" --text away >/dev/null 2>&1 &
  Z=$!
  sleep 2
  [ $backend = x11 ] && xdotool search --name "^away-$backend$" windowactivate --sync >/dev/null 2>&1
  for i in 1 2 3; do
    xdotool type --delay 40 elsewhere; sleep 0.5 # typing in the other app
    call TogglePanel; sleep 1.2
    if [ "$(mapped "$C")" = IsViewable ] && [ "$(active)" = "$C" ] && [ "$(top)" = "$C" ]; then
      ok "$backend app, round $i: the panel opens in front with focus"
    else
      bad "$backend app, round $i: the panel opens in front with focus (map $(mapped "$C"), active $(active), top $(top), clippy $C)"
    fi
    if [ "$(active)" = "$C" ]; then
      xdotool type --delay 40 abc; sleep 0.3 # a search, as a person types one
      xdotool key Escape; sleep 0.8
    fi
    [ "$(mapped "$C")" = IsViewable ] && { call Hide; sleep 0.8; }
    [ $backend = x11 ] && xdotool search --name "^away-$backend$" windowactivate --sync >/dev/null 2>&1
  done
  kill "$Z" 2>/dev/null; wait "$Z" 2>/dev/null
done

call Quit; wait "$APP_PID" 2>/dev/null
[ "$fail" = 0 ] && echo "focus.sh: PASS" || echo "focus.sh: FAIL"
exit "$fail"
