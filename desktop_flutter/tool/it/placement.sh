#!/usr/bin/env bash
# Run inside: tool/it/session.sh --monitors 2560x1440,1920x1080 -- tool/it/placement.sh
# The panel opens on the pointer's monitor, sized to it (spec §4.2, §5.3):
# from the extension's PointerMonitor, else the cursor; a layout change is
# re-measured; clicking away hides it (P03-07).
set -u
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
call() { gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method "io.clippy.App.$1" >/dev/null 2>&1; }
owned() { gdbus call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus \
  --method org.freedesktop.DBus.NameHasOwner "$1" 2>/dev/null | grep -q true; }
geom() {
  local id; id=$(xdotool search --name '^Clippy$' 2>/dev/null | head -1)
  [ -n "$id" ] && xwininfo -id "$id" | awk '/Absolute upper-left X/{x=$4} /Absolute upper-left Y/{y=$4}
    /^ +Width/{w=$2} /^ +Height/{h=$2} /Map State/{m=$3} END{printf "%sx%s+%s+%s %s", w, h, x, y, m}'
}
last() { grep '\[reanchor\]' "$T/app.log" | tail -1; }
# expect_panel <geometry|logged> <source> <what>
expect_panel() {
  local want g src
  for _ in $(seq 1 24); do
    g=$(geom); src=$(last | sed -nE 's/.*source=([a-z]+).*/\1/p')
    want=$1; [ "$want" = logged ] && want=$(last | sed -nE 's/.*bounds ([0-9x+-]+) .*/\1/p')
    if [ "$g" = "$want IsViewable" ] && [ "$src" = "$2" ]; then ok "$3: $want ($2)"; return; fi
    sleep 0.25
  done
  bad "$3: wanted $want IsViewable ($2), got [$g] ($src)"
}
reopen() { call Hide; sleep 0.8; call Show; }
start_fake() {
  gjs -m "$IT/fake-shell.js" "$T/answer" "$@" >>"$T/fake.log" 2>&1 &
  FAKE=$!
  for _ in $(seq 1 40); do owned io.clippy.Shell && return; sleep 0.25; done
}
stop_fake() { kill "$FAKE" 2>/dev/null; wait "$FAKE" 2>/dev/null; for _ in $(seq 1 20); do owned io.clippy.Shell || return; sleep 0.25; done; }

BIG=2560x380+0+1060; SIDE=1920x380+2560+700
echo "2560 0 1920 1080" >"$T/answer"
start_fake
"$APP" --hidden >"$T/app.log" 2>&1 &
APP_PID=$!
for _ in $(seq 1 60); do grep -q '\[clippy\] ready' "$T/app.log" && break; sleep 0.25; done

g=$(geom); [ "${g##* }" != IsViewable ] && ok 'starts hidden with --hidden' || bad "starts hidden with --hidden (got [$g])"
call Show;                                 expect_panel "$SIDE" shell 'shell: pointer on the side monitor'
# Toggle hides only a visible and focused panel; otherwise it shows (P03-02).
call TogglePanel; sleep 1; g=$(geom)
[ "${g##* }" != IsViewable ] && ok 'TogglePanel hides the focused panel' || bad "TogglePanel hides the focused panel (got [$g])"
call TogglePanel;                          expect_panel "$SIDE" shell 'TogglePanel shows it again'
# Minimising the open panel (Super+H) must not wedge it (final review, Important 1).
xdotool search --name '^Clippy$' windowminimize >/dev/null 2>&1
sleep 1.5
call Show;                                 expect_panel "$SIDE" shell 'shows again after being minimised'
# Toggle hides only a focused panel; after a restore the WM may not focus it,
# and then toggle re-shows (P03-02). Either way it must answer, not hang.
N=$(grep -c '\[reanchor\]' "$T/app.log")
call TogglePanel; sleep 1.5; g=$(geom)
{ [ "${g##* }" != IsViewable ] || [ "$(grep -c '\[reanchor\]' "$T/app.log")" -gt "$N" ]; } \
  && ok 'TogglePanel still answers after a minimise' || bad "TogglePanel still answers after a minimise (got [$g])"
call Show;                                 expect_panel "$SIDE" shell 'and shows again'
echo "0 0 2560 1440" >"$T/answer"; reopen; expect_panel "$BIG" shell 'shell: pointer back on the primary'

stop_fake; start_fake --old;  reopen;      expect_panel logged cursor 'old-shell (no PointerMonitor): the cursor decides'
stop_fake;                    reopen;      expect_panel logged cursor 'no-shell: the cursor decides'

# Clicking away (another window takes focus) hides the panel.
xterm -title away -e sleep 30 >/dev/null 2>&1 &
sleep 1.5
xdotool search --name '^away$' windowactivate >/dev/null 2>&1
for _ in $(seq 1 20); do g=$(geom); [ "${g##* }" = IsUnMapped ] && break; sleep 0.25; done
[ "${g##* }" = IsUnMapped ] && ok 'blur hides the panel' || bad "blur hides the panel (got [$g])"

# Switch to the 1920 monitor alone: re-measured, not cached (the 0.3.1 bug).
MDC=(--session --dest org.gnome.Mutter.DisplayConfig --object-path /org/gnome/Mutter/DisplayConfig)
STATE=$(gdbus call "${MDC[@]}" --method org.gnome.Mutter.DisplayConfig.GetCurrentState)
SERIAL=$(sed -E 's/^\(uint32 ([0-9]+),.*/\1/' <<<"$STATE")
read -r CONN MODE < <(grep -oE "\('Meta-[0-9]+', '[^']*', '[^']*', '[^']*'\), \[\('1920x1080@[0-9.]+'" <<<"$STATE" \
  | sed -E "s/^\('(Meta-[0-9]+)'.*\[\('([^']+)'$/\1 \2/" | head -1)
gdbus call "${MDC[@]}" --method org.gnome.Mutter.DisplayConfig.ApplyMonitorsConfig \
  "$SERIAL" 1 "[(0, 0, 1.0, 0, true, [('$CONN', '$MODE', @a{sv} {})])]" "@a{sv} {}" >/dev/null || bad 'ApplyMonitorsConfig'
sleep 2
call Show;                                 expect_panel 1920x380+0+700 cursor 'switch: one 1920 monitor'

call Quit; wait "$APP_PID" 2>/dev/null

# A cold start without --hidden opens the panel at once (P03-32).
echo "1920 0 1920 1080" >"$T/answer"; start_fake
"$APP" >"$T/app.log" 2>&1 &
APP_PID=$!
expect_panel 1920x380+0+700 shell 'cold start without --hidden opens the panel'
call Quit; wait "$APP_PID" 2>/dev/null; stop_fake
echo "placement.sh: $([ "$fail" = 0 ] && echo PASS || echo FAIL)"
exit "$fail"
