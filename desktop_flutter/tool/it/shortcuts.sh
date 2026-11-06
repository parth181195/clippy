#!/usr/bin/env bash
# Run inside: tool/it/session.sh --dconf -- tool/it/shortcuts.sh
# The session's own dconf (its XDG_CONFIG_HOME and session bus), never the
# owner's. Clippy writes its chords as GNOME custom keybindings at start and
# on every change (PX-09): v0.4.2's paths, names and commands (PX-10), empty
# optional chords removed (PX-11), legacy entries purged and the bindings
# re-armed (PX-12). Keys can't be injected headless, so a change is made in
# the database between starts; the widget tests cover a change made live.
set -u
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
call() { gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method "io.clippy.App.$1" >/dev/null 2>&1; }
waitfor() { for _ in $(seq 1 "$2"); do eval "$1" && return 0; sleep 0.25; done; return 1; }
P=org.gnome.settings-daemon.plugins.media-keys
C=$P.custom-keybinding
B=/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/clippy-
list() { gsettings get $P custom-keybindings; }
get() { gsettings get "$C:$B$1/" "$2"; }
setting() { python3 -c "import sqlite3,sys; d=sqlite3.connect(sys.argv[1]); d.execute('INSERT OR REPLACE INTO settings(key,value) VALUES(?,?)', (sys.argv[2], sys.argv[3])); d.commit()" "$CLIPPY_DB" "$1" "$2"; }
run() { # start, wait for ready, let installs settle (re-arm is 500 ms), quit
  local log="$T/$1.log" # eval'd inside waitfor, where $1 is its own
  "$APP" --hidden >"$log" 2>&1 &
  local pid=$!
  waitfor 'grep -q "\[clippy\] ready" "$log"' 60 || bad "$1: ready"
  waitfor 'grep -q "gnome-shortcut\] toggle-incognito" "$log"' 20 || bad "$1: installed"
  sleep 1.5
  call Quit; wait "$pid" 2>/dev/null
}

# 1. A first start writes the three default chords; the optional two are unset.
run a1
[ "$(list)" = "['${B}toggle/', '${B}paste-last/', '${B}toggle-incognito/']" ] \
  && ok 'first start: three bindings, in order' || bad "first start list: $(list)"
[ "$(get toggle binding)" = "'<Control><Alt><Shift>v'" ] && ok 'toggle binding' || bad "toggle binding: $(get toggle binding)"
[ "$(get toggle name)" = "'Clippy: toggle'" ] && ok 'toggle name' || bad "toggle name: $(get toggle name)"
case "$(get toggle command)" in
  *"--method io.clippy.App.TogglePanel >/dev/null 2>&1 || gtk-launch clippy"*) ok 'toggle launches Clippy when none runs' ;;
  *) bad "toggle command: $(get toggle command)" ;;
esac
[ "$(get paste-last command)" = "'gdbus call --session --dest io.clippy.App --object-path /io/clippy/App --method io.clippy.App.PasteLast'" ] \
  && ok 'paste-last command' || bad "paste-last command: $(get paste-last command)"

# 2. Changed chords, a legacy entry and another app's shortcut: rewritten,
#    purged and kept, and the bindings re-armed rather than left blank.
gsettings set $P custom-keybindings "['/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/clippy/', '/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0/', '${B}toggle/']"
setting hotkey_panel 'Super+V'
setting hotkey_codes 'Ctrl+Alt+K'
run a2
[ "$(list)" = "['/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0/', '${B}toggle/', '${B}paste-last/', '${B}toggle-incognito/', '${B}codes/']" ] \
  && ok 'legacy purged, the other kept, codes added' || bad "second start list: $(list)"
[ "$(get toggle binding)" = "'<Super>v'" ] && ok 'a changed chord is rewritten and re-armed' || bad "toggle binding: $(get toggle binding)"
[ "$(get codes binding)" = "'<Control><Alt>k'" ] && ok 'codes binding' || bad "codes binding: $(get codes binding)"
grep -q 're-armed toggle, paste-last, toggle-incognito, codes' "$T/a2.log" && ok 're-armed after the purge' || bad 're-arm logged'

# 3. Clearing an optional chord removes its binding.
setting hotkey_codes ''
run a3
case "$(list)" in *"${B}codes/"*) bad "codes still listed: $(list)" ;; *) ok 'a cleared chord is removed' ;; esac

exit $fail
